import Foundation

/// 可脚本化的假传输层（DECISIONS.md §5 第 2 层）：App 预览、UI 测试与开发联调使用。
/// 记录全部 GATT 操作；读值、写/读/订阅失败、写延迟均可注入。
public actor FakeTransport: GATTTransport {

    public enum Op: Equatable, Sendable {
        case write(CrystalGATT.Characteristic, UInt16)
        case read(CrystalGATT.Characteristic)
        case subscribe(CrystalGATT.Characteristic)
    }

    public struct TransportError: Error, Equatable, Sendable {
        public enum Kind: Equatable, Sendable { case writeFailed, readFailed, subscribeFailed }
        public let kind: Kind
        public let characteristic: CrystalGATT.Characteristic

        public init(kind: Kind, characteristic: CrystalGATT.Characteristic) {
            self.kind = kind
            self.characteristic = characteristic
        }
    }

    public private(set) var ops: [Op] = []
    private var writeFailures: Set<CrystalGATT.Characteristic> = []
    private var readFailures: Set<CrystalGATT.Characteristic> = []
    private var oneShotReadFailures: Set<CrystalGATT.Characteristic> = []
    private var subscribeFailures: Set<CrystalGATT.Characteristic> = []
    private var readValues: [CrystalGATT.Characteristic: UInt16] = [:]
    private var oneShotReadValues: [CrystalGATT.Characteristic: UInt16] = [:]
    private var readDataOverrides: [CrystalGATT.Characteristic: Data] = [:]
    private var writeDelayNanos: UInt64 = 0
    private var readDelayNanos: UInt64 = 0
    private var onWriteHandler: (@Sendable (CrystalGATT.Characteristic, UInt16) async -> Void)?
    private var onReadHandler: (@Sendable (CrystalGATT.Characteristic) async -> Void)?
    private var isDisconnected = false

    public init() {}

    private let broadcaster = Broadcaster<GATTNotification>()

    /// 通知流（§6）。reset/断链后流结束。
    public var notifications: AsyncStream<GATTNotification> { broadcaster.stream }

    /// 模拟设备主动通知（合法 2 字节值）。
    public func simulateNotification(characteristic: CrystalGATT.Characteristic, value: UInt16) {
        broadcaster.yield(GATTNotification(characteristic: characteristic, data: CrystalCodec.encode(value)))
    }

    /// 模拟原始字节通知（用于错误长度等异常路径）。
    public func simulateRawNotification(characteristic: CrystalGATT.Characteristic, data: Data) {
        broadcaster.yield(GATTNotification(characteristic: characteristic, data: data))
    }

    public func setWriteFailures(_ value: Set<CrystalGATT.Characteristic>) { writeFailures = value }
    public func setReadFailures(_ value: Set<CrystalGATT.Characteristic>) { readFailures = value }
    public func setOneShotReadFailures(_ value: Set<CrystalGATT.Characteristic>) { oneShotReadFailures = value }
    public func setSubscribeFailures(_ value: Set<CrystalGATT.Characteristic>) { subscribeFailures = value }
    public func setReadValues(_ value: [CrystalGATT.Characteristic: UInt16]) { readValues = value }
    public func setOneShotReadValues(_ value: [CrystalGATT.Characteristic: UInt16]) { oneShotReadValues = value }
    public func setReadDataOverrides(_ value: [CrystalGATT.Characteristic: Data]) { readDataOverrides = value }
    public func setWriteDelayNanos(_ value: UInt64) { writeDelayNanos = value }
    public func setReadDelayNanos(_ value: UInt64) { readDelayNanos = value }

    /// 写命令钩子：仅在带响应写成功后触发（模拟设备侧对命令的反应）。
    public func setOnWrite(_ handler: (@Sendable (CrystalGATT.Characteristic, UInt16) async -> Void)?) {
        onWriteHandler = handler
    }

    /// 读命令钩子：在返回寄存器值前暂停，可精确模拟慢速最终回读。
    public func setOnRead(_ handler: (@Sendable (CrystalGATT.Characteristic) async -> Void)?) {
        onReadHandler = handler
    }

    public func simulateDisconnect() {
        isDisconnected = true
        broadcaster.finish()
    }

    public func reset() {
        ops = []
        writeFailures = []
        readFailures = []
        oneShotReadFailures = []
        subscribeFailures = []
        readValues = [:]
        oneShotReadValues = [:]
        readDataOverrides = [:]
        writeDelayNanos = 0
        readDelayNanos = 0
        broadcaster.finish()
    }

    public func writeWithResponse(_ data: Data, to characteristic: CrystalGATT.Characteristic) async throws {
        guard !isDisconnected else { throw GrinderBLE.TransportError.disconnected }
        guard let value = CrystalCodec.decode(data) else {
            throw TransportError(kind: .writeFailed, characteristic: characteristic)
        }
        ops.append(.write(characteristic, value))
        if writeDelayNanos > 0 { try await Task.sleep(nanoseconds: writeDelayNanos) }
        guard !isDisconnected else { throw GrinderBLE.TransportError.disconnected }
        if writeFailures.contains(characteristic) {
            throw TransportError(kind: .writeFailed, characteristic: characteristic)
        }
        await onWriteHandler?(characteristic, value)
        guard !isDisconnected else { throw GrinderBLE.TransportError.disconnected }
    }

    public func read(_ characteristic: CrystalGATT.Characteristic) async throws -> Data {
        guard !isDisconnected else { throw GrinderBLE.TransportError.disconnected }
        ops.append(.read(characteristic))
        if readDelayNanos > 0 { try await Task.sleep(nanoseconds: readDelayNanos) }
        await onReadHandler?(characteristic)
        guard !isDisconnected else { throw GrinderBLE.TransportError.disconnected }
        if oneShotReadFailures.contains(characteristic) {
            oneShotReadFailures.remove(characteristic)
            throw TransportError(kind: .readFailed, characteristic: characteristic)
        }
        if let value = oneShotReadValues.removeValue(forKey: characteristic) {
            return CrystalCodec.encode(value)
        }
        if readFailures.contains(characteristic) {
            throw TransportError(kind: .readFailed, characteristic: characteristic)
        }
        if let data = readDataOverrides[characteristic] { return data }
        return CrystalCodec.encode(readValues[characteristic] ?? 0)
    }

    public func setNotify(_ enabled: Bool, for characteristic: CrystalGATT.Characteristic) async throws {
        guard !isDisconnected else { throw GrinderBLE.TransportError.disconnected }
        ops.append(.subscribe(characteristic))
        if subscribeFailures.contains(characteristic) {
            throw TransportError(kind: .subscribeFailed, characteristic: characteristic)
        }
    }

    public func snapshotOps() -> [Op] { ops }
}

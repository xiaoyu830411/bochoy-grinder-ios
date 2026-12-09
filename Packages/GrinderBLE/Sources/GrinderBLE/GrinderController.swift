import Foundation

/// 一条 GATT 通知（§6）：原样转发特征与字节，长度校验由消费方负责（§6.3）。
public struct GATTNotification: Equatable, Sendable {
    public let characteristic: CrystalGATT.Characteristic
    public let data: Data

    public init(characteristic: CrystalGATT.Characteristic, data: Data) {
        self.characteristic = characteristic
        self.data = data
    }
}

/// 传输层抽象：CoreBluetooth 在 App 层实现，测试用 FakeTransport 实现。
public protocol GATTTransport: Sendable {
    var notifications: AsyncStream<GATTNotification> { get async }
    func writeWithResponse(_ data: Data, to characteristic: CrystalGATT.Characteristic) async throws
    func read(_ characteristic: CrystalGATT.Characteristic) async throws -> Data
    func setNotify(_ enabled: Bool, for characteristic: CrystalGATT.Characteristic) async throws
}

/// 设备状态快照。可选字段：读取失败时缺失（§7.6）。
public struct GrinderSnapshot: Equatable, Sendable {
    public var state: GrinderSystemState?
    public var currentSetting: UInt16?
    public var targetSetting: UInt16?
    public var motorRPM: UInt16?
    public var feed: UInt16?

    public init() {}
}

public enum GrinderControllerError: Error, Equatable {
    /// 写入前校验失败（§4.3）：非法值不得触碰传输层。
    case invalidValue(UInt16, CrystalGATT.Characteristic)
    /// 必需订阅失败，连接初始化中止（§7.3）。
    case requiredSubscriptionFailed(CrystalGATT.Characteristic)
    /// 初次 SYS_STATE 读取失败或没有可解码值，连接初始化不得算成功。
    case systemStateUnavailable
    /// 启动联锁失败：只有刚刚读取到的已知空闲状态才允许启动。
    case unsafeStartState(GrinderSystemState?)
    /// 参数同步联锁失败：只有刚刚读取到的已知空闲状态才允许应用研磨度。
    case unsafeParameterState(GrinderSystemState?)
    /// 回读值与目标值不一致：未到位，不得解锁启动（DECISIONS.md §4）。
    case notInPlace(characteristic: CrystalGATT.Characteristic, expected: UInt16, actual: UInt16)
}

/// 磨豆机控制器（单台设备）。
///
/// 协议依据：
/// - §5.2/§10.3：同一设备的所有写命令进入同一串行队列；研磨度两次写（TF_ANGLE → BOOT_SIGN=5）
///   作为不可分割的整体执行，并发命令不得插入其间。actor 在 await 处可重入，
///   因此串行化由显式的任务链（writeTail）保证，而非依赖 actor 隔离。
/// - §7：连接初始化先订阅（必需失败即中止、可选失败仅容忍）再逐项容错读取。
/// - §8：pushAll 按研磨度 → 电机 → 下豆顺序下发，任一步失败即中断，已成功写入不回滚。
public actor GrinderController {

    private let transport: GATTTransport
    private var writeTail: Task<Void, Never>?

    public private(set) var snapshot = GrinderSnapshot()

    public init(transport: GATTTransport) {
        self.transport = transport
    }

    /// 把一个命令整体追加到设备写队列尾部，保证跨 await 也不与其他命令交错。
    private func serial<T: Sendable>(_ work: @escaping @Sendable () async throws -> T) async throws -> T {
        let previous = writeTail
        let task = Task<T, Error> {
            _ = await previous?.value
            return try await work()
        }
        writeTail = Task { _ = try? await task.value }
        return try await task.value
    }

    private func validated(_ value: UInt16, for characteristic: CrystalGATT.Characteristic) throws -> Data {
        guard CrystalGATT.validate(value: value, for: characteristic) else {
            throw GrinderControllerError.invalidValue(value, characteristic)
        }
        return CrystalCodec.encode(value)
    }

    /// §7 连接初始化时序：必需订阅 → 可选订阅 → 逐项容错读取。
    public func initialize() async throws {
        for characteristic in CrystalGATT.requiredSubscriptions {
            do {
                try await transport.setNotify(true, for: characteristic)
            } catch {
                throw GrinderControllerError.requiredSubscriptionFailed(characteristic)
            }
        }
        for characteristic in CrystalGATT.optionalSubscriptions {
            try? await transport.setNotify(true, for: characteristic)
        }
        let stateData = try await transport.read(.systemState)
        guard let rawState = CrystalCodec.decode(stateData) else {
            throw GrinderControllerError.systemStateUnavailable
        }
        snapshot.state = GrinderSystemState(rawValue: rawState)
        if let data = try? await transport.read(.servoAngle), let value = CrystalCodec.decode(data) {
            snapshot.currentSetting = value
        }
        if let data = try? await transport.read(.targetAngle), let value = CrystalCodec.decode(data) {
            snapshot.targetSetting = value
        }
        if let data = try? await transport.read(.motorRPM), let value = CrystalCodec.decode(data) {
            snapshot.motorRPM = value
        }
        if let data = try? await transport.read(.feedRPM), let value = CrystalCodec.decode(data) {
            snapshot.feed = value
        }
    }

    /// 主动复读 SYS_STATE；与所有设备命令共用同一串行队列，不以通知缓存代替本次读取。
    public func readSystemState() async throws -> GrinderSystemState {
        let transport = self.transport
        let state = try await serial {
            let data = try await transport.read(.systemState)
            guard let state = GrinderSystemState(notificationData: data) else {
                throw GrinderControllerError.systemStateUnavailable
            }
            return state
        }
        snapshot.state = state
        return state
    }

    /// §5.2 设置研磨度：写目标值，带响应写成功后写 BOOT_SIGN=5。两步作为一个串行单元。
    public func setGrindSetting(_ value: UInt16) async throws {
        let target = try validated(value, for: .targetAngle)
        let apply = CrystalCodec.encode(CrystalGATT.BootCommand.applyTarget.rawValue)
        let transport = self.transport
        try await serial {
            try await transport.writeWithResponse(target, to: .targetAngle)
            try await transport.writeWithResponse(apply, to: .bootSign)
        }
    }

    /// §8 完整参数下发：研磨度（两次写）→ 电机值 → 下豆值。任一步失败即中断。
    public func pushAll(grind: UInt16, motor: UInt16, feed: UInt16) async throws {
        let target = try validated(grind, for: .targetAngle)
        let apply = CrystalCodec.encode(CrystalGATT.BootCommand.applyTarget.rawValue)
        let motorData = try validated(motor, for: .motorRPM)
        let feedData = try validated(feed, for: .feedRPM)
        let transport = self.transport
        try await serial {
            try await transport.writeWithResponse(target, to: .targetAngle)
            try await transport.writeWithResponse(apply, to: .bootSign)
            try await transport.writeWithResponse(motorData, to: .motorRPM)
            try await transport.writeWithResponse(feedData, to: .feedRPM)
        }
    }

    /// DECISIONS.md §4：完整下发后回读 `SERVO_ANGLE / MT_RPM / XD_RPM` 与目标值比对，
    /// 全部一致才算发送成功；任一不一致抛 `notInPlace`（UI 显示"未到位"，不得解锁启动）。
    /// 写与回读是同一个串行单元，防止其他命令在两次操作之间改变设备状态。
    public func pushAllAndVerify(
        grind: UInt16, motor: UInt16, feed: UInt16,
        onParameterAdjustment: (@Sendable () async -> Void)? = nil,
        onParameterAdjustmentCancelled: (@Sendable () async -> Void)? = nil
    ) async throws {
        let target = try validated(grind, for: .targetAngle)
        let apply = CrystalCodec.encode(CrystalGATT.BootCommand.applyTarget.rawValue)
        let motorData = try validated(motor, for: .motorRPM)
        let feedData = try validated(feed, for: .feedRPM)
        let transport = self.transport
        let state = try await serial { () throws -> GrinderSystemState? in
            let stateData = try await transport.read(.systemState)
            let state = CrystalCodec.decode(stateData).map(GrinderSystemState.init(rawValue:))
            if state?.isKnownSafeIdle == true {
                try await transport.writeWithResponse(target, to: .targetAngle)
                await onParameterAdjustment?()
                do {
                    try await transport.writeWithResponse(apply, to: .bootSign)
                } catch {
                    await onParameterAdjustmentCancelled?()
                    throw error
                }
                try await transport.writeWithResponse(motorData, to: .motorRPM)
                try await transport.writeWithResponse(feedData, to: .feedRPM)
                let clock = ContinuousClock()
                let deadline = clock.now + .seconds(3)
                var lastMismatch: GrinderControllerError?
                while true {
                    if let lastMismatch {
                        let remaining = deadline - clock.now
                        guard remaining > .zero else { throw lastMismatch }
                        try await Task.sleep(for: min(.milliseconds(300), remaining))
                        if clock.now >= deadline { throw lastMismatch }
                    }

                    let servo = try await transport.read(.servoAngle)
                    let motorRead = try await transport.read(.motorRPM)
                    let feedRead = try await transport.read(.feedRPM)
                    let actualServo = CrystalCodec.decode(servo)
                    let actualMotor = CrystalCodec.decode(motorRead)
                    let actualFeed = CrystalCodec.decode(feedRead)
                    if actualServo == grind, actualMotor == motor, actualFeed == feed { break }

                    if actualServo != grind {
                        lastMismatch = .notInPlace(
                            characteristic: .servoAngle, expected: grind, actual: actualServo ?? 0
                        )
                    } else if actualMotor != motor {
                        lastMismatch = .notInPlace(
                            characteristic: .motorRPM, expected: motor, actual: actualMotor ?? 0
                        )
                    } else {
                        lastMismatch = .notInPlace(
                            characteristic: .feedRPM, expected: feed, actual: actualFeed ?? 0
                        )
                    }
                }
            }
            return state
        }
        snapshot.state = state
        guard state?.isKnownSafeIdle == true else {
            throw GrinderControllerError.unsafeParameterState(state)
        }
        snapshot.currentSetting = grind
        snapshot.targetSetting = grind
        snapshot.motorRPM = motor
        snapshot.feed = feed
    }

    /// §5.1 启动。首版仅智能启动（ADR 0003）。
    /// 状态读取和启动写入在同一串行单元内；只有读取到已知 idle 才写 BOOT_SIGN=3。
    public func start() async throws {
        let data = CrystalCodec.encode(CrystalGATT.BootCommand.smartStart.rawValue)
        let transport = self.transport
        let state = try await serial { () throws -> GrinderSystemState? in
            let stateData = try await transport.read(.systemState)
            let state = CrystalCodec.decode(stateData).map(GrinderSystemState.init(rawValue:))
            if state?.isKnownSafeIdle == true {
                try await transport.writeWithResponse(data, to: .bootSign)
            }
            return state
        }
        snapshot.state = state
        guard state?.isKnownSafeIdle == true else {
            throw GrinderControllerError.unsafeStartState(state)
        }
    }

    /// §5.1 停止：必须写 BOOT_SIGN=4；MT_RPM=0 不是等价停止。
    public func stop() async throws {
        let data = CrystalCodec.encode(CrystalGATT.BootCommand.stop.rawValue)
        let transport = self.transport
        try await serial {
            try await transport.writeWithResponse(data, to: .bootSign)
        }
    }
}

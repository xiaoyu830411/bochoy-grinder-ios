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

public enum ParameterPushOutcome: Equatable, Sendable {
    case alreadyInPlace(GrinderSystemState)
    case adjustmentStarted
}

public enum GrinderCommandStep: Equatable, Sendable {
    case targetAngle
    case applyAdjustment
    case motorRPM
    case feedRPM
    case smartStart
    case stop
}

public enum GrinderCommandError: Error, Equatable {
    case notWritten(GrinderControllerError)
    case writeUnknown(GrinderCommandStep)
}

public enum StopOutcome: Equatable, Sendable {
    case stopWritten
    case alreadyIdle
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
    /// 停止联锁失败：只有刚刚读取到的运行状态才允许写停止。
    case unsafeStopState(GrinderSystemState?)
    /// 参数同步联锁失败：只有刚刚读取到的已知空闲状态才允许应用研磨度。
    case unsafeParameterState(GrinderSystemState?)
    /// 参数读取的传输失败；不得与实际寄存器值混为一谈。
    case parameterTransportFailed(CrystalGATT.Characteristic)
    /// 参数读取字节无法解码；不得按实际值 0 报不匹配。
    case parameterDecodeFailed(CrystalGATT.Characteristic)
    /// 回读值与目标值不一致：未到位，不得解锁启动（DECISIONS.md §4）。
    case notInPlace(characteristic: CrystalGATT.Characteristic, expected: UInt16, actual: UInt16)
}

/// 真机舵机位置存在 ±1 量化抖动（工厂确认正常，DECISIONS.md §4）：
/// SERVO_ANGLE 以 expected−1…expected+1 区间判定到位；其余参数仍严格相等。
enum ServoAngleTolerance {
    static func isInPlace(expected: UInt16, actual: UInt16) -> Bool {
        let difference = expected > actual ? expected - actual : actual - expected
        return difference <= 1
    }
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

    /// 主动预检已知空闲后完整下发四项写操作，并登记刀盘调整回调。
    /// 写入后不在调整过程中轮询参数；真实空闲到达后由 `verifyParameters` 做最终单次校验。
    /// 预检与四项写入是同一个串行单元，防止其他命令插入两次研磨度写操作之间。
    @discardableResult
    public func pushAllForAdjustment(
        grind: UInt16, motor: UInt16, feed: UInt16,
        onParameterAdjustment: (@Sendable () async -> Void)? = nil,
        onParameterAdjustmentCancelled: (@Sendable () async -> Void)? = nil
    ) async throws -> ParameterPushOutcome {
        let target = try validated(grind, for: .targetAngle)
        let apply = CrystalCodec.encode(CrystalGATT.BootCommand.applyTarget.rawValue)
        let motorData = try validated(motor, for: .motorRPM)
        let feedData = try validated(feed, for: .feedRPM)
        let transport = self.transport
        let result = try await serial {
            () throws -> (state: GrinderSystemState?, outcome: ParameterPushOutcome) in
            let stateData: Data
            do {
                stateData = try await transport.read(.systemState)
            } catch {
                throw GrinderCommandError.notWritten(.parameterTransportFailed(.systemState))
            }
            guard let rawState = CrystalCodec.decode(stateData) else {
                throw GrinderCommandError.notWritten(.parameterDecodeFailed(.systemState))
            }
            let state = GrinderSystemState(rawValue: rawState)
            let effectiveState: GrinderSystemState? = state
            if state.isKnownSafeIdle {
                let readPreflight: @Sendable (CrystalGATT.Characteristic) async throws -> Data = { characteristic in
                    do {
                        return try await transport.read(characteristic)
                    } catch {
                        throw GrinderCommandError.notWritten(.parameterTransportFailed(characteristic))
                    }
                }
                let servo = try await readPreflight(.servoAngle)
                let motorRead = try await readPreflight(.motorRPM)
                let feedRead = try await readPreflight(.feedRPM)
                guard let servoValue = CrystalCodec.decode(servo) else {
                    throw GrinderCommandError.notWritten(.parameterDecodeFailed(.servoAngle))
                }
                guard let motorValue = CrystalCodec.decode(motorRead) else {
                    throw GrinderCommandError.notWritten(.parameterDecodeFailed(.motorRPM))
                }
                guard let feedValue = CrystalCodec.decode(feedRead) else {
                    throw GrinderCommandError.notWritten(.parameterDecodeFailed(.feedRPM))
                }
                if ServoAngleTolerance.isInPlace(expected: grind, actual: servoValue),
                   motorValue == motor, feedValue == feed {
                    return (state, .alreadyInPlace(state))
                }
                do {
                    try await transport.writeWithResponse(target, to: .targetAngle)
                } catch {
                    throw GrinderCommandError.writeUnknown(.targetAngle)
                }
                await onParameterAdjustment?()
                do {
                    try await transport.writeWithResponse(apply, to: .bootSign)
                } catch {
                    await onParameterAdjustmentCancelled?()
                    throw GrinderCommandError.writeUnknown(.applyAdjustment)
                }
                do {
                    try await transport.writeWithResponse(motorData, to: .motorRPM)
                } catch {
                    throw GrinderCommandError.writeUnknown(.motorRPM)
                }
                do {
                    try await transport.writeWithResponse(feedData, to: .feedRPM)
                } catch {
                    throw GrinderCommandError.writeUnknown(.feedRPM)
                }
            }
            return (effectiveState, .adjustmentStarted)
        }
        snapshot.state = result.state
        guard result.state?.isKnownSafeIdle == true else {
            throw GrinderCommandError.notWritten(.unsafeParameterState(result.state))
        }
        snapshot.currentSetting = grind
        snapshot.targetSetting = grind
        snapshot.motorRPM = motor
        snapshot.feed = feed
        return result.outcome
    }

    /// 调整结束后的单次参数回读；三项全部一致才通过。
    public func verifyParameters(grind: UInt16, motor: UInt16, feed: UInt16) async throws {
        let transport = self.transport
        let values = try await serial {
            let read: @Sendable (CrystalGATT.Characteristic) async throws -> Data = { characteristic in
                do {
                    return try await transport.read(characteristic)
                } catch {
                    throw GrinderControllerError.parameterTransportFailed(characteristic)
                }
            }
            let stateData = try await read(.systemState)
            guard let rawState = CrystalCodec.decode(stateData) else {
                throw GrinderControllerError.parameterDecodeFailed(.systemState)
            }
            let state = GrinderSystemState(rawValue: rawState)
            guard state.isKnownSafeIdle else {
                throw GrinderControllerError.unsafeParameterState(state)
            }
            let servo = try await read(.servoAngle)
            let motorRead = try await read(.motorRPM)
            let feedRead = try await read(.feedRPM)
            guard let servoValue = CrystalCodec.decode(servo) else {
                throw GrinderControllerError.parameterDecodeFailed(.servoAngle)
            }
            guard let motorValue = CrystalCodec.decode(motorRead) else {
                throw GrinderControllerError.parameterDecodeFailed(.motorRPM)
            }
            guard let feedValue = CrystalCodec.decode(feedRead) else {
                throw GrinderControllerError.parameterDecodeFailed(.feedRPM)
            }
            return (state, servoValue, motorValue, feedValue)
        }
        snapshot.state = values.0
        if !ServoAngleTolerance.isInPlace(expected: grind, actual: values.1) {
            throw GrinderControllerError.notInPlace(
                characteristic: .servoAngle, expected: grind, actual: values.1
            )
        }
        if values.2 != motor {
            throw GrinderControllerError.notInPlace(
                characteristic: .motorRPM, expected: motor, actual: values.2
            )
        }
        if values.3 != feed {
            throw GrinderControllerError.notInPlace(
                characteristic: .feedRPM, expected: feed, actual: values.3
            )
        }
    }

    /// §5.1 启动。首版仅智能启动（ADR 0003）。
    /// 状态读取和启动写入在同一串行单元内；只有读取到已知 idle 才写 BOOT_SIGN=3。
    public func start(onSmartStart: (@Sendable () async -> Void)? = nil) async throws {
        let data = CrystalCodec.encode(CrystalGATT.BootCommand.smartStart.rawValue)
        let transport = self.transport
        let outcome = try await serial {
            () throws -> (state: GrinderSystemState?, writeError: Error?) in
            let stateData: Data
            do {
                stateData = try await transport.read(.systemState)
            } catch {
                throw GrinderCommandError.notWritten(.parameterTransportFailed(.systemState))
            }
            guard let rawState = CrystalCodec.decode(stateData) else {
                throw GrinderCommandError.notWritten(.systemStateUnavailable)
            }
            let state = GrinderSystemState(rawValue: rawState)
            if state.isKnownSafeIdle {
                await onSmartStart?()
                do {
                    try await transport.writeWithResponse(data, to: .bootSign)
                } catch {
                    return (state, error)
                }
            }
            return (state, nil)
        }
        snapshot.state = outcome.state
        if outcome.writeError != nil { throw GrinderCommandError.writeUnknown(.smartStart) }
        guard outcome.state?.isKnownSafeIdle == true else {
            throw GrinderCommandError.notWritten(.unsafeStartState(outcome.state))
        }
    }

    /// §5.1 停止：必须写 BOOT_SIGN=4；MT_RPM=0 不是等价停止。
    @discardableResult
    public func stop(onStopRequested: (@Sendable () async -> Void)? = nil) async throws -> StopOutcome {
        let data = CrystalCodec.encode(CrystalGATT.BootCommand.stop.rawValue)
        let transport = self.transport
        let outcome = try await serial {
            let stateData: Data
            do {
                stateData = try await transport.read(.systemState)
            } catch {
                throw GrinderCommandError.notWritten(.parameterTransportFailed(.systemState))
            }
            guard let rawState = CrystalCodec.decode(stateData) else {
                throw GrinderCommandError.notWritten(.systemStateUnavailable)
            }
            let state = GrinderSystemState(rawValue: rawState)
            if state.isKnownSafeIdle { return StopOutcome.alreadyIdle }
            guard state == .grinding else {
                throw GrinderCommandError.notWritten(.unsafeStopState(state))
            }
            await onStopRequested?()
            do {
                try await transport.writeWithResponse(data, to: .bootSign)
            } catch {
                throw GrinderCommandError.writeUnknown(.stop)
            }
            return StopOutcome.stopWritten
        }
        return outcome
    }
}

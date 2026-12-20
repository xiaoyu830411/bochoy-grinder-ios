import Foundation
import GrinderBLE

struct DemoGrinderConfiguration: Sendable {
    var sessionDuration: Duration = .seconds(8)
    var physicalSessionDuration: Duration = .seconds(2)
    var startsSecondStepFromPhysicalButton = false
    var interruptsFirstMultiStepWait = false
    var disconnectsAfterParameterAdjustment = false
    var delaysFinalServoReadback = false
    var failsAdjustmentStateReads = false

    static func make(arguments: [String]) -> Self {
        var configuration = Self()
        if arguments.contains("-ui-testing-multi-step-fast") {
            configuration.sessionDuration = .seconds(2)
            configuration.physicalSessionDuration = .seconds(2)
        }
        configuration.startsSecondStepFromPhysicalButton = arguments.contains(
            "-ui-testing-multi-physical-second-step"
        )
        configuration.interruptsFirstMultiStepWait = arguments.contains(
            "-ui-testing-multi-interrupt-wait"
        )
        configuration.delaysFinalServoReadback = arguments.contains(
            "-ui-testing-delayed-final-servo-readback"
        )
        configuration.failsAdjustmentStateReads = arguments.contains(
            "-ui-testing-adjustment-state-read-failures"
        )
        return configuration
    }
}

/// 演示设备：让 FakeTransport 表现得像一台真磨豆机。
/// - TF_ANGLE → BOOT=5：应用目标研磨度，电机调整期间 SYS=1，结束后回 SYS=0
/// - MT_RPM / XD_RPM：寄存器更新
/// - BOOT=3（智能启动）：立即 SYS=1，8 秒后自动 SYS=0（模拟智能自停）
/// - BOOT=4（停止）：立即 SYS=0
/// 调整与自停时长仅用于模拟器演示与 UI 开发，不代表真实固件计时保证。
actor DemoGrinderDevice {

    private let transport: FakeTransport
    private let configuration: DemoGrinderConfiguration
    private var servo: UInt16 = 0
    private var motor: UInt16 = 0
    private var feed: UInt16 = 0
    private var pendingTarget: UInt16 = 0
    private var systemState: UInt16 = 0
    private var adjustmentEndTask: Task<Void, Never>?
    private var sessionEndTask: Task<Void, Never>?
    private var waitInterruptionTask: Task<Void, Never>?
    private var didInterruptFirstMultiStepWait = false
    private var completedParameterAdjustments = 0
    private var adjustmentStateReadFailuresRemaining = 0
    private var finalParameterReadFailuresRemaining = 0
    private var failNextSend = CommandLine.arguments.contains("-ui-testing-send-failure-once")
    private var physicalStartAfterSend = CommandLine.arguments.contains("-ui-testing-physical-start-after-send")

    init(
        transport: FakeTransport,
        configuration: DemoGrinderConfiguration = .make(arguments: CommandLine.arguments)
    ) {
        self.transport = transport
        self.configuration = configuration
        Task {
            await transport.setOnWrite { [weak self] characteristic, value in
                await self?.handle(characteristic, value)
            }
            await transport.setOnRead { [weak self] characteristic in
                await self?.prepareRead(characteristic)
            }
        }
    }

    private func prepareRead(_ characteristic: CrystalGATT.Characteristic) async {
        if characteristic == .systemState, adjustmentStateReadFailuresRemaining > 0 {
            adjustmentStateReadFailuresRemaining -= 1
            await transport.setOneShotReadFailures([.systemState])
        }
        if characteristic == .feedRPM, finalParameterReadFailuresRemaining > 0 {
            finalParameterReadFailuresRemaining -= 1
            await transport.setOneShotReadFailures([.feedRPM])
        }
    }

    private func handle(_ characteristic: CrystalGATT.Characteristic, _ value: UInt16) async {
        if CommandLine.arguments.contains("-ui-testing-slow-send"), characteristic != .bootSign {
            try? await Task.sleep(for: .seconds(2))
        }
        if CommandLine.arguments.contains("-ui-testing-slow-start"),
           characteristic == .bootSign, value == 3 {
            try? await Task.sleep(for: .seconds(2))
        }
        switch (characteristic, value) {
        case (.targetAngle, _):
            pendingTarget = value
        case (.bootSign, 5):
            waitInterruptionTask?.cancel()
            adjustmentEndTask?.cancel()
            adjustmentStateReadFailuresRemaining = configuration.failsAdjustmentStateReads ? 3 : 0
            servo = pendingTarget
            systemState = 1
            await syncRegisters()
            await transport.simulateNotification(characteristic: .systemState, value: 1)
            let delay: UInt64 = CommandLine.arguments.contains("-ui-testing-slow-parameter-adjustment")
                ? 3_000_000_000 : 500_000_000
            adjustmentEndTask = Task { [weak self] in
                try? await Task.sleep(nanoseconds: delay)
                guard !Task.isCancelled else { return }
                await self?.finishParameterAdjustment()
            }
        case (.motorRPM, _):
            motor = value
            await syncRegisters()
        case (.feedRPM, _):
            feed = value
            await syncRegisters()
            if failNextSend {
                failNextSend = false
                finalParameterReadFailuresRemaining = 3
                await transport.setReadFailures([])
            } else {
                await transport.setReadFailures([])
            }
            if CommandLine.arguments.contains("-ui-testing-start-failure") {
                await transport.setWriteFailures([.bootSign])
            }
        case (.bootSign, 3):
            if CommandLine.arguments.contains("-ui-testing-disconnect-during-start") {
                await transport.reset()
                return
            }
            waitInterruptionTask?.cancel()
            sessionEndTask?.cancel()
            systemState = 1
            await syncRegisters()
            if CommandLine.arguments.contains("-ui-testing-stop-failure") {
                await transport.setWriteFailures([.bootSign])
            }
            await transport.simulateNotification(characteristic: .systemState, value: 1)
            if CommandLine.arguments.contains("-ui-testing-disconnect-during-session") {
                Task { [weak self] in
                    try? await Task.sleep(for: .milliseconds(600))
                    await self?.transport.reset()
                }
            }
            sessionEndTask = Task { [weak self] in
                guard let duration = self?.configuration.sessionDuration else { return }
                try? await Task.sleep(for: duration)
                guard !Task.isCancelled else { return }
                await self?.finishSession(allowsWaitInterruption: true)
            }
        case (.bootSign, 4):
            waitInterruptionTask?.cancel()
            sessionEndTask?.cancel()
            await finishSession()
        default:
            break
        }
    }

    private func finishParameterAdjustment() async {
        completedParameterAdjustments += 1
        systemState = 0
        await syncRegisters()
        if configuration.delaysFinalServoReadback {
            await transport.setOneShotReadValues([.servoAngle: 0])
        }
        await transport.simulateNotification(characteristic: .systemState, value: 0)
        if configuration.disconnectsAfterParameterAdjustment, completedParameterAdjustments == 1 {
            adjustmentEndTask = Task { [weak self] in
                try? await Task.sleep(for: .milliseconds(500))
                guard !Task.isCancelled else { return }
                await self?.transport.reset()
            }
        }
        let startsSecondStep = configuration.startsSecondStepFromPhysicalButton
            && completedParameterAdjustments == 2
        if physicalStartAfterSend {
            physicalStartAfterSend = false
            await startPhysicalSession()
        } else if startsSecondStep {
            // 该场景模拟第二段最终校验完成后的机身启动，而非校验前的物理打断。
            adjustmentEndTask = Task { [weak self] in
                try? await Task.sleep(for: .milliseconds(100))
                guard !Task.isCancelled else { return }
                await self?.startPhysicalSession()
            }
        }
    }

    private func startPhysicalSession() async {
        sessionEndTask?.cancel()
        systemState = 1
        await syncRegisters()
        await transport.simulateNotification(characteristic: .systemState, value: 1)
        if CommandLine.arguments.contains("-ui-testing-physical-auto-finish") {
            sessionEndTask = Task { [weak self, configuration] in
                try? await Task.sleep(for: configuration.physicalSessionDuration)
                guard !Task.isCancelled else { return }
                await self?.finishSession()
            }
        }
    }

    private func finishSession(allowsWaitInterruption: Bool = false) async {
        systemState = 0
        await syncRegisters()
        await transport.simulateNotification(characteristic: .systemState, value: 0)
        if allowsWaitInterruption, CommandLine.arguments.contains("-ui-testing-disconnect-during-second-wait") {
            waitInterruptionTask?.cancel()
            waitInterruptionTask = Task { [weak self] in
                try? await Task.sleep(for: .milliseconds(200))
                guard !Task.isCancelled else { return }
                await self?.transport.reset()
            }
            return
        }
        if allowsWaitInterruption, configuration.interruptsFirstMultiStepWait, !didInterruptFirstMultiStepWait {
            didInterruptFirstMultiStepWait = true
            waitInterruptionTask?.cancel()
            waitInterruptionTask = Task { [weak self] in
                try? await Task.sleep(for: .milliseconds(50))
                guard !Task.isCancelled else { return }
                await self?.startPhysicalSession()
            }
        }
    }

    private func syncRegisters() async {
        await transport.setReadValues([
            .servoAngle: servo, .motorRPM: motor, .feedRPM: feed, .systemState: systemState
        ])
    }
}

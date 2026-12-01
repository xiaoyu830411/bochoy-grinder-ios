import Foundation
import GrinderBLE

/// 演示设备：让 FakeTransport 表现得像一台真磨豆机。
/// - TF_ANGLE → BOOT=5：应用目标研磨度，电机调整期间 SYS=1，结束后回 SYS=0
/// - MT_RPM / XD_RPM：寄存器更新
/// - BOOT=3（智能启动）：立即 SYS=1，8 秒后自动 SYS=0（模拟智能自停）
/// - BOOT=4（停止）：立即 SYS=0
/// 调整与自停时长仅用于模拟器演示与 UI 开发，不代表真实固件计时保证。
actor DemoGrinderDevice {

    private let transport: FakeTransport
    private var servo: UInt16 = 0
    private var motor: UInt16 = 0
    private var feed: UInt16 = 0
    private var pendingTarget: UInt16 = 0
    private var systemState: UInt16 = 0
    private var adjustmentEndTask: Task<Void, Never>?
    private var sessionEndTask: Task<Void, Never>?
    private var failNextSend = CommandLine.arguments.contains("-ui-testing-send-failure-once")
    private var physicalStartAfterSend = CommandLine.arguments.contains("-ui-testing-physical-start-after-send")

    init(transport: FakeTransport) {
        self.transport = transport
        Task {
            await transport.setOnWrite { [weak self] characteristic, value in
                await self?.handle(characteristic, value)
            }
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
            adjustmentEndTask?.cancel()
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
                await transport.setReadFailures([.feedRPM])
            } else {
                await transport.setReadFailures([])
            }
            if CommandLine.arguments.contains("-ui-testing-start-failure") {
                await transport.setWriteFailures([.bootSign])
            }
        case (.bootSign, 3):
            sessionEndTask?.cancel()
            systemState = 1
            await syncRegisters()
            await transport.simulateNotification(characteristic: .systemState, value: 1)
            sessionEndTask = Task { [weak self] in
                try? await Task.sleep(nanoseconds: 8_000_000_000)
                guard !Task.isCancelled else { return }
                await self?.finishSession()
            }
        case (.bootSign, 4):
            sessionEndTask?.cancel()
            await finishSession()
        default:
            break
        }
    }

    private func finishParameterAdjustment() async {
        systemState = 0
        await syncRegisters()
        await transport.simulateNotification(characteristic: .systemState, value: 0)
        if physicalStartAfterSend {
            physicalStartAfterSend = false
            systemState = 1
            await syncRegisters()
            await transport.simulateNotification(characteristic: .systemState, value: 1)
            if CommandLine.arguments.contains("-ui-testing-physical-auto-finish") {
                sessionEndTask = Task { [weak self] in
                    try? await Task.sleep(nanoseconds: 2_000_000_000)
                    guard !Task.isCancelled else { return }
                    await self?.finishSession()
                }
            }
        }
    }

    private func finishSession() async {
        systemState = 0
        await syncRegisters()
        await transport.simulateNotification(characteristic: .systemState, value: 0)
    }

    private func syncRegisters() async {
        await transport.setReadValues([
            .servoAngle: servo, .motorRPM: motor, .feedRPM: feed, .systemState: systemState
        ])
    }
}

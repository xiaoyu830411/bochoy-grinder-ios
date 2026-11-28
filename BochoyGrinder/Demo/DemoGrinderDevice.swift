import Foundation
import GrinderBLE

/// 演示设备：让 FakeTransport 表现得像一台真磨豆机。
/// - TF_ANGLE → BOOT=5：当前研磨度应用到目标值（回读校验因此通过）
/// - MT_RPM / XD_RPM：寄存器更新
/// - BOOT=3（智能启动）：立即 SYS=1，8 秒后自动 SYS=0（模拟智能自停）
/// - BOOT=4（停止）：立即 SYS=0
/// 仅用于模拟器演示与 UI 开发，不代表真实固件行为。
actor DemoGrinderDevice {

    private let transport: FakeTransport
    private var servo: UInt16 = 0
    private var motor: UInt16 = 0
    private var feed: UInt16 = 0
    private var pendingTarget: UInt16 = 0
    private var sessionEndTask: Task<Void, Never>?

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
            servo = pendingTarget
            await syncRegisters()
        case (.motorRPM, _):
            motor = value
            await syncRegisters()
        case (.feedRPM, _):
            feed = value
            await syncRegisters()
            if CommandLine.arguments.contains("-ui-testing-start-failure") {
                await transport.setWriteFailures([.bootSign])
            }
        case (.bootSign, 3):
            sessionEndTask?.cancel()
            await transport.simulateNotification(characteristic: .systemState, value: 1)
            sessionEndTask = Task { [transport] in
                try? await Task.sleep(nanoseconds: 8_000_000_000)
                guard !Task.isCancelled else { return }
                await transport.simulateNotification(characteristic: .systemState, value: 0)
            }
        case (.bootSign, 4):
            sessionEndTask?.cancel()
            await transport.simulateNotification(characteristic: .systemState, value: 0)
        default:
            break
        }
    }

    private func syncRegisters() async {
        await transport.setReadValues([.servoAngle: servo, .motorRPM: motor, .feedRPM: feed])
    }
}

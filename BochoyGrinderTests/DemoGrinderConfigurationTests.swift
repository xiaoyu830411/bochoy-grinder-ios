import XCTest
import GrinderBLE
@testable import BochoyGrinder

final class DemoGrinderConfigurationTests: XCTestCase {
    func test_defaultDemo_keepsEightSecondAutomaticStop() {
        XCTAssertEqual(DemoGrinderConfiguration.make(arguments: []).sessionDuration, .seconds(8))
    }

    func test_fastMultiStepDemo_shortensAutomaticStopAndPhysicalSession() {
        let configuration = DemoGrinderConfiguration.make(arguments: ["-ui-testing-multi-step-fast"])

        XCTAssertEqual(configuration.sessionDuration, .seconds(2))
        XCTAssertEqual(configuration.physicalSessionDuration, .seconds(2))
    }

    func test_secondStepPhysicalScript_requiresDedicatedLaunchArgument() {
        let configuration = DemoGrinderConfiguration.make(
            arguments: ["-ui-testing-multi-physical-second-step"]
        )

        XCTAssertTrue(configuration.startsSecondStepFromPhysicalButton)
    }

    func test_waitInterruptionScript_requiresDedicatedLaunchArgument() {
        let configuration = DemoGrinderConfiguration.make(
            arguments: ["-ui-testing-multi-interrupt-wait"]
        )

        XCTAssertTrue(configuration.interruptsFirstMultiStepWait)
    }
}

final class DemoGrinderDeviceScriptTests: XCTestCase {
    func test_secondStepPhysicalScript_startsOnlyAfterSecondParameterAdjustment() async throws {
        let transport = FakeTransport()
        let configuration = DemoGrinderConfiguration.make(arguments: [
            "-ui-testing-multi-step-fast", "-ui-testing-multi-physical-second-step"
        ])
        let device = DemoGrinderDevice(transport: transport, configuration: configuration)
        try await Task.sleep(for: .milliseconds(50))

        try await write(.targetAngle, 20, to: transport)
        try await write(.bootSign, 5, to: transport)
        try await Task.sleep(for: .milliseconds(700))
        let firstAdjustmentState = try await systemState(from: transport)
        XCTAssertEqual(firstAdjustmentState, 0)

        try await write(.targetAngle, 50, to: transport)
        try await write(.bootSign, 5, to: transport)
        try await Task.sleep(for: .milliseconds(650))

        let secondAdjustmentState = try await systemState(from: transport)
        XCTAssertEqual(secondAdjustmentState, 1, "第二步调整完成才模拟机身启动")
        withExtendedLifetime(device) {}
    }

    func test_waitInterruptionScript_startsPhysicalRunAfterFirstRealSession() async throws {
        let transport = FakeTransport()
        let configuration = DemoGrinderConfiguration.make(arguments: [
            "-ui-testing-multi-step-fast", "-ui-testing-multi-interrupt-wait"
        ])
        let device = DemoGrinderDevice(transport: transport, configuration: configuration)
        try await Task.sleep(for: .milliseconds(50))

        try await write(.bootSign, 3, to: transport)
        try await Task.sleep(for: .milliseconds(2_200))

        let interruptedState = try await systemState(from: transport)
        XCTAssertEqual(interruptedState, 1, "首次研磨回到空闲后脚本化机身运行")
        withExtendedLifetime(device) {}
    }

    func test_waitInterruptionScript_doesNotInterruptAgainAfterSecondRealSession() async throws {
        let transport = FakeTransport()
        var configuration = DemoGrinderConfiguration.make(arguments: [
            "-ui-testing-multi-step-fast", "-ui-testing-multi-interrupt-wait"
        ])
        configuration.sessionDuration = .milliseconds(20)
        let device = DemoGrinderDevice(transport: transport, configuration: configuration)
        try await Task.sleep(for: .milliseconds(50))

        try await write(.bootSign, 3, to: transport)
        try await Task.sleep(for: .milliseconds(150))
        let interruptedState = try await systemState(from: transport)
        XCTAssertEqual(interruptedState, 1)
        try await write(.bootSign, 4, to: transport)

        try await write(.bootSign, 3, to: transport)
        try await Task.sleep(for: .milliseconds(150))

        let finalState = try await systemState(from: transport)
        XCTAssertEqual(finalState, 0, "等待打断脚本只能消费一次，后续真实研磨应正常回到空闲")
        withExtendedLifetime(device) {}
    }

    private func write(
        _ characteristic: CrystalGATT.Characteristic, _ value: UInt16, to transport: FakeTransport
    ) async throws {
        try await transport.writeWithResponse(CrystalCodec.encode(value), to: characteristic)
    }

    private func systemState(from transport: FakeTransport) async throws -> UInt16 {
        let data = try await transport.read(.systemState)
        return try XCTUnwrap(CrystalCodec.decode(data))
    }
}

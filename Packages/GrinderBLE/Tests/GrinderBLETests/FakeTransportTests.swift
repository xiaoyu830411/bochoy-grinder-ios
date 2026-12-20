import XCTest
@testable import GrinderBLE

/// FakeTransport 是 App 预览、UI 测试与开发联调用的可脚本化传输层（DECISIONS.md §5 第 2 层）。
final class FakeTransportTests: XCTestCase {

    func test_recordsWriteOperations_withDecodedValue() async throws {
        let fake = FakeTransport()
        try await fake.writeWithResponse(CrystalCodec.encode(830), to: .targetAngle)
        let ops = await fake.snapshotOps()
        XCTAssertEqual(ops, [.write(.targetAngle, 830)])
    }

    func test_readReturnsScriptedValue() async throws {
        let fake = FakeTransport()
        await fake.setReadValues([.servoAngle: 830])
        let data = try await fake.read(.servoAngle)
        XCTAssertEqual(CrystalCodec.decode(data), 830)
    }

    func test_readDefaultsToZero_whenNotScripted() async throws {
        let fake = FakeTransport()
        let data = try await fake.read(.motorRPM)
        XCTAssertEqual(CrystalCodec.decode(data), 0)
    }

    func test_writeFailureInjection_throwsAfterRecording() async {
        let fake = FakeTransport()
        await fake.setWriteFailures([.motorRPM])
        do {
            try await fake.writeWithResponse(CrystalCodec.encode(1200), to: .motorRPM)
            XCTFail("应抛出注入的写失败")
        } catch {}
        let ops = await fake.snapshotOps()
        XCTAssertEqual(ops, [.write(.motorRPM, 1200)], "失败的写也要记录，便于断言设备侧时序")
    }

    func test_subscribeFailureInjection() async {
        let fake = FakeTransport()
        await fake.setSubscribeFailures([.systemState])
        do {
            try await fake.setNotify(true, for: .systemState)
            XCTFail("应抛出注入的订阅失败")
        } catch {}
    }

    func test_disconnectDuringRead_failsInsteadOfReturningRegisterValue() async {
        let fake = FakeTransport()
        await fake.setOnRead { _ in await fake.simulateDisconnect() }
        do {
            _ = try await fake.read(.systemState)
            XCTFail("读取途中断链不得返回寄存器值")
        } catch {
            XCTAssertEqual(error as? TransportError, .disconnected)
        }
    }

    func test_simulateDisconnect_rejectsSubsequentSubscription() async {
        let fake = FakeTransport()
        await fake.simulateDisconnect()
        do {
            try await fake.setNotify(true, for: .systemState)
            XCTFail("断链后的订阅必须失败")
        } catch {
            XCTAssertEqual(error as? TransportError, .disconnected)
        }
    }

    func test_simulateDisconnect_finishesNotificationStream() async {
        let fake = FakeTransport()
        let stream = await fake.notifications
        let finished = expectation(description: "通知流结束")
        let consumer = Task {
            for await _ in stream {}
            finished.fulfill()
        }
        await fake.simulateDisconnect()
        await fulfillment(of: [finished], timeout: 0.1)
        consumer.cancel()
    }

    func test_simulateDisconnect_rejectsSubsequentReadWithDisconnectedError() async {
        let fake = FakeTransport()
        await fake.simulateDisconnect()
        do {
            _ = try await fake.read(.systemState)
            XCTFail("断链后的读取必须失败")
        } catch {
            XCTAssertEqual(error as? TransportError, .disconnected)
        }
    }

    func test_reset_clearsOpsAndScripting() async throws {
        let fake = FakeTransport()
        await fake.setReadValues([.servoAngle: 830])
        _ = try await fake.read(.servoAngle)
        await fake.reset()
        let ops = await fake.snapshotOps()
        XCTAssertTrue(ops.isEmpty)
        let data = try await fake.read(.servoAngle)
        XCTAssertEqual(CrystalCodec.decode(data), 0, "reset 后脚本值清空")
    }
}

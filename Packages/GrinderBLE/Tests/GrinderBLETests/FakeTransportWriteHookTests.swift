import XCTest
@testable import GrinderBLE

/// FakeTransport 写命令钩子：演示设备脚本（DemoGrinderDevice）据此模拟真机对命令的反应。
final class FakeTransportWriteHookTests: XCTestCase {

    actor HookRecorder {
        private(set) var received: [(CrystalGATT.Characteristic, UInt16)] = []
        func record(_ c: CrystalGATT.Characteristic, _ v: UInt16) { received.append((c, v)) }
        func current() -> [(CrystalGATT.Characteristic, UInt16)] { received }
    }

    func test_onWriteHook_firesAfterSuccessfulWrite() async throws {
        let fake = FakeTransport()
        let recorder = HookRecorder()
        await fake.setOnWrite { characteristic, value in
            Task { await recorder.record(characteristic, value) }
        }
        try await fake.writeWithResponse(CrystalCodec.encode(3), to: .bootSign)
        try await Task.sleep(nanoseconds: 50_000_000)
        let received = await recorder.current()
        XCTAssertEqual(received.count, 1)
        XCTAssertEqual(received.first?.0, .bootSign)
        XCTAssertEqual(received.first?.1, 3)
    }

    func test_disconnectDuringDelayedWrite_doesNotInvokeDeviceHook() async {
        let fake = FakeTransport()
        let recorder = HookRecorder()
        await fake.setWriteDelayNanos(100_000_000)
        await fake.setOnWrite { characteristic, value in
            await recorder.record(characteristic, value)
        }
        let write = Task { try await fake.writeWithResponse(CrystalCodec.encode(3), to: .bootSign) }
        try? await Task.sleep(nanoseconds: 10_000_000)
        await fake.simulateDisconnect()
        _ = try? await write.value
        let received = await recorder.current()
        XCTAssertTrue(received.isEmpty)
    }

    func test_disconnectDuringWrite_reportsDisconnected() async {
        let fake = FakeTransport()
        await fake.setOnWrite { _, _ in await fake.simulateDisconnect() }
        do {
            try await fake.writeWithResponse(CrystalCodec.encode(3), to: .bootSign)
            XCTFail("写结果返回前断链必须报告失败")
        } catch {
            XCTAssertEqual(error as? TransportError, .disconnected)
        }
    }

    func test_simulateDisconnect_rejectedWriteDoesNotInvokeOnWriteHandler() async {
        let fake = FakeTransport()
        let recorder = HookRecorder()
        await fake.setOnWrite { characteristic, value in
            await recorder.record(characteristic, value)
        }
        await fake.simulateDisconnect()
        do {
            try await fake.writeWithResponse(CrystalCodec.encode(3), to: .bootSign)
            XCTFail("断链后的写入必须失败")
        } catch {
            XCTAssertEqual(error as? TransportError, .disconnected)
        }
        let received = await recorder.current()
        XCTAssertTrue(received.isEmpty)
    }

    func test_onWriteHook_doesNotFireOnInjectedFailure() async throws {
        let fake = FakeTransport()
        let recorder = HookRecorder()
        await fake.setOnWrite { characteristic, value in
            Task { await recorder.record(characteristic, value) }
        }
        await fake.setWriteFailures([.bootSign])
        _ = try? await fake.writeWithResponse(CrystalCodec.encode(3), to: .bootSign)
        try await Task.sleep(nanoseconds: 50_000_000)
        let received = await recorder.current()
        XCTAssertTrue(received.isEmpty, "ATT 层失败时设备未处理该写，钩子不得触发")
    }
}

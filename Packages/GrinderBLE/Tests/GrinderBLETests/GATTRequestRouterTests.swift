import XCTest
import os
@testable import GrinderBLE

/// 传输层请求路由：每个特征同时最多一个待响应写/读/订阅请求；
/// 读响应与通知的区分（有挂起读则为读响应，否则为通知）；断链失败所有挂起请求。
final class GATTRequestRouterTests: XCTestCase {

    private func makeRouter(
        onNotification: @escaping (CrystalGATT.Characteristic, Data) -> Void = { _, _ in }
    ) -> GATTRequestRouter {
        GATTRequestRouter(onNotification: onNotification)
    }

    func test_writeSuccess_resumes() async throws {
        let router = makeRouter()
        try await router.waitWrite(for: .bootSign) {
            router.handleWrite(.bootSign, error: nil)
        }
    }

    func test_writeError_propagates() async {
        let router = makeRouter()
        await assertThrowsTransportError(.disconnected) {
            try await router.waitWrite(for: .motorRPM) {
                router.handleWrite(.motorRPM, error: TransportError.disconnected)
            }
        }
    }

    func test_readSuccess_returnsBytes() async throws {
        let router = makeRouter()
        let data = try await router.waitRead(for: .systemState) {
            router.handleValue(.systemState, data: Data([0x00, 0x01]), error: nil)
        }
        XCTAssertEqual(data, Data([0x00, 0x01]))
    }

    func test_readError_propagates() async {
        let router = makeRouter()
        await assertThrowsTransportError(.disconnected) {
            _ = try await router.waitRead(for: .targetAngle) {
                router.handleValue(.targetAngle, data: nil, error: TransportError.disconnected)
            }
        }
    }

    func test_valueWithoutPendingRead_isNotification() async throws {
        let received = OSAllocatedUnfairLock<[(CrystalGATT.Characteristic, Data)]>(initialState: [])
        let router = makeRouter { c, data in
            received.withLock { $0.append((c, data)) }
        }
        router.handleValue(.systemState, data: Data([0x00, 0x01]), error: nil)
        XCTAssertEqual(received.withLock { $0 }.count, 1)
        XCTAssertEqual(received.withLock { $0 }.first?.0, .systemState)
    }

    func test_valueWithPendingRead_consumedByRead_notNotification() async throws {
        let received = OSAllocatedUnfairLock<Int>(initialState: 0)
        let router = makeRouter { _, _ in received.withLock { $0 += 1 } }
        let data = try await router.waitRead(for: .servoAngle) {
            router.handleValue(.servoAngle, data: Data([0x03, 0x3E]), error: nil)
        }
        XCTAssertEqual(data, Data([0x03, 0x3E]))
        XCTAssertEqual(received.withLock { $0 }, 0, "读响应不得同时作为通知广播")
    }

    func test_notifyState_successAndError() async throws {
        let router = makeRouter()
        try await router.waitNotify(for: .systemState) {
            router.handleNotifyState(.systemState, error: nil)
        }
        await assertThrowsTransportError(.disconnected) {
            try await router.waitNotify(for: .motorRPM) {
                router.handleNotifyState(.motorRPM, error: TransportError.disconnected)
            }
        }
    }

    func test_duplicateWrite_secondRegistrationThrows_firstStillCompletes() async throws {
        let router = makeRouter()
        let first = Task { try await router.waitWrite(for: .bootSign) {} }
        guard await waitForPending(1, in: router) else { return XCTFail("首个写请求未注册") }
        await assertThrowsTransportError(.duplicateRequest) {
            try await router.waitWrite(for: .bootSign) {}
        }
        router.handleWrite(.bootSign, error: nil)
        try await first.value
    }

    func test_callbackForCharacteristic_doesNotTouchOthers() async throws {
        let router = makeRouter()
        let writeTask = Task { try await router.waitWrite(for: .motorRPM) {} }
        guard await waitForPending(1, in: router) else { return XCTFail("写请求未注册") }
        router.handleWrite(.feedRPM, error: nil) // 无挂起请求：忽略
        router.handleWrite(.motorRPM, error: nil)
        try await writeTask.value
    }

    func test_close_failsAllPending() async {
        let router = makeRouter()
        let writeTask = Task { try await router.waitWrite(for: .bootSign) {} }
        let readTask = Task { try await router.waitRead(for: .systemState) {} }
        let notifyTask = Task { try await router.waitNotify(for: .servoAngle) {} }
        guard await waitForPending(3, in: router) else { return XCTFail("挂起请求未全部注册") }
        router.close(TransportError.disconnected)
        await assertThrowsTransportError(.disconnected) { try await writeTask.value }
        await assertThrowsTransportError(.disconnected) { _ = try await readTask.value }
        await assertThrowsTransportError(.disconnected) { try await notifyTask.value }
    }

    func test_registerAfterClose_throwsImmediately() async {
        let router = makeRouter()
        router.close(TransportError.disconnected)
        await assertThrowsTransportError(.disconnected) {
            try await router.waitWrite(for: .bootSign) {}
        }
    }

    func test_lateCallbacksAfterClose_ignored() async {
        let received = OSAllocatedUnfairLock<Int>(initialState: 0)
        let router = makeRouter { _, _ in received.withLock { $0 += 1 } }
        router.close(TransportError.disconnected)
        router.handleWrite(CrystalGATT.Characteristic.bootSign, error: nil)
        router.handleValue(CrystalGATT.Characteristic.systemState, data: Data([0x00, 0x00]), error: nil)
        router.handleNotifyState(CrystalGATT.Characteristic.systemState, error: nil)
        XCTAssertEqual(received.withLock { $0 }, 0, "断链后不得再发布通知（§7）")
    }

    func test_readWithoutCallback_failsWithTimeoutWithinFiveSeconds() async {
        let router = makeRouter()
        let observed = OSAllocatedUnfairLock<TransportError?>(initialState: nil)
        let task = Task {
            do {
                _ = try await router.waitRead(for: .systemState) {}
            } catch let error as TransportError {
                observed.withLock { $0 = error }
            } catch {
                XCTFail("错误类型不符：\(error)")
            }
        }
        try? await Task.sleep(nanoseconds: 5_500_000_000)
        XCTAssertEqual(observed.withLock { $0 }, .timeout, "无响应读取必须在5秒内失败")
        router.close(TransportError.disconnected)
        await task.value
    }

    func test_writeWithoutCallback_failsWithTimeoutWithinFiveSeconds() async {
        let router = makeRouter()
        let observed = OSAllocatedUnfairLock<TransportError?>(initialState: nil)
        let task = Task {
            do {
                try await router.waitWrite(for: .bootSign) {}
            } catch let error as TransportError {
                observed.withLock { $0 = error }
            } catch {
                XCTFail("错误类型不符：\(error)")
            }
        }
        try? await Task.sleep(nanoseconds: 5_500_000_000)
        XCTAssertEqual(observed.withLock { $0 }, .timeout, "无响应写入必须在5秒内失败")
        router.close(TransportError.disconnected)
        await task.value
    }

    private func waitForPending(_ count: Int, in router: GATTRequestRouter) async -> Bool {
        for _ in 0..<10_000 {
            if router.pendingCount >= count { return true }
            await Task.yield()
        }
        return false
    }

    private func assertThrowsTransportError(
        _ expected: TransportError,
        _ work: () async throws -> Void
    ) async {
        do {
            try await work()
            XCTFail("应当抛出 \(expected)")
        } catch let error as TransportError {
            XCTAssertEqual(error, expected)
        } catch {
            XCTFail("错误类型不符：\(error)")
        }
    }
}

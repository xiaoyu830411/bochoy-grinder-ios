import XCTest
import os
@testable import GrinderBLE

/// 传输层请求路由：每个特征同时最多一个待响应写/读/订阅请求；
/// 读响应与通知的区分（有挂起读则为读响应，否则为通知）；断链失败所有挂起请求。
final class GATTRequestRouterTests: XCTestCase {

    private func makeRouter(
        onNotification: @escaping (CrystalGATT.Characteristic, Data) -> Void = { _, _ in },
        timeout: Duration = .seconds(5),
        sleep: @escaping @Sendable (Duration) async throws -> Void = { try await Task.sleep(for: $0) }
    ) -> GATTRequestRouter {
        GATTRequestRouter(onNotification: onNotification, timeout: timeout, sleep: sleep)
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

    func test_duplicateRead_keepsFirstRequestAndItsTimeoutTimer() async {
        let timer = ManualTimer()
        let router = makeRouter(sleep: timer.sleep)
        let first = Task { try await router.waitRead(for: .systemState) {} }
        guard await waitForPending(1, in: router) else { return XCTFail("首次读取未注册") }

        await assertThrowsTransportError(.duplicateRequest) {
            _ = try await router.waitRead(for: .systemState) {}
        }

        XCTAssertEqual(timer.cancelledCount, 0, "重复登记不得取消首请求的定时器")
        XCTAssertEqual(router.pendingCount, 1, "重复登记不得清除首请求")
        timer.fire(0)
        await assertThrowsTransportError(.timeout) { _ = try await first.value }
        timer.resumeAll()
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

    func test_close_cancelsReadWriteAndNotifyTimeoutTasks() async {
        let timer = ManualTimer()
        let router = makeRouter(sleep: timer.sleep)
        let writeTask = Task { try await router.waitWrite(for: .bootSign) {} }
        let readTask = Task { try await router.waitRead(for: .systemState) {} }
        let notifyTask = Task { try await router.waitNotify(for: .servoAngle) {} }
        guard await waitForPending(3, in: router) else { return XCTFail("挂起请求未全部注册") }

        router.close(TransportError.disconnected)
        await assertThrowsTransportError(.disconnected) { try await writeTask.value }
        await assertThrowsTransportError(.disconnected) { _ = try await readTask.value }
        await assertThrowsTransportError(.disconnected) { try await notifyTask.value }
        for _ in 0..<10_000 where timer.cancelledCount < 3 { await Task.yield() }

        XCTAssertEqual(timer.cancelledCount, 3, "断连必须取消读、写、订阅各自的超时任务")
        timer.resumeAll()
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

    func test_immediatelyExpiringSleep_timesOutRegisteredRead() async {
        let router = makeRouter(sleep: { _ in })

        await assertThrowsTransportError(.timeout) {
            _ = try await router.waitRead(for: .systemState) {}
        }
        XCTAssertEqual(router.pendingCount, 0)
    }

    func test_defaultTimeout_isFiveSeconds() async {
        let timer = ManualTimer()
        let router = makeRouter(sleep: timer.sleep)
        let read = Task { try await router.waitRead(for: .systemState) {} }
        for _ in 0..<10_000 where timer.durations.isEmpty { await Task.yield() }

        XCTAssertEqual(timer.durations, [.seconds(5)])
        router.close(TransportError.disconnected)
        _ = try? await read.value
        timer.resumeAll()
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

    func test_notifyWithoutCallback_failsWithTimeoutWithinFiveSeconds() async {
        let router = makeRouter()
        let observed = OSAllocatedUnfairLock<TransportError?>(initialState: nil)
        let task = Task {
            do {
                try await router.waitNotify(for: .systemState) {}
            } catch let error as TransportError {
                observed.withLock { $0 = error }
            } catch {
                XCTFail("错误类型不符：\(error)")
            }
        }
        try? await Task.sleep(nanoseconds: 5_500_000_000)
        XCTAssertEqual(observed.withLock { $0 }, .timeout, "无响应订阅必须在5秒内失败")
        router.close(TransportError.disconnected)
        await task.value
    }

    func test_lateNotifyCallbackAfterTimeout_doesNotCompleteNextRequest() async {
        let router = makeRouter()
        let first = Task { try await router.waitNotify(for: .systemState) {} }
        guard await waitForPending(1, in: router) else { return XCTFail("首个订阅未注册") }
        try? await Task.sleep(nanoseconds: 5_500_000_000)
        await assertThrowsTransportError(.timeout) { try await first.value }

        let second = Task { try await router.waitNotify(for: .systemState) {} }
        guard await waitForPending(1, in: router) else { return XCTFail("第二次订阅未注册") }
        router.handleNotifyState(.systemState, error: nil) // 第一次请求的迟到回调
        try? await Task.sleep(for: .milliseconds(20))

        XCTAssertEqual(router.pendingCount, 1, "迟到回调不得完成下一次订阅")
        router.close(TransportError.disconnected)
        _ = try? await second.value
    }

    func test_completedRead_staleTimerDoesNotTimeoutNextReadOnSameCharacteristic() async throws {
        let timer = ManualTimer()
        let router = makeRouter(sleep: timer.sleep)
        let first = Task { try await router.waitRead(for: .systemState) {} }
        guard await waitForPending(1, in: router) else { return XCTFail("首次读取未注册") }
        router.handleValue(.systemState, data: Data([0, 0]), error: nil)
        let firstData = try await first.value
        XCTAssertEqual(firstData, Data([0, 0]))

        let second = Task { try await router.waitRead(for: .systemState) {} }
        guard await waitForPending(1, in: router) else { return XCTFail("第二次读取未注册") }
        timer.fire(0)
        try? await Task.sleep(for: .milliseconds(20))

        XCTAssertEqual(router.pendingCount, 1, "旧定时器不得结束后续读取")
        router.handleValue(.systemState, data: Data([0, 1]), error: nil)
        do {
            let secondData = try await second.value
            XCTAssertEqual(secondData, Data([0, 1]))
        } catch {
            XCTFail("后续读取被旧定时器误杀：\(error)")
        }
        timer.resumeAll()
    }

    func test_completedWrite_staleTimerDoesNotTimeoutNextWriteOnSameCharacteristic() async throws {
        let timer = ManualTimer()
        let router = makeRouter(sleep: timer.sleep)
        let first = Task { try await router.waitWrite(for: .bootSign) {} }
        guard await waitForPending(1, in: router) else { return XCTFail("首次写入未注册") }
        router.handleWrite(.bootSign, error: nil)
        try await first.value

        let second = Task { try await router.waitWrite(for: .bootSign) {} }
        guard await waitForPending(1, in: router) else { return XCTFail("第二次写入未注册") }
        timer.fire(0)
        try? await Task.sleep(for: .milliseconds(20))

        XCTAssertEqual(router.pendingCount, 1, "旧定时器不得结束后续写入")
        router.handleWrite(.bootSign, error: nil)
        do {
            try await second.value
        } catch {
            XCTFail("后续写入被旧定时器误杀：\(error)")
        }
        timer.resumeAll()
    }

    func test_completedNotify_staleTimerDoesNotTimeoutOrSwallowNextNotifyOnSameCharacteristic() async throws {
        let timer = ManualTimer()
        let router = makeRouter(sleep: timer.sleep)
        let first = Task { try await router.waitNotify(for: .systemState) {} }
        guard await waitForPending(1, in: router) else { return XCTFail("首次订阅未注册") }
        router.handleNotifyState(.systemState, error: nil)
        try await first.value

        let second = Task { try await router.waitNotify(for: .systemState) {} }
        guard await waitForPending(1, in: router) else { return XCTFail("第二次订阅未注册") }
        timer.fire(0)
        try? await Task.sleep(for: .milliseconds(20))

        XCTAssertEqual(router.pendingCount, 1, "旧定时器不得结束后续订阅")
        router.handleNotifyState(.systemState, error: nil)
        do {
            try await second.value
        } catch {
            XCTFail("后续订阅被旧定时器误杀或吞掉：\(error)")
        }
        timer.resumeAll()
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

private final class ManualTimer: @unchecked Sendable {
    private struct Entry {
        let duration: Duration
        var continuation: CheckedContinuation<Void, any Error>?
        var isCancelled = false
    }

    private let lock = NSLock()
    private var entries: [Entry] = []

    func sleep(_ duration: Duration) async throws {
        let registeredIndex = OSAllocatedUnfairLock<Int?>(initialState: nil)
        try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { continuation in
                let index = register(continuation, duration: duration)
                registeredIndex.withLock { $0 = index }
                if Task.isCancelled { cancel(index) }
            }
        } onCancel: {
            if let index = registeredIndex.withLock({ $0 }) { cancel(index) }
        }
    }

    var cancelledCount: Int {
        lock.lock()
        defer { lock.unlock() }
        return entries.count(where: \.isCancelled)
    }

    var durations: [Duration] {
        lock.lock()
        defer { lock.unlock() }
        return entries.map(\.duration)
    }

    func fire(_ index: Int) {
        lock.lock()
        let continuation = entries.indices.contains(index) ? entries[index].continuation : nil
        if entries.indices.contains(index) { entries[index].continuation = nil }
        lock.unlock()
        continuation?.resume()
    }

    func resumeAll() {
        lock.lock()
        let continuations = entries.compactMap(\.continuation)
        for index in entries.indices { entries[index].continuation = nil }
        lock.unlock()
        for continuation in continuations { continuation.resume(throwing: CancellationError()) }
    }

    private func register(_ continuation: CheckedContinuation<Void, any Error>, duration: Duration) -> Int {
        lock.lock()
        entries.append(Entry(duration: duration, continuation: continuation))
        let index = entries.index(before: entries.endIndex)
        lock.unlock()
        return index
    }

    private func cancel(_ index: Int) {
        lock.lock()
        if entries.indices.contains(index) { entries[index].isCancelled = true }
        lock.unlock()
    }
}

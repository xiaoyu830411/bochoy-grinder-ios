import Foundation
import os

/// GATT 请求路由（内部，纯 Swift 可测）：挂起请求注册与 CoreBluetooth 回调的匹配。
/// - 每个特征的写/读/订阅同时最多一个挂起请求（写由上层串行队列保证不并发，此处兜底）。
/// - `didUpdateValueFor` 二义性：有挂起读则为读响应，否则为通知。
/// - `close` 后失败所有挂起请求、拒绝新注册、忽略迟到回调（断链后不再发布通知，§7）。
final class GATTRequestRouter: @unchecked Sendable {

    private enum Slot {
        case write, read, notify
    }

    private struct Pending {
        var write: CheckedContinuation<Void, any Error>?
        var writeID: UInt64?
        var writeTimeoutTask: Task<Void, Never>?
        var read: CheckedContinuation<Data, any Error>?
        var readID: UInt64?
        var readTimeoutTask: Task<Void, Never>?
        var notify: CheckedContinuation<Void, any Error>?
        var notifyID: UInt64?
        var notifyTimeoutTask: Task<Void, Never>?
    }

    private let lock = NSLock()
    private var nextRequestID: UInt64 = 0
    private var pending: [CrystalGATT.Characteristic: Pending] = [:]
    private var timedOutNotifyCharacteristics: Set<CrystalGATT.Characteristic> = []
    private var closedError: (any Error)?
    private let onNotification: (CrystalGATT.Characteristic, Data) -> Void
    private let timeoutDuration: Duration
    private let sleep: @Sendable (Duration) async throws -> Void

    init(
        onNotification: @escaping (CrystalGATT.Characteristic, Data) -> Void,
        timeout: Duration = .seconds(5),
        sleep: @escaping @Sendable (Duration) async throws -> Void = { try await Task.sleep(for: $0) }
    ) {
        self.onNotification = onNotification
        self.timeoutDuration = timeout
        self.sleep = sleep
    }

    var pendingCount: Int {
        lock.lock()
        defer { lock.unlock() }
        return pending.values.reduce(0) { count, entry in
            count + (entry.write != nil ? 1 : 0) + (entry.read != nil ? 1 : 0) + (entry.notify != nil ? 1 : 0)
        }
    }

    func waitWrite(
        for characteristic: CrystalGATT.Characteristic,
        perform: () -> Void
    ) async throws {
        try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, any Error>) in
            let id: UInt64
            do { id = try register(continuation, for: characteristic, slot: .write) } catch {
                continuation.resume(throwing: error)
                return
            }
            let timeoutTask = scheduleTimeout(for: characteristic, slot: .write, id: id)
            attachWriteTimeoutTask(timeoutTask, for: characteristic, id: id)
            perform()
        }
    }

    func waitRead(
        for characteristic: CrystalGATT.Characteristic,
        perform: () -> Void
    ) async throws -> Data {
        try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Data, any Error>) in
            let id: UInt64
            do { id = try register(continuation, for: characteristic, slot: .read) } catch {
                continuation.resume(throwing: error)
                return
            }
            let timeoutTask = scheduleTimeout(for: characteristic, slot: .read, id: id)
            attachReadTimeoutTask(timeoutTask, for: characteristic, id: id)
            perform()
        }
    }

    func waitNotify(
        for characteristic: CrystalGATT.Characteristic,
        perform: () -> Void
    ) async throws {
        try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, any Error>) in
            let id: UInt64
            do { id = try register(continuation, for: characteristic, slot: .notify) } catch {
                continuation.resume(throwing: error)
                return
            }
            let timeoutTask = scheduleTimeout(for: characteristic, slot: .notify, id: id)
            attachNotifyTimeoutTask(timeoutTask, for: characteristic, id: id)
            perform()
        }
    }

    private func scheduleTimeout(
        for characteristic: CrystalGATT.Characteristic, slot: Slot, id: UInt64? = nil
    ) -> Task<Void, Never> {
        Task { [weak self, sleep, timeout = timeoutDuration] in
            try? await sleep(timeout)
            self?.timeout(characteristic, slot: slot, id: id)
        }
    }

    private func attachNotifyTimeoutTask(
        _ task: Task<Void, Never>, for characteristic: CrystalGATT.Characteristic, id: UInt64
    ) {
        lock.lock()
        if closedError == nil, pending[characteristic]?.notifyID == id {
            pending[characteristic]?.notifyTimeoutTask = task
            lock.unlock()
        } else {
            lock.unlock()
            task.cancel()
        }
    }

    private func attachWriteTimeoutTask(
        _ task: Task<Void, Never>, for characteristic: CrystalGATT.Characteristic, id: UInt64
    ) {
        lock.lock()
        if closedError == nil, pending[characteristic]?.writeID == id {
            pending[characteristic]?.writeTimeoutTask = task
            lock.unlock()
        } else {
            lock.unlock()
            task.cancel()
        }
    }

    private func attachReadTimeoutTask(
        _ task: Task<Void, Never>, for characteristic: CrystalGATT.Characteristic, id: UInt64
    ) {
        lock.lock()
        if closedError == nil, pending[characteristic]?.readID == id {
            pending[characteristic]?.readTimeoutTask = task
            lock.unlock()
        } else {
            lock.unlock()
            task.cancel()
        }
    }

    private func timeout(_ characteristic: CrystalGATT.Characteristic, slot: Slot, id: UInt64? = nil) {
        lock.lock()
        guard closedError == nil else { lock.unlock(); return }
        switch slot {
        case .write:
            if let id, pending[characteristic]?.writeID != id {
                lock.unlock()
                return
            }
            let continuation = pending[characteristic]?.write
            let timeoutTask = pending[characteristic]?.writeTimeoutTask
            pending[characteristic]?.write = nil
            pending[characteristic]?.writeID = nil
            pending[characteristic]?.writeTimeoutTask = nil
            lock.unlock()
            timeoutTask?.cancel()
            continuation?.resume(throwing: TransportError.timeout)
        case .read:
            if let id, pending[characteristic]?.readID != id {
                lock.unlock()
                return
            }
            let continuation = pending[characteristic]?.read
            let timeoutTask = pending[characteristic]?.readTimeoutTask
            pending[characteristic]?.read = nil
            pending[characteristic]?.readID = nil
            pending[characteristic]?.readTimeoutTask = nil
            lock.unlock()
            timeoutTask?.cancel()
            continuation?.resume(throwing: TransportError.timeout)
        case .notify:
            if let id, pending[characteristic]?.notifyID != id {
                lock.unlock()
                return
            }
            let continuation = pending[characteristic]?.notify
            let timeoutTask = pending[characteristic]?.notifyTimeoutTask
            pending[characteristic]?.notify = nil
            pending[characteristic]?.notifyID = nil
            pending[characteristic]?.notifyTimeoutTask = nil
            if continuation != nil { timedOutNotifyCharacteristics.insert(characteristic) }
            lock.unlock()
            timeoutTask?.cancel()
            continuation?.resume(throwing: TransportError.timeout)
        }
    }

    private func checkWritable(_ characteristic: CrystalGATT.Characteristic, slot: Slot) throws -> Pending {
        if let closedError { throw closedError }
        let entry = pending[characteristic] ?? Pending()
        switch slot {
        case .write: if entry.write != nil { throw TransportError.duplicateRequest }
        case .read: if entry.read != nil { throw TransportError.duplicateRequest }
        case .notify: if entry.notify != nil { throw TransportError.duplicateRequest }
        }
        return entry
    }

    private func register(
        _ continuation: CheckedContinuation<Void, any Error>,
        for characteristic: CrystalGATT.Characteristic,
        slot: Slot
    ) throws -> UInt64 {
        lock.lock()
        defer { lock.unlock() }
        var entry = try checkWritable(characteristic, slot: slot)
        nextRequestID += 1
        let id = nextRequestID
        switch slot {
        case .write:
            entry.write = continuation
            entry.writeID = id
        case .notify:
            entry.notify = continuation
            entry.notifyID = id
        case .read: preconditionFailure("读请求须使用 Data 续体注册")
        }
        pending[characteristic] = entry
        return id
    }

    private func register(
        _ continuation: CheckedContinuation<Data, any Error>,
        for characteristic: CrystalGATT.Characteristic,
        slot: Slot
    ) throws -> UInt64 {
        lock.lock()
        defer { lock.unlock() }
        var entry = try checkWritable(characteristic, slot: slot)
        nextRequestID += 1
        let id = nextRequestID
        entry.read = continuation
        entry.readID = id
        pending[characteristic] = entry
        return id
    }

    func handleWrite(_ characteristic: CrystalGATT.Characteristic, error: (any Error)?) {
        lock.lock()
        guard closedError == nil else { lock.unlock(); return }
        let continuation = pending[characteristic]?.write
        let timeoutTask = pending[characteristic]?.writeTimeoutTask
        pending[characteristic]?.write = nil
        pending[characteristic]?.writeID = nil
        pending[characteristic]?.writeTimeoutTask = nil
        lock.unlock()
        timeoutTask?.cancel()
        if let error { continuation?.resume(throwing: error) } else { continuation?.resume() }
    }

    func handleValue(_ characteristic: CrystalGATT.Characteristic, data: Data?, error: (any Error)?) {
        lock.lock()
        guard closedError == nil else { lock.unlock(); return }
        let readContinuation = pending[characteristic]?.read
        let readTimeoutTask = pending[characteristic]?.readTimeoutTask
        if readContinuation != nil {
            pending[characteristic]?.read = nil
            pending[characteristic]?.readID = nil
            pending[characteristic]?.readTimeoutTask = nil
        }
        lock.unlock()
        if let readContinuation {
            readTimeoutTask?.cancel()
            if let error { readContinuation.resume(throwing: error) } else { readContinuation.resume(returning: data ?? Data()) }
        } else if error == nil, let data {
            onNotification(characteristic, data)
        }
    }

    func handleNotifyState(_ characteristic: CrystalGATT.Characteristic, error: (any Error)?) {
        lock.lock()
        guard closedError == nil else { lock.unlock(); return }
        if timedOutNotifyCharacteristics.remove(characteristic) != nil {
            lock.unlock()
            return // 上一次超时请求的迟到回调，不属于当前请求
        }
        let continuation = pending[characteristic]?.notify
        let timeoutTask = pending[characteristic]?.notifyTimeoutTask
        pending[characteristic]?.notify = nil
        pending[characteristic]?.notifyID = nil
        pending[characteristic]?.notifyTimeoutTask = nil
        lock.unlock()
        timeoutTask?.cancel()
        if let error { continuation?.resume(throwing: error) } else { continuation?.resume() }
    }

    func close(_ error: any Error) {
        lock.lock()
        closedError = error
        let entries = pending
        pending.removeAll()
        lock.unlock()
        for entry in entries.values {
            entry.writeTimeoutTask?.cancel()
            entry.readTimeoutTask?.cancel()
            entry.notifyTimeoutTask?.cancel()
            entry.write?.resume(throwing: error)
            entry.read?.resume(throwing: error)
            entry.notify?.resume(throwing: error)
        }
    }
}

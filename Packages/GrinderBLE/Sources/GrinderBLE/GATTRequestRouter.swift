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
        var read: CheckedContinuation<Data, any Error>?
        var notify: CheckedContinuation<Void, any Error>?
    }

    private let lock = NSLock()
    private var pending: [CrystalGATT.Characteristic: Pending] = [:]
    private var closedError: (any Error)?
    private let onNotification: (CrystalGATT.Characteristic, Data) -> Void

    init(onNotification: @escaping (CrystalGATT.Characteristic, Data) -> Void) {
        self.onNotification = onNotification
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
            do { try register(continuation, for: characteristic, slot: .write) } catch {
                continuation.resume(throwing: error)
                return
            }
            scheduleTimeout(for: characteristic, slot: .write)
            perform()
        }
    }

    func waitRead(
        for characteristic: CrystalGATT.Characteristic,
        perform: () -> Void
    ) async throws -> Data {
        try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Data, any Error>) in
            do { try register(continuation, for: characteristic, slot: .read) } catch {
                continuation.resume(throwing: error)
                return
            }
            scheduleTimeout(for: characteristic, slot: .read)
            perform()
        }
    }

    func waitNotify(
        for characteristic: CrystalGATT.Characteristic,
        perform: () -> Void
    ) async throws {
        try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, any Error>) in
            do { try register(continuation, for: characteristic, slot: .notify) } catch {
                continuation.resume(throwing: error)
                return
            }
            perform()
        }
    }

    private func scheduleTimeout(for characteristic: CrystalGATT.Characteristic, slot: Slot) {
        Task { [weak self] in
            try? await Task.sleep(nanoseconds: 5_000_000_000)
            self?.timeout(characteristic, slot: slot)
        }
    }

    private func timeout(_ characteristic: CrystalGATT.Characteristic, slot: Slot) {
        lock.lock()
        guard closedError == nil else { lock.unlock(); return }
        switch slot {
        case .write:
            let continuation = pending[characteristic]?.write
            pending[characteristic]?.write = nil
            lock.unlock()
            continuation?.resume(throwing: TransportError.timeout)
        case .read:
            let continuation = pending[characteristic]?.read
            pending[characteristic]?.read = nil
            lock.unlock()
            continuation?.resume(throwing: TransportError.timeout)
        case .notify:
            lock.unlock()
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
    ) throws {
        lock.lock()
        defer { lock.unlock() }
        var entry = try checkWritable(characteristic, slot: slot)
        switch slot {
        case .write: entry.write = continuation
        case .notify: entry.notify = continuation
        case .read: preconditionFailure("读请求须使用 Data 续体注册")
        }
        pending[characteristic] = entry
    }

    private func register(
        _ continuation: CheckedContinuation<Data, any Error>,
        for characteristic: CrystalGATT.Characteristic,
        slot: Slot
    ) throws {
        lock.lock()
        defer { lock.unlock() }
        var entry = try checkWritable(characteristic, slot: slot)
        entry.read = continuation
        pending[characteristic] = entry
    }

    func handleWrite(_ characteristic: CrystalGATT.Characteristic, error: (any Error)?) {
        lock.lock()
        guard closedError == nil else { lock.unlock(); return }
        let continuation = pending[characteristic]?.write
        pending[characteristic]?.write = nil
        lock.unlock()
        if let error { continuation?.resume(throwing: error) } else { continuation?.resume() }
    }

    func handleValue(_ characteristic: CrystalGATT.Characteristic, data: Data?, error: (any Error)?) {
        lock.lock()
        guard closedError == nil else { lock.unlock(); return }
        let readContinuation = pending[characteristic]?.read
        if readContinuation != nil { pending[characteristic]?.read = nil }
        lock.unlock()
        if let readContinuation {
            if let error { readContinuation.resume(throwing: error) } else { readContinuation.resume(returning: data ?? Data()) }
        } else if error == nil, let data {
            onNotification(characteristic, data)
        }
    }

    func handleNotifyState(_ characteristic: CrystalGATT.Characteristic, error: (any Error)?) {
        lock.lock()
        guard closedError == nil else { lock.unlock(); return }
        let continuation = pending[characteristic]?.notify
        pending[characteristic]?.notify = nil
        lock.unlock()
        if let error { continuation?.resume(throwing: error) } else { continuation?.resume() }
    }

    func close(_ error: any Error) {
        lock.lock()
        closedError = error
        let entries = pending
        pending.removeAll()
        lock.unlock()
        for entry in entries.values {
            entry.write?.resume(throwing: error)
            entry.read?.resume(throwing: error)
            entry.notify?.resume(throwing: error)
        }
    }
}

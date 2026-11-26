import Foundation

/// 线程安全的泛型广播器：支持多个消费者（控制器、UI、日志）同时监听。
/// 与 actor 隔离解耦，CoreBluetooth 真实传输层复用同一实现。
final class Broadcaster<Element: Sendable>: @unchecked Sendable {

    private let lock = NSLock()
    private var continuations: [UUID: AsyncStream<Element>.Continuation] = [:]

    var stream: AsyncStream<Element> {
        AsyncStream { continuation in
            let id = UUID()
            lock.lock()
            continuations[id] = continuation
            lock.unlock()
            continuation.onTermination = { [weak self] _ in
                guard let self else { return }
                self.lock.lock()
                self.continuations.removeValue(forKey: id)
                self.lock.unlock()
            }
        }
    }

    func yield(_ element: Element) {
        lock.lock()
        let all = Array(continuations.values)
        lock.unlock()
        for continuation in all {
            continuation.yield(element)
        }
    }

    func finish() {
        lock.lock()
        let all = Array(continuations.values)
        continuations.removeAll()
        lock.unlock()
        for continuation in all {
            continuation.finish()
        }
    }
}

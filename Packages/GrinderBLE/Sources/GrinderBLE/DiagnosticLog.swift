import Foundation

private final class LockedDiagnosticEntries: @unchecked Sendable {
    private let capacity: Int
    private let lock = NSLock()
    private var buffer: [DiagnosticLog.Entry] = []

    init(capacity: Int) {
        self.capacity = capacity
    }

    func append(_ entry: DiagnosticLog.Entry) {
        lock.withLock {
            buffer.append(entry)
            if buffer.count > capacity {
                buffer.removeFirst(buffer.count - capacity)
            }
        }
    }

    func snapshot() -> [DiagnosticLog.Entry] { lock.withLock { buffer } }

    func clear() { lock.withLock { buffer = [] } }
}

/// 本地诊断日志（DECISIONS.md §5）：环形缓冲 + 可导出文本，真机排障必需。
public actor DiagnosticLog {

    public enum Level: String, Sendable {
        case debug, info, warning, error

        var label: String { rawValue.uppercased() }
    }

    public struct Entry: Equatable, Sendable {
        public let timestamp: Date
        public let category: String
        public let level: Level
        public let message: String
    }

    private let storage: LockedDiagnosticEntries

    public init(capacity: Int = 1000) {
        storage = LockedDiagnosticEntries(capacity: capacity)
    }

    public func log(_ level: Level, category: String, message: String, at: Date = Date()) {
        storage.append(Entry(timestamp: at, category: category, level: level, message: message))
    }

    /// CoreBluetooth 同步回调也能写入；返回后立即可由导出读取，不经过异步任务。
    public nonisolated func logSync(_ level: Level, category: String, message: String, at: Date = Date()) {
        storage.append(Entry(timestamp: at, category: category, level: level, message: message))
    }

    public func entries() -> [Entry] { storage.snapshot() }

    /// 每行一条：`ISO8601 [LEVEL] category: message`。
    public func export() -> String {
        let formatter = ISO8601DateFormatter()
        return storage.snapshot().map { entry in
            "\(formatter.string(from: entry.timestamp)) [\(entry.level.label)] \(entry.category): \(entry.message)\n"
        }.joined()
    }

    public func clear() {
        storage.clear()
    }
}

import Foundation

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

    private let capacity: Int
    private var buffer: [Entry] = []

    public init(capacity: Int = 1000) {
        self.capacity = capacity
    }

    public func log(_ level: Level, category: String, message: String, at: Date = Date()) {
        buffer.append(Entry(timestamp: at, category: category, level: level, message: message))
        if buffer.count > capacity {
            buffer.removeFirst(buffer.count - capacity)
        }
    }

    public func entries() -> [Entry] { buffer }

    /// 每行一条：`ISO8601 [LEVEL] category: message`。
    public func export() -> String {
        let formatter = ISO8601DateFormatter()
        return buffer.map { entry in
            "\(formatter.string(from: entry.timestamp)) [\(entry.level.label)] \(entry.category): \(entry.message)\n"
        }.joined()
    }

    public func clear() {
        buffer = []
    }
}

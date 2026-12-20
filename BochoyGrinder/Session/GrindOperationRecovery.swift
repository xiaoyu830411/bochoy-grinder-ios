import Foundation

/// 命令完成后的结果检查节奏；只记录完整检查，不代表设备已经执行或停止。
struct ResultCheckSchedule {
    enum NextCheck: Equatable {
        case retry(after: Duration)
        case failed
    }

    private(set) var consecutiveFailures = 0

    func delayBeforeFirstCheck(requiresReconnect: Bool) -> Duration {
        requiresReconnect ? .zero : .milliseconds(300)
    }

    mutating func recordSuccessfulCheck() {
        consecutiveFailures = 0
    }

    mutating func recordFailedCheck(requiresReconnect: Bool) -> NextCheck {
        consecutiveFailures += 1
        guard consecutiveFailures < 3 else { return .failed }
        guard requiresReconnect else { return .retry(after: .milliseconds(300)) }
        return .retry(after: .seconds(consecutiveFailures))
    }
}

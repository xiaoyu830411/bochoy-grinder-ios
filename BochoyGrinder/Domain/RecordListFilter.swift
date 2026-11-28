import Foundation

/// 当前有效由每份配置最新一条记录的开始时间推导，不持久化 current 指针。
enum RecordCurrency {
    static func currentIDs(in records: [GrindRecord]) -> Set<UUID> {
        var latest: [UUID: GrindRecord] = [:]
        for record in records {
            guard let configID = record.configId else { continue }
            if let existing = latest[configID], existing.startedAt >= record.startedAt { continue }
            latest[configID] = record
        }
        return Set(latest.values.map(\.id))
    }
}

/// 记录卡片的五颗星展示：true = 黄色实心，false = 浅灰星。
enum RecordRatingStars {
    static func stars(for rating: Int) -> [Bool] {
        (1...5).map { $0 <= rating }
    }
}

/// 记录列表筛选：全部 / 待补。
enum RecordListFilter: CaseIterable {
    case all
    case pending

    func apply(to records: [GrindRecord]) -> [GrindRecord] {
        switch self {
        case .all: records
        case .pending: records.filter(\.pending)
        }
    }
}

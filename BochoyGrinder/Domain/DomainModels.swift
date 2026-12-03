import Foundation
import SwiftData

/// 旧数据的饮品类型仅为兼容保留；界面只编辑名称，不再要求选择类型。
enum DrinkType: String, CaseIterable, Sendable {
    case espresso, pourover, coldBrew, other
}

@Model
final class Drink {
    var id: UUID
    var name: String
    var typeRaw: String
    var sortOrder: Int
    var defaultIconRaw: String?
    var customIconPath: String?

    init(id: UUID = UUID(), name: String, type: DrinkType, sortOrder: Int) {
        self.id = id
        self.name = name
        self.typeRaw = type.rawValue
        self.sortOrder = sortOrder
        self.defaultIconRaw = nil
        self.customIconPath = nil
    }

    var icon: DrinkIconReference? {
        if let customIconPath { return .custom(customIconPath) }
        if let defaultIconRaw, let selected = DrinkDefaultImage(rawValue: defaultIconRaw) {
            return .bundled(selected)
        }
        return DrinkDefaultImage.matching(name: name).map { .bundled($0) }
    }

    var type: DrinkType {
        get { DrinkType(rawValue: typeRaw) ?? .other }
        set { typeRaw = newValue.rawValue }
    }
}

@Model
final class GrindProfile {
    var id: UUID
    var name: String
    var drinkId: UUID?
    /// 多豆关联（DECISIONS.md §3）：数组无损保存。
    var beanIds: [UUID]
    var grinderId: UUID?
    var dose: Double?
    var grind: Int
    var motor: Int
    var feed: Int
    /// 仅为兼容旧 SwiftData 数据保留；不再编辑、展示或写入新值（ADR 0009）。
    var localCountdownSeconds: Double?
    var createdAt: Date

    init(
        id: UUID = UUID(), name: String, drinkId: UUID?, beanIds: [UUID],
        grinderId: UUID?, dose: Double?, grind: Int, motor: Int, feed: Int,
        localCountdownSeconds: Double? = nil
    ) {
        self.id = id
        self.name = name
        self.drinkId = drinkId
        self.beanIds = beanIds
        self.grinderId = grinderId
        self.dose = dose
        self.grind = grind
        self.motor = motor
        self.feed = feed
        self.localCountdownSeconds = localCountdownSeconds
        self.createdAt = Date()
    }
}

/// 记录来源（DECISIONS.md §3）。
enum RecordOrigin: String, Sendable {
    case appSession
    case physicalSession
    case manualReconciliation
}

@Model
final class GrindRecord {
    var id: UUID
    var originRaw: String
    var manuallyStopped: Bool
    var startedAt: Date
    var endedAt: Date

    // 快照：删除源实体后记录完整保留（ADR 0006）
    var configId: UUID?
    var configName: String?
    var drinkName: String?
    var bagIds: [UUID]
    var bagNames: [String]
    var grinderName: String?

    // 研磨参数快照：实际发送值（ADR 0004）；物理会话可为空
    var grind: Int?
    var motor: Int?
    var feed: Int?
    /// 旧记录快照仅为兼容保留；新记录不写值，详情不再展示（ADR 0009）。
    var localCountdownSeconds: Double?

    // 补录：一律留空待填，不用参考豆重预填（ADR 0006）
    var beanWeight: Double?
    var groundWeight: Double?
    var temperature: Double?
    var humidity: Double?
    var liquidWeight: Double?
    var brewTime: Double?
    var rating: Int?
    var acidity: Int?
    var sweetness: Int?
    var bitterness: Int?
    var astringency: Int?
    var notes: String?

    var pending: Bool

    init(
        id: UUID = UUID(), origin: RecordOrigin, manuallyStopped: Bool,
        startedAt: Date, endedAt: Date,
        configId: UUID?, configName: String?, drinkName: String?,
        bagIds: [UUID], bagNames: [String], grinderName: String?,
        grind: Int?, motor: Int?, feed: Int?, localCountdownSeconds: Double? = nil
    ) {
        self.id = id
        self.originRaw = origin.rawValue
        self.manuallyStopped = manuallyStopped
        self.startedAt = startedAt
        self.endedAt = endedAt
        self.configId = configId
        self.configName = configName
        self.drinkName = drinkName
        self.bagIds = bagIds
        self.bagNames = bagNames
        self.grinderName = grinderName
        self.grind = grind
        self.motor = motor
        self.feed = feed
        self.localCountdownSeconds = localCountdownSeconds
        self.pending = true
    }

    var origin: RecordOrigin {
        RecordOrigin(rawValue: originRaw) ?? .manualReconciliation
    }

    /// 待补清除标准（DECISIONS.md §3）：评分／液重／萃取时间／备注任一非空。
    /// 快捷补录的现场数据（豆重/粉重/温湿度）不影响待补状态。
    func recomputePending() {
        let annotated = rating != nil
            || liquidWeight != nil
            || brewTime != nil
            || (notes?.isEmpty == false)
        pending = !annotated
    }
}

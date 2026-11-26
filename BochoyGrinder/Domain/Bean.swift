import Foundation
import SwiftData

/// 豆子（CONTEXT：Bean / 原型 Bag）：资料 + 状态标记。
/// 与研磨配置多对多（GrindProfile.beanIds）；删除后历史记录靠 bagNames 快照保留。
@Model
final class Bean {
    var id: UUID
    var name: String
    var roaster: String
    var color: String
    var photoPath: String?
    var isFinished: Bool
    var isFavorite: Bool
    var rating: Int?
    var acidity: Int?
    var sweetness: Int?
    var bitterness: Int?
    var astringency: Int?
    var createdAt: Date

    init(id: UUID = UUID(), name: String, roaster: String, color: String, createdAt: Date = Date()) {
        self.id = id
        self.name = name
        self.roaster = roaster
        self.color = color
        self.photoPath = nil
        self.isFinished = false
        self.isFavorite = false
        self.createdAt = createdAt
    }
}

/// 磨豆机登记（CONTEXT：Grinder）：系统设备标识 + 用户命名。
/// 删除（解绑）只移除登记，记录中的设备名快照保留。
@Model
final class Grinder {
    var id: UUID // CBPeripheral.identifier
    var name: String
    var createdAt: Date

    init(id: UUID, name: String, createdAt: Date = Date()) {
        self.id = id
        self.name = name
        self.createdAt = createdAt
    }
}

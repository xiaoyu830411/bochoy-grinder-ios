import Foundation
import SwiftData

/// M2b 领域库操作：所有写路径集中在此，UI 只调用，不直接改关系。
struct LibraryStore {

    let context: ModelContext

    /// 列表色标循环（原型 bagColors）。
    static let beanPalette = ["#5b8def", "#79a8f5", "#3f6fc4", "#8fbaf0", "#547bb8"]

    // MARK: - 豆子

    @discardableResult
    func addBean(name: String, roaster: String) -> Bean {
        let count = (try? context.fetchCount(FetchDescriptor<Bean>())) ?? 0
        let bean = Bean(name: name, roaster: roaster, color: Self.beanPalette[count % Self.beanPalette.count])
        context.insert(bean)
        try? context.save()
        return bean
    }

    /// 已喝完沉底（CONTEXT 豆子状态）；同组内保持添加顺序。
    static func sortedBeans(_ beans: [Bean]) -> [Bean] {
        beans.sorted { lhs, rhs in
            if lhs.isFinished != rhs.isFinished { return !lhs.isFinished }
            return lhs.createdAt < rhs.createdAt
        }
    }

    func toggleFavorite(_ bean: Bean) {
        bean.isFavorite.toggle()
        try? context.save()
    }

    func toggleFinished(_ bean: Bean) {
        bean.isFinished.toggle()
        try? context.save()
    }

    /// 删除豆子：清理所有配置的关联（历史记录的 bagNames 快照不受影响）。
    func deleteBean(_ bean: Bean) {
        let profiles = (try? context.fetch(FetchDescriptor<GrindProfile>())) ?? []
        for profile in profiles {
            profile.beanIds.removeAll { $0 == bean.id }
        }
        context.delete(bean)
        try? context.save()
    }

    // MARK: - 饮品

    @discardableResult
    func addDrink(name: String, type: DrinkType) -> Drink {
        let existing = (try? context.fetch(FetchDescriptor<Drink>())) ?? []
        let drink = Drink(name: name, type: type, sortOrder: (existing.map(\.sortOrder).max() ?? -1) + 1)
        context.insert(drink)
        try? context.save()
        return drink
    }

    /// 删除饮品：级联删除其配置；历史记录以快照保留（DECISIONS §3）。
    func deleteDrink(_ drink: Drink) {
        let profiles = (try? context.fetch(FetchDescriptor<GrindProfile>())) ?? []
        for profile in profiles where profile.drinkId == drink.id {
            context.delete(profile)
        }
        context.delete(drink)
        try? context.save()
    }

    // MARK: - 配置

    /// 类型驱动的默认参数建议（DECISIONS §3）。当前各类型统一取值，
    /// 待真实 Dial-in 数据积累后再按类型分化；不沿用原型的名称嗅探与旧参数体系。
    static func defaultParameters(for type: DrinkType) -> (grind: Int, motor: Int, feed: Int, dose: Double) {
        (830, 1200, 88, 18)
    }

    @discardableResult
    func addProfile(name: String, to drink: Drink) -> GrindProfile {
        let suggestion = Self.defaultParameters(for: drink.type)
        let profile = GrindProfile(
            name: name, drinkId: drink.id, beanIds: [], grinderId: nil,
            dose: suggestion.dose, grind: suggestion.grind, motor: suggestion.motor, feed: suggestion.feed
        )
        context.insert(profile)
        try? context.save()
        return profile
    }

    func deleteProfile(_ profile: GrindProfile) {
        context.delete(profile)
        try? context.save()
    }

    /// 多豆关联：去重且保持添加顺序（无损）。
    func linkBean(_ bean: Bean, to profile: GrindProfile) {
        guard !profile.beanIds.contains(bean.id) else { return }
        profile.beanIds.append(bean.id)
        try? context.save()
    }

    func unlinkBean(_ bean: Bean, from profile: GrindProfile) {
        profile.beanIds.removeAll { $0 == bean.id }
        try? context.save()
    }

    // MARK: - 磨豆机

    @discardableResult
    func addGrinder(id: UUID, name: String) -> Grinder {
        let grinder = Grinder(id: id, name: name)
        context.insert(grinder)
        try? context.save()
        return grinder
    }

    /// 解绑只移除登记；历史记录的设备名快照保留。
    func deleteGrinder(_ grinder: Grinder) {
        context.delete(grinder)
        try? context.save()
    }
}

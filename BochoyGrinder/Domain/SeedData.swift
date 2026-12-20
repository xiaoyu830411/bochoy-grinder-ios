import Foundation
import SwiftData

/// M2a 种子数据：保证「至少一款饮品 + 一个配置」的可用初始状态。
/// 幂等：已有用户数据时绝不插入默认值；饮品缺配置时只为该饮品补一个默认配置。
enum SeedData {

    /// 真实模式只读取现有用户数据，不写入示例或自动补配置。
    static func selectCurrent(in context: ModelContext) throws -> (Drink, GrindProfile)? {
        let drinks = try context.fetch(FetchDescriptor<Drink>(sortBy: [SortDescriptor(\.sortOrder)]))
        let profiles = try context.fetch(FetchDescriptor<GrindProfile>())
        guard let drink = drinks.first else { return nil }
        guard let profile = profiles.first(where: { $0.drinkId == drink.id }) ?? profiles.first else {
            return nil
        }
        return (drink, profile)
    }

    @discardableResult
    static func ensureSeeded(in context: ModelContext) throws -> (Drink, GrindProfile) {
        let drinks = try context.fetch(FetchDescriptor<Drink>(
            sortBy: [SortDescriptor(\.sortOrder)]
        ))
        let profiles = try context.fetch(FetchDescriptor<GrindProfile>())

        if let drink = drinks.first {
            if let profile = profiles.first(where: { $0.drinkId == drink.id }) ?? profiles.first {
                return (drink, profile)
            }
            let profile = GrindProfile(
                name: "默认配置", drinkId: drink.id, beanIds: [],
                grinderId: LibraryStore(context: context).defaultGrinder()?.id,
                dose: 18, grind: 830, motor: 1200, feed: 88
            )
            context.insert(profile)
            try context.save()
            return (drink, profile)
        }

        let drink = Drink(name: "拿铁", type: .espresso, sortOrder: 0)
        let profile = GrindProfile(
            name: "拿铁标准", drinkId: drink.id, beanIds: [],
            grinderId: LibraryStore(context: context).defaultGrinder()?.id,
            dose: 18, grind: 830, motor: 1200, feed: 88
        )
        context.insert(drink)
        context.insert(profile)
        try context.save()
        return (drink, profile)
    }
}

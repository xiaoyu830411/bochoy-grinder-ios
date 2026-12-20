import Foundation
import SwiftData

/// M2b 领域库操作：所有写路径集中在此，UI 只调用，不直接改关系。
struct LibraryStore {

    let context: ModelContext

    /// 新增豆子的随机色板；已保存的颜色不做迁移。
    static let beanPalette = ["#4a6fa5", "#a6533f", "#687a2f", "#835a96", "#337b77", "#9a6b1f", "#b5526b"]

    static func randomBeanColor() -> String {
        beanPalette.randomElement() ?? "#4a6fa5"
    }

    // MARK: - 豆子

    @discardableResult
    func addBean(name: String, roaster: String, color: String? = nil) -> Bean {
        let bean = Bean(name: name, roaster: roaster, color: color ?? Self.randomBeanColor())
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

    func updateBean(_ bean: Bean, name: String, roaster: String, isFinished: Bool) {
        bean.name = name
        bean.roaster = roaster
        bean.isFinished = isFinished
        try? context.save()
    }

    func updateBeanPhoto(_ bean: Bean, data: Data, in directory: URL) {
        guard let path = BeanPhotoStore.save(data: data, beanID: bean.id, in: directory) else { return }
        bean.photoPath = path
        try? context.save()
    }

    func rateBean(
        _ bean: Bean, overall: Int, acidity: Int, sweetness: Int, bitterness: Int, astringency: Int
    ) {
        bean.rating = overall
        bean.acidity = acidity
        bean.sweetness = sweetness
        bean.bitterness = bitterness
        bean.astringency = astringency
        try? context.save()
    }

    static func searchBeans(
        _ beans: [Bean], query: String,
        profiles: [GrindProfile] = [], drinks: [Drink] = []
    ) -> [Bean] {
        let needle = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !needle.isEmpty else { return beans }
        let drinksByID = Dictionary(uniqueKeysWithValues: drinks.map { ($0.id, $0) })
        return beans.filter { bean in
            bean.name.localizedCaseInsensitiveContains(needle)
                || bean.roaster.localizedCaseInsensitiveContains(needle)
                || profiles.contains { profile in
                    guard profile.beanIds.contains(bean.id),
                          let drinkID = profile.drinkId,
                          let drink = drinksByID[drinkID]
                    else { return false }
                    return drink.name.localizedCaseInsensitiveContains(needle)
                }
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

    func moveDrinks(_ drinks: [Drink], fromOffsets source: IndexSet, toOffset destination: Int) {
        var reordered = drinks
        reordered.move(fromOffsets: source, toOffset: destination)
        for (index, drink) in reordered.enumerated() { drink.sortOrder = index }
        try? context.save()
    }

    func applyDrinkOrder(_ drinks: [Drink], orderedIDs: [UUID]) {
        for drink in drinks {
            guard let index = orderedIDs.firstIndex(of: drink.id) else { continue }
            drink.sortOrder = index
        }
        try? context.save()
    }

    func drinkNameExists(_ name: String, excluding excludedID: UUID? = nil) -> Bool {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        let drinks = (try? context.fetch(FetchDescriptor<Drink>())) ?? []
        return drinks.contains { drink in
            drink.id != excludedID
                && drink.name.trimmingCharacters(in: .whitespacesAndNewlines) == trimmed
        }
    }

    func renameDrink(_ drink: Drink, to newName: String) {
        drink.name = newName
        try? context.save()
    }

    func updateDrink(
        _ drink: Drink, name: String, icon: DrinkIconDraft,
        in directory: URL = DrinkPhotoStore.defaultDirectory
    ) {
        drink.name = name
        var unusedCustomPath: String?
        switch icon {
        case .automatic:
            unusedCustomPath = drink.customIconPath
            drink.defaultIconRaw = nil
            drink.customIconPath = nil
        case .bundled(let image):
            unusedCustomPath = drink.customIconPath
            drink.defaultIconRaw = image.rawValue
            drink.customIconPath = nil
        case .custom:
            break
        case .pendingCustom(let data):
            if let path = DrinkPhotoStore.save(data: data, drinkID: drink.id, in: directory) {
                drink.customIconPath = path
            }
        }
        try? context.save()
        DrinkPhotoStore.remove(named: unusedCustomPath, directory: directory)
    }

    /// 删除饮品：级联删除其配置；历史记录以快照保留（DECISIONS §3）。
    func deleteDrink(_ drink: Drink, in directory: URL = DrinkPhotoStore.defaultDirectory) {
        let customIconPath = drink.customIconPath
        let profiles = (try? context.fetch(FetchDescriptor<GrindProfile>())) ?? []
        for profile in profiles where profile.drinkId == drink.id {
            context.delete(profile)
        }
        context.delete(drink)
        try? context.save()
        DrinkPhotoStore.remove(named: customIconPath, directory: directory)
    }

    // MARK: - 配置

    /// 所有饮品共用设备原生默认参数；旧数据类型不参与计算。
    static func defaultParameters() -> (grind: Int, motor: Int, feed: Int, dose: Double) {
        (830, 1200, 88, 18)
    }

    @discardableResult
    func addProfile(name: String, to drink: Drink) -> GrindProfile {
        let suggestion = Self.defaultParameters()
        let profile = GrindProfile(
            name: name, drinkId: drink.id, beanIds: [], grinderId: defaultGrinder()?.id,
            dose: suggestion.dose, grind: suggestion.grind, motor: suggestion.motor, feed: suggestion.feed
        )
        context.insert(profile)
        try? context.save()
        return profile
    }

    @discardableResult
    func addProfile(_ draft: NewProfileDraft, to drink: Drink) -> GrindProfile {
        let plan = draft.stepPlan.normalizedReferenceDoses()
        let first = plan.steps[0]
        let profile = GrindProfile(
            name: draft.name, drinkId: drink.id, beanIds: draft.beanIDs,
            grinderId: draft.grinderID, dose: first.dose?.grams,
            grind: Int(first.grind), motor: Int(first.motor),
            feed: Int(first.feed)
        )
        profile.steps = plan.steps
        context.insert(profile)
        try? context.save()
        return profile
    }

    func associateUnassignedProfiles(with grinder: Grinder) {
        let profiles = (try? context.fetch(FetchDescriptor<GrindProfile>())) ?? []
        for profile in profiles where profile.grinderId == nil {
            profile.grinderId = grinder.id
        }
        try? context.save()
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

    // MARK: - 记录

    func deleteRecord(_ record: GrindRecord) {
        context.delete(record)
        try? context.save()
    }

    // MARK: - 磨豆机

    @discardableResult
    func addGrinder(id: UUID, name: String) -> Grinder {
        let existing = (try? context.fetch(FetchDescriptor<Grinder>())) ?? []
        let grinder = Grinder(id: id, name: name)
        grinder.isDefault = existing.isEmpty
        context.insert(grinder)
        try? context.save()
        return grinder
    }

    @discardableResult
    func defaultGrinder() -> Grinder? {
        let grinders = (try? context.fetch(FetchDescriptor<Grinder>())) ?? []
        let defaults = grinders.filter(\.isDefault)
        if defaults.count == 1 { return defaults[0] }
        guard let fallback = grinders.min(by: { $0.createdAt < $1.createdAt }) else { return nil }
        setDefaultGrinder(fallback)
        return fallback
    }

    func setDefaultGrinder(_ grinder: Grinder) {
        let grinders = (try? context.fetch(FetchDescriptor<Grinder>())) ?? []
        for candidate in grinders {
            candidate.isDefault = candidate.id == grinder.id
        }
        try? context.save()
    }

    func renameGrinder(_ grinder: Grinder, to newName: String) {
        grinder.name = newName.trimmingCharacters(in: .whitespacesAndNewlines)
        try? context.save()
    }

    /// 删除登记；名下配置变为未关联，历史记录的设备名快照保留。
    @discardableResult
    func deleteGrinder(
        _ grinder: Grinder,
        transferProfilesTo destination: Grinder? = nil,
        replacementDefault: Grinder? = nil
    ) -> Bool {
        let remaining = ((try? context.fetch(FetchDescriptor<Grinder>())) ?? [])
            .filter { $0.id != grinder.id }
        if let destination, !remaining.contains(where: { $0.id == destination.id }) {
            return false
        }
        if grinder.isDefault && remaining.count > 1 {
            guard let replacementDefault,
                  remaining.contains(where: { $0.id == replacementDefault.id }) else { return false }
        }
        let profiles = (try? context.fetch(FetchDescriptor<GrindProfile>())) ?? []
        for profile in profiles where profile.grinderId == grinder.id {
            profile.grinderId = destination?.id
        }
        if grinder.isDefault {
            if remaining.count == 1 {
                remaining[0].isDefault = true
            } else if remaining.count > 1 {
                for candidate in remaining {
                    candidate.isDefault = candidate.id == replacementDefault?.id
                }
            }
        }
        context.delete(grinder)
        try? context.save()
        return true
    }
}

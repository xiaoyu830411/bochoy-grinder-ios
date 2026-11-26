import XCTest
import SwiftData
@testable import BochoyGrinder

/// M2b 饮品/配置/磨豆机：显式类型、默认参数建议、多豆关联、级联删除与快照保留。
final class LibraryDrinkProfileTests: XCTestCase {

    private var container: ModelContainer!
    private var context: ModelContext!
    private var store: LibraryStore!

    override func setUpWithError() throws {
        container = try ModelContainer(
            for: Drink.self, GrindProfile.self, GrindRecord.self, Bean.self, Grinder.self,
            configurations: ModelConfiguration(isStoredInMemoryOnly: true)
        )
        context = ModelContext(container)
        store = LibraryStore(context: context)
    }

    func test_addDrink_explicitTypeAndIncreasingSortOrder() throws {
        let first = store.addDrink(name: "拿铁", type: .espresso)
        let second = store.addDrink(name: "冷萃", type: .coldBrew)
        XCTAssertEqual(first.type, .espresso)
        XCTAssertEqual(second.type, .coldBrew)
        XCTAssertEqual(first.sortOrder, 0)
        XCTAssertEqual(second.sortOrder, 1, "新饮品排在列表末尾")
        XCTAssertEqual(try context.fetchCount(FetchDescriptor<Drink>()), 2)
    }

    func test_addProfile_defaultParameterSuggestion() {
        let drink = store.addDrink(name: "拿铁", type: .espresso)
        let profile = store.addProfile(name: "早间配方", to: drink)
        XCTAssertEqual(profile.drinkId, drink.id)
        XCTAssertEqual(profile.grind, 830)
        XCTAssertEqual(profile.motor, 1200)
        XCTAssertEqual(profile.feed, 88)
        XCTAssertEqual(profile.dose, 18)
        XCTAssertTrue(profile.beanIds.isEmpty)
    }

    func test_linkBean_noDuplicates_orderPreserved() {
        let drink = store.addDrink(name: "拼配测试", type: .espresso)
        let profile = store.addProfile(name: "拼配", to: drink)
        let a = store.addBean(name: "A", roaster: "")
        let b = store.addBean(name: "B", roaster: "")

        store.linkBean(a, to: profile)
        store.linkBean(b, to: profile)
        store.linkBean(a, to: profile)

        XCTAssertEqual(profile.beanIds, [a.id, b.id], "重复关联去重，多豆顺序保留（无损）")
    }

    func test_unlinkBean_removesOnlyTarget() {
        let drink = store.addDrink(name: "手冲", type: .pourover)
        let profile = store.addProfile(name: "测试", to: drink)
        let a = store.addBean(name: "A", roaster: "")
        let b = store.addBean(name: "B", roaster: "")
        store.linkBean(a, to: profile)
        store.linkBean(b, to: profile)

        store.unlinkBean(a, from: profile)
        XCTAssertEqual(profile.beanIds, [b.id])
    }

    func test_deleteDrink_cascadesProfiles_butKeepsRecordSnapshots() throws {
        let drink = store.addDrink(name: "拿铁", type: .espresso)
        let profile = store.addProfile(name: "标准", to: drink)
        let record = GrindRecord(
            origin: .appSession, manuallyStopped: false,
            startedAt: Date(), endedAt: Date(),
            configId: profile.id, configName: profile.name, drinkName: drink.name,
            bagIds: [], bagNames: [], grinderName: "CRYSTAL-E57C",
            grind: 830, motor: 1200, feed: 88
        )
        context.insert(record)
        try context.save()

        store.deleteDrink(drink)

        XCTAssertEqual(try context.fetchCount(FetchDescriptor<Drink>()), 0)
        XCTAssertEqual(try context.fetchCount(FetchDescriptor<GrindProfile>()), 0, "饮品的配置级联删除，不留孤儿")
        XCTAssertEqual(try context.fetchCount(FetchDescriptor<GrindRecord>()), 1, "历史记录以快照完整保留（DECISIONS §3）")
        XCTAssertEqual(record.drinkName, "拿铁")
        XCTAssertEqual(record.configName, "标准")
    }

    func test_deleteProfile_keepsRecordSnapshots() throws {
        let drink = store.addDrink(name: "拿铁", type: .espresso)
        let profile = store.addProfile(name: "标准", to: drink)
        let record = GrindRecord(
            origin: .appSession, manuallyStopped: false,
            startedAt: Date(), endedAt: Date(),
            configId: profile.id, configName: profile.name, drinkName: drink.name,
            bagIds: [], bagNames: [], grinderName: nil,
            grind: 830, motor: 1200, feed: 88
        )
        context.insert(record)
        try context.save()

        store.deleteProfile(profile)
        XCTAssertEqual(try context.fetchCount(FetchDescriptor<GrindProfile>()), 0)
        XCTAssertEqual(try context.fetchCount(FetchDescriptor<GrindRecord>()), 1)
    }

    func test_deleteGrinder_unbindsButKeepsRecordSnapshot() throws {
        let grinder = store.addGrinder(id: UUID(), name: "吧台磨")
        let record = GrindRecord(
            origin: .appSession, manuallyStopped: false,
            startedAt: Date(), endedAt: Date(),
            configId: nil, configName: nil, drinkName: nil,
            bagIds: [], bagNames: [], grinderName: grinder.name,
            grind: 830, motor: 1200, feed: 88
        )
        context.insert(record)
        try context.save()

        store.deleteGrinder(grinder)
        XCTAssertEqual(try context.fetchCount(FetchDescriptor<Grinder>()), 0)
        XCTAssertEqual(record.grinderName, "吧台磨", "解绑不影响历史设备名快照")
    }
}

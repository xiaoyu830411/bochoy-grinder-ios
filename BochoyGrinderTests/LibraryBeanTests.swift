import XCTest
import SwiftData
@testable import BochoyGrinder

/// M2b 豆子：资料保存、色标循环、已喝完沉底、喜欢标记、删除时清理配置关联。
final class LibraryBeanTests: XCTestCase {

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

    func test_addBean_savesNameAndRoaster() throws {
        let bean = store.addBean(name: "耶加雪菲", roaster: "治光师")
        XCTAssertEqual(bean.name, "耶加雪菲")
        XCTAssertEqual(bean.roaster, "治光师")
        XCTAssertFalse(bean.isFinished)
        XCTAssertFalse(bean.isFavorite)
        XCTAssertEqual(try context.fetchCount(FetchDescriptor<Bean>()), 1)
    }

    func test_addBean_assignsCyclingColors() {
        let palette = ["#5b8def", "#79a8f5", "#3f6fc4", "#8fbaf0", "#547bb8"]
        var beans: [Bean] = []
        for i in 0..<6 {
            beans.append(store.addBean(name: "豆\(i)", roaster: ""))
        }
        for (i, bean) in beans.enumerated() {
            XCTAssertEqual(bean.color, palette[i % palette.count], "第 \(i) 款豆色标")
        }
    }

    func test_sortedBeans_finishedSinkToBottom_insertionOrderKeptWithinGroups() {
        let a = store.addBean(name: "A", roaster: "")
        let b = store.addBean(name: "B", roaster: "")
        let c = store.addBean(name: "C", roaster: "")
        b.isFinished = true

        let sorted = LibraryStore.sortedBeans([c, b, a])
        XCTAssertEqual(sorted.map(\.name), ["A", "C", "B"], "已喝完沉底，其余保持添加顺序")
    }

    func test_toggleFavorite_and_toggleFinished() {
        let bean = store.addBean(name: "瑰夏", roaster: "")
        store.toggleFavorite(bean)
        XCTAssertTrue(bean.isFavorite)
        store.toggleFavorite(bean)
        XCTAssertFalse(bean.isFavorite)

        store.toggleFinished(bean)
        XCTAssertTrue(bean.isFinished)
        store.toggleFinished(bean)
        XCTAssertFalse(bean.isFinished, "已喝完可重新激活（CONTEXT 豆子状态）")
    }

    func test_deleteBean_removesBeanIdFromAllProfiles() throws {
        let bean = store.addBean(name: "肯尼亚", roaster: "")
        let other = store.addBean(name: "曼特宁", roaster: "")
        let drink = Drink(name: "手冲", type: .pourover, sortOrder: 0)
        context.insert(drink)
        let profile = GrindProfile(
            name: "测试", drinkId: drink.id, beanIds: [bean.id, other.id],
            grinderId: nil, dose: 15, grind: 600, motor: 1000, feed: 60
        )
        context.insert(profile)
        try context.save()

        store.deleteBean(bean)

        XCTAssertEqual(profile.beanIds, [other.id], "只移除被删豆，其他关联保留")
        XCTAssertEqual(try context.fetchCount(FetchDescriptor<Bean>()), 1)
    }
}

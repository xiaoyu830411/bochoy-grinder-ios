import XCTest
import SwiftData
import UIKit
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

    func test_updateBean_editsDetailsWithoutChangingIdentity() {
        let bean = store.addBean(name: "瑰夏", roaster: "旧烘焙商")
        let originalID = bean.id

        store.updateBean(bean, name: "翡翠瑰夏", roaster: "新烘焙商", isFinished: true)

        XCTAssertEqual(bean.id, originalID)
        XCTAssertEqual(bean.name, "翡翠瑰夏")
        XCTAssertEqual(bean.roaster, "新烘焙商")
        XCTAssertTrue(bean.isFinished)
    }

    func test_rateBean_savesOverallAndTasteRatings() {
        let bean = store.addBean(name: "瑰夏", roaster: "")

        store.rateBean(bean, overall: 4, acidity: 5, sweetness: 4, bitterness: 2, astringency: 1)

        XCTAssertEqual(bean.rating, 4)
        XCTAssertEqual(bean.acidity, 5)
        XCTAssertEqual(bean.sweetness, 4)
        XCTAssertEqual(bean.bitterness, 2)
        XCTAssertEqual(bean.astringency, 1)
    }

    func test_searchBeans_matchesNameOrRoaster_caseInsensitive() {
        let gesha = store.addBean(name: "Gesha", roaster: "Archers")
        _ = store.addBean(name: "Kenya", roaster: "Other")

        let byName = LibraryStore.searchBeans([gesha], query: "ges")
        let byRoaster = LibraryStore.searchBeans([gesha], query: "ARCH")
        let noMatch = LibraryStore.searchBeans([gesha], query: "missing")

        XCTAssertEqual(byName.map(\.id), [gesha.id])
        XCTAssertEqual(byRoaster.map(\.id), [gesha.id])
        XCTAssertTrue(noMatch.isEmpty)
    }

    func test_searchBeans_matchesLinkedDrinkName() {
        let linked = store.addBean(name: "瑰夏", roaster: "Archers")
        let other = store.addBean(name: "Kenya", roaster: "Other")
        let drink = Drink(name: "周末手冲", type: .other, sortOrder: 0)
        context.insert(drink)
        let profile = GrindProfile(
            name: "标准", drinkId: drink.id, beanIds: [linked.id], grinderId: nil,
            dose: 15, grind: 600, motor: 1000, feed: 60
        )
        context.insert(profile)

        let result = LibraryStore.searchBeans(
            [linked, other], query: "手冲", profiles: [profile], drinks: [drink]
        )

        XCTAssertEqual(result.map(\.id), [linked.id])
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

    func test_updateBeanPhoto_persistsCompressedLocalJPEG() throws {
        let bean = store.addBean(name: "瑰夏", roaster: "")
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let renderer = UIGraphicsImageRenderer(size: CGSize(width: 2_000, height: 1_000))
        let data = try XCTUnwrap(renderer.image { context in
            UIColor.blue.setFill()
            context.fill(CGRect(x: 0, y: 0, width: 2_000, height: 1_000))
        }.pngData())

        store.updateBeanPhoto(bean, data: data, in: directory)

        let relativePath = try XCTUnwrap(bean.photoPath)
        let fileURL = directory.appendingPathComponent(relativePath)
        let savedData = try Data(contentsOf: fileURL)
        let image = try XCTUnwrap(UIImage(data: savedData))
        XCTAssertLessThanOrEqual(max(image.size.width, image.size.height), 1_600)
        XCTAssertLessThan(savedData.count, data.count)
    }

    func test_masonryColumns_alternateCardsBetweenIndependentColumns() {
        let columns = BeanMasonryLayout.columnIndices(count: 5)

        XCTAssertEqual(columns, [[0, 2, 4], [1, 3]])
    }

    func test_photoAspectRatio_usesPrototypeSequenceWithModestHeightIncrease() {
        let expected = [0.82, 1.08, 0.72, 0.96, 0.78, 1.16].map { $0 * 0.92 }

        for (index, ratio) in expected.enumerated() {
            XCTAssertEqual(BeanMasonryLayout.photoAspectRatio(at: index), ratio, accuracy: 0.0001)
        }
        XCTAssertEqual(BeanMasonryLayout.photoAspectRatio(at: 6), expected[0], accuracy: 0.0001)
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

final class BeanRatingStateTests: XCTestCase {

    func test_unratedBean_tasteDimensionsDefaultToUnselectedZero() {
        let bean = Bean(name: "瑰夏", roaster: "", color: "#5b8def")

        let state = BeanRatingState(bean: bean)

        XCTAssertEqual(state.acidity, 0)
        XCTAssertEqual(state.sweetness, 0)
        XCTAssertEqual(state.bitterness, 0)
        XCTAssertEqual(state.astringency, 0)
    }

    func test_ratedBean_loadsExistingTasteDimensions() {
        let bean = Bean(name: "瑰夏", roaster: "", color: "#5b8def")
        bean.rating = 4
        bean.acidity = 5
        bean.sweetness = 4
        bean.bitterness = 2
        bean.astringency = 1

        let state = BeanRatingState(bean: bean)

        XCTAssertEqual(state.overall, 4)
        XCTAssertEqual(state.acidity, 5)
        XCTAssertEqual(state.sweetness, 4)
        XCTAssertEqual(state.bitterness, 2)
        XCTAssertEqual(state.astringency, 1)
    }
}

import XCTest
import SwiftData
@testable import BochoyGrinder

/// M2c 配置选择：切换当前配置载入编辑区；保存只写当前配置；会话上下文（建档快照来源）随选择更新。
@MainActor
final class ProfileSelectionTests: XCTestCase {

    private var container: ModelContainer!
    private var model: AppModel!

    override func setUpWithError() throws {
        container = try ModelContainer(
            for: Drink.self, GrindProfile.self, GrindRecord.self, Bean.self, Grinder.self,
            configurations: ModelConfiguration(isStoredInMemoryOnly: true)
        )
        model = AppModel(mode: .demo, container: container)
    }

    private func makeProfile(
        name: String, drink: Drink, grind: Int, dose: Double = 16
    ) -> GrindProfile {
        let profile = GrindProfile(
            name: name, drinkId: drink.id, beanIds: [], grinderId: nil,
            dose: dose, grind: grind, motor: 1000, feed: 60
        )
        model.context.insert(profile)
        try? model.context.save()
        return profile
    }

    func test_selectProfile_loadsSavedParametersAndClearsDirty() {
        let other = makeProfile(name: "深烘", drink: model.drink, grind: 500, dose: 20)
        model.editState.editingParameters.grind = 111 // 制造 Dirty
        XCTAssertTrue(model.editState.isDirty)

        model.selectProfile(other, drink: model.drink)

        XCTAssertEqual(model.editState.savedParameters.grind, 500)
        XCTAssertEqual(model.editState.editingParameters.grind, 500)
        XCTAssertEqual(model.editState.editingDose, 20)
        XCTAssertFalse(model.editState.isDirty, "切换配置后编辑区与新配置的已保存值一致")
    }

    func test_saveConfig_writesToSelectedProfile_notPrevious() throws {
        let other = makeProfile(name: "深烘", drink: model.drink, grind: 500)
        let previous = model.profile
        model.selectProfile(other, drink: model.drink)

        model.editState.editingParameters.grind = 555
        model.saveConfig()

        XCTAssertEqual(other.grind, 555)
        XCTAssertEqual(previous.grind, 830, "上一个配置不被误写")
    }

    func test_selectProfile_updatesSessionContext() {
        let drink = Drink(name: "手冲", type: .pourover, sortOrder: 1)
        model.context.insert(drink)
        let bean = Bean(name: "耶加", roaster: "", color: "#5b8def")
        model.context.insert(bean)
        let profile = GrindProfile(
            name: "夏季方案", drinkId: drink.id, beanIds: [bean.id], grinderId: nil,
            dose: 15, grind: 600, motor: 1000, feed: 60
        )
        model.context.insert(profile)
        try? model.context.save()

        model.selectProfile(profile, drink: drink)

        XCTAssertEqual(model.sessionConfig.configName, "夏季方案")
        XCTAssertEqual(model.sessionConfig.drinkName, "手冲")
        XCTAssertEqual(model.sessionConfig.bagNames, ["耶加"], "建档快照需要豆名")
        XCTAssertEqual(model.sessionConfig.referenceDose, 15)
        XCTAssertEqual(model.currentTitle, "手冲 · 夏季方案")
    }

    func test_linkBeanToCurrentProfile_updatesSessionContext() {
        let bean = Bean(name: "瑰夏", roaster: "", color: "#5b8def")
        model.context.insert(bean)
        try? model.context.save()

        model.linkBeanToCurrentProfile(bean)
        XCTAssertEqual(model.sessionConfig.bagNames, ["瑰夏"])
        XCTAssertEqual(model.profile.beanIds, [bean.id])

        model.unlinkBeanFromCurrentProfile(bean)
        XCTAssertEqual(model.sessionConfig.bagNames, [])
        XCTAssertTrue(model.profile.beanIds.isEmpty)
    }
}

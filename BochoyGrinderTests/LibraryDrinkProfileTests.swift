import XCTest
import SwiftData
import UIKit
@testable import BochoyGrinder

/// M2b 饮品/配置/磨豆机：名称、统一默认参数、多豆关联、级联删除与快照保留。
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

    func test_renameDrink_updatesNameWithoutChangingIdentity() {
        let drink = store.addDrink(name: "拿铁", type: .espresso)
        let originalID = drink.id

        store.renameDrink(drink, to: "燕麦拿铁")

        XCTAssertEqual(drink.name, "燕麦拿铁")
        XCTAssertEqual(drink.id, originalID)
    }

    func test_moveDrinks_persistsNewSortOrder() {
        let first = store.addDrink(name: "拿铁", type: .espresso)
        let second = store.addDrink(name: "手冲", type: .pourover)
        let third = store.addDrink(name: "冷萃", type: .coldBrew)

        store.moveDrinks([first, second, third], fromOffsets: IndexSet(integer: 2), toOffset: 0)

        let ordered = [first, second, third].sorted { $0.sortOrder < $1.sortOrder }
        XCTAssertEqual(ordered.map(\.id), [third.id, first.id, second.id])
        XCTAssertEqual(ordered.map(\.sortOrder), [0, 1, 2])
    }

    func test_applyDrinkOrder_persistsDirectDragResult() {
        let first = store.addDrink(name: "拿铁", type: .espresso)
        let second = store.addDrink(name: "手冲", type: .pourover)
        let third = store.addDrink(name: "冷萃", type: .coldBrew)

        store.applyDrinkOrder([first, second, third], orderedIDs: [second.id, third.id, first.id])

        XCTAssertEqual([first, second, third].sorted { $0.sortOrder < $1.sortOrder }.map(\.id), [second.id, third.id, first.id])
    }

    func test_renameDrink_preservesCompatibilityType() {
        let drink = store.addDrink(name: "拿铁", type: .pourover)

        store.renameDrink(drink, to: "冰滴")

        XCTAssertEqual(drink.type, .pourover)
    }

    func test_updateDrink_savesNameAndManualBundledIconTogether() {
        let drink = store.addDrink(name: "旧名称", type: .espresso)

        store.updateDrink(drink, name: "新名称", icon: .bundled(.mocha))

        XCTAssertEqual(drink.name, "新名称")
        XCTAssertEqual(drink.defaultIconRaw, DrinkDefaultImage.mocha.rawValue)
    }

    func test_updateDrink_restoreAutomatic_clearsManualDefaultAndRematchesName() {
        let drink = store.addDrink(name: "旧名称", type: .espresso)
        drink.defaultIconRaw = DrinkDefaultImage.latte.rawValue

        store.updateDrink(drink, name: "冷萃", icon: .automatic)

        XCTAssertNil(drink.defaultIconRaw)
        XCTAssertEqual(drink.icon, .bundled(.coldBrew))
    }

    func test_updateDrink_pendingCustom_savesCompressedLocalJPEG() throws {
        let drink = store.addDrink(name: "奶咖", type: .espresso)
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let renderer = UIGraphicsImageRenderer(size: CGSize(width: 2_000, height: 1_000))
        let data = try XCTUnwrap(renderer.image { context in
            UIColor.blue.setFill()
            context.fill(CGRect(x: 0, y: 0, width: 2_000, height: 1_000))
        }.pngData())

        store.updateDrink(drink, name: "奶咖", icon: .pendingCustom(data), in: directory)

        let relativePath = try XCTUnwrap(drink.customIconPath)
        let savedData = try Data(contentsOf: directory.appendingPathComponent(relativePath))
        let image = try XCTUnwrap(UIImage(data: savedData))
        XCTAssertLessThanOrEqual(max(image.size.width, image.size.height), 1_024)
        XCTAssertLessThan(savedData.count, data.count)
    }

    func test_updateDrink_restoreAutomatic_removesUnusedCustomPhoto() throws {
        let drink = store.addDrink(name: "奶咖", type: .espresso)
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let fileURL = directory.appendingPathComponent("old.jpg")
        try Data("old".utf8).write(to: fileURL)
        drink.customIconPath = "old.jpg"

        store.updateDrink(drink, name: "奶咖", icon: .automatic, in: directory)

        XCTAssertNil(drink.customIconPath)
        XCTAssertFalse(FileManager.default.fileExists(atPath: fileURL.path))
    }

    func test_updateDrink_selectBundled_removesUnusedCustomPhoto() throws {
        let drink = store.addDrink(name: "奶咖", type: .espresso)
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let fileURL = directory.appendingPathComponent("old.jpg")
        try Data("old".utf8).write(to: fileURL)
        drink.customIconPath = "old.jpg"

        store.updateDrink(drink, name: "奶咖", icon: .bundled(.latte), in: directory)

        XCTAssertNil(drink.customIconPath)
        XCTAssertFalse(FileManager.default.fileExists(atPath: fileURL.path))
    }

    func test_drinkNameExists_trimsInputBeforeComparison() {
        _ = store.addDrink(name: "拿铁", type: .espresso)

        XCTAssertTrue(store.drinkNameExists("  拿铁 \n"))
    }

    func test_drinkNameExists_whenEditingSameDrink_allowsOriginalName() {
        let drink = store.addDrink(name: "拿铁", type: .espresso)

        XCTAssertFalse(store.drinkNameExists("拿铁", excluding: drink.id))
    }

    func test_drinkNameExists_whenEditingDifferentDrink_rejectsExistingName() {
        _ = store.addDrink(name: "拿铁", type: .espresso)
        let americano = store.addDrink(name: "美式", type: .espresso)

        XCTAssertTrue(store.drinkNameExists("拿铁", excluding: americano.id))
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

    func test_addProfile_defaultParametersAreIndependentOfCompatibilityType() {
        let espresso = store.addDrink(name: "拿铁", type: .espresso)
        let pourover = store.addDrink(name: "手冲", type: .pourover)

        let first = store.addProfile(name: "标准", to: espresso)
        let second = store.addProfile(name: "标准", to: pourover)

        XCTAssertEqual(
            [first.grind, first.motor, first.feed],
            [second.grind, second.motor, second.feed]
        )
        XCTAssertEqual(first.dose, second.dose)
    }

    func test_addProfile_doesNotAssignLocalCountdown() {
        let drink = store.addDrink(name: "周末手冲", type: .pourover)

        let profile = store.addProfile(name: "标准", to: drink)

        XCTAssertNil(profile.localCountdownSeconds)
    }

    func test_addProfileFromWizard_savesCompleteDraft() {
        let drink = store.addDrink(name: "拿铁", type: .espresso)
        let bean = store.addBean(name: "瑰夏", roaster: "")
        let grinder = store.addGrinder(id: UUID(), name: "吧台磨")
        let draft = NewProfileDraft(
            name: "浓郁版", beanIDs: [bean.id], grinderID: grinder.id, dose: 19.5,
            parameters: GrindParameters(grind: 760, motor: 1100, feed: 76)
        )

        let profile = store.addProfile(draft, to: drink)

        XCTAssertEqual(profile.name, "浓郁版")
        XCTAssertEqual(profile.beanIds, [bean.id])
        XCTAssertEqual(profile.grinderId, grinder.id)
        XCTAssertEqual(profile.dose, 19.5)
        XCTAssertEqual(profile.grind, 760)
        XCTAssertEqual(profile.motor, 1100)
        XCTAssertEqual(profile.feed, 76)
        XCTAssertNil(profile.localCountdownSeconds)
    }

    func test_addProfileFromWizard_savesEveryConfiguredStep() throws {
        let drink = store.addDrink(name: "拿铁", type: .espresso)
        let plan = try XCTUnwrap(GrindStepPlan(steps: [
            GrindStep(grind: 20, motor: 1100, feed: 60, dose: StepDose(grams: 18)),
            GrindStep(grind: 50, motor: 1200, feed: 70, dose: StepDose(grams: 22))
        ]))
        let draft = NewProfileDraft(
            name: "两段", beanIDs: [], grinderID: nil, dose: 18, stepPlan: plan
        )

        let profile = store.addProfile(draft, to: drink)

        XCTAssertEqual(profile.steps, plan.steps)
    }

    func test_addProfileFromWizard_clampsReferenceDoseToPrototypeMaximum() {
        let drink = store.addDrink(name: "拿铁", type: .espresso)
        let draft = NewProfileDraft(
            name: "浓郁版", beanIDs: [], grinderID: nil, dose: 101,
            parameters: GrindParameters(grind: 760, motor: 1100, feed: 76)
        )

        let profile = store.addProfile(draft, to: drink)

        XCTAssertEqual(profile.dose, 100)
    }

    func test_addProfileFromWizard_normalizesEveryStepDoseAndPreservesBlank() throws {
        let drink = store.addDrink(name: "拿铁", type: .espresso)
        let plan = try XCTUnwrap(GrindStepPlan(steps: [
            GrindStep(grind: 20, motor: 1100, feed: 60, dose: StepDose(grams: 101)),
            GrindStep(grind: 50, motor: 1200, feed: 70, dose: StepDose(grams: 0.5)),
            GrindStep(grind: 80, motor: 1300, feed: 80, dose: StepDose(grams: nil))
        ]))
        let draft = NewProfileDraft(
            name: "三段", beanIDs: [], grinderID: nil, dose: 101, stepPlan: plan
        )

        let profile = store.addProfile(draft, to: drink)

        XCTAssertEqual(profile.steps.map(\.dose?.grams), [100, 1, nil])
        XCTAssertEqual(profile.dose, 100)
    }

    func test_addProfileFromWizard_allowsFirstStepDoseToBeBlank() throws {
        let drink = store.addDrink(name: "拿铁", type: .espresso)
        let plan = GrindStepPlan(first: GrindStep(
            grind: 20, motor: 1100, feed: 60, dose: StepDose(grams: nil)
        ))
        let draft = NewProfileDraft(
            name: "空白豆重", beanIDs: [], grinderID: nil, dose: nil, stepPlan: plan
        )

        let profile = store.addProfile(draft, to: drink)

        XCTAssertNil(profile.dose)
        XCTAssertEqual(profile.steps[0].dose, StepDose(grams: nil))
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

    func test_deleteDrink_removesUnusedCustomPhoto() throws {
        let drink = store.addDrink(name: "奶咖", type: .espresso)
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let fileURL = directory.appendingPathComponent("custom.jpg")
        try Data("photo".utf8).write(to: fileURL)
        drink.customIconPath = "custom.jpg"

        store.deleteDrink(drink, in: directory)

        XCTAssertFalse(FileManager.default.fileExists(atPath: fileURL.path))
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

    func test_addProfile_capturesDefaultOnlyAtCreation() {
        let drink = store.addDrink(name: "拿铁", type: .espresso)
        let first = store.addGrinder(id: UUID(), name: "模拟器")
        let second = store.addGrinder(id: UUID(), name: "真实磨豆机")
        let existing = store.addProfile(name: "旧配置", to: drink)

        store.setDefaultGrinder(second)
        let created = store.addProfile(name: "新配置", to: drink)

        XCTAssertEqual(created.grinderId, second.id)
        XCTAssertEqual(existing.grinderId, first.id, "切换默认不得改写已有配置")
    }

    func test_addFirstGrinder_automaticallyBecomesDefault() {
        let grinder = store.addGrinder(id: UUID(), name: "吧台磨")

        XCTAssertTrue(grinder.isDefault)
    }

    func test_setDefaultGrinder_movesTheOnlyDefaultFlag() throws {
        let first = store.addGrinder(id: UUID(), name: "吧台磨")
        let second = store.addGrinder(id: UUID(), name: "手冲磨")
        XCTAssertTrue(first.isDefault)
        XCTAssertFalse(second.isDefault, "后续设备不能自动抢占默认")

        store.setDefaultGrinder(second)

        let defaults = try context.fetch(FetchDescriptor<Grinder>()).filter(\.isDefault)
        XCTAssertEqual(defaults.map(\.id), [second.id])
    }

    func test_renameGrinder_trimsAndPersistsOnlyTheName() {
        let id = UUID()
        let grinder = store.addGrinder(id: id, name: "吧台磨")

        store.renameGrinder(grinder, to: "  手冲磨  ")

        XCTAssertEqual(grinder.id, id)
        XCTAssertEqual(grinder.name, "手冲磨")
    }

    func test_deleteGrinder_rejectsTransferToDeletedOrUnknownGrinder() throws {
        let drink = store.addDrink(name: "手冲", type: .pourover)
        let deleted = store.addGrinder(id: UUID(), name: "吧台磨")
        let profile = store.addProfile(name: "原配置", to: drink)
        let unknown = Grinder(id: UUID(), name: "未登记")

        let selfTransfer = store.deleteGrinder(deleted, transferProfilesTo: deleted)
        let unknownTransfer = store.deleteGrinder(deleted, transferProfilesTo: unknown)

        XCTAssertFalse(selfTransfer)
        XCTAssertFalse(unknownTransfer)
        XCTAssertEqual(try context.fetchCount(FetchDescriptor<Grinder>()), 1)
        XCTAssertEqual(profile.grinderId, deleted.id)
    }

    func test_deleteDefaultWithMultipleRemaining_usesSelectedReplacement() throws {
        let deleted = store.addGrinder(id: UUID(), name: "吧台磨")
        let other = store.addGrinder(id: UUID(), name: "手冲磨")
        let replacement = store.addGrinder(id: UUID(), name: "意式磨")

        let didDelete = store.deleteGrinder(deleted, replacementDefault: replacement)

        XCTAssertTrue(didDelete)
        let grinders = try context.fetch(FetchDescriptor<Grinder>())
        XCTAssertEqual(grinders.filter(\.isDefault).map(\.id), [replacement.id])
        XCTAssertFalse(try XCTUnwrap(grinders.first { $0.id == other.id }).isDefault)
    }

    func test_deleteDefaultWithMultipleRemaining_requiresExplicitReplacement() throws {
        let drink = store.addDrink(name: "手冲", type: .pourover)
        let deleted = store.addGrinder(id: UUID(), name: "吧台磨")
        store.addGrinder(id: UUID(), name: "手冲磨")
        store.addGrinder(id: UUID(), name: "意式磨")
        let profile = store.addProfile(name: "原默认配置", to: drink)

        let didDelete = store.deleteGrinder(deleted, replacementDefault: nil)

        XCTAssertFalse(didDelete)
        XCTAssertEqual(try context.fetchCount(FetchDescriptor<Grinder>()), 3)
        XCTAssertEqual(profile.grinderId, deleted.id, "拒绝删除时不得部分修改配置")
    }

    func test_deleteDefaultWithOneRemaining_promotesRemainingGrinder() throws {
        let deleted = store.addGrinder(id: UUID(), name: "吧台磨")
        let remaining = store.addGrinder(id: UUID(), name: "手冲磨")

        store.deleteGrinder(deleted)

        let persisted = try XCTUnwrap(context.fetch(FetchDescriptor<Grinder>()).first { $0.id == remaining.id })
        XCTAssertTrue(persisted.isDefault)
    }

    func test_deleteGrinderWithTransfer_movesOnlyDeletedGrindersProfiles() {
        let drink = store.addDrink(name: "手冲", type: .pourover)
        let deleted = store.addGrinder(id: UUID(), name: "吧台磨")
        let destination = store.addGrinder(id: UUID(), name: "手冲磨")
        let affected = store.addProfile(name: "待转移配置", to: drink)
        let alreadyUnassigned = store.addProfile(name: "未关联配置", to: drink)
        alreadyUnassigned.grinderId = nil
        store.setDefaultGrinder(destination)
        let unrelated = store.addProfile(name: "其他配置", to: drink)

        store.deleteGrinder(deleted, transferProfilesTo: destination)

        XCTAssertEqual(affected.grinderId, destination.id)
        XCTAssertNil(alreadyUnassigned.grinderId, "原本未关联的配置不属于批量转移范围")
        XCTAssertEqual(unrelated.grinderId, destination.id)
    }

    func test_deleteGrinderWithoutTransfer_leavesOnlyItsProfilesUnassigned() {
        let drink = store.addDrink(name: "手冲", type: .pourover)
        let deleted = store.addGrinder(id: UUID(), name: "吧台磨")
        let other = store.addGrinder(id: UUID(), name: "手冲磨")
        let affected = store.addProfile(name: "待转移配置", to: drink)
        store.setDefaultGrinder(other)
        let unrelated = store.addProfile(name: "其他配置", to: drink)

        store.deleteGrinder(deleted)

        XCTAssertNil(affected.grinderId)
        XCTAssertEqual(unrelated.grinderId, other.id)
    }

    func test_deleteGrinder_keepsRecordNameSnapshot() throws {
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
        XCTAssertEqual(record.grinderName, "吧台磨", "删除不影响历史设备名快照")
    }
}

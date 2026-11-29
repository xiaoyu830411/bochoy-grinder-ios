import XCTest
import SwiftData
@testable import BochoyGrinder

/// M2a：正式持久化（磁盘容器跨实例保留数据）与幂等种子数据。
final class PersistenceStoreTests: XCTestCase {

    private var tempDirectory: URL!

    override func setUpWithError() throws {
        tempDirectory = FileManager.default.temporaryDirectory
            .appendingPathComponent("bochoy-tests-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: tempDirectory, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: tempDirectory)
    }

    private var storeURL: URL { tempDirectory.appendingPathComponent("test.store") }

    // MARK: - 磁盘持久化

    func test_diskContainer_dataSurvivesAcrossContainerInstances() throws {
        let first = try PersistentStore.makeContainer(at: storeURL)
        let context = ModelContext(first)
        context.insert(Drink(name: "Dirty", type: .other, sortOrder: 0))
        try context.save()

        let second = try PersistentStore.makeContainer(at: storeURL)
        let drinks = try ModelContext(second).fetch(FetchDescriptor<Drink>())
        XCTAssertEqual(drinks.count, 1)
        XCTAssertEqual(drinks.first?.name, "Dirty")
    }

    func test_manualBundledDrinkIcon_survivesAcrossContainerInstances() throws {
        let first = try PersistentStore.makeContainer(at: storeURL)
        let context = ModelContext(first)
        let drink = Drink(name: "特调", type: .other, sortOrder: 0)
        drink.defaultIconRaw = DrinkDefaultImage.mocha.rawValue
        context.insert(drink)
        try context.save()

        let second = try PersistentStore.makeContainer(at: storeURL)
        let restored = try XCTUnwrap(ModelContext(second).fetch(FetchDescriptor<Drink>()).first)

        XCTAssertEqual(restored.icon, .bundled(.mocha))
    }

    func test_customDrinkIconPath_survivesAcrossContainerInstances() throws {
        let first = try PersistentStore.makeContainer(at: storeURL)
        let context = ModelContext(first)
        let drink = Drink(name: "特调", type: .other, sortOrder: 0)
        drink.customIconPath = "\(drink.id.uuidString).jpg"
        context.insert(drink)
        try context.save()

        let second = try PersistentStore.makeContainer(at: storeURL)
        let restored = try XCTUnwrap(ModelContext(second).fetch(FetchDescriptor<Drink>()).first)

        XCTAssertEqual(restored.icon, .custom(drink.customIconPath!))
    }

    func test_legacyDrinkStore_lightweightMigrationPreservesExistingName() throws {
        let legacySchema = Schema(versionedSchema: DrinkIconLegacySchema.self)
        let legacy = try ModelContainer(
            for: legacySchema,
            configurations: ModelConfiguration(url: storeURL)
        )
        let legacyContext = ModelContext(legacy)
        legacyContext.insert(DrinkIconLegacySchema.Drink(name: "拿铁", sortOrder: 0))
        try legacyContext.save()

        let current = try ModelContainer(
            for: Drink.self,
            configurations: ModelConfiguration(url: storeURL)
        )
        let restored = try XCTUnwrap(ModelContext(current).fetch(FetchDescriptor<Drink>()).first)

        XCTAssertEqual(restored.name, "拿铁")
    }

    func test_completedGrindRecord_snapshotSurvivesAcrossContainerInstances() throws {
        let first = try PersistentStore.makeContainer(at: storeURL)
        let context = ModelContext(first)
        let record = GrindRecord(
            origin: .appSession, manuallyStopped: false,
            startedAt: Date(timeIntervalSince1970: 1_000), endedAt: Date(timeIntervalSince1970: 1_020),
            configId: UUID(), configName: "拿铁标准", drinkName: "拿铁",
            bagIds: [], bagNames: [], grinderName: "吧台磨",
            grind: 830, motor: 1200, feed: 88, localCountdownSeconds: 12
        )
        record.pending = false
        context.insert(record)
        try context.save()

        let second = try PersistentStore.makeContainer(at: storeURL)
        let restored = try XCTUnwrap(ModelContext(second).fetch(FetchDescriptor<GrindRecord>()).first)

        XCTAssertEqual(restored.grind, 830)
        XCTAssertEqual(restored.grinderName, "吧台磨")
        XCTAssertFalse(restored.pending)
    }

    func test_containersAtDifferentURLs_areIsolated() throws {
        let other = try PersistentStore.makeContainer(
            at: tempDirectory.appendingPathComponent("other.store")
        )
        try ModelContext(other).insert(Drink(name: "别的店", type: .other, sortOrder: 0))

        let own = try PersistentStore.makeContainer(at: storeURL)
        let drinks = try ModelContext(own).fetch(FetchDescriptor<Drink>())
        XCTAssertEqual(drinks.count, 0, "不同 store 文件的数据不得互相污染")
    }

    // MARK: - 种子数据

    func test_seed_emptyStore_insertsDefaultDrinkAndProfile() throws {
        let container = try PersistentStore.makeContainer(at: storeURL)
        let context = ModelContext(container)
        let (drink, profile) = try SeedData.ensureSeeded(in: context)

        XCTAssertEqual(drink.name, "拿铁")
        XCTAssertEqual(profile.name, "拿铁标准")
        XCTAssertEqual(profile.grind, 830)
        XCTAssertEqual(profile.motor, 1200)
        XCTAssertEqual(profile.feed, 88)
        XCTAssertEqual(profile.dose, 18)
        XCTAssertEqual(profile.drinkId, drink.id)

        XCTAssertEqual(try context.fetchCount(FetchDescriptor<Drink>()), 1)
        XCTAssertEqual(try context.fetchCount(FetchDescriptor<GrindProfile>()), 1)
    }

    func test_seed_calledTwice_doesNotDuplicate() throws {
        let container = try PersistentStore.makeContainer(at: storeURL)
        let context = ModelContext(container)
        _ = try SeedData.ensureSeeded(in: context)
        _ = try SeedData.ensureSeeded(in: context)

        XCTAssertEqual(try context.fetchCount(FetchDescriptor<Drink>()), 1)
        XCTAssertEqual(try context.fetchCount(FetchDescriptor<GrindProfile>()), 1)
    }

    func test_seed_existingUserData_returnsExisting_notDefaults() throws {
        let container = try PersistentStore.makeContainer(at: storeURL)
        let context = ModelContext(container)
        let myDrink = Drink(name: "我的手冲", type: .pourover, sortOrder: 0)
        let myProfile = GrindProfile(
            name: "自定义", drinkId: myDrink.id, beanIds: [], grinderId: nil,
            dose: 15, grind: 500, motor: 900, feed: 60
        )
        context.insert(myDrink)
        context.insert(myProfile)
        try context.save()

        let (drink, profile) = try SeedData.ensureSeeded(in: context)
        XCTAssertEqual(drink.id, myDrink.id)
        XCTAssertEqual(profile.id, myProfile.id)
        XCTAssertEqual(try context.fetchCount(FetchDescriptor<Drink>()), 1, "不得插入默认饮品覆盖用户数据")
    }

    func test_seed_drinkWithoutProfile_repairsDefaultProfileForThatDrink() throws {
        let container = try PersistentStore.makeContainer(at: storeURL)
        let context = ModelContext(container)
        let lonely = Drink(name: "冷萃", type: .coldBrew, sortOrder: 0)
        context.insert(lonely)
        try context.save()

        let (drink, profile) = try SeedData.ensureSeeded(in: context)
        XCTAssertEqual(drink.id, lonely.id)
        XCTAssertEqual(profile.drinkId, lonely.id, "修复的配置必须挂在现有饮品上，而不是新建默认饮品")
        XCTAssertEqual(try context.fetchCount(FetchDescriptor<Drink>()), 1)
    }

    func test_seed_persistsAcrossContainers() throws {
        let first = try PersistentStore.makeContainer(at: storeURL)
        _ = try SeedData.ensureSeeded(in: ModelContext(first))

        // 模拟 App 重启：新容器 + 再次 ensureSeeded，数据仍在且不重复
        let second = try PersistentStore.makeContainer(at: storeURL)
        let context = ModelContext(second)
        _ = try SeedData.ensureSeeded(in: context)
        XCTAssertEqual(try context.fetchCount(FetchDescriptor<Drink>()), 1)
        XCTAssertEqual(try context.fetchCount(FetchDescriptor<GrindProfile>()), 1)
    }
}

/// 本轮之前的饮品表结构，用于验证新增可选图标字段可轻量迁移。
private enum DrinkIconLegacySchema: VersionedSchema {
    static var versionIdentifier: Schema.Version { Schema.Version(1, 0, 0) }
    static var models: [any PersistentModel.Type] { [Drink.self] }

    @Model
    final class Drink {
        var id: UUID
        var name: String
        var typeRaw: String
        var sortOrder: Int

        init(name: String, sortOrder: Int) {
            id = UUID()
            self.name = name
            typeRaw = "espresso"
            self.sortOrder = sortOrder
        }
    }
}

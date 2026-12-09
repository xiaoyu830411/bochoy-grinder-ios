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

    func test_legacyProfileStore_withoutStepData_lightweightMigrationPreservesSingleStep() throws {
        let legacy = try ModelContainer(
            for: Schema(versionedSchema: MultiStepProfileLegacySchema.self),
            configurations: ModelConfiguration(url: storeURL)
        )
        let legacyContext = ModelContext(legacy)
        legacyContext.insert(MultiStepProfileLegacySchema.GrindProfile(
            name: "旧配置", grind: 20, motor: 1200, feed: 88
        ))
        try legacyContext.save()

        let current = try ModelContainer(
            for: GrindProfile.self,
            configurations: ModelConfiguration(url: storeURL)
        )
        let restored = try XCTUnwrap(ModelContext(current).fetch(FetchDescriptor<GrindProfile>()).first)

        XCTAssertEqual(restored.steps, [GrindStep(grind: 20, motor: 1200, feed: 88, dose: StepDose(grams: 18))])
    }

    func test_profile_multipleSteps_surviveAcrossContainerInstances() throws {
        let first = try PersistentStore.makeContainer(at: storeURL)
        let profile = GrindProfile(
            name: "三明治", drinkId: nil, beanIds: [], grinderId: nil,
            dose: 18, grind: 830, motor: 1200, feed: 88
        )
        let expected = [
            GrindStep(grind: 20, motor: 1100, feed: 60),
            GrindStep(grind: 50, motor: 1200, feed: 70),
            GrindStep(grind: 80, motor: 1300, feed: 80)
        ]
        profile.steps = expected
        let context = ModelContext(first)
        context.insert(profile)
        try context.save()

        let second = try PersistentStore.makeContainer(at: storeURL)
        let restored = try XCTUnwrap(ModelContext(second).fetch(FetchDescriptor<GrindProfile>()).first)

        XCTAssertEqual(restored.steps, expected)
    }

    func test_legacyMultiStepProfile_sharedDoseIsCopiedToEveryExistingStep() throws {
        let first = try PersistentStore.makeContainer(at: storeURL)
        let profile = GrindProfile(
            name: "旧三明治", drinkId: nil, beanIds: [], grinderId: nil,
            dose: 18, grind: 20, motor: 1100, feed: 60
        )
        profile.extraStepsData = Data(#"[{"grind":50,"motor":1200,"feed":70}]"#.utf8)
        let context = ModelContext(first)
        context.insert(profile)
        try context.save()

        let second = try PersistentStore.makeContainer(at: storeURL)
        let restored = try XCTUnwrap(ModelContext(second).fetch(FetchDescriptor<GrindProfile>()).first)

        XCTAssertEqual(restored.steps.count, 2)
        XCTAssertEqual(restored.steps.map(\.dose?.grams), [18, 18])
    }

    func test_explicitBlankExtraStepDose_staysBlankAcrossContainerInstances() throws {
        let first = try PersistentStore.makeContainer(at: storeURL)
        let profile = GrindProfile(
            name: "空白豆重", drinkId: nil, beanIds: [], grinderId: nil,
            dose: 18, grind: 20, motor: 1100, feed: 60
        )
        profile.steps = [
            GrindStep(grind: 20, motor: 1100, feed: 60, dose: StepDose(grams: 18)),
            GrindStep(grind: 50, motor: 1200, feed: 70, dose: StepDose(grams: nil))
        ]
        let context = ModelContext(first)
        context.insert(profile)
        try context.save()

        let second = try PersistentStore.makeContainer(at: storeURL)
        let restored = try XCTUnwrap(ModelContext(second).fetch(FetchDescriptor<GrindProfile>()).first)

        XCTAssertEqual(restored.steps[0].dose?.grams, 18)
        XCTAssertNotNil(restored.steps[1].dose)
        XCTAssertNil(restored.steps[1].dose?.grams)
        XCTAssertEqual(restored.dose, 18)
    }

    func test_stepsSetter_mirrorsFirstStepDose() {
        let profile = GrindProfile(
            name: "首段豆重", drinkId: nil, beanIds: [], grinderId: nil,
            dose: 18, grind: 20, motor: 1100, feed: 60
        )

        profile.steps = [GrindStep(grind: 20, motor: 1100, feed: 60, dose: StepDose(grams: 20))]

        XCTAssertEqual(profile.dose, 20)
    }

    func test_stepsSetter_firstStepBlankDose_clearsLegacyScalarMirror() {
        let profile = GrindProfile(
            name: "首段空白", drinkId: nil, beanIds: [], grinderId: nil,
            dose: 18, grind: 20, motor: 1100, feed: 60
        )

        profile.steps = [GrindStep(grind: 20, motor: 1100, feed: 60, dose: StepDose(grams: nil))]

        XCTAssertNil(profile.dose)
    }

    func test_legacyRecordStore_withoutRunData_readsAsComplete() throws {
        let legacy = try ModelContainer(
            for: Schema(versionedSchema: MultiStepRecordLegacySchema.self),
            configurations: ModelConfiguration(url: storeURL)
        )
        let legacyContext = ModelContext(legacy)
        legacyContext.insert(MultiStepRecordLegacySchema.GrindRecord())
        try legacyContext.save()

        let current = try ModelContainer(
            for: GrindRecord.self,
            configurations: ModelConfiguration(url: storeURL)
        )
        let restored = try XCTUnwrap(ModelContext(current).fetch(FetchDescriptor<GrindRecord>()).first)

        XCTAssertEqual(restored.runStatus, .complete)
    }

    func test_legacyRecordStore_withoutPlannedStepCount_readsAsSingleStep() throws {
        let legacy = try ModelContainer(
            for: Schema(versionedSchema: MultiStepRecordLegacySchema.self),
            configurations: ModelConfiguration(url: storeURL)
        )
        let legacyContext = ModelContext(legacy)
        legacyContext.insert(MultiStepRecordLegacySchema.GrindRecord())
        try legacyContext.save()

        let current = try ModelContainer(
            for: GrindRecord.self,
            configurations: ModelConfiguration(url: storeURL)
        )
        let restored = try XCTUnwrap(ModelContext(current).fetch(FetchDescriptor<GrindRecord>()).first)

        XCTAssertEqual(restored.plannedStepCount, 1)
    }

    func test_record_incompleteStatus_survivesAcrossContainerInstances() throws {
        let first = try PersistentStore.makeContainer(at: storeURL)
        let context = ModelContext(first)
        let record = GrindRecord(
            origin: .appSession, manuallyStopped: true,
            startedAt: Date(timeIntervalSince1970: 1_000), endedAt: Date(timeIntervalSince1970: 1_020),
            configId: nil, configName: "三段", drinkName: "拿铁",
            bagIds: [], bagNames: [], grinderName: nil,
            grind: 20, motor: 1200, feed: 88
        )
        record.runStatus = .incomplete
        context.insert(record)
        try context.save()

        let second = try PersistentStore.makeContainer(at: storeURL)
        let restored = try XCTUnwrap(ModelContext(second).fetch(FetchDescriptor<GrindRecord>()).first)

        XCTAssertEqual(restored.runStatus, .incomplete)
    }

    func test_record_actualStepSnapshots_surviveAcrossContainerInstances() throws {
        let first = try PersistentStore.makeContainer(at: storeURL)
        let context = ModelContext(first)
        let record = GrindRecord(
            origin: .appSession, manuallyStopped: true,
            startedAt: Date(timeIntervalSince1970: 1_000), endedAt: Date(timeIntervalSince1970: 1_020),
            configId: nil, configName: "三段", drinkName: "拿铁",
            bagIds: [], bagNames: [], grinderName: nil,
            grind: 20, motor: 1200, feed: 88
        )
        let expected = [GrindStepSnapshot(
            parameters: GrindStep(grind: 20, motor: 1200, feed: 88),
            startedAt: Date(timeIntervalSince1970: 1_000),
            endedAt: Date(timeIntervalSince1970: 1_020),
            originRaw: "appInitiated", manuallyStopped: true
        )]
        record.stepSnapshots = expected
        context.insert(record)
        try context.save()

        let second = try PersistentStore.makeContainer(at: storeURL)
        let restored = try XCTUnwrap(ModelContext(second).fetch(FetchDescriptor<GrindRecord>()).first)

        XCTAssertEqual(restored.stepSnapshots, expected)
    }

    func test_legacyActualStepSnapshot_withoutDoseKey_keepsDoseMarkerAbsent() throws {
        let first = try PersistentStore.makeContainer(at: storeURL)
        let context = ModelContext(first)
        let record = GrindRecord(
            origin: .appSession, manuallyStopped: false,
            startedAt: Date(timeIntervalSince1970: 1_000), endedAt: Date(timeIntervalSince1970: 1_020),
            configId: nil, configName: "旧多段", drinkName: "拿铁",
            bagIds: [], bagNames: [], grinderName: nil,
            grind: 20, motor: 1200, feed: 88
        )
        record.runStepsData = Data(#"[{"parameters":{"grind":20,"motor":1200,"feed":88},"startedAt":1000,"endedAt":1020,"originRaw":"appInitiated","manuallyStopped":false}]"#.utf8)
        context.insert(record)
        try context.save()

        let second = try PersistentStore.makeContainer(at: storeURL)
        let restored = try XCTUnwrap(ModelContext(second).fetch(FetchDescriptor<GrindRecord>()).first)

        XCTAssertEqual(restored.stepSnapshots.count, 1)
        XCTAssertNil(restored.stepSnapshots[0].parameters.dose)
    }

    func test_record_plannedStepCount_survivesAcrossContainerInstances() throws {
        let first = try PersistentStore.makeContainer(at: storeURL)
        let context = ModelContext(first)
        let record = GrindRecord(
            origin: .appSession, manuallyStopped: true,
            startedAt: Date(timeIntervalSince1970: 1_000), endedAt: Date(timeIntervalSince1970: 1_020),
            configId: nil, configName: "三段", drinkName: "拿铁",
            bagIds: [], bagNames: [], grinderName: nil,
            grind: 20, motor: 1200, feed: 88
        )
        record.plannedStepCount = 3
        context.insert(record)
        try context.save()

        let second = try PersistentStore.makeContainer(at: storeURL)
        let restored = try XCTUnwrap(ModelContext(second).fetch(FetchDescriptor<GrindRecord>()).first)

        XCTAssertEqual(restored.plannedStepCount, 3)
    }
}

private enum MultiStepRecordLegacySchema: VersionedSchema {
    static var versionIdentifier: Schema.Version { Schema.Version(1, 0, 0) }
    static var models: [any PersistentModel.Type] { [GrindRecord.self] }

    @Model
    final class GrindRecord {
        var id: UUID
        var originRaw: String
        var manuallyStopped: Bool
        var startedAt: Date
        var endedAt: Date
        var configId: UUID?
        var configName: String?
        var drinkName: String?
        var bagIds: [UUID]
        var bagNames: [String]
        var grinderName: String?
        var grind: Int?
        var motor: Int?
        var feed: Int?
        var localCountdownSeconds: Double?
        var beanWeight: Double?
        var groundWeight: Double?
        var temperature: Double?
        var humidity: Double?
        var liquidWeight: Double?
        var brewTime: Double?
        var rating: Int?
        var acidity: Int?
        var sweetness: Int?
        var bitterness: Int?
        var astringency: Int?
        var notes: String?
        var pending: Bool

        init() {
            id = UUID()
            originRaw = "appSession"
            manuallyStopped = false
            startedAt = Date(timeIntervalSince1970: 1_000)
            endedAt = Date(timeIntervalSince1970: 1_020)
            configId = nil
            configName = "旧配置"
            drinkName = "拿铁"
            bagIds = []
            bagNames = []
            grinderName = nil
            grind = 830
            motor = 1200
            feed = 88
            localCountdownSeconds = nil
            beanWeight = nil
            groundWeight = nil
            temperature = nil
            humidity = nil
            liquidWeight = nil
            brewTime = nil
            rating = nil
            acidity = nil
            sweetness = nil
            bitterness = nil
            astringency = nil
            notes = nil
            pending = true
        }
    }
}

private enum MultiStepProfileLegacySchema: VersionedSchema {
    static var versionIdentifier: Schema.Version { Schema.Version(1, 0, 0) }
    static var models: [any PersistentModel.Type] { [GrindProfile.self] }

    @Model
    final class GrindProfile {
        var id: UUID
        var name: String
        var drinkId: UUID?
        var beanIds: [UUID]
        var grinderId: UUID?
        var dose: Double?
        var grind: Int
        var motor: Int
        var feed: Int
        var localCountdownSeconds: Double?
        var createdAt: Date

        init(name: String, grind: Int, motor: Int, feed: Int) {
            id = UUID()
            self.name = name
            drinkId = nil
            beanIds = []
            grinderId = nil
            dose = 18
            self.grind = grind
            self.motor = motor
            self.feed = feed
            localCountdownSeconds = nil
            createdAt = Date()
        }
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

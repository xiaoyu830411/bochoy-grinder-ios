import XCTest
import SwiftData
@testable import BochoyGrinder

/// DECISIONS.md §2/§3：SwiftData 本地持久化、多豆无损、快照保留。
@MainActor
final class DomainPersistenceTests: XCTestCase {

    private func makeContainer() throws -> ModelContainer {
        try ModelContainer(
            for: Drink.self, GrindProfile.self, GrindRecord.self,
            configurations: ModelConfiguration(isStoredInMemoryOnly: true)
        )
    }

    func test_grindProfile_multiBeanIds_roundtripLossless() throws {
        let context = ModelContext(try makeContainer())
        let beans = [UUID(), UUID(), UUID()]
        let profile = GrindProfile(
            name: "测试配置", drinkId: nil, beanIds: beans, grinderId: nil,
            dose: 18, grind: 830, motor: 1200, feed: 88
        )
        context.insert(profile)
        try context.save()
        let fetched = try context.fetch(FetchDescriptor<GrindProfile>())
        XCTAssertEqual(fetched.first?.beanIds, beans, "多豆关联必须无损（原型只存首豆的缺陷不得复现）")
    }

    func test_record_snapshotSurvivesSourceDeletion() throws {
        let context = ModelContext(try makeContainer())
        let drink = Drink(name: "拿铁", type: .espresso, sortOrder: 0)
        let profile = GrindProfile(
            name: "标准", drinkId: drink.id, beanIds: [], grinderId: nil,
            dose: 18, grind: 830, motor: 1200, feed: 88
        )
        let record = GrindRecord(
            origin: .appSession, manuallyStopped: false,
            startedAt: Date(), endedAt: Date(),
            configId: profile.id, configName: profile.name, drinkName: drink.name,
            bagIds: [], bagNames: [], grinderName: "CRYSTAL-E57C",
            grind: 830, motor: 1200, feed: 88
        )
        context.insert(drink)
        context.insert(profile)
        context.insert(record)
        try context.save()

        context.delete(drink)
        context.delete(profile)
        try context.save()

        let records = try context.fetch(FetchDescriptor<GrindRecord>())
        XCTAssertEqual(records.count, 1, "删除源实体不级联删除记录（ADR 0006 快照保留）")
        XCTAssertEqual(records.first?.configName, "标准")
        XCTAssertEqual(records.first?.drinkName, "拿铁")
        XCTAssertEqual(records.first?.grind, 830)
    }

    func test_record_tasteDimensionsAndAnnotations_roundtrip() throws {
        let context = ModelContext(try makeContainer())
        let record = GrindRecord(
            origin: .appSession, manuallyStopped: false,
            startedAt: Date(), endedAt: Date(),
            configId: nil, configName: nil, drinkName: nil,
            bagIds: [], bagNames: [], grinderName: nil,
            grind: nil, motor: nil, feed: nil
        )
        record.rating = 5
        record.acidity = 3
        record.sweetness = 4
        record.bitterness = 2
        record.astringency = 1
        record.notes = "均衡"
        record.recomputePending()
        context.insert(record)
        try context.save()

        let fetched = try context.fetch(FetchDescriptor<GrindRecord>()).first
        XCTAssertEqual(fetched?.rating, 5)
        XCTAssertEqual(fetched?.acidity, 3)
        XCTAssertEqual(fetched?.sweetness, 4)
        XCTAssertEqual(fetched?.bitterness, 2)
        XCTAssertEqual(fetched?.astringency, 1)
        XCTAssertEqual(fetched?.notes, "均衡")
        XCTAssertEqual(fetched?.pending, false)
    }
}

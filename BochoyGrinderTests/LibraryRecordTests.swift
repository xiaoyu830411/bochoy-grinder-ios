import XCTest
import SwiftData
@testable import BochoyGrinder

final class LibraryRecordTests: XCTestCase {

    func test_deleteRecord_removesOnlyTargetRecord() throws {
        let container = try ModelContainer(
            for: Drink.self, GrindProfile.self, GrindRecord.self, Bean.self, Grinder.self,
            configurations: ModelConfiguration(isStoredInMemoryOnly: true)
        )
        let context = ModelContext(container)
        let store = LibraryStore(context: context)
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

        store.deleteRecord(record)

        XCTAssertEqual(try context.fetchCount(FetchDescriptor<GrindRecord>()), 0)
        XCTAssertEqual(try context.fetchCount(FetchDescriptor<GrindProfile>()), 1)
    }
}

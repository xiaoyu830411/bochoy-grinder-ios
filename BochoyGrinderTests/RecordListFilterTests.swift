import XCTest
@testable import BochoyGrinder

final class RecordRatingStarsTests: XCTestCase {

    func test_threeStarRating_returnsThreeFilledAndTwoUnfilledStars() {
        XCTAssertEqual(RecordRatingStars.stars(for: 3), [true, true, true, false, false])
    }

    func test_fiveStarRating_returnsFiveFilledStars() {
        XCTAssertEqual(RecordRatingStars.stars(for: 5), [true, true, true, true, true])
    }
}

final class RecordListFilterTests: XCTestCase {

    func test_pendingFilter_returnsOnlyPendingRecords() {
        let pending = GrindRecord(
            origin: .physicalSession, manuallyStopped: false,
            startedAt: Date(), endedAt: Date(),
            configId: nil, configName: nil, drinkName: nil,
            bagIds: [], bagNames: [], grinderName: nil,
            grind: nil, motor: nil, feed: nil
        )
        let complete = GrindRecord(
            origin: .appSession, manuallyStopped: false,
            startedAt: Date(), endedAt: Date(),
            configId: nil, configName: "标准", drinkName: "拿铁",
            bagIds: [], bagNames: [], grinderName: nil,
            grind: 830, motor: 1200, feed: 88
        )
        complete.rating = 3
        complete.recomputePending()

        let result = RecordListFilter.pending.apply(to: [pending, complete])

        XCTAssertEqual(result.map(\.id), [pending.id])
    }

    func test_currentBadge_marksOnlyNewestRecordForEachConfig() {
        let firstConfig = UUID()
        let secondConfig = UUID()
        let old = makeRecord(configID: firstConfig, startedAt: 100)
        let latest = makeRecord(configID: firstConfig, startedAt: 200)
        let other = makeRecord(configID: secondConfig, startedAt: 150)

        let current = RecordCurrency.currentIDs(in: [old, latest, other])

        XCTAssertEqual(current, [latest.id, other.id])
    }

    func test_currentBadge_pendingLatestRecordRemainsCurrent() {
        let configID = UUID()
        let old = makeRecord(configID: configID, startedAt: 100)
        let latest = makeRecord(configID: configID, startedAt: 200)
        latest.pending = true
        old.pending = false

        XCTAssertEqual(RecordCurrency.currentIDs(in: [old, latest]), [latest.id])
    }

    func test_currentBadge_physicalRecordWithoutConfigIsNeverCurrent() {
        let physical = makeRecord(configID: nil, startedAt: 100)

        XCTAssertTrue(RecordCurrency.currentIDs(in: [physical]).isEmpty)
    }

    private func makeRecord(configID: UUID?, startedAt: TimeInterval) -> GrindRecord {
        GrindRecord(
            origin: configID == nil ? .physicalSession : .appSession, manuallyStopped: false,
            startedAt: Date(timeIntervalSince1970: startedAt),
            endedAt: Date(timeIntervalSince1970: startedAt + 10),
            configId: configID, configName: "标准", drinkName: "拿铁",
            bagIds: [], bagNames: [], grinderName: nil,
            grind: 830, motor: 1200, feed: 88
        )
    }
}

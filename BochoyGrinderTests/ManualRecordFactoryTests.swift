import XCTest
@testable import BochoyGrinder

/// M2c 对账补记：来源 manualReconciliation；参数取用户编辑值（默认可由配置快照预填）；
/// 快照字段完整；建档后进入待补状态。
final class ManualRecordFactoryTests: XCTestCase {

    private let context = RecordFactory.ConfigContext(
        configId: UUID(), configName: "拿铁标准", drinkName: "拿铁",
        bagIds: [UUID()], bagNames: ["耶加"], grinderName: "吧台磨", referenceDose: 18
    )

    func test_manualRecord_originIsManualReconciliation() {
        let record = RecordFactory.makeManualRecord(
            context: context, parameters: GrindParameters(grind: 800, motor: 1100, feed: 80),
            startedAt: Date(), endedAt: Date()
        )
        XCTAssertEqual(record.origin, .manualReconciliation)
        XCTAssertFalse(record.manuallyStopped)
    }

    func test_manualRecord_usesEditedParameters_notConfigStoredValues() {
        // 对账允许按机身实际修正参数（CONTEXT 对账）：记录必须保留编辑后的值
        let edited = GrindParameters(grind: 777, motor: 999, feed: 66)
        let record = RecordFactory.makeManualRecord(
            context: context, parameters: edited, startedAt: Date(), endedAt: Date()
        )
        XCTAssertEqual(record.grind, 777)
        XCTAssertEqual(record.motor, 999)
        XCTAssertEqual(record.feed, 66)
    }

    func test_manualRecord_keepsSnapshotFields() {
        let record = RecordFactory.makeManualRecord(
            context: context, parameters: GrindParameters(grind: 800, motor: 1100, feed: 80),
            startedAt: Date(), endedAt: Date()
        )
        XCTAssertEqual(record.configName, "拿铁标准")
        XCTAssertEqual(record.drinkName, "拿铁")
        XCTAssertEqual(record.bagNames, ["耶加"])
        XCTAssertEqual(record.grinderName, "吧台磨")
    }

    func test_manualRecord_startsPending() {
        let record = RecordFactory.makeManualRecord(
            context: context, parameters: GrindParameters(grind: 800, motor: 1100, feed: 80),
            startedAt: Date(), endedAt: Date()
        )
        XCTAssertTrue(record.pending, "补记后仍需补录评价信息（评分/液重/萃取时间/备注）")
    }
}

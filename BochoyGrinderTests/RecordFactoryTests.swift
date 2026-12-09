import XCTest
import GrinderBLE
@testable import BochoyGrinder

/// DECISIONS.md §3 / ADR 0006、0007：App 会话建档、待补与历史物理来源映射。
final class RecordFactoryTests: XCTestCase {

    private let params = GrindParameters(grind: 830, motor: 1200, feed: 88)

    private let context = RecordFactory.ConfigContext(
        configId: UUID(), configName: "拿铁标准", drinkName: "拿铁",
        bagIds: [UUID()], bagNames: ["耶加雪菲"], grinderName: "CRYSTAL-E57C",
        referenceDose: 18
    )

    private func appSummary(manuallyStopped: Bool = false) -> SessionSummary {
        SessionSummary(
            origin: .appInitiated, manuallyStopped: manuallyStopped,
            startedAt: Date(timeIntervalSince1970: 1_000),
            endedAt: Date(timeIntervalSince1970: 1_030)
        )
    }

    func test_appSession_recordSnapshotsActualPushedParams() {
        let record = RecordFactory.makeRecord(from: appSummary(), parameters: params, context: context)
        XCTAssertEqual(record.grind, 830)
        XCTAssertEqual(record.motor, 1200)
        XCTAssertEqual(record.feed, 88)
        XCTAssertEqual(record.origin, .appSession)
        XCTAssertEqual(record.configName, "拿铁标准")
        XCTAssertEqual(record.drinkName, "拿铁")
        XCTAssertEqual(record.bagNames, ["耶加雪菲"])
        XCTAssertEqual(record.grinderName, "CRYSTAL-E57C")
        XCTAssertEqual(record.startedAt, Date(timeIntervalSince1970: 1_000))
        XCTAssertEqual(record.endedAt, Date(timeIntervalSince1970: 1_030))
    }

    func test_record_doseFieldsLeftBlank_notPrefilledFromReferenceDose() {
        // ADR 0006：参考豆重是建议值，不得污染实测数据
        let record = RecordFactory.makeRecord(from: appSummary(), parameters: params, context: context)
        XCTAssertNil(record.beanWeight)
        XCTAssertNil(record.groundWeight)
        XCTAssertNil(record.temperature)
        XCTAssertNil(record.humidity)
    }

    func test_manualStop_recordCarriesFlag() {
        let record = RecordFactory.makeRecord(from: appSummary(manuallyStopped: true), parameters: params, context: context)
        XCTAssertTrue(record.manuallyStopped)
    }

    func test_physicalSession_recordHasPhysicalOrigin_andNilConfig() {
        let summary = SessionSummary(
            origin: .physicalButton, manuallyStopped: false,
            startedAt: Date(timeIntervalSince1970: 5_000), endedAt: Date(timeIntervalSince1970: 5_008)
        )
        let record = RecordFactory.makeRecord(from: summary, parameters: nil, context: .empty)
        XCTAssertEqual(record.origin, .physicalSession)
        XCTAssertNil(record.configId)
        XCTAssertNil(record.configName)
        XCTAssertTrue(record.pending, "既有物理来源记录仍保留待补状态；新物理运行不会调用此映射")
    }

    func test_appSession_recordDoesNotStoreCountdownSnapshot() {
        let record = RecordFactory.makeRecord(
            from: appSummary(), parameters: params, context: context
        )

        XCTAssertNil(record.localCountdownSeconds)
    }

    func test_legacyStepWithoutDoseMarker_omitsReferenceDoseText() {
        XCTAssertNil(RecordStepDosePresentation.text(for: nil))
    }

    func test_explicitBlankStepDose_displaysPlaceholder() {
        XCTAssertEqual(RecordStepDosePresentation.text(for: StepDose(grams: nil)), "—")
    }

    func test_valuedStepDose_displaysGrams() {
        XCTAssertEqual(RecordStepDosePresentation.text(for: StepDose(grams: 18)), "18 g")
    }

    func test_multiStepRecord_aggregatesOnlyActualSteps() throws {
        let snapshots = [
            GrindStepSnapshot(
                parameters: GrindStep(grind: 20, motor: 1100, feed: 60, dose: StepDose(grams: 18)),
                startedAt: Date(timeIntervalSince1970: 1_000),
                endedAt: Date(timeIntervalSince1970: 1_020),
                originRaw: SessionOrigin.appInitiated.rawValue, manuallyStopped: false
            ),
            GrindStepSnapshot(
                parameters: GrindStep(grind: 50, motor: 1200, feed: 70, dose: StepDose(grams: nil)),
                startedAt: Date(timeIntervalSince1970: 1_100),
                endedAt: Date(timeIntervalSince1970: 1_120),
                originRaw: SessionOrigin.appInitiated.rawValue, manuallyStopped: true
            )
        ]

        let record = try XCTUnwrap(RecordFactory.makeMultiStepRecord(
            snapshots: snapshots, plannedStepCount: 3, status: .incomplete, context: context
        ))

        XCTAssertEqual(record.stepSnapshots, snapshots)
        XCTAssertNil(record.beanWeight, "分段参考豆重不得预填整次实际豆重")
        XCTAssertEqual(record.plannedStepCount, 3)
        XCTAssertEqual(record.runStatus, .incomplete)
        XCTAssertEqual(record.startedAt, snapshots[0].startedAt)
        XCTAssertEqual(record.endedAt, snapshots[1].endedAt)
        XCTAssertEqual(record.grind, 20)
        XCTAssertEqual(record.motor, 1100)
        XCTAssertEqual(record.feed, 60)
        XCTAssertTrue(record.manuallyStopped)
    }

    func test_manualRecord_rejectsMultiStepConfiguration() {
        let record = RecordFactory.makeManualRecord(
            context: context, parameters: params,
            startedAt: Date(timeIntervalSince1970: 1_000),
            endedAt: Date(timeIntervalSince1970: 1_030),
            plannedStepCount: 2
        )

        XCTAssertNil(record, "多段配置不得通过手动补记只保存第一步")
    }

    // MARK: - 待补（pending）规则：评分/液重/萃取时间/备注任一非空才清除

    func test_newRecord_isPending() {
        let record = RecordFactory.makeRecord(from: appSummary(), parameters: params, context: context)
        XCTAssertTrue(record.pending)
    }

    func test_pending_clearedByRating() {
        let record = RecordFactory.makeRecord(from: appSummary(), parameters: params, context: context)
        record.rating = 4
        record.recomputePending()
        XCTAssertFalse(record.pending)
    }

    func test_pending_clearedByLiquidWeight() {
        let record = RecordFactory.makeRecord(from: appSummary(), parameters: params, context: context)
        record.liquidWeight = 36
        record.recomputePending()
        XCTAssertFalse(record.pending)
    }

    func test_pending_clearedByBrewTime() {
        let record = RecordFactory.makeRecord(from: appSummary(), parameters: params, context: context)
        record.brewTime = 28
        record.recomputePending()
        XCTAssertFalse(record.pending)
    }

    func test_pending_clearedByNotes() {
        let record = RecordFactory.makeRecord(from: appSummary(), parameters: params, context: context)
        record.notes = "略苦"
        record.recomputePending()
        XCTAssertFalse(record.pending)
    }

    func test_pending_notClearedByFieldDataOnly() {
        // 快捷补录的现场数据（豆重/粉重/温湿度）不算补齐（沿用原型口径，DECISIONS §3）
        let record = RecordFactory.makeRecord(from: appSummary(), parameters: params, context: context)
        record.beanWeight = 18
        record.groundWeight = 17.8
        record.temperature = 24
        record.humidity = 52
        record.recomputePending()
        XCTAssertTrue(record.pending)
    }

    func test_pending_recomputedAfterClearingAllAnnotations() {
        let record = RecordFactory.makeRecord(from: appSummary(), parameters: params, context: context)
        record.rating = 5
        record.recomputePending()
        XCTAssertFalse(record.pending)
        record.rating = nil
        record.recomputePending()
        XCTAssertTrue(record.pending)
    }
}

import XCTest
@testable import BochoyGrinder

/// ADR 0004 / DECISIONS.md §3：保存、发送、Dirty 语义。
/// - 只有主动打钩（save）才落库
/// - 发送装填当前编辑值，无论是否已保存
/// - 编辑区与已保存配置存在差异即 Dirty
final class GrindProfileEditStateTests: XCTestCase {

    private let base = GrindParameters(grind: 830, motor: 1200, feed: 88)

    private func makeSUT() -> GrindProfileEditState {
        GrindProfileEditState(savedParameters: base, savedDose: 18)
    }

    func test_initially_notDirty() {
        XCTAssertFalse(makeSUT().isDirty)
    }

    func test_editingParameter_makesDirty() {
        let sut = makeSUT()
        sut.editingParameters.grind = 900
        XCTAssertTrue(sut.isDirty)
    }

    func test_editingDose_makesDirty() {
        let sut = makeSUT()
        sut.editingDose = 20
        XCTAssertTrue(sut.isDirty)
    }

    func test_save_persistsEditingIntoSaved_andClearsDirty() {
        let sut = makeSUT()
        sut.editingParameters.grind = 900
        sut.editingDose = 20
        sut.save()
        XCTAssertEqual(sut.savedParameters.grind, 900)
        XCTAssertEqual(sut.savedDose, 20)
        XCTAssertFalse(sut.isDirty)
    }

    func test_parametersToPush_returnsEditingValues_evenWhenDirty() {
        // ADR 0004：发送当前参数，不要求先保存
        let sut = makeSUT()
        sut.editingParameters.grind = 950
        XCTAssertTrue(sut.isDirty)
        XCTAssertEqual(sut.parametersToPush.grind, 950)
        XCTAssertEqual(sut.parametersToPush.motor, 1200)
        XCTAssertTrue(sut.isDirty, "发送不改变 Dirty 状态，也不隐式保存")
        XCTAssertEqual(sut.savedParameters.grind, 830, "发送不得隐式落库")
    }

    func test_discardChanges_restoresSaved_andClearsDirty() {
        let sut = makeSUT()
        sut.editingParameters.grind = 950
        sut.editingDose = 22
        sut.discardChanges()
        XCTAssertEqual(sut.editingParameters.grind, 830)
        XCTAssertEqual(sut.editingDose, 18)
        XCTAssertFalse(sut.isDirty)
    }

    func test_save_doseAboveMaximum_clampsToOneHundredGrams() {
        let sut = makeSUT()
        sut.editingDose = 101

        sut.save()

        XCTAssertEqual(sut.savedDose, 100)
    }

    func test_save_doseBelowMinimum_clampsToOneGram() {
        let sut = makeSUT()
        sut.editingDose = 0.5

        sut.save()

        XCTAssertEqual(sut.savedDose, 1)
    }
}

final class LocalCountdownEditStateTests: XCTestCase {

    private func makeSUT() -> GrindProfileEditState {
        GrindProfileEditState(
            savedParameters: GrindParameters(grind: 830, motor: 1200, feed: 88),
            savedDose: 18, savedCountdownSeconds: 12
        )
    }

    func test_editingCountdown_makesDirty() {
        let sut = makeSUT()

        sut.editingCountdownSeconds = 15

        XCTAssertTrue(sut.isDirty)
    }

    func test_countdownToUse_returnsEditingValueWithoutSaving() {
        let sut = makeSUT()
        sut.editingCountdownSeconds = 15

        XCTAssertEqual(sut.countdownSecondsToUse, 15)
        XCTAssertEqual(sut.savedCountdownSeconds, 12, "使用当前倒计时不得隐式保存")
    }

    func test_save_persistsCountdownAndClearsDirty() {
        let sut = makeSUT()
        sut.editingCountdownSeconds = 15

        sut.save()

        XCTAssertEqual(sut.savedCountdownSeconds, 15)
        XCTAssertFalse(sut.isDirty)
    }

    func test_discardChanges_restoresSavedCountdown() {
        let sut = makeSUT()
        sut.editingCountdownSeconds = 15

        sut.discardChanges()

        XCTAssertEqual(sut.editingCountdownSeconds, 12)
    }
}

final class LocalCountdownTests: XCTestCase {

    func test_handPourDrink_defaultsToFifteenSeconds() {
        XCTAssertEqual(LocalCountdown.defaultDuration(forDrinkName: "周末手冲"), 15)
    }

    func test_otherDrink_defaultsToTwelveSeconds() {
        XCTAssertEqual(LocalCountdown.defaultDuration(forDrinkName: "拿铁"), 12)
    }

    func test_physicalSessionWithoutDrink_defaultsToTwelveSeconds() {
        XCTAssertEqual(LocalCountdown.defaultDuration(forDrinkName: nil), 12)
    }

    func test_duration_roundsToNearestHalfSecond() {
        XCTAssertEqual(LocalCountdown.normalizedDuration(12.26), 12.5)
    }

    func test_duration_clampsToOneSecondMinimum() {
        XCTAssertEqual(LocalCountdown.normalizedDuration(0), 1)
    }

    func test_duration_clampsToSixtySecondMaximum() {
        XCTAssertEqual(LocalCountdown.normalizedDuration(90), 60)
    }

    func test_remaining_usesWallClockElapsedTime() {
        let startedAt = Date(timeIntervalSince1970: 100)

        let remaining = LocalCountdown.remaining(
            duration: 12, startedAt: startedAt,
            at: startedAt.addingTimeInterval(4.5)
        )

        XCTAssertEqual(remaining, 7.5, accuracy: 0.001)
    }

    func test_remaining_afterDuration_staysAtZero() {
        let startedAt = Date(timeIntervalSince1970: 100)

        let remaining = LocalCountdown.remaining(
            duration: 12, startedAt: startedAt,
            at: startedAt.addingTimeInterval(20)
        )

        XCTAssertEqual(remaining, 0)
    }

    func test_progress_atHalfDuration_isHalf() {
        let startedAt = Date(timeIntervalSince1970: 100)

        let progress = LocalCountdown.progress(
            duration: 12, startedAt: startedAt,
            at: startedAt.addingTimeInterval(6)
        )

        XCTAssertEqual(progress, 0.5, accuracy: 0.001)
    }
}

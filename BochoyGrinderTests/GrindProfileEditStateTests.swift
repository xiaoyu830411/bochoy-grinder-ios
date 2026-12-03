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

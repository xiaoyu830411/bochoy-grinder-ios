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

    func test_appendingStep_makesDirty() {
        let sut = makeSUT()

        sut.editingStepPlan.appendStep()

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

    func test_save_persistsEditedGrinderAndClearsDirty() {
        let original = UUID()
        let replacement = UUID()
        let sut = GrindProfileEditState(savedParameters: base, savedDose: 18, savedGrinderID: original)
        sut.editingGrinderID = replacement
        XCTAssertTrue(sut.isDirty)

        sut.save()

        XCTAssertEqual(sut.savedGrinderID, replacement)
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

    func test_stepsToPush_returnsEveryUnsavedEditingStep() {
        let sut = makeSUT()
        let second = GrindStep(grind: 50, motor: 1300, feed: 70)
        sut.editingStepPlan.appendStep()
        sut.editingStepPlan.updateStep(second, at: 1)

        XCTAssertEqual(sut.stepsToPush.steps, [GrindStep(grind: 830, motor: 1200, feed: 88, dose: StepDose(grams: 18)), second])
    }

    func test_save_persistsEveryEditingStep() {
        let sut = makeSUT()
        let second = GrindStep(grind: 50, motor: 1300, feed: 70)
        sut.editingStepPlan.appendStep()
        sut.editingStepPlan.updateStep(second, at: 1)

        sut.save()

        XCTAssertEqual(sut.savedStepPlan.steps, [GrindStep(grind: 830, motor: 1200, feed: 88, dose: StepDose(grams: 18)), second])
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

    func test_discardChanges_restoresSavedGrinder() {
        let original = UUID()
        let sut = GrindProfileEditState(savedParameters: base, savedDose: 18, savedGrinderID: original)
        sut.editingGrinderID = UUID()

        sut.discardChanges()

        XCTAssertEqual(sut.editingGrinderID, original)
        XCTAssertFalse(sut.isDirty)
    }

    func test_discardChanges_restoresEverySavedStep() throws {
        let first = GrindStep(grind: 20, motor: 1100, feed: 60, dose: StepDose(grams: 18))
        let second = GrindStep(grind: 50, motor: 1200, feed: 70)
        let saved = try XCTUnwrap(GrindStepPlan(steps: [first, second]))
        let sut = GrindProfileEditState(savedStepPlan: saved, savedDose: 18)
        sut.editingStepPlan.removeStep(at: 1)

        sut.discardChanges()

        XCTAssertEqual(sut.editingStepPlan, saved)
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

    func test_initialStepPlan_containsSavedFirstStepDose() {
        XCTAssertEqual(makeSUT().savedStepPlan.steps[0].dose, StepDose(grams: 18))
    }

    func test_editingDose_updatesFirstStepDose() {
        let sut = makeSUT()

        sut.editingDose = 20

        XCTAssertEqual(sut.editingStepPlan.steps[0].dose, StepDose(grams: 20))
    }

    func test_editingParameters_preservesFirstStepDose() {
        let sut = makeSUT()

        sut.editingParameters.grind = 900

        XCTAssertEqual(sut.editingStepPlan.steps[0].dose, StepDose(grams: 18))
    }

    func test_save_normalizesEveryStepDoseAndPreservesExplicitBlank() throws {
        let sut = makeSUT()
        let steps = [
            GrindStep(grind: 20, motor: 1100, feed: 60, dose: StepDose(grams: 101)),
            GrindStep(grind: 50, motor: 1200, feed: 70, dose: StepDose(grams: 0.5)),
            GrindStep(grind: 80, motor: 1300, feed: 80, dose: StepDose(grams: nil))
        ]
        sut.editingStepPlan = try XCTUnwrap(GrindStepPlan(steps: steps))

        sut.save()

        XCTAssertEqual(sut.savedStepPlan.steps.map(\.dose?.grams), [100, 1, nil])
        XCTAssertTrue(sut.savedStepPlan.steps.allSatisfy { $0.dose != nil })
    }

    func test_stepsToPush_normalizesDosesWithoutSavingThem() throws {
        let sut = makeSUT()
        sut.editingStepPlan = try XCTUnwrap(GrindStepPlan(steps: [
            GrindStep(grind: 20, motor: 1100, feed: 60, dose: StepDose(grams: 18)),
            GrindStep(grind: 50, motor: 1200, feed: 70, dose: StepDose(grams: 101))
        ]))

        let pushed = sut.stepsToPush

        XCTAssertEqual(pushed.steps.map(\.dose?.grams), [18, 100])
        XCTAssertEqual(sut.editingStepPlan.steps[1].dose?.grams, 101)
        XCTAssertEqual(sut.savedStepPlan.steps.count, 1)
    }
}

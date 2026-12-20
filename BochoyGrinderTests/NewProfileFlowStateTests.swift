import XCTest
@testable import BochoyGrinder

final class NewProfileFlowStateTests: XCTestCase {

    func test_draft_trimsNameAndCapturesCurrentSelections() {
        let bean = Bean(name: "瑰夏", roaster: "", color: "#5b8def")
        let grinder = Grinder(id: UUID(), name: "吧台磨")
        grinder.isDefault = true
        let state = NewProfileFlowState(beans: [bean], grinders: [grinder])
        state.name = "  早间配方  "
        state.toggleBean(bean)
        state.dose = 19
        state.parameters = GrindParameters(grind: 760, motor: 1100, feed: 76)

        let draft = state.draft

        XCTAssertEqual(draft.name, "早间配方")
        XCTAssertEqual(draft.beanIDs, [bean.id])
        XCTAssertEqual(draft.grinderID, grinder.id)
        XCTAssertEqual(draft.dose, 19)
        XCTAssertEqual(draft.parameters, GrindParameters(grind: 760, motor: 1100, feed: 76))
    }

    func test_draft_capturesEveryConfiguredStep() {
        let state = NewProfileFlowState(beans: [], grinders: [])
        let second = GrindStep(grind: 50, motor: 1300, feed: 70)
        state.stepPlan.appendStep()
        state.stepPlan.updateStep(second, at: 1)

        XCTAssertEqual(state.draft.stepPlan.steps, [GrindStep(grind: 830, motor: 1200, feed: 88), second])
    }

    func test_blankProfileName_cannotAdvance() {
        let state = NewProfileFlowState(beans: [], grinders: [])
        state.name = "   "

        XCTAssertFalse(state.canAdvance)
    }

    func test_singleGrinder_selectedByDefault() {
        let grinder = Grinder(id: UUID(), name: "吧台磨")
        grinder.isDefault = true

        let state = NewProfileFlowState(beans: [], grinders: [grinder])

        XCTAssertEqual(state.selectedGrinderID, grinder.id)
    }

    func test_multipleGrinders_selectPersistedDefaultRegardlessOfOrder() {
        let first = Grinder(id: UUID(), name: "模拟器")
        let second = Grinder(id: UUID(), name: "真实磨豆机")
        second.isDefault = true

        let state = NewProfileFlowState(beans: [], grinders: [first, second])

        XCTAssertEqual(state.selectedGrinderID, second.id)
    }

    func test_finishedBeans_hiddenUntilRequested_butSelectedBeansRemainVisible() {
        let finished = Bean(name: "已喝完", roaster: "", color: "#5b8def")
        finished.isFinished = true
        let active = Bean(name: "使用中", roaster: "", color: "#5b8def")
        let state = NewProfileFlowState(beans: [finished, active], grinders: [])

        XCTAssertEqual(state.availableBeans.map(\.id), [active.id])
        state.toggleBean(finished)
        XCTAssertEqual(state.availableBeans.map(\.id), [finished.id, active.id])
        state.showsFinishedBeans = true
        XCTAssertEqual(state.availableBeans.map(\.id), [finished.id, active.id])
    }

    func test_toggleBean_selectsAndDeselectsWithoutDuplicates() {
        let bean = Bean(name: "瑰夏", roaster: "", color: "#5b8def")
        let state = NewProfileFlowState(beans: [bean], grinders: [])

        state.toggleBean(bean)
        state.toggleBean(bean)
        state.toggleBean(bean)

        XCTAssertEqual(state.selectedBeanIDs, [bean.id])
    }

    func test_goBack_returnsToPreviousStep() {
        let bean = Bean(name: "瑰夏", roaster: "", color: "#5b8def")
        let state = NewProfileFlowState(beans: [bean], grinders: [])
        state.advance()

        state.goBack()

        XCTAssertEqual(state.currentStep, .name)
    }

    func test_advance_movesToNextStep() {
        let bean = Bean(name: "瑰夏", roaster: "", color: "#5b8def")
        let state = NewProfileFlowState(beans: [bean], grinders: [])

        state.advance()

        XCTAssertEqual(state.currentStep, .beans)
    }

    func test_steps_skipGrinderSelection_whenMultipleGrindersExist() {
        let first = Grinder(id: UUID(), name: "吧台磨")
        first.isDefault = true
        let second = Grinder(id: UUID(), name: "手冲磨")
        let state = NewProfileFlowState(beans: [], grinders: [first, second])

        XCTAssertEqual(state.steps, [.name, .parameters])
    }

    func test_steps_includeBeanSelection_whenBeansExist() {
        let bean = Bean(name: "瑰夏", roaster: "治光师", color: "#5b8def")
        let state = NewProfileFlowState(beans: [bean], grinders: [])

        XCTAssertEqual(state.steps, [.name, .beans, .parameters])
    }

    func test_doseAndParameters_shareFirstStepWithoutDroppingDose() {
        let state = NewProfileFlowState(beans: [], grinders: [])
        state.dose = 19

        state.parameters = GrindParameters(grind: 760, motor: 1100, feed: 76)

        XCTAssertEqual(state.stepPlan.steps[0].dose, StepDose(grams: 19))
        XCTAssertEqual(state.draft.stepPlan.steps[0].dose, StepDose(grams: 19))
    }

    func test_firstStepDose_canBeExplicitlyBlank() {
        let state = NewProfileFlowState(beans: [], grinders: [])

        state.dose = nil

        XCTAssertNil(state.draft.dose)
        XCTAssertEqual(state.draft.stepPlan.steps[0].dose, StepDose(grams: nil))
    }
}

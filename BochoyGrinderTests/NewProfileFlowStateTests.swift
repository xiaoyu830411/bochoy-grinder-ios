import XCTest
@testable import BochoyGrinder

final class NewProfileFlowStateTests: XCTestCase {

    func test_draft_trimsNameAndCapturesCurrentSelections() {
        let bean = Bean(name: "瑰夏", roaster: "", color: "#5b8def")
        let grinder = Grinder(id: UUID(), name: "吧台磨")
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

    func test_blankProfileName_cannotAdvance() {
        let state = NewProfileFlowState(beans: [], grinders: [])
        state.name = "   "

        XCTAssertFalse(state.canAdvance)
    }

    func test_singleGrinder_selectedByDefault() {
        let grinder = Grinder(id: UUID(), name: "吧台磨")

        let state = NewProfileFlowState(beans: [], grinders: [grinder])

        XCTAssertEqual(state.selectedGrinderID, grinder.id)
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

    func test_steps_includeGrinderSelection_whenMultipleGrindersExist() {
        let first = Grinder(id: UUID(), name: "吧台磨")
        let second = Grinder(id: UUID(), name: "手冲磨")
        let state = NewProfileFlowState(beans: [], grinders: [first, second])

        XCTAssertEqual(state.steps, [.name, .grinder, .parameters])
    }

    func test_steps_includeBeanSelection_whenBeansExist() {
        let bean = Bean(name: "瑰夏", roaster: "治光师", color: "#5b8def")
        let state = NewProfileFlowState(beans: [bean], grinders: [])

        XCTAssertEqual(state.steps, [.name, .beans, .parameters])
    }

    func test_newHandPourProfile_defaultsCountdownToFifteenSeconds() {
        let state = NewProfileFlowState(beans: [], grinders: [], drinkName: "周末手冲")

        XCTAssertEqual(state.countdownSeconds, 15)
    }

    func test_newOtherProfile_defaultsCountdownToTwelveSeconds() {
        let state = NewProfileFlowState(beans: [], grinders: [], drinkName: "拿铁")

        XCTAssertEqual(state.countdownSeconds, 12)
    }

    func test_draft_capturesCurrentCountdown() {
        let state = NewProfileFlowState(beans: [], grinders: [], drinkName: "拿铁")
        state.name = "标准"
        state.countdownSeconds = 14.5

        XCTAssertEqual(state.draft.countdownSeconds, 14.5)
    }
}

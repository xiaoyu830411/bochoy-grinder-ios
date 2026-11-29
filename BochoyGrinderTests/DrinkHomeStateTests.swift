import XCTest
import CoreGraphics
@testable import BochoyGrinder

@MainActor
final class DrinkHomeStateTests: XCTestCase {

    func test_newDrinkForm_startsWithEmptyName() {
        let state = DrinkFormState(drink: nil)

        XCTAssertEqual(state.name, "")
    }

    func test_editDrinkForm_capturesExistingName() {
        let drink = Drink(name: "冷萃一号", type: .coldBrew, sortOrder: 0)

        let state = DrinkFormState(drink: drink)

        XCTAssertEqual(state.name, "冷萃一号")
    }

    func test_editDrinkForm_capturesManuallySelectedBundledIcon() {
        let drink = Drink(name: "燕麦奶咖", type: .espresso, sortOrder: 0)
        drink.defaultIconRaw = DrinkDefaultImage.latte.rawValue

        let state = DrinkFormState(drink: drink)

        XCTAssertEqual(state.icon, .bundled(.latte))
    }

    func test_editDrinkForm_capturesExistingCustomIcon() {
        let drink = Drink(name: "燕麦奶咖", type: .espresso, sortOrder: 0)
        drink.customIconPath = "existing.jpg"

        let state = DrinkFormState(drink: drink)

        XCTAssertEqual(state.icon, .custom("existing.jpg"))
    }

    func test_automaticDrinkFormIcon_followsNameDraft() {
        let state = DrinkFormState(drink: nil)
        state.name = "拿铁"

        XCTAssertEqual(state.resolvedIcon, .bundled(.latte))
    }

    func test_manualBundledDrinkFormIcon_overridesNameMatch() {
        let state = DrinkFormState(drink: nil)
        state.name = "拿铁"
        state.icon = .bundled(.mocha)

        XCTAssertEqual(state.resolvedIcon, .bundled(.mocha))
    }

    func test_existingCustomDrinkFormIcon_usesStoredReference() {
        let state = DrinkFormState(drink: nil)
        state.icon = .custom("existing.jpg")

        XCTAssertEqual(state.resolvedIcon, .custom("existing.jpg"))
    }

    func test_blankDrinkName_cannotSave() {
        let state = DrinkFormState(drink: nil)
        state.name = " \n "

        XCTAssertFalse(state.canSave)
    }

    func test_nonBlankDrinkName_canSaveAndTrimsWhitespace() {
        let state = DrinkFormState(drink: nil)
        state.name = "  手冲拼配  "

        XCTAssertTrue(state.canSave)
        XCTAssertEqual(state.trimmedName, "手冲拼配")
    }

    func test_beginDrag_marksRowAndCapturesCurrentOrder() {
        let ids = [UUID(), UUID(), UUID()]
        let state = DrinkListReorderState()

        state.beginDrag(ids[0], in: ids)

        XCTAssertTrue(state.isReordering)
        XCTAssertEqual(state.draggingID, ids[0])
        XCTAssertEqual(state.orderedIDs, ids)
    }

    func test_draggingDownOneRow_movesDrinkAndCompensatesVisualOffset() {
        let ids = [UUID(), UUID(), UUID()]
        let state = DrinkListReorderState()
        state.beginDrag(ids[0], in: ids)

        state.updateDrag(translationY: 90)

        XCTAssertEqual(state.orderedIDs, [ids[1], ids[0], ids[2]])
        XCTAssertEqual(state.draggedOffset, 4, accuracy: 0.001)
    }

    func test_draggingPastEnd_clampsToLastRow() {
        let ids = [UUID(), UUID(), UUID()]
        let state = DrinkListReorderState()
        state.beginDrag(ids[0], in: ids)

        state.updateDrag(translationY: 500)

        XCTAssertEqual(state.orderedIDs, [ids[1], ids[2], ids[0]])
        XCTAssertEqual(state.draggedOffset, 328, accuracy: 0.001)
    }

    func test_endDrag_returnsFinalOrderAndClearsInteraction() {
        let ids = [UUID(), UUID()]
        let state = DrinkListReorderState()
        state.beginDrag(ids[1], in: ids)
        state.updateDrag(translationY: -90)

        let result = state.endDrag()

        XCTAssertEqual(result, [ids[1], ids[0]])
        XCTAssertFalse(state.isReordering)
        XCTAssertEqual(state.draggedOffset, 0)
    }

    func test_rowGesture_releaseBeforeLongPress_isTap() {
        let state = DrinkRowInteractionState()
        state.begin(isOpen: false)

        XCTAssertEqual(state.end(width: 0, height: 0), .tap)
        XCTAssertEqual(state.mode, .idle)
    }

    func test_rowGesture_horizontalMovementBeforeLongPress_opensSwipe() {
        let state = DrinkRowInteractionState()
        state.begin(isOpen: false)

        state.update(width: -80, height: 0)

        XCTAssertEqual(state.mode, .swiping)
        XCTAssertEqual(state.revealedWidth, 80)
        XCTAssertEqual(state.end(width: -80, height: 0), .setActionsOpen(true))
    }

    func test_rowGesture_verticalMovementBeforeLongPress_cancelsTap() {
        let state = DrinkRowInteractionState()
        state.begin(isOpen: false)

        state.update(width: 0, height: -20)

        XCTAssertEqual(state.mode, .scrolling)
        XCTAssertEqual(state.end(width: 0, height: -20), .none)
    }

    func test_rowGesture_longPressThenVerticalMovement_commitsDrag() {
        let state = DrinkRowInteractionState()
        state.begin(isOpen: false)
        XCTAssertTrue(state.longPress())

        let movement = state.update(width: 0, height: 90, hasReordered: false)

        XCTAssertEqual(movement, .drag(90))
        XCTAssertEqual(state.end(width: 0, height: 90), .commitDrag)
    }

    func test_rowGesture_slowHorizontalSwipe_cancelsUnchangedDrag() {
        let state = DrinkRowInteractionState()
        state.begin(isOpen: false)
        _ = state.longPress()

        let movement = state.update(width: -80, height: 0, hasReordered: false)

        XCTAssertEqual(movement, .cancelDrag)
        XCTAssertEqual(state.mode, .swiping)
        XCTAssertEqual(state.revealedWidth, 80)
    }

    func test_rowGesture_smallHorizontalDriftDuringDrag_staysDragging() {
        let state = DrinkRowInteractionState()
        state.begin(isOpen: false)
        _ = state.longPress()

        let movement = state.update(width: -20, height: 0, hasReordered: false)

        XCTAssertEqual(movement, .drag(0))
        XCTAssertEqual(state.mode, .dragging)
    }

    func test_rowGesture_diagonalMovementDuringDrag_staysDragging() {
        let state = DrinkRowInteractionState()
        state.begin(isOpen: false)
        _ = state.longPress()

        let movement = state.update(width: -80, height: 20, hasReordered: false)

        XCTAssertEqual(movement, .drag(20))
        XCTAssertEqual(state.mode, .dragging)
    }

    func test_rowGesture_horizontalMovementAfterReordering_staysDragging() {
        let state = DrinkRowInteractionState()
        state.begin(isOpen: false)
        _ = state.longPress()

        let movement = state.update(width: -80, height: 20, hasReordered: true)

        XCTAssertEqual(movement, .drag(20))
        XCTAssertEqual(state.mode, .dragging)
    }

    func test_rowGesture_longPressAfterSwipe_doesNotStartDrag() {
        let state = DrinkRowInteractionState()
        state.begin(isOpen: false)
        state.update(width: -80, height: 0)

        XCTAssertFalse(state.longPress())
        XCTAssertEqual(state.mode, .swiping)
    }

    func test_homeIcon_handPourName_usesGlassWater() {
        XCTAssertEqual(DrinkHomeIcon.kind(forName: "周末手冲", at: 0), .glassWater)
    }

    func test_homeIcon_americanoName_usesCupSoda() {
        XCTAssertEqual(DrinkHomeIcon.kind(forName: "冰美式", at: 0), .cupSoda)
    }

    func test_homeIcon_nameWithHandPourAndAmericano_prefersGlassWater() {
        XCTAssertEqual(DrinkHomeIcon.kind(forName: "手冲美式", at: 1), .glassWater)
    }

    func test_homeIcon_otherNameAtEvenPosition_usesCoffee() {
        XCTAssertEqual(DrinkHomeIcon.kind(forName: "燕麦奶咖", at: 2), .coffee)
    }

    func test_homeIcon_otherNameAtOddPosition_usesCupSoda() {
        XCTAssertEqual(DrinkHomeIcon.kind(forName: "燕麦奶咖", at: 1), .cupSoda)
    }
}

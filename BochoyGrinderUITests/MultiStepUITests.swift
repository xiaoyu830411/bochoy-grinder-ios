import XCTest

final class MultiStepUITests: XCTestCase {
    @MainActor
    func test_editing_addsCopiesLimitsDeletesAndRenumbersSteps() {
        let app = launchApp()
        openDefaultProfileForStructureEditing(in: app)
        let add = app.buttons["parameter.step.add"]
        XCTAssertTrue(add.waitForExistence(timeout: 3))
        XCTAssertFalse(app.buttons["parameter.step.1.delete"].exists)

        add.tap()

        XCTAssertTrue(app.staticTexts["第 1 段"].waitForExistence(timeout: 2))
        XCTAssertTrue(app.staticTexts["第 2 段"].exists)
        XCTAssertEqual(
            app.textFields["parameter.step.2.grind.value"].value as? String,
            app.textFields["parameter.grind.value"].value as? String
        )
        XCTAssertEqual(
            app.textFields["parameter.step.2.motor.value"].value as? String,
            app.textFields["parameter.motor.value"].value as? String
        )
        XCTAssertEqual(
            app.textFields["parameter.step.2.feed.value"].value as? String,
            app.textFields["parameter.feed.value"].value as? String
        )

        for _ in 0..<3 { add.tap() }
        XCTAssertTrue(app.staticTexts["第 5 段"].waitForExistence(timeout: 2))
        XCTAssertFalse(add.isEnabled)

        let deleteSecond = app.buttons["parameter.step.2.delete"]
        deleteSecond.tap()

        XCTAssertTrue(add.isEnabled)
        XCTAssertFalse(app.staticTexts["第 5 段"].exists)
        XCTAssertTrue(app.staticTexts["第 4 段"].exists)
    }

    @MainActor
    func test_normalOpen_hidesStructureControlsButKeepsEveryExistingStepEditable() {
        let app = launchApp()
        openDefaultProfileForStructureEditing(in: app)
        app.buttons["parameter.step.add"].tap()
        app.buttons["保存"].tap()
        app.buttons["prototype.back"].tap()

        app.staticTexts["拿铁标准"].tap()

        let secondGrind = app.textFields["parameter.step.2.grind.value"]
        XCTAssertTrue(secondGrind.waitForExistence(timeout: 3))
        XCTAssertTrue(secondGrind.isEnabled)
        XCTAssertFalse(app.buttons["parameter.step.add"].exists)
        XCTAssertFalse(app.buttons["parameter.step.2.delete"].exists)

        replaceText(in: secondGrind, with: "51")
        app.buttons["保存"].tap()
        app.buttons["prototype.back"].tap()
        app.staticTexts["拿铁标准"].tap()
        XCTAssertEqual(app.textFields["parameter.step.2.grind.value"].value as? String, "51")
    }

    @MainActor
    func test_beanDetailOpen_hidesStructureControlsButShowsEveryExistingStep() {
        let app = launchApp()
        openDefaultProfileForStructureEditing(in: app)
        app.buttons["parameter.step.add"].tap()
        app.buttons["保存"].tap()
        app.buttons["prototype.back"].tap()
        app.buttons["prototype.back"].tap()

        app.buttons["nav.beans"].tap()
        app.buttons["新建豆子"].tap()
        let beanName = app.textFields["豆子名称"]
        XCTAssertTrue(beanName.waitForExistence(timeout: 3))
        beanName.tap()
        beanName.typeText("瑰夏")
        app.buttons["保存豆子"].tap()
        app.buttons.containing(.staticText, identifier: "瑰夏").firstMatch.tap()
        app.buttons["关联研磨配置"].tap()
        app.buttons.containing(.staticText, identifier: "拿铁：拿铁标准").firstMatch.tap()
        app.staticTexts["拿铁标准"].tap()

        XCTAssertTrue(app.textFields["parameter.step.2.grind.value"].waitForExistence(timeout: 3))
        XCTAssertFalse(app.buttons["parameter.step.add"].exists)
        XCTAssertFalse(app.buttons["parameter.step.2.delete"].exists)
    }

    @MainActor
    func test_swipeEdit_addStepCopiesReferenceDoseFromPreviousStep() {
        let app = launchApp()
        openDefaultProfileForStructureEditing(in: app)
        let firstDose = app.textFields["parameter.dose.value"]
        XCTAssertTrue(firstDose.waitForExistence(timeout: 3))
        replaceText(in: firstDose, with: "20")

        app.buttons["parameter.step.add"].tap()

        let secondDose = app.textFields["parameter.step.2.dose.value"]
        XCTAssertTrue(secondDose.waitForExistence(timeout: 2))
        XCTAssertEqual(secondDose.value as? String, "20")
    }

    @MainActor
    func test_structureEditing_placesEveryStepAndAddButtonAboveLinkedBeans() {
        let app = launchApp()
        openDefaultProfileForStructureEditing(in: app)
        app.buttons["parameter.step.add"].tap()
        let secondStep = app.textFields["parameter.step.2.grind.value"]
        let add = app.buttons["parameter.step.add"]
        let linkedBeans = app.staticTexts["关联豆子"]
        XCTAssertTrue(secondStep.waitForExistence(timeout: 2))
        XCTAssertTrue(linkedBeans.waitForExistence(timeout: 2))

        XCTAssertLessThan(secondStep.frame.maxY, add.frame.minY)
        XCTAssertLessThan(add.frame.maxY, linkedBeans.frame.minY)
    }

    @MainActor
    func test_structureEditing_grinderCardMatchesAddStepHorizontalBounds() {
        let app = launchApp()
        openDefaultProfileForStructureEditing(in: app)
        let add = app.buttons["parameter.step.add"]
        let grinderCard = app.otherElements["parameter.grinder.card"]
        XCTAssertTrue(add.waitForExistence(timeout: 2))
        XCTAssertTrue(grinderCard.waitForExistence(timeout: 2))

        XCTAssertEqual(grinderCard.frame.minX, add.frame.minX, accuracy: 0.5)
        XCTAssertEqual(grinderCard.frame.maxX, add.frame.maxX, accuracy: 0.5)
    }

    @MainActor
    func test_structureEditing_replacesHeaderSaveAndSendWithBottomSave() {
        let app = launchApp()
        openDefaultProfileForStructureEditing(in: app)

        let save = app.buttons["parameter.save"]
        XCTAssertTrue(save.waitForExistence(timeout: 2))
        XCTAssertFalse(app.buttons["发送到磨豆机"].exists)
        XCTAssertEqual(app.buttons.matching(identifier: "保存").count, 1)
        XCTAssertGreaterThan(save.frame.minY, app.staticTexts["关联豆子"].frame.maxY)
    }

    @MainActor
    func test_structureEditing_bottomSavePersistsChangesWithoutLeavingEditor() {
        let app = launchApp()
        openDefaultProfileForStructureEditing(in: app)
        let grind = app.textFields["parameter.grind.value"]
        replaceText(in: grind, with: "51")
        let save = app.buttons["parameter.save"]
        XCTAssertTrue(save.waitForExistence(timeout: 2))

        save.tap()

        XCTAssertTrue(grind.exists)
        app.buttons["prototype.back"].tap()
        app.cells.containing(.staticText, identifier: "拿铁标准").firstMatch.swipeLeft()
        app.buttons["编辑"].tap()
        XCTAssertEqual(app.textFields["parameter.grind.value"].value as? String, "51")
    }

    @MainActor
    func test_newProfileWizard_savesTwoStepsAndShowsProfileBadge() {
        let app = launchApp()
        app.buttons.containing(.staticText, identifier: "拿铁").firstMatch.tap()
        app.buttons["新建研磨配置"].tap()
        let name = app.textFields["配置名称"]
        XCTAssertTrue(name.waitForExistence(timeout: 3))
        name.tap()
        name.typeText("两段测试")
        app.buttons["继续"].tap()

        let add = app.buttons["parameter.step.add"]
        XCTAssertTrue(add.waitForExistence(timeout: 3))
        add.tap()
        app.buttons["保存研磨配置"].tap()

        let badge = app.descendants(matching: .any)["profile.stepCount.badge"]
        XCTAssertTrue(badge.waitForExistence(timeout: 3))
        XCTAssertTrue(app.staticTexts["2 段研磨"].exists)
        app.staticTexts["两段测试"].tap()
        XCTAssertTrue(app.textFields["parameter.step.2.grind.value"].waitForExistence(timeout: 3))
    }

    @MainActor
    func test_newProfileWizard_addStepCopiesReferenceDose() {
        let app = launchApp()
        app.buttons.containing(.staticText, identifier: "拿铁").firstMatch.tap()
        app.buttons["新建研磨配置"].tap()
        let name = app.textFields["配置名称"]
        XCTAssertTrue(name.waitForExistence(timeout: 3))
        name.tap()
        name.typeText("两段豆重")
        app.buttons["继续"].tap()

        let firstDose = app.textFields["parameter.dose.value"]
        XCTAssertTrue(firstDose.waitForExistence(timeout: 3))
        replaceText(in: firstDose, with: "21")
        app.buttons["parameter.step.add"].tap()

        XCTAssertEqual(app.textFields["parameter.step.2.dose.value"].value as? String, "21")
    }

    @MainActor
    func test_firstPreparation_showsSegmentTitleAndCapturedReferenceDose() {
        let app = launchApp()
        prepareTwoStepRun(in: app)

        XCTAssertTrue(app.staticTexts["第 1 段已准备好"].exists)
        XCTAssertEqual(app.staticTexts["ready.step.dose.value"].label, "18 g")
        XCTAssertTrue(app.descendants(matching: .any)["ready.parameters.complete"].exists)
        XCTAssertTrue(app.descendants(matching: .any)["ready.connection.complete"].exists)
        XCTAssertTrue(app.buttons["slide.start.accessible"].firstMatch.isEnabled)
        XCTAssertTrue(app.buttons["prototype.back"].exists)
        XCTAssertFalse(app.buttons["multi.endRemaining"].exists)
    }

    @MainActor
    func test_secondPreparation_startControlIsDisabledDuringWaitAndEnabledWhenReady() {
        let app = launchApp()
        prepareTwoStepRun(in: app)
        startFirstStep(in: app)

        XCTAssertTrue(app.descendants(matching: .any)["multi.waiting"].waitForExistence(timeout: 12))
        let start = app.buttons["slide.start.handle"]
        XCTAssertTrue(start.waitForExistence(timeout: 1))
        XCTAssertFalse(start.isEnabled)
        XCTAssertTrue(app.staticTexts["正在准备第 2 段"].exists)

        waitForSecondStepReady(in: app)
        XCTAssertTrue(start.isEnabled)
    }

    @MainActor
    func test_backBeforeFirstRealStart_cancelsWithoutConfirmation() {
        let app = launchApp()
        prepareTwoStepRun(in: app)

        app.buttons["prototype.back"].tap()

        XCTAssertTrue(app.staticTexts["拿铁标准"].waitForExistence(timeout: 3))
        XCTAssertFalse(app.descendants(matching: .any)["prototype.confirmation"].exists)
        XCTAssertFalse(app.staticTexts["第 1 段已准备好"].exists)
    }

    @MainActor
    func test_secondPreparation_backConfirmationCancelKeepsRun() {
        let app = launchApp(extra: ["-ui-testing-multi-step-fast"])
        prepareTwoStepRun(in: app)
        startFirstStep(in: app)
        waitForSecondStepReady(in: app)

        let backs = app.buttons.matching(identifier: "prototype.back")
        backs.element(boundBy: backs.count - 1).tap()
        XCTAssertTrue(app.staticTexts["放弃本次研磨？"].waitForExistence(timeout: 2))
        app.buttons["取消"].tap()

        XCTAssertTrue(app.staticTexts["第 2 段已准备好"].waitForExistence(timeout: 3))
        XCTAssertTrue(app.buttons["slide.start.accessible"].firstMatch.isEnabled)
        XCTAssertFalse(app.buttons["multi.endRemaining"].exists)
    }

    @MainActor
    func test_secondPreparation_confirmBackCreatesIncompleteAggregateRecord() {
        let app = launchApp(extra: ["-ui-testing-multi-step-fast"])
        prepareTwoStepRun(in: app)
        startFirstStep(in: app)
        waitForSecondStepReady(in: app)

        let backs = app.buttons.matching(identifier: "prototype.back")
        backs.element(boundBy: backs.count - 1).tap()
        XCTAssertTrue(app.staticTexts["放弃本次研磨？"].waitForExistence(timeout: 2))
        app.buttons["确认放弃"].tap()

        XCTAssertTrue(app.staticTexts["补录本次研磨"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.staticTexts["未完成"].firstMatch.exists)
        XCTAssertTrue(app.staticTexts["已执行 1 / 2 段"].firstMatch.exists)
        app.buttons["跳过"].tap()
        XCTAssertTrue(app.staticTexts["record.step.1.grind.value"].waitForExistence(timeout: 3))
        XCTAssertFalse(app.staticTexts["record.step.2.grind.value"].exists)
    }

    @MainActor
    func test_twoStepRun_syncsButDoesNotStartSecondStepAndCreatesOneCompleteRecord() {
        let app = launchApp(extra: ["-ui-testing-multi-step-fast"])
        prepareTwoStepRun(in: app)
        startFirstStep(in: app)

        waitForSecondStepReady(in: app)
        XCTAssertFalse(app.descendants(matching: .any)["session.elapsed.value"].exists)
        app.buttons["slide.start.accessible"].firstMatch.tap()

        XCTAssertTrue(app.staticTexts["补录本次研磨"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.descendants(matching: .any)["capture.multiStepStatus"].exists)
        XCTAssertTrue(app.staticTexts["已执行 2 / 2 段"].firstMatch.exists)
        app.buttons["跳过"].tap()

        XCTAssertTrue(app.staticTexts["记录详情"].waitForExistence(timeout: 3))
        XCTAssertEqual(app.staticTexts["record.step.1.grind.value"].label, "830")
        XCTAssertEqual(app.staticTexts["record.step.2.grind.value"].label, "50")
        XCTAssertEqual(app.staticTexts["record.step.1.dose.value"].label, "18 g")
        XCTAssertEqual(app.staticTexts["record.step.2.dose.value"].label, "22 g")
        XCTAssertFalse(app.staticTexts["record.step.3.grind.value"].exists)
        app.buttons["prototype.back"].tap()
        XCTAssertEqual(recordCardCount(in: app), 1)
    }

    @MainActor
    func test_stoppingFirstStep_createsOneIncompleteAggregateRecord() {
        let app = launchApp()
        prepareTwoStepRun(in: app)
        startFirstStep(in: app)

        app.buttons["slide.stop.accessible"].tap()

        XCTAssertTrue(app.staticTexts["补录本次研磨"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.staticTexts["未完成"].firstMatch.exists)
        XCTAssertTrue(app.staticTexts["已执行 1 / 2 段"].firstMatch.exists)
        app.buttons["跳过"].tap()
        XCTAssertTrue(app.staticTexts["record.step.1.grind.value"].waitForExistence(timeout: 3))
        XCTAssertFalse(app.staticTexts["record.step.2.grind.value"].exists)
        XCTAssertTrue(app.staticTexts["record.multiStepProgress"].label.contains("1 / 2"))
        app.buttons["prototype.back"].tap()
        XCTAssertEqual(recordCardCount(in: app), 1)
        XCTAssertTrue(app.descendants(matching: .any)["record.incomplete.badge"].exists)
    }

    @MainActor
    func test_multiStepFullScreen_disconnectDuringWait_autoRecoversPreservesSnapshotAndBackConfirmation() {
        let app = launchApp(extra: [
            "-ui-testing-multi-step-fast", "-ui-testing-disconnect-during-second-wait"
        ])
        prepareTwoStepRun(in: app)
        startFirstStep(in: app)

        // 段间断连没有页内重连入口：按需重连自动重做双闸门并继续原同步（ADR 0019）。
        XCTAssertFalse(app.buttons["ready.reconnect"].waitForExistence(timeout: 2))
        waitForSecondStepReady(in: app, timeout: 12)
        XCTAssertFalse(
            app.staticTexts["下一段需要手动继续"].exists,
            "段间断连自动恢复不得要求手动继续"
        )

        let backs = app.buttons.matching(identifier: "prototype.back")
        backs.element(boundBy: backs.count - 1).tap()
        XCTAssertTrue(app.staticTexts["放弃本次研磨？"].waitForExistence(timeout: 2))
        app.buttons["取消"].tap()
        XCTAssertTrue(
            app.staticTexts["第 2 段已准备好"].waitForExistence(timeout: 2),
            "取消放弃必须保留本次多段运行"
        )
    }

    @MainActor
    func test_physicalInterruptionDuringWait_requiresManualContinuationAndFreshDelay() {
        let app = launchApp(extra: [
            "-ui-testing-multi-step-fast", "-ui-testing-multi-interrupt-wait",
            "-ui-testing-physical-auto-finish"
        ])
        prepareTwoStepRun(in: app)
        startFirstStep(in: app)

        let continueButton = app.buttons["multi.continue"]
        XCTAssertTrue(continueButton.waitForExistence(timeout: 5))
        waitUntilEnabled(continueButton)
        XCTAssertTrue(app.staticTexts["下一段需要手动继续"].exists)
        let obscuredStart = app.buttons["slide.start.accessible"].firstMatch
        XCTAssertFalse(obscuredStart.exists && obscuredStart.isHittable, obscuredStart.debugDescription)

        continueButton.tap()

        waitForSecondStepReady(in: app)
        XCTAssertFalse(app.descendants(matching: .any)["session.elapsed.value"].exists)
    }

    @MainActor
    func test_physicalSecondStep_hidesAppStopAndFinishesWithoutAutomaticRecord() {
        let app = launchApp(extra: [
            "-ui-testing-multi-step-fast", "-ui-testing-multi-physical-second-step",
            "-ui-testing-physical-auto-finish"
        ])
        prepareTwoStepRun(in: app)
        startFirstStep(in: app)

        XCTAssertTrue(app.descendants(matching: .any)["multi.physicalStop"].waitForExistence(timeout: 6))
        XCTAssertFalse(app.buttons["slide.stop.accessible"].exists)
        XCTAssertFalse(app.descendants(matching: .any)["slide.stop.handle"].exists)
        XCTAssertTrue(app.descendants(matching: .any)["session.completed"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.staticTexts["已执行 2 / 2 段"].exists)
        XCTAssertFalse(app.staticTexts["补录本次研磨"].exists)

        app.buttons["session.completed.back"].tap()
        XCTAssertTrue(app.staticTexts["拿铁标准"].waitForExistence(timeout: 3))
        XCTAssertFalse(app.staticTexts["正在准备第 1 段"].exists)
        app.buttons["prototype.back"].tap()
        app.buttons["记录"].tap()
        XCTAssertEqual(recordCardCount(in: app), 0)
    }

    @MainActor
    func test_multiStepRunWithRecordingDisabled_showsIncompleteEndWithoutCapture() {
        let app = launchApp()
        disableRecording(in: app)
        prepareTwoStepRun(in: app)
        startFirstStep(in: app)
        app.buttons["slide.stop.accessible"].tap()

        XCTAssertTrue(app.descendants(matching: .any)["session.completed"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.staticTexts["未完成"].exists)
        XCTAssertTrue(app.staticTexts["已执行 1 / 2 段"].exists)
        XCTAssertFalse(app.staticTexts["补录本次研磨"].exists)

        app.buttons["session.completed.back"].tap()
        XCTAssertTrue(app.staticTexts["拿铁标准"].waitForExistence(timeout: 3))
        XCTAssertFalse(app.staticTexts["正在准备第 1 段"].exists)
        app.buttons["prototype.back"].tap()
        app.buttons["记录"].tap()
        XCTAssertEqual(recordCardCount(in: app), 0)
        XCTAssertTrue(app.staticTexts["记录功能已关闭，如有需要请到设置开启"].waitForExistence(timeout: 2))
    }

    @MainActor
    func test_manualReconcile_disablesMultiStepProfileAndExplainsWhy() {
        let app = launchApp()
        openDefaultProfileForStructureEditing(in: app)
        app.buttons["parameter.step.add"].tap()
        app.buttons["保存"].tap()
        app.buttons["记录"].tap()
        app.buttons["补记"].tap()

        let drinkPicker = app.buttons["record.drink.picker"]
        XCTAssertTrue(drinkPicker.waitForExistence(timeout: 3))
        drinkPicker.tap()
        app.buttons["拿铁"].tap()
        XCTAssertTrue(app.descendants(matching: .any)["record.multiStepManualHint"].waitForExistence(timeout: 2))

        app.buttons["record.config.picker"].tap()
        let option = app.buttons["拿铁标准"]
        XCTAssertTrue(option.waitForExistence(timeout: 2))
        XCTAssertFalse(option.isEnabled, "多段配置在选择器中可见但不可选择")
    }

    @MainActor
    private func launchApp(extra: [String] = []) -> XCUIApplication {
        let app = XCUIApplication()
        app.launchArguments = ["-ui-testing-in-memory", "-ui-testing-accessibility"] + extra
        app.launch()
        XCTAssertTrue(app.buttons["nav.drinks"].waitForExistence(timeout: 8))
        return app
    }

    @MainActor
    private func prepareTwoStepRun(in app: XCUIApplication) {
        app.buttons["nav.settings"].tap()
        let retry = app.buttons["重试"]
        XCTAssertTrue(retry.waitForExistence(timeout: 3))
        retry.tap()
        XCTAssertTrue(app.staticTexts["已连接"].firstMatch.waitForExistence(timeout: 5))
        app.buttons["nav.drinks"].tap()
        openDefaultProfileForStructureEditing(in: app)
        let add = app.buttons["parameter.step.add"]
        XCTAssertTrue(add.waitForExistence(timeout: 3))
        add.tap()
        let secondGrind = app.textFields["parameter.step.2.grind.value"]
        XCTAssertTrue(secondGrind.waitForExistence(timeout: 2))
        replaceText(in: secondGrind, with: "50")
        XCTAssertEqual(secondGrind.value as? String, "50")
        let secondDose = app.textFields["parameter.step.2.dose.value"]
        app.swipeUp()
        replaceText(in: secondDose, with: "22")
        app.buttons["parameter.save"].tap()
        app.buttons["prototype.back"].tap()
        app.staticTexts["拿铁标准"].tap()
        let send = app.buttons["发送到磨豆机"]
        XCTAssertTrue(send.waitForExistence(timeout: 3))
        send.tap()
        XCTAssertTrue(app.staticTexts["第 1 段已准备好"].waitForExistence(timeout: 9))
    }

    @MainActor
    private func openDefaultProfileForStructureEditing(in app: XCUIApplication) {
        app.buttons.containing(.staticText, identifier: "拿铁").firstMatch.tap()
        app.cells.containing(.staticText, identifier: "拿铁标准").firstMatch.swipeLeft()
        app.buttons["编辑"].tap()
        XCTAssertTrue(app.textFields["parameter.grind.value"].waitForExistence(timeout: 3))
    }

    @MainActor
    private func openDefaultProfile(in app: XCUIApplication) {
        app.buttons.containing(.staticText, identifier: "拿铁").firstMatch.tap()
        app.staticTexts["拿铁标准"].tap()
        XCTAssertTrue(app.textFields["parameter.grind.value"].waitForExistence(timeout: 3))
    }

    @MainActor
    private func startFirstStep(in app: XCUIApplication) {
        app.buttons["slide.start.accessible"].firstMatch.tap()
        XCTAssertTrue(app.staticTexts["研磨中"].waitForExistence(timeout: 5))
    }

    @MainActor
    private func waitForSecondStepReady(in app: XCUIApplication, timeout: TimeInterval = 8) {
        XCTAssertTrue(app.staticTexts["第 2 段已准备好"].waitForExistence(timeout: timeout))
        XCTAssertEqual(app.staticTexts["ready.step.dose.value"].label, "22 g")
        let start = app.buttons["slide.start.accessible"].firstMatch
        XCTAssertTrue(start.waitForExistence(timeout: 4))
        waitUntilEnabled(start)
        XCTAssertTrue(app.descendants(matching: .any)["ready.parameters.complete"].exists)
        XCTAssertTrue(app.descendants(matching: .any)["ready.connection.complete"].exists)
        XCTAssertTrue(app.buttons["prototype.back"].exists)
    }

    @MainActor
    private func disableRecording(in app: XCUIApplication) {
        app.buttons["nav.settings"].tap()
        let toggle = app.switches["settings.recording.toggle"]
        XCTAssertTrue(toggle.waitForExistence(timeout: 3))
        if (toggle.value as? String) == "1" {
            toggle.coordinate(withNormalizedOffset: CGVector(dx: 0.9, dy: 0.5)).tap()
        }
        waitUntilValue("0", element: toggle)
        app.buttons["nav.drinks"].tap()
    }

    @MainActor
    private func replaceText(in field: XCUIElement, with text: String) {
        let current = (field.value as? String) ?? ""
        field.coordinate(withNormalizedOffset: CGVector(dx: 0.95, dy: 0.5)).tap()
        field.typeText(String(repeating: XCUIKeyboardKey.delete.rawValue, count: current.count))
        field.typeText(text)
    }

    @MainActor
    private func waitUntilEnabled(_ element: XCUIElement) {
        let expectation = XCTNSPredicateExpectation(
            predicate: NSPredicate(format: "enabled == true"), object: element
        )
        XCTAssertEqual(XCTWaiter.wait(for: [expectation], timeout: 6), .completed)
    }

    @MainActor
    private func waitUntilValue(_ value: String, element: XCUIElement) {
        let expectation = XCTNSPredicateExpectation(
            predicate: NSPredicate(format: "value == %@", value), object: element
        )
        XCTAssertEqual(XCTWaiter.wait(for: [expectation], timeout: 2), .completed)
    }

    @MainActor
    private func recordCardCount(in app: XCUIApplication) -> Int {
        app.descendants(matching: .any).matching(identifier: "record.card").count
    }
}

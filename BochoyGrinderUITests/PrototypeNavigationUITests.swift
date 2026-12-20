import XCTest

final class PrototypeNavigationUITests: XCTestCase {

    @MainActor
    func test_realOnboarding_scanSelectNameAndConnect_entersHome() {
        let app = launchApp(onboarding: true)

        XCTAssertTrue(app.descendants(matching: .any)["screen.onboarding"].waitForExistence(timeout: 8))
        XCTAssertTrue(app.staticTexts["连接磨豆机"].exists)
        XCTAssertTrue(
            app.descendants(matching: .any)["onboarding.bluetoothIcon"].firstMatch.waitForExistence(timeout: 2),
            "扫描状态应显示原型蓝牙图标"
        )
        let pair = app.buttons["onboarding.pair"]
        XCTAssertFalse(pair.isEnabled, "未选择设备时不能连接")

        let device = app.buttons["onboarding.device.CRYSTAL-A12"]
        XCTAssertTrue(device.waitForExistence(timeout: 5), "扫描结束后显示真实设备名")
        capture("onboarding-scan")
        device.tap()

        let name = app.textFields["onboarding.name"]
        XCTAssertTrue(name.waitForExistence(timeout: 3))
        XCTAssertEqual(name.value as? String, "厨房磨豆机")
        name.tap()
        let currentName = (name.value as? String) ?? ""
        name.typeText(String(repeating: XCUIKeyboardKey.delete.rawValue, count: currentName.count))
        name.typeText("吧台测试")
        capture("onboarding-selected")

        pair.tap()
        let onboarding = app.descendants(matching: .any)["screen.onboarding"]
        XCTAssertTrue(onboarding.waitForNonExistence(timeout: 5), "配对成功后必须关闭首次向导")
        let offer = app.descendants(matching: .any)["profiles.association.offer"]
        XCTAssertTrue(offer.waitForExistence(timeout: 3))
        offer.buttons["暂不关联"].tap()
        XCTAssertTrue(app.descendants(matching: .any)["screen.drinks"].waitForExistence(timeout: 2))

        app.buttons["nav.settings"].tap()
        XCTAssertTrue(app.staticTexts["吧台测试"].firstMatch.waitForExistence(timeout: 3))
    }

    @MainActor
    func test_newPairingOffer_acceptMakesUnassignedProfileSendable() {
        let app = launchApp(onboarding: true)
        let device = app.buttons["onboarding.device.CRYSTAL-A12"]
        XCTAssertTrue(device.waitForExistence(timeout: 5))
        device.tap()
        app.buttons["onboarding.pair"].tap()
        let offer = app.descendants(matching: .any)["profiles.association.offer"]
        XCTAssertTrue(offer.waitForExistence(timeout: 5))
        XCTAssertTrue(offer.staticTexts["厨房磨豆机"].exists)

        offer.buttons["全部关联"].tap()

        XCTAssertTrue(offer.waitForNonExistence(timeout: 3))
        app.buttons.containing(.staticText, identifier: "拿铁").firstMatch.tap()
        app.staticTexts["拿铁标准"].tap()
        let send = app.buttons["发送到磨豆机"]
        XCTAssertTrue(send.waitForExistence(timeout: 3))
        XCTAssertTrue(send.isEnabled)
    }

    @MainActor
    func test_safetyReminder_precedesOnboardingAndCanBeAcknowledged() {
        let app = XCUIApplication()
        app.launchArguments = [
            "-ui-testing-in-memory", "-ui-testing-onboarding", "-ui-testing-safety"
        ]
        app.launch()
        let safety = app.descendants(matching: .any)["screen.safety"]
        let onboarding = app.descendants(matching: .any)["screen.onboarding"]
        XCTAssertTrue(safety.waitForExistence(timeout: 5))
        XCTAssertTrue(app.staticTexts["安全使用提醒"].exists)
        XCTAssertFalse(onboarding.exists)

        app.buttons["safety.acknowledge"].tap()

        XCTAssertTrue(safety.waitForNonExistence(timeout: 3))
        XCTAssertTrue(onboarding.waitForExistence(timeout: 5))
        XCTAssertTrue(app.staticTexts["连接磨豆机"].exists)
    }

    @MainActor
    func test_settingsSafetyReminder_canBeReviewedWithoutAcknowledgingAgain() {
        let app = launchApp()
        app.buttons["nav.settings"].tap()
        let entry = app.buttons["settings.safety"]
        XCTAssertTrue(entry.waitForExistence(timeout: 3))

        entry.tap()

        XCTAssertTrue(app.descendants(matching: .any)["safety.content"].waitForExistence(timeout: 3))
        XCTAssertTrue(app.staticTexts["安全使用提醒"].exists)
        XCTAssertFalse(app.buttons["safety.acknowledge"].exists)
    }

    @MainActor
    func test_englishSystemLanguage_usesEnglishAcrossPrimaryScreens() {
        let app = XCUIApplication()
        app.launchArguments = [
            "-ui-testing-in-memory", "-AppleLanguages", "(en)", "-AppleLocale", "en_US"
        ]
        app.launch()

        XCTAssertTrue(app.staticTexts["Which cup today?"].waitForExistence(timeout: 8))
        XCTAssertTrue(app.staticTexts["Grinder Not Connected"].exists)
        XCTAssertTrue(app.staticTexts["1 grind profile"].exists)
        XCTAssertFalse(app.staticTexts["1 grind profiles"].exists)
        capture("en-drinks")
        app.buttons["nav.beans"].tap()
        XCTAssertTrue(app.staticTexts["Which beans today?"].waitForExistence(timeout: 3))
        capture("en-beans")
        app.buttons["nav.records"].tap()
        XCTAssertTrue(app.staticTexts["Records"].firstMatch.waitForExistence(timeout: 3))
        capture("en-records")
        app.buttons["nav.settings"].tap()
        app.swipeUp()
        XCTAssertTrue(app.buttons["Export Diagnostics"].waitForExistence(timeout: 3))
        capture("en-settings")
    }

    @MainActor
    func test_demoFirstLaunch_doesNotShowOnboarding() {
        let app = launchApp()

        XCTAssertTrue(app.buttons["nav.drinks"].waitForExistence(timeout: 8))
        XCTAssertFalse(app.descendants(matching: .any)["screen.onboarding"].exists)
    }

    @MainActor
    func test_bottomNav_switchesAllFourPrototypeScreens() throws {
        let app = launchApp()

        let drinksNav = app.buttons["nav.drinks"]
        XCTAssertTrue(drinksNav.waitForExistence(timeout: 8))
        XCTAssertTrue(app.descendants(matching: .any)["screen.drinks"].exists)
        XCTAssertTrue(app.staticTexts["磨豆机未连接"].waitForExistence(timeout: 3))
        XCTAssertTrue(app.staticTexts["长按拖动排序，左滑编辑或删除。"].exists)
        capture("drinks")

        for (tab, screen) in [("beans", "beans"), ("records", "records"), ("settings", "settings"), ("drinks", "drinks")] {
            app.buttons["nav.\(tab)"].tap()
            let screenView = app.descendants(matching: .any)["screen.\(screen)"]
            XCTAssertTrue(screenView.waitForExistence(timeout: 3), "底部栏应切换到 \(screen) 页")
            capture(screen)
        }
    }

    @MainActor
    func test_settingsLanguage_switchesImmediatelyBetweenChineseAndEnglish() {
        let app = launchApp()
        app.buttons["nav.settings"].tap()
        let picker = app.buttons["settings.language.picker"]
        XCTAssertTrue(picker.waitForExistence(timeout: 3))

        picker.tap()
        XCTAssertTrue(app.buttons["English"].waitForExistence(timeout: 2))
        app.buttons["English"].tap()
        XCTAssertTrue(app.staticTexts["Settings"].waitForExistence(timeout: 3))
        app.buttons["nav.drinks"].tap()
        XCTAssertTrue(app.staticTexts["Which cup today?"].waitForExistence(timeout: 3))

        app.buttons["nav.settings"].tap()
        picker.tap()
        XCTAssertTrue(app.buttons["简体中文"].waitForExistence(timeout: 2))
        app.buttons["简体中文"].tap()
        XCTAssertTrue(app.staticTexts["设置"].waitForExistence(timeout: 3))
    }

    @MainActor
    func test_followSystemAfterSafety_switchingToEnglish_doesNotShowLocalizationKeys() {
        let app = XCUIApplication()
        app.launchArguments = [
            "-ui-testing-in-memory", "-ui-testing-safety", "-ui-testing-multiple-grinders",
            "-AppleLanguages", "(zh-Hans)", "-AppleLocale", "zh-Hans_CN"
        ]
        app.launch()
        app.buttons["safety.acknowledge"].tap()
        app.buttons["nav.records"].tap()
        XCTAssertTrue(app.descendants(matching: .any)["screen.records"].waitForExistence(timeout: 3))
        app.buttons["nav.settings"].tap()
        app.buttons["settings.language.picker"].tap()
        app.buttons["English"].tap()

        XCTAssertTrue(app.staticTexts["Settings"].waitForExistence(timeout: 3))
        XCTAssertFalse(app.staticTexts["tab.settings"].exists)
        app.buttons["nav.drinks"].tap()
        XCTAssertTrue(app.staticTexts["Which cup today?"].waitForExistence(timeout: 3))
        XCTAssertFalse(app.staticTexts["drinks.title"].exists)
    }

    @MainActor
    func test_manualChineseBundlePath_switchingToEnglish_doesNotShowLocalizationKeys() {
        let app = XCUIApplication()
        app.launchArguments = [
            "-ui-testing-in-memory", "-ui-testing-safety", "-ui-testing-multiple-grinders",
            "-appLanguage.selection", "zhHans",
            "-AppleLanguages", "(zh-Hans)", "-AppleLocale", "zh-Hans_CN"
        ]
        app.launch()
        app.buttons["safety.acknowledge"].tap()
        app.buttons["nav.records"].tap()
        XCTAssertTrue(app.descendants(matching: .any)["screen.records"].waitForExistence(timeout: 3))
        app.buttons["nav.settings"].tap()
        let picker = app.buttons["settings.language.picker"]
        XCTAssertTrue(picker.waitForExistence(timeout: 3))
        XCTAssertTrue(picker.label.contains("简体中文"), "对照组必须从手动中文启动")
        picker.tap()
        app.buttons["English"].tap()

        XCTAssertTrue(app.staticTexts["Settings"].waitForExistence(timeout: 3))
        XCTAssertFalse(app.staticTexts["tab.settings"].exists)
        app.buttons["nav.drinks"].tap()
        XCTAssertTrue(app.staticTexts["Which cup today?"].waitForExistence(timeout: 3))
        XCTAssertFalse(app.staticTexts["drinks.title"].exists)
    }

    @MainActor
    func test_settingsLanguage_alsoSwitchesImperativeAccessibilityLabels() {
        let app = XCUIApplication()
        app.launchArguments = ["-ui-testing-in-memory", "-ui-testing-multiple-grinders"]
        app.launch()
        app.buttons["nav.settings"].tap()
        app.buttons["settings.language.picker"].tap()
        app.buttons["English"].tap()
        app.cells.containing(.staticText, identifier: "吧台磨").firstMatch.swipeLeft()

        XCTAssertTrue(app.buttons["Edit吧台磨"].waitForExistence(timeout: 3))
        XCTAssertFalse(app.buttons["编辑吧台磨"].exists)
    }

    @MainActor
    func test_settingsAppControlToggle_canBeEnabled() {
        let app = launchApp()
        app.buttons["nav.settings"].tap()

        let toggle = app.switches["settings.appControl.toggle"]
        XCTAssertTrue(toggle.waitForExistence(timeout: 3))
        toggle.coordinate(withNormalizedOffset: CGVector(dx: 0.9, dy: 0.5)).tap()
        capture("settings-toggle-after")

        let enabled = XCTNSPredicateExpectation(
            predicate: NSPredicate(format: "value == '1'"), object: toggle
        )
        XCTAssertEqual(XCTWaiter.wait(for: [enabled], timeout: 2), .completed)
    }

    @MainActor
    func test_settingsRecordingToggle_canBeDisabled() {
        let app = launchApp()
        app.buttons["nav.settings"].tap()
        let toggle = app.switches["settings.recording.toggle"]
        XCTAssertTrue(toggle.waitForExistence(timeout: 3))

        toggle.coordinate(withNormalizedOffset: CGVector(dx: 0.9, dy: 0.5)).tap()

        let disabled = XCTNSPredicateExpectation(
            predicate: NSPredicate(format: "value == '0'"), object: toggle
        )
        XCTAssertEqual(XCTWaiter.wait(for: [disabled], timeout: 2), .completed)
    }

    @MainActor
    func test_recordsWhenRecordingDisabledWithoutHistory_showsOnlyDisabledNotice() {
        let app = launchApp()
        disableRecording(in: app)

        app.buttons["nav.records"].tap()

        XCTAssertTrue(app.staticTexts["记录功能已关闭，如有需要请到设置开启"].waitForExistence(timeout: 3))
        XCTAssertFalse(app.buttons["补记"].exists)
        XCTAssertFalse(app.staticTexts["还没有研磨记录"].exists)
        XCTAssertFalse(app.staticTexts["完成一次研磨后，会自动生成档案。"].exists)
    }

    @MainActor
    func test_appControlDisabled_readyShowsPhysicalPromptWithoutAnyStartControl() {
        let app = XCUIApplication()
        app.launchArguments = ["-ui-testing-in-memory", "-ui-testing-accessibility"]
        app.launch()
        app.buttons["nav.settings"].tap()
        let toggle = app.switches["settings.appControl.toggle"]
        XCTAssertTrue(toggle.waitForExistence(timeout: 3))
        toggle.coordinate(withNormalizedOffset: CGVector(dx: 0.9, dy: 0.5)).tap()

        openReadyForStart(in: app)

        XCTAssertTrue(app.staticTexts["请在磨豆机上点击启动"].waitForExistence(timeout: 3))
        XCTAssertFalse(app.descendants(matching: .any)["slide.start.track"].exists)
        XCTAssertFalse(app.descendants(matching: .any)["slide.start.handle"].exists)
        XCTAssertFalse(app.buttons["slide.start.accessible"].exists)
        XCTAssertFalse(app.descendants(matching: .any)["session.countdown.value"].exists)
        capture("ready-physical-only")
    }

    @MainActor
    func test_paramsView_allowsOnDemandSendWithoutPriorConnection() {
        let app = launchApp()
        app.buttons.containing(.staticText, identifier: "拿铁").firstMatch.tap()
        app.staticTexts["拿铁标准"].tap()

        XCTAssertFalse(app.buttons["params.reconnect"].exists)
        let send = app.buttons["发送到磨豆机"]
        XCTAssertTrue(send.waitForExistence(timeout: 3))
        XCTAssertTrue(send.isEnabled)
        send.tap()
        XCTAssertTrue(app.staticTexts["第 1 段已准备好"].waitForExistence(timeout: 8))
    }

    @MainActor
    func test_sendingWhileOffline_showsConnectingAndChecking() {
        let app = XCUIApplication()
        app.launchArguments = ["-ui-testing-in-memory", "-ui-testing-slow-connect"]
        app.launch()
        app.buttons.containing(.staticText, identifier: "拿铁").firstMatch.tap()
        app.staticTexts["拿铁标准"].tap()
        app.buttons["发送到磨豆机"].tap()

        XCTAssertTrue(
            app.staticTexts["正在连接并检查…"].waitForExistence(timeout: 3),
            "离线发送进入按需建连时必须给出连接并检查中的反馈"
        )
        XCTAssertTrue(app.staticTexts["第 1 段已准备好"].waitForExistence(timeout: 10))
    }

    @MainActor
    func test_readyView_offlineReadyStartsOnDemandWithoutReconnectButton() {
        let app = launchApp(additionalArguments: [
            "-ui-testing-accessibility", "-ui-testing-disconnect-after-ready"
        ])
        app.buttons["nav.settings"].tap()
        app.buttons["重试"].tap()
        XCTAssertTrue(app.staticTexts["已连接"].firstMatch.waitForExistence(timeout: 5))
        app.buttons["nav.drinks"].tap()
        app.buttons.containing(.staticText, identifier: "拿铁").firstMatch.tap()
        app.staticTexts["拿铁标准"].tap()
        app.buttons["发送到磨豆机"].tap()

        XCTAssertTrue(app.staticTexts["第 1 段已准备好"].waitForExistence(timeout: 8))
        XCTAssertFalse(app.buttons["ready.reconnect"].exists)
        let start = app.buttons["slide.start.accessible"]
        XCTAssertTrue(start.isEnabled)
        start.tap()
        XCTAssertTrue(app.descendants(matching: .any)["session.elapsed.value"].waitForExistence(timeout: 8))
    }

    @MainActor
    func test_singleStepStartWriteDisconnect_staysReadyWithUnconfirmedWithoutRestoringSession() {
        let app = launchApp(additionalArguments: [
            "-ui-testing-accessibility", "-ui-testing-slow-start", "-ui-testing-disconnect-during-start"
        ])
        app.buttons["nav.settings"].tap()
        app.buttons["重试"].tap()
        XCTAssertTrue(app.staticTexts["已连接"].firstMatch.waitForExistence(timeout: 5))
        app.buttons["nav.drinks"].tap()
        app.buttons.containing(.staticText, identifier: "拿铁").firstMatch.tap()
        app.staticTexts["拿铁标准"].tap()
        app.buttons["发送到磨豆机"].tap()
        XCTAssertTrue(app.staticTexts["第 1 段已准备好"].waitForExistence(timeout: 8))

        app.buttons["slide.start.accessible"].tap()

        // 启动写结果未知：只读恢复后从未见 SYS1 直接新鲜 SYS0，提示「启动结果未确认」，
        // 留在准备页等待手动重试，不伪造旧会话也不回参数页（ADR 0019）。
        XCTAssertTrue(
            app.staticTexts["第 1 段已准备好"].waitForExistence(timeout: 8),
            "结果未确认留在准备页，不退回参数页"
        )
        let alert = app.alerts["启动结果未确认，可手动重试。"]
        XCTAssertTrue(alert.waitForExistence(timeout: 5))
        XCTAssertFalse(
            app.descendants(matching: .any)["session.elapsed.value"].exists,
            "启动结果未确认不得恢复为会话"
        )
        alert.buttons["好"].tap()
        XCTAssertTrue(app.buttons["slide.start.accessible"].isEnabled, "关闭提示后可在准备页重试")
    }

    @MainActor
    func test_demoSession_stopCaptureAndRecordDetail_usePrototypeScreens() {
        let app = launchApp()

        app.buttons["nav.settings"].tap()
        app.buttons["重试"].tap()
        XCTAssertTrue(app.staticTexts["已连接"].firstMatch.waitForExistence(timeout: 5))
        app.buttons["nav.drinks"].tap()
        app.buttons.containing(.staticText, identifier: "拿铁").firstMatch.tap()
        app.staticTexts["拿铁标准"].tap()
        app.buttons["发送到磨豆机"].tap()
        XCTAssertTrue(app.staticTexts["研磨参数已装填"].waitForExistence(timeout: 5))

        let handle = app.descendants(matching: .any)["slide.start.handle"]
        XCTAssertTrue(handle.waitForExistence(timeout: 3))
        let track = app.descendants(matching: .any)["slide.start.track"]
        let start = handle.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5))
        let end = track.coordinate(withNormalizedOffset: CGVector(dx: 0.98, dy: 0.5))
        start.press(forDuration: 0.1, thenDragTo: end)
        XCTAssertTrue(app.staticTexts["研磨中"].waitForExistence(timeout: 5))
        capture("session")
        slideStop(in: app)
        XCTAssertTrue(app.staticTexts["补录本次研磨"].waitForExistence(timeout: 5))
        capture("quick-capture")

        app.buttons["跳过"].tap()
        XCTAssertTrue(app.staticTexts["记录详情"].waitForExistence(timeout: 3), "补录下方应是刚完成记录的详情页")
        capture("record-detail")
        XCTAssertTrue(app.staticTexts["当前有效"].exists, "每份配置最新记录显示当前有效，与待补状态独立")
        XCTAssertFalse(app.staticTexts["待补"].exists)
    }

    @MainActor
    func test_recordsWhenRecordingDisabled_keepExistingRecordsUsable() {
        let app = launchApp()
        openCompletedDemoRecord(in: app)
        app.buttons["prototype.back"].tap()
        disableRecording(in: app)

        app.buttons["nav.records"].tap()

        let card = app.descendants(matching: .any)["record.card"].firstMatch
        XCTAssertTrue(card.waitForExistence(timeout: 3))
        XCTAssertTrue(app.staticTexts["记录功能已关闭，如有需要请到设置开启"].exists)
        XCTAssertFalse(app.buttons["补记"].exists)
        card.tap()
        XCTAssertTrue(app.staticTexts["记录详情"].waitForExistence(timeout: 3))
    }

    @MainActor
    func test_completionWithRecordingDisabled_staysOnEndPageUntilBack() {
        let app = XCUIApplication()
        app.launchArguments = ["-ui-testing-in-memory", "-ui-testing-accessibility"]
        app.launch()
        disableRecording(in: app)
        openReadyForStart(in: app)
        app.buttons["slide.start.accessible"].tap()
        XCTAssertTrue(app.staticTexts["研磨中"].waitForExistence(timeout: 5))

        app.buttons["slide.stop.accessible"].tap()

        let completed = app.descendants(matching: .any)["session.completed"]
        XCTAssertTrue(completed.waitForExistence(timeout: 5))
        XCTAssertTrue(app.staticTexts["研磨结束"].exists)
        XCTAssertFalse(app.staticTexts["补录本次研磨"].exists)
        XCTAssertFalse(app.descendants(matching: .any)["slide.stop.track"].exists)
        capture("session-completed-no-record")
        let back = app.buttons["session.completed.back"]
        XCTAssertTrue(back.exists)
        back.tap()
        XCTAssertTrue(completed.waitForNonExistence(timeout: 3))
        capture("session-completed-back")
        XCTAssertTrue(app.staticTexts["拿铁标准"].waitForExistence(timeout: 3))
        XCTAssertFalse(app.staticTexts["正在准备第 1 段"].exists)
        XCTAssertFalse(app.staticTexts["补录本次研磨"].exists)
    }

    @MainActor
    func test_longPressDrink_dragsDirectlyWithoutDoneButton() {
        let app = launchApp()
        app.buttons["新建饮品"].tap()
        let name = app.textFields.firstMatch
        XCTAssertTrue(name.waitForExistence(timeout: 3))
        name.tap()
        name.typeText("美式")
        app.buttons["保存饮品"].tap()
        XCTAssertTrue(app.buttons["新建研磨配置"].waitForExistence(timeout: 5))
        app.buttons["prototype.back"].tap()
        XCTAssertTrue(app.buttons["新建饮品"].waitForExistence(timeout: 5))
        capture("device-vertical-home")

        let latte = app.buttons.containing(.staticText, identifier: "拿铁").firstMatch
        let americano = app.buttons.containing(.staticText, identifier: "美式").firstMatch
        XCTAssertTrue(latte.waitForExistence(timeout: 3))
        XCTAssertTrue(americano.exists)
        let start = latte.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5))
        let end = americano.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5))
        start.press(forDuration: 0.55, thenDragTo: end)

        XCTAssertFalse(app.buttons["完成"].exists, "原型直接拖动，不进入带完成按钮的系统编辑模式")
        XCTAssertGreaterThan(latte.frame.minY, americano.frame.minY, "拿铁应直接拖动到美式之后")
        XCTAssertFalse(app.buttons["新建研磨配置"].exists, "排序松手后不能误触进入详情")
        capture("drinks-direct-reorder")
    }

    @MainActor
    func test_longPressDrink_diagonalDragStillReorders() {
        let app = launchApp()
        app.buttons["新建饮品"].tap()
        let name = app.textFields.firstMatch
        XCTAssertTrue(name.waitForExistence(timeout: 3))
        name.tap()
        name.typeText("美式")
        app.buttons["保存饮品"].tap()
        XCTAssertTrue(app.buttons["新建研磨配置"].waitForExistence(timeout: 3))
        app.buttons["prototype.back"].tap()
        XCTAssertTrue(app.buttons["新建饮品"].waitForExistence(timeout: 3))

        let latte = app.buttons.containing(.staticText, identifier: "拿铁").firstMatch
        let americano = app.buttons.containing(.staticText, identifier: "美式").firstMatch
        XCTAssertTrue(latte.waitForExistence(timeout: 3))
        XCTAssertTrue(americano.exists)
        let start = latte.coordinate(withNormalizedOffset: CGVector(dx: 0.85, dy: 0.5))
        let end = americano.coordinate(withNormalizedOffset: CGVector(dx: 0.15, dy: 0.5))
        start.press(forDuration: 0.55, thenDragTo: end)

        XCTAssertFalse(app.buttons["完成"].exists)
        XCTAssertGreaterThan(latte.frame.minY, americano.frame.minY, "斜向拖动不能中途变成左滑")
        capture("drinks-diagonal-reorder")
    }

    @MainActor
    func test_longPressDrink_verticalDragUp_movesItemBeforeTarget() {
        let app = launchApp()
        createDrink(name: "美式", in: app)

        let latte = app.buttons.containing(.staticText, identifier: "拿铁").firstMatch
        let americano = app.buttons.containing(.staticText, identifier: "美式").firstMatch
        XCTAssertTrue(latte.waitForExistence(timeout: 3))
        XCTAssertTrue(americano.exists)
        let start = americano.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5))
        let end = latte.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5))
        start.press(forDuration: 0.55, thenDragTo: end)

        XCTAssertLessThan(americano.frame.minY, latte.frame.minY, "向上拖动应把美式移到拿铁之前")
        capture("drinks-vertical-up-reorder")
    }

    @MainActor
    func test_longPressDrink_verticalDragInScrollableList_movesItemWithoutScrollingList() {
        let app = launchApp()
        for name in ["美式", "手冲", "冷萃", "浓缩", "摩卡", "澳白", "卡布"] {
            createDrink(name: name, in: app)
        }

        let latte = app.buttons.containing(.staticText, identifier: "拿铁").firstMatch
        let coldBrew = app.buttons.containing(.staticText, identifier: "冷萃").firstMatch
        let unchanged = app.buttons.containing(.staticText, identifier: "浓缩").firstMatch
        XCTAssertTrue(latte.waitForExistence(timeout: 3))
        XCTAssertTrue(coldBrew.exists)
        XCTAssertTrue(unchanged.exists)
        let unchangedY = unchanged.frame.minY

        let start = latte.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5))
        let end = coldBrew.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5))
        start.press(forDuration: 0.55, thenDragTo: end)
        Thread.sleep(forTimeInterval: 0.3)

        XCTAssertGreaterThan(latte.frame.minY, coldBrew.frame.minY, "纵向拖动应把拿铁移到冷萃之后")
        XCTAssertEqual(unchanged.frame.minY, unchangedY, accuracy: 1, "拖动卡片时不应同时滚动列表")
        capture("drinks-vertical-scrollable-reorder")
    }

    @MainActor
    func test_scrollableDrinkList_shortVerticalDrag_scrollsWithoutReordering() {
        let app = launchApp()
        for name in ["美式", "手冲", "冷萃", "浓缩", "摩卡", "澳白", "卡布"] {
            createDrink(name: name, in: app)
        }

        let latte = app.buttons.containing(.staticText, identifier: "拿铁").firstMatch
        let americano = app.buttons.containing(.staticText, identifier: "美式").firstMatch
        let coldBrew = app.buttons.containing(.staticText, identifier: "冷萃").firstMatch
        XCTAssertTrue(coldBrew.waitForExistence(timeout: 3))
        let originalY = coldBrew.frame.minY
        let start = app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.7))
        let end = app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.55))
        start.press(forDuration: 0.05, thenDragTo: end)
        Thread.sleep(forTimeInterval: 0.3)

        XCTAssertLessThan(coldBrew.frame.minY, originalY - 20, "未长按的纵向滑动应滚动列表")
        XCTAssertLessThan(latte.frame.minY, americano.frame.minY, "普通滚动不能改变饮品顺序")
        capture("drinks-vertical-normal-scroll")
    }

    @MainActor
    func test_newDrink_matchesPrototypeWithoutTypeAndOpensDetailAfterSave() {
        let app = launchApp()

        app.buttons["新建饮品"].tap()
        XCTAssertTrue(app.staticTexts["饮品用于整理研磨配置，例如浓缩、拿铁或手冲。"].waitForExistence(timeout: 3))
        XCTAssertTrue(app.staticTexts["饮品名"].exists)
        assertTypeControlsAbsent(in: app)
        let name = app.textFields.firstMatch
        name.tap()
        name.typeText("手冲测试")
        capture("drink-form")
        app.buttons["保存饮品"].tap()

        XCTAssertTrue(app.buttons["新建研磨配置"].waitForExistence(timeout: 3), "保存后进入新饮品的配置列表")
        XCTAssertTrue(app.staticTexts["饮品已保存，可继续新建研磨配置"].waitForExistence(timeout: 1))
    }

    @MainActor
    func test_newDrink_duplicateName_showsExistingMessageWithoutSaving() {
        let app = launchApp()

        app.buttons["新建饮品"].tap()
        let name = app.textFields.firstMatch
        XCTAssertTrue(name.waitForExistence(timeout: 3))
        name.tap()
        name.typeText("拿铁")
        app.buttons["保存饮品"].tap()

        XCTAssertTrue(app.staticTexts["已经存在饮品"].waitForExistence(timeout: 1))
        XCTAssertTrue(name.exists, "重名时停留在当前表单")
        XCTAssertFalse(app.buttons["新建研磨配置"].exists, "重名时不能进入详情页")
        capture("duplicate-drink")
        app.buttons["prototype.back"].tap()
        XCTAssertTrue(app.buttons["新建饮品"].waitForExistence(timeout: 3))
        XCTAssertEqual(app.buttons.containing(.staticText, identifier: "拿铁").count, 1)
    }

    @MainActor
    func test_editDrink_duplicateName_showsExistingMessageWithoutSaving() {
        let app = launchApp()

        app.buttons["新建饮品"].tap()
        let newName = app.textFields.firstMatch
        XCTAssertTrue(newName.waitForExistence(timeout: 3))
        newName.tap()
        newName.typeText("美式")
        app.buttons["保存饮品"].tap()
        XCTAssertTrue(app.buttons["新建研磨配置"].waitForExistence(timeout: 3))
        app.buttons["prototype.back"].tap()
        XCTAssertTrue(app.buttons["新建饮品"].waitForExistence(timeout: 3))

        let americano = app.buttons.containing(.staticText, identifier: "美式").firstMatch
        XCTAssertTrue(americano.waitForExistence(timeout: 3))
        americano.swipeLeft()
        let edit = app.buttons.matching(NSPredicate(format: "label == '编辑'"))
            .allElementsBoundByIndex
            .first(where: { button in
                let frame = button.frame
                return button.isHittable
                    && frame.midY >= americano.frame.minY
                    && frame.midY <= americano.frame.maxY
                    && frame.minX >= app.frame.minX
                    && frame.maxX <= app.frame.maxX
            })
        XCTAssertNotNil(edit, "只点击当前展开行的编辑按钮")
        edit?.tap()
        let name = app.textFields.firstMatch
        XCTAssertTrue(name.waitForExistence(timeout: 3))
        name.tap()
        let currentName = (name.value as? String) ?? ""
        name.typeText(String(repeating: XCUIKeyboardKey.delete.rawValue, count: currentName.count))
        name.typeText("拿铁")
        app.buttons["保存饮品"].tap()

        XCTAssertTrue(app.staticTexts["已经存在饮品"].waitForExistence(timeout: 1))
        XCTAssertTrue(name.exists, "编辑成重名时停留在当前表单")
        XCTAssertFalse(app.buttons["新建研磨配置"].exists)
        capture("duplicate-drink-edit")
        app.buttons["prototype.back"].tap()
        XCTAssertTrue(americano.waitForExistence(timeout: 3))
        XCTAssertEqual(app.buttons.containing(.staticText, identifier: "拿铁").count, 1)
    }

    @MainActor
    func test_newProfileWizard_selectsExistingBean() {
        let app = launchApp()

        app.buttons["nav.beans"].tap()
        app.buttons["新建豆子"].tap()
        let beanName = app.textFields["豆子名称"]
        XCTAssertTrue(beanName.waitForExistence(timeout: 3))
        beanName.tap()
        beanName.typeText("瑰夏")
        app.buttons["保存豆子"].tap()
        XCTAssertTrue(app.staticTexts["瑰夏"].waitForExistence(timeout: 3), "保存后关闭表单并返回豆子列表")

        app.buttons["nav.drinks"].tap()
        app.buttons.containing(.staticText, identifier: "拿铁").firstMatch.tap()
        app.buttons["新建研磨配置"].tap()
        let profileName = app.textFields["配置名称"]
        profileName.tap()
        profileName.typeText("拼配测试")
        app.buttons["继续"].tap()

        XCTAssertTrue(app.staticTexts["瑰夏"].waitForExistence(timeout: 3), "有豆子时进入选豆步骤")
        app.staticTexts["瑰夏"].tap()
        capture("wizard-beans")
        app.buttons.matching(NSPredicate(format: "label BEGINSWITH '继续'")).firstMatch.tap()
        app.buttons["保存研磨配置"].tap()
        XCTAssertTrue(app.staticTexts["拼配测试"].waitForExistence(timeout: 3))
    }

    @MainActor
    func test_newProfileWizard_entersNameThenParametersAndSaves() {
        let app = launchApp()

        app.buttons.containing(.staticText, identifier: "拿铁").firstMatch.tap()
        capture("after-drink-row-tap")
        app.buttons["新建研磨配置"].tap()
        let nameField = app.textFields["配置名称"]
        XCTAssertTrue(nameField.waitForExistence(timeout: 3))
        nameField.tap()
        nameField.typeText("浓郁版")
        capture("wizard-name")

        app.buttons["继续"].tap()

        XCTAssertTrue(app.staticTexts["浓郁版"].waitForExistence(timeout: 3), "继续后进入参数步骤")
        XCTAssertTrue(app.staticTexts["研磨度"].exists)
        capture("wizard-params")
        app.buttons["保存研磨配置"].tap()
        XCTAssertTrue(app.staticTexts["浓郁版"].waitForExistence(timeout: 3), "保存后配置列表显示新配置")
    }

    @MainActor
    func test_deleteDrink_usesPrototypeBottomConfirmation() {
        let app = launchApp()

        let row = app.buttons.containing(.staticText, identifier: "拿铁").firstMatch
        row.swipeLeft()
        capture("delete-actions-open")
        app.buttons["删除"].tap()

        XCTAssertTrue(
            app.descendants(matching: .any)["prototype.confirmation"].waitForExistence(timeout: 3),
            "删除确认应使用原型底部卡片，而不是系统 alert"
        )
        XCTAssertTrue(
            app.buttons["删除饮品及 1 份配置"].exists,
            "删除按钮应包含该饮品实际的配置数量"
        )
        capture("delete-confirmation")
        app.buttons["取消"].tap()
        XCTAssertTrue(app.staticTexts["拿铁"].exists)
    }

    @MainActor
    func test_editDrink_savesNameWithoutTypeAndOpensDetail() {
        let app = launchApp()

        let row = app.buttons.containing(.staticText, identifier: "拿铁").firstMatch
        XCTAssertTrue(row.waitForExistence(timeout: 3))
        row.swipeLeft()
        let edit = app.buttons["编辑"]
        XCTAssertTrue(edit.waitForExistence(timeout: 2))
        edit.tap()
        let name = app.textFields.firstMatch
        XCTAssertTrue(name.waitForExistence(timeout: 3))
        assertTypeControlsAbsent(in: app)
        name.tap()
        let currentName = (name.value as? String) ?? ""
        name.typeText(String(repeating: XCUIKeyboardKey.delete.rawValue, count: currentName.count))
        name.typeText("冰拿铁")
        app.buttons["保存饮品"].tap()

        XCTAssertTrue(app.buttons["新建研磨配置"].waitForExistence(timeout: 3))
        XCTAssertTrue(app.staticTexts["饮品修改已保存"].waitForExistence(timeout: 1))
        XCTAssertTrue(app.buttons["prototype.back"].waitForExistence(timeout: 3))
        app.buttons["prototype.back"].tap()
        XCTAssertTrue(
            app.buttons.containing(.staticText, identifier: "冰拿铁").firstMatch
                .waitForExistence(timeout: 3)
        )
        XCTAssertFalse(app.buttons.containing(.staticText, identifier: "拿铁").firstMatch.exists)
    }

    @MainActor
    func test_deleteDrink_showsPrototypeToastAndSingleLineEmptyState() {
        let app = launchApp()

        let row = app.buttons.containing(.staticText, identifier: "拿铁").firstMatch
        row.swipeLeft()
        capture("delete-actions-open")
        app.buttons["删除"].tap()
        XCTAssertTrue(app.buttons["删除饮品及 1 份配置"].waitForExistence(timeout: 3))
        app.buttons["删除饮品及 1 份配置"].tap()

        XCTAssertTrue(app.staticTexts["饮品及其配置已删除，记录已保留"].waitForExistence(timeout: 1))
        XCTAssertTrue(app.staticTexts["点击上方 +，从第一杯开始。"].waitForExistence(timeout: 3))
        XCTAssertFalse(app.staticTexts["拿铁"].exists)
    }

    @MainActor
    func test_readyScreen_whenDeviceStateUnknown_showsNeedsConfirmation() {
        let app = XCUIApplication()
        app.launchArguments = ["-ui-testing-in-memory", "-ui-testing-unknown-state"]
        app.launch()
        app.buttons["nav.settings"].tap()
        app.buttons["重试"].tap()
        XCTAssertTrue(app.staticTexts["已连接"].firstMatch.waitForExistence(timeout: 5))
        app.buttons["nav.drinks"].tap()
        app.buttons.containing(.staticText, identifier: "拿铁").firstMatch.tap()
        app.staticTexts["拿铁标准"].tap()
        app.buttons["发送到磨豆机"].tap()

        XCTAssertTrue(
            app.descendants(matching: .any)["ready.parameters.failed"].waitForExistence(timeout: 5),
            "未知状态不得写入或校验参数"
        )
        XCTAssertFalse(app.descendants(matching: .any)["ready.parameters.complete"].exists)
        XCTAssertTrue(app.staticTexts["设备状态待确认"].waitForExistence(timeout: 3))
        XCTAssertTrue(app.staticTexts["未知／待确认"].exists)
        XCTAssertTrue(app.buttons["ready.retry"].exists)
        XCTAssertFalse(app.staticTexts["第 1 段已准备好"].exists)
        XCTAssertFalse(app.staticTexts["设备已就绪"].exists)
        XCTAssertFalse(app.buttons["slide.start.handle"].isEnabled, "未知状态必须禁用滑动启动")
    }

    @MainActor
    func test_demoSendFlow_showsPrototypeReadyScreen() {
        let app = launchApp()

        app.buttons["nav.settings"].tap()
        app.buttons["重试"].tap()
        XCTAssertTrue(app.staticTexts["已连接"].firstMatch.waitForExistence(timeout: 5))

        app.buttons["nav.drinks"].tap()
        app.buttons.containing(.staticText, identifier: "拿铁").firstMatch.tap()
        app.staticTexts["拿铁标准"].tap()
        XCTAssertTrue(app.staticTexts["研磨参数"].waitForExistence(timeout: 3))
        XCTAssertFalse(app.buttons["nav.drinks"].exists, "参数页不显示主 Tab 底部栏")
        capture("params")

        let send = app.buttons["发送到磨豆机"]
        XCTAssertTrue(send.waitForExistence(timeout: 3))
        XCTAssertTrue(send.isEnabled)
        send.tap()
        Thread.sleep(forTimeInterval: 1)
        capture("after-send")
        XCTAssertTrue(app.staticTexts["研磨参数已装填"].waitForExistence(timeout: 5))
        XCTAssertFalse(app.staticTexts["研磨中"].exists)
        XCTAssertFalse(app.descendants(matching: .any)["session.countdown.value"].exists)
        XCTAssertFalse(app.buttons["nav.drinks"].exists, "准备页不显示主 Tab 底部栏")
        capture("ready")
    }

    @MainActor
    func test_startWaiting_staysOnReadyScreenUntilRealGrinding() {
        let app = XCUIApplication()
        app.launchArguments = ["-ui-testing-in-memory", "-ui-testing-accessibility", "-ui-testing-slow-start"]
        app.launch()
        openReadyForStart(in: app)

        app.buttons["slide.start.accessible"].tap()

        XCTAssertTrue(app.staticTexts["启动中…"].waitForExistence(timeout: 1))
        XCTAssertTrue(app.staticTexts["研磨参数已装填"].exists, "启动等待必须留在准备页，不能弹独立启动页")
        XCTAssertFalse(app.descendants(matching: .any)["session.starting.cover"].exists, "不得出现全屏启动封面")
        XCTAssertFalse(app.descendants(matching: .any)["session.countdown.value"].exists)
        capture("ready-starting")
        XCTAssertTrue(app.staticTexts["研磨中"].waitForExistence(timeout: 5), "真实 grinding 后才进入研磨页")
    }

    @MainActor
    func test_startResultUnconfirmed_staysOnReadyScreenAndAllowsRetry() {
        let app = XCUIApplication()
        app.launchArguments = ["-ui-testing-in-memory", "-ui-testing-accessibility", "-ui-testing-start-failure"]
        app.launch()
        openReadyForStart(in: app)

        app.buttons["slide.start.accessible"].tap()

        // 启动写结果未知走只读恢复：从未见 SYS1 直接新鲜 SYS0 提示「启动结果未确认」（ADR 0019）。
        let alert = app.alerts["启动结果未确认，可手动重试。"]
        XCTAssertTrue(alert.waitForExistence(timeout: 3))
        XCTAssertTrue(app.staticTexts["研磨参数已装填"].exists, "启动结果未确认不得退回参数页")
        capture("ready-start-unconfirmed")
        alert.buttons["好"].tap()
        XCTAssertTrue(app.staticTexts["研磨参数已装填"].waitForExistence(timeout: 2))
        XCTAssertTrue(app.buttons["slide.start.accessible"].isEnabled, "关闭提示后可在准备页重试")
    }

    @MainActor
    func test_unconfirmedSendResult_rechecksReadOnlyWithoutStarting() {
        let app = XCUIApplication()
        app.launchArguments = ["-ui-testing-in-memory", "-ui-testing-send-failure-once"]
        app.launch()
        app.buttons["nav.settings"].tap()
        app.buttons["重试"].tap()
        XCTAssertTrue(app.staticTexts["已连接"].firstMatch.waitForExistence(timeout: 5))
        app.buttons["nav.drinks"].tap()
        app.buttons.containing(.staticText, identifier: "拿铁").firstMatch.tap()
        app.staticTexts["拿铁标准"].tap()
        app.buttons["发送到磨豆机"].tap()

        XCTAssertTrue(app.staticTexts["同步失败"].waitForExistence(timeout: 4), "同步失败必须留在准备页")
        XCTAssertTrue(app.buttons["ready.recheck"].waitForExistence(timeout: 2))
        XCTAssertFalse(app.buttons["ready.retry"].exists)
        XCTAssertFalse(app.textFields["countdown.value"].exists, "同步失败不得退回参数页")
        XCTAssertFalse(app.buttons["slide.start.handle"].isEnabled)
        XCTAssertFalse(app.descendants(matching: .any)["session.countdown.value"].exists)

        app.buttons["ready.recheck"].tap()

        XCTAssertTrue(app.staticTexts["第 1 段已准备好"].waitForExistence(timeout: 5))
        XCTAssertFalse(app.descendants(matching: .any)["session.countdown.value"].exists, "重新同步仍然不得启动研磨")
    }

    @MainActor
    func test_sendPrecheckBusy_requiresManualResyncWithoutCountdown() {
        let app = XCUIApplication()
        app.launchArguments = ["-ui-testing-in-memory", "-ui-testing-busy-on-send"]
        app.launch()
        app.buttons["nav.settings"].tap()
        app.buttons["重试"].tap()
        XCTAssertTrue(app.staticTexts["已连接"].firstMatch.waitForExistence(timeout: 5))
        app.buttons["nav.drinks"].tap()
        app.buttons.containing(.staticText, identifier: "拿铁").firstMatch.tap()
        app.staticTexts["拿铁标准"].tap()
        app.buttons["发送到磨豆机"].tap()

        XCTAssertTrue(app.staticTexts["磨豆机正在忙"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.buttons["ready.retry"].exists)
        XCTAssertFalse(app.buttons["slide.start.handle"].isEnabled)
        XCTAssertFalse(app.descendants(matching: .any)["session.countdown.value"].exists)
        XCTAssertFalse(
            app.staticTexts["第 1 段已准备好"].waitForExistence(timeout: 4),
            "设备回空闲后不得自动补发参数"
        )

        app.buttons["ready.retry"].tap()
        XCTAssertTrue(app.staticTexts["第 1 段已准备好"].waitForExistence(timeout: 5))
        XCTAssertFalse(app.descendants(matching: .any)["session.countdown.value"].exists)
    }

    @MainActor
    func test_preparingBackDuringSynchronization_returnsToProfileList() {
        let app = XCUIApplication()
        app.launchArguments = ["-ui-testing-in-memory", "-ui-testing-slow-send"]
        app.launch()
        app.buttons["nav.settings"].tap()
        app.buttons["重试"].tap()
        XCTAssertTrue(app.staticTexts["已连接"].firstMatch.waitForExistence(timeout: 5))
        app.buttons["nav.drinks"].tap()
        app.buttons.containing(.staticText, identifier: "拿铁").firstMatch.tap()
        app.staticTexts["拿铁标准"].tap()
        app.buttons["发送到磨豆机"].tap()
        XCTAssertTrue(app.staticTexts["正在准备第 1 段"].waitForExistence(timeout: 1))

        app.buttons["prototype.back"].tap()

        XCTAssertTrue(app.staticTexts["研磨配置"].waitForExistence(timeout: 3))
        XCTAssertFalse(app.staticTexts["研磨参数"].exists)
        XCTAssertFalse(app.staticTexts["正在准备第 1 段"].exists)
    }

    @MainActor
    func test_preparingBackAfterSyncFailure_returnsToProfileList() {
        let app = XCUIApplication()
        app.launchArguments = ["-ui-testing-in-memory", "-ui-testing-send-failure-once"]
        app.launch()
        app.buttons["nav.settings"].tap()
        app.buttons["重试"].tap()
        XCTAssertTrue(app.staticTexts["已连接"].firstMatch.waitForExistence(timeout: 5))
        app.buttons["nav.drinks"].tap()
        app.buttons.containing(.staticText, identifier: "拿铁").firstMatch.tap()
        app.staticTexts["拿铁标准"].tap()
        app.buttons["发送到磨豆机"].tap()
        XCTAssertTrue(app.staticTexts["同步失败"].waitForExistence(timeout: 4))

        app.buttons["prototype.back"].tap()

        XCTAssertTrue(app.staticTexts["研磨配置"].waitForExistence(timeout: 3))
        XCTAssertFalse(app.staticTexts["研磨参数"].exists)
        XCTAssertFalse(app.staticTexts["同步失败"].exists)
    }

    @MainActor
    func test_parameterNumericFields_shareTheSameCenterColumn() {
        let app = launchApp()
        app.buttons.containing(.staticText, identifier: "拿铁").firstMatch.tap()
        app.staticTexts["拿铁标准"].tap()

        let grind = app.textFields["parameter.grind.value"]
        let motor = app.textFields["parameter.motor.value"]
        XCTAssertTrue(grind.waitForExistence(timeout: 3))
        XCTAssertEqual(motor.value as? String, "1200", "四位原生参数必须完整显示，不使用千分位")
        for identifier in ["parameter.motor.value", "parameter.feed.value"] {
            let field = app.textFields[identifier]
            XCTAssertTrue(field.exists, "缺少参数输入框 \(identifier)")
            XCTAssertEqual(field.frame.midX, grind.frame.midX, accuracy: 1, "\(identifier) 必须与研磨度输入框同列居中")
            XCTAssertEqual(field.frame.width, 82, accuracy: 1)
        }
    }

    @MainActor
    func test_configParameters_doNotShowCountdown() {
        let app = launchApp()
        app.buttons.containing(.staticText, identifier: "拿铁").firstMatch.tap()
        app.staticTexts["拿铁标准"].tap()

        XCTAssertTrue(app.textFields["parameter.grind.value"].waitForExistence(timeout: 3))
        XCTAssertFalse(app.textFields["countdown.value"].exists)
    }

    @MainActor
    func test_newProfileParameters_saveWithoutCountdown() {
        let app = launchApp()
        app.buttons["新建饮品"].tap()
        let drinkName = app.textFields.firstMatch
        drinkName.tap()
        drinkName.typeText("周末手冲")
        app.buttons["保存饮品"].tap()
        app.buttons["新建研磨配置"].tap()
        let profileName = app.textFields.firstMatch
        profileName.tap()
        profileName.typeText("手冲标准")
        app.buttons["继续"].tap()

        XCTAssertTrue(app.textFields["parameter.grind.value"].waitForExistence(timeout: 3))
        XCTAssertFalse(app.textFields["countdown.value"].exists)
        app.buttons["保存研磨配置"].tap()

        XCTAssertTrue(app.staticTexts["手冲标准"].waitForExistence(timeout: 3))
    }

    @MainActor
    func test_sessionElapsed_countsUpFromRealGrindingWithoutEnding() {
        let app = launchApp()
        app.buttons["nav.settings"].tap()
        app.buttons["重试"].tap()
        XCTAssertTrue(app.staticTexts["已连接"].firstMatch.waitForExistence(timeout: 5))
        app.buttons["nav.drinks"].tap()
        app.buttons.containing(.staticText, identifier: "拿铁").firstMatch.tap()
        app.staticTexts["拿铁标准"].tap()
        app.buttons["发送到磨豆机"].tap()
        let handle = app.descendants(matching: .any)["slide.start.handle"]
        XCTAssertTrue(handle.waitForExistence(timeout: 5))
        let track = app.descendants(matching: .any)["slide.start.track"]
        handle.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5))
            .press(forDuration: 0.1, thenDragTo: track.coordinate(withNormalizedOffset: CGVector(dx: 0.98, dy: 0.5)))
        XCTAssertTrue(app.staticTexts["研磨中"].waitForExistence(timeout: 5))
        let elapsed = app.descendants(matching: .any)["session.elapsed.value"]
        XCTAssertTrue(elapsed.waitForExistence(timeout: 2))
        let reachedTwoSeconds = XCTNSPredicateExpectation(
            predicate: NSPredicate(format: "label MATCHES %@", "^[2-9][0-9]*$"), object: elapsed
        )
        wait(for: [reachedTwoSeconds], timeout: 4)

        XCTAssertTrue(app.staticTexts["研磨中"].exists)
        XCTAssertFalse(app.descendants(matching: .any)["session.countdown.value"].exists)
        XCTAssertFalse(app.staticTexts["补录本次研磨"].exists)
        XCTAssertFalse(app.staticTexts["记录详情"].exists)
        capture("session-elapsed")
    }

    @MainActor
    func test_sessionContent_topAlignsWithOtherPages() {
        let app = launchApp()
        openReadyForStart(in: app)
        let readyTitleTop = app.staticTexts["磨豆机准备"].frame.minY
        let startHandle = app.descendants(matching: .any)["slide.start.handle"]
        let startTrack = app.descendants(matching: .any)["slide.start.track"]
        startHandle.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).press(
            forDuration: 0.1,
            thenDragTo: startTrack.coordinate(withNormalizedOffset: CGVector(dx: 0.98, dy: 0.5))
        )
        let sessionTitle = app.staticTexts["研磨中"]
        XCTAssertTrue(sessionTitle.waitForExistence(timeout: 5))

        XCTAssertLessThanOrEqual(
            sessionTitle.frame.minY,
            readyTitleTop + 1,
            "研磨页标题及后续内容应从顶部排列，不能被弹性空间推到页面中段"
        )
        capture("session-top-aligned")
    }

    @MainActor
    func test_recordDetail_doesNotShowLegacyCountdown() {
        let app = launchApp()
        openCompletedDemoRecord(in: app)

        XCTAssertTrue(app.staticTexts["记录详情"].exists)
        XCTAssertFalse(app.descendants(matching: .any)["record.countdown.value"].exists)
    }

    @MainActor
    func test_drinkDetailAndParams_recordActionsOpenGlobalRecords() {
        let app = launchApp()
        app.buttons.containing(.staticText, identifier: "拿铁").firstMatch.tap()

        let drinkRecords = app.buttons["记录"]
        XCTAssertTrue(drinkRecords.waitForExistence(timeout: 3))
        drinkRecords.tap()
        XCTAssertTrue(app.descendants(matching: .any)["screen.records"].waitForExistence(timeout: 3))

        app.buttons["nav.drinks"].tap()
        app.buttons.containing(.staticText, identifier: "拿铁").firstMatch.tap()
        app.staticTexts["拿铁标准"].tap()
        let parameterRecords = app.buttons["记录"]
        XCTAssertTrue(parameterRecords.waitForExistence(timeout: 3))
        parameterRecords.tap()
        XCTAssertTrue(app.descendants(matching: .any)["screen.records"].waitForExistence(timeout: 3))
    }

    @MainActor
    func test_drinkDetail_showsPrototypeProfileIntro() {
        let app = launchApp()
        app.buttons.containing(.staticText, identifier: "拿铁").firstMatch.tap()

        XCTAssertTrue(app.staticTexts["研磨配置"].waitForExistence(timeout: 3))
        XCTAssertTrue(app.staticTexts["一个饮品可以有多份配置，每份配置可关联多款豆子。"].exists)
    }

    @MainActor
    func test_drinkDetail_addProfileAction_usesPrototypeLabel() {
        let app = launchApp()
        app.buttons.containing(.staticText, identifier: "拿铁").firstMatch.tap()

        XCTAssertTrue(app.buttons["新建研磨配置"].waitForExistence(timeout: 3))
        XCTAssertFalse(app.buttons["新建配置"].exists)
    }

    @MainActor
    func test_drinkConfigCard_showsPrototypeFallbackAndDisclosure() {
        let app = launchApp()
        app.buttons.containing(.staticText, identifier: "拿铁").firstMatch.tap()

        XCTAssertTrue(app.staticTexts["未关联豆子"].waitForExistence(timeout: 3))
        XCTAssertTrue(app.descendants(matching: .any)["profile.disclosure"].exists)
    }

    @MainActor
    func test_drinkDetail_emptyProfiles_usePrototypeEmptyState() {
        let app = launchApp()
        app.buttons["新建饮品"].tap()
        let field = app.textFields.firstMatch
        field.tap()
        field.typeText("美式")
        app.buttons["保存饮品"].tap()

        XCTAssertTrue(app.staticTexts["还没有研磨配置"].waitForExistence(timeout: 3))
        XCTAssertTrue(app.staticTexts["从第一份命名配置开始，之后再逐步关联豆子。"].exists)
    }

    @MainActor
    func test_drinkConfigSwipe_editOpensParameters() {
        let app = launchApp()
        app.buttons.containing(.staticText, identifier: "拿铁").firstMatch.tap()
        app.cells.containing(.staticText, identifier: "拿铁标准").firstMatch.swipeLeft()

        app.buttons["编辑"].tap()

        XCTAssertTrue(app.staticTexts["研磨参数"].waitForExistence(timeout: 3))
    }

    @MainActor
    func test_drinkConfigCard_showsRawNativeValuesWithoutPhysicalUnits() {
        let app = launchApp()
        app.buttons.containing(.staticText, identifier: "拿铁").firstMatch.tap()
        capture("config-card-native-values")

        XCTAssertTrue(app.staticTexts["830 · 1200 · 88"].waitForExistence(timeout: 3))
        XCTAssertFalse(app.staticTexts["830 · 1200 RPM · 88"].exists)
    }

    @MainActor
    func test_slideStart_accessibilityEquivalent_startsGrinding() {
        let app = XCUIApplication()
        app.launchArguments = ["-ui-testing-in-memory", "-ui-testing-accessibility"]
        app.launch()
        app.buttons["nav.settings"].tap()
        app.buttons["重试"].tap()
        XCTAssertTrue(app.staticTexts["已连接"].firstMatch.waitForExistence(timeout: 5))
        app.buttons["nav.drinks"].tap()
        app.buttons.containing(.staticText, identifier: "拿铁").firstMatch.tap()
        app.staticTexts["拿铁标准"].tap()
        app.buttons["发送到磨豆机"].tap()
        let accessibleStart = app.buttons["slide.start.accessible"]
        XCTAssertTrue(accessibleStart.waitForExistence(timeout: 5))

        accessibleStart.tap()

        XCTAssertTrue(app.staticTexts["研磨中"].waitForExistence(timeout: 5))
    }

    @MainActor
    func test_startSliderHandle_isOneThirdOfTrackWidth() {
        let app = launchApp()
        openReadyForStart(in: app)
        let handle = app.descendants(matching: .any)["slide.start.handle"]
        let track = app.descendants(matching: .any)["slide.start.track"]
        XCTAssertTrue(handle.waitForExistence(timeout: 3))

        XCTAssertEqual(handle.frame.width, track.frame.width / 3, accuracy: 1)
    }

    @MainActor
    func test_slideStart_normalTap_doesNotStart() {
        let app = launchApp()
        openReadyForStart(in: app)
        let handle = app.buttons["slide.start.handle"]
        XCTAssertTrue(handle.waitForExistence(timeout: 3))

        handle.tap()

        XCTAssertFalse(app.staticTexts["研磨中"].waitForExistence(timeout: 1))
        XCTAssertTrue(app.staticTexts["第 1 段已准备好"].exists)
    }

    @MainActor
    func test_slideStop_requiresDragAndStopsWithoutConfirmation() {
        let app = launchApp()
        openReadyForStart(in: app)
        let startHandle = app.descendants(matching: .any)["slide.start.handle"]
        let startTrack = app.descendants(matching: .any)["slide.start.track"]
        startHandle.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).press(
            forDuration: 0.1,
            thenDragTo: startTrack.coordinate(withNormalizedOffset: CGVector(dx: 0.98, dy: 0.5))
        )
        XCTAssertTrue(app.staticTexts["研磨中"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.staticTexts["停止命令需要保持蓝牙连接；断线时请在磨豆机上停止。"].exists)
        let stopHandle = app.descendants(matching: .any)["slide.stop.handle"]
        let stopTrack = app.descendants(matching: .any)["slide.stop.track"]
        XCTAssertTrue(stopHandle.waitForExistence(timeout: 3))
        XCTAssertEqual(stopHandle.frame.width, stopTrack.frame.width / 3, accuracy: 1)

        stopHandle.tap()
        XCTAssertTrue(app.staticTexts["研磨中"].exists)
        stopHandle.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).press(
            forDuration: 0.1,
            thenDragTo: stopTrack.coordinate(withNormalizedOffset: CGVector(dx: 0.98, dy: 0.5))
        )

        XCTAssertTrue(app.staticTexts["补录本次研磨"].waitForExistence(timeout: 5))
        XCTAssertFalse(app.descendants(matching: .any)["prototype.confirmation"].exists)
    }

    @MainActor
    func test_slideStop_accessibilityEquivalent_stopsGrinding() {
        let app = XCUIApplication()
        app.launchArguments = ["-ui-testing-in-memory", "-ui-testing-accessibility"]
        app.launch()
        openReadyForStart(in: app)
        app.buttons["slide.start.accessible"].tap()
        XCTAssertTrue(app.staticTexts["研磨中"].waitForExistence(timeout: 5))
        let accessibleStop = app.buttons["slide.stop.accessible"]
        XCTAssertTrue(accessibleStop.waitForExistence(timeout: 3))

        accessibleStop.tap()

        XCTAssertTrue(app.staticTexts["补录本次研磨"].waitForExistence(timeout: 5))
        XCTAssertFalse(app.descendants(matching: .any)["prototype.confirmation"].exists)
    }

    @MainActor
    func test_stopWriteFailure_showsStopErrorAndKeepsSessionScreen() {
        let app = XCUIApplication()
        app.launchArguments = ["-ui-testing-in-memory", "-ui-testing-accessibility", "-ui-testing-stop-failure"]
        app.launch()
        openReadyForStart(in: app)
        app.buttons["slide.start.accessible"].tap()
        XCTAssertTrue(app.staticTexts["研磨中"].waitForExistence(timeout: 5))

        app.buttons["slide.stop.accessible"].tap()

        XCTAssertTrue(
            app.staticTexts["停止失败，请检查设备状态后重试。"].waitForExistence(timeout: 5),
            "停止失败必须给出可见反馈，不得静默吞掉异常"
        )
        XCTAssertTrue(app.descendants(matching: .any)["session.stop.error"].exists)
        XCTAssertTrue(
            app.descendants(matching: .any)["session.elapsed.value"].exists,
            "停止失败必须保留会话全屏"
        )
    }

    @MainActor
    func test_readyScreen_connectFailure_showsRetryConnectionWithGuidance() {
        let app = launchApp(additionalArguments: ["-ui-testing-send-connect-fail"])
        app.buttons["nav.drinks"].tap()
        app.buttons.containing(.staticText, identifier: "拿铁").firstMatch.tap()
        app.staticTexts["拿铁标准"].tap()
        app.buttons["发送到磨豆机"].tap()

        XCTAssertTrue(
            app.staticTexts["连接磨豆机失败，请重试"].waitForExistence(timeout: 10),
            "建连失败不得再把用户指去设置页"
        )
        let retry = app.buttons["ready.retry"]
        XCTAssertTrue(retry.waitForExistence(timeout: 5))
        XCTAssertEqual(retry.label, "重试连接", "建连失败的恢复入口应叫重试连接；动作与重新同步相同（自动按需建连）")
    }

    @MainActor
    func test_sessionUnconfirmed_keepsFullScreenWithReadOnlyRecheck() {
        let app = XCUIApplication()
        app.launchArguments = [
            "-ui-testing-in-memory", "-ui-testing-accessibility",
            "-ui-testing-disconnect-during-session", "-ui-testing-demo-reconnect-fail"
        ]
        app.launch()
        openReadyForStart(in: app)
        app.buttons["slide.start.accessible"].tap()
        XCTAssertTrue(app.staticTexts["研磨中"].waitForExistence(timeout: 5))

        XCTAssertTrue(
            app.staticTexts["会话状态确认失败。"].waitForExistence(timeout: 8),
            "连续三次无法确认会话状态时必须显示确认失败"
        )
        XCTAssertTrue(app.descendants(matching: .any)["session.recheck"].exists)
        XCTAssertTrue(
            app.descendants(matching: .any)["session.elapsed.value"].exists,
            "确认失败不得退出会话全屏，也不得当成研磨完成"
        )
    }

    @MainActor
    func test_readyScreen_matchesPrototypeDeviceCardAndSlide() {
        let app = launchApp()
        openReadyForStart(in: app)

        XCTAssertTrue(app.staticTexts["磨豆机准备"].exists)
        XCTAssertTrue(app.staticTexts["参数已发送 · 拿铁"].exists)
        XCTAssertTrue(app.staticTexts["设备已就绪"].exists)
        XCTAssertTrue(app.staticTexts["研磨参数已装填"].exists)
        XCTAssertTrue(app.staticTexts["磨豆机连接正常"].exists)
        XCTAssertTrue(app.staticTexts["向右滑动开始研磨"].exists)
    }

    @MainActor
    func test_readyScreen_parameterLabelsAppearAboveValues() {
        let app = launchApp()
        openReadyForStart(in: app)

        let label = app.staticTexts["研磨度"].firstMatch
        let value = app.staticTexts["830"].firstMatch
        XCTAssertTrue(label.exists && value.exists)
        XCTAssertLessThan(label.frame.maxY, value.frame.minY)
    }

    @MainActor
    func test_completedSession_doesNotLeaveStaleReadyPage() {
        let app = XCUIApplication()
        app.launchArguments = ["-ui-testing-in-memory", "-ui-testing-accessibility"]
        app.launch()
        openReadyForStart(in: app)
        app.buttons["slide.start.accessible"].tap()
        XCTAssertTrue(app.staticTexts["研磨中"].waitForExistence(timeout: 5))
        app.buttons["slide.stop.accessible"].tap()
        XCTAssertTrue(app.staticTexts["补录本次研磨"].waitForExistence(timeout: 5))
        app.buttons["跳过"].tap()
        XCTAssertTrue(app.buttons["跳过"].waitForNonExistence(timeout: 3), "等待补录弹层完全关闭")
        XCTAssertTrue(app.staticTexts["记录详情"].waitForExistence(timeout: 3))
        app.buttons["prototype.back"].tap()
        app.buttons["nav.drinks"].tap()

        XCTAssertFalse(app.staticTexts["第 1 段已准备好"].exists, "完成会话后不能残留旧准备页")
        XCTAssertFalse(app.descendants(matching: .any)["slide.start.handle"].exists)
        XCTAssertTrue(
            app.staticTexts["研磨参数"].exists
                || app.staticTexts["研磨配置"].exists
                || app.staticTexts["想喝哪一杯？"].exists
        )
    }

    @MainActor
    func test_readyBack_returnsToProfileList() {
        let app = launchApp()
        openReadyForStart(in: app)

        app.buttons["prototype.back"].tap()

        XCTAssertTrue(app.staticTexts["研磨配置"].waitForExistence(timeout: 3), "准备页返回必须按原型回到配置列表")
        XCTAssertFalse(app.staticTexts["研磨参数"].exists, "准备页返回不能停在参数页")
    }

    @MainActor
    func test_readyScreen_showsReadyHeadingAndSlideCaption() {
        let app = launchApp()
        app.buttons["nav.settings"].tap()
        app.buttons["重试"].tap()
        XCTAssertTrue(app.staticTexts["已连接"].firstMatch.waitForExistence(timeout: 5))
        app.buttons["nav.drinks"].tap()
        app.buttons.containing(.staticText, identifier: "拿铁").firstMatch.tap()
        app.staticTexts["拿铁标准"].tap()
        app.buttons["发送到磨豆机"].tap()
        capture("ready-heading")

        XCTAssertTrue(app.staticTexts["第 1 段已准备好"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.staticTexts["请确认已经倒豆，然后滑动开始研磨。"].exists)
        XCTAssertTrue(app.staticTexts["设备回空闲后，主动滑动才会开始磨豆"].exists)
    }

    @MainActor
    func test_settingsInlineRetry_disconnectsAndReturnsToRetry() {
        let app = launchApp()
        app.buttons["nav.settings"].tap()

        let retry = app.buttons["重试"]
        XCTAssertTrue(retry.waitForExistence(timeout: 3))
        XCTAssertFalse(app.buttons["连接"].exists, "不再保留顶部连接大卡")
        retry.tap()
        let disconnect = app.buttons["断开"]
        XCTAssertTrue(disconnect.waitForExistence(timeout: 5))
        capture("settings-inline-connected")
        disconnect.tap()

        XCTAssertTrue(app.buttons["重试"].waitForExistence(timeout: 3))
        XCTAssertFalse(app.buttons["断开"].exists)
        capture("settings-inline-retry")
    }

    @MainActor
    func test_settingsPairingEntry_movesScanningIntoSheet() {
        let app = launchApp()
        app.buttons["nav.settings"].tap()

        XCTAssertFalse(app.buttons["扫描"].exists, "顶部不再放额外扫描大卡")
        let pair = app.buttons["配对磨豆机"]
        XCTAssertTrue(pair.waitForExistence(timeout: 3))
        pair.tap()

        XCTAssertTrue(app.descendants(matching: .any)["settings.pairing.sheet"].waitForExistence(timeout: 3))
        XCTAssertTrue(app.buttons["扫描"].exists)
        capture("settings-pairing-entry")
    }

    @MainActor
    func test_settingsPairing_tapKeepsSheetOpenShowingConnectingAndBlocksRepeat() {
        let app = launchApp(
            onboarding: true,
            additionalArguments: ["-ui-testing-reconnect-always-fail", "-ui-testing-pairing-slow"]
        )
        openSettingsPairingAfterSkippingOnboarding(in: app)
        let device = app.buttons["settings.pairing.device.CRYSTAL-A12"]
        XCTAssertTrue(device.waitForExistence(timeout: 5))

        device.tap()

        let pairing = app.descendants(matching: .any)["settings.pairing.sheet"]
        XCTAssertTrue(pairing.exists)
        XCTAssertFalse(device.isEnabled)
        XCTAssertEqual(device.value as? String, "连接中…")
    }

    @MainActor
    func test_settingsPairing_failureShowsInlineErrorAndRetrySucceedsThenDismisses() {
        let app = launchApp(
            onboarding: true,
            // 自动重试一次后仍失败才显示内联错误；随后手动重试成功。
            additionalArguments: ["-ui-testing-reconnect-fail-twice", "-ui-testing-pairing-slow"]
        )
        openSettingsPairingAfterSkippingOnboarding(in: app)
        let device = app.buttons["settings.pairing.device.CRYSTAL-A12"]
        XCTAssertTrue(device.waitForExistence(timeout: 5))
        device.tap()
        let pairing = app.descendants(matching: .any)["settings.pairing.sheet"]
        XCTAssertTrue(app.staticTexts["settings.pairing.error"].waitForExistence(timeout: 10))
        XCTAssertTrue(pairing.exists)

        device.tap()

        XCTAssertTrue(pairing.waitForNonExistence(timeout: 5))
        XCTAssertTrue(app.descendants(matching: .any)["profiles.association.offer"].waitForExistence(timeout: 3))
    }

    @MainActor
    func test_settingsDiagnostics_opensLocalShareSheet() {
        let app = launchApp()
        app.buttons["nav.settings"].tap()
        app.swipeUp()

        app.buttons["diagnostics.export"].tap()

        let share = app.buttons["diagnostics.share"]
        XCTAssertTrue(share.waitForExistence(timeout: 3))
        share.tap()
        XCTAssertTrue(app.otherElements["ActivityListView"].waitForExistence(timeout: 5))
    }

    @MainActor
    func test_settingsGrinderGroup_canCollapseAndExpand() {
        let app = XCUIApplication()
        app.launchArguments = ["-ui-testing-in-memory", "-ui-testing-multiple-grinders"]
        app.launch()
        app.buttons["nav.settings"].tap()

        let toggle = app.buttons["settings.grinders.toggle"]
        XCTAssertTrue(toggle.waitForExistence(timeout: 3))
        XCTAssertTrue(app.staticTexts["吧台磨"].exists)
        toggle.tap()
        XCTAssertFalse(app.staticTexts["吧台磨"].exists)
        toggle.tap()
        XCTAssertTrue(app.staticTexts["吧台磨"].waitForExistence(timeout: 2))
    }

    @MainActor
    func test_settingsGrinderSwipe_setsDefaultWithoutDeletingEitherDevice() {
        let app = XCUIApplication()
        app.launchArguments = ["-ui-testing-in-memory", "-ui-testing-multiple-grinders"]
        app.launch()
        app.buttons["nav.settings"].tap()
        let first = app.cells.containing(.staticText, identifier: "吧台磨").firstMatch
        let second = app.cells.containing(.staticText, identifier: "手冲磨").firstMatch
        XCTAssertTrue(first.staticTexts["默认"].exists)
        XCTAssertFalse(second.staticTexts["默认"].exists)

        second.swipeLeft()
        app.buttons["设为默认手冲磨"].tap()

        XCTAssertTrue(second.staticTexts["默认"].waitForExistence(timeout: 3))
        XCTAssertFalse(first.staticTexts["默认"].exists)
        XCTAssertTrue(first.staticTexts["吧台磨"].exists)
        XCTAssertTrue(second.staticTexts["手冲磨"].exists)
    }

    @MainActor
    func test_deletedPairedGrinder_doesNotRemainInDiscoveryList() {
        let app = launchApp(onboarding: true)
        let device = app.buttons["onboarding.device.CRYSTAL-A12"]
        XCTAssertTrue(device.waitForExistence(timeout: 5))
        device.tap()
        app.buttons["onboarding.pair"].tap()
        let offer = app.descendants(matching: .any)["profiles.association.offer"]
        XCTAssertTrue(offer.waitForExistence(timeout: 5))
        offer.buttons["暂不关联"].tap()
        app.buttons["nav.settings"].tap()
        app.cells.containing(.staticText, identifier: "厨房磨豆机").firstMatch.swipeLeft()
        app.buttons["删除厨房磨豆机"].tap()
        let deletion = app.descendants(matching: .any)["grinder.delete.sheet"]
        XCTAssertTrue(deletion.waitForExistence(timeout: 3))
        deletion.buttons["删除磨豆机"].tap()
        XCTAssertTrue(app.staticTexts["厨房磨豆机"].waitForNonExistence(timeout: 3))

        app.buttons["配对磨豆机"].tap()

        let pairing = app.descendants(matching: .any)["settings.pairing.sheet"]
        XCTAssertTrue(pairing.waitForExistence(timeout: 3))
        XCTAssertFalse(pairing.staticTexts["CRYSTAL-A12"].exists)
    }

    @MainActor
    func test_deleteDefaultWithOneRemaining_automaticallyPromotesIt() {
        let app = XCUIApplication()
        app.launchArguments = ["-ui-testing-in-memory", "-ui-testing-multiple-grinders"]
        app.launch()
        app.buttons["nav.settings"].tap()
        app.cells.containing(.staticText, identifier: "吧台磨").firstMatch.swipeLeft()
        app.buttons["删除吧台磨"].tap()
        let sheet = app.descendants(matching: .any)["grinder.delete.sheet"]
        XCTAssertTrue(sheet.waitForExistence(timeout: 3))
        XCTAssertFalse(sheet.buttons["grinder.delete.default.picker"].exists)

        sheet.buttons["删除磨豆机"].tap()

        XCTAssertTrue(sheet.waitForNonExistence(timeout: 3))
        let remaining = app.cells.containing(.staticText, identifier: "手冲磨").firstMatch
        XCTAssertTrue(remaining.staticTexts["默认"].waitForExistence(timeout: 3))
    }

    @MainActor
    func test_deleteDefaultWithMultipleRemaining_requiresSelectionAndAppliesChoice() {
        let app = XCUIApplication()
        app.launchArguments = [
            "-ui-testing-in-memory", "-ui-testing-multiple-grinders", "-ui-testing-three-grinders"
        ]
        app.launch()
        app.buttons["nav.settings"].tap()
        app.cells.containing(.staticText, identifier: "吧台磨").firstMatch.swipeLeft()
        app.buttons["删除吧台磨"].tap()
        let sheet = app.descendants(matching: .any)["grinder.delete.sheet"]
        XCTAssertTrue(sheet.waitForExistence(timeout: 3))
        let confirm = sheet.buttons["删除磨豆机"]
        XCTAssertFalse(confirm.isEnabled)

        sheet.buttons["grinder.delete.default.picker"].tap()
        app.buttons["意式磨"].tap()
        XCTAssertTrue(confirm.isEnabled)
        confirm.tap()

        XCTAssertTrue(sheet.waitForNonExistence(timeout: 3))
        XCTAssertTrue(app.staticTexts["吧台磨"].waitForNonExistence(timeout: 3))
        let replacement = app.cells.containing(.staticText, identifier: "意式磨").firstMatch
        let other = app.cells.containing(.staticText, identifier: "手冲磨").firstMatch
        XCTAssertTrue(replacement.staticTexts["默认"].waitForExistence(timeout: 3))
        XCTAssertFalse(other.staticTexts["默认"].exists)
    }

    @MainActor
    func test_settingsDeleteGrinder_withoutTransferLeavesProfileUnassigned() {
        let app = XCUIApplication()
        app.launchArguments = ["-ui-testing-in-memory", "-ui-testing-multiple-grinders"]
        app.launch()
        app.buttons.containing(.staticText, identifier: "拿铁").firstMatch.tap()
        app.cells.containing(.staticText, identifier: "拿铁标准").firstMatch.swipeLeft()
        app.buttons["编辑"].tap()
        app.buttons["parameter.grinder.picker"].tap()
        app.buttons["手冲磨"].tap()
        app.buttons["parameter.save"].tap()
        app.buttons["prototype.back"].tap()
        app.buttons["prototype.back"].tap()
        app.buttons["nav.settings"].tap()
        app.cells.containing(.staticText, identifier: "手冲磨").firstMatch.swipeLeft()
        app.buttons["删除手冲磨"].tap()
        let sheet = app.descendants(matching: .any)["grinder.delete.sheet"]
        XCTAssertTrue(sheet.waitForExistence(timeout: 3))

        sheet.buttons["删除磨豆机"].tap()

        XCTAssertTrue(sheet.waitForNonExistence(timeout: 3))
        app.buttons["nav.drinks"].tap()
        app.buttons.containing(.staticText, identifier: "拿铁").firstMatch.tap()
        app.staticTexts["拿铁标准"].tap()
        let send = app.buttons["发送到磨豆机"]
        XCTAssertTrue(send.waitForExistence(timeout: 3))
        XCTAssertFalse(send.isEnabled)
        app.swipeUp()
        XCTAssertTrue(app.staticTexts["需先关联磨豆机"].exists)
    }

    @MainActor
    func test_settingsDeleteGrinder_transfersProfilesToSelectedGrinder() {
        let app = XCUIApplication()
        app.launchArguments = ["-ui-testing-in-memory", "-ui-testing-multiple-grinders"]
        app.launch()
        app.buttons.containing(.staticText, identifier: "拿铁").firstMatch.tap()
        app.cells.containing(.staticText, identifier: "拿铁标准").firstMatch.swipeLeft()
        app.buttons["编辑"].tap()
        app.buttons["parameter.grinder.picker"].tap()
        app.buttons["手冲磨"].tap()
        app.buttons["parameter.save"].tap()
        app.buttons["prototype.back"].tap()
        app.buttons["prototype.back"].tap()
        app.buttons["nav.settings"].tap()
        app.cells.containing(.staticText, identifier: "手冲磨").firstMatch.swipeLeft()
        app.buttons["删除手冲磨"].tap()
        let sheet = app.descendants(matching: .any)["grinder.delete.sheet"]
        XCTAssertTrue(sheet.waitForExistence(timeout: 3))

        sheet.buttons["grinder.delete.transfer.picker"].tap()
        app.buttons["吧台磨"].tap()
        sheet.buttons["删除磨豆机"].tap()

        XCTAssertTrue(sheet.waitForNonExistence(timeout: 3))
        XCTAssertTrue(app.staticTexts["手冲磨"].waitForNonExistence(timeout: 3))
        XCTAssertTrue(app.staticTexts["吧台磨"].exists)
        app.buttons["nav.drinks"].tap()
        app.buttons.containing(.staticText, identifier: "拿铁").firstMatch.tap()
        app.cells.containing(.staticText, identifier: "拿铁标准").firstMatch.swipeLeft()
        app.buttons["编辑"].tap()
        let grinder = app.buttons["parameter.grinder.picker"]
        XCTAssertTrue(grinder.waitForExistence(timeout: 3))
        XCTAssertEqual(grinder.value as? String, "吧台磨")
    }

    @MainActor
    func test_settingsDeleteGrinder_confirmRemovesOnlySelectedDevice() {
        let app = XCUIApplication()
        app.launchArguments = ["-ui-testing-in-memory", "-ui-testing-multiple-grinders"]
        app.launch()
        app.buttons["nav.settings"].tap()
        app.cells.containing(.staticText, identifier: "手冲磨").firstMatch.swipeLeft()
        app.buttons["删除手冲磨"].tap()
        let sheet = app.descendants(matching: .any)["grinder.delete.sheet"]
        XCTAssertTrue(sheet.waitForExistence(timeout: 3))

        sheet.buttons["删除磨豆机"].tap()

        XCTAssertTrue(sheet.waitForNonExistence(timeout: 3))
        XCTAssertTrue(app.staticTexts["手冲磨"].waitForNonExistence(timeout: 3))
        XCTAssertTrue(app.staticTexts["吧台磨"].waitForExistence(timeout: 3))
    }

    @MainActor
    func test_settingsDeleteGrinder_cancelKeepsRegistration() {
        let app = XCUIApplication()
        app.launchArguments = ["-ui-testing-in-memory", "-ui-testing-multiple-grinders"]
        app.launch()
        app.buttons["nav.settings"].tap()
        let row = app.cells.containing(.staticText, identifier: "手冲磨").firstMatch
        row.swipeLeft()
        app.buttons["删除手冲磨"].tap()

        let sheet = app.descendants(matching: .any)["grinder.delete.sheet"]
        XCTAssertTrue(sheet.waitForExistence(timeout: 3))
        sheet.buttons["取消"].tap()

        XCTAssertTrue(sheet.waitForNonExistence(timeout: 3))
        XCTAssertTrue(app.staticTexts["手冲磨"].exists)
        XCTAssertTrue(app.staticTexts["吧台磨"].exists)
    }

    @MainActor
    func test_settingsGrinderEdit_renamesWithoutLegacyStepFields() {
        let app = XCUIApplication()
        app.launchArguments = ["-ui-testing-in-memory", "-ui-testing-multiple-grinders"]
        app.launch()
        app.buttons["nav.settings"].tap()
        app.cells.containing(.staticText, identifier: "吧台磨").firstMatch.swipeLeft()
        app.buttons["编辑吧台磨"].tap()

        let name = app.textFields["磨豆机名字"]
        XCTAssertTrue(name.waitForExistence(timeout: 3))
        replaceText(in: name, with: "  新吧台磨  ")
        XCTAssertFalse(app.staticTexts["研磨刻度步进"].exists)
        XCTAssertFalse(app.staticTexts["转速步进"].exists)
        app.buttons["保存磨豆机"].tap()

        XCTAssertTrue(app.staticTexts["新吧台磨"].waitForExistence(timeout: 3))
        XCTAssertFalse(app.staticTexts["吧台磨"].exists)
    }

    @MainActor
    func test_settingsInlineActions_connectAndDisconnectOnlyThatDevice() {
        let app = XCUIApplication()
        app.launchArguments = ["-ui-testing-in-memory", "-ui-testing-multiple-grinders"]
        app.launch()
        app.buttons["nav.settings"].tap()
        let row = app.cells.containing(.staticText, identifier: "吧台磨").firstMatch
        row.buttons["重试"].tap()

        XCTAssertTrue(app.staticTexts["已连接"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.staticTexts["未连接"].exists)
        row.buttons["断开"].tap()
        XCTAssertTrue(app.staticTexts["未连接"].firstMatch.waitForExistence(timeout: 3))
        XCTAssertFalse(app.staticTexts["已连接"].exists)
        XCTAssertTrue(row.buttons["重试"].exists)
    }

    @MainActor
    func test_newProfileWithMultipleGrinders_skipsSelectionAndUsesDefault() {
        let app = XCUIApplication()
        app.launchArguments = ["-ui-testing-in-memory", "-ui-testing-multiple-grinders"]
        app.launch()
        app.buttons.containing(.staticText, identifier: "拿铁").firstMatch.tap()
        app.buttons["新建研磨配置"].tap()
        let name = app.textFields.firstMatch
        name.tap()
        name.typeText("双机配置")
        app.buttons["继续"].tap()

        XCTAssertTrue(app.buttons["保存研磨配置"].waitForExistence(timeout: 3))
        XCTAssertFalse(app.buttons["添加新的磨豆机"].exists)
        XCTAssertFalse(app.buttons["使用这台磨豆机"].exists)
    }

    @MainActor
    func test_structureEditing_changesAndPersistsProfileGrinder() {
        let app = XCUIApplication()
        app.launchArguments = ["-ui-testing-in-memory", "-ui-testing-multiple-grinders"]
        app.launch()
        app.buttons.containing(.staticText, identifier: "拿铁").firstMatch.tap()
        app.cells.containing(.staticText, identifier: "拿铁标准").firstMatch.swipeLeft()
        app.buttons["编辑"].tap()

        let picker = app.buttons["parameter.grinder.picker"]
        XCTAssertTrue(picker.waitForExistence(timeout: 3))
        picker.tap()
        app.buttons["手冲磨"].tap()
        app.buttons["parameter.save"].tap()
        app.buttons["prototype.back"].tap()
        app.cells.containing(.staticText, identifier: "拿铁标准").firstMatch.swipeLeft()
        app.buttons["编辑"].tap()

        XCTAssertTrue(picker.waitForExistence(timeout: 3))
        XCTAssertEqual(picker.value as? String, "手冲磨")
    }

    @MainActor
    func test_unassignedProfile_disablesSendAndExplainsAssociationRequired() {
        let app = XCUIApplication()
        app.launchArguments = ["-ui-testing-in-memory", "-ui-testing-multiple-grinders"]
        app.launch()
        app.buttons["nav.settings"].tap()
        app.buttons["重试"].firstMatch.tap()
        XCTAssertTrue(app.staticTexts["已连接"].firstMatch.waitForExistence(timeout: 5))
        app.buttons["nav.drinks"].tap()
        app.buttons.containing(.staticText, identifier: "拿铁").firstMatch.tap()
        app.staticTexts["拿铁标准"].tap()

        let send = app.buttons["发送到磨豆机"]
        XCTAssertTrue(send.waitForExistence(timeout: 3))
        XCTAssertFalse(send.isEnabled)
        XCTAssertTrue(app.staticTexts["需先关联磨豆机"].exists)
    }

    @MainActor
    func test_sendWhileSynchronizing_immediatelyShowsPreparingPage() {
        let app = XCUIApplication()
        app.launchArguments = ["-ui-testing-in-memory", "-ui-testing-slow-send"]
        app.launch()
        app.buttons["nav.settings"].tap()
        app.buttons["重试"].tap()
        XCTAssertTrue(app.staticTexts["已连接"].firstMatch.waitForExistence(timeout: 5))
        app.buttons["nav.drinks"].tap()
        app.buttons.containing(.staticText, identifier: "拿铁").firstMatch.tap()
        app.staticTexts["拿铁标准"].tap()

        app.buttons["发送到磨豆机"].tap()

        XCTAssertTrue(
            app.staticTexts["正在准备第 1 段"].waitForExistence(timeout: 1),
            "点击发送后必须立即进入准备页的同步状态，不能留在参数页等待"
        )
        XCTAssertFalse(app.textFields["countdown.value"].exists, "同步过程应展示在准备页，而不是参数页")
        XCTAssertFalse(app.staticTexts["第 1 段已准备好"].exists, "校验完成前不得提前显示已就绪")
        XCTAssertFalse(app.descendants(matching: .any)["session.countdown.value"].exists, "发送不得进入研磨倒计时")
    }

    @MainActor
    func test_adjustmentStateReadFailures_showRecheckWithoutStartOrStopWhileGrinding() {
        let app = XCUIApplication()
        app.launchArguments = [
            "-ui-testing-in-memory", "-ui-testing-accessibility",
            "-ui-testing-slow-parameter-adjustment", "-ui-testing-adjustment-state-read-failures"
        ]
        app.launch()
        sendCurrentProfile(in: app)

        // 命令已确认但连续读不到状态结果：只读“重新检查”，不提供四写重发。
        XCTAssertTrue(app.staticTexts["同步失败"].waitForExistence(timeout: 2))
        let recheck = app.buttons["ready.recheck"]
        XCTAssertTrue(recheck.exists)
        XCTAssertTrue(recheck.isEnabled)
        XCTAssertFalse(app.buttons["ready.retry"].exists)
        XCTAssertFalse(app.staticTexts["磨豆中"].exists)
        XCTAssertFalse(app.descendants(matching: .any)["slide.start.track"].exists)
        XCTAssertFalse(app.buttons["slide.start.accessible"].exists)
        XCTAssertFalse(app.descendants(matching: .any)["slide.stop.track"].exists)
        XCTAssertFalse(app.buttons["slide.stop.accessible"].exists)
    }

    @MainActor
    func test_physicalGrindingBeforeFinalVerification_showsOnlyStatusWithoutStartControls() {
        let app = XCUIApplication()
        app.launchArguments = [
            "-ui-testing-in-memory", "-ui-testing-accessibility", "-ui-testing-physical-start-after-send"
        ]
        app.launch()
        app.buttons["nav.settings"].tap()
        app.buttons["重试"].tap()
        XCTAssertTrue(app.staticTexts["已连接"].firstMatch.waitForExistence(timeout: 5))
        app.buttons["nav.drinks"].tap()
        app.buttons.containing(.staticText, identifier: "拿铁").firstMatch.tap()
        app.staticTexts["拿铁标准"].tap()
        app.buttons["发送到磨豆机"].tap()

        XCTAssertTrue(app.staticTexts["磨豆中"].firstMatch.waitForExistence(timeout: 9))
        XCTAssertTrue(app.descendants(matching: .any)["ready.parameters.pending"].exists)
        XCTAssertFalse(app.descendants(matching: .any)["ready.parameters.complete"].exists)
        XCTAssertFalse(app.staticTexts["同步失败"].exists, "物理运行期间只显示真实运行状态")
        XCTAssertFalse(app.descendants(matching: .any)["session.countdown.value"].exists)
        XCTAssertFalse(app.descendants(matching: .any)["slide.start.track"].exists)
        XCTAssertFalse(app.descendants(matching: .any)["slide.start.handle"].exists)
        XCTAssertFalse(app.buttons["slide.start.accessible"].exists)
        XCTAssertFalse(app.buttons["停止研磨"].exists)
        capture("ready-physical-running")
    }

    @MainActor
    func test_physicalCompletionBeforeFinalVerification_requiresManualResyncWithoutQuickCapture() {
        let app = XCUIApplication()
        app.launchArguments = [
            "-ui-testing-in-memory", "-ui-testing-accessibility", "-ui-testing-physical-start-after-send",
            "-ui-testing-physical-auto-finish"
        ]
        app.launch()
        sendCurrentProfile(in: app)
        XCTAssertTrue(app.staticTexts["磨豆中"].firstMatch.waitForExistence(timeout: 9))

        let retry = app.buttons["ready.retry"]
        XCTAssertTrue(retry.waitForExistence(timeout: 6))
        XCTAssertTrue(retry.isEnabled)
        XCTAssertTrue(app.staticTexts["同步失败"].exists)
        XCTAssertFalse(app.staticTexts["第 1 段已准备好"].exists)
        XCTAssertFalse(app.buttons["slide.start.accessible"].isEnabled)
        XCTAssertFalse(app.staticTexts["补录本次研磨"].exists)
        XCTAssertFalse(app.descendants(matching: .any)["session.countdown.value"].exists)

        retry.tap()

        XCTAssertTrue(app.staticTexts["第 1 段已准备好"].waitForExistence(timeout: 6))
        XCTAssertTrue(app.descendants(matching: .any)["ready.parameters.complete"].exists)
        XCTAssertTrue(app.buttons["slide.start.accessible"].isEnabled)
        XCTAssertFalse(app.staticTexts["补录本次研磨"].exists)
    }

    @MainActor
    func test_physicalCompletionBeforeFinalVerificationWithAppControlDisabled_requiresManualResync() {
        let app = XCUIApplication()
        app.launchArguments = [
            "-ui-testing-in-memory", "-ui-testing-physical-start-after-send", "-ui-testing-physical-auto-finish"
        ]
        app.launch()
        app.buttons["nav.settings"].tap()
        let toggle = app.switches["settings.appControl.toggle"]
        XCTAssertTrue(toggle.waitForExistence(timeout: 3))
        toggle.coordinate(withNormalizedOffset: CGVector(dx: 0.9, dy: 0.5)).tap()
        sendCurrentProfile(in: app)
        XCTAssertTrue(app.staticTexts["磨豆中"].firstMatch.waitForExistence(timeout: 9))

        let retry = app.buttons["ready.retry"]
        XCTAssertTrue(retry.waitForExistence(timeout: 6))
        XCTAssertTrue(retry.isEnabled)
        XCTAssertTrue(app.staticTexts["同步失败"].exists)
        XCTAssertFalse(app.staticTexts["请在磨豆机上点击启动"].exists)
        XCTAssertFalse(app.descendants(matching: .any)["slide.start.handle"].exists)
        XCTAssertFalse(app.staticTexts["补录本次研磨"].exists)

        retry.tap()

        XCTAssertTrue(app.staticTexts["请在磨豆机上点击启动"].waitForExistence(timeout: 6))
        XCTAssertTrue(app.descendants(matching: .any)["ready.parameters.complete"].exists)
        XCTAssertFalse(app.descendants(matching: .any)["slide.start.handle"].exists)
        XCTAssertFalse(app.staticTexts["补录本次研磨"].exists)
    }

    @MainActor
    func test_preparationAutoSync_doesNotRepeatAfterReturningToForeground() {
        let app = XCUIApplication()
        app.launchArguments = ["-ui-testing-in-memory", "-ui-testing-slow-send"]
        app.launch()
        openReadyForStart(in: app)

        XCUIDevice.shared.press(.home)
        app.activate()

        XCTAssertTrue(app.staticTexts["第 1 段已准备好"].waitForExistence(timeout: 3))
        XCTAssertFalse(app.descendants(matching: .any)["ready.parameters.pending"].exists)
        XCTAssertTrue(app.buttons["slide.start.handle"].isEnabled)
        XCTAssertFalse(app.descendants(matching: .any)["session.countdown.value"].exists)
    }

    @MainActor
    func test_resendingUnchangedParameters_showsAlreadyInPlaceWithoutStarting() {
        let app = launchApp(additionalArguments: ["-ui-testing-accessibility"])
        openReadyForStart(in: app)
        app.buttons["prototype.back"].tap()
        XCTAssertTrue(app.buttons["profile.disclosure"].waitForExistence(timeout: 3))
        app.buttons["profile.disclosure"].tap()
        let send = app.buttons["发送到磨豆机"]
        XCTAssertTrue(send.waitForExistence(timeout: 3))

        send.tap()

        XCTAssertTrue(app.descendants(matching: .any)["ready.alreadyInPlace"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.buttons["slide.start.accessible"].isEnabled)
        XCTAssertFalse(app.descendants(matching: .any)["session.countdown.value"].exists)
    }

    @MainActor
    func test_delayedFinalServoReadback_becomesReadyWithoutResendError() {
        let app = launchApp(additionalArguments: [
            "-ui-testing-accessibility", "-ui-testing-delayed-final-servo-readback"
        ])

        openReadyForStart(in: app)

        XCTAssertTrue(app.staticTexts["第 1 段已准备好"].exists)
        XCTAssertFalse(app.buttons["ready.retry"].exists)
        XCTAssertFalse(app.staticTexts["同步失败"].exists)
        XCTAssertTrue(app.buttons["slide.start.accessible"].isEnabled)
        XCTAssertFalse(app.descendants(matching: .any)["session.countdown.value"].exists)
    }

    @MainActor
    func test_preparingPage_tracksParameterVerificationBeforeBecomingReady() {
        let app = XCUIApplication()
        app.launchArguments = ["-ui-testing-in-memory", "-ui-testing-slow-send"]
        app.launch()
        app.buttons["nav.settings"].tap()
        app.buttons["重试"].tap()
        XCTAssertTrue(app.staticTexts["已连接"].firstMatch.waitForExistence(timeout: 5))
        app.buttons["nav.drinks"].tap()
        app.buttons.containing(.staticText, identifier: "拿铁").firstMatch.tap()
        app.staticTexts["拿铁标准"].tap()
        app.buttons["发送到磨豆机"].tap()
        XCTAssertTrue(app.staticTexts["正在准备第 1 段"].waitForExistence(timeout: 1))

        XCTAssertTrue(app.descendants(matching: .any)["ready.parameters.pending"].exists)
        XCTAssertFalse(app.descendants(matching: .any)["ready.parameters.complete"].exists)
        XCTAssertTrue(app.descendants(matching: .any)["ready.connection.complete"].exists)

        XCTAssertTrue(app.staticTexts["第 1 段已准备好"].waitForExistence(timeout: 9))
        XCTAssertTrue(app.descendants(matching: .any)["ready.parameters.complete"].exists)
        XCTAssertTrue(app.descendants(matching: .any)["ready.connection.complete"].exists)
        XCTAssertTrue(app.buttons["slide.start.handle"].isEnabled)
        XCTAssertFalse(app.descendants(matching: .any)["session.countdown.value"].exists)
    }

    @MainActor
    func test_parameterAdjustment_waitsForIdleBeforeReadyWithoutCountdown() {
        let app = XCUIApplication()
        app.launchArguments = ["-ui-testing-in-memory", "-ui-testing-slow-parameter-adjustment"]
        app.launch()
        app.buttons["nav.settings"].tap()
        app.buttons["重试"].tap()
        XCTAssertTrue(app.staticTexts["已连接"].firstMatch.waitForExistence(timeout: 5))
        app.buttons["nav.drinks"].tap()
        app.buttons.containing(.staticText, identifier: "拿铁").firstMatch.tap()
        app.staticTexts["拿铁标准"].tap()
        app.buttons["发送到磨豆机"].tap()

        XCTAssertTrue(app.staticTexts["正在调整研磨度"].waitForExistence(timeout: 5))
        XCTAssertFalse(app.staticTexts["磨豆机正在忙"].exists, "BOOT=5 刀盘调整期间绝不能误报磨豆机忙碌")
        XCTAssertTrue(app.descendants(matching: .any)["ready.parameters.pending"].exists)
        XCTAssertFalse(app.descendants(matching: .any)["ready.parameters.complete"].exists)
        XCTAssertFalse(app.buttons["slide.start.handle"].isEnabled)
        XCTAssertFalse(app.descendants(matching: .any)["session.countdown.value"].exists)

        XCTAssertTrue(app.staticTexts["第 1 段已准备好"].waitForExistence(timeout: 7))
        XCTAssertTrue(app.buttons["slide.start.handle"].isEnabled)
        XCTAssertFalse(app.descendants(matching: .any)["session.countdown.value"].exists)
    }

    @MainActor
    func test_recordCard_threeStarRating_showsFiveStarsWithoutNumericRating() {
        let app = launchApp()
        openCompletedDemoRecord(in: app)
        app.scrollViews.firstMatch.swipeUp()
        let thirdStar = app.buttons["record.rating.3"]
        XCTAssertTrue(thirdStar.waitForExistence(timeout: 2))
        thirdStar.tap()
        XCTAssertTrue(app.staticTexts["3.0"].waitForExistence(timeout: 1), "点击后详情页必须先进入三星状态")
        capture("record-detail-three-star-selected")
        app.buttons["保存记录"].tap()

        let card = app.descendants(matching: .any)["record.card"].firstMatch
        XCTAssertTrue(card.waitForExistence(timeout: 3))
        for position in 1...5 {
            XCTAssertTrue(
                card.images["record.card.rating.\(position)"].exists,
                "三星记录必须平铺第 \(position) 颗星，共五颗"
            )
        }
        XCTAssertFalse(card.staticTexts["3"].exists, "列表不再显示单星加数字评分")
        capture("records-five-star-rating")
    }

    @MainActor
    func test_recordCard_showsRawNativeParameterSnapshot() {
        let app = launchApp()
        openCompletedDemoRecord(in: app)

        app.buttons["prototype.back"].tap()

        XCTAssertTrue(app.staticTexts["830"].waitForExistence(timeout: 2))
        XCTAssertTrue(app.staticTexts["· 1200 · 88"].exists)
        XCTAssertFalse(app.staticTexts["· 1,200 · 88"].exists)
    }

    @MainActor
    func test_recordDetail_snapshotLabelsAppearAboveValues() {
        let app = launchApp()
        openCompletedDemoRecord(in: app)

        let label = app.staticTexts["研磨度"].firstMatch
        let value = app.staticTexts["record.grind.value"]

        XCTAssertTrue(label.exists)
        XCTAssertLessThan(label.frame.midY, value.frame.midY)
    }

    @MainActor
    func test_recordDetail_nativeParametersHaveSeparatorsWithoutCountdown() {
        let app = launchApp()
        openCompletedDemoRecord(in: app)

        let feed = app.staticTexts["record.feed.value"]
        XCTAssertTrue(feed.waitForExistence(timeout: 3))
        let separators = app.descendants(matching: .any)
            .matching(identifier: "record.param.separator").allElementsBoundByIndex
        XCTAssertEqual(separators.count, 2, "三个原生参数之间各有一条分隔线")
        XCTAssertFalse(app.descendants(matching: .any)["record.countdown.value"].exists)
        capture("record-detail-native-parameters")
    }

    @MainActor
    func test_recordsList_matchesPrototypeControlsAndCardGeometry() {
        let app = launchApp()
        openCompletedDemoRecord(in: app)
        app.buttons["prototype.back"].tap()

        let all = app.buttons.containing(.staticText, identifier: "全部").firstMatch
        let card = app.descendants(matching: .any)["record.card"].firstMatch
        XCTAssertTrue(all.waitForExistence(timeout: 3))
        XCTAssertTrue(card.waitForExistence(timeout: 3))
        XCTAssertEqual(all.frame.height, 44, accuracy: 1)
        XCTAssertGreaterThanOrEqual(card.frame.height, 133)
        let rowImages = app.images.allElementsBoundByIndex.filter {
            $0.exists && $0.frame.midY >= card.frame.minY && $0.frame.midY <= card.frame.maxY
        }
        XCTAssertEqual(rowImages.count, 1, "记录卡片只能保留卡片内的一个 Chevron，不能再出现系统外置箭头")
        capture("records-prototype-list")
    }

    @MainActor
    func test_recordDetail_backWithoutSave_discardsEdits() throws {
        let app = launchApp()
        openCompletedDemoRecord(in: app)
        app.scrollViews.firstMatch.swipeUp()
        let notes = app.textViews.firstMatch
        XCTAssertTrue(notes.waitForExistence(timeout: 2))
        notes.tap()
        notes.typeText("不保存的备注")
        XCTAssertEqual(notes.value as? String, "不保存的备注")

        app.buttons["prototype.back"].tap()
        app.buttons.containing(.staticText, identifier: "拿铁").firstMatch.tap()

        XCTAssertTrue(app.textViews.firstMatch.waitForExistence(timeout: 2))
        let reopenedValue = try XCTUnwrap(app.textViews.firstMatch.value as? String)
        XCTAssertNotEqual(reopenedValue, "不保存的备注")
    }

    @MainActor
    func test_beanCardLongPress_showsInCardManagementMenu() {
        let app = launchApp()
        createBean(name: "瑰夏", in: app)
        let card = app.buttons.containing(.staticText, identifier: "瑰夏").firstMatch
        XCTAssertTrue(card.waitForExistence(timeout: 3))

        card.press(forDuration: 0.55)

        let menu = app.descendants(matching: .any)["bean.card.actions"]
        XCTAssertTrue(menu.waitForExistence(timeout: 2))
        XCTAssertTrue(menu.buttons["编辑"].exists)
        XCTAssertTrue(menu.buttons["喝完"].exists)
        XCTAssertTrue(menu.buttons["喜欢"].exists)
        XCTAssertTrue(menu.buttons["删除瑰夏"].exists)
        XCTAssertTrue(menu.buttons["取消"].exists)
        capture("beans-card-actions")
    }

    @MainActor
    func test_beanCardFavorite_keepsManagementMenuOpen() {
        let app = launchApp()
        createBean(name: "瑰夏", in: app)
        let card = app.buttons.containing(.staticText, identifier: "瑰夏").firstMatch
        card.press(forDuration: 0.55)
        let menu = app.descendants(matching: .any)["bean.card.actions"]
        XCTAssertTrue(menu.waitForExistence(timeout: 2))

        menu.buttons["喜欢"].tap()

        XCTAssertTrue(menu.exists)
        XCTAssertTrue(menu.buttons["已喜欢"].waitForExistence(timeout: 2))
        menu.buttons["取消"].tap()
        XCTAssertFalse(menu.exists)
    }

    @MainActor
    func test_beanRating_tasteDimensionsDefaultUnselectedAndSelectExactlyOne() {
        let app = launchApp()
        createBean(name: "瑰夏", in: app)
        app.buttons.containing(.staticText, identifier: "瑰夏").firstMatch.tap()
        app.buttons["评分"].tap()

        XCTAssertTrue(app.staticTexts["瑰夏"].waitForExistence(timeout: 3))
        XCTAssertFalse(app.buttons["保存评价"].isEnabled)
        for dimension in ["acidity", "sweetness", "bitterness", "astringency"] {
            for value in 1...5 {
                let button = app.buttons["taste.\(dimension).\(value)"]
                XCTAssertTrue(button.waitForExistence(timeout: 2))
                XCTAssertFalse(button.isSelected)
            }
        }
        app.buttons["taste.acidity.3"].tap()
        XCTAssertTrue(app.buttons["taste.acidity.3"].isSelected)
        XCTAssertFalse(app.buttons["taste.acidity.1"].isSelected)
        app.buttons["bean.overall.4"].tap()
        XCTAssertTrue(app.buttons["保存评价"].isEnabled)
    }

    @MainActor
    func test_beanForm_offersOptionalLocalPhotoInput() {
        let app = launchApp()
        app.buttons["nav.beans"].tap()
        app.buttons["新建豆子"].tap()

        XCTAssertTrue(app.buttons["拍照或上传照片（可选）"].waitForExistence(timeout: 3))
    }

    @MainActor
    func test_beanEditor_showsPrototypeLabelsAndFinishedExplanation() {
        let app = launchApp()
        createBean(name: "瑰夏", in: app)
        app.buttons.containing(.staticText, identifier: "瑰夏").firstMatch.press(forDuration: 0.55)
        let menu = app.descendants(matching: .any)["bean.card.actions"]
        XCTAssertTrue(menu.waitForExistence(timeout: 2))

        menu.buttons["编辑"].tap()

        XCTAssertTrue(app.staticTexts["豆名"].waitForExistence(timeout: 2))
        XCTAssertTrue(app.staticTexts["烘焙商（选填）"].exists)
        XCTAssertTrue(app.staticTexts["开启后，新建研磨配置默认隐藏这款豆子"].exists)
        XCTAssertTrue(app.buttons["保存修改"].exists)
    }

    @MainActor
    func test_beanRating_showsPrototypeTasteExplanations() {
        let app = launchApp()
        createBean(name: "瑰夏", in: app)
        app.buttons.containing(.staticText, identifier: "瑰夏").firstMatch.tap()
        app.buttons["评分"].tap()

        XCTAssertTrue(app.staticTexts["这包豆子的味道怎么样？"].waitForExistence(timeout: 2))
        XCTAssertTrue(app.staticTexts["0 / 5"].exists)
        for note in ["明亮、柔和的酸感", "甜感与回甘", "苦感的明显程度", "口腔中的收敛感"] {
            XCTAssertTrue(app.staticTexts[note].exists)
        }
    }

    @MainActor
    func test_beanForm_showsPrototypeLabelsAndSaveAction() {
        let app = launchApp()
        app.buttons["nav.beans"].tap()
        app.buttons["新建豆子"].tap()

        XCTAssertTrue(app.staticTexts["保存后可在研磨配置中关联，每份配置可关联多款豆子"].waitForExistence(timeout: 2))
        XCTAssertTrue(app.staticTexts["豆名"].exists)
        XCTAssertTrue(app.staticTexts["烘焙商（选填）"].exists)
        XCTAssertTrue(app.buttons["保存豆子"].exists)
    }

    @MainActor
    func test_newBeanSave_returnsToListAndShowsConfirmation() {
        let app = launchApp()
        app.buttons["nav.beans"].tap()
        app.buttons["新建豆子"].tap()
        let field = app.textFields["豆子名称"]
        XCTAssertTrue(field.waitForExistence(timeout: 3))
        field.tap()
        field.typeText("瑰夏")

        app.buttons["保存豆子"].tap()

        XCTAssertTrue(app.staticTexts["豆子已保存"].waitForExistence(timeout: 3))
        capture("bean-save-confirmation")
        XCTAssertTrue(app.descendants(matching: .any)["screen.beans"].waitForExistence(timeout: 3))
        XCTAssertTrue(app.staticTexts["瑰夏"].waitForExistence(timeout: 3))
        XCTAssertFalse(app.buttons["保存豆子"].exists)
    }

    @MainActor
    func test_beanCards_matchPrototypeGeometry() {
        let app = launchApp()
        createBean(name: "瑰夏", in: app)
        createBean(name: "耶加", in: app)
        createBean(name: "肯尼亚", in: app)

        let first = app.buttons.containing(.staticText, identifier: "瑰夏").firstMatch
        let second = app.buttons.containing(.staticText, identifier: "耶加").firstMatch
        let third = app.buttons.containing(.staticText, identifier: "肯尼亚").firstMatch
        let photo = app.descendants(matching: .any)["bean.photo"].firstMatch
        XCTAssertTrue(photo.waitForExistence(timeout: 3))
        XCTAssertEqual(photo.frame.width, first.frame.width, accuracy: 1, "照片区齐边，不留卡片内边距")
        XCTAssertGreaterThan(photo.frame.height, 150, "原型比例基础上适度加高")
        XCTAssertEqual(second.frame.minX - first.frame.maxX, 12, accuracy: 1, "双列横向间距")
        XCTAssertEqual(third.frame.minY - first.frame.maxY, 12, accuracy: 1, "同列纵向间距")
        capture("beans-prototype-cards")
    }

    @MainActor
    func test_beanBagPlaceholder_doesNotShowTopFold() {
        let app = launchApp()
        createBean(name: "瑰夏", in: app)
        let photo = app.descendants(matching: .any)["bean.photo"].firstMatch
        XCTAssertTrue(photo.waitForExistence(timeout: 3))

        XCTAssertFalse(app.descendants(matching: .any)["bean.bag.fold"].exists)
    }

    @MainActor
    func test_beanPhotoInput_offersCameraAndPhotoLibrary() {
        let app = launchApp()
        app.buttons["nav.beans"].tap()
        app.buttons["新建豆子"].tap()
        let input = app.buttons["拍照或上传照片（可选）"]
        XCTAssertTrue(input.waitForExistence(timeout: 3))

        input.tap()

        XCTAssertTrue(app.buttons["拍照"].waitForExistence(timeout: 2))
        XCTAssertTrue(app.buttons["从照片图库选择"].exists)
    }

    @MainActor
    func test_beanCardManagementMenu_closesWhenTappingOutside() {
        let app = launchApp()
        createBean(name: "瑰夏", in: app)
        app.buttons.containing(.staticText, identifier: "瑰夏").firstMatch.press(forDuration: 0.55)
        let menu = app.descendants(matching: .any)["bean.card.actions"]
        XCTAssertTrue(menu.waitForExistence(timeout: 2))

        app.staticTexts["想喝哪种豆子？"].tap()

        XCTAssertTrue(menu.waitForNonExistence(timeout: 2))
    }

    @MainActor
    func test_beanDetail_listsLinkedProfileWithDrinkName() {
        let app = launchApp()
        createBean(name: "瑰夏", in: app)
        app.buttons.containing(.staticText, identifier: "瑰夏").firstMatch.tap()
        app.buttons["关联研磨配置"].tap()
        app.buttons.containing(.staticText, identifier: "拿铁：拿铁标准").firstMatch.tap()

        XCTAssertTrue(app.staticTexts["拿铁标准"].waitForExistence(timeout: 2))
        XCTAssertTrue(app.staticTexts["拿铁"].exists)
        XCTAssertFalse(app.staticTexts["拿铁：拿铁标准"].exists)
    }

    @MainActor
    func test_beanDetail_linkedProfileUsesDrinkStyleCard() {
        let app = launchApp()
        createBean(name: "瑰夏", in: app)
        app.buttons.containing(.staticText, identifier: "瑰夏").firstMatch.tap()
        app.buttons["关联研磨配置"].tap()
        app.buttons.containing(.staticText, identifier: "拿铁：拿铁标准").firstMatch.tap()

        let card = app.buttons.containing(.staticText, identifier: "拿铁标准").firstMatch
        XCTAssertTrue(card.waitForExistence(timeout: 2))
        XCTAssertGreaterThanOrEqual(card.frame.height, 120)
        XCTAssertTrue(app.descendants(matching: .any)["profile.disclosure"].exists)
    }

    @MainActor
    func test_beanDetail_withoutLinks_showsPrototypeEmptyState() {
        let app = launchApp()
        createBean(name: "瑰夏", in: app)

        app.buttons.containing(.staticText, identifier: "瑰夏").firstMatch.tap()

        XCTAssertTrue(app.staticTexts["还没有关联配置"].waitForExistence(timeout: 2))
        XCTAssertTrue(app.staticTexts["从已有研磨配置中选择，不能在这里新建配置。"].exists)
    }

    @MainActor
    func test_beanDetail_emptyProfiles_areCenteredInAvailableList() {
        let app = launchApp()
        createBean(name: "瑰夏", in: app)
        app.buttons.containing(.staticText, identifier: "瑰夏").firstMatch.tap()

        let title = app.staticTexts["还没有关联配置"]
        let list = app.collectionViews.firstMatch
        XCTAssertTrue(title.waitForExistence(timeout: 2))
        XCTAssertTrue(list.waitForExistence(timeout: 2))
        XCTAssertEqual(title.frame.midY, list.frame.midY, accuracy: 80)
    }

    @MainActor
    func test_beanDetail_linkProfileButton_usesDrinkAddActionGeometry() {
        let app = launchApp()
        createBean(name: "瑰夏", in: app)
        app.buttons.containing(.staticText, identifier: "瑰夏").firstMatch.tap()

        let button = app.buttons["关联研磨配置"]
        let label = app.staticTexts["关联研磨配置"]
        XCTAssertTrue(button.waitForExistence(timeout: 2))
        XCTAssertEqual(button.frame.height, 83, accuracy: 1)
        XCTAssertEqual(label.frame.midX, button.frame.midX, accuracy: 1)
    }

    @MainActor
    func test_beanSearch_closeHidesSearchAndClearsQuery() {
        let app = launchApp()
        app.buttons["nav.beans"].tap()
        pullToSearch(in: app)
        capture("beans-search-open")
        let field = app.textFields["搜索豆子或饮品名"]
        XCTAssertTrue(field.waitForExistence(timeout: 3))
        field.tap()
        field.typeText("瑰夏")

        app.buttons["关闭搜索"].tap()

        XCTAssertTrue(field.waitForNonExistence(timeout: 2))
        pullToSearch(in: app)
        XCTAssertTrue(field.waitForExistence(timeout: 3))
        XCTAssertEqual(field.value as? String, "搜索豆子或饮品名")
    }

    @MainActor
    func test_beanProfilePicker_closesAfterSelection() {
        let app = launchApp()
        createBean(name: "瑰夏", in: app)
        app.buttons.containing(.staticText, identifier: "瑰夏").firstMatch.tap()
        app.buttons["关联研磨配置"].tap()

        app.buttons.containing(.staticText, identifier: "拿铁：拿铁标准").firstMatch.tap()

        XCTAssertTrue(app.staticTexts["拿铁标准"].waitForExistence(timeout: 2))
        XCTAssertFalse(app.buttons["完成"].exists)
    }

    @MainActor
    func test_beanDetailLinkedProfile_opensItsParameters() {
        let app = launchApp()
        createBean(name: "瑰夏", in: app)
        app.buttons.containing(.staticText, identifier: "瑰夏").firstMatch.tap()
        app.buttons["关联研磨配置"].tap()
        app.buttons.containing(.staticText, identifier: "拿铁：拿铁标准").firstMatch.tap()

        app.staticTexts["拿铁标准"].tap()

        XCTAssertTrue(app.staticTexts["研磨参数"].waitForExistence(timeout: 2))
    }

    @MainActor
    private func createBean(name: String, in app: XCUIApplication) {
        app.buttons["nav.beans"].tap()
        app.buttons["新建豆子"].tap()
        let field = app.textFields["豆子名称"]
        XCTAssertTrue(field.waitForExistence(timeout: 3))
        field.tap()
        field.typeText(name)
        app.buttons["保存豆子"].tap()
        XCTAssertTrue(app.staticTexts[name].waitForExistence(timeout: 3))
    }

    @MainActor
    private func pullToSearch(in app: XCUIApplication) {
        let scroll = app.scrollViews.firstMatch
        let start = scroll.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.05))
        let end = scroll.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.55))
        start.press(forDuration: 0.05, thenDragTo: end)
    }

    @MainActor
    private func slideStop(in app: XCUIApplication) {
        let handle = app.descendants(matching: .any)["slide.stop.handle"]
        XCTAssertTrue(handle.waitForExistence(timeout: 5))
        let track = app.descendants(matching: .any)["slide.stop.track"]
        handle.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).press(
            forDuration: 0.1,
            thenDragTo: track.coordinate(withNormalizedOffset: CGVector(dx: 0.98, dy: 0.5))
        )
    }

    @MainActor
    private func openCompletedDemoRecord(in app: XCUIApplication) {
        app.buttons["nav.settings"].tap()
        app.buttons["重试"].tap()
        XCTAssertTrue(app.staticTexts["已连接"].firstMatch.waitForExistence(timeout: 5))
        app.buttons["nav.drinks"].tap()
        app.buttons.containing(.staticText, identifier: "拿铁").firstMatch.tap()
        app.staticTexts["拿铁标准"].tap()
        app.buttons["发送到磨豆机"].tap()
        XCTAssertTrue(app.staticTexts["研磨参数已装填"].waitForExistence(timeout: 5))
        let handle = app.descendants(matching: .any)["slide.start.handle"]
        let track = app.descendants(matching: .any)["slide.start.track"]
        handle.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).press(
            forDuration: 0.1,
            thenDragTo: track.coordinate(withNormalizedOffset: CGVector(dx: 0.98, dy: 0.5))
        )
        XCTAssertTrue(app.staticTexts["研磨中"].waitForExistence(timeout: 5))
        slideStop(in: app)
        XCTAssertTrue(app.staticTexts["补录本次研磨"].waitForExistence(timeout: 3))
        let skip = app.buttons["跳过"]
        XCTAssertTrue(skip.waitForExistence(timeout: 3))
        skip.tap()
        XCTAssertTrue(skip.waitForNonExistence(timeout: 3), "等待补录弹层完全关闭")
        XCTAssertTrue(app.staticTexts["记录详情"].waitForExistence(timeout: 3))
    }

    @MainActor
    private func disableRecording(in app: XCUIApplication) {
        app.buttons["nav.settings"].tap()
        let toggle = app.switches["settings.recording.toggle"]
        XCTAssertTrue(toggle.waitForExistence(timeout: 3))
        if (toggle.value as? String) == "1" {
            toggle.coordinate(withNormalizedOffset: CGVector(dx: 0.9, dy: 0.5)).tap()
        }
        let disabled = XCTNSPredicateExpectation(
            predicate: NSPredicate(format: "value == '0'"), object: toggle
        )
        XCTAssertEqual(XCTWaiter.wait(for: [disabled], timeout: 2), .completed)
    }

    @MainActor
    private func createDrink(name: String, in app: XCUIApplication) {
        app.buttons["新建饮品"].tap()
        let field = app.textFields.firstMatch
        XCTAssertTrue(field.waitForExistence(timeout: 3))
        field.tap()
        field.typeText(name)
        app.buttons["保存饮品"].tap()
        XCTAssertTrue(app.buttons["新建研磨配置"].waitForExistence(timeout: 3))
        app.buttons["prototype.back"].tap()
        XCTAssertTrue(app.buttons["新建饮品"].waitForExistence(timeout: 3))
    }

    @MainActor
    private func assertTypeControlsAbsent(in app: XCUIApplication) {
        XCTAssertFalse(app.staticTexts["类型"].exists)
        for type in ["espresso", "pourover", "coldBrew", "other"] {
            XCTAssertFalse(
                app.buttons["drink.type.\(type)"].exists,
                "新建/编辑饮品不应出现原型之外的类型控件 \(type)"
            )
        }
    }

    @MainActor
    private func replaceText(in field: XCUIElement, with text: String) {
        field.coordinate(withNormalizedOffset: CGVector(dx: 0.95, dy: 0.5)).tap()
        let current = (field.value as? String) ?? ""
        field.typeText(String(repeating: XCUIKeyboardKey.delete.rawValue, count: current.count))
        field.typeText(text)
    }

    @MainActor
    private func sendCurrentProfile(in app: XCUIApplication) {
        app.buttons["nav.settings"].tap()
        app.buttons["重试"].tap()
        XCTAssertTrue(app.staticTexts["已连接"].firstMatch.waitForExistence(timeout: 5))
        app.buttons["nav.drinks"].tap()
        app.buttons.containing(.staticText, identifier: "拿铁").firstMatch.tap()
        app.staticTexts["拿铁标准"].tap()
        app.buttons["发送到磨豆机"].tap()
    }

    @MainActor
    private func openReadyForStart(in app: XCUIApplication) {
        app.buttons["nav.settings"].tap()
        app.buttons["重试"].tap()
        XCTAssertTrue(app.staticTexts["已连接"].firstMatch.waitForExistence(timeout: 5))
        app.buttons["nav.drinks"].tap()
        app.buttons.containing(.staticText, identifier: "拿铁").firstMatch.tap()
        app.staticTexts["拿铁标准"].tap()
        app.buttons["发送到磨豆机"].tap()
        XCTAssertTrue(app.staticTexts["第 1 段已准备好"].waitForExistence(timeout: 9))
    }

    @MainActor
    private func openSettingsPairingAfterSkippingOnboarding(in app: XCUIApplication) {
        let skip = app.buttons["先逛逛"]
        XCTAssertTrue(skip.waitForExistence(timeout: 5))
        skip.tap()
        app.buttons["nav.settings"].tap()
        app.buttons["配对磨豆机"].tap()
        let scan = app.buttons["扫描"]
        XCTAssertTrue(scan.waitForExistence(timeout: 3))
        scan.tap()
    }

    @MainActor
    private func launchApp(onboarding: Bool = false, additionalArguments: [String] = []) -> XCUIApplication {
        let app = XCUIApplication()
        app.launchArguments = ["-ui-testing-in-memory"] + additionalArguments
        if onboarding { app.launchArguments.append("-ui-testing-onboarding") }
        app.launch()
        return app
    }

    @MainActor
    private func capture(_ name: String) {
        let screenshot = XCUIScreen.main.screenshot()
        try? screenshot.pngRepresentation.write(to: URL(fileURLWithPath: "/tmp/bochoy-ui-\(name).png"))
        let attachment = XCTAttachment(screenshot: screenshot)
        attachment.name = name
        attachment.lifetime = .keepAlways
        add(attachment)
    }
}

import XCTest

final class DrinkIconUITests: XCTestCase {

    @MainActor
    func test_homeRow_showsAutomaticallyMatchedBundledDrinkImage() {
        let app = launchApp()

        XCTAssertTrue(
            app.descendants(matching: .any)["drink.icon.latte"].waitForExistence(timeout: 5),
            "拿铁首页图标必须使用自动匹配的内置拿铁图片"
        )
        capture("drink-home-icon")
    }

    @MainActor
    func test_drinkDetail_showsAutomaticallyMatchedBundledDrinkImage() {
        let app = launchApp()
        app.buttons.containing(.staticText, identifier: "拿铁").firstMatch.tap()
        XCTAssertTrue(app.staticTexts["研磨配置"].waitForExistence(timeout: 3))

        XCTAssertTrue(
            app.descendants(matching: .any)["drink.icon.latte"].waitForExistence(timeout: 3),
            "饮品详情顶部必须显示同一张饮品图片"
        )
    }

    @MainActor
    func test_newDrinkForm_previewsAutomaticallyMatchedImageBeforeSave() {
        let app = launchApp()
        app.buttons["新建饮品"].tap()
        let name = app.textFields.firstMatch
        XCTAssertTrue(name.waitForExistence(timeout: 3))
        name.tap()
        name.typeText("拿铁")

        XCTAssertTrue(
            app.descendants(matching: .any)["drink.icon.latte"].waitForExistence(timeout: 3),
            "名称草稿匹配后应立即在表单预览内置图片"
        )
    }

    @MainActor
    func test_bundledImagePicker_updatesFormPreviewWithoutCropping() {
        let app = launchApp()
        app.buttons["新建饮品"].tap()
        let change = app.descendants(matching: .any)["drinks.icon.change"]
        XCTAssertTrue(change.waitForExistence(timeout: 3))
        change.tap()
        let mocha = app.descendants(matching: .any)["drink.icon.option.mocha"]
        XCTAssertTrue(mocha.waitForExistence(timeout: 3))
        capture("drink-default-picker")
        mocha.tap()

        XCTAssertTrue(app.descendants(matching: .any)["drink.icon.mocha"].waitForExistence(timeout: 3))
        XCTAssertFalse(app.buttons["drink.crop.confirm"].exists, "内置默认图直接选择，不进入裁剪页")
    }

    @MainActor
    func test_bundledImagePicker_scrollsLastImageClearOfBottomActions() {
        let app = launchApp()
        app.buttons["新建饮品"].tap()
        app.descendants(matching: .any)["drinks.icon.change"].tap()
        let last = app.descendants(matching: .any)["drink.icon.option.bubble-milk-tea"]
        XCTAssertTrue(last.waitForExistence(timeout: 3))

        app.swipeUp()

        let library = app.buttons["drinks.icon.library"]
        XCTAssertTrue(last.isHittable, "滚动后最后一张内置图必须完整可点")
        XCTAssertLessThan(
            last.frame.maxY, library.frame.minY,
            "最后一张内置图及其名称不得被底部相册操作区遮挡"
        )
        last.tap()
        XCTAssertTrue(app.descendants(matching: .any)["drink.icon.bubble-milk-tea"].waitForExistence(timeout: 3))
    }

    @MainActor
    func test_saveDrink_persistsSelectedBundledIcon() {
        let app = launchApp()
        app.buttons["新建饮品"].tap()
        let name = app.textFields.firstMatch
        XCTAssertTrue(name.waitForExistence(timeout: 3))
        name.tap()
        name.typeText("特调")
        let change = app.descendants(matching: .any)["drinks.icon.change"]
        change.tap()
        app.descendants(matching: .any)["drink.icon.option.mocha"].tap()
        app.buttons["保存饮品"].tap()

        XCTAssertTrue(app.buttons["新建研磨配置"].waitForExistence(timeout: 3))
        XCTAssertTrue(
            app.descendants(matching: .any)["drink.icon.mocha"].waitForExistence(timeout: 3),
            "保存饮品后详情必须使用刚才选择的手动默认图"
        )
    }

    @MainActor
    func test_restoreDefault_updatesFormPreviewToNameMatch() {
        let app = launchApp()
        app.buttons["新建饮品"].tap()
        let name = app.textFields.firstMatch
        XCTAssertTrue(name.waitForExistence(timeout: 3))
        name.tap()
        name.typeText("拿铁")
        let change = app.descendants(matching: .any)["drinks.icon.change"]
        change.tap()
        app.descendants(matching: .any)["drink.icon.option.mocha"].tap()
        change.tap()
        let restore = app.buttons["drinks.icon.restore"]
        XCTAssertTrue(restore.waitForExistence(timeout: 3))
        restore.tap()

        XCTAssertTrue(app.descendants(matching: .any)["drink.icon.latte"].waitForExistence(timeout: 3))
        XCTAssertFalse(app.descendants(matching: .any)["drink.icon.mocha"].exists)
    }

    @MainActor
    func test_photoLibrarySelection_requiresSquareCropBeforeDraftPreview() {
        let app = launchApp(extraArguments: ["-ui-testing-photo-library"])
        app.buttons["新建饮品"].tap()
        app.descendants(matching: .any)["drinks.icon.change"].tap()
        let library = app.buttons["drinks.icon.library"]
        XCTAssertTrue(library.waitForExistence(timeout: 3))
        library.tap()
        let confirm = app.buttons["drink.crop.confirm"]
        XCTAssertTrue(confirm.waitForExistence(timeout: 3))
        XCTAssertFalse(app.descendants(matching: .any)["drink.icon.pendingCustom"].exists)
        capture("drink-square-crop")

        confirm.tap()

        XCTAssertTrue(
            app.descendants(matching: .any)["drink.icon.pendingCustom"].waitForExistence(timeout: 3),
            "确认方形裁剪后才更新饮品表单草稿"
        )
    }

    @MainActor
    func test_saveDrink_persistsCroppedCustomIcon() {
        let app = launchApp(extraArguments: ["-ui-testing-photo-library"])
        app.buttons["新建饮品"].tap()
        let name = app.textFields.firstMatch
        XCTAssertTrue(name.waitForExistence(timeout: 3))
        name.tap()
        name.typeText("自定义特调")
        app.descendants(matching: .any)["drinks.icon.change"].tap()
        app.buttons["drinks.icon.library"].tap()
        app.buttons["drink.crop.confirm"].tap()
        app.buttons["保存饮品"].tap()

        XCTAssertTrue(app.buttons["新建研磨配置"].waitForExistence(timeout: 3))
        XCTAssertTrue(
            app.descendants(matching: .any)["drink.icon.custom"].waitForExistence(timeout: 3),
            "保存后详情必须读取本地自定义图片"
        )
    }

    @MainActor
    func test_editSavedCustomIcon_previewsPersistedPhotoBeforeAnyChanges() {
        let app = launchApp(extraArguments: ["-ui-testing-photo-library"])
        app.buttons["新建饮品"].tap()
        let name = app.textFields.firstMatch
        name.tap()
        name.typeText("自定义特调")
        app.descendants(matching: .any)["drinks.icon.change"].tap()
        app.buttons["drinks.icon.library"].tap()
        app.buttons["drink.crop.confirm"].tap()
        app.buttons["保存饮品"].tap()
        XCTAssertTrue(app.buttons["新建研磨配置"].waitForExistence(timeout: 3))
        app.buttons["prototype.back"].tap()

        let row = app.buttons.containing(.staticText, identifier: "自定义特调").firstMatch
        XCTAssertTrue(row.waitForExistence(timeout: 3))
        row.swipeLeft()
        let edit = app.buttons.matching(identifier: "编辑").allElementsBoundByIndex
            .first(where: { $0.isHittable })
        guard let edit else {
            return XCTFail("左滑后必须只有一个可点击的编辑操作")
        }
        edit.tap()

        XCTAssertTrue(
            app.descendants(matching: .any)["drink.icon.custom"].waitForExistence(timeout: 3),
            "编辑已有自定义图片时必须从本地文件恢复原图预览"
        )
    }

    @MainActor
    func test_cancelEdit_discardsNameAndIconDraftTogether() {
        let app = launchApp()
        let row = app.buttons.containing(.staticText, identifier: "拿铁").firstMatch
        XCTAssertTrue(row.waitForExistence(timeout: 3))
        row.swipeLeft()
        app.buttons["编辑"].tap()
        let name = app.textFields.firstMatch
        XCTAssertTrue(name.waitForExistence(timeout: 3))
        name.tap()
        name.typeText("草稿")
        app.descendants(matching: .any)["drinks.icon.change"].tap()
        app.descendants(matching: .any)["drink.icon.option.mocha"].tap()

        app.buttons["prototype.back"].tap()

        XCTAssertTrue(row.waitForExistence(timeout: 3), "取消编辑必须保留原饮品，不保存名称或图片草稿")
        XCTAssertFalse(app.buttons.containing(.staticText, identifier: "拿铁草稿").firstMatch.exists)
        XCTAssertTrue(app.descendants(matching: .any)["drink.icon.latte"].exists)
        XCTAssertFalse(app.descendants(matching: .any)["drink.icon.mocha"].exists)
    }

    @MainActor
    func test_cameraSelection_usesSameSquareCropFlow() {
        let app = launchApp(extraArguments: ["-ui-testing-camera"])
        app.buttons["新建饮品"].tap()
        app.descendants(matching: .any)["drinks.icon.change"].tap()
        let camera = app.buttons["drinks.icon.camera"]
        XCTAssertTrue(camera.waitForExistence(timeout: 3))
        camera.tap()
        let confirm = app.buttons["drink.crop.confirm"]
        XCTAssertTrue(confirm.waitForExistence(timeout: 3))
        confirm.tap()

        XCTAssertTrue(app.descendants(matching: .any)["drink.icon.pendingCustom"].waitForExistence(timeout: 3))
    }

    @MainActor
    func test_englishDrinkImagePicker_usesLocalizedLabels() {
        let app = launchApp(extraArguments: ["-AppleLanguages", "(en)", "-AppleLocale", "en_US"])
        app.buttons["New Drink"].tap()
        app.descendants(matching: .any)["drinks.icon.change"].tap()

        XCTAssertTrue(app.staticTexts["Choose Drink Image"].waitForExistence(timeout: 3))
        XCTAssertTrue(app.buttons["Photo Library"].exists)
        XCTAssertTrue(app.buttons["Take Photo"].exists)
        XCTAssertTrue(app.buttons["Restore Default"].exists)
        XCTAssertTrue(app.staticTexts["Mocha"].exists)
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

    @MainActor
    private func launchApp(extraArguments: [String] = []) -> XCUIApplication {
        let app = XCUIApplication()
        app.launchArguments = ["-ui-testing-in-memory"] + extraArguments
        app.launch()
        return app
    }
}

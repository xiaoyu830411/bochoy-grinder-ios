import XCTest
@testable import BochoyGrinder

final class DrinkIconTests: XCTestCase {

    func test_defaultImage_chineseNamesAndExactAliases_matchAllTwelveAssets() {
        let names: [(String, DrinkDefaultImage)] = [
            ("冰美式咖啡", .icedAmericano), ("冰美式", .icedAmericano),
            ("冰拿铁", .icedLatte),
            ("冰柠红茶", .icedLemonTea),
            ("馥芮白", .flatWhite),
            ("焦糖玛奇朵", .caramelMacchiato),
            ("卡布奇诺", .cappuccino),
            ("冷萃咖啡", .coldBrew), ("冷萃", .coldBrew),
            ("摩卡咖啡", .mocha), ("摩卡", .mocha),
            (" 拿铁咖啡 ", .latte), ("拿铁", .latte),
            ("热美式咖啡", .hotAmericano), ("热美式", .hotAmericano),
            ("意式浓缩咖啡", .espresso), ("意式浓缩", .espresso),
            ("珍珠奶茶", .bubbleMilkTea)
        ]

        for (name, expected) in names {
            XCTAssertEqual(DrinkDefaultImage.matching(name: name), expected, "名称：\(name)")
        }
    }

    func test_defaultImage_englishNames_matchAllTwelveAssets() {
        let names: [(String, DrinkDefaultImage)] = [
            ("Iced Americano", .icedAmericano),
            ("Iced Latte", .icedLatte),
            ("Iced Lemon Tea", .icedLemonTea),
            ("Flat White", .flatWhite),
            ("Caramel Macchiato", .caramelMacchiato),
            ("Cappuccino", .cappuccino),
            ("Cold Brew", .coldBrew),
            ("Mocha", .mocha),
            ("Latte", .latte),
            ("Hot Americano", .hotAmericano),
            ("Espresso", .espresso),
            ("Bubble Milk Tea", .bubbleMilkTea)
        ]

        for (name, expected) in names {
            XCTAssertEqual(DrinkDefaultImage.matching(name: name), expected, "名称：\(name)")
        }
    }

    func test_defaultImage_englishNames_ignoreLetterCase() {
        XCTAssertEqual(DrinkDefaultImage.matching(name: "iced latte"), .icedLatte)
        XCTAssertEqual(DrinkDefaultImage.matching(name: "FLAT WHITE"), .flatWhite)
    }

    func test_defaultImage_partialOrDecoratedNames_doNotMatch() {
        XCTAssertNil(DrinkDefaultImage.matching(name: "燕麦拿铁"))
        XCTAssertNil(DrinkDefaultImage.matching(name: "Latte Macchiato"))
        XCTAssertNil(DrinkDefaultImage.matching(name: "冰 美式"))
    }

    func test_allDefaultImages_areBundledAndReadable() {
        for image in DrinkDefaultImage.allCases {
            XCTAssertNotNil(image.resourceImage, "缺少内置图片：\(image.rawValue)")
        }
    }

    func test_drinkWithoutManualIcon_rematchesDefaultAfterRename() {
        let drink = Drink(name: "拿铁", type: .espresso, sortOrder: 0)
        drink.name = "冷萃"

        XCTAssertEqual(drink.icon, .bundled(.coldBrew))
    }

    func test_manuallySelectedBundledIcon_staysFixedAfterRename() {
        let drink = Drink(name: "拿铁", type: .espresso, sortOrder: 0)
        drink.defaultIconRaw = DrinkDefaultImage.espresso.rawValue
        drink.name = "冷萃"

        XCTAssertEqual(drink.icon, .bundled(.espresso))
    }

    func test_customIcon_takesPriorityAndStaysFixedAfterRename() {
        let drink = Drink(name: "拿铁", type: .espresso, sortOrder: 0)
        drink.customIconPath = "custom.jpg"
        drink.name = "冷萃"

        XCTAssertEqual(drink.icon, .custom("custom.jpg"))
    }

    func test_customIconStore_loadsSavedLocalImage() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let source = UIGraphicsImageRenderer(size: CGSize(width: 32, height: 32)).image { context in
            UIColor.orange.setFill()
            context.fill(CGRect(x: 0, y: 0, width: 32, height: 32))
        }
        let data = try XCTUnwrap(source.pngData())
        let path = try XCTUnwrap(DrinkPhotoStore.save(data: data, drinkID: UUID(), in: directory))

        XCTAssertNotNil(DrinkPhotoStore.image(named: path, directory: directory))
    }

    func test_customIconStore_uiTestingDirectoryIsOutsideApplicationSupport() {
        let applicationSupport = URL(fileURLWithPath: "/user/Application Support")
        let temporary = URL(fileURLWithPath: "/tmp")

        let directory = DrinkPhotoStore.directory(
            isUITesting: true,
            processIdentifier: 42,
            applicationSupport: applicationSupport,
            temporaryDirectory: temporary
        )

        XCTAssertTrue(directory.path.hasPrefix("/tmp/"))
        XCTAssertFalse(directory.path.hasPrefix(applicationSupport.path))
    }
}

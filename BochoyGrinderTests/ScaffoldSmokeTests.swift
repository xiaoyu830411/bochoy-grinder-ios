import XCTest
@testable import BochoyGrinder

/// M0 工程连通性冒烟测试：验证 App target 可编译、可实例化根视图。
/// 真实单元测试从 M1 的业务模型开始（TDD 红绿规则）。
final class ScaffoldSmokeTests: XCTestCase {

    @MainActor
    func test_rootTabView_instantiates() {
        _ = RootTabView(model: AppModel())
    }

    func test_everyLiteralTextKeyUsedByViews_existsInLocalizationCatalog() throws {
        let root = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent().deletingLastPathComponent()
        let catalog = try Data(contentsOf: root.appendingPathComponent("BochoyGrinder/Localizable.xcstrings"))
        let object = try XCTUnwrap(JSONSerialization.jsonObject(with: catalog) as? [String: Any])
        let strings = try XCTUnwrap(object["strings"] as? [String: Any])
        let patterns = [
            #"(?:Text|Button|Label|ProgressView|Toggle|TextField|SecureField|SoftBadge|LargeTitle|PrototypeTopBar)\(\s*"([a-z][A-Za-z0-9]*(?:\.[A-Za-z0-9]+)+)""#,
            #"(?:title|titleKey|subtitle|message|confirmation|cancel):\s*"([a-z][A-Za-z0-9]*(?:\.[A-Za-z0-9]+)+)""#,
            // Text(条件 ? "key.a" : "key.b") 三元分支（限 Text 行，排除 accessibilityIdentifier 的跨行三元）。
            #"\bText\([^\n]*?\?\s*"([a-z][A-Za-z0-9]*(?:\.[A-Za-z0-9]+)+)""#,
            #"\bText\([^\n]*?:\s*"([a-z][A-Za-z0-9]*(?:\.[A-Za-z0-9]+)+)""#,
            // 计算属性返回的 LocalizedStringKey（如 ReadyView.preparationHint）。
            #"return "([a-z][A-Za-z0-9]*(?:\.[A-Za-z0-9]+)+)""#
        ].compactMap { try? NSRegularExpression(pattern: $0) }
        var missing: Set<String> = []
        let sourceRoot = root.appendingPathComponent("BochoyGrinder")
        let files = try XCTUnwrap(FileManager.default.enumerator(at: sourceRoot, includingPropertiesForKeys: nil))
        for case let file as URL in files where file.pathExtension == "swift" {
            let source = try String(contentsOf: file, encoding: .utf8)
            let range = NSRange(source.startIndex..., in: source)
            for regex in patterns {
                for match in regex.matches(in: source, range: range) {
                    guard let keyRange = Range(match.range(at: 1), in: source) else { continue }
                    let key = String(source[keyRange])
                    if strings[key] == nil { missing.insert(key) }
                }
            }
        }
        XCTAssertEqual(missing, [])
    }

    func test_imperativeLocalization_usesSelectedLanguageEverywhere() throws {
        let root = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent().deletingLastPathComponent()
        let sourceRoot = root.appendingPathComponent("BochoyGrinder")
        let files = try XCTUnwrap(FileManager.default.enumerator(at: sourceRoot, includingPropertiesForKeys: nil))
        var offendingFiles: Set<String> = []
        for case let file as URL in files where file.pathExtension == "swift" {
            let source = try String(contentsOf: file, encoding: .utf8)
            if source.contains("String(localized:") {
                offendingFiles.insert(file.lastPathComponent)
            }
        }

        XCTAssertEqual(offendingFiles, [], "命令式文案必须显式使用当前 App 语言")
    }

    func test_parameterRows_useMonospacedDigitsForStableAlignment() throws {
        let root = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent().deletingLastPathComponent()
        let source = try String(
            contentsOf: root.appendingPathComponent("BochoyGrinder/UI/ConfigParamsView.swift"),
            encoding: .utf8
        )
        let monospacedCount = source.components(separatedBy: ".monospacedDigit()").count - 1

        XCTAssertEqual(monospacedCount, 1, "复用的原生参数输入必须使用等宽数字")
    }

    func test_stopSlideAction_usesDangerTint() throws {
        let root = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent().deletingLastPathComponent()
        let source = try String(
            contentsOf: root.appendingPathComponent("BochoyGrinder/UI/SessionView.swift"),
            encoding: .utf8
        )

        XCTAssertTrue(source.contains("SlideActionControl"))
        XCTAssertTrue(source.contains("tint: Theme.danger"))
    }

    func test_recordDetail_doesNotRenderLegacyCountdown() throws {
        let root = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent().deletingLastPathComponent()
        let source = try String(
            contentsOf: root.appendingPathComponent("BochoyGrinder/UI/RecordDetailView.swift"),
            encoding: .utf8
        )

        XCTAssertFalse(source.contains("record.countdown.value"))
    }

    func test_beanCardActions_useDarkBlurredPrototypeOverlay() throws {
        let root = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent().deletingLastPathComponent()
        let view = try String(
            contentsOf: root.appendingPathComponent("BochoyGrinder/UI/BeansView.swift"), encoding: .utf8
        )
        let theme = try String(
            contentsOf: root.appendingPathComponent("BochoyGrinder/UI/Theme.swift"), encoding: .utf8
        )

        XCTAssertTrue(view.contains(".fill(Theme.beanActionsBg)"), "菜单不得再用近白色 Theme.ink 作背景")
        XCTAssertTrue(view.contains(".fill(.ultraThinMaterial)"), "保留原型卡片菜单的模糊层")
        XCTAssertTrue(theme.contains("static let beanActionsBg = Color.oklch(0.15, 0.022, 255, opacity: 0.96)"))
    }

    func test_appDeclaresBluetoothCentralBackgroundMode() {
        let modes = Bundle.main.object(forInfoDictionaryKey: "UIBackgroundModes") as? [String]
        XCTAssertEqual(modes, ["bluetooth-central"])
    }

    func test_cameraUsageDescription_coversDrinkIcons() {
        let usage = Bundle.main.object(forInfoDictionaryKey: "NSCameraUsageDescription") as? String ?? ""

        XCTAssertTrue(
            usage.contains("drink icons") || usage.contains("饮品图标"),
            "相机权限必须同时说明饮品图标用途"
        )
    }
}

import XCTest
import SwiftData
@testable import BochoyGrinder

@MainActor
final class LanguagePreferenceStoreTests: XCTestCase {

    func test_defaultLanguage_followsSystem() {
        withStore { _, store in
            XCTAssertEqual(store.appLanguage, .system)
        }
    }

    func test_systemLanguage_resolvesToExplicitBundlePreferredLocale() {
        let preferred = Bundle.main.preferredLocalizations.first ?? "en"

        XCTAssertEqual(AppLanguage.system.locale, Locale(identifier: preferred))
    }

    func test_selectedLanguage_persistsAcrossStoreInstances() {
        withStore { defaults, store in
            store.appLanguage = .en

            let nextLaunch = LanguagePreferenceStore(defaults: defaults)

            XCTAssertEqual(nextLaunch.appLanguage, .en)
        }
    }

    func test_uiTestingFactory_resetsLanguageForEachTestLaunch() {
        let standard = UserDefaults.standard
        let previous = standard.string(forKey: "appLanguage.selection")
        defer {
            if let previous {
                standard.set(previous, forKey: "appLanguage.selection")
            } else {
                standard.removeObject(forKey: "appLanguage.selection")
            }
        }
        let arguments = ["-ui-testing-in-memory"]
        let firstLaunch = LanguagePreferenceStore.makeDefault(arguments: arguments)
        firstLaunch.appLanguage = .en

        let secondLaunch = LanguagePreferenceStore.makeDefault(arguments: arguments)

        XCTAssertEqual(secondLaunch.appLanguage, .system)
    }

    func test_appModelLanguage_forwardsToPreferenceStore() throws {
        let suiteName = "LanguagePreferenceStoreTests.AppModel.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suiteName)!
        defer { defaults.removePersistentDomain(forName: suiteName) }
        let preferences = LanguagePreferenceStore(defaults: defaults)
        let container = try ModelContainer(
            for: Drink.self, GrindProfile.self, GrindRecord.self, Bean.self, Grinder.self,
            configurations: ModelConfiguration(isStoredInMemoryOnly: true)
        )
        let model = AppModel(mode: .demo, container: container, languagePreferences: preferences)

        model.appLanguage = .en

        XCTAssertEqual(preferences.appLanguage, .en)
    }

    func test_englishLanguage_usesEnglishLocale() {
        XCTAssertEqual(AppLanguage.en.locale, Locale(identifier: "en"))
    }

    func test_simplifiedChineseLanguage_usesSimplifiedChineseLocale() {
        XCTAssertEqual(AppLanguage.zhHans.locale, Locale(identifier: "zh-Hans"))
    }

    func test_imperativeEnglishString_usesEnglishCatalog() {
        XCTAssertEqual(L10n.string("tab.settings", language: .en), "Settings")
    }

    func test_imperativeChineseString_usesChineseCatalog() {
        XCTAssertEqual(L10n.string("tab.settings", language: .zhHans), "设置")
    }

    func test_imperativeSystemString_usesBundlePreferredLocalization() {
        XCTAssertEqual(
            L10n.string("tab.settings", language: .system),
            Bundle.main.localizedString(forKey: "tab.settings", value: nil, table: nil)
        )
    }

    private func withStore(
        _ body: (UserDefaults, LanguagePreferenceStore) -> Void
    ) {
        let suiteName = "LanguagePreferenceStoreTests.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suiteName)!
        defer { defaults.removePersistentDomain(forName: suiteName) }
        body(defaults, LanguagePreferenceStore(defaults: defaults))
    }
}

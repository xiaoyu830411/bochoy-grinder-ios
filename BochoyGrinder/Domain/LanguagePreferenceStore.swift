import Foundation
import Observation

enum AppLanguage: String, CaseIterable, Sendable {
    case system, en, zhHans

    var locale: Locale? {
        switch self {
        case .system: Locale(identifier: Bundle.main.preferredLocalizations.first ?? "en")
        case .en: Locale(identifier: "en")
        case .zhHans: Locale(identifier: "zh-Hans")
        }
    }
}

enum L10n {
    static func string(_ key: String, language: AppLanguage, bundle: Bundle = .main) -> String {
        let resource = switch language {
        case .system: bundle.preferredLocalizations.first ?? "en"
        case .en: "en"
        case .zhHans: "zh-Hans"
        }
        guard let path = bundle.path(forResource: resource, ofType: "lproj"),
              let languageBundle = Bundle(path: path) else {
            return bundle.localizedString(forKey: key, value: nil, table: nil)
        }
        return languageBundle.localizedString(forKey: key, value: nil, table: nil)
    }
}

@MainActor
@Observable
final class LanguagePreferenceStore {
    private static let appLanguageKey = "appLanguage.selection"
    private let defaults: UserDefaults
    var appLanguage: AppLanguage {
        didSet { defaults.set(appLanguage.rawValue, forKey: Self.appLanguageKey) }
    }

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        appLanguage = defaults.string(forKey: Self.appLanguageKey)
            .flatMap(AppLanguage.init(rawValue:)) ?? .system
    }

    static func makeDefault(arguments: [String] = CommandLine.arguments) -> LanguagePreferenceStore {
        guard arguments.contains("-ui-testing-in-memory") else {
            return LanguagePreferenceStore()
        }
        let suiteName = "LanguagePreferenceStoreUITests"
        let defaults = UserDefaults(suiteName: suiteName)!
        defaults.removePersistentDomain(forName: suiteName)
        return LanguagePreferenceStore(defaults: defaults)
    }
}

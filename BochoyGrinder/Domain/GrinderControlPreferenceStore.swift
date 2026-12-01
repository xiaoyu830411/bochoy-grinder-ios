import Foundation
import Observation

@MainActor
@Observable
final class GrinderControlPreferenceStore {
    private static let appControlDisabledKey = "grinderControl.appControlDisabled"
    private let defaults: UserDefaults
    var isAppControlDisabled: Bool {
        didSet { defaults.set(isAppControlDisabled, forKey: Self.appControlDisabledKey) }
    }

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        isAppControlDisabled = defaults.bool(forKey: Self.appControlDisabledKey)
    }

    static func makeDefault(arguments: [String] = CommandLine.arguments) -> GrinderControlPreferenceStore {
        guard arguments.contains("-ui-testing-in-memory") else {
            return GrinderControlPreferenceStore()
        }
        let suiteName = "GrinderControlPreferenceStoreUITests"
        let defaults = UserDefaults(suiteName: suiteName)!
        defaults.removePersistentDomain(forName: suiteName)
        return GrinderControlPreferenceStore(defaults: defaults)
    }
}

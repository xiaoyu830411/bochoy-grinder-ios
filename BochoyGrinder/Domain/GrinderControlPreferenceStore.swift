import Foundation
import Observation

@MainActor
@Observable
final class GrinderControlPreferenceStore {
    private static let appControlDisabledKey = "grinderControl.appControlDisabled"
    private static let recordingEnabledKey = "grinderControl.recordingEnabled"
    private let defaults: UserDefaults
    var isRecordingEnabled: Bool {
        didSet { defaults.set(isRecordingEnabled, forKey: Self.recordingEnabledKey) }
    }
    var isAppControlDisabled: Bool {
        didSet { defaults.set(isAppControlDisabled, forKey: Self.appControlDisabledKey) }
    }

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        isRecordingEnabled = defaults.object(forKey: Self.recordingEnabledKey) == nil
            ? true
            : defaults.bool(forKey: Self.recordingEnabledKey)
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

import Foundation
import Observation

enum SafetyUseContent {
    static let currentVersion = 1
}

@MainActor
@Observable
final class SafetyUseAcknowledgmentStore {
    private static let acknowledgedVersionKey = "safetyUse.acknowledgedVersion"
    private let defaults: UserDefaults
    private let currentVersion: Int
    private var acknowledgedVersion: Int

    init(
        defaults: UserDefaults = .standard,
        currentVersion: Int = SafetyUseContent.currentVersion
    ) {
        self.defaults = defaults
        self.currentVersion = currentVersion
        acknowledgedVersion = defaults.integer(forKey: Self.acknowledgedVersionKey)
    }

    func shouldShow(mode: AppModel.Mode) -> Bool {
        mode == .real && acknowledgedVersion < currentVersion
    }

    func acknowledge() {
        acknowledgedVersion = currentVersion
        defaults.set(currentVersion, forKey: Self.acknowledgedVersionKey)
    }

    static func makeDefault(arguments: [String] = CommandLine.arguments) -> SafetyUseAcknowledgmentStore {
        guard arguments.contains("-ui-testing-safety") else {
            return SafetyUseAcknowledgmentStore()
        }
        let suiteName = "SafetyUseAcknowledgmentUITests"
        let defaults = UserDefaults(suiteName: suiteName)!
        defaults.removePersistentDomain(forName: suiteName)
        return SafetyUseAcknowledgmentStore(defaults: defaults)
    }
}

import XCTest
import SwiftData
@testable import BochoyGrinder

@MainActor
final class GrinderControlPreferenceStoreTests: XCTestCase {

    func test_recordCreationPreference_defaultsToEnabled() {
        withStore { _, store in
            XCTAssertTrue(store.isRecordingEnabled)
        }
    }

    func test_disablingRecordCreation_persistsAcrossStoreInstances() {
        withStore { defaults, store in
            store.isRecordingEnabled = false

            let nextLaunch = GrinderControlPreferenceStore(defaults: defaults)

            XCTAssertFalse(nextLaunch.isRecordingEnabled)
        }
    }

    func test_disablingAppControl_persistsAcrossStoreInstances() {
        withStore { defaults, store in
            XCTAssertFalse(store.isAppControlDisabled, "默认必须保留 App 启停")

            store.isAppControlDisabled = true

            let nextLaunch = GrinderControlPreferenceStore(defaults: defaults)
            XCTAssertTrue(nextLaunch.isAppControlDisabled)
        }
    }

    func test_appModelPreference_forwardsToCurrentCoordinator() throws {
        let suiteName = "GrinderControlPreferenceStoreTests.AppModel.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suiteName)!
        defer { defaults.removePersistentDomain(forName: suiteName) }
        let preferences = GrinderControlPreferenceStore(defaults: defaults)
        let container = try ModelContainer(
            for: Drink.self, GrindProfile.self, GrindRecord.self, Bean.self, Grinder.self,
            configurations: ModelConfiguration(isStoredInMemoryOnly: true)
        )
        let model = AppModel(mode: .demo, container: container, controlPreferences: preferences)

        model.isAppControlDisabled = true

        XCTAssertTrue(model.coordinator.isAppControlDisabled)
    }

    func test_uiTestingFactory_resetsPreferenceForEachTestLaunch() {
        let suiteName = "GrinderControlPreferenceStoreUITests"
        let defaults = UserDefaults(suiteName: suiteName)!
        defer { defaults.removePersistentDomain(forName: suiteName) }
        let arguments = ["-ui-testing-in-memory"]
        let firstLaunch = GrinderControlPreferenceStore.makeDefault(arguments: arguments)
        firstLaunch.isAppControlDisabled = true

        let secondLaunch = GrinderControlPreferenceStore.makeDefault(arguments: arguments)

        XCTAssertFalse(secondLaunch.isAppControlDisabled)
    }

    private func withStore(
        _ body: (UserDefaults, GrinderControlPreferenceStore) -> Void
    ) {
        let suiteName = "GrinderControlPreferenceStoreTests.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suiteName)!
        defer { defaults.removePersistentDomain(forName: suiteName) }
        body(defaults, GrinderControlPreferenceStore(defaults: defaults))
    }
}

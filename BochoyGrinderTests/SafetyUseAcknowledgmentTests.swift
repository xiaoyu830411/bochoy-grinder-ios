import XCTest
@testable import BochoyGrinder

@MainActor
final class SafetyUseAcknowledgmentTests: XCTestCase {

    func test_realModeWithoutAcknowledgment_showsSafetyReminder() {
        withStore { _, store in
            XCTAssertTrue(store.shouldShow(mode: .real))
        }
    }

    func test_demoMode_doesNotAutomaticallyShowSafetyReminder() {
        withStore { _, store in
            XCTAssertFalse(store.shouldShow(mode: .demo))
        }
    }

    func test_acknowledgment_persistsAcrossStoreInstances() {
        withStore { defaults, store in
            store.acknowledge()

            let nextLaunch = SafetyUseAcknowledgmentStore(defaults: defaults)

            XCTAssertFalse(nextLaunch.shouldShow(mode: .real))
        }
    }

    func test_materialSafetyUpdate_showsAgainAfterOlderAcknowledgment() {
        let suiteName = "SafetyUseAcknowledgmentTests.Update.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suiteName)!
        defer { defaults.removePersistentDomain(forName: suiteName) }
        defaults.set(1, forKey: "safetyUse.acknowledgedVersion")
        let updatedContent = SafetyUseAcknowledgmentStore(defaults: defaults, currentVersion: 2)

        XCTAssertTrue(updatedContent.shouldShow(mode: .real))
    }

    func test_safetyUITestingFactory_resetsAcknowledgmentForEachLaunch() {
        let standard = UserDefaults.standard
        let previous = standard.object(forKey: "safetyUse.acknowledgedVersion")
        defer {
            if let previous {
                standard.set(previous, forKey: "safetyUse.acknowledgedVersion")
            } else {
                standard.removeObject(forKey: "safetyUse.acknowledgedVersion")
            }
        }
        let arguments = ["-ui-testing-safety"]
        let firstLaunch = SafetyUseAcknowledgmentStore.makeDefault(arguments: arguments)
        firstLaunch.acknowledge()

        let secondLaunch = SafetyUseAcknowledgmentStore.makeDefault(arguments: arguments)

        XCTAssertTrue(secondLaunch.shouldShow(mode: .real))
    }

    private func withStore(
        _ body: (UserDefaults, SafetyUseAcknowledgmentStore) -> Void
    ) {
        let suiteName = "SafetyUseAcknowledgmentTests.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suiteName)!
        defer { defaults.removePersistentDomain(forName: suiteName) }
        body(defaults, SafetyUseAcknowledgmentStore(defaults: defaults))
    }
}

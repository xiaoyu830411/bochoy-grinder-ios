import XCTest
import GrinderBLE
@testable import BochoyGrinder

@MainActor
final class FirstPairingOnboardingTests: XCTestCase {

    func test_realFirstLaunchWithoutPairedGrinder_showsOnboarding() {
        withStore { _, store in
            XCTAssertTrue(store.shouldShow(mode: .real, pairedCount: 0))
        }
    }

    func test_demoMode_doesNotShowOnboarding() {
        withStore { _, store in
            XCTAssertFalse(store.shouldShow(mode: .demo, pairedCount: 0))
        }
    }

    func test_existingPairedGrinder_doesNotShowOnboarding() {
        withStore { _, store in
            XCTAssertFalse(store.shouldShow(mode: .real, pairedCount: 1))
        }
    }

    func test_skip_remembersResolutionAcrossStoreInstances() {
        withStore { defaults, store in
            XCTAssertTrue(store.shouldShow(mode: .real, pairedCount: 0))
            store.markSkipped()

            let nextLaunch = FirstPairingOnboardingStore(defaults: defaults)
            XCTAssertFalse(nextLaunch.shouldShow(mode: .real, pairedCount: 0))
        }
    }

    func test_completedPairing_remembersResolutionAcrossStoreInstances() {
        withStore { defaults, store in
            XCTAssertTrue(store.shouldShow(mode: .real, pairedCount: 0))
            store.markCompleted()

            let nextLaunch = FirstPairingOnboardingStore(defaults: defaults)
            XCTAssertFalse(nextLaunch.shouldShow(mode: .real, pairedCount: 0))
        }
    }

    func test_coldLaunchWithPairedDisconnectedGrinders_waitsForTimeoutBeforePrompt() {
        let state = ReconnectPromptState()

        XCTAssertFalse(state.shouldShow(mode: .real, pendingCount: 2, automaticReconnectTimedOut: false))
        XCTAssertTrue(state.shouldShow(mode: .real, pendingCount: 2, automaticReconnectTimedOut: true))
        XCTAssertFalse(state.shouldShow(mode: .demo, pendingCount: 2, automaticReconnectTimedOut: true))
        XCTAssertFalse(state.shouldShow(mode: .real, pendingCount: 0, automaticReconnectTimedOut: true))
    }

    func test_ignoringReconnect_appliesOnlyToCurrentForegroundSession() {
        let state = ReconnectPromptState()
        state.dismiss()

        XCTAssertFalse(state.shouldShow(mode: .real, pendingCount: 1, automaticReconnectTimedOut: true))
        state.reset()
        XCTAssertTrue(state.shouldShow(mode: .real, pendingCount: 1, automaticReconnectTimedOut: true))
    }

    func test_reconnectBackoff_isExponentialAndCapped() {
        XCTAssertEqual(ReconnectBackoff.delay(forAttempt: 0), 1)
        XCTAssertEqual(ReconnectBackoff.delay(forAttempt: 1), 2)
        XCTAssertEqual(ReconnectBackoff.delay(forAttempt: 2), 4)
        XCTAssertEqual(ReconnectBackoff.delay(forAttempt: 8), 30)
    }

    func test_selectingDevice_enablesPairingWithDefaultName() {
        let state = OnboardingFlowState(defaultName: "厨房磨豆机")

        state.select(DiscoveredGrinder(id: UUID(), name: "CRYSTAL-A12", rssi: -42))

        XCTAssertTrue(state.canPair)
        XCTAssertEqual(state.name, "厨房磨豆机")
    }

    func test_blankName_disablesPairing() {
        let state = OnboardingFlowState(defaultName: "厨房磨豆机")
        state.select(DiscoveredGrinder(id: UUID(), name: "CRYSTAL-A12", rssi: -42))

        state.updateName("  \n ")

        XCTAssertFalse(state.canPair)
    }

    func test_name_isLimitedToTwentyCharacters() {
        let state = OnboardingFlowState(defaultName: "厨房磨豆机")

        state.updateName(String(repeating: "磨", count: 21))

        XCTAssertEqual(state.name.count, 20)
    }

    func test_rescan_clearsSelectionButKeepsEditedName() {
        let state = OnboardingFlowState(defaultName: "厨房磨豆机")
        state.select(DiscoveredGrinder(id: UUID(), name: "CRYSTAL-A12", rssi: -42))
        state.updateName("吧台磨豆机")

        state.clearSelection()

        XCTAssertNil(state.selectedDeviceID)
        XCTAssertEqual(state.name, "吧台磨豆机")
    }

    func test_pair_sendsTrimmedCustomNameForSelectedDevice() async {
        let id = UUID()
        let state = OnboardingFlowState(defaultName: "厨房磨豆机")
        state.select(DiscoveredGrinder(id: id, name: "CRYSTAL-A12", rssi: -42))
        state.updateName("  吧台磨豆机  ")
        var received: (UUID, String)?

        let succeeded = await state.pair { deviceID, name in
            received = (deviceID, name)
        }

        XCTAssertTrue(succeeded)
        XCTAssertEqual(received?.0, id)
        XCTAssertEqual(received?.1, "吧台磨豆机")
    }

    func test_failedPair_showsErrorAndAllowsRetry() async {
        enum Failure: Error { case connection }
        let state = OnboardingFlowState(defaultName: "厨房磨豆机")
        state.select(DiscoveredGrinder(id: UUID(), name: "CRYSTAL-A12", rssi: -42))

        let succeeded = await state.pair { _, _ in throw Failure.connection }

        XCTAssertFalse(succeeded)
        XCTAssertTrue(state.showsPairingError)
        XCTAssertTrue(state.canPair)
    }

    private func withStore(
        _ body: (UserDefaults, FirstPairingOnboardingStore) -> Void
    ) {
        let suiteName = "FirstPairingOnboardingTests.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suiteName)!
        defer { defaults.removePersistentDomain(forName: suiteName) }
        body(defaults, FirstPairingOnboardingStore(defaults: defaults))
    }
}

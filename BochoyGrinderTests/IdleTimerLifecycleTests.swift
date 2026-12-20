import SwiftUI
import XCTest
@testable import BochoyGrinder

@MainActor
final class IdleTimerLifecycleTests: XCTestCase {
    func test_activeScene_disablesAutomaticLock() {
        var values: [Bool] = []
        let lifecycle = IdleTimerLifecycle { values.append($0) }

        lifecycle.update(scenePhase: .active)

        XCTAssertEqual(values, [true])
    }

    func test_inactiveScene_restoresAutomaticLock() {
        var values: [Bool] = []
        let lifecycle = IdleTimerLifecycle { values.append($0) }

        lifecycle.update(scenePhase: .inactive)

        XCTAssertEqual(values, [false])
    }

    func test_backgroundScene_restoresAutomaticLock() {
        var values: [Bool] = []
        let lifecycle = IdleTimerLifecycle { values.append($0) }

        lifecycle.update(scenePhase: .background)

        XCTAssertEqual(values, [false])
    }
}

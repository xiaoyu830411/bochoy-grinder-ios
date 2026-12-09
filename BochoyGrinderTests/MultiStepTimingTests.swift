import XCTest
@testable import BochoyGrinder

final class MultiStepTimingTests: XCTestCase {
    func test_fastMultiStepLaunchArgument_usesShortDelay() {
        XCTAssertEqual(
            MultiStepTiming.nextStepDelay(arguments: ["-ui-testing-multi-step-fast"]),
            MultiStepTiming.uiTestDelay
        )
    }

    func test_noFastMultiStepLaunchArgument_keepsThreeSecondProductionDelay() {
        XCTAssertEqual(MultiStepTiming.nextStepDelay(arguments: []), 3)
    }
}

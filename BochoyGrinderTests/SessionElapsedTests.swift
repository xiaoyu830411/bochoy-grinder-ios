import XCTest
@testable import BochoyGrinder

final class SessionElapsedTests: XCTestCase {
    private let startedAt = Date(timeIntervalSince1970: 1_000)

    func test_realGrindingStart_elapsedIsZero() {
        XCTAssertEqual(SessionElapsed.seconds(startedAt: startedAt, at: startedAt), 0)
    }

    func test_elapsedTime_countsWholeSecondsFromRealGrindingStart() {
        XCTAssertEqual(
            SessionElapsed.seconds(
                startedAt: startedAt,
                at: startedAt.addingTimeInterval(3.9)
            ),
            3
        )
    }
}

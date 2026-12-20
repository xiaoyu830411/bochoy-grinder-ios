import XCTest
@testable import BochoyGrinder

final class ResultCheckScheduleTests: XCTestCase {
    func test_validResult_resetsConsecutiveFailureCount() {
        var schedule = ResultCheckSchedule()
        _ = schedule.recordFailedCheck(requiresReconnect: false)
        _ = schedule.recordFailedCheck(requiresReconnect: false)

        schedule.recordSuccessfulCheck()

        XCTAssertEqual(schedule.consecutiveFailures, 0)
        XCTAssertEqual(schedule.recordFailedCheck(requiresReconnect: false), .retry(after: .milliseconds(300)))
    }

    func test_connectedChecks_retryEveryThreeHundredMillisecondsBeforeThirdFailure() {
        var schedule = ResultCheckSchedule()

        XCTAssertEqual(schedule.recordFailedCheck(requiresReconnect: false), .retry(after: .milliseconds(300)))
        XCTAssertEqual(schedule.recordFailedCheck(requiresReconnect: false), .retry(after: .milliseconds(300)))
        XCTAssertEqual(schedule.recordFailedCheck(requiresReconnect: false), .failed)
    }

    func test_reconnectChecks_runImmediatelyThenAfterOneAndTwoSecondsBeforeThirdFailure() {
        var schedule = ResultCheckSchedule()

        XCTAssertEqual(schedule.delayBeforeFirstCheck(requiresReconnect: true), .zero)
        XCTAssertEqual(schedule.recordFailedCheck(requiresReconnect: true), .retry(after: .seconds(1)))
        XCTAssertEqual(schedule.recordFailedCheck(requiresReconnect: true), .retry(after: .seconds(2)))
        XCTAssertEqual(schedule.recordFailedCheck(requiresReconnect: true), .failed)
        XCTAssertEqual(schedule.consecutiveFailures, 3)
    }
}

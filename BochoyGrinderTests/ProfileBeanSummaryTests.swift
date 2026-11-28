import XCTest
@testable import BochoyGrinder

final class ProfileBeanSummaryTests: XCTestCase {
    func test_multipleBeanNames_usePrototypeChineseSeparator() {
        XCTAssertEqual(profileBeanSummary(names: ["瑰夏", "花魁"]), "瑰夏、花魁")
    }
}

import XCTest
import CoreGraphics
@testable import BochoyGrinder

final class SlideStartGestureTests: XCTestCase {

    func test_update_clampsNegativeTranslationToStart() {
        var gesture = SlideStartGesture()

        gesture.update(translation: -20, maxOffset: 200)

        XCTAssertEqual(gesture.offset, 0)
    }

    func test_update_clampsTranslationToTrackEnd() {
        var gesture = SlideStartGesture()

        gesture.update(translation: 240, maxOffset: 200)

        XCTAssertEqual(gesture.offset, 200)
    }

    func test_fastRelease_usesFinalTranslationInsteadOfLastUpdate() {
        var gesture = SlideStartGesture()
        gesture.update(translation: 100, maxOffset: 200)

        let started = gesture.release(finalTranslation: 180, maxOffset: 200, isEnabled: true)

        XCTAssertTrue(started, "最后更新尚未越过阈值时，快速抬起到 90% 仍应启动")
    }

    func test_release_belowThreshold_snapsBackWithoutStarting() {
        var gesture = SlideStartGesture()
        gesture.update(translation: 100, maxOffset: 200)

        let started = gesture.release(finalTranslation: 100, maxOffset: 200, isEnabled: true)

        XCTAssertFalse(started)
        XCTAssertEqual(gesture.offset, 0)
    }

    func test_release_exactlyAtThreshold_starts() {
        var gesture = SlideStartGesture()

        let started = gesture.release(finalTranslation: 144, maxOffset: 200, isEnabled: true)

        XCTAssertTrue(started)
    }

    func test_disabledRelease_snapsBackWithoutStarting() {
        var gesture = SlideStartGesture()
        gesture.update(translation: 200, maxOffset: 200)

        let started = gesture.release(finalTranslation: 200, maxOffset: 200, isEnabled: false)

        XCTAssertFalse(started)
        XCTAssertEqual(gesture.offset, 0)
    }
}

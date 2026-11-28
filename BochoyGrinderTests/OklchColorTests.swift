import XCTest
@testable import BochoyGrinder

/// 设计令牌：OKLCH → sRGB 转换（CSS Color 4 算法），参考值由独立 Python 实现计算。
final class OklchColorTests: XCTestCase {

    func test_blackAndWhite() {
        let black = OklchColor(lightness: 0, chroma: 0, hue: 0).srgb
        XCTAssertEqual(black.0, 0, accuracy: 0.0001)
        XCTAssertEqual(black.1, 0, accuracy: 0.0001)
        XCTAssertEqual(black.2, 0, accuracy: 0.0001)
        let white = OklchColor(lightness: 1, chroma: 0, hue: 0).srgb
        XCTAssertEqual(white.0, 1, accuracy: 0.001)
        XCTAssertEqual(white.1, 1, accuracy: 0.001)
        XCTAssertEqual(white.2, 1, accuracy: 0.001)
    }

    func test_paletteReferenceValues() {
        // (L, C, H, 期望 sRGB) —— 与原型 index.css 设计令牌一一对应
        let cases: [(Double, Double, Double, (Double, Double, Double))] = [
            (0.205, 0.018, 255, (0.0692, 0.0926, 0.1230)), // surface
            (0.96, 0.006, 250, (0.9364, 0.9495, 0.9636)),  // ink
            (0.72, 0.018, 250, (0.6133, 0.6499, 0.6892)),  // muted
            (0.72, 0.16, 255, (0.3490, 0.6519, 1.0)),      // accent blue
            (0.82, 0.10, 250, (0.5719, 0.7896, 1.0)),      // blueLight
            (0.29, 0.055, 255, (0.0917, 0.1727, 0.2750)),  // blueSoft
            (0.32, 0.025, 255, (0.1660, 0.2024, 0.2495)),  // line
            (0.63, 0.19, 25, (0.8992, 0.2985, 0.2915)),    // danger
            (0.17, 0.02, 255, (0.0370, 0.0621, 0.0943)),   // navBg
        ]
        for (L, C, H, expected) in cases {
            let rgb = OklchColor(lightness: L, chroma: C, hue: H).srgb
            XCTAssertEqual(rgb.0, expected.0, accuracy: 0.002, "L=\(L) C=\(C) H=\(H) R")
            XCTAssertEqual(rgb.1, expected.1, accuracy: 0.002, "L=\(L) C=\(C) H=\(H) G")
            XCTAssertEqual(rgb.2, expected.2, accuracy: 0.002, "L=\(L) C=\(C) H=\(H) B")
        }
    }

    func test_outOfGamut_clampedToUnitRange() {
        let rgb = OklchColor(lightness: 0.9, chroma: 0.4, hue: 30).srgb
        for channel in [rgb.0, rgb.1, rgb.2] {
            XCTAssertGreaterThanOrEqual(channel, 0)
            XCTAssertLessThanOrEqual(channel, 1)
        }
    }
}

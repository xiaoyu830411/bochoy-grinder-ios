import Foundation

/// OKLCH → sRGB（CSS Color 4 算法），与原型 index.css 的 oklch() 设计令牌精确一致。
struct OklchColor {
    let lightness: Double
    let chroma: Double
    let hue: Double

    var srgb: (Double, Double, Double) {
        let a = chroma * cos(hue * .pi / 180)
        let b = chroma * sin(hue * .pi / 180)

        let l_ = lightness + 0.3963377774 * a + 0.2158037573 * b
        let m_ = lightness - 0.1055613458 * a - 0.0638541728 * b
        let s_ = lightness - 0.0894841775 * a - 1.2914855480 * b
        let l = l_ * l_ * l_
        let m = m_ * m_ * m_
        let s = s_ * s_ * s_

        let r = 4.0767416621 * l - 3.3077115913 * m + 0.2309699292 * s
        let g = -1.2684380046 * l + 2.6097574011 * m - 0.3413193965 * s
        let b2 = -0.0041960863 * l - 0.7034186147 * m + 1.7076147010 * s
        return (Self.gamma(r), Self.gamma(g), Self.gamma(b2))
    }

    private static func gamma(_ c: Double) -> Double {
        let mapped = c <= 0.0031308 ? 12.92 * c : 1.055 * pow(c, 1 / 2.4) - 0.055
        return min(1, max(0, mapped))
    }
}

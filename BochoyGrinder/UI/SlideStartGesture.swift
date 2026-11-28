import CoreGraphics

/// 滑动启动的手势状态；由最终抬起位置决定是否达到阈值。
struct SlideStartGesture {
    private(set) var offset: CGFloat = 0

    mutating func update(translation: CGFloat, maxOffset: CGFloat) {
        offset = min(max(translation, 0), maxOffset)
    }

    mutating func release(finalTranslation: CGFloat, maxOffset: CGFloat, isEnabled: Bool) -> Bool {
        update(translation: finalTranslation, maxOffset: maxOffset)
        guard isEnabled, offset >= maxOffset * 0.72 else {
            offset = 0
            return false
        }
        return true
    }
}

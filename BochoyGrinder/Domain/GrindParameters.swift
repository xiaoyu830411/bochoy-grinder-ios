import Foundation

/// 研磨参数（DECISIONS.md §3）：三项设备原生刻度，无时间参数、无物理单位换算。
public struct GrindParameters: Equatable, Sendable {
    public var grind: UInt16
    public var motor: UInt16
    public var feed: UInt16

    public init(grind: UInt16, motor: UInt16, feed: UInt16) {
        self.grind = grind
        self.motor = motor
        self.feed = feed
    }
}

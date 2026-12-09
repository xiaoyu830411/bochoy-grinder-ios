import Foundation

/// 多段等待的唯一计时口径；UI 测试只缩短 Demo 等待，不改变生产规则。
enum MultiStepTiming {
    static let standardDelay: TimeInterval = 3
    static let uiTestDelay: TimeInterval = 0.5

    static func nextStepDelay(arguments: [String]) -> TimeInterval {
        arguments.contains("-ui-testing-multi-step-fast") ? uiTestDelay : standardDelay
    }
}

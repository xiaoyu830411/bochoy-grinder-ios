import Foundation

/// 从设备真实 grinding 的起点计算已用整秒；不使用本机倒计时。
enum SessionElapsed {
    static func seconds(startedAt: Date, at date: Date) -> Int {
        Int(max(0, date.timeIntervalSince(startedAt)))
    }
}

import Foundation
import Observation

/// 研磨配置编辑区状态（ADR 0004）：
/// - 只有 save()（打钩）才把编辑值写入 saved；发送不隐式保存。
/// - parametersToPush 永远返回编辑区当前值。
@Observable
final class GrindProfileEditState {

    private(set) var savedParameters: GrindParameters
    private(set) var savedDose: Double?
    private(set) var savedCountdownSeconds: Double
    var editingParameters: GrindParameters
    var editingDose: Double?
    var editingCountdownSeconds: Double

    init(savedParameters: GrindParameters, savedDose: Double?, savedCountdownSeconds: Double = 12) {
        self.savedParameters = savedParameters
        self.savedDose = savedDose
        self.savedCountdownSeconds = savedCountdownSeconds
        self.editingParameters = savedParameters
        self.editingDose = savedDose
        self.editingCountdownSeconds = savedCountdownSeconds
    }

    /// 编辑区与已保存配置存在差异（DECISIONS.md §3 Dirty 标识）。
    var isDirty: Bool {
        editingParameters != savedParameters
            || editingDose != savedDose
            || editingCountdownSeconds != savedCountdownSeconds
    }

    /// 发送装填当前编辑值，无论是否已保存（ADR 0004）。
    var parametersToPush: GrindParameters { editingParameters }
    var countdownSecondsToUse: Double { editingCountdownSeconds }

    /// 唯一落库路径：用户主动打钩。
    func save() {
        editingDose = editingDose.map(ReferenceDose.normalized)
        savedParameters = editingParameters
        savedDose = editingDose
        savedCountdownSeconds = editingCountdownSeconds
    }

    func discardChanges() {
        editingParameters = savedParameters
        editingDose = savedDose
        editingCountdownSeconds = savedCountdownSeconds
    }
}

enum ReferenceDose {
    static func normalized(_ grams: Double) -> Double {
        min(max(grams, 1), 100)
    }
}

/// 仅用于 App 显示的本机倒计时，不进入 BLE 参数或会话状态机。
enum LocalCountdown {
    static func defaultDuration(forDrinkName name: String?) -> Double {
        name?.contains("手冲") == true ? 15 : 12
    }

    static func normalizedDuration(_ seconds: Double) -> Double {
        let clamped = min(max(seconds, 1), 60)
        return (clamped * 2).rounded() / 2
    }

    static func remaining(duration: Double, startedAt: Date, at date: Date) -> Double {
        let elapsed = max(0, date.timeIntervalSince(startedAt))
        return max(0, normalizedDuration(duration) - elapsed)
    }

    static func progress(duration: Double, startedAt: Date, at date: Date) -> Double {
        remaining(duration: duration, startedAt: startedAt, at: date) / normalizedDuration(duration)
    }
}

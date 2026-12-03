import Foundation
import Observation

/// 研磨配置编辑区状态（ADR 0004）：
/// - 只有 save()（打钩）才把编辑值写入 saved；发送不隐式保存。
/// - parametersToPush 永远返回编辑区当前值。
@Observable
final class GrindProfileEditState {

    private(set) var savedParameters: GrindParameters
    private(set) var savedDose: Double?
    var editingParameters: GrindParameters
    var editingDose: Double?

    init(savedParameters: GrindParameters, savedDose: Double?) {
        self.savedParameters = savedParameters
        self.savedDose = savedDose
        self.editingParameters = savedParameters
        self.editingDose = savedDose
    }

    /// 编辑区与已保存配置存在差异（DECISIONS.md §3 Dirty 标识）。
    var isDirty: Bool {
        editingParameters != savedParameters
            || editingDose != savedDose
    }

    /// 发送装填当前编辑值，无论是否已保存（ADR 0004）。
    var parametersToPush: GrindParameters { editingParameters }

    /// 唯一落库路径：用户主动打钩。
    func save() {
        editingDose = editingDose.map(ReferenceDose.normalized)
        savedParameters = editingParameters
        savedDose = editingDose
    }

    func discardChanges() {
        editingParameters = savedParameters
        editingDose = savedDose
    }
}

enum ReferenceDose {
    static func normalized(_ grams: Double) -> Double {
        min(max(grams, 1), 100)
    }
}

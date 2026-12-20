import Foundation
import Observation

/// 研磨配置编辑区状态（ADR 0004）：
/// - 只有 save()（打钩）才把编辑值写入 saved；发送不隐式保存。
/// - parametersToPush 永远返回编辑区当前值。
@Observable
final class GrindProfileEditState {

    private(set) var savedStepPlan: GrindStepPlan
    private(set) var savedGrinderID: UUID?
    var editingStepPlan: GrindStepPlan
    var editingGrinderID: UUID?
    var savedDose: Double? { savedStepPlan.steps[0].dose?.grams }
    var editingDose: Double? {
        get { editingStepPlan.steps[0].dose?.grams }
        set {
            var first = editingStepPlan.steps[0]
            first.dose = StepDose(grams: newValue)
            editingStepPlan.updateStep(first, at: 0)
        }
    }

    convenience init(savedParameters: GrindParameters, savedDose: Double?, savedGrinderID: UUID? = nil) {
        self.init(
            savedStepPlan: GrindStepPlan(first: Self.step(from: savedParameters)),
            savedDose: savedDose, savedGrinderID: savedGrinderID
        )
    }

    init(savedStepPlan: GrindStepPlan, savedDose: Double?, savedGrinderID: UUID? = nil) {
        var mirrored = savedStepPlan
        var first = mirrored.steps[0]
        first.dose = StepDose(grams: savedDose)
        mirrored.updateStep(first, at: 0)
        self.savedStepPlan = mirrored
        self.editingStepPlan = mirrored
        self.savedGrinderID = savedGrinderID
        self.editingGrinderID = savedGrinderID
    }

    var savedParameters: GrindParameters {
        Self.parameters(from: savedStepPlan.steps[0])
    }

    var editingParameters: GrindParameters {
        get { Self.parameters(from: editingStepPlan.steps[0]) }
        set {
            var first = editingStepPlan.steps[0]
            first.grind = newValue.grind
            first.motor = newValue.motor
            first.feed = newValue.feed
            editingStepPlan.updateStep(first, at: 0)
        }
    }

    /// 编辑区与已保存配置存在差异（DECISIONS.md §3 Dirty 标识）。
    var isDirty: Bool { editingStepPlan != savedStepPlan || editingGrinderID != savedGrinderID }

    /// 发送装填当前编辑值，无论是否已保存（ADR 0004）。
    var parametersToPush: GrindParameters { editingParameters }
    var stepsToPush: GrindStepPlan { editingStepPlan.normalizedReferenceDoses() }

    /// 唯一落库路径：用户主动打钩。
    func save() {
        let normalized = editingStepPlan.normalizedReferenceDoses()
        editingStepPlan = normalized
        savedStepPlan = normalized
        savedGrinderID = editingGrinderID
    }

    func discardChanges() {
        editingStepPlan = savedStepPlan
        editingGrinderID = savedGrinderID
    }

    /// 模型侧批量关联后同步存档值；尚未改机的草稿跟随，已有改机草稿保留。
    func updateSavedGrinderID(_ grinderID: UUID?) {
        if editingGrinderID == savedGrinderID { editingGrinderID = grinderID }
        savedGrinderID = grinderID
    }

    private static func step(from parameters: GrindParameters) -> GrindStep {
        GrindStep(grind: parameters.grind, motor: parameters.motor, feed: parameters.feed)
    }

    private static func parameters(from step: GrindStep) -> GrindParameters {
        GrindParameters(grind: step.grind, motor: step.motor, feed: step.feed)
    }
}

enum ReferenceDose {
    static func normalized(_ grams: Double) -> Double {
        min(max(grams, 1), 100)
    }
}

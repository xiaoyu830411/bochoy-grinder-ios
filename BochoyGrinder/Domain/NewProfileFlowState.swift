import Foundation
import Observation

struct NewProfileDraft {
    let name: String
    let beanIDs: [UUID]
    let grinderID: UUID?
    let stepPlan: GrindStepPlan

    var dose: Double? { stepPlan.steps[0].dose?.grams }
    var parameters: GrindParameters { stepPlan.steps[0].parameters }

    init(name: String, beanIDs: [UUID], grinderID: UUID?, dose: Double?, parameters: GrindParameters) {
        self.init(
            name: name, beanIDs: beanIDs, grinderID: grinderID, dose: dose,
            stepPlan: GrindStepPlan(first: GrindStep(parameters: parameters))
        )
    }

    init(name: String, beanIDs: [UUID], grinderID: UUID?, dose: Double?, stepPlan: GrindStepPlan) {
        self.name = name
        self.beanIDs = beanIDs
        self.grinderID = grinderID
        var mirrored = stepPlan
        var first = mirrored.steps[0]
        first.dose = StepDose(grams: dose)
        mirrored.updateStep(first, at: 0)
        self.stepPlan = mirrored
    }
}

/// 新建配置分步流程的可测试状态。
@Observable
final class NewProfileFlowState {
    enum Step: Equatable {
        case name
        case beans
        case grinder
        case parameters
    }

    let beans: [Bean]
    let grinders: [Grinder]
    var name = ""
    private(set) var selectedBeanIDs: [UUID] = []
    var selectedGrinderID: UUID?
    var showsFinishedBeans = false
    var dose: Double? {
        get { stepPlan.steps[0].dose?.grams }
        set {
            var first = stepPlan.steps[0]
            first.dose = StepDose(grams: newValue)
            stepPlan.updateStep(first, at: 0)
        }
    }
    var stepPlan = GrindStepPlan(first: GrindStep(grind: 830, motor: 1200, feed: 88))
    var parameters: GrindParameters {
        get { stepPlan.steps[0].parameters }
        set {
            var first = stepPlan.steps[0]
            first.grind = newValue.grind
            first.motor = newValue.motor
            first.feed = newValue.feed
            stepPlan.updateStep(first, at: 0)
        }
    }

    var draft: NewProfileDraft {
        NewProfileDraft(
            name: name.trimmingCharacters(in: .whitespacesAndNewlines),
            beanIDs: selectedBeanIDs, grinderID: selectedGrinderID,
            dose: dose, stepPlan: stepPlan
        )
    }

    var availableBeans: [Bean] {
        beans.filter { showsFinishedBeans || !$0.isFinished || selectedBeanIDs.contains($0.id) }
    }

    func toggleBean(_ bean: Bean) {
        if selectedBeanIDs.contains(bean.id) {
            selectedBeanIDs.removeAll { $0 == bean.id }
        } else {
            selectedBeanIDs.append(bean.id)
        }
    }

    init(beans: [Bean], grinders: [Grinder]) {
        self.beans = beans
        self.grinders = grinders
        selectedGrinderID = grinders.first?.id
    }

    private var stepIndex = 0
    var currentStep: Step { steps[stepIndex] }
    var canAdvance: Bool {
        switch currentStep {
        case .name:
            !name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        case .grinder:
            selectedGrinderID != nil
        case .beans, .parameters:
            true
        }
    }
    func advance() { stepIndex = min(stepIndex + 1, steps.count - 1) }
    func goBack() { stepIndex = max(stepIndex - 1, 0) }

    var steps: [Step] {
        var result: [Step] = [.name]
        if !beans.isEmpty { result.append(.beans) }
        if grinders.count > 1 { result.append(.grinder) }
        result.append(.parameters)
        return result
    }
}

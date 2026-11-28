import Foundation
import Observation

struct NewProfileDraft {
    let name: String
    let beanIDs: [UUID]
    let grinderID: UUID?
    let dose: Double
    let parameters: GrindParameters
    var countdownSeconds: Double = 12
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
    var dose: Double = 18
    var parameters = GrindParameters(grind: 830, motor: 1200, feed: 88)
    var countdownSeconds: Double

    var draft: NewProfileDraft {
        NewProfileDraft(
            name: name.trimmingCharacters(in: .whitespacesAndNewlines),
            beanIDs: selectedBeanIDs, grinderID: selectedGrinderID,
            dose: dose, parameters: parameters, countdownSeconds: countdownSeconds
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

    init(beans: [Bean], grinders: [Grinder], drinkName: String? = nil) {
        self.beans = beans
        self.grinders = grinders
        selectedGrinderID = grinders.first?.id
        countdownSeconds = LocalCountdown.defaultDuration(forDrinkName: drinkName)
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

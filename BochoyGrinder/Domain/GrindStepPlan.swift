import Foundation

/// 一份配置的有序研磨步骤；运行只逐步下发，不一次性交给设备。
struct GrindStepPlan: Equatable, Sendable {
    static let maximumStepCount = 5

    private(set) var steps: [GrindStep]

    init(first: GrindStep) {
        steps = [first]
    }

    init?(steps: [GrindStep]) {
        guard !steps.isEmpty, steps.count <= Self.maximumStepCount else { return nil }
        self.steps = steps
    }

    @discardableResult
    mutating func appendStep() -> Bool {
        guard steps.count < Self.maximumStepCount, let last = steps.last else { return false }
        steps.append(last)
        return true
    }

    @discardableResult
    mutating func removeStep(at index: Int) -> Bool {
        guard steps.count > 1, steps.indices.contains(index) else { return false }
        steps.remove(at: index)
        return true
    }

    mutating func updateStep(_ step: GrindStep, at index: Int) {
        guard steps.indices.contains(index) else { return }
        steps[index] = step
    }

    func normalizedReferenceDoses() -> GrindStepPlan {
        var normalized = self
        for index in normalized.steps.indices {
            let grams = normalized.steps[index].dose?.grams.map(ReferenceDose.normalized)
            normalized.steps[index].dose = StepDose(grams: grams)
        }
        return normalized
    }
}

extension GrindStep {
    init(parameters: GrindParameters) {
        self.init(grind: parameters.grind, motor: parameters.motor, feed: parameters.feed)
    }

    var parameters: GrindParameters {
        GrindParameters(grind: grind, motor: motor, feed: feed)
    }
}

extension GrindParameters {
    init(step: GrindStep) {
        self.init(grind: step.grind, motor: step.motor, feed: step.feed)
    }
}

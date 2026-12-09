import Foundation
import GrinderBLE

/// 多段运行只存在于 App；设备始终只持有当前步骤的一套参数。
struct MultiStepRunState: Equatable, Sendable {
    enum Transition: Equatable, Sendable {
        case waiting(nextSyncAt: Date)
        case awaitingContinuation
        case finished(GrindRunStatus)
    }

    let plan: GrindStepPlan
    private(set) var currentStepIndex = 0
    private(set) var outcomes: [GrindStepSnapshot] = []
    private(set) var hasStarted = false
    private(set) var activeOrigin: SessionOrigin?
    private(set) var includesPhysicalStep = false
    private(set) var recordingEnabledAtFirstAppStart: Bool?
    private(set) var abandonsRemaining = false
    private(set) var transition: Transition?

    init(plan: GrindStepPlan) {
        self.plan = plan
    }

    mutating func markStarted(origin: SessionOrigin) {
        hasStarted = true
        activeOrigin = origin
        if origin == .physicalButton { includesPhysicalStep = true }
    }

    mutating func abandonRemainingSteps() {
        abandonsRemaining = true
    }

    mutating func captureRecordingPreferenceIfNeeded(_ isEnabled: Bool) {
        if recordingEnabledAtFirstAppStart == nil {
            recordingEnabledAtFirstAppStart = isEnabled
        }
    }

    mutating func completeActiveStep(with summary: SessionSummary) {
        let step = plan.steps[currentStepIndex]
        outcomes.append(GrindStepSnapshot(
            parameters: step,
            startedAt: summary.startedAt, endedAt: summary.endedAt,
            originRaw: summary.origin.rawValue, manuallyStopped: summary.manuallyStopped
        ))
        activeOrigin = nil
    }

    mutating func waitForNextStep(nextSyncAt: Date) {
        currentStepIndex += 1
        transition = .waiting(nextSyncAt: nextSyncAt)
    }

    mutating func requireContinuation() {
        guard case .waiting = transition else { return }
        transition = .awaitingContinuation
    }

    mutating func restartWait(nextSyncAt: Date) {
        transition = .waiting(nextSyncAt: nextSyncAt)
    }

    mutating func interruptForDisconnect() {
        activeOrigin = nil
        if case .finished = transition { return }
        transition = .awaitingContinuation
    }

    mutating func markSynchronizingCurrentStep() {
        transition = nil
    }

    mutating func finish(status: GrindRunStatus) {
        transition = .finished(status)
    }
}

import Foundation
import SwiftData
import GrinderBLE

/// 纵切面会话编排（DECISIONS.md §4）：
/// 连接 → 发送（回读校验，未到位不得启动）→ App 或机身启动 → 状态驱动；
/// 记录开启时，仅 App 发起的会话自动建档并快捷补录；物理运行只显示状态（ADR 0007、0011）。
@MainActor
@Observable
final class GrindSessionCoordinator {

    enum Phase: Equatable {
        case idle
        case awaitingSync
        case sending
        case readyToStart(GrindParameters)
        case starting
        case grinding(startedAt: Date)
        case completedWithoutRecord
        case failure(String)
    }

    enum PreparationBackAction: Equatable {
        case hidden
        case cancelPreparation
        case confirmAbandon
    }

    static func preparationBackAction(for phase: Phase, hasStarted: Bool) -> PreparationBackAction {
        switch phase {
        case .starting, .grinding, .completedWithoutRecord:
            return .hidden
        case .idle:
            return hasStarted ? .confirmAbandon : .hidden
        case .awaitingSync, .sending, .readyToStart, .failure:
            return hasStarted ? .confirmAbandon : .cancelPreparation
        }
    }

    var preparationBackAction: PreparationBackAction {
        Self.preparationBackAction(for: phase, hasStarted: multiStepRun?.hasStarted == true)
    }

    private let controller: GrinderController
    private let tracker: SessionTracker
    private let diagnostics: DiagnosticLog?
    private let modelContext: ModelContext
    private let contextProvider: () -> RecordFactory.ConfigContext
    private let controlPreferences: GrinderControlPreferenceStore?
    private let now: @MainActor () -> Date
    private let stepDelay: TimeInterval
    private let stepSleep: @MainActor (Duration) async throws -> Void
    private var recordsCurrentAppSession = true
    private(set) var multiStepRun: MultiStepRunState?
    private(set) var pushedParameters: GrindParameters?
    private var preparedStep: GrindStep?
    var currentPreparedStep: GrindStep? {
        if let run = multiStepRun, run.plan.steps.indices.contains(run.currentStepIndex) {
            return run.plan.steps[run.currentStepIndex]
        }
        return preparedStep
    }
    private var pushedContext: RecordFactory.ConfigContext?
    private var parameterAdjustmentInProgress = false
    private var parameterWritesCompleted = false
    private var physicalGrinderName: String?
    var isPhysicalSessionActive: Bool {
        guard isConnected, systemState == .grinding, !parameterAdjustmentInProgress else { return false }
        switch phase {
        case .starting, .grinding: return false
        case .idle, .awaitingSync, .sending, .readyToStart, .completedWithoutRecord, .failure: return true
        }
    }
    private(set) var completedRecord: GrindRecord?
    private var eventsTask: Task<Void, Never>?
    private var stateTask: Task<Void, Never>?
    private var nextStepTask: Task<Void, Never>?
    private var parameterStateTask: Task<Void, Never>?
    private var parameterSyncGeneration = 0
    private var nextStepGeneration = 0

    private(set) var phase: Phase = .idle
    private(set) var startError: String?
    private(set) var isConnected = false
    private(set) var systemState: GrinderSystemState?
    var hasVerifiedParameters: Bool {
        switch phase {
        case .readyToStart, .starting: true
        case .sending: false
        case .idle, .awaitingSync, .grinding, .completedWithoutRecord, .failure: false
        }
    }
    /// 本次 BOOT_SIGN=5 已登记后，整个写入、等待和最终校验阶段都属于刀盘调整。
    var isParameterAdjusting: Bool {
        if case .sending = phase { return parameterAdjustmentInProgress }
        return false
    }
    var isReadyForStart: Bool {
        guard isConnected, systemState?.isKnownSafeIdle == true else { return false }
        if case .readyToStart = phase { return true }
        return false
    }
    var isAppControlDisabled: Bool { controlPreferences?.isAppControlDisabled ?? false }
    var deviceName: String?
    var onDisconnect: (() -> Void)?
    var onQuickCapture: ((GrindSessionCoordinator) -> Void)?
    var showsQuickCapture = false

    init(
        transport: GATTTransport,
        modelContext: ModelContext,
        contextProvider: @escaping () -> RecordFactory.ConfigContext,
        controlPreferences: GrinderControlPreferenceStore? = nil,
        diagnostics: DiagnosticLog? = nil,
        now: @escaping @MainActor () -> Date = Date.init,
        stepDelay: TimeInterval = MultiStepTiming.standardDelay,
        sleep: @escaping @MainActor (Duration) async throws -> Void = { try await Task.sleep(for: $0) }
    ) {
        let sessionTransport: any GATTTransport
        if let diagnostics {
            sessionTransport = LoggingGATTTransport(transport: transport, diagnostics: diagnostics)
        } else {
            sessionTransport = transport
        }
        self.controller = GrinderController(transport: sessionTransport)
        self.tracker = SessionTracker(transport: sessionTransport, diagnostics: diagnostics)
        self.diagnostics = diagnostics
        self.modelContext = modelContext
        self.contextProvider = contextProvider
        self.controlPreferences = controlPreferences
        self.now = now
        self.stepDelay = stepDelay
        self.stepSleep = sleep
    }

    func connect() async throws {
        try await controller.initialize()
        await tracker.start()
        let stream = await tracker.events // 先注册订阅再启动消费（热流不重放）
        let stateStream = await tracker.stateEvents
        eventsTask = Task { @MainActor [weak self] in
            for await event in stream {
                self?.handle(event)
            }
            self?.handleDisconnect()
        }
        stateTask = Task { @MainActor [weak self] in
            for await state in stateStream {
                self?.updateSystemState(state)
            }
        }
        systemState = await controller.snapshot.state
        isConnected = true
        phase = .idle
        await diagnostics?.log(
            .info, category: "CONNECTION", message: "connected device=\(currentContext().grinderName)"
        )
    }

    /// 发送当前参数（ADR 0004）。回读一致才进入 readyToStart（DECISIONS §4）。
    func send(_ parameters: GrindParameters) async {
        guard isConnected else {
            phase = .failure("grinder.not.connected")
            return
        }
        if case .grinding = phase { return }
        parameterSyncGeneration += 1
        let generation = parameterSyncGeneration
        parameterStateTask?.cancel()
        phase = .sending
        parameterWritesCompleted = false
        pushedParameters = parameters
        if multiStepRun == nil { pushedContext = currentContext() }
        do {
            try await controller.pushAllForAdjustment(
                grind: parameters.grind, motor: parameters.motor, feed: parameters.feed,
                onParameterAdjustment: { [weak self, tracker] in
                    await self?.beginParameterAdjustment()
                    await tracker.markParameterAdjustment()
                },
                onParameterAdjustmentCancelled: { [weak self, tracker] in
                    if await tracker.cancelParameterAdjustment() {
                        await self?.cancelParameterAdjustment()
                    }
                }
            )
            await diagnostics?.log(.info, category: "COMMAND", message: "parametersSent")
            guard generation == parameterSyncGeneration, case .sending = phase else { return }
            parameterWritesCompleted = true
            if !parameterAdjustmentInProgress {
                verifyFinalParameters(parameters, generation: generation)
            } else {
                startParameterStatePolling(generation: generation)
            }
        } catch {
            if generation == parameterSyncGeneration, case .sending = phase {
                cancelParameterAdjustment()
                if let controllerError = error as? GrinderControllerError,
                   case .unsafeParameterState(let state) = controllerError {
                    systemState = await controller.snapshot.state
                    phase = .failure(state == .grinding ? "grinder.busy" : "ready.statePending")
                } else {
                    phase = .failure("push.not.in.place")
                }
            }
            await diagnostics?.log(
                .error, category: "COMMAND", message: "parametersFailed error=\(error.localizedDescription)"
            )
        }
    }

    private func beginParameterAdjustment() {
        parameterAdjustmentInProgress = true
    }

    private func cancelParameterAdjustment() {
        parameterStateTask?.cancel()
        parameterStateTask = nil
        parameterAdjustmentInProgress = false
        parameterWritesCompleted = false
        Task { await tracker.cancelParameterAdjustment() }
    }

    /// 通知可能丢失；写入完成后每 300ms 主动复读真实状态，直到确认刀盘调整结束。
    private func startParameterStatePolling(generation: Int) {
        parameterStateTask?.cancel()
        parameterStateTask = Task { @MainActor [weak self] in
            guard let self else { return }
            while !Task.isCancelled {
                do {
                    try await Task.sleep(for: .milliseconds(300))
                } catch {
                    return
                }
                guard !Task.isCancelled, generation == self.parameterSyncGeneration, self.isConnected,
                      self.parameterAdjustmentInProgress, case .sending = self.phase else { return }
                do {
                    let state = try await self.controller.readSystemState()
                    guard !Task.isCancelled, generation == self.parameterSyncGeneration,
                          self.parameterAdjustmentInProgress, case .sending = self.phase else { return }
                    self.systemState = state
                    switch state {
                    case .idle:
                        _ = await self.tracker.completeParameterAdjustmentFromActiveRead()
                        return
                    case .grinding:
                        continue
                    case .unknown:
                        await self.failParameterAdjustment("ready.statePending", generation: generation)
                        return
                    }
                } catch {
                    guard !Task.isCancelled, generation == self.parameterSyncGeneration,
                          case .sending = self.phase else { return }
                    await self.failParameterAdjustment("push.not.in.place", generation: generation)
                    return
                }
            }
        }
    }

    private func failParameterAdjustment(_ failureKey: String, generation: Int) async {
        guard generation == parameterSyncGeneration, case .sending = phase else { return }
        parameterStateTask?.cancel()
        parameterStateTask = nil
        _ = await tracker.cancelParameterAdjustment()
        guard generation == parameterSyncGeneration, case .sending = phase else { return }
        parameterAdjustmentInProgress = false
        parameterWritesCompleted = false
        phase = .failure(failureKey)
    }

    /// 只有真实空闲后的本次三项回读全部一致，才解锁启动。
    private func verifyFinalParameters(_ parameters: GrindParameters, generation: Int) {
        parameterWritesCompleted = false
        Task { @MainActor [weak self] in
            guard let self else { return }
            do {
                try await self.controller.verifyParameters(
                    grind: parameters.grind, motor: parameters.motor, feed: parameters.feed
                )
                guard generation == self.parameterSyncGeneration, case .sending = self.phase,
                      self.systemState?.isKnownSafeIdle == true else { return }
                self.phase = .readyToStart(parameters)
            } catch {
                guard generation == self.parameterSyncGeneration, case .sending = self.phase else { return }
                self.phase = .failure("push.not.in.place")
                await self.diagnostics?.log(
                    .error, category: "COMMAND", message: "parametersFailed error=\(error.localizedDescription)"
                )
            }
        }
    }

    func acknowledgeStartFailure() { startError = nil }

    func dismissCompletedSession() {
        guard case .completedWithoutRecord = phase else { return }
        multiStepRun = nil
        phase = .idle
    }

    /// 参数页只捕获快照；真正的 BLE 同步由准备页触发。
    func beginPreparation(_ parameters: GrindParameters) {
        preparedStep = GrindStep(parameters: parameters)
        pushedParameters = parameters
        pushedContext = currentContext()
        phase = .awaitingSync
    }

    func beginPreparation(_ plan: GrindStepPlan) {
        multiStepRun = plan.steps.count > 1 ? MultiStepRunState(plan: plan) : nil
        preparedStep = plan.steps[0]
        pushedParameters = plan.steps[0].parameters
        pushedContext = currentContext()
        phase = .awaitingSync
    }

    /// 每个准备入口只允许自动同步一次；重试与重连走手动路径。
    func synchronizePreparedParameters() async {
        guard case .awaitingSync = phase, let parameters = pushedParameters else { return }
        await send(parameters)
    }

    func retryPreparation() async {
        if case .awaitingContinuation = multiStepRun?.transition {
            await continueToNextStep()
            return
        }
        if var run = multiStepRun, run.hasStarted, run.currentStepIndex > 0,
           run.activeOrigin == nil, run.currentStepIndex < run.plan.steps.count,
           isConnected, systemState == .idle {
            run.restartWait(nextSyncAt: now().addingTimeInterval(stepDelay))
            multiStepRun = run
            phase = .idle
            scheduleNextStepSynchronization()
            return
        }
        guard let parameters = pushedParameters else { return }
        await send(parameters)
    }

    func continueToNextStep() async {
        guard isConnected, systemState == .idle, var run = multiStepRun,
              run.hasStarted, run.activeOrigin == nil,
              run.currentStepIndex < run.plan.steps.count,
              case .awaitingContinuation = run.transition else { return }
        run.restartWait(nextSyncAt: now().addingTimeInterval(stepDelay))
        multiStepRun = run
        phase = .idle
        scheduleNextStepSynchronization()
    }

    /// 自动重连只恢复同一份准备快照，等待用户主动重新同步，不写任何命令。
    func restorePreparation(from previous: GrindSessionCoordinator) {
        if case .completedWithoutRecord = previous.phase {
            multiStepRun = previous.multiStepRun
            recordsCurrentAppSession = previous.recordsCurrentAppSession
            phase = .completedWithoutRecord
            return
        }
        guard let parameters = previous.pushedParameters else { return }
        pushedParameters = parameters
        preparedStep = previous.preparedStep
        pushedContext = previous.pushedContext
        multiStepRun = previous.multiStepRun
        if multiStepRun?.hasStarted == true {
            multiStepRun?.interruptForDisconnect()
        }
        recordsCurrentAppSession = previous.recordsCurrentAppSession
        phase = .failure("ready.resyncRequired")
    }

    func endRemainingSteps() {
        guard let run = multiStepRun, run.hasStarted,
              run.activeOrigin == nil else { return }
        switch phase {
        case .starting, .grinding, .completedWithoutRecord:
            return
        case .idle, .awaitingSync, .sending, .readyToStart, .failure:
            finalizeMultiStepRun(status: .incomplete)
        }
    }

    /// 返回配置列表只退出 App 准备状态，不写入停止或清除命令。
    func cancelPreparation() {
        guard multiStepRun?.hasStarted != true else { return }
        switch phase {
        case .awaitingSync, .sending, .readyToStart, .failure:
            break
        case .idle, .starting, .grinding, .completedWithoutRecord:
            return
        }
        parameterSyncGeneration += 1
        pushedParameters = nil
        preparedStep = nil
        pushedContext = nil
        multiStepRun = nil
        cancelParameterAdjustment()
        startError = nil
        phase = .idle
    }

    /// 仅 readyToStart 状态可启动；启动后等待 SYS_STATE 通知驱动会话页（不做乐观假设）。
    func start() async {
        guard !isAppControlDisabled,
              isConnected, case .readyToStart(let parameters) = phase else { return }
        startError = nil
        if var run = multiStepRun {
            run.captureRecordingPreferenceIfNeeded(controlPreferences?.isRecordingEnabled ?? true)
            recordsCurrentAppSession = run.recordingEnabledAtFirstAppStart ?? true
            multiStepRun = run
        } else {
            recordsCurrentAppSession = controlPreferences?.isRecordingEnabled ?? true
        }
        phase = .starting
        await tracker.markAppInitiatedStart()
        do {
            try await controller.start()
            await diagnostics?.log(.info, category: "COMMAND", message: "smartStart")
        } catch {
            if case .starting = phase {
                systemState = await controller.snapshot.state
                await tracker.cancelAppInitiatedStart()
                phase = .readyToStart(parameters)
                if let controllerError = error as? GrinderControllerError,
                   case .unsafeStartState(.grinding) = controllerError {
                    startError = "grinder.busy"
                } else {
                    startError = "start.failed"
                }
            }
            await diagnostics?.log(
                .error, category: "COMMAND", message: "startFailed error=\(error.localizedDescription)"
            )
        }
    }

    /// 停止：标记手动停止（记录带标记），写 BOOT_SIGN=4（§5.1）。
    func stop() async throws {
        if let run = multiStepRun {
            guard !isAppControlDisabled, run.activeOrigin == .appInitiated else { return }
        } else {
            guard !isPhysicalSessionActive else { return }
        }
        multiStepRun?.abandonRemainingSteps()
        await tracker.markManualStopRequested()
        try await controller.stop()
        await diagnostics?.log(.info, category: "COMMAND", message: "stopCommand")
    }

    private func handleDisconnect() {
        isConnected = false
        parameterSyncGeneration += 1
        Task { await diagnostics?.log(.warning, category: "CONNECTION", message: "disconnected") }
        systemState = nil
        parameterAdjustmentInProgress = false
        parameterWritesCompleted = false
        nextStepGeneration += 1
        nextStepTask?.cancel()
        nextStepTask = nil
        if case .completedWithoutRecord = phase {
            onDisconnect?()
            return
        }
        var preservesRun = false
        if let run = multiStepRun, run.hasStarted {
            if case .finished = run.transition {
                preservesRun = false
            } else {
                preservesRun = true
                multiStepRun?.interruptForDisconnect()
            }
        }
        if preservesRun {
            // 保留完整运行和当前步骤快照；重连后只能手动继续。
        } else {
            switch phase {
            case .awaitingSync, .sending, .readyToStart, .failure:
                break // 保留准备快照，供重连后的手动重新同步使用。
            case .idle, .starting, .grinding, .completedWithoutRecord:
                pushedParameters = nil
                preparedStep = nil
                pushedContext = nil
            }
        }
        physicalGrinderName = nil
        phase = .failure("grinder.not.connected")
        onDisconnect?()
    }

    /// 状态通知始终反映真实设备；物理运行不会因此被改写成 App 会话。
    private func updateSystemState(_ state: GrinderSystemState) {
        systemState = state
        if case .unknown = state, case .sending = phase {
            let generation = parameterSyncGeneration
            Task { @MainActor [weak self] in
                await self?.failParameterAdjustment("ready.statePending", generation: generation)
            }
        }
        if case .waiting = multiStepRun?.transition, state != .idle {
            interruptNextStepSynchronization()
        }
    }

    private func interruptNextStepSynchronization() {
        nextStepGeneration += 1
        nextStepTask?.cancel()
        nextStepTask = nil
        multiStepRun?.requireContinuation()
        phase = .failure("ready.resyncRequired")
    }

    private func finalizeMultiStepRun(status: GrindRunStatus) {
        nextStepGeneration += 1
        nextStepTask?.cancel()
        nextStepTask = nil
        guard let run = multiStepRun else { return }
        let context = pushedContext ?? .empty
        if run.recordingEnabledAtFirstAppStart == true, !run.includesPhysicalStep,
           let record = RecordFactory.makeMultiStepRecord(
            snapshots: run.outcomes, plannedStepCount: run.plan.steps.count,
            status: status, context: context
           ) {
            completedRecord = record
            modelContext.insert(record)
            try? modelContext.save()
            multiStepRun = nil
            phase = .idle
            showsQuickCapture = true
            onQuickCapture?(self)
        } else {
            var finishedRun = run
            finishedRun.finish(status: status)
            multiStepRun = finishedRun
            completedRecord = nil
            showsQuickCapture = false
            phase = .completedWithoutRecord
        }
        pushedParameters = nil
        preparedStep = nil
        pushedContext = nil
    }

    private func scheduleNextStepSynchronization() {
        nextStepGeneration += 1
        let generation = nextStepGeneration
        let stepIndex = multiStepRun?.currentStepIndex
        nextStepTask?.cancel()
        nextStepTask = Task { @MainActor [weak self] in
            guard let self, let stepIndex else { return }
            do {
                try await self.stepSleep(.seconds(stepDelay))
            } catch {
                return
            }
            guard !Task.isCancelled, generation == self.nextStepGeneration,
                  let run = self.multiStepRun, run.currentStepIndex == stepIndex,
                  case .waiting = run.transition, self.isConnected else { return }
            do {
                let state = try await self.controller.readSystemState()
                guard !Task.isCancelled, generation == self.nextStepGeneration,
                      let current = self.multiStepRun, current.currentStepIndex == stepIndex,
                      case .waiting = current.transition, self.isConnected else { return }
                self.systemState = state
                guard state == .idle else {
                    self.interruptNextStepSynchronization()
                    return
                }
                var synchronizing = current
                synchronizing.markSynchronizingCurrentStep()
                self.multiStepRun = synchronizing
                await self.send(synchronizing.plan.steps[stepIndex].parameters)
            } catch is CancellationError {
                return
            } catch {
                guard generation == self.nextStepGeneration else { return }
                self.interruptNextStepSynchronization()
            }
        }
    }

    private func currentContext() -> RecordFactory.ConfigContext {
        var context = contextProvider()
        if let deviceName { context.grinderName = deviceName }
        return context
    }

    private func handle(_ event: SessionEvent) {
        switch event {
        case .sessionStarted(let origin, let at):
            if origin == .physicalButton {
                physicalGrinderName = currentContext().grinderName
                if var run = multiStepRun, run.activeOrigin == nil,
                   case .readyToStart = phase {
                    run.markStarted(origin: origin)
                    multiStepRun = run
                    phase = .grinding(startedAt: at)
                } else if pushedParameters != nil {
                    switch phase {
                    case .awaitingSync, .sending, .failure:
                        // 未完成校验的准备工作不能沿用为下一次启动的就绪承诺。
                        parameterWritesCompleted = false
                        phase = .failure("ready.resyncRequired")
                    case .idle, .readyToStart, .starting, .grinding, .completedWithoutRecord:
                        break
                    }
                }
            } else {
                multiStepRun?.markStarted(origin: origin)
                phase = .grinding(startedAt: at)
            }
            Task {
                await diagnostics?.log(
                    .info, category: "SESSION",
                    message: "sessionStarted origin=\(origin.rawValue) device=\(currentContext().grinderName)"
                )
            }
        case .sessionCompleted(let summary):
            if var run = multiStepRun, run.activeOrigin == summary.origin {
                run.completeActiveStep(with: summary)
                let completedContext = pushedContext ?? .empty
                Task {
                    await diagnostics?.log(
                        .info, category: "SESSION",
                        message: "sessionCompleted origin=\(summary.origin.rawValue) device=\(completedContext.grinderName ?? "—") step=\(run.currentStepIndex + 1)/\(run.plan.steps.count)"
                    )
                }
                if run.abandonsRemaining || summary.manuallyStopped {
                    multiStepRun = run
                    finalizeMultiStepRun(status: .incomplete)
                    return
                }
                if run.currentStepIndex + 1 < run.plan.steps.count {
                    run.waitForNextStep(nextSyncAt: now().addingTimeInterval(stepDelay))
                    multiStepRun = run
                    pushedParameters = run.plan.steps[run.currentStepIndex].parameters
                    phase = .idle
                    scheduleNextStepSynchronization()
                    return
                }
                multiStepRun = run
                finalizeMultiStepRun(status: summary.manuallyStopped ? .incomplete : .complete)
                return
            }
            // 物理运行只更新设备状态，不生成记录或快捷补录。
            if summary.origin == .physicalButton {
                let completedGrinderName = physicalGrinderName
                Task {
                    await diagnostics?.log(
                        .info, category: "SESSION",
                        message: "sessionCompleted origin=physicalButton device=\(completedGrinderName ?? "—")"
                    )
                }
                physicalGrinderName = nil
                return
            }
            let context = pushedContext ?? .empty
            Task {
                await diagnostics?.log(
                    .info, category: "SESSION",
                    message: "sessionCompleted origin=appInitiated device=\(context.grinderName ?? "—")"
                )
            }
            if !recordsCurrentAppSession {
                completedRecord = nil
                pushedParameters = nil
                preparedStep = nil
                pushedContext = nil
                showsQuickCapture = false
                phase = .completedWithoutRecord
                return
            }
            let record = RecordFactory.makeRecord(
                from: summary, parameters: pushedParameters,
                context: context
            )
            completedRecord = record
            modelContext.insert(record)
            try? modelContext.save()
            pushedParameters = nil
            pushedContext = nil
            phase = .idle
            showsQuickCapture = true
            onQuickCapture?(self)
        case .parameterAdjustmentStarted:
            break
        case .parameterAdjustmentCompleted:
            parameterStateTask?.cancel()
            parameterStateTask = nil
            parameterAdjustmentInProgress = false
            systemState = .idle
            if parameterWritesCompleted, case .sending = phase, let parameters = pushedParameters {
                verifyFinalParameters(parameters, generation: parameterSyncGeneration)
            }
        }
    }
}

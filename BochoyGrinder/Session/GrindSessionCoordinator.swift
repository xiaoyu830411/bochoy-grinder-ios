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

    private struct ConnectionGeneration {
        let id: Int
        let controller: GrinderController
        let systemStateSnapshot: @Sendable () async -> GrinderSystemState?
        let tracker: SessionTracker
    }

    private var connection: ConnectionGeneration?
    private var nextConnectionID = 1
    private var controller: GrinderController { connection!.controller }
    private var systemStateSnapshot: @Sendable () async -> GrinderSystemState? {
        connection!.systemStateSnapshot
    }
    private var tracker: SessionTracker { connection!.tracker }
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
    private(set) var parametersAlreadyInPlace = false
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
    private var nextStepRecoveryTask: Task<Void, Never>?
    private var startRecoveryTask: Task<Void, Never>?
    private var parameterStateTask: Task<Void, Never>?
    private var grindingRecoveryTask: Task<Void, Error>?
    private var parameterSyncGeneration = 0
    private var nextStepGeneration = 0
    private var didDisconnect = false

    private(set) var phase: Phase = .idle
    private(set) var startError: String?
    private(set) var sessionResultError: String?
    private(set) var isConnected = false
    private(set) var systemState: GrinderSystemState?
    private var systemStateRevision = 0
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
        guard case .readyToStart = phase else { return false }
        return !isConnected || systemState?.isKnownSafeIdle == true
    }
    var isAppControlDisabled: Bool { controlPreferences?.isAppControlDisabled ?? false }
    var deviceName: String?
    var onDemandConnection: (@MainActor () async throws -> Void)?
    var onDisconnect: (() -> Void)?
    var onQuickCapture: ((GrindSessionCoordinator) -> Void)?
    var showsQuickCapture = false

    init(
        transport: GATTTransport?,
        modelContext: ModelContext,
        contextProvider: @escaping () -> RecordFactory.ConfigContext,
        controlPreferences: GrinderControlPreferenceStore? = nil,
        diagnostics: DiagnosticLog? = nil,
        now: @escaping @MainActor () -> Date = Date.init,
        stepDelay: TimeInterval = MultiStepTiming.standardDelay,
        sleep: @escaping @MainActor (Duration) async throws -> Void = { try await Task.sleep(for: $0) },
        systemStateSnapshot: (@Sendable () async -> GrinderSystemState?)? = nil
    ) {
        if let transport {
            let sessionTransport: any GATTTransport
            if let diagnostics {
                sessionTransport = LoggingGATTTransport(transport: transport, diagnostics: diagnostics)
            } else {
                sessionTransport = transport
            }
            let controller = GrinderController(transport: sessionTransport)
            let tracker = SessionTracker(transport: sessionTransport, diagnostics: diagnostics)
            connection = ConnectionGeneration(
                id: 0,
                controller: controller,
                systemStateSnapshot: systemStateSnapshot ?? { await controller.snapshot.state },
                tracker: tracker
            )
        } else {
            connection = nil
        }
        self.diagnostics = diagnostics
        self.modelContext = modelContext
        self.contextProvider = contextProvider
        self.controlPreferences = controlPreferences
        self.now = now
        self.stepDelay = stepDelay
        self.stepSleep = sleep
    }

    private func replaceConnection(with transport: GATTTransport) async {
        eventsTask?.cancel()
        stateTask?.cancel()
        let snapshot: SessionTrackerSnapshot?
        if let connection {
            snapshot = await connection.tracker.captureSnapshot()
        } else {
            snapshot = nil
        }
        let sessionTransport: any GATTTransport
        if let diagnostics {
            sessionTransport = LoggingGATTTransport(transport: transport, diagnostics: diagnostics)
        } else {
            sessionTransport = transport
        }
        let controller = GrinderController(transport: sessionTransport)
        let tracker = SessionTracker(transport: sessionTransport, diagnostics: diagnostics)
        if let snapshot {
            await tracker.restoreSnapshot(snapshot)
        }
        connection = ConnectionGeneration(
            id: nextConnectionID,
            controller: controller,
            systemStateSnapshot: { await controller.snapshot.state },
            tracker: tracker
        )
        didDisconnect = false
        isConnected = false
        nextConnectionID += 1
    }

    func connect(transport newTransport: GATTTransport? = nil) async throws {
        if let newTransport {
            await replaceConnection(with: newTransport)
        }
        guard let generation = connection else { throw TransportError.notConnected }
        let connectionID = generation.id
        try await generation.controller.initialize()
        await generation.tracker.start()
        let stream = await generation.tracker.events // 先注册订阅再启动消费（热流不重放）
        let stateStream = await generation.tracker.stateEvents
        eventsTask = Task { @MainActor [weak self] in
            for await event in stream {
                guard let self, self.connection?.id == connectionID else { return }
                self.handle(event)
            }
            guard let self, self.connection?.id == connectionID else { return }
            self.handleDisconnect()
        }
        stateTask = Task { @MainActor [weak self] in
            for await state in stateStream {
                guard let self, self.connection?.id == connectionID else { return }
                self.updateSystemState(state)
            }
        }
        let state = await generation.systemStateSnapshot()
        guard connection?.id == connectionID, !didDisconnect else { return }
        systemState = state
        isConnected = true
        await diagnostics?.log(
            .info, category: "CONNECTION", message: "connected device=\(currentContext().grinderName)"
        )
    }

    /// 发送当前参数（ADR 0004）。回读一致才进入 readyToStart（DECISIONS §4）。
    func send(_ parameters: GrindParameters) async {
        await send(parameters, notWrittenReconnectsRemaining: 1)
    }

    private func send(_ parameters: GrindParameters, notWrittenReconnectsRemaining: Int) async {
        if !isConnected {
            do {
                try await onDemandConnection?()
            } catch {
                phase = .failure("grinder.not.connected")
                return
            }
        }
        guard isConnected, let commandConnection = connection else {
            phase = .failure("grinder.not.connected")
            return
        }
        let commandConnectionID = commandConnection.id
        if case .grinding = phase { return }
        parameterSyncGeneration += 1
        let generation = parameterSyncGeneration
        parameterStateTask?.cancel()
        phase = .sending
        parameterWritesCompleted = false
        parametersAlreadyInPlace = false
        pushedParameters = parameters
        if multiStepRun == nil { pushedContext = currentContext() }
        let stateRevision = systemStateRevision
        do {
            let outcome = try await controller.pushAllForAdjustment(
                grind: parameters.grind, motor: parameters.motor, feed: parameters.feed,
                onParameterAdjustment: { [weak self, tracker] in
                    guard await self?.isCurrentConnection(commandConnectionID) == true else { return }
                    await self?.beginParameterAdjustment()
                    await tracker.markParameterAdjustment()
                },
                onParameterAdjustmentCancelled: { [weak self, tracker] in
                    guard await self?.isCurrentConnection(commandConnectionID) == true else { return }
                    if await tracker.cancelParameterAdjustment() {
                        await self?.cancelParameterAdjustment()
                    }
                }
            )
            guard connection?.id == commandConnectionID else { return }
            await diagnostics?.log(.info, category: "COMMAND", message: "parametersSent")
            guard generation == parameterSyncGeneration, case .sending = phase else { return }
            if case let .alreadyInPlace(activelyReadState) = outcome {
                if stateRevision == systemStateRevision { systemState = activelyReadState }
                guard isConnected else { return }
                if systemState?.isKnownSafeIdle == true {
                    parametersAlreadyInPlace = true
                    phase = .readyToStart(parameters)
                } else {
                    phase = .failure(systemState == .grinding ? "grinder.busy" : "ready.statePending")
                }
                return
            }
            parameterWritesCompleted = true
            if !parameterAdjustmentInProgress {
                verifyFinalParameters(parameters, generation: generation)
            } else {
                startParameterStatePolling(generation: generation)
            }
        } catch {
            guard connection?.id == commandConnectionID else { return }
            if case .writeUnknown = error as? GrinderCommandError {
                await recoverUnknownParameterWrite(parameters)
                return
            }
            if notWrittenReconnectsRemaining > 0, !isConnected,
               case .notWritten(.parameterTransportFailed) = error as? GrinderCommandError {
                if let run = multiStepRun, run.hasStarted, run.currentStepIndex > 0 {
                    multiStepRun?.interruptForDisconnect()
                    startNextStepRecovery()
                } else {
                    await send(parameters, notWrittenReconnectsRemaining: notWrittenReconnectsRemaining - 1)
                }
                return
            }
            if generation == parameterSyncGeneration, case .sending = phase {
                cancelParameterAdjustment()
                if let controllerError = underlyingControllerError(from: error),
                   case .unsafeParameterState = controllerError {
                    let state = await systemStateSnapshot()
                    guard generation == parameterSyncGeneration, case .sending = phase, isConnected else { return }
                    systemState = state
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

    private func recoverUnknownParameterWrite(_ parameters: GrindParameters) async {
        parameterSyncGeneration += 1
        let generation = parameterSyncGeneration
        phase = .sending
        verifyFinalParameters(parameters, generation: generation)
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

    /// 通知可能丢失；写入完成后主动复读真实状态，断连时换 Transport 继续只读检查。
    private func startParameterStatePolling(generation: Int) {
        parameterStateTask?.cancel()
        parameterStateTask = Task { @MainActor [weak self] in
            guard let self else { return }
            var schedule = ResultCheckSchedule()
            var nextDelay: Duration?
            while !Task.isCancelled {
                let delay = nextDelay ?? (self.isConnected ? .milliseconds(300) : .zero)
                nextDelay = nil
                if delay > .zero {
                    do {
                        // 轮询节拍是真实时间节流（300ms），不用可注入 sleep；
                        // 其节奏由真实时间测试断言，测试注入的睡眠记录只覆盖校验与闸门。
                        try await Task.sleep(for: delay)
                    } catch {
                        return
                    }
                }
                guard !Task.isCancelled, generation == self.parameterSyncGeneration,
                      self.parameterAdjustmentInProgress, case .sending = self.phase else { return }
                if !self.isConnected {
                    do {
                        try await self.onDemandConnection?()
                        guard self.isConnected else { throw TransportError.notConnected }
                    } catch {
                        guard generation == self.parameterSyncGeneration, case .sending = self.phase else { return }
                        switch schedule.recordFailedCheck(requiresReconnect: true) {
                        case .retry(let delay):
                            nextDelay = delay
                            continue
                        case .failed:
                            await self.failParameterAdjustment("push.unconfirmed", generation: generation)
                            return
                        }
                    }
                }
                do {
                    let state = try await self.controller.readSystemState()
                    guard !Task.isCancelled, generation == self.parameterSyncGeneration,
                          self.parameterAdjustmentInProgress, case .sending = self.phase else { return }
                    guard self.isConnected else { throw TransportError.disconnected }
                    schedule.recordSuccessfulCheck()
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
                    if let controllerError = error as? GrinderControllerError,
                       case .systemStateUnavailable = controllerError {
                        await self.failParameterAdjustment("push.unconfirmed", generation: generation)
                        return
                    }
                    switch schedule.recordFailedCheck(requiresReconnect: !self.isConnected) {
                    case .retry(var delay):
                        if !self.isConnected && schedule.consecutiveFailures == 1 { delay = .zero }
                        nextDelay = delay
                        continue
                    case .failed:
                        await self.failParameterAdjustment("push.unconfirmed", generation: generation)
                        return
                    }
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
    @discardableResult
    private func verifyFinalParameters(_ parameters: GrindParameters, generation: Int) -> Task<Void, Never> {
        parameterWritesCompleted = false
        return Task { @MainActor [weak self] in
            guard let self else { return }
            var attempt = 1
            var resultSchedule = ResultCheckSchedule()
            let deadline = self.now().addingTimeInterval(3)
            var lastMismatch: GrinderControllerError?
            while true {
                guard generation == self.parameterSyncGeneration, case .sending = self.phase else { return }
                if !self.isConnected {
                    do {
                        try await self.onDemandConnection?()
                        guard self.isConnected else { throw TransportError.notConnected }
                    } catch {
                        switch resultSchedule.recordFailedCheck(requiresReconnect: true) {
                        case .retry(let delay):
                            do {
                                try await self.stepSleep(delay)
                            } catch {
                                return
                            }
                            continue
                        case .failed:
                            self.phase = .failure("push.unconfirmed")
                            await self.logFinalVerificationFailure(
                                error, attempts: resultSchedule.consecutiveFailures
                            )
                            return
                        }
                    }
                    continue
                }
                if let lastMismatch, self.now() > deadline {
                    self.phase = .failure("push.not.in.place")
                    await self.logFinalVerificationFailure(lastMismatch, attempts: attempt - 1)
                    return
                }
                do {
                    let stateRevision = self.systemStateRevision
                    try await self.controller.verifyParameters(
                        grind: parameters.grind, motor: parameters.motor, feed: parameters.feed
                    )
                    guard generation == self.parameterSyncGeneration, case .sending = self.phase else { return }
                    guard self.isConnected else {
                        throw GrinderControllerError.parameterTransportFailed(.feedRPM)
                    }
                    let activelyReadState = await self.systemStateSnapshot()
                    guard generation == self.parameterSyncGeneration, case .sending = self.phase else { return }
                    guard self.isConnected else {
                        throw GrinderControllerError.parameterTransportFailed(.feedRPM)
                    }
                    if stateRevision == self.systemStateRevision { self.systemState = activelyReadState }
                    if self.systemState?.isKnownSafeIdle == true {
                        _ = await self.tracker.completeParameterAdjustmentFromActiveRead()
                        guard generation == self.parameterSyncGeneration, case .sending = self.phase,
                              self.isConnected else { return }
                        self.phase = .readyToStart(parameters)
                    } else {
                        self.phase = .failure(
                            self.systemState == .grinding ? "grinder.busy" : "ready.statePending"
                        )
                    }
                    return
                } catch {
                    guard generation == self.parameterSyncGeneration, case .sending = self.phase else { return }
                    // transport／decode 均为“结果读不到”，进入统一三次完整检查（ADR 0019）。
                    let isResultUnreadable: Bool
                    if let controllerError = error as? GrinderControllerError {
                        switch controllerError {
                        case .parameterTransportFailed, .parameterDecodeFailed:
                            isResultUnreadable = true
                        default:
                            isResultUnreadable = false
                        }
                    } else {
                        isResultUnreadable = false
                    }
                    if isResultUnreadable {
                        let requiresReconnect = !self.isConnected
                        switch resultSchedule.recordFailedCheck(requiresReconnect: requiresReconnect) {
                        case .retry(var delay):
                            if requiresReconnect && resultSchedule.consecutiveFailures == 1 { delay = .zero }
                            if delay > .zero {
                                do {
                                    try await self.stepSleep(delay)
                                } catch {
                                    return
                                }
                            }
                            guard generation == self.parameterSyncGeneration, case .sending = self.phase else { return }
                            continue
                        case .failed:
                            self.phase = .failure("push.unconfirmed")
                            await self.logFinalVerificationFailure(
                                error, attempts: resultSchedule.consecutiveFailures
                            )
                            return
                        }
                    }
                    if case .notInPlace = error as? GrinderControllerError {
                        resultSchedule.recordSuccessfulCheck()
                    }
                    if let controllerError = error as? GrinderControllerError,
                       case .notInPlace = controllerError, attempt < 11, self.now() < deadline {
                        lastMismatch = controllerError
                        attempt += 1
                        do {
                            try await self.stepSleep(.milliseconds(300))
                        } catch {
                            return
                        }
                        guard generation == self.parameterSyncGeneration, case .sending = self.phase,
                              self.isConnected else { return }
                        continue
                    }
                    if let controllerError = error as? GrinderControllerError,
                       case let .unsafeParameterState(state) = controllerError {
                        self.systemState = state
                        self.phase = .failure(state == .grinding ? "grinder.busy" : "ready.statePending")
                    } else {
                        self.phase = .failure("push.not.in.place")
                    }
                    await self.logFinalVerificationFailure(error, attempts: attempt)
                    return
                }
            }
        }
    }

    private func logFinalVerificationFailure(_ error: Error, attempts: Int) async {
        var details = "error=\(error.localizedDescription)"
        if let controllerError = error as? GrinderControllerError {
            switch controllerError {
            case let .notInPlace(characteristic, expected, actual):
                details = "kind=mismatch characteristic=\(characteristic) expected=\(expected) "
                    + "actual=\(actual) attempts=\(attempts)"
            case let .parameterTransportFailed(characteristic):
                details = "kind=transport characteristic=\(characteristic) attempts=\(attempts)"
            case let .parameterDecodeFailed(characteristic):
                details = "kind=decode characteristic=\(characteristic) attempts=\(attempts)"
            default:
                break
            }
        }
        await diagnostics?.log(.error, category: "COMMAND", message: "parametersFailed \(details)")
    }

    private func recoverUnknownStart(_ parameters: GrindParameters) async {
        if let startRecoveryTask {
            await startRecoveryTask.value
            return
        }
        let task = Task { @MainActor [weak self] in
            guard let self else { return }
            await self.performUnknownStartRecovery(parameters)
        }
        startRecoveryTask = task
        defer { startRecoveryTask = nil }
        await task.value
    }

    private func performUnknownStartRecovery(_ parameters: GrindParameters) async {
        if case .grinding = phase { return }
        phase = .starting
        var schedule = ResultCheckSchedule()
        while case .starting = phase {
            if !isConnected {
                do {
                    try await onDemandConnection?()
                    guard isConnected else { throw TransportError.notConnected }
                } catch {
                    switch schedule.recordFailedCheck(requiresReconnect: true) {
                    case .retry(let delay):
                        do { try await stepSleep(delay) } catch { return }
                    case .failed:
                        phase = .readyToStart(parameters)
                        startError = "start.failed"
                        return
                    }
                    continue
                }
            }
            do {
                let state = try await controller.readSystemState()
                schedule.recordSuccessfulCheck()
                systemState = state
                await tracker.ingestActivelyReadState(state, at: now())
                switch state {
                case .grinding:
                    return
                case .idle:
                    phase = .readyToStart(parameters)
                    startError = "start.unconfirmed"
                    return
                case .unknown:
                    phase = .readyToStart(parameters)
                    startError = "start.failed"
                    return
                }
            } catch {
                let requiresReconnect = !isConnected
                switch schedule.recordFailedCheck(requiresReconnect: requiresReconnect) {
                case .retry(var delay):
                    if requiresReconnect && schedule.consecutiveFailures == 1 { delay = .zero }
                    if delay > .zero {
                        do { try await stepSleep(delay) } catch { return }
                    }
                case .failed:
                    phase = .readyToStart(parameters)
                    startError = "start.failed"
                    return
                }
            }
        }
    }

    func acknowledgeStartFailure() { startError = nil }

    func recheckSessionResult() async {
        guard case .grinding = phase else { return }
        try? await recoverGrindingResult()
    }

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

    func recheckParameters() async {
        guard case .failure("push.unconfirmed") = phase,
              let parameters = pushedParameters else { return }
        parameterSyncGeneration += 1
        let generation = parameterSyncGeneration
        phase = .sending
        await verifyFinalParameters(parameters, generation: generation).value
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
        await start(notWrittenReconnectsRemaining: 1)
    }

    private func start(notWrittenReconnectsRemaining: Int) async {
        guard !isAppControlDisabled, case .readyToStart = phase else { return }
        if !isConnected {
            do {
                try await onDemandConnection?()
            } catch {
                return
            }
        }
        guard isConnected, let commandConnection = connection,
              case .readyToStart(let parameters) = phase else { return }
        let commandConnectionID = commandConnection.id
        startError = nil
        if var run = multiStepRun {
            run.captureRecordingPreferenceIfNeeded(controlPreferences?.isRecordingEnabled ?? true)
            recordsCurrentAppSession = run.recordingEnabledAtFirstAppStart ?? true
            multiStepRun = run
        } else {
            recordsCurrentAppSession = controlPreferences?.isRecordingEnabled ?? true
        }
        phase = .starting
        do {
            try await controller.start(onSmartStart: { [tracker] in
                await tracker.markAppInitiatedStart()
            })
            guard connection?.id == commandConnectionID else { return }
            await diagnostics?.log(.info, category: "COMMAND", message: "smartStart")
        } catch {
            guard connection?.id == commandConnectionID else { return }
            if notWrittenReconnectsRemaining > 0, !isConnected,
               case .notWritten(.parameterTransportFailed) = error as? GrinderCommandError {
                phase = .readyToStart(parameters)
                await start(notWrittenReconnectsRemaining: notWrittenReconnectsRemaining - 1)
                return
            }
            if case .writeUnknown(.smartStart) = error as? GrinderCommandError {
                await recoverUnknownStart(parameters)
                return
            }
            if case .starting = phase {
                let state = await systemStateSnapshot()
                guard isConnected, case .starting = phase else { return }
                systemState = state
                await tracker.cancelAppInitiatedStart()
                guard isConnected, case .starting = phase else { return }
                phase = .readyToStart(parameters)
                if let controllerError = underlyingControllerError(from: error),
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
        if !isConnected {
            try await onDemandConnection?()
        }
        guard isConnected else { throw TransportError.notConnected }
        if let run = multiStepRun {
            guard !isAppControlDisabled, run.activeOrigin == .appInitiated else { return }
        } else {
            guard !isPhysicalSessionActive else { return }
        }
        multiStepRun?.abandonRemainingSteps()
        do {
            let outcome = try await controller.stop(onStopRequested: { [tracker] in
                await tracker.markManualStopRequested()
            })
            if outcome == .stopWritten {
                await diagnostics?.log(.info, category: "COMMAND", message: "stopCommand")
            }
        } catch {
            if case .writeUnknown(.stop) = error as? GrinderCommandError {
                try await recoverGrindingResult()
                if case .grinding = phase { throw GrinderCommandError.writeUnknown(.stop) }
                return
            }
            throw error
        }
    }

    private func recoverGrindingResult() async throws {
        if let grindingRecoveryTask {
            try await grindingRecoveryTask.value
            return
        }
        let task = Task { @MainActor [weak self] in
            guard let self else { return }
            try await self.performGrindingRecovery()
        }
        grindingRecoveryTask = task
        defer { grindingRecoveryTask = nil }
        try await task.value
    }

    private func performGrindingRecovery() async throws {
        sessionResultError = nil
        var schedule = ResultCheckSchedule()
        while case .grinding = phase {
            if !isConnected {
                do {
                    try await onDemandConnection?()
                    guard isConnected else { throw TransportError.notConnected }
                } catch {
                    switch schedule.recordFailedCheck(requiresReconnect: true) {
                    case .retry(let delay):
                        do { try await stepSleep(delay) } catch { throw CancellationError() }
                    case .failed:
                        sessionResultError = "session.unconfirmed"
                        throw GrinderCommandError.writeUnknown(.stop)
                    }
                    continue
                }
            }
            do {
                let state = try await controller.readSystemState()
                schedule.recordSuccessfulCheck()
                systemState = state
                await diagnostics?.log(.info, category: "SESSION", message: "sessionRecovered state=\(state)")
                await tracker.ingestActivelyReadState(state, at: now())
                return
            } catch {
                if let commandError = error as? GrinderCommandError { throw commandError }
                let requiresReconnect = !isConnected
                switch schedule.recordFailedCheck(requiresReconnect: requiresReconnect) {
                case .retry(var delay):
                    if requiresReconnect && schedule.consecutiveFailures == 1 { delay = .zero }
                    if delay > .zero {
                        do { try await stepSleep(delay) } catch { throw CancellationError() }
                    }
                case .failed:
                    sessionResultError = "session.unconfirmed"
                    throw GrinderCommandError.writeUnknown(.stop)
                }
            }
        }
    }

    private func handleDisconnect() {
        let continuesParameterOperation: Bool
        if case .sending = phase { continuesParameterOperation = true } else { continuesParameterOperation = false }
        let continuesStartOperation: Bool
        if case .starting = phase { continuesStartOperation = true } else { continuesStartOperation = false }
        let continuesGrindingSession: Bool
        if case .grinding = phase {
            continuesGrindingSession = multiStepRun?.activeOrigin != .physicalButton
        } else {
            continuesGrindingSession = false
        }
        let resumesWaitingStep: Bool
        if case .waiting = multiStepRun?.transition {
            resumesWaitingStep = multiStepRun?.activeOrigin == nil && !continuesParameterOperation
        } else {
            resumesWaitingStep = false
        }
        didDisconnect = true
        isConnected = false
        if !continuesParameterOperation && !continuesStartOperation && !continuesGrindingSession {
            parameterSyncGeneration += 1
        }
        Task { await diagnostics?.log(.warning, category: "CONNECTION", message: "disconnected") }
        systemState = nil
        if !continuesParameterOperation {
            parameterAdjustmentInProgress = false
            parameterWritesCompleted = false
        }
        if continuesParameterOperation && parameterAdjustmentInProgress {
            startParameterStatePolling(generation: parameterSyncGeneration)
        }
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
                if !continuesGrindingSession {
                    multiStepRun?.interruptForDisconnect()
                }
            }
        }
        if preservesRun {
            // 保留完整运行和当前步骤快照；重连后只能手动继续。
        } else {
            switch phase {
            case .awaitingSync, .sending, .readyToStart, .failure:
                break // 保留准备快照，供重连后的手动重新同步使用。
            case .starting:
                break // 保留启动快照与 pending start，恢复过程只读确认结果。
            case .grinding:
                break // 保留已确认会话与记录上下文，恢复读取仍可能完成原记录。
            case .idle, .completedWithoutRecord:
                pushedParameters = nil
                preparedStep = nil
                pushedContext = nil
            }
        }
        physicalGrinderName = nil
        if case .readyToStart = phase {
            // 已验证的准备快照属于稳定领域会话，不因 Transport 断连失效。
        } else if continuesParameterOperation || continuesStartOperation || continuesGrindingSession {
            // 当前命令的恢复驱动者会换连接继续只读检查，断连本身不是领域失败。
        } else {
            phase = .failure("grinder.not.connected")
        }
        onDisconnect?()
        if continuesGrindingSession {
            Task { @MainActor [weak self] in
                try? await self?.recoverGrindingResult()
            }
        } else if continuesStartOperation {
            // 启动写已发出但结果未知（含写成功后流结束）：只读确认结果，绝不重发启动（ADR 0019）。
            // 预检断连（写未发出）属确定未写，由 start 自身的重试续做，不在此驱动。
            Task { @MainActor [weak self] in
                guard let self, let parameters = self.pushedParameters else { return }
                let snapshot = await self.tracker.captureSnapshot()
                guard snapshot.pendingAppStart else { return }
                await self.recoverUnknownStart(parameters)
            }
        } else if resumesWaitingStep {
            startNextStepRecovery()
        }
    }

    private func startNextStepRecovery() {
        guard nextStepRecoveryTask == nil else { return }
        nextStepRecoveryTask = Task { @MainActor [weak self] in
            guard let self else { return }
            defer { self.nextStepRecoveryTask = nil }
            var schedule = ResultCheckSchedule()
            while let run = self.multiStepRun, run.activeOrigin == nil,
                  case .awaitingContinuation = run.transition {
                if !self.isConnected {
                    do {
                        try await self.onDemandConnection?()
                        guard self.isConnected else { throw TransportError.notConnected }
                    } catch {
                        switch schedule.recordFailedCheck(requiresReconnect: true) {
                        case .retry(let delay):
                            do { try await self.stepSleep(delay) } catch { return }
                        case .failed:
                            self.phase = .failure("ready.resyncRequired")
                            return
                        }
                        continue
                    }
                }
                do {
                    let state = try await self.controller.readSystemState()
                    schedule.recordSuccessfulCheck()
                    self.systemState = state
                    await self.tracker.ingestActivelyReadState(state, at: self.now())
                    guard state == .idle, var recoveredRun = self.multiStepRun,
                          recoveredRun.activeOrigin == nil,
                          case .awaitingContinuation = recoveredRun.transition else {
                        self.phase = .failure("ready.resyncRequired")
                        return
                    }
                    recoveredRun.restartWait(nextSyncAt: self.now().addingTimeInterval(self.stepDelay))
                    self.multiStepRun = recoveredRun
                    self.phase = .idle
                    self.scheduleNextStepSynchronization()
                    return
                } catch {
                    let requiresReconnect = !self.isConnected
                    switch schedule.recordFailedCheck(requiresReconnect: requiresReconnect) {
                    case .retry(var delay):
                        if requiresReconnect && schedule.consecutiveFailures == 1 { delay = .zero }
                        if delay > .zero {
                            do { try await self.stepSleep(delay) } catch { return }
                        }
                    case .failed:
                        self.phase = .failure("ready.resyncRequired")
                        return
                    }
                }
            }
        }
    }

    /// 状态通知始终反映真实设备；物理运行不会因此被改写成 App 会话。
    private func updateSystemState(_ state: GrinderSystemState) {
        systemStateRevision += 1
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
            let idleCheckCount = stepIndex > 0 ? 2 : 1
            for checkIndex in 0..<idleCheckCount {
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
                    if checkIndex + 1 < idleCheckCount {
                        var waiting = current
                        waiting.restartWait(nextSyncAt: self.now().addingTimeInterval(stepDelay))
                        self.multiStepRun = waiting
                        continue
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
    }

    private func isCurrentConnection(_ id: Int) -> Bool {
        connection?.id == id
    }

    private func underlyingControllerError(from error: Error) -> GrinderControllerError? {
        if let error = error as? GrinderControllerError { return error }
        if case let .notWritten(underlying) = error as? GrinderCommandError { return underlying }
        return nil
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
                // 序号在 Task 外定格：waitForNextStep 会推进 currentStepIndex，
                // 闭包按引用捕获局部 run 会把非最后一步的序号记多 1。
                let completedStepNumber = run.currentStepIndex + 1
                let totalStepCount = run.plan.steps.count
                Task {
                    await diagnostics?.log(
                        .info, category: "SESSION",
                        message: "sessionCompleted origin=\(summary.origin.rawValue) device=\(completedContext.grinderName ?? "—") step=\(completedStepNumber)/\(totalStepCount)"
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

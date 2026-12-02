import Foundation
import SwiftData
import GrinderBLE

/// 纵切面会话编排（DECISIONS.md §4）：
/// 连接 → 发送（回读校验，未到位不得启动）→ App 或机身启动 → 状态驱动；
/// 仅 App 发起的会话自动建档并快捷补录，物理运行只显示状态（ADR 0007）。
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
        case failure(String)
    }

    private let controller: GrinderController
    private let tracker: SessionTracker
    private let diagnostics: DiagnosticLog?
    private let modelContext: ModelContext
    private let contextProvider: () -> RecordFactory.ConfigContext
    private let controlPreferences: GrinderControlPreferenceStore?
    private(set) var pushedParameters: GrindParameters?
    private(set) var pushedCountdownSeconds: Double?
    private var pushedContext: RecordFactory.ConfigContext?
    private var parameterAdjustmentInProgress = false
    private var parameterAdjustmentVerified = false
    private var physicalGrinderName: String?
    var isPhysicalSessionActive: Bool {
        guard isConnected, systemState == .grinding, !parameterAdjustmentInProgress else { return false }
        switch phase {
        case .starting, .grinding: return false
        case .idle, .awaitingSync, .sending, .readyToStart, .failure: return true
        }
    }
    private(set) var completedRecord: GrindRecord?
    private var eventsTask: Task<Void, Never>?
    private var stateTask: Task<Void, Never>?

    private(set) var phase: Phase = .idle
    private(set) var startError: String?
    private(set) var isConnected = false
    private(set) var systemState: GrinderSystemState?
    var hasVerifiedParameters: Bool {
        switch phase {
        case .readyToStart, .starting: true
        case .sending: parameterAdjustmentVerified
        case .idle, .awaitingSync, .grinding, .failure: false
        }
    }
    /// 参数已经回读一致，但 BOOT_SIGN=5 的电机调整尚未回到空闲。
    var isParameterAdjusting: Bool {
        if case .sending = phase { return parameterAdjustmentInProgress && parameterAdjustmentVerified }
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
        diagnostics: DiagnosticLog? = nil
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
    func send(_ parameters: GrindParameters, localCountdownSeconds: Double = 12) async {
        guard isConnected else {
            phase = .failure("grinder.not.connected")
            return
        }
        if case .grinding = phase { return }
        phase = .sending
        parameterAdjustmentVerified = false
        pushedParameters = parameters
        pushedCountdownSeconds = LocalCountdown.normalizedDuration(localCountdownSeconds)
        pushedContext = currentContext()
        do {
            try await controller.pushAllAndVerify(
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
            parameterAdjustmentVerified = true
            guard case .sending = phase else { return }
            if !parameterAdjustmentInProgress {
                phase = .readyToStart(parameters)
            }
        } catch {
            if case .sending = phase {
                parameterAdjustmentVerified = false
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
        parameterAdjustmentInProgress = false
    }

    func acknowledgeStartFailure() { startError = nil }

    /// 参数页只捕获快照；真正的 BLE 同步由准备页触发。
    func beginPreparation(_ parameters: GrindParameters, localCountdownSeconds: Double = 12) {
        pushedParameters = parameters
        pushedCountdownSeconds = LocalCountdown.normalizedDuration(localCountdownSeconds)
        pushedContext = currentContext()
        phase = .awaitingSync
    }

    /// 每个准备入口只允许自动同步一次；重试与重连走手动路径。
    func synchronizePreparedParameters() async {
        guard case .awaitingSync = phase, let parameters = pushedParameters else { return }
        await send(parameters, localCountdownSeconds: pushedCountdownSeconds ?? 12)
    }

    func retryPreparation() async {
        guard let parameters = pushedParameters else { return }
        let countdown = pushedCountdownSeconds ?? 12
        await send(parameters, localCountdownSeconds: countdown)
    }

    /// 自动重连只恢复同一份准备快照，等待用户主动重新同步，不写任何命令。
    func restorePreparation(from previous: GrindSessionCoordinator) {
        guard let parameters = previous.pushedParameters else { return }
        pushedParameters = parameters
        pushedCountdownSeconds = previous.pushedCountdownSeconds
        pushedContext = previous.pushedContext
        phase = .failure("ready.resyncRequired")
    }

    /// 返回配置列表只退出 App 准备状态，不写入停止或清除命令。
    func cancelPreparation() {
        switch phase {
        case .awaitingSync, .sending, .readyToStart, .failure:
            break
        case .idle, .starting, .grinding:
            return
        }
        pushedParameters = nil
        pushedCountdownSeconds = nil
        pushedContext = nil
        parameterAdjustmentVerified = false
        startError = nil
        phase = .idle
    }

    /// 仅 readyToStart 状态可启动；启动后等待 SYS_STATE 通知驱动会话页（不做乐观假设）。
    func start() async {
        guard !isAppControlDisabled,
              isConnected, case .readyToStart(let parameters) = phase else { return }
        startError = nil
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
        guard !isPhysicalSessionActive else { return }
        await tracker.markManualStopRequested()
        try await controller.stop()
        await diagnostics?.log(.info, category: "COMMAND", message: "stopCommand")
    }

    private func handleDisconnect() {
        isConnected = false
        Task { await diagnostics?.log(.warning, category: "CONNECTION", message: "disconnected") }
        systemState = nil
        parameterAdjustmentInProgress = false
        parameterAdjustmentVerified = false
        switch phase {
        case .awaitingSync, .sending, .readyToStart, .failure:
            break // 保留准备快照，供重连后的手动重新同步使用。
        case .idle, .starting, .grinding:
            pushedParameters = nil
            pushedCountdownSeconds = nil
            pushedContext = nil
        }
        physicalGrinderName = nil
        phase = .failure("grinder.not.connected")
        onDisconnect?()
    }

    /// 状态通知始终反映真实设备；物理运行不会因此被改写成 App 会话。
    private func updateSystemState(_ state: GrinderSystemState) {
        systemState = state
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
                if pushedParameters != nil {
                    switch phase {
                    case .awaitingSync, .sending, .failure:
                        // 未完成校验的准备工作不能沿用为下一次启动的就绪承诺。
                        parameterAdjustmentVerified = false
                        phase = .failure("ready.resyncRequired")
                    case .idle, .readyToStart, .starting, .grinding:
                        break
                    }
                }
            } else {
                phase = .grinding(startedAt: at)
            }
            Task {
                await diagnostics?.log(
                    .info, category: "SESSION",
                    message: "sessionStarted origin=\(origin.rawValue) device=\(currentContext().grinderName)"
                )
            }
        case .sessionCompleted(let summary):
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
            let record = RecordFactory.makeRecord(
                from: summary, parameters: pushedParameters,
                localCountdownSeconds: pushedCountdownSeconds ?? 12,
                context: context
            )
            completedRecord = record
            modelContext.insert(record)
            try? modelContext.save()
            pushedParameters = nil
            pushedCountdownSeconds = nil
            pushedContext = nil
            phase = .idle
            showsQuickCapture = true
            onQuickCapture?(self)
        case .parameterAdjustmentStarted:
            break
        case .parameterAdjustmentCompleted:
            parameterAdjustmentInProgress = false
            systemState = .idle
            if parameterAdjustmentVerified, case .sending = phase, let parameters = pushedParameters {
                parameterAdjustmentVerified = false
                phase = .readyToStart(parameters)
            }
        }
    }
}

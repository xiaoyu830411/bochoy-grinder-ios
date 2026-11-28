import Foundation
import SwiftData
import GrinderBLE

/// 纵切面会话编排（DECISIONS.md §4）：
/// 连接 → 发送（回读校验，未到位不得启动）→ 启动 → 状态驱动会话 → 自动建档 + 快捷补录。
@MainActor
@Observable
final class GrindSessionCoordinator {

    enum Phase: Equatable {
        case idle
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
    private(set) var pushedParameters: GrindParameters?
    private(set) var pushedCountdownSeconds: Double?
    private var pushedContext: RecordFactory.ConfigContext?
    private var physicalGrinderName: String?
    private(set) var completedRecord: GrindRecord?
    private var eventsTask: Task<Void, Never>?
    private var stateTask: Task<Void, Never>?

    private(set) var phase: Phase = .idle
    private(set) var startError: String?
    private(set) var isConnected = false
    private(set) var systemState: GrinderSystemState?
    var deviceName: String?
    var onDisconnect: (() -> Void)?
    var onQuickCapture: ((GrindSessionCoordinator) -> Void)?
    var showsQuickCapture = false

    init(
        transport: GATTTransport,
        modelContext: ModelContext,
        contextProvider: @escaping () -> RecordFactory.ConfigContext,
        diagnostics: DiagnosticLog? = nil
    ) {
        self.controller = GrinderController(transport: transport)
        self.tracker = SessionTracker(transport: transport, diagnostics: diagnostics)
        self.diagnostics = diagnostics
        self.modelContext = modelContext
        self.contextProvider = contextProvider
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
                self?.systemState = state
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
        guard systemState != .grinding else { return }
        phase = .sending
        do {
            try await controller.pushAllAndVerify(
                grind: parameters.grind, motor: parameters.motor, feed: parameters.feed
            )
            await diagnostics?.log(.info, category: "COMMAND", message: "parametersSent")
            guard case .sending = phase else { return }
            pushedParameters = parameters
            pushedCountdownSeconds = LocalCountdown.normalizedDuration(localCountdownSeconds)
            pushedContext = currentContext()
            phase = .readyToStart(parameters)
        } catch {
            if case .sending = phase { phase = .failure("push.not.in.place") }
            await diagnostics?.log(
                .error, category: "COMMAND", message: "parametersFailed error=\(error.localizedDescription)"
            )
        }
    }

    func acknowledgeStartFailure() { startError = nil }

    /// 仅 readyToStart 状态可启动；启动后等待 SYS_STATE 通知驱动会话页（不做乐观假设）。
    func start() async {
        guard isConnected, case .readyToStart(let parameters) = phase else { return }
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
                startError = "start.failed"
            }
            await diagnostics?.log(
                .error, category: "COMMAND", message: "startFailed error=\(error.localizedDescription)"
            )
        }
    }

    /// 停止：标记手动停止（记录带标记），写 BOOT_SIGN=4（§5.1）。
    func stop() async throws {
        await tracker.markManualStopRequested()
        try await controller.stop()
        await diagnostics?.log(.info, category: "COMMAND", message: "stopCommand")
    }

    private func handleDisconnect() {
        isConnected = false
        Task { await diagnostics?.log(.warning, category: "CONNECTION", message: "disconnected") }
        systemState = nil
        pushedParameters = nil
        pushedCountdownSeconds = nil
        pushedContext = nil
        physicalGrinderName = nil
        phase = .failure("grinder.not.connected")
        onDisconnect?()
    }

    private func currentContext() -> RecordFactory.ConfigContext {
        var context = contextProvider()
        if let deviceName { context.grinderName = deviceName }
        return context
    }

    private func handle(_ event: SessionEvent) {
        switch event {
        case .sessionStarted(let origin, let at):
            if origin == .physicalButton { physicalGrinderName = currentContext().grinderName }
            phase = .grinding(startedAt: at)
            Task {
                await diagnostics?.log(
                    .info, category: "SESSION",
                    message: "sessionStarted origin=\(origin.rawValue) device=\(currentContext().grinderName)"
                )
            }
        case .sessionCompleted(let summary):
            let parameters = summary.origin == .appInitiated ? pushedParameters : nil
            var context = summary.origin == .appInitiated ? pushedContext ?? .empty : .empty
            if summary.origin == .physicalButton { context.grinderName = physicalGrinderName }
            Task {
                await diagnostics?.log(
                    .info, category: "SESSION",
                    message: "sessionCompleted origin=\(summary.origin.rawValue) device=\(context.grinderName ?? "—")"
                )
            }
            let record = RecordFactory.makeRecord(
                from: summary, parameters: parameters,
                localCountdownSeconds: pushedCountdownSeconds ?? 12,
                context: context
            )
            completedRecord = record
            modelContext.insert(record)
            try? modelContext.save()
            pushedParameters = nil
            pushedCountdownSeconds = nil
            pushedContext = nil
            physicalGrinderName = nil
            phase = .idle
            if summary.origin == .appInitiated {
                showsQuickCapture = true
                onQuickCapture?(self)
            }
        }
    }
}

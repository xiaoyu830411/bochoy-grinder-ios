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
    private let modelContext: ModelContext
    private let contextProvider: () -> RecordFactory.ConfigContext
    private var pushedParameters: GrindParameters?
    private var eventsTask: Task<Void, Never>?

    private(set) var phase: Phase = .idle
    private(set) var isConnected = false
    var showsQuickCapture = false

    init(
        transport: GATTTransport,
        modelContext: ModelContext,
        contextProvider: @escaping () -> RecordFactory.ConfigContext
    ) {
        self.controller = GrinderController(transport: transport)
        self.tracker = SessionTracker(transport: transport)
        self.modelContext = modelContext
        self.contextProvider = contextProvider
    }

    func connect() async throws {
        try await controller.initialize()
        await tracker.start()
        let stream = await tracker.events // 先注册订阅再启动消费（热流不重放）
        eventsTask = Task { @MainActor [weak self] in
            for await event in stream {
                self?.handle(event)
            }
        }
        isConnected = true
        phase = .idle
    }

    /// 发送当前参数（ADR 0004）。回读一致才进入 readyToStart（DECISIONS §4）。
    func send(_ parameters: GrindParameters) async {
        guard isConnected else {
            phase = .failure("grinder.not.connected")
            return
        }
        phase = .sending
        do {
            try await controller.pushAllAndVerify(
                grind: parameters.grind, motor: parameters.motor, feed: parameters.feed
            )
            pushedParameters = parameters
            phase = .readyToStart(parameters)
        } catch {
            phase = .failure("push.not.in.place")
        }
    }

    /// 仅 readyToStart 状态可启动；启动后等待 SYS_STATE 通知驱动会话页（不做乐观假设）。
    func start() async {
        guard case .readyToStart = phase else { return }
        do {
            try await controller.start()
            await tracker.markAppInitiatedStart()
            phase = .starting
        } catch {
            phase = .failure("start.failed")
        }
    }

    /// 停止：标记手动停止（记录带标记），写 BOOT_SIGN=4（§5.1）。
    func stop() async throws {
        await tracker.markManualStopRequested()
        try await controller.stop()
    }

    private func handle(_ event: SessionEvent) {
        switch event {
        case .sessionStarted(_, let at):
            phase = .grinding(startedAt: at)
        case .sessionCompleted(let summary):
            let parameters = summary.origin == .appInitiated ? pushedParameters : nil
            let context = summary.origin == .appInitiated ? contextProvider() : .empty
            let record = RecordFactory.makeRecord(from: summary, parameters: parameters, context: context)
            modelContext.insert(record)
            try? modelContext.save()
            pushedParameters = nil
            phase = .idle
            if summary.origin == .appInitiated {
                showsQuickCapture = true
            }
        }
    }
}

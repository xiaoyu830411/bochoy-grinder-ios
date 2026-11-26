import Foundation

/// 一次研磨的来源。
public enum SessionOrigin: String, Equatable, Sendable {
    /// App 滑动启动发起。
    case appInitiated
    /// 非 App 发起（机身物理按钮），对应"待对账"记录来源（DECISIONS.md §3）。
    case physicalButton
}

/// 会话完成摘要：App 层据此自动建档。
public struct SessionSummary: Equatable, Sendable {
    public let origin: SessionOrigin
    public let manuallyStopped: Bool
    public let startedAt: Date
    public let endedAt: Date

    public init(origin: SessionOrigin, manuallyStopped: Bool, startedAt: Date, endedAt: Date) {
        self.origin = origin
        self.manuallyStopped = manuallyStopped
        self.startedAt = startedAt
        self.endedAt = endedAt
    }
}

public enum SessionEvent: Equatable, Sendable {
    case sessionStarted(origin: SessionOrigin, at: Date)
    case sessionCompleted(SessionSummary)
}

/// 会话追踪器：消费 SYS_STATE 通知，识别 App 发起与物理按钮发起的研磨。
///
/// 保守原则（§6.1、§6.3、§10.5）：
/// - 错误长度的通知丢弃，不按 0 处理；
/// - 未定义状态值不当作 idle，不结束会话；
/// - 重复 grinding 通知只产生一次 started 事件；
/// - 无活动会话时的 idle 不产生事件。
public actor SessionTracker {

    private let now: @Sendable () -> Date
    private let transport: GATTTransport
    private let broadcaster = Broadcaster<SessionEvent>()
    private var activeSession: (origin: SessionOrigin, startedAt: Date)?
    private var pendingAppStart = false
    private var manualStopRequested = false
    private var listeningTask: Task<Void, Never>?

    public init(transport: GATTTransport, now: @escaping @Sendable () -> Date = Date.init) {
        self.now = now
        self.transport = transport
    }

    /// 开始监听设备通知。调用返回时订阅已建立，之后到达的通知不会丢失
    /// （通知流是热流，不重放历史；连接建立后应立即调用）。
    public func start() async {
        let stream = await transport.notifications
        listeningTask = Task {
            for await notification in stream {
                await self.handle(notification)
            }
        }
    }

    deinit {
        listeningTask?.cancel()
    }

    public var events: AsyncStream<SessionEvent> { broadcaster.stream }

    /// App 刚成功发送启动命令（写响应完成后调用）。
    public func markAppInitiatedStart() {
        pendingAppStart = true
    }

    /// 用户在 App 点击停止。设备回到空闲时完成事件带"手动停止"标记（DECISIONS.md §3）。
    public func markManualStopRequested() {
        manualStopRequested = true
    }

    private func handle(_ notification: GATTNotification) {
        guard notification.characteristic == .systemState else { return }
        guard let state = GrinderSystemState(notificationData: notification.data) else { return }
        switch state {
        case .grinding:
            guard activeSession == nil else { return } // 重复快照容忍
            let origin: SessionOrigin = pendingAppStart ? .appInitiated : .physicalButton
            pendingAppStart = false
            activeSession = (origin, now())
            broadcaster.yield(.sessionStarted(origin: origin, at: now()))
        case .idle:
            guard let session = activeSession else { return }
            let summary = SessionSummary(
                origin: session.origin,
                manuallyStopped: manualStopRequested,
                startedAt: session.startedAt,
                endedAt: now()
            )
            activeSession = nil
            pendingAppStart = false
            manualStopRequested = false
            broadcaster.yield(.sessionCompleted(summary))
        case .unknown:
            break // 未知状态不得当作 idle（§6.1）
        }
    }
}

import Foundation

/// 一次研磨的来源。
public enum SessionOrigin: String, Equatable, Sendable {
    /// App 滑动启动发起。
    case appInitiated
    /// 非 App 发起（机身物理按钮），App 层只显示状态，不自动建档（ADR 0007）。
    case physicalButton
}

/// 会话完成摘要：App 层按来源处理，仅 App 发起的会话自动建档（ADR 0007）。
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
    case parameterAdjustmentStarted(at: Date)
    case parameterAdjustmentCompleted(at: Date)
}

/// 可迁移到新连接代次的会话分类状态。
public struct SessionTrackerSnapshot: Equatable, Sendable {
    struct ActiveSession: Equatable, Sendable {
        let origin: SessionOrigin
        let startedAt: Date
    }

    let activeSession: ActiveSession?
    public let pendingAppStart: Bool
    let parameterAdjustmentInProgress: Bool
    let parameterAdjustmentStarted: Bool
    let suppressRunningUntilIdle: Bool
    let manualStopRequested: Bool

    init(
        activeSession: ActiveSession?,
        pendingAppStart: Bool = false,
        parameterAdjustmentInProgress: Bool = false,
        parameterAdjustmentStarted: Bool = false,
        suppressRunningUntilIdle: Bool = false,
        manualStopRequested: Bool = false
    ) {
        self.activeSession = activeSession
        self.pendingAppStart = pendingAppStart
        self.parameterAdjustmentInProgress = parameterAdjustmentInProgress
        self.parameterAdjustmentStarted = parameterAdjustmentStarted
        self.suppressRunningUntilIdle = suppressRunningUntilIdle
        self.manualStopRequested = manualStopRequested
    }
}

/// 会话追踪器：消费 SYS_STATE 通知，区分刀盘调整、App 发起与物理按钮发起的磨豆。
///
/// 保守原则（§6.1、§6.3、§10.5）：
/// - 错误长度的通知丢弃，不按 0 处理；
/// - 未定义状态值不当作 idle，不结束会话；
/// - 重复 grinding 通知只产生一次 started 事件；
/// - 无活动会话时的 idle 不产生事件。
public actor SessionTracker {

    private let now: @Sendable () -> Date
    private let transport: GATTTransport
    private let diagnostics: DiagnosticLog?
    private let broadcaster = Broadcaster<SessionEvent>()
    private let stateBroadcaster = Broadcaster<GrinderSystemState>()
    private var activeSession: (origin: SessionOrigin, startedAt: Date)?
    private var pendingAppStart = false
    private var parameterAdjustmentInProgress = false
    private var parameterAdjustmentStarted = false
    private var suppressRunningUntilIdle = false
    private var manualStopRequested = false
    private var listeningTask: Task<Void, Never>?

    public init(
        transport: GATTTransport,
        now: @escaping @Sendable () -> Date = Date.init,
        diagnostics: DiagnosticLog? = nil
    ) {
        self.now = now
        self.transport = transport
        self.diagnostics = diagnostics
    }

    /// 开始监听设备通知。调用返回时订阅已建立，之后到达的通知不会丢失
    /// （通知流是热流，不重放历史；连接建立后应立即调用）。
    public func start() async {
        let stream = await transport.notifications
        listeningTask = Task {
            for await notification in stream {
                await self.handle(notification)
            }
            broadcaster.finish()
            stateBroadcaster.finish()
        }
    }

    deinit {
        listeningTask?.cancel()
    }

    public var events: AsyncStream<SessionEvent> { broadcaster.stream }
    public var stateEvents: AsyncStream<GrinderSystemState> { stateBroadcaster.stream }

    public func ingestActivelyReadState(_ state: GrinderSystemState, at date: Date) {
        ingest(state, at: date)
    }

    public func captureSnapshot() -> SessionTrackerSnapshot {
        SessionTrackerSnapshot(
            activeSession: activeSession.map {
                SessionTrackerSnapshot.ActiveSession(origin: $0.origin, startedAt: $0.startedAt)
            },
            pendingAppStart: pendingAppStart,
            parameterAdjustmentInProgress: parameterAdjustmentInProgress,
            parameterAdjustmentStarted: parameterAdjustmentStarted,
            suppressRunningUntilIdle: suppressRunningUntilIdle,
            manualStopRequested: manualStopRequested
        )
    }

    public func restoreSnapshot(_ snapshot: SessionTrackerSnapshot) {
        activeSession = snapshot.activeSession.map { ($0.origin, $0.startedAt) }
        pendingAppStart = snapshot.pendingAppStart
        parameterAdjustmentInProgress = snapshot.parameterAdjustmentInProgress
        parameterAdjustmentStarted = snapshot.parameterAdjustmentStarted
        suppressRunningUntilIdle = snapshot.suppressRunningUntilIdle
        manualStopRequested = snapshot.manualStopRequested
    }

    /// App 发送启动命令前登记意图；通知可能先于写响应到达。
    public func markAppInitiatedStart() {
        suppressRunningUntilIdle = false
        pendingAppStart = true
    }

    /// BOOT_SIGN=5 写入前登记刀盘调整上下文；SYS_STATE=1/0 用于确认调整开始和结束。
    public func markParameterAdjustment() {
        parameterAdjustmentInProgress = true
        parameterAdjustmentStarted = false
    }

    /// 主动读取已确认空闲时，结束对应刀盘调整上下文。
    @discardableResult
    public func completeParameterAdjustmentFromActiveRead() -> Bool {
        guard parameterAdjustmentInProgress else { return false }
        suppressRunningUntilIdle = false
        parameterAdjustmentInProgress = false
        parameterAdjustmentStarted = false
        broadcaster.yield(.parameterAdjustmentCompleted(at: now()))
        return true
    }

    /// 撤销刀盘调整上下文；异常中断不伪造完成事件，也不污染下一次真实磨豆。
    @discardableResult
    public func cancelParameterAdjustment() -> Bool {
        guard parameterAdjustmentInProgress else { return false }
        suppressRunningUntilIdle = parameterAdjustmentStarted
        parameterAdjustmentInProgress = false
        parameterAdjustmentStarted = false
        return true
    }

    /// 用户在 App 点击停止。设备回到空闲时完成事件带"手动停止"标记（DECISIONS.md §3）。
    /// 启动写失败时撤销 App 发起意图，避免下一次物理研磨被误归类。
    public func cancelAppInitiatedStart() { pendingAppStart = false }

    public func markManualStopRequested() {
        manualStopRequested = true
    }

    private func handle(_ notification: GATTNotification) async {
        let characteristic = notification.characteristic
        diagnostics?.logSync(
            .debug, category: "GATT_NOTIFICATION",
            message: "received characteristic=\(characteristic) uuid=\(characteristic.uuid) bytes=\(BLEDiagnostic.hex(notification.data))"
        )
        guard notification.characteristic == .systemState else { return }
        guard let state = GrinderSystemState(notificationData: notification.data) else {
            await diagnostics?.log(
                .warning, category: "SYS_STATE",
                message: "Discarded invalid \(notification.data.count)-byte payload"
            )
            return
        }
        ingest(state, at: now())
    }

    private func ingest(_ state: GrinderSystemState, at date: Date) {
        stateBroadcaster.yield(state)
        switch state {
        case .grinding:
            if parameterAdjustmentInProgress {
                if !parameterAdjustmentStarted {
                    parameterAdjustmentStarted = true
                    broadcaster.yield(.parameterAdjustmentStarted(at: date))
                }
                return
            }
            if suppressRunningUntilIdle { return }
            guard activeSession == nil else { return } // 重复快照容忍
            let origin: SessionOrigin = pendingAppStart ? .appInitiated : .physicalButton
            pendingAppStart = false
            activeSession = (origin, date)
            broadcaster.yield(.sessionStarted(origin: origin, at: date))
        case .idle:
            suppressRunningUntilIdle = false
            pendingAppStart = false
            if parameterAdjustmentInProgress {
                parameterAdjustmentInProgress = false
                parameterAdjustmentStarted = false
                broadcaster.yield(.parameterAdjustmentCompleted(at: date))
                return
            }
            guard let session = activeSession else { return }
            let summary = SessionSummary(
                origin: session.origin,
                manuallyStopped: manualStopRequested,
                startedAt: session.startedAt,
                endedAt: date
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

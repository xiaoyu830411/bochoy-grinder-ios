import XCTest
@testable import GrinderBLE

/// DECISIONS.md §3 会话与建档：
/// - 设备回空闲 = 会话结束（自动建档）
/// - 手动停止也建档，带"手动停止"标记
/// - 连接期间检测到非 App 发起的研磨（物理按钮）→ 待对账记录
final class SessionTrackerTests: XCTestCase {

    final class TestClock: @unchecked Sendable {
        var now = Date(timeIntervalSince1970: 1_000)
    }

    actor EventCollector {
        private(set) var events: [SessionEvent] = []
        func add(_ event: SessionEvent) { events.append(event) }
        func current() -> [SessionEvent] { events }
    }

    actor StateCollector {
        private(set) var states: [GrinderSystemState] = []
        func add(_ state: GrinderSystemState) { states.append(state) }
        func current() -> [GrinderSystemState] { states }
    }

    private func makeSUT() async -> (SessionTracker, FakeTransport, TestClock, EventCollector) {
        let fake = FakeTransport()
        let clock = TestClock()
        let tracker = SessionTracker(transport: fake, now: { clock.now })
        await tracker.start() // 订阅建立后再模拟通知（热流不重放）
        let collector = EventCollector()
        let stream = await tracker.events // 先注册订阅再启动消费任务
        Task {
            for await event in stream {
                await collector.add(event)
            }
        }
        return (tracker, fake, clock, collector)
    }

    private func settle() async throws {
        try await Task.sleep(nanoseconds: 100_000_000)
    }

    // MARK: - App 发起的研磨

    func test_appInitiatedSession_emitsStartedAndCompleted_withAppOrigin() async throws {
        let (tracker, fake, clock, collector) = await makeSUT()
        await tracker.markAppInitiatedStart()
        await fake.simulateNotification(characteristic: .systemState, value: 1)
        try await settle() // 等 tracker 处理完 grinding 再推进时钟
        clock.now = Date(timeIntervalSince1970: 2_000)
        await fake.simulateNotification(characteristic: .systemState, value: 0)
        try await settle()
        let events = await collector.current()
        XCTAssertEqual(events, [
            .sessionStarted(origin: .appInitiated, at: Date(timeIntervalSince1970: 1_000)),
            .sessionCompleted(SessionSummary(
                origin: .appInitiated, manuallyStopped: false,
                startedAt: Date(timeIntervalSince1970: 1_000),
                endedAt: Date(timeIntervalSince1970: 2_000)
            ))
        ])
    }

    func test_cancelledAppStart_doesNotMisclassifyNextPhysicalSession() async throws {
        let (tracker, fake, _, collector) = await makeSUT()
        await tracker.markAppInitiatedStart()
        await tracker.cancelAppInitiatedStart()
        await fake.simulateNotification(characteristic: .systemState, value: 1)
        try await settle()

        let events = await collector.current()
        guard case .sessionStarted(let origin, _)? = events.first else {
            return XCTFail("应有开始事件")
        }
        XCTAssertEqual(origin, .physicalButton)
    }

    func test_restoredSnapshot_preservesConfirmedAppSessionStartAcrossTransports() async throws {
        let (original, fake1, _, _) = await makeSUT()
        await original.markAppInitiatedStart()
        await fake1.simulateNotification(characteristic: .systemState, value: 1)
        try await settle()

        let snapshot = await original.captureSnapshot()
        let fake2 = FakeTransport()
        let restored = SessionTracker(transport: fake2, now: { Date(timeIntervalSince1970: 3_000) })
        await restored.restoreSnapshot(snapshot)
        await restored.start()
        let collector = EventCollector()
        let stream = await restored.events
        Task {
            for await event in stream { await collector.add(event) }
        }

        await fake2.simulateNotification(characteristic: .systemState, value: 0)
        try await settle()

        let events = await collector.current()
        XCTAssertEqual(events, [
            .sessionCompleted(SessionSummary(
                origin: .appInitiated, manuallyStopped: false,
                startedAt: Date(timeIntervalSince1970: 1_000),
                endedAt: Date(timeIntervalSince1970: 3_000)
            ))
        ])
    }

    func test_restoredSnapshot_preservesPendingAppStartAcrossTransports() async throws {
        let (original, _, _, _) = await makeSUT()
        await original.markAppInitiatedStart()

        let snapshot = await original.captureSnapshot()
        let fake2 = FakeTransport()
        let restored = SessionTracker(transport: fake2)
        await restored.restoreSnapshot(snapshot)
        await restored.start()
        let collector = EventCollector()
        let stream = await restored.events
        Task {
            for await event in stream { await collector.add(event) }
        }

        await fake2.simulateNotification(characteristic: .systemState, value: 1)
        try await settle()

        let events = await collector.current()
        guard case .sessionStarted(let origin, _)? = events.first else {
            return XCTFail("恢复 pending start 后应有会话开始事件")
        }
        XCTAssertEqual(origin, .appInitiated)
    }

    func test_pendingAppStart_activeIdleThenPhysicalStart_doesNotCreateOrClaimSession() async throws {
        let (tracker, _, _, collector) = await makeSUT()
        await tracker.markAppInitiatedStart()

        await tracker.ingestActivelyReadState(.idle, at: Date(timeIntervalSince1970: 2_000))
        await tracker.ingestActivelyReadState(.grinding, at: Date(timeIntervalSince1970: 3_000))
        try await settle()

        let events = await collector.current()
        XCTAssertEqual(events, [
            .sessionStarted(origin: .physicalButton, at: Date(timeIntervalSince1970: 3_000))
        ])
    }

    // MARK: - 物理按钮发起的研磨

    func test_physicalButtonSession_originIsPhysicalButton() async throws {
        let (_, fake, clock, collector) = await makeSUT()
        // 没有 markAppInitiatedStart：设备自己开始研磨
        await fake.simulateNotification(characteristic: .systemState, value: 1)
        try await settle()
        clock.now = Date(timeIntervalSince1970: 3_000)
        await fake.simulateNotification(characteristic: .systemState, value: 0)
        try await settle()
        let events = await collector.current()
        XCTAssertEqual(events, [
            .sessionStarted(origin: .physicalButton, at: Date(timeIntervalSince1970: 1_000)),
            .sessionCompleted(SessionSummary(
                origin: .physicalButton, manuallyStopped: false,
                startedAt: Date(timeIntervalSince1970: 1_000),
                endedAt: Date(timeIntervalSince1970: 3_000)
            ))
        ])
    }

    // MARK: - BOOT_SIGN=5 刀盘调整

    func test_parameterAdjustment_emitsAdjustmentEventsInsteadOfGrindSession() async throws {
        let (tracker, fake, clock, collector) = await makeSUT()
        await tracker.markParameterAdjustment()
        await fake.simulateNotification(characteristic: .systemState, value: 1)
        try await settle()
        clock.now = Date(timeIntervalSince1970: 2_000)
        await fake.simulateNotification(characteristic: .systemState, value: 0)
        try await settle()

        let events = await collector.current()
        XCTAssertEqual(events, [
            .parameterAdjustmentStarted(at: Date(timeIntervalSince1970: 1_000)),
            .parameterAdjustmentCompleted(at: Date(timeIntervalSince1970: 2_000))
        ])
    }

    func test_restoredSnapshot_preservesParameterAdjustmentAcrossTransports() async throws {
        let (original, _, _, _) = await makeSUT()
        await original.markParameterAdjustment()

        let snapshot = await original.captureSnapshot()
        let fake2 = FakeTransport()
        let restored = SessionTracker(transport: fake2)
        await restored.restoreSnapshot(snapshot)
        await restored.start()
        let collector = EventCollector()
        let stream = await restored.events
        Task {
            for await event in stream { await collector.add(event) }
        }

        await fake2.simulateNotification(characteristic: .systemState, value: 1)
        try await settle()

        let events = await collector.current()
        XCTAssertEqual(events.map { event in
            switch event {
            case .parameterAdjustmentStarted: return "adjustmentStarted"
            case .sessionStarted(let origin, _): return "sessionStarted:\(origin.rawValue)"
            default: return "other"
            }
        }, ["adjustmentStarted"])
    }

    func test_restoredSnapshot_cancelStartedAdjustment_suppressesSameRunningState() async throws {
        let (original, fake1, _, _) = await makeSUT()
        await original.markParameterAdjustment()
        await fake1.simulateNotification(characteristic: .systemState, value: 1)
        try await settle()

        let snapshot = await original.captureSnapshot()
        let fake2 = FakeTransport()
        let restored = SessionTracker(transport: fake2)
        await restored.restoreSnapshot(snapshot)
        _ = await restored.cancelParameterAdjustment()
        await restored.start()
        let collector = EventCollector()
        let stream = await restored.events
        Task {
            for await event in stream { await collector.add(event) }
        }

        await fake2.simulateNotification(characteristic: .systemState, value: 1)
        try await settle()

        let events = await collector.current()
        XCTAssertTrue(events.isEmpty, "恢复后取消同一轮已开始的调整，持续 SYS1 不得误报物理研磨")
    }

    func test_restoredSnapshot_preservesCancelledAdjustmentRunningSuppression() async throws {
        let (original, fake1, _, _) = await makeSUT()
        await original.markParameterAdjustment()
        await fake1.simulateNotification(characteristic: .systemState, value: 1)
        try await settle()
        _ = await original.cancelParameterAdjustment()

        let snapshot = await original.captureSnapshot()
        let fake2 = FakeTransport()
        let restored = SessionTracker(transport: fake2)
        await restored.restoreSnapshot(snapshot)
        await restored.start()
        let collector = EventCollector()
        let stream = await restored.events
        Task {
            for await event in stream { await collector.add(event) }
        }

        await fake2.simulateNotification(characteristic: .systemState, value: 1)
        try await settle()

        let events = await collector.current()
        XCTAssertTrue(events.isEmpty, "跨连接恢复后，同一轮已取消调整的 SYS1 仍应被抑制")
    }

    func test_parameterAdjustmentCompletion_clearsContextBeforeNextPhysicalSession() async throws {
        let (tracker, fake, clock, collector) = await makeSUT()
        await tracker.markParameterAdjustment()
        await fake.simulateNotification(characteristic: .systemState, value: 1)
        try await settle()
        clock.now = Date(timeIntervalSince1970: 2_000)
        await fake.simulateNotification(characteristic: .systemState, value: 0)
        try await settle()
        clock.now = Date(timeIntervalSince1970: 3_000)
        await fake.simulateNotification(characteristic: .systemState, value: 1)
        try await settle()
        clock.now = Date(timeIntervalSince1970: 4_000)
        await fake.simulateNotification(characteristic: .systemState, value: 0)
        try await settle()

        let events = await collector.current()
        XCTAssertEqual(events, [
            .parameterAdjustmentStarted(at: Date(timeIntervalSince1970: 1_000)),
            .parameterAdjustmentCompleted(at: Date(timeIntervalSince1970: 2_000)),
            .sessionStarted(origin: .physicalButton, at: Date(timeIntervalSince1970: 3_000)),
            .sessionCompleted(SessionSummary(
                origin: .physicalButton, manuallyStopped: false,
                startedAt: Date(timeIntervalSince1970: 3_000),
                endedAt: Date(timeIntervalSince1970: 4_000)
            ))
        ])
    }

    func test_ingestActivelyReadState_whenAdjustmentHasNotStarted_completesAdjustment() async throws {
        let (tracker, _, _, collector) = await makeSUT()
        await tracker.markParameterAdjustment()

        await tracker.ingestActivelyReadState(.idle, at: Date(timeIntervalSince1970: 2_000))
        try await settle()

        let events = await collector.current()
        XCTAssertEqual(events, [.parameterAdjustmentCompleted(at: Date(timeIntervalSince1970: 2_000))])
    }

    func test_parameterAdjustmentCompletionFromActiveRead_clearsContextBeforeNextPhysicalSession() async throws {
        let (tracker, fake, _, collector) = await makeSUT()
        await tracker.markParameterAdjustment()

        let completed = await tracker.completeParameterAdjustmentFromActiveRead()
        await fake.simulateNotification(characteristic: .systemState, value: 1)
        try await settle()

        XCTAssertTrue(completed)
        let events = await collector.current()
        XCTAssertEqual(events.map { event in
            switch event {
            case .parameterAdjustmentCompleted: return "adjustmentCompleted"
            case .sessionStarted(let origin, _): return "sessionStarted:\(origin.rawValue)"
            default: return "other"
            }
        }, ["adjustmentCompleted", "sessionStarted:physicalButton"])
    }

    func test_cancelParameterAdjustmentBeforeStart_allowsNextPhysicalSession() async throws {
        let (tracker, fake, _, collector) = await makeSUT()
        await tracker.markParameterAdjustment()
        await tracker.cancelParameterAdjustment()

        await fake.simulateNotification(characteristic: .systemState, value: 1)
        try await settle()

        let events = await collector.current()
        guard case .sessionStarted(let origin, _)? = events.first else {
            return XCTFail("取消未开始的调整后，下一次运行应识别为物理磨豆")
        }
        XCTAssertEqual(origin, .physicalButton)
    }

    func test_cancelParameterAdjustmentAfterStart_suppressesSameAdjustmentRunningState() async throws {
        let (tracker, fake, _, collector) = await makeSUT()
        await tracker.markParameterAdjustment()
        await fake.simulateNotification(characteristic: .systemState, value: 1)
        try await settle()

        let cancelled = await tracker.cancelParameterAdjustment()
        await fake.simulateNotification(characteristic: .systemState, value: 1)
        try await settle()

        XCTAssertTrue(cancelled, "异常中断已开始调整后，也必须清除旧上下文")
        let events = await collector.current()
        XCTAssertEqual(events.map { event in
            switch event {
            case .sessionStarted(let origin, _): return "sessionStarted:\(origin.rawValue)"
            case .parameterAdjustmentStarted: return "adjustmentStarted"
            default: return "other"
            }
        }, ["adjustmentStarted"], "同一轮调整的持续运行不得误报为机身研磨")
    }

    func test_cancelledAdjustment_idleThenPhysicalStart_resumesPhysicalClassification() async throws {
        let (tracker, fake, _, collector) = await makeSUT()
        await tracker.markParameterAdjustment()
        await fake.simulateNotification(characteristic: .systemState, value: 1)
        try await settle()
        await tracker.cancelParameterAdjustment()
        await fake.simulateNotification(characteristic: .systemState, value: 0)
        try await settle()

        await fake.simulateNotification(characteristic: .systemState, value: 1)
        try await settle()

        let events = await collector.current()
        XCTAssertEqual(events.map { event in
            switch event {
            case .sessionStarted(let origin, _): return "sessionStarted:\(origin.rawValue)"
            case .parameterAdjustmentStarted: return "adjustmentStarted"
            case .parameterAdjustmentCompleted: return "adjustmentCompleted"
            case .sessionCompleted: return "sessionCompleted"
            }
        }, ["adjustmentStarted", "sessionStarted:physicalButton"])
    }

    func test_cancelledAdjustment_withoutIdle_appStartIsNotSuppressed() async throws {
        let (tracker, fake, _, collector) = await makeSUT()
        await tracker.markParameterAdjustment()
        await fake.simulateNotification(characteristic: .systemState, value: 1)
        try await settle()
        await tracker.cancelParameterAdjustment()

        await tracker.markAppInitiatedStart()
        await fake.simulateNotification(characteristic: .systemState, value: 1)
        try await settle()

        let events = await collector.current()
        guard events.count == 2, case .sessionStarted(let origin, _)? = events.last else {
            return XCTFail("主动 App 启动不得被丢失的空闲通知吞掉：\(events)")
        }
        XCTAssertEqual(origin, .appInitiated)
    }

    func test_newAdjustmentCompletedFromActiveRead_clearsPreviousCancellationSuppression() async throws {
        let (tracker, fake, _, collector) = await makeSUT()
        await tracker.markParameterAdjustment()
        await fake.simulateNotification(characteristic: .systemState, value: 1)
        try await settle()
        await tracker.cancelParameterAdjustment()

        await tracker.markParameterAdjustment()
        let completed = await tracker.completeParameterAdjustmentFromActiveRead()
        await fake.simulateNotification(characteristic: .systemState, value: 1)
        try await settle()

        XCTAssertTrue(completed)
        let events = await collector.current()
        guard case .sessionStarted(let origin, _)? = events.last else {
            return XCTFail("主动确认空闲后的下一次物理运行不得被旧调整吞掉：\(events)")
        }
        XCTAssertEqual(origin, .physicalButton)
    }

    // MARK: - 手动停止

    func test_manualStop_completedEventCarriesManualStopFlag() async throws {
        let (tracker, fake, _, collector) = await makeSUT()
        await tracker.markAppInitiatedStart()
        await fake.simulateNotification(characteristic: .systemState, value: 1)
        await tracker.markManualStopRequested()
        await fake.simulateNotification(characteristic: .systemState, value: 0)
        try await settle()
        let events = await collector.current()
        guard case .sessionCompleted(let summary)? = events.last else {
            return XCTFail("应有完成事件")
        }
        XCTAssertTrue(summary.manuallyStopped, "手动停止也建档，但必须带标记（DECISIONS §3）")
    }

    func test_restoredSnapshot_preservesManualStopFlagAcrossTransports() async throws {
        let (original, fake1, _, _) = await makeSUT()
        await original.markAppInitiatedStart()
        await fake1.simulateNotification(characteristic: .systemState, value: 1)
        try await settle()
        await original.markManualStopRequested()

        let snapshot = await original.captureSnapshot()
        let fake2 = FakeTransport()
        let restored = SessionTracker(transport: fake2)
        await restored.restoreSnapshot(snapshot)
        await restored.start()
        let collector = EventCollector()
        let stream = await restored.events
        Task {
            for await event in stream { await collector.add(event) }
        }

        await fake2.simulateNotification(characteristic: .systemState, value: 0)
        try await settle()

        let events = await collector.current()
        guard case .sessionCompleted(let summary)? = events.last else {
            return XCTFail("恢复手动停止标记后应有完成事件")
        }
        XCTAssertTrue(summary.manuallyStopped)
    }

    // MARK: - 异常与边界

    func test_unknownState_isPublishedSeparatelyWithoutCompletingSession() async throws {
        let fake = FakeTransport()
        let tracker = SessionTracker(transport: fake)
        await tracker.start()
        let collector = StateCollector()
        let states = await tracker.stateEvents
        Task {
            for await state in states { await collector.add(state) }
        }

        await fake.simulateNotification(characteristic: .systemState, value: 2)
        try await settle()

        let received = await collector.current()
        XCTAssertEqual(received, [.unknown(2)])
    }

    func test_wrongLengthNotification_isDiscarded_noEvents() async throws {
        let (_, fake, _, collector) = await makeSUT()
        await fake.simulateRawNotification(characteristic: .systemState, data: Data([0x01]))
        try await settle()
        let events = await collector.current()
        XCTAssertTrue(events.isEmpty, "错误长度丢弃，不得按 0 处理（§6.3）")
    }

    func test_wrongLengthNotification_writesDiagnosticWithoutTreatingAsIdle() async throws {
        let fake = FakeTransport()
        let diagnostics = DiagnosticLog()
        let tracker = SessionTracker(transport: fake, diagnostics: diagnostics)
        await tracker.start()

        await fake.simulateRawNotification(characteristic: .systemState, data: Data([0x01]))
        try await settle()

        let entries = await diagnostics.entries()
        let warnings = entries.filter { $0.category == "SYS_STATE" }
        XCTAssertEqual(warnings.count, 1)
        XCTAssertEqual(warnings.first?.level, .warning)
    }

    func test_nonSystemStateNotification_logsCharacteristicUUIDAndRawBytes() async throws {
        let fake = FakeTransport()
        let diagnostics = DiagnosticLog()
        let tracker = SessionTracker(transport: fake, diagnostics: diagnostics)
        await tracker.start()

        await fake.simulateRawNotification(characteristic: .servoAngle, data: Data([0x03, 0x3E]))
        try await settle()

        let entries = await diagnostics.entries()
        guard let entry = entries.first(where: { $0.category == "GATT_NOTIFICATION" }) else {
            return XCTFail("每个设备通知都应记录，实际为 \(entries.map(\.message))")
        }
        XCTAssertEqual(entry.level, .debug)
        XCTAssertTrue(entry.message.contains("characteristic=servoAngle"))
        XCTAssertTrue(entry.message.contains(CrystalGATT.Characteristic.servoAngle.uuid))
        XCTAssertTrue(entry.message.contains("bytes=03 3E"))
    }

    func test_unknownStateValue_doesNotEndSession() async throws {
        let (tracker, fake, _, collector) = await makeSUT()
        await tracker.markAppInitiatedStart()
        await fake.simulateNotification(characteristic: .systemState, value: 1)
        await fake.simulateNotification(characteristic: .systemState, value: 2) // 未定义值
        try await settle()
        let events = await collector.current()
        XCTAssertEqual(events.count, 1, "未知状态不得当作 idle 结束会话（§6.1、§10.5）")
        await fake.simulateNotification(characteristic: .systemState, value: 0)
        try await settle()
        let finalEvents = await collector.current()
        XCTAssertEqual(finalEvents.count, 2, "真正的 idle 到达后才结束")
    }

    func test_missingIdleNotification_doesNotInventCompletion() async throws {
        let (tracker, fake, _, collector) = await makeSUT()
        await tracker.markAppInitiatedStart()
        await fake.simulateNotification(characteristic: .systemState, value: 1)
        try await settle()

        let events = await collector.current()

        XCTAssertEqual(events.count, 1)
    }

    func test_delayedIdle_completesOnlyWhenNotificationArrives() async throws {
        let (tracker, fake, _, collector) = await makeSUT()
        await tracker.markAppInitiatedStart()
        await fake.simulateNotification(characteristic: .systemState, value: 1)
        try await settle()
        let beforeIdle = await collector.current()
        XCTAssertEqual(beforeIdle.count, 1)

        try await Task.sleep(nanoseconds: 200_000_000)
        await fake.simulateNotification(characteristic: .systemState, value: 0)
        try await settle()

        let afterIdle = await collector.current()
        XCTAssertEqual(afterIdle.count, 2)
    }

    func test_duplicateGrindingNotifications_singleStartedEvent() async throws {
        let (tracker, fake, _, collector) = await makeSUT()
        await tracker.markAppInitiatedStart()
        await fake.simulateNotification(characteristic: .systemState, value: 1)
        await fake.simulateNotification(characteristic: .systemState, value: 1) // 重复快照容忍（§6.3）
        try await settle()
        let events = await collector.current()
        XCTAssertEqual(events.count, 1)
    }

    func test_idleWithoutActiveSession_noEvent() async throws {
        let (_, fake, _, collector) = await makeSUT()
        await fake.simulateNotification(characteristic: .systemState, value: 0)
        try await settle()
        let events = await collector.current()
        XCTAssertTrue(events.isEmpty, "没有进行中会话时 idle 不产生记录")
    }

    func test_nonSystemStateNotifications_ignored() async throws {
        let (_, fake, _, collector) = await makeSUT()
        await fake.simulateNotification(characteristic: .servoAngle, value: 830)
        try await settle()
        let events = await collector.current()
        XCTAssertTrue(events.isEmpty)
    }
}

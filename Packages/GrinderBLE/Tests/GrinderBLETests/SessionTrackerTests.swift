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

    // MARK: - 异常与边界

    func test_wrongLengthNotification_isDiscarded_noEvents() async throws {
        let (_, fake, _, collector) = await makeSUT()
        await fake.simulateRawNotification(characteristic: .systemState, data: Data([0x01]))
        try await settle()
        let events = await collector.current()
        XCTAssertTrue(events.isEmpty, "错误长度丢弃，不得按 0 处理（§6.3）")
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

import XCTest
import GrinderBLE
import SwiftData
@testable import BochoyGrinder

/// M1e 纵切面编排：连接 → 发送（回读校验）→ 启动 → 状态驱动会话 → 自动建档。
@MainActor
final class GrindSessionCoordinatorTests: XCTestCase {

    private let params = GrindParameters(grind: 830, motor: 1200, feed: 88)

    private func makeSUT() throws -> (GrindSessionCoordinator, FakeTransport, ModelContext) {
        let container = try ModelContainer(
            for: Drink.self, GrindProfile.self, GrindRecord.self,
            configurations: ModelConfiguration(isStoredInMemoryOnly: true)
        )
        let context = ModelContext(container)
        let fake = FakeTransport()
        let coordinator = GrindSessionCoordinator(
            transport: fake, modelContext: context,
            contextProvider: {
                RecordFactory.ConfigContext(
                    configId: UUID(), configName: "拿铁标准", drinkName: "拿铁",
                    bagIds: [], bagNames: [], grinderName: "CRYSTAL-E57C", referenceDose: 18
                )
            }
        )
        return (coordinator, fake, context)
    }

    private func settle() async throws {
        try await Task.sleep(nanoseconds: 150_000_000)
    }

    func test_send_whenNotConnected_failsWithoutTouchingTransport() async throws {
        let (sut, fake, _) = try makeSUT()
        await sut.send(params)
        guard case .failure = sut.phase else { return XCTFail("未连接必须失败") }
        let ops = await fake.snapshotOps()
        XCTAssertTrue(ops.isEmpty)
    }

    func test_connect_thenSend_successMovesToReadyToStart() async throws {
        let (sut, fake, _) = try makeSUT()
        try await sut.connect()
        await fake.setReadValues([.servoAngle: 830, .motorRPM: 1200, .feedRPM: 88])
        await sut.send(params)
        XCTAssertEqual(sut.phase, .readyToStart(params))
    }

    func test_send_notInPlace_showsFailure_andStartBlocked() async throws {
        let (sut, fake, _) = try makeSUT()
        try await sut.connect()
        await fake.setReadValues([.servoAngle: 0, .motorRPM: 1200, .feedRPM: 88]) // 研磨度未到位
        await sut.send(params)
        guard case .failure = sut.phase else { return XCTFail("未到位不得进入 ready") }
        await sut.start()
        let ops = await fake.snapshotOps()
        XCTAssertFalse(ops.contains(.write(.bootSign, 3)), "未到位时启动命令不得发送（DECISIONS §4）")
    }

    func test_fullFlow_startThenIdle_createsAppSessionRecord_showsQuickCapture() async throws {
        let (sut, fake, context) = try makeSUT()
        try await sut.connect()
        await fake.setReadValues([.servoAngle: 830, .motorRPM: 1200, .feedRPM: 88])
        await sut.send(params)
        await sut.start()
        await fake.simulateNotification(characteristic: .systemState, value: 1)
        try await settle()
        guard case .grinding = sut.phase else { return XCTFail("SYS=1 后应显示研磨中") }
        await fake.simulateNotification(characteristic: .systemState, value: 0)
        try await settle()
        XCTAssertEqual(sut.phase, .idle)
        XCTAssertTrue(sut.showsQuickCapture, "研磨结束自动弹出补录（DECISIONS §3）")
        let records = try context.fetch(FetchDescriptor<GrindRecord>())
        XCTAssertEqual(records.count, 1, "设备回空闲必须自动建档")
        XCTAssertEqual(records.first?.origin, .appSession)
        XCTAssertEqual(records.first?.grind, 830, "记录参数取实际发送快照")
        XCTAssertEqual(records.first?.configName, "拿铁标准")
        XCTAssertTrue(records.first?.pending ?? false)
    }

    func test_manualStop_recordCarriesManualStopFlag() async throws {
        let (sut, fake, context) = try makeSUT()
        try await sut.connect()
        await fake.setReadValues([.servoAngle: 830, .motorRPM: 1200, .feedRPM: 88])
        await sut.send(params)
        await sut.start()
        await fake.simulateNotification(characteristic: .systemState, value: 1)
        try await settle()
        try await sut.stop()
        await fake.simulateNotification(characteristic: .systemState, value: 0)
        try await settle()
        let records = try context.fetch(FetchDescriptor<GrindRecord>())
        XCTAssertEqual(records.first?.manuallyStopped, true, "手动停止也建档，带标记")
    }

    func test_physicalButtonSession_createsPendingPhysicalRecord() async throws {
        let (sut, fake, context) = try makeSUT()
        try await sut.connect()
        // 不经过 send/start：用户按了机身上的按钮
        await fake.simulateNotification(characteristic: .systemState, value: 1)
        try await settle()
        await fake.simulateNotification(characteristic: .systemState, value: 0)
        try await settle()
        let records = try context.fetch(FetchDescriptor<GrindRecord>())
        XCTAssertEqual(records.count, 1)
        XCTAssertEqual(records.first?.origin, .physicalSession)
        XCTAssertNil(records.first?.configId, "物理研磨无配置上下文，留待对账")
        XCTAssertTrue(records.first?.pending ?? false)
    }
}

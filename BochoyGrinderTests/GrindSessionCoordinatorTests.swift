import XCTest
import GrinderBLE
import SwiftData
@testable import BochoyGrinder

/// M1e 纵切面编排：连接 → 发送（回读校验）→ 启动 → 状态驱动会话 → 自动建档。
@MainActor
final class GrindSessionCoordinatorTests: XCTestCase {

    private let params = GrindParameters(grind: 830, motor: 1200, feed: 88)

    private func makeSUT(
        contextProvider: @escaping () -> RecordFactory.ConfigContext = {
            RecordFactory.ConfigContext(
                configId: UUID(), configName: "拿铁标准", drinkName: "拿铁",
                bagIds: [], bagNames: [], grinderName: "CRYSTAL-E57C", referenceDose: 18
            )
        },
        diagnostics: DiagnosticLog? = nil
    ) throws -> (GrindSessionCoordinator, FakeTransport, ModelContext) {
        let container = try ModelContainer(
            for: Drink.self, GrindProfile.self, GrindRecord.self,
            configurations: ModelConfiguration(isStoredInMemoryOnly: true)
        )
        let context = ModelContext(container)
        let fake = FakeTransport()
        let coordinator = GrindSessionCoordinator(
            transport: fake, modelContext: context, contextProvider: contextProvider,
            diagnostics: diagnostics
        )
        return (coordinator, fake, context)
    }

    private func settle() async throws {
        try await Task.sleep(nanoseconds: 150_000_000)
    }

    func test_start_afterTransportDisconnect_doesNotWriteSmartStart() async throws {
        let (sut, fake, _) = try makeSUT()
        try await sut.connect()
        await fake.setReadValues([.servoAngle: 830, .motorRPM: 1200, .feedRPM: 88])
        await sut.send(params)
        await fake.reset()
        try await settle()

        await sut.start()

        XCTAssertFalse(sut.isConnected)
        XCTAssertNil(sut.systemState)
        XCTAssertNil(sut.pushedParameters)
        XCTAssertNil(sut.pushedCountdownSeconds)
        let ops = await fake.snapshotOps()
        XCTAssertFalse(ops.contains(.write(.bootSign, 3)))
    }

    func test_send_whenNotConnected_failsWithoutTouchingTransport() async throws {
        let (sut, fake, _) = try makeSUT()
        await sut.send(params)
        guard case .failure = sut.phase else { return XCTFail("未连接必须失败") }
        let ops = await fake.snapshotOps()
        XCTAssertTrue(ops.isEmpty)
    }

    func test_send_whileGrinding_doesNotWriteParametersOrLeaveSession() async throws {
        let (sut, fake, _) = try makeSUT()
        try await sut.connect()
        await fake.simulateNotification(characteristic: .systemState, value: 1)
        try await settle()
        let operationsBeforeSend = await fake.snapshotOps()

        await sut.send(params)

        guard case .grinding = sut.phase else { return XCTFail("研磨中发送不得退出真实会话") }
        let operationsAfterSend = await fake.snapshotOps()
        XCTAssertEqual(operationsAfterSend, operationsBeforeSend, "研磨中不得再次写入参数")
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

    func test_unknownStateNotification_exposesUnknownAndKeepsSessionActive() async throws {
        let (sut, fake, _) = try makeSUT()
        try await sut.connect()
        await fake.simulateNotification(characteristic: .systemState, value: 1)
        try await settle()

        await fake.simulateNotification(characteristic: .systemState, value: 2)
        try await settle()

        XCTAssertEqual(sut.systemState, .unknown(2))
        guard case .grinding = sut.phase else { return XCTFail("未知状态不能结束研磨会话") }
    }

    func test_startReadFindsUnknownState_failsAndExposesUnknown() async throws {
        let (sut, fake, _) = try makeSUT()
        try await sut.connect()
        await fake.setReadValues([.servoAngle: 830, .motorRPM: 1200, .feedRPM: 88])
        await sut.send(params)
        await fake.setReadValues([.systemState: 2])

        await sut.start()

        XCTAssertEqual(sut.phase, .readyToStart(params), "启动失败必须保留准备页状态")
        XCTAssertEqual(sut.systemState, .unknown(2))
        let ops = await fake.snapshotOps()
        XCTAssertFalse(ops.contains(.write(.bootSign, 3)))
    }

    func test_startFailure_exposesStartError() async throws {
        let (sut, fake, _) = try makeSUT()
        try await sut.connect()
        await fake.setReadValues([.servoAngle: 830, .motorRPM: 1200, .feedRPM: 88])
        await sut.send(params)
        await fake.setReadValues([.systemState: 2])

        await sut.start()

        XCTAssertEqual(sut.startError, "start.failed")
    }

    func test_acknowledgeStartFailure_clearsStartError() async throws {
        let (sut, fake, _) = try makeSUT()
        try await sut.connect()
        await fake.setReadValues([.servoAngle: 830, .motorRPM: 1200, .feedRPM: 88])
        await sut.send(params)
        await fake.setReadValues([.systemState: 2])
        await sut.start()
        guard sut.startError != nil else { return XCTFail("测试前置条件：必须先有启动错误") }

        sut.acknowledgeStartFailure()

        XCTAssertNil(sut.startError)
    }

    func test_appSession_recordKeepsConfigContextCapturedWhenSending() async throws {
        var config = RecordFactory.ConfigContext(
            configId: UUID(), configName: "发送时配置", drinkName: "拿铁",
            bagIds: [], bagNames: [], grinderName: "吧台磨", referenceDose: 18
        )
        let (sut, fake, context) = try makeSUT(contextProvider: { config })
        try await sut.connect()
        await fake.setReadValues([.servoAngle: 830, .motorRPM: 1200, .feedRPM: 88])
        await sut.send(params)
        config.configName = "发送后切换"
        config.drinkName = "手冲"

        await sut.start()
        await fake.simulateNotification(characteristic: .systemState, value: 1)
        try await settle()
        await fake.simulateNotification(characteristic: .systemState, value: 0)
        try await settle()

        let record = try XCTUnwrap(context.fetch(FetchDescriptor<GrindRecord>()).first)
        XCTAssertEqual(record.configName, "发送时配置")
        XCTAssertEqual(record.drinkName, "拿铁")
    }

    func test_sendSuccess_exportsOperationDiagnostic() async throws {
        let diagnostics = DiagnosticLog()
        let (sut, fake, _) = try makeSUT(diagnostics: diagnostics)
        try await sut.connect()
        await fake.setReadValues([.servoAngle: 830, .motorRPM: 1200, .feedRPM: 88])

        await sut.send(params)

        let exported = await diagnostics.export()
        XCTAssertTrue(exported.contains("parametersSent"))
    }

    func test_connectSuccess_exportsConnectionDiagnostic() async throws {
        let diagnostics = DiagnosticLog()
        let (sut, _, _) = try makeSUT(diagnostics: diagnostics)

        try await sut.connect()

        let exported = await diagnostics.export()
        XCTAssertTrue(exported.contains("connected"))
    }

    func test_sendFailure_exportsErrorDiagnostic() async throws {
        let diagnostics = DiagnosticLog()
        let (sut, fake, _) = try makeSUT(diagnostics: diagnostics)
        try await sut.connect()
        await fake.setReadValues([.servoAngle: 0, .motorRPM: 1200, .feedRPM: 88])

        await sut.send(params)

        let exported = await diagnostics.export()
        XCTAssertTrue(exported.contains("parametersFailed"))
    }

    func test_startSuccess_exportsCommandDiagnostic() async throws {
        let diagnostics = DiagnosticLog()
        let (sut, fake, _) = try makeSUT(diagnostics: diagnostics)
        try await sut.connect()
        await fake.setReadValues([.servoAngle: 830, .motorRPM: 1200, .feedRPM: 88])
        await sut.send(params)

        await sut.start()

        let exported = await diagnostics.export()
        XCTAssertTrue(exported.contains("smartStart"))
    }

    func test_startFailure_exportsCommandDiagnostic() async throws {
        let diagnostics = DiagnosticLog()
        let (sut, fake, _) = try makeSUT(diagnostics: diagnostics)
        try await sut.connect()
        await fake.setReadValues([.servoAngle: 830, .motorRPM: 1200, .feedRPM: 88])
        await sut.send(params)
        await fake.setReadValues([.systemState: 2])

        await sut.start()

        let exported = await diagnostics.export()
        XCTAssertTrue(exported.contains("startFailed"))
    }

    func test_stopSuccess_exportsCommandDiagnostic() async throws {
        let diagnostics = DiagnosticLog()
        let (sut, _, _) = try makeSUT(diagnostics: diagnostics)
        try await sut.connect()

        try await sut.stop()

        let exported = await diagnostics.export()
        XCTAssertTrue(exported.contains("stopCommand"))
    }

    func test_disconnect_exportsConnectionDiagnostic() async throws {
        let diagnostics = DiagnosticLog()
        let (sut, fake, _) = try makeSUT(diagnostics: diagnostics)
        try await sut.connect()

        await fake.reset()
        try await settle()

        let exported = await diagnostics.export()
        XCTAssertTrue(exported.contains("disconnected"))
    }

    func test_physicalSession_exportsStateAndDeviceDiagnostics() async throws {
        let diagnostics = DiagnosticLog()
        let (sut, fake, _) = try makeSUT(diagnostics: diagnostics)
        try await sut.connect()
        await fake.simulateNotification(characteristic: .systemState, value: 1)
        try await settle()
        await fake.simulateNotification(characteristic: .systemState, value: 0)
        try await settle()

        let exported = await diagnostics.export()

        XCTAssertTrue(exported.contains("sessionStarted"))
        XCTAssertTrue(exported.contains("sessionCompleted"))
        XCTAssertTrue(exported.contains("CRYSTAL-E57C"))
    }

    func test_physicalSession_keepsGrinderNameButNeverUsesCurrentConfig() async throws {
        let (sut, fake, context) = try makeSUT()
        try await sut.connect()
        await fake.simulateNotification(characteristic: .systemState, value: 1)
        try await settle()
        await fake.simulateNotification(characteristic: .systemState, value: 0)
        try await settle()

        let record = try XCTUnwrap(context.fetch(FetchDescriptor<GrindRecord>()).first)
        XCTAssertEqual(record.grinderName, "CRYSTAL-E57C")
        XCTAssertNil(record.configId)
        XCTAssertNil(record.configName)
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

    func test_appSession_recordUsesCountdownCapturedWhenSending() async throws {
        let (sut, fake, context) = try makeSUT()
        try await sut.connect()
        await fake.setReadValues([.servoAngle: 830, .motorRPM: 1200, .feedRPM: 88])
        await sut.send(params, localCountdownSeconds: 14.5)
        await sut.start()
        await fake.simulateNotification(characteristic: .systemState, value: 1)
        try await settle()
        await fake.simulateNotification(characteristic: .systemState, value: 0)
        try await settle()

        let record = try XCTUnwrap(context.fetch(FetchDescriptor<GrindRecord>()).first)
        XCTAssertEqual(record.localCountdownSeconds, 14.5)
    }

    func test_sendNotificationArrivingDuringWrite_isNotOverwrittenByReady() async throws {
        let (sut, fake, _) = try makeSUT()
        try await sut.connect()
        await fake.setReadValues([.servoAngle: 830, .motorRPM: 1200, .feedRPM: 88])
        await fake.setOnWrite { characteristic, _ in
            guard characteristic == .feedRPM else { return }
            await fake.simulateNotification(characteristic: .systemState, value: 1)
            try? await Task.sleep(nanoseconds: 50_000_000)
        }

        await sut.send(params)
        try await settle()

        guard case .grinding = sut.phase else {
            return XCTFail("发送期间到达的真实研磨状态不得被 readyToStart 覆盖：\(sut.phase)")
        }
    }

    func test_sendFailureAfterRealGrinding_doesNotOverwriteSession() async throws {
        let (sut, fake, _) = try makeSUT()
        try await sut.connect()
        await fake.setReadValues([.servoAngle: 830, .motorRPM: 1200, .feedRPM: 88])
        await fake.setReadFailures([.feedRPM])
        await fake.setOnWrite { characteristic, _ in
            guard characteristic == .feedRPM else { return }
            await fake.simulateNotification(characteristic: .systemState, value: 1)
            try? await Task.sleep(nanoseconds: 50_000_000)
        }

        await sut.send(params)
        try await settle()

        guard case .grinding = sut.phase else {
            return XCTFail("真实研磨后的发送错误不得覆盖设备会话：\(sut.phase)")
        }
    }

    func test_startNotificationArrivingDuringWrite_isNotOverwrittenByStarting() async throws {
        let (sut, fake, _) = try makeSUT()
        try await sut.connect()
        await fake.setReadValues([.servoAngle: 830, .motorRPM: 1200, .feedRPM: 88])
        await sut.send(params)
        await fake.setOnWrite { characteristic, value in
            if characteristic == .bootSign && value == 3 {
                await fake.simulateNotification(characteristic: .systemState, value: 1)
            }
        }

        await sut.start()
        try await settle()

        guard case .grinding = sut.phase else {
            return XCTFail("写命令期间到达的 SYS=1 不得被后到的 starting 覆盖：\(sut.phase)")
        }
    }

    func test_startFailureAfterRealGrinding_doesNotReturnToReady() async throws {
        let (sut, fake, _) = try makeSUT()
        try await sut.connect()
        await fake.setReadValues([.servoAngle: 830, .motorRPM: 1200, .feedRPM: 88])
        await sut.send(params)
        await fake.setWriteDelayNanos(100_000_000)
        await fake.setWriteFailures([.bootSign])

        let startTask = Task { await sut.start() }
        try await Task.sleep(nanoseconds: 20_000_000)
        await fake.simulateNotification(characteristic: .systemState, value: 1)
        await startTask.value
        try await settle()

        guard case .grinding = sut.phase else {
            return XCTFail("真实研磨后的启动写错误不得退回准备页：\(sut.phase)")
        }
    }

    func test_sessionCompletion_exposesCreatedRecordForQuickCapture() async throws {
        let (sut, fake, context) = try makeSUT()
        try await sut.connect()
        await fake.simulateNotification(characteristic: .systemState, value: 1)
        try await settle()
        await fake.simulateNotification(characteristic: .systemState, value: 0)
        try await settle()

        let record = try XCTUnwrap(context.fetch(FetchDescriptor<GrindRecord>()).first)
        XCTAssertEqual(sut.completedRecord?.id, record.id)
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

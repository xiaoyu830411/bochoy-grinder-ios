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
        controlPreferences: GrinderControlPreferenceStore? = nil,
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
            controlPreferences: controlPreferences, diagnostics: diagnostics
        )
        return (coordinator, fake, context)
    }

    private func settle() async throws {
        try await Task.sleep(nanoseconds: 150_000_000)
    }

    private func completeParameterAdjustment(_ fake: FakeTransport) async throws {
        await fake.simulateNotification(characteristic: .systemState, value: 1)
        await fake.simulateNotification(characteristic: .systemState, value: 0)
        try await settle()
    }

    func test_connectWithDiagnostics_recordsInitializationCallsAndDeviceNotifications() async throws {
        let diagnostics = DiagnosticLog()
        let (sut, fake, _) = try makeSUT(diagnostics: diagnostics)

        try await sut.connect()
        await fake.simulateNotification(characteristic: .servoAngle, value: 830)
        try await settle()

        let entries = await diagnostics.entries()
        let categories = entries.map(\.category)
        XCTAssertTrue(categories.contains("GATT_NOTIFY"), "初始化订阅必须进入诊断日志")
        XCTAssertTrue(categories.contains("GATT_READ"), "初始化读取必须进入诊断日志")
        XCTAssertTrue(categories.contains("GATT_NOTIFICATION"), "设备通知必须进入同一份诊断日志")
    }

    func test_enablingAppControlWhileReady_preventsStartWithoutWritingCommand() async throws {
        let suiteName = "GrindSessionCoordinatorTests.Preferences.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suiteName)!
        defer { defaults.removePersistentDomain(forName: suiteName) }
        let preferences = GrinderControlPreferenceStore(defaults: defaults)
        let (sut, fake, _) = try makeSUT(controlPreferences: preferences)
        try await sut.connect()
        await fake.setReadValues([.servoAngle: 830, .motorRPM: 1200, .feedRPM: 88])
        await sut.send(params)
        try await completeParameterAdjustment(fake)
        preferences.isAppControlDisabled = true

        await sut.start()

        XCTAssertEqual(sut.phase, .readyToStart(params))
        let operations = await fake.snapshotOps()
        XCTAssertFalse(operations.contains(.write(.bootSign, 3)))
    }

    func test_start_afterTransportDisconnect_doesNotWriteSmartStart() async throws {
        let (sut, fake, _) = try makeSUT()
        try await sut.connect()
        await fake.setReadValues([.servoAngle: 830, .motorRPM: 1200, .feedRPM: 88])
        await sut.send(params)
        try await completeParameterAdjustment(fake)
        await fake.reset()
        try await settle()

        await sut.start()

        XCTAssertFalse(sut.isConnected)
        XCTAssertNil(sut.systemState)
        let ops = await fake.snapshotOps()
        XCTAssertFalse(ops.contains(.write(.bootSign, 3)))
    }

    func test_disconnectDuringPreparation_keepsCapturedSnapshotForManualResync() async throws {
        let (sut, fake, _) = try makeSUT()
        try await sut.connect()
        await fake.setReadValues([.servoAngle: 830, .motorRPM: 1200, .feedRPM: 88])
        await sut.send(params)
        try await completeParameterAdjustment(fake)

        await fake.reset()
        try await settle()

        XCTAssertEqual(sut.pushedParameters, params)
    }

    func test_connectWhenPhysicalSessionAlreadyRunning_exposesPhysicalActivity() async throws {
        let (sut, fake, _) = try makeSUT()
        await fake.setReadValues([.systemState: 1])

        try await sut.connect()

        XCTAssertTrue(sut.isPhysicalSessionActive)
    }

    func test_unknownStateDuringPhysicalSession_hidesPhysicalActivity() async throws {
        let (sut, fake, _) = try makeSUT()
        try await sut.connect()
        await fake.simulateNotification(characteristic: .systemState, value: 1)
        try await settle()
        XCTAssertTrue(sut.isPhysicalSessionActive, "测试前置条件：物理运行已经开始")

        await fake.simulateNotification(characteristic: .systemState, value: 2)
        try await settle()

        XCTAssertFalse(sut.isPhysicalSessionActive)
    }

    func test_disconnectDuringPhysicalSession_clearsPhysicalActivity() async throws {
        let (sut, fake, _) = try makeSUT()
        try await sut.connect()
        await fake.simulateNotification(characteristic: .systemState, value: 1)
        try await settle()
        XCTAssertTrue(sut.isPhysicalSessionActive, "测试前置条件：物理运行已经开始")

        await fake.reset()
        try await settle()

        XCTAssertFalse(sut.isPhysicalSessionActive)
        XCTAssertNil(sut.systemState)
    }

    func test_physicalStartBeforeSynchronization_requiresManualResyncAfterIdle() async throws {
        let (sut, fake, _) = try makeSUT()
        try await sut.connect()
        sut.beginPreparation(params)

        await fake.simulateNotification(characteristic: .systemState, value: 1)
        try await settle()
        await fake.simulateNotification(characteristic: .systemState, value: 0)
        try await settle()

        XCTAssertEqual(sut.phase, .failure("ready.resyncRequired"))
        XCTAssertEqual(sut.pushedParameters, params)
        XCTAssertFalse(sut.isReadyForStart)
    }

    func test_beginPreparation_capturesSnapshotWithoutTransportWrites() async throws {
        let (sut, fake, _) = try makeSUT()
        try await sut.connect()
        let operationsBeforePreparation = await fake.snapshotOps()

        sut.beginPreparation(params)

        XCTAssertEqual(sut.phase, .awaitingSync)
        XCTAssertEqual(sut.pushedParameters, params)
        let operationsAfterPreparation = await fake.snapshotOps()
        XCTAssertEqual(operationsAfterPreparation, operationsBeforePreparation)
    }

    func test_synchronizePreparedParameters_writesOnlyOncePerPreparationEntry() async throws {
        let (sut, fake, _) = try makeSUT()
        try await sut.connect()
        await fake.setReadValues([.servoAngle: 830, .motorRPM: 1200, .feedRPM: 88])
        await fake.setWriteDelayNanos(100_000_000)
        sut.beginPreparation(params)

        let firstAttempt = Task { await sut.synchronizePreparedParameters() }
        try await Task.sleep(nanoseconds: 20_000_000)
        await sut.synchronizePreparedParameters()
        await firstAttempt.value
        try await completeParameterAdjustment(fake)

        XCTAssertEqual(sut.phase, .readyToStart(params))
        let writes = await fake.snapshotOps().compactMap { operation -> FakeTransport.Op? in
            guard case .write = operation else { return nil }
            return operation
        }
        XCTAssertEqual(writes, [
            .write(.targetAngle, 830), .write(.bootSign, 5),
            .write(.motorRPM, 1200), .write(.feedRPM, 88)
        ])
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
        await fake.setReadValues([.servoAngle: 830, .motorRPM: 1200, .feedRPM: 88])
        await sut.send(params)
        try await completeParameterAdjustment(fake)
        await sut.start()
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
        try await completeParameterAdjustment(fake)
        XCTAssertEqual(sut.phase, .readyToStart(params))
    }

    func test_verifiedParameters_becomesTrueOnlyAfterReadbackSucceeds() async throws {
        let (sut, fake, _) = try makeSUT()
        try await sut.connect()
        await fake.setReadValues([.servoAngle: 830, .motorRPM: 1200, .feedRPM: 88])
        await fake.setWriteDelayNanos(200_000_000)

        let sendTask = Task { await sut.send(params) }
        try await Task.sleep(nanoseconds: 50_000_000)
        XCTAssertFalse(sut.hasVerifiedParameters)
        await sendTask.value
        XCTAssertFalse(sut.hasVerifiedParameters, "写入完成但尚未真实空闲和最终回读时，不得标记参数已验证")
        try await completeParameterAdjustment(fake)

        XCTAssertTrue(sut.hasVerifiedParameters, "真实空闲后的最终回读全部一致后才能把参数检查项标记为完成")
    }

    func test_readyForStart_requiresKnownIdleAfterParameterVerification() async throws {
        let (sut, fake, _) = try makeSUT()
        try await sut.connect()
        await fake.setReadValues([.servoAngle: 830, .motorRPM: 1200, .feedRPM: 88])
        await sut.send(params)
        try await completeParameterAdjustment(fake)
        XCTAssertTrue(sut.isReadyForStart)

        await fake.simulateNotification(characteristic: .systemState, value: 2)
        try await settle()
        XCTAssertFalse(sut.isReadyForStart, "设备状态未知时不得显示可启动的就绪状态")

        await fake.simulateNotification(characteristic: .systemState, value: 0)
        try await settle()
        XCTAssertTrue(sut.isReadyForStart)
    }

    func test_bootSign5Adjustment_waitsForIdleBeforeReady() async throws {
        let (sut, fake, _) = try makeSUT()
        try await sut.connect()
        await fake.setReadValues([.servoAngle: 830, .motorRPM: 1200, .feedRPM: 88])
        await fake.setWriteDelayNanos(50_000_000)

        let sendTask = Task { await sut.send(params) }
        try await Task.sleep(nanoseconds: 80_000_000)
        await fake.simulateNotification(characteristic: .systemState, value: 1)
        await sendTask.value

        XCTAssertEqual(sut.phase, .sending, "BOOT=5 后必须等真实空闲，不能仅靠参数回读就绪")
        XCTAssertFalse(sut.isReadyForStart)

        await fake.simulateNotification(characteristic: .systemState, value: 0)
        try await settle()
        XCTAssertEqual(sut.phase, .readyToStart(params))
        XCTAssertTrue(sut.isReadyForStart)
    }

    func test_bootSign5Adjustment_idleTriggersFreshParameterReadback() async throws {
        let (sut, fake, _) = try makeSUT()
        try await sut.connect()
        await fake.setReadValues([
            .systemState: 0, .servoAngle: 830, .motorRPM: 1200, .feedRPM: 88
        ])
        await fake.setOnWrite { characteristic, _ in
            guard characteristic == .feedRPM else { return }
            await fake.setReadValues([
                .systemState: 1, .servoAngle: 830, .motorRPM: 1200, .feedRPM: 88
            ])
        }

        await sut.send(params)
        let operationsBeforeIdle = await fake.snapshotOps().count
        await fake.simulateNotification(characteristic: .systemState, value: 0)
        try await settle()

        let operationsAfterIdle = await fake.snapshotOps().dropFirst(operationsBeforeIdle)
        let freshParameterReads = operationsAfterIdle.filter { operation in
            switch operation {
            case .read(.servoAngle), .read(.motorRPM), .read(.feedRPM): return true
            default: return false
            }
        }
        XCTAssertEqual(freshParameterReads, [
            .read(.servoAngle), .read(.motorRPM), .read(.feedRPM)
        ], "SYS_STATE=0 后必须重新读取三项参数，不能沿用调整中的旧回读")
    }

    func test_bootSign5Adjustment_idleWithMismatchedParameter_failsInsteadOfReady() async throws {
        let (sut, fake, _) = try makeSUT()
        try await sut.connect()
        await fake.setReadValues([
            .systemState: 0, .servoAngle: 830, .motorRPM: 1200, .feedRPM: 88
        ])
        await fake.setOnWrite { characteristic, _ in
            guard characteristic == .feedRPM else { return }
            await fake.setReadValues([
                .systemState: 1, .servoAngle: 830, .motorRPM: 1200, .feedRPM: 88
            ])
        }
        await sut.send(params)
        await fake.setReadValues([
            .systemState: 1, .servoAngle: 830, .motorRPM: 0, .feedRPM: 88
        ])

        await fake.simulateNotification(characteristic: .systemState, value: 0)
        try await settle()

        XCTAssertEqual(sut.phase, .failure("push.not.in.place"))
        XCTAssertFalse(sut.isReadyForStart)
    }

    func test_bootSign5Adjustment_missedIdleNotification_activeStateReadStillBecomesReady() async throws {
        let (sut, fake, _) = try makeSUT()
        try await sut.connect()
        await fake.setReadValues([
            .systemState: 0, .servoAngle: 830, .motorRPM: 1200, .feedRPM: 88
        ])
        await fake.setOnWrite { characteristic, _ in
            guard characteristic == .feedRPM else { return }
            await fake.setReadValues([
                .systemState: 1, .servoAngle: 830, .motorRPM: 1200, .feedRPM: 88
            ])
        }
        await sut.send(params)
        await fake.setReadValues([
            .systemState: 0, .servoAngle: 830, .motorRPM: 1200, .feedRPM: 88
        ])

        try await Task.sleep(nanoseconds: 450_000_000)

        XCTAssertEqual(
            sut.phase, .readyToStart(params),
            "即使丢失空闲通知，300ms 主动状态读取也必须触发最终校验并完成准备"
        )
    }

    func test_bootSign5Adjustment_idleBeforeSendReturns_stillRequiresFinalParameterMatch() async throws {
        let (sut, fake, _) = try makeSUT()
        try await sut.connect()
        await fake.setReadValues([
            .systemState: 0, .servoAngle: 830, .motorRPM: 1200, .feedRPM: 88
        ])
        await fake.setOnWrite { characteristic, _ in
            guard characteristic == .feedRPM else { return }
            await fake.setReadValues([
                .systemState: 0, .servoAngle: 830, .motorRPM: 0, .feedRPM: 88
            ])
            await fake.simulateNotification(characteristic: .systemState, value: 0)
            try? await Task.sleep(nanoseconds: 50_000_000)
        }

        await sut.send(params)
        try await settle()

        XCTAssertEqual(
            sut.phase, .failure("push.not.in.place"),
            "空闲事件即使在写入返回前到达，也不能跳过最终参数校验"
        )
    }

    func test_bootSign5Adjustment_activeReadFindsUnknownState_failsWithoutAutomaticStop() async throws {
        let (sut, fake, _) = try makeSUT()
        try await sut.connect()
        await fake.setReadValues([
            .systemState: 0, .servoAngle: 830, .motorRPM: 1200, .feedRPM: 88
        ])
        await fake.setOnWrite { characteristic, _ in
            guard characteristic == .feedRPM else { return }
            await fake.setReadValues([
                .systemState: 1, .servoAngle: 830, .motorRPM: 1200, .feedRPM: 88
            ])
        }
        await sut.send(params)
        await fake.setReadValues([
            .systemState: 2, .servoAngle: 830, .motorRPM: 1200, .feedRPM: 88
        ])

        try await Task.sleep(nanoseconds: 450_000_000)

        XCTAssertEqual(sut.phase, .failure("ready.statePending"))
        XCTAssertFalse(sut.isReadyForStart)
        let operations = await fake.snapshotOps()
        XCTAssertFalse(operations.contains(.write(.bootSign, 4)))
    }

    func test_bootSign5Adjustment_activeStateReadFailure_failsInsteadOfWaitingForever() async throws {
        let (sut, fake, _) = try makeSUT()
        try await sut.connect()
        await fake.setReadValues([
            .systemState: 0, .servoAngle: 830, .motorRPM: 1200, .feedRPM: 88
        ])
        await fake.setOnWrite { characteristic, _ in
            guard characteristic == .feedRPM else { return }
            await fake.setReadValues([
                .systemState: 1, .servoAngle: 830, .motorRPM: 1200, .feedRPM: 88
            ])
        }
        await sut.send(params)
        await fake.setReadFailures([.systemState])

        try await Task.sleep(nanoseconds: 450_000_000)

        XCTAssertEqual(sut.phase, .failure("push.not.in.place"))
        XCTAssertFalse(sut.isReadyForStart)
    }

    func test_bootSign5Adjustment_unknownStateNotification_failsBeforeNextPollingInterval() async throws {
        let (sut, fake, _) = try makeSUT()
        try await sut.connect()
        await fake.setReadValues([
            .systemState: 0, .servoAngle: 830, .motorRPM: 1200, .feedRPM: 88
        ])
        await fake.setOnWrite { characteristic, _ in
            guard characteristic == .feedRPM else { return }
            await fake.setReadValues([
                .systemState: 1, .servoAngle: 830, .motorRPM: 1200, .feedRPM: 88
            ])
        }
        await sut.send(params)

        await fake.simulateNotification(characteristic: .systemState, value: 1)
        await fake.simulateNotification(characteristic: .systemState, value: 2)
        try await settle()

        XCTAssertEqual(sut.phase, .failure("ready.statePending"))
        XCTAssertFalse(sut.isReadyForStart)
    }

    func test_bootSign5Adjustment_longerThanThreeSeconds_stillWaitsForRealIdle() async throws {
        let (sut, fake, _) = try makeSUT()
        try await sut.connect()
        await fake.setReadValues([
            .systemState: 0, .servoAngle: 830, .motorRPM: 1200, .feedRPM: 88
        ])
        await fake.setOnWrite { characteristic, _ in
            guard characteristic == .feedRPM else { return }
            await fake.setReadValues([
                .systemState: 1, .servoAngle: 830, .motorRPM: 1200, .feedRPM: 88
            ])
        }
        await sut.send(params)

        try await Task.sleep(nanoseconds: 3_400_000_000)
        XCTAssertEqual(sut.phase, .sending, "调整超过旧 3 秒截止也必须是等待，而不是超时失败")
        XCTAssertFalse(sut.isReadyForStart)

        await fake.setReadValues([
            .systemState: 0, .servoAngle: 830, .motorRPM: 1200, .feedRPM: 88
        ])
        try await Task.sleep(nanoseconds: 450_000_000)

        XCTAssertEqual(sut.phase, .readyToStart(params))
    }

    func test_unknownStateDuringFinalParameterReadback_failsInsteadOfStayingSending() async throws {
        let (sut, fake, _) = try makeSUT()
        try await sut.connect()
        await fake.setReadValues([
            .systemState: 0, .servoAngle: 830, .motorRPM: 1200, .feedRPM: 88
        ])
        await sut.send(params)
        await fake.setReadDelayNanos(150_000_000)

        await fake.simulateNotification(characteristic: .systemState, value: 1)
        await fake.simulateNotification(characteristic: .systemState, value: 0)
        try await Task.sleep(nanoseconds: 50_000_000)
        await fake.setReadValues([
            .systemState: 2, .servoAngle: 830, .motorRPM: 1200, .feedRPM: 88
        ])
        await fake.simulateNotification(characteristic: .systemState, value: 2)
        try await Task.sleep(nanoseconds: 550_000_000)

        XCTAssertEqual(
            sut.phase, .failure("ready.statePending"),
            "最终回读期间变为未知状态必须失败，不能因校验守卫静默返回而永久停在同步中"
        )
        XCTAssertFalse(sut.isReadyForStart)
    }

    func test_cancelDuringFinalParameterReadback_lateSuccessDoesNotReopenPreparation() async throws {
        let (sut, fake, _) = try makeSUT()
        try await sut.connect()
        await fake.setReadValues([
            .systemState: 0, .servoAngle: 830, .motorRPM: 1200, .feedRPM: 88
        ])
        await sut.send(params)
        await fake.setReadDelayNanos(150_000_000)
        await fake.simulateNotification(characteristic: .systemState, value: 1)
        await fake.simulateNotification(characteristic: .systemState, value: 0)
        try await Task.sleep(nanoseconds: 50_000_000)

        sut.cancelPreparation()
        try await Task.sleep(nanoseconds: 550_000_000)

        XCTAssertEqual(sut.phase, .idle)
        XCTAssertNil(sut.pushedParameters)
        XCTAssertFalse(sut.isReadyForStart)
        let operations = await fake.snapshotOps()
        XCTAssertFalse(operations.contains(.write(.bootSign, 4)))
    }

    func test_retryDuringPreviousFinalReadback_lateSuccessDoesNotReadyNewAttempt() async throws {
        let (sut, fake, _) = try makeSUT()
        let finalReadGate = FinalReadGate()
        try await sut.connect()
        await fake.setReadValues([
            .systemState: 0, .servoAngle: 830, .motorRPM: 1200, .feedRPM: 88
        ])
        await sut.send(params)
        await fake.setOnRead { characteristic in
            if characteristic == .feedRPM { await finalReadGate.wait() }
        }
        await fake.simulateNotification(characteristic: .systemState, value: 1)
        await fake.simulateNotification(characteristic: .systemState, value: 0)
        try await Task.sleep(nanoseconds: 50_000_000)
        await fake.simulateNotification(characteristic: .systemState, value: 2)
        try await settle()
        XCTAssertEqual(sut.phase, .failure("ready.statePending"))

        await fake.setReadValues([
            .systemState: 0, .servoAngle: 830, .motorRPM: 1200, .feedRPM: 88
        ])
        await fake.setWriteDelayNanos(300_000_000)
        await fake.simulateNotification(characteristic: .systemState, value: 0)
        try await settle()
        let retryTask = Task { await sut.retryPreparation() }
        try await Task.sleep(nanoseconds: 50_000_000)
        guard case .sending = sut.phase else {
            await finalReadGate.open()
            return XCTFail("测试前置条件：新一次同步必须在旧最终回读释放前开始")
        }

        await finalReadGate.open()
        try await Task.sleep(nanoseconds: 150_000_000)
        let phaseAfterLateRead = sut.phase
        await retryTask.value
        sut.cancelPreparation()

        XCTAssertEqual(
            phaseAfterLateRead, .sending,
            "上一次最终回读的迟到成功不得越过新一次同步的写入与校验"
        )
    }

    func test_bootSign5Adjustment_duringParameterReadback_isAdjustingRatherThanBusy() async throws {
        let (sut, fake, _) = try makeSUT()
        try await sut.connect()
        await fake.setReadValues([.servoAngle: 830, .motorRPM: 1200, .feedRPM: 88])
        await fake.setWriteDelayNanos(200_000_000)

        let sendTask = Task { await sut.send(params) }
        try await Task.sleep(nanoseconds: 250_000_000)
        await fake.simulateNotification(characteristic: .systemState, value: 1)
        try await Task.sleep(nanoseconds: 20_000_000)
        let isAdjustingDuringReadback = sut.isParameterAdjusting
        await fake.simulateNotification(characteristic: .systemState, value: 0)
        await sendTask.value
        try await settle()

        XCTAssertTrue(isAdjustingDuringReadback, "本次 BOOT=5 调整在回读完成前也必须显示调整中，不能显示磨豆机忙碌")
    }

    func test_bootSign5Adjustment_idleDoesNotCreatePhysicalRecord() async throws {
        let (sut, fake, context) = try makeSUT()
        try await sut.connect()
        await fake.setReadValues([.servoAngle: 830, .motorRPM: 1200, .feedRPM: 88])
        await fake.setWriteDelayNanos(50_000_000)

        let sendTask = Task { await sut.send(params) }
        try await Task.sleep(nanoseconds: 20_000_000)
        await fake.simulateNotification(characteristic: .systemState, value: 1)
        await sendTask.value
        await fake.simulateNotification(characteristic: .systemState, value: 0)
        try await settle()

        XCTAssertTrue(try context.fetch(FetchDescriptor<GrindRecord>()).isEmpty)
        XCTAssertFalse(sut.showsQuickCapture)
    }

    func test_applyWriteFailureBeforeAdjustment_nextPhysicalSessionDoesNotCreateRecord() async throws {
        let (sut, fake, context) = try makeSUT()
        try await sut.connect()
        await fake.setReadValues([.servoAngle: 830, .motorRPM: 1200, .feedRPM: 88])
        await fake.setWriteFailures([.bootSign])

        await sut.send(params)
        await fake.setWriteFailures([])
        await fake.simulateNotification(characteristic: .systemState, value: 1)
        try await settle()
        await fake.simulateNotification(characteristic: .systemState, value: 0)
        try await settle()

        XCTAssertTrue(try context.fetch(FetchDescriptor<GrindRecord>()).isEmpty)
    }

    func test_cancelDuringBootSign5Adjustment_lateIdleDoesNotRecordOrReopenPreparation() async throws {
        let (sut, fake, context) = try makeSUT()
        try await sut.connect()
        await fake.setReadValues([.servoAngle: 830, .motorRPM: 1200, .feedRPM: 88])
        await fake.setWriteDelayNanos(50_000_000)

        let sendTask = Task { await sut.send(params) }
        try await Task.sleep(nanoseconds: 20_000_000)
        await fake.simulateNotification(characteristic: .systemState, value: 1)
        await sendTask.value
        sut.cancelPreparation()
        await fake.simulateNotification(characteristic: .systemState, value: 0)
        try await settle()

        XCTAssertEqual(sut.phase, .idle)
        XCTAssertNil(sut.pushedParameters)
        XCTAssertTrue(try context.fetch(FetchDescriptor<GrindRecord>()).isEmpty)
    }

    func test_motorWriteFailureAfterAdjustmentRegistration_nextPhysicalSessionIsNotSwallowed() async throws {
        let (sut, fake, _) = try makeSUT()
        try await sut.connect()
        await fake.setReadValues([
            .systemState: 0, .servoAngle: 830, .motorRPM: 1200, .feedRPM: 88
        ])
        await fake.setWriteFailures([.motorRPM])
        await sut.send(params)
        XCTAssertEqual(sut.phase, .failure("push.not.in.place"))

        await fake.setWriteFailures([])
        await fake.simulateNotification(characteristic: .systemState, value: 1)
        try await settle()

        XCTAssertTrue(
            sut.isPhysicalSessionActive,
            "写入失败必须结束本次调整上下文，后续真实运行不得继续被隐藏"
        )
    }

    func test_cancelDuringStartedAdjustment_nextPhysicalSessionIsNotSwallowed() async throws {
        let (sut, fake, _) = try makeSUT()
        try await sut.connect()
        await fake.setReadValues([
            .systemState: 0, .servoAngle: 830, .motorRPM: 1200, .feedRPM: 88
        ])
        await sut.send(params)
        await fake.simulateNotification(characteristic: .systemState, value: 1)
        try await settle()

        sut.cancelPreparation()
        try await settle()
        await fake.simulateNotification(characteristic: .systemState, value: 1)
        try await settle()

        XCTAssertTrue(
            sut.isPhysicalSessionActive,
            "放弃准备后必须撤销旧调整上下文，不能把下一次机身磨豆继续当作刀盘调整"
        )
    }

    func test_sendPrecheckBusy_staysOnPreparationWithoutWritesOrAutomaticRetry() async throws {
        let (sut, fake, _) = try makeSUT()
        try await sut.connect()
        await fake.setReadValues([
            .systemState: 1, .servoAngle: 830, .motorRPM: 1200, .feedRPM: 88
        ])

        await sut.send(params)

        XCTAssertEqual(sut.phase, .failure("grinder.busy"))
        XCTAssertEqual(sut.systemState, .grinding)
        var operations = await fake.snapshotOps()
        XCTAssertFalse(operations.contains { if case .write = $0 { true } else { false } })

        await fake.setReadValues([
            .systemState: 0, .servoAngle: 830, .motorRPM: 1200, .feedRPM: 88
        ])
        await fake.simulateNotification(characteristic: .systemState, value: 0)
        try await settle()
        operations = await fake.snapshotOps()
        XCTAssertEqual(sut.phase, .failure("grinder.busy"))
        XCTAssertFalse(operations.contains { if case .write = $0 { true } else { false } })
    }

    func test_physicalGrindingWhileReady_exposesPhysicalActivityWithoutCreatingAppSession() async throws {
        let (sut, fake, _) = try makeSUT()
        try await sut.connect()
        await fake.setReadValues([.servoAngle: 830, .motorRPM: 1200, .feedRPM: 88])
        await sut.send(params)

        try await completeParameterAdjustment(fake)
        await fake.simulateNotification(characteristic: .systemState, value: 1)
        try await settle()

        XCTAssertEqual(sut.phase, .readyToStart(params))
        XCTAssertEqual(sut.systemState, .grinding)
        XCTAssertTrue(sut.isPhysicalSessionActive)
        XCTAssertFalse(sut.isReadyForStart)
    }

    func test_physicalSessionBeforeStart_doesNotCreateRecordOrQuickCapture() async throws {
        let (sut, fake, context) = try makeSUT()
        try await sut.connect()
        await fake.setReadValues([.servoAngle: 830, .motorRPM: 1200, .feedRPM: 88])
        await sut.send(params)
        try await completeParameterAdjustment(fake)
        await fake.simulateNotification(characteristic: .systemState, value: 1)
        try await settle()

        await fake.simulateNotification(characteristic: .systemState, value: 0)
        try await settle()

        XCTAssertTrue(try context.fetch(FetchDescriptor<GrindRecord>()).isEmpty)
        XCTAssertNil(sut.completedRecord)
        XCTAssertEqual(sut.phase, .readyToStart(params))
        XCTAssertFalse(sut.showsQuickCapture)
    }

    func test_startWhenPhysicalSessionAlreadyBusy_showsBusyWithoutStarting() async throws {
        let (sut, fake, _) = try makeSUT()
        try await sut.connect()
        await fake.setReadValues([.servoAngle: 830, .motorRPM: 1200, .feedRPM: 88])
        await sut.send(params)
        try await completeParameterAdjustment(fake)
        await fake.setReadValues([.systemState: 1])
        await fake.simulateNotification(characteristic: .systemState, value: 1)
        try await settle()

        await sut.start()

        XCTAssertEqual(sut.startError, "grinder.busy")
        XCTAssertEqual(sut.phase, .readyToStart(params))
        XCTAssertFalse(sut.isReadyForStart)
        let operations = await fake.snapshotOps()
        XCTAssertFalse(operations.contains(.write(.bootSign, 3)))
    }

    func test_physicalSessionEndingAfterBusyAttempt_allowsManualAppStart() async throws {
        let (sut, fake, _) = try makeSUT()
        try await sut.connect()
        await fake.setReadValues([.servoAngle: 830, .motorRPM: 1200, .feedRPM: 88])
        await sut.send(params)
        try await completeParameterAdjustment(fake)
        await fake.setReadValues([.systemState: 1])
        await fake.simulateNotification(characteristic: .systemState, value: 1)
        try await settle()
        await sut.start()
        XCTAssertEqual(sut.startError, "grinder.busy", "测试前置条件：必须先发现设备忙碌")
        sut.acknowledgeStartFailure()

        await fake.setReadValues([.systemState: 0])
        await fake.simulateNotification(characteristic: .systemState, value: 0)
        try await settle()
        XCTAssertEqual(sut.phase, .readyToStart(params))
        XCTAssertTrue(sut.isReadyForStart)

        await sut.start()
        await fake.simulateNotification(characteristic: .systemState, value: 1)
        try await settle()

        guard case .grinding = sut.phase else {
            return XCTFail("设备空闲后再次手动启动，才允许进入 App 研磨会话")
        }
        let operations = await fake.snapshotOps()
        XCTAssertEqual(operations.filter { $0 == .write(.bootSign, 3) }.count, 1)
    }

    func test_send_whileWriteInProgress_capturesParametersBeforeVerification() async throws {
        let (sut, fake, _) = try makeSUT()
        try await sut.connect()
        await fake.setReadValues([.servoAngle: 830, .motorRPM: 1200, .feedRPM: 88])
        await fake.setWriteDelayNanos(500_000_000)

        let sendTask = Task { await sut.send(params) }
        try await Task.sleep(nanoseconds: 50_000_000)

        XCTAssertEqual(sut.phase, .sending)
        XCTAssertEqual(sut.pushedParameters, params, "进入同步页时必须立即展示本次发送的参数快照")
        sendTask.cancel()
        _ = await sendTask.value
    }

    func test_retryPreparation_resendsSameSnapshotWithoutStarting() async throws {
        let (sut, fake, _) = try makeSUT()
        try await sut.connect()
        await fake.setReadValues([.servoAngle: 830, .motorRPM: 1200, .feedRPM: 88])
        await fake.setReadFailures([.feedRPM])
        await sut.send(params)
        await fake.setReadFailures([])
        let operationCount = await fake.snapshotOps().count

        await sut.retryPreparation()
        try await completeParameterAdjustment(fake)

        XCTAssertEqual(sut.phase, .readyToStart(params))
        let operations = await fake.snapshotOps()
        let retriedWrites = operations.dropFirst(operationCount).compactMap { operation -> FakeTransport.Op? in
            guard case .write = operation else { return nil }
            return operation
        }
        XCTAssertEqual(retriedWrites, [
            .write(.targetAngle, 830), .write(.bootSign, 5),
            .write(.motorRPM, 1200), .write(.feedRPM, 88)
        ], "重试必须发送同一快照，且不得写启动命令")
    }

    func test_cancelPreparation_duringSending_lateAdjustmentDoesNotRecordOrReopenPreparation() async throws {
        let (sut, fake, context) = try makeSUT()
        try await sut.connect()
        await fake.setReadValues([.servoAngle: 830, .motorRPM: 1200, .feedRPM: 88])
        await fake.setWriteDelayNanos(200_000_000)
        let sendTask = Task { await sut.send(params) }
        try await Task.sleep(nanoseconds: 50_000_000)

        sut.cancelPreparation()
        XCTAssertEqual(sut.phase, .idle)
        await sendTask.value
        XCTAssertEqual(sut.phase, .idle, "返回后迟到的同步成功不得恢复准备状态")

        await fake.simulateNotification(characteristic: .systemState, value: 1)
        try await settle()
        XCTAssertEqual(sut.phase, .idle, "迟到的刀盘调整不得改变当前页面状态")
        await fake.simulateNotification(characteristic: .systemState, value: 0)
        try await settle()
        XCTAssertTrue(try context.fetch(FetchDescriptor<GrindRecord>()).isEmpty)
        let operations = await fake.snapshotOps()
        XCTAssertFalse(operations.contains(.write(.bootSign, 3)))
        XCTAssertFalse(operations.contains(.write(.bootSign, 4)))
    }

    func test_cancelPreparation_afterSendFailureClearsSnapshotWithoutTransportWrites() async throws {
        let (sut, fake, _) = try makeSUT()
        try await sut.connect()
        await fake.setReadFailures([.feedRPM])
        await sut.send(params)
        let operationsBeforeCancel = await fake.snapshotOps()

        sut.cancelPreparation()

        XCTAssertEqual(sut.phase, .idle)
        XCTAssertNil(sut.pushedParameters)
        let operationsAfterCancel = await fake.snapshotOps()
        XCTAssertEqual(operationsAfterCancel, operationsBeforeCancel)
    }

    func test_cancelPreparation_clearsReadyStateWithoutTransportWrites() async throws {
        let (sut, fake, _) = try makeSUT()
        try await sut.connect()
        await fake.setReadValues([.servoAngle: 830, .motorRPM: 1200, .feedRPM: 88])
        await sut.send(params)
        try await completeParameterAdjustment(fake)
        let operationsBeforeCancel = await fake.snapshotOps()

        sut.cancelPreparation()

        XCTAssertEqual(sut.phase, .idle, "返回配置列表必须退出本次可启动状态")
        XCTAssertNil(sut.pushedParameters)
        let operationsAfterCancel = await fake.snapshotOps()
        XCTAssertEqual(operationsAfterCancel, operationsBeforeCancel, "取消准备不得写入停止或清除命令")
    }

    func test_send_notInPlace_showsFailure_andStartBlocked() async throws {
        let (sut, fake, _) = try makeSUT()
        try await sut.connect()
        await fake.setReadValues([.servoAngle: 0, .motorRPM: 1200, .feedRPM: 88]) // 最终回读研磨度未到位
        await sut.send(params)
        try await completeParameterAdjustment(fake)
        guard case .failure = sut.phase else { return XCTFail("空闲后最终回读未到位不得进入 ready") }
        await sut.start()
        let ops = await fake.snapshotOps()
        XCTAssertFalse(ops.contains(.write(.bootSign, 3)), "未到位时启动命令不得发送（DECISIONS §4）")
    }

    func test_unknownStateNotification_exposesUnknownAndKeepsSessionActive() async throws {
        let (sut, fake, _) = try makeSUT()
        try await sut.connect()
        await fake.setReadValues([.servoAngle: 830, .motorRPM: 1200, .feedRPM: 88])
        await sut.send(params)
        try await completeParameterAdjustment(fake)
        await sut.start()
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
        try await completeParameterAdjustment(fake)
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
        try await completeParameterAdjustment(fake)
        await fake.setReadValues([.systemState: 2])

        await sut.start()

        XCTAssertEqual(sut.startError, "start.failed")
    }

    func test_acknowledgeStartFailure_clearsStartError() async throws {
        let (sut, fake, _) = try makeSUT()
        try await sut.connect()
        await fake.setReadValues([.servoAngle: 830, .motorRPM: 1200, .feedRPM: 88])
        await sut.send(params)
        try await completeParameterAdjustment(fake)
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
        try await completeParameterAdjustment(fake)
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
        try await completeParameterAdjustment(fake)

        let exported = await diagnostics.export()
        XCTAssertTrue(exported.contains("parametersFailed"))
    }

    func test_startSuccess_exportsCommandDiagnostic() async throws {
        let diagnostics = DiagnosticLog()
        let (sut, fake, _) = try makeSUT(diagnostics: diagnostics)
        try await sut.connect()
        await fake.setReadValues([.servoAngle: 830, .motorRPM: 1200, .feedRPM: 88])
        await sut.send(params)
        try await completeParameterAdjustment(fake)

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
        try await completeParameterAdjustment(fake)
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

    func test_physicalSession_doesNotCreateRecordWithCurrentConfig() async throws {
        let (sut, fake, context) = try makeSUT()
        try await sut.connect()
        await fake.simulateNotification(characteristic: .systemState, value: 1)
        try await settle()
        await fake.simulateNotification(characteristic: .systemState, value: 0)
        try await settle()

        XCTAssertTrue(try context.fetch(FetchDescriptor<GrindRecord>()).isEmpty)
        XCTAssertNil(sut.completedRecord)
    }

    func test_fullFlow_startThenIdle_createsAppSessionRecord_showsQuickCapture() async throws {
        let (sut, fake, context) = try makeSUT()
        try await sut.connect()
        await fake.setReadValues([.servoAngle: 830, .motorRPM: 1200, .feedRPM: 88])
        await sut.send(params)
        try await completeParameterAdjustment(fake)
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

    func test_appSession_recordDoesNotStoreLegacyCountdown() async throws {
        let (sut, fake, context) = try makeSUT()
        try await sut.connect()
        await fake.setReadValues([.servoAngle: 830, .motorRPM: 1200, .feedRPM: 88])
        await sut.send(params)
        try await completeParameterAdjustment(fake)
        await sut.start()
        await fake.simulateNotification(characteristic: .systemState, value: 1)
        try await settle()
        await fake.simulateNotification(characteristic: .systemState, value: 0)
        try await settle()

        let record = try XCTUnwrap(context.fetch(FetchDescriptor<GrindRecord>()).first)
        XCTAssertNil(record.localCountdownSeconds)
    }

    func test_parameterAdjustmentNotificationAfterFinalWrite_waitsForIdleWithoutOpeningSession() async throws {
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

        XCTAssertEqual(sut.phase, .sending)
        XCTAssertFalse(sut.isReadyForStart)
        if case .grinding = sut.phase { XCTFail("刀盘调整不得打开磨豆会话") }

        await fake.simulateNotification(characteristic: .systemState, value: 0)
        try await settle()
        XCTAssertEqual(sut.phase, .readyToStart(params))
    }

    func test_sendFailureDuringParameterAdjustment_staysOnSyncFailureWithoutRecord() async throws {
        let (sut, fake, context) = try makeSUT()
        try await sut.connect()
        await fake.setReadValues([.servoAngle: 830, .motorRPM: 1200, .feedRPM: 88])
        await fake.setReadFailures([.feedRPM])
        await fake.setOnWrite { characteristic, _ in
            guard characteristic == .feedRPM else { return }
            await fake.simulateNotification(characteristic: .systemState, value: 1)
            try? await Task.sleep(nanoseconds: 50_000_000)
        }

        await sut.send(params)
        await fake.simulateNotification(characteristic: .systemState, value: 0)
        try await settle()

        XCTAssertEqual(sut.phase, .failure("push.not.in.place"))
        XCTAssertTrue(try context.fetch(FetchDescriptor<GrindRecord>()).isEmpty)
    }

    func test_startNotificationArrivingDuringWrite_isNotOverwrittenByStarting() async throws {
        let (sut, fake, _) = try makeSUT()
        try await sut.connect()
        await fake.setReadValues([.servoAngle: 830, .motorRPM: 1200, .feedRPM: 88])
        await sut.send(params)
        try await completeParameterAdjustment(fake)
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
        try await completeParameterAdjustment(fake)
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
        await fake.setReadValues([.servoAngle: 830, .motorRPM: 1200, .feedRPM: 88])
        await sut.send(params)
        try await completeParameterAdjustment(fake)
        await sut.start()
        await fake.simulateNotification(characteristic: .systemState, value: 1)
        try await settle()
        await fake.simulateNotification(characteristic: .systemState, value: 0)
        try await settle()

        let record = try XCTUnwrap(context.fetch(FetchDescriptor<GrindRecord>()).first)
        XCTAssertEqual(record.origin, .appSession)
        XCTAssertEqual(sut.completedRecord?.id, record.id)
    }

    func test_manualStop_recordCarriesManualStopFlag() async throws {
        let (sut, fake, context) = try makeSUT()
        try await sut.connect()
        await fake.setReadValues([.servoAngle: 830, .motorRPM: 1200, .feedRPM: 88])
        await sut.send(params)
        try await completeParameterAdjustment(fake)
        await sut.start()
        await fake.simulateNotification(characteristic: .systemState, value: 1)
        try await settle()
        try await sut.stop()
        await fake.simulateNotification(characteristic: .systemState, value: 0)
        try await settle()
        let records = try context.fetch(FetchDescriptor<GrindRecord>())
        XCTAssertEqual(records.first?.manuallyStopped, true, "手动停止也建档，带标记")
    }

    func test_stop_duringPhysicalSession_doesNotWriteStopCommand() async throws {
        let (sut, fake, _) = try makeSUT()
        try await sut.connect()
        await fake.simulateNotification(characteristic: .systemState, value: 1)
        try await settle()

        try await sut.stop()

        let operations = await fake.snapshotOps()
        XCTAssertFalse(operations.contains(.write(.bootSign, 4)))
        XCTAssertTrue(sut.isPhysicalSessionActive)
    }

    func test_physicalSessionCompletion_clearsPhysicalActivity() async throws {
        let (sut, fake, _) = try makeSUT()
        try await sut.connect()
        await fake.simulateNotification(characteristic: .systemState, value: 1)
        try await settle()
        XCTAssertTrue(sut.isPhysicalSessionActive, "测试前置条件：物理运行已经开始")

        await fake.simulateNotification(characteristic: .systemState, value: 0)
        try await settle()

        XCTAssertFalse(sut.isPhysicalSessionActive)
    }

    func test_physicalButtonSession_doesNotCreateRecord() async throws {
        let (sut, fake, context) = try makeSUT()
        try await sut.connect()
        // 不经过 send/start：用户按了机身上的按钮
        await fake.simulateNotification(characteristic: .systemState, value: 1)
        try await settle()
        await fake.simulateNotification(characteristic: .systemState, value: 0)
        try await settle()

        XCTAssertTrue(try context.fetch(FetchDescriptor<GrindRecord>()).isEmpty)
        XCTAssertNil(sut.completedRecord)
        XCTAssertFalse(sut.showsQuickCapture)
    }

    func test_completionWithRecordingDisabledAtStart_doesNotCreateRecord() async throws {
        let suiteName = "GrindSessionCoordinatorTests.Recording.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suiteName)!
        defer { defaults.removePersistentDomain(forName: suiteName) }
        let preferences = GrinderControlPreferenceStore(defaults: defaults)
        preferences.isRecordingEnabled = false
        let (sut, fake, context) = try makeSUT(controlPreferences: preferences)
        try await beginAppGrinding(sut, fake: fake)

        try await finishGrinding(fake)

        XCTAssertTrue(try context.fetch(FetchDescriptor<GrindRecord>()).isEmpty)
    }

    func test_completionWithRecordingDisabledAtStart_doesNotShowQuickCapture() async throws {
        let suiteName = "GrindSessionCoordinatorTests.Recording.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suiteName)!
        defer { defaults.removePersistentDomain(forName: suiteName) }
        let preferences = GrinderControlPreferenceStore(defaults: defaults)
        preferences.isRecordingEnabled = false
        let (sut, fake, _) = try makeSUT(controlPreferences: preferences)
        try await beginAppGrinding(sut, fake: fake)

        try await finishGrinding(fake)

        XCTAssertFalse(sut.showsQuickCapture)
    }

    func test_completionWithRecordingDisabledAtStart_staysOnCompletedPage() async throws {
        let suiteName = "GrindSessionCoordinatorTests.Recording.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suiteName)!
        defer { defaults.removePersistentDomain(forName: suiteName) }
        let preferences = GrinderControlPreferenceStore(defaults: defaults)
        preferences.isRecordingEnabled = false
        let (sut, fake, _) = try makeSUT(controlPreferences: preferences)
        try await beginAppGrinding(sut, fake: fake)

        try await finishGrinding(fake)

        XCTAssertEqual(sut.phase, .completedWithoutRecord)
    }

    func test_dismissingCompletedSessionWithoutRecord_returnsToIdle() async throws {
        let suiteName = "GrindSessionCoordinatorTests.Recording.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suiteName)!
        defer { defaults.removePersistentDomain(forName: suiteName) }
        let preferences = GrinderControlPreferenceStore(defaults: defaults)
        preferences.isRecordingEnabled = false
        let (sut, fake, _) = try makeSUT(controlPreferences: preferences)
        try await beginAppGrinding(sut, fake: fake)
        try await finishGrinding(fake)
        guard case .completedWithoutRecord = sut.phase else {
            return XCTFail("测试前置条件：关闭记录后应停留结束页")
        }

        sut.dismissCompletedSession()

        XCTAssertEqual(sut.phase, .idle)
    }

    func test_disablingRecordingDuringGrinding_doesNotChangeCurrentSessionRecord() async throws {
        let suiteName = "GrindSessionCoordinatorTests.Recording.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suiteName)!
        defer { defaults.removePersistentDomain(forName: suiteName) }
        let preferences = GrinderControlPreferenceStore(defaults: defaults)
        let (sut, fake, context) = try makeSUT(controlPreferences: preferences)
        try await beginAppGrinding(sut, fake: fake)
        preferences.isRecordingEnabled = false

        try await finishGrinding(fake)

        XCTAssertEqual(try context.fetchCount(FetchDescriptor<GrindRecord>()), 1)
    }

    func test_enablingRecordingDuringGrinding_doesNotCreateCurrentSessionRecord() async throws {
        let suiteName = "GrindSessionCoordinatorTests.Recording.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suiteName)!
        defer { defaults.removePersistentDomain(forName: suiteName) }
        let preferences = GrinderControlPreferenceStore(defaults: defaults)
        preferences.isRecordingEnabled = false
        let (sut, fake, context) = try makeSUT(controlPreferences: preferences)
        try await beginAppGrinding(sut, fake: fake)
        preferences.isRecordingEnabled = true

        try await finishGrinding(fake)

        XCTAssertTrue(try context.fetch(FetchDescriptor<GrindRecord>()).isEmpty)
    }

    private func beginAppGrinding(
        _ sut: GrindSessionCoordinator, fake: FakeTransport
    ) async throws {
        try await sut.connect()
        await fake.setReadValues([.servoAngle: 830, .motorRPM: 1200, .feedRPM: 88])
        await sut.send(params)
        try await completeParameterAdjustment(fake)
        await sut.start()
        await fake.simulateNotification(characteristic: .systemState, value: 1)
        try await settle()
        guard case .grinding = sut.phase else {
            XCTFail("测试前置条件：真实 grinding 后应显示研磨中")
            return
        }
    }

    private func finishGrinding(_ fake: FakeTransport) async throws {
        await fake.simulateNotification(characteristic: .systemState, value: 0)
        try await settle()
    }
}

private actor FinalReadGate {
    private var isOpen = false
    private var continuation: CheckedContinuation<Void, Never>?

    func wait() async {
        if isOpen { return }
        await withCheckedContinuation { continuation in
            if isOpen {
                continuation.resume()
            } else {
                self.continuation = continuation
            }
        }
    }

    func open() {
        isOpen = true
        continuation?.resume()
        continuation = nil
    }
}

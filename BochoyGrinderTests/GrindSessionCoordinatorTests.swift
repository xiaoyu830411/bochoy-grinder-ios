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
        diagnostics: DiagnosticLog? = nil,
        now: @escaping @MainActor () -> Date = Date.init,
        sleep: @escaping @MainActor (Duration) async throws -> Void = { try await Task.sleep(for: $0) },
        systemStateSnapshot: (@Sendable () async -> GrinderSystemState?)? = nil
    ) throws -> (GrindSessionCoordinator, FakeTransport, ModelContext) {
        let container = try ModelContainer(
            for: Drink.self, GrindProfile.self, GrindRecord.self,
            configurations: ModelConfiguration(isStoredInMemoryOnly: true)
        )
        let context = ModelContext(container)
        let fake = FakeTransport()
        let coordinator = GrindSessionCoordinator(
            transport: fake, modelContext: context, contextProvider: contextProvider,
            controlPreferences: controlPreferences, diagnostics: diagnostics,
            now: now, sleep: sleep, systemStateSnapshot: systemStateSnapshot
        )
        return (coordinator, fake, context)
    }

    private func settle() async throws {
        try await Task.sleep(nanoseconds: 150_000_000)
    }

    private func sendRequiringAdjustment(
        _ parameters: GrindParameters, to sut: GrindSessionCoordinator, transport: FakeTransport
    ) async {
        await transport.setOneShotReadValues([.servoAngle: 0])
        await sut.send(parameters)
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

    func test_connectDisconnectDuringFinalSnapshot_doesNotReviveConnectedIdle() async throws {
        let snapshotGate = FinalReadGate()
        let (sut, fake, _) = try makeSUT(systemStateSnapshot: {
            await snapshotGate.wait()
            return .idle
        })
        let connectTask = Task { try await sut.connect() }
        await snapshotGate.waitUntilWaiting()
        await fake.reset()
        try await settle()

        await snapshotGate.open()
        try await connectTask.value
        try await settle()

        XCTAssertFalse(sut.isConnected)
        XCTAssertEqual(sut.phase, .failure("grinder.not.connected"))
    }

    func test_enablingAppControlWhileReady_preventsStartWithoutWritingCommand() async throws {
        let suiteName = "GrindSessionCoordinatorTests.Preferences.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suiteName)!
        defer { defaults.removePersistentDomain(forName: suiteName) }
        let preferences = GrinderControlPreferenceStore(defaults: defaults)
        let (sut, fake, _) = try makeSUT(controlPreferences: preferences)
        try await sut.connect()
        await fake.setReadValues([.servoAngle: 830, .motorRPM: 1200, .feedRPM: 88])
        await sendRequiringAdjustment(params, to: sut, transport: fake)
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
        await sendRequiringAdjustment(params, to: sut, transport: fake)
        try await completeParameterAdjustment(fake)
        await fake.reset()
        try await settle()

        await sut.start()

        XCTAssertFalse(sut.isConnected)
        XCTAssertNil(sut.systemState)
        let ops = await fake.snapshotOps()
        XCTAssertFalse(ops.contains(.write(.bootSign, 3)))
    }

    func test_startWhenDisconnected_connectsOnDemandAndWritesAfterFreshIdleCheck() async throws {
        let (sut, firstFake, _) = try makeSUT()
        try await sut.connect()
        await firstFake.setReadValues([.servoAngle: 830, .motorRPM: 1200, .feedRPM: 88])
        await sendRequiringAdjustment(params, to: sut, transport: firstFake)
        try await completeParameterAdjustment(firstFake)
        await firstFake.simulateDisconnect()
        try await settle()
        let secondFake = FakeTransport()
        await secondFake.setReadValues([.systemState: 0])
        sut.onDemandConnection = { try await sut.connect(transport: secondFake) }

        await sut.start()

        let operations = await secondFake.snapshotOps()
        XCTAssertEqual(operations.filter { $0 == .write(.bootSign, 3) }.count, 1)
        XCTAssertEqual(sut.phase, .starting)
    }

    func test_startPreflightDisconnect_reconnectsAndContinuesOriginalOperation() async throws {
        let (sut, firstFake, _) = try makeSUT()
        try await sut.connect()
        await firstFake.setReadValues([.servoAngle: 830, .motorRPM: 1200, .feedRPM: 88])
        await sendRequiringAdjustment(params, to: sut, transport: firstFake)
        try await completeParameterAdjustment(firstFake)
        await firstFake.setOnRead { characteristic in
            guard characteristic == .systemState else { return }
            await firstFake.simulateDisconnect()
            try? await Task.sleep(for: .milliseconds(50))
        }
        let secondFake = FakeTransport()
        await secondFake.setReadValues([.systemState: 0])
        sut.onDemandConnection = { try await sut.connect(transport: secondFake) }

        await sut.start()

        let secondStarts = await secondFake.snapshotOps().filter { $0 == .write(.bootSign, 3) }
        XCTAssertEqual(secondStarts.count, 1)
        let firstStarts = await firstFake.snapshotOps().filter { $0 == .write(.bootSign, 3) }
        XCTAssertTrue(firstStarts.isEmpty)
    }

    func test_startWriteUnknown_reconnectsReadOnlyAndConfirmsPendingAppSession() async throws {
        let (sut, firstFake, _) = try makeSUT()
        try await sut.connect()
        await firstFake.setReadValues([.servoAngle: 830, .motorRPM: 1200, .feedRPM: 88])
        await sendRequiringAdjustment(params, to: sut, transport: firstFake)
        try await completeParameterAdjustment(firstFake)
        await firstFake.setOnWrite { characteristic, value in
            guard characteristic == .bootSign, value == 3 else { return }
            await firstFake.simulateDisconnect()
            try? await Task.sleep(for: .milliseconds(50))
        }
        let secondFake = FakeTransport()
        await secondFake.setReadValues([.systemState: 1])
        sut.onDemandConnection = { try await sut.connect(transport: secondFake) }

        await sut.start()
        try await settle()

        guard case .grinding = sut.phase else {
            return XCTFail("恢复后读到 SYS1 才确认原 pending App 会话：\(sut.phase)")
        }
        let secondWrites = await secondFake.snapshotOps().filter { $0 == .write(.bootSign, 3) }
        XCTAssertTrue(secondWrites.isEmpty)
    }

    func test_startWriteSucceededThenStreamEnds_directIdleRecoversReadOnlyWithoutSession() async throws {
        let (sut, firstFake, context) = try makeSUT()
        try await sut.connect()
        await firstFake.setReadValues([.servoAngle: 830, .motorRPM: 1200, .feedRPM: 88])
        await sendRequiringAdjustment(params, to: sut, transport: firstFake)
        try await completeParameterAdjustment(firstFake)
        // 写入成功返回但设备随即消失：启动结果未知，必须只读恢复，绝不重发启动。
        await firstFake.setOnWrite { characteristic, value in
            guard characteristic == .bootSign, value == 3 else { return }
            await firstFake.reset()
        }
        let secondFake = FakeTransport()
        await secondFake.setReadValues([.systemState: 0])
        sut.onDemandConnection = { try await sut.connect(transport: secondFake) }

        await sut.start()
        try await settle()

        XCTAssertEqual(sut.phase, .readyToStart(params))
        XCTAssertEqual(sut.startError, "start.unconfirmed")
        XCTAssertTrue(try context.fetch(FetchDescriptor<GrindRecord>()).isEmpty)
        let secondWrites = await secondFake.snapshotOps().filter { if case .write = $0 { true } else { false } }
        XCTAssertTrue(secondWrites.isEmpty)
    }

    func test_startWriteUnknown_directIdleDoesNotCreateOrClaimSession() async throws {
        let (sut, firstFake, context) = try makeSUT()
        try await sut.connect()
        await firstFake.setReadValues([.servoAngle: 830, .motorRPM: 1200, .feedRPM: 88])
        await sendRequiringAdjustment(params, to: sut, transport: firstFake)
        try await completeParameterAdjustment(firstFake)
        await firstFake.setOnWrite { characteristic, value in
            guard characteristic == .bootSign, value == 3 else { return }
            await firstFake.simulateDisconnect()
            try? await Task.sleep(for: .milliseconds(50))
        }
        let secondFake = FakeTransport()
        await secondFake.setReadValues([.systemState: 0])
        sut.onDemandConnection = { try await sut.connect(transport: secondFake) }

        await sut.start()
        try await settle()
        await secondFake.simulateNotification(characteristic: .systemState, value: 1)
        try await settle()
        await secondFake.simulateNotification(characteristic: .systemState, value: 0)
        try await settle()

        XCTAssertEqual(sut.phase, .readyToStart(params))
        XCTAssertEqual(sut.startError, "start.unconfirmed")
        XCTAssertTrue(try context.fetch(FetchDescriptor<GrindRecord>()).isEmpty)
        let secondWrites = await secondFake.snapshotOps().filter { $0 == .write(.bootSign, 3) }
        XCTAssertTrue(secondWrites.isEmpty)
    }

    func test_disconnectDuringPreparation_keepsCapturedSnapshotForManualResync() async throws {
        let (sut, fake, _) = try makeSUT()
        try await sut.connect()
        await fake.setReadValues([.servoAngle: 830, .motorRPM: 1200, .feedRPM: 88])
        await sendRequiringAdjustment(params, to: sut, transport: fake)
        try await completeParameterAdjustment(fake)

        await fake.reset()
        try await settle()

        XCTAssertEqual(sut.pushedParameters, params)
    }

    func test_oldTransportDisconnectAfterReplacement_doesNotDisconnectNewGeneration() async throws {
        let (sut, firstFake, _) = try makeSUT()
        try await sut.connect()
        let secondFake = FakeTransport()
        await secondFake.setReadValues([.systemState: 0])
        try await sut.connect(transport: secondFake)

        await firstFake.simulateDisconnect()
        try await settle()

        XCTAssertTrue(sut.isConnected)
        XCTAssertEqual(sut.systemState, .idle)
    }

    func test_oldConnectSnapshotAfterReplacement_doesNotOverwriteNewGenerationState() async throws {
        let snapshotGate = FinalReadGate()
        let (sut, _, _) = try makeSUT(systemStateSnapshot: {
            await snapshotGate.wait()
            return .grinding
        })
        let firstConnect = Task { try await sut.connect() }
        await snapshotGate.waitUntilWaiting()
        let secondFake = FakeTransport()
        await secondFake.setReadValues([.systemState: 0])
        try await sut.connect(transport: secondFake)

        await snapshotGate.open()
        try await firstConnect.value
        try await settle()

        XCTAssertTrue(sut.isConnected)
        XCTAssertEqual(sut.systemState, .idle)
    }

    func test_oldStartCommandReturnAfterReplacement_doesNotFailNewReadyOperation() async throws {
        let writeGate = FinalReadGate()
        let (sut, firstFake, _) = try makeSUT()
        try await sut.connect()
        await firstFake.setReadValues([.systemState: 0, .servoAngle: 830, .motorRPM: 1200, .feedRPM: 88])
        await sendRequiringAdjustment(params, to: sut, transport: firstFake)
        try await completeParameterAdjustment(firstFake)
        await firstFake.setOnWrite { characteristic, value in
            guard characteristic == .bootSign, value == 3 else { return }
            await firstFake.simulateDisconnect()
            await writeGate.wait()
        }
        let startTask = Task { await sut.start() }
        await writeGate.waitUntilWaiting()
        let secondFake = FakeTransport()
        await secondFake.setReadValues([
            .systemState: 0, .servoAngle: 830, .motorRPM: 1200, .feedRPM: 88
        ])
        try await sut.connect(transport: secondFake)
        await sut.send(params)
        XCTAssertEqual(sut.phase, .readyToStart(params))

        await writeGate.open()
        await startTask.value
        try await settle()

        XCTAssertEqual(sut.phase, .readyToStart(params))
        XCTAssertNil(sut.startError)
        let secondOperations = await secondFake.snapshotOps()
        XCTAssertFalse(secondOperations.contains(.write(.bootSign, 3)))
    }

    func test_oldParameterCommandReturnAfterReplacement_doesNotPollNewGeneration() async throws {
        let writeGate = FinalReadGate()
        let (sut, firstFake, _) = try makeSUT()
        try await sut.connect()
        await firstFake.setReadValues([.systemState: 0, .servoAngle: 0, .motorRPM: 1200, .feedRPM: 88])
        await firstFake.setOnWrite { characteristic, _ in
            guard characteristic == .targetAngle else { return }
            await writeGate.wait()
        }
        let sendTask = Task { await sut.send(params) }
        await writeGate.waitUntilWaiting()
        let secondFake = FakeTransport()
        await secondFake.setReadValues([.systemState: 0, .servoAngle: 830, .motorRPM: 1200, .feedRPM: 88])
        try await sut.connect(transport: secondFake)
        let operationCount = await secondFake.snapshotOps().count

        await writeGate.open()
        await sendTask.value
        try await Task.sleep(for: .milliseconds(400))

        let operations = await secondFake.snapshotOps()
        XCTAssertEqual(operations.count, operationCount)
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
        await fake.setOneShotReadValues([.servoAngle: 0])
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
        await sendRequiringAdjustment(params, to: sut, transport: fake)
        guard case .failure = sut.phase else { return XCTFail("未连接必须失败") }
        let ops = await fake.snapshotOps()
        XCTAssertTrue(ops.isEmpty)
    }

    func test_sendPreflightDisconnect_reconnectsAndContinuesOriginalOperation() async throws {
        let (sut, firstFake, _) = try makeSUT()
        try await sut.connect()
        await firstFake.setOnRead { characteristic in
            guard characteristic == .systemState else { return }
            await firstFake.simulateDisconnect()
            try? await Task.sleep(for: .milliseconds(50))
        }
        let secondFake = FakeTransport()
        await secondFake.setReadValues([
            .systemState: 0, .servoAngle: 830, .motorRPM: 1200, .feedRPM: 88
        ])
        sut.onDemandConnection = { try await sut.connect(transport: secondFake) }

        await sut.send(params)

        XCTAssertEqual(sut.phase, .readyToStart(params))
        let firstWrites = await firstFake.snapshotOps().filter { if case .write = $0 { true } else { false } }
        XCTAssertTrue(firstWrites.isEmpty)
        let secondOperations = await secondFake.snapshotOps()
        XCTAssertTrue(secondOperations.contains(.read(.servoAngle)))
    }

    func test_send_servoAngleWithinTolerance_becomesReadyWithoutWriting() async throws {
        let (sut, fake, _) = try makeSUT()
        try await sut.connect()
        await fake.setReadValues([.servoAngle: 831, .motorRPM: 1200, .feedRPM: 88])

        await sut.send(params)

        XCTAssertEqual(sut.phase, .readyToStart(params), "舵机 ±1 量化抖动应直接就绪，不再要求重新同步")
        let writes = await fake.snapshotOps().filter { if case .write = $0 { true } else { false } }
        XCTAssertTrue(writes.isEmpty, "±1 到位不得写任何参数")
    }

    func test_sendWriteUnknown_servoAngleWithinTolerance_recoversReadyWithoutReplay() async throws {
        let (sut, firstFake, _) = try makeSUT()
        try await sut.connect()
        await firstFake.setOnWrite { characteristic, _ in
            guard characteristic == .targetAngle else { return }
            await firstFake.simulateDisconnect()
            try? await Task.sleep(for: .milliseconds(50))
        }
        let secondFake = FakeTransport()
        await secondFake.setReadValues([
            .systemState: 0, .servoAngle: 831, .motorRPM: 1200, .feedRPM: 88
        ])
        sut.onDemandConnection = { try await sut.connect(transport: secondFake) }

        await sut.send(params)
        try await settle()

        XCTAssertEqual(sut.phase, .readyToStart(params), "只读恢复同样按 ±1 判定到位")
        let secondWrites = await secondFake.snapshotOps().filter { if case .write = $0 { true } else { false } }
        XCTAssertTrue(secondWrites.isEmpty, "恢复全程不得重放任何写")
    }

    func test_sendWriteUnknown_reconnectsReadOnlyAndNeverReplaysWrite() async throws {
        let (sut, firstFake, _) = try makeSUT()
        try await sut.connect()
        await firstFake.setOnWrite { characteristic, _ in
            guard characteristic == .targetAngle else { return }
            await firstFake.simulateDisconnect()
            try? await Task.sleep(for: .milliseconds(50))
        }
        let secondFake = FakeTransport()
        await secondFake.setReadValues([
            .systemState: 0, .servoAngle: 830, .motorRPM: 1200, .feedRPM: 88
        ])
        sut.onDemandConnection = { try await sut.connect(transport: secondFake) }

        await sut.send(params)
        try await settle()

        XCTAssertEqual(sut.phase, .readyToStart(params))
        let secondWrites = await secondFake.snapshotOps().filter { if case .write = $0 { true } else { false } }
        XCTAssertTrue(secondWrites.isEmpty)
        let firstStartWrites = await firstFake.snapshotOps().filter { $0 == .write(.targetAngle, 830) }
        XCTAssertEqual(firstStartWrites.count, 1)
    }

    func test_sendWriteUnknown_whenReconnectChecksFailThreeTimes_usesBoundedSchedule() async throws {
        var sleeps: [Duration] = []
        let (sut, firstFake, _) = try makeSUT(sleep: { sleeps.append($0) })
        try await sut.connect()
        await firstFake.setOnWrite { characteristic, _ in
            guard characteristic == .targetAngle else { return }
            await firstFake.simulateDisconnect()
            try? await Task.sleep(for: .milliseconds(50))
        }
        var connectionAttempts = 0
        sut.onDemandConnection = {
            connectionAttempts += 1
            throw TransportError.disconnected
        }

        await sut.send(params)
        try await settle()

        XCTAssertEqual(connectionAttempts, 3)
        XCTAssertEqual(sleeps, [.seconds(1), .seconds(2)])
        XCTAssertEqual(sut.phase, .failure("push.unconfirmed"))
    }

    func test_recheckAfterUnknownWriteConfirmationFailure_isReadOnlyAndDoesNotResync() async throws {
        let (sut, firstFake, _) = try makeSUT(sleep: { _ in })
        try await sut.connect()
        await firstFake.setOnWrite { characteristic, _ in
            guard characteristic == .targetAngle else { return }
            await firstFake.simulateDisconnect()
            try? await Task.sleep(for: .milliseconds(50))
        }
        sut.onDemandConnection = { throw TransportError.disconnected }
        await sut.send(params)
        try await settle()
        XCTAssertEqual(sut.phase, .failure("push.unconfirmed"))
        let secondFake = FakeTransport()
        await secondFake.setReadValues([
            .systemState: 0, .servoAngle: 830, .motorRPM: 1200, .feedRPM: 88
        ])
        sut.onDemandConnection = { try await sut.connect(transport: secondFake) }

        await sut.recheckParameters()

        XCTAssertEqual(sut.phase, .readyToStart(params))
        let secondOperations = await secondFake.snapshotOps()
        XCTAssertFalse(secondOperations.contains { if case .write = $0 { true } else { false } })
    }

    func test_sendWriteUnknown_connectionAndReadFailuresShareThreeCheckBudget() async throws {
        var sleeps: [Duration] = []
        let (sut, firstFake, _) = try makeSUT(sleep: { sleeps.append($0) })
        try await sut.connect()
        await firstFake.setOnWrite { characteristic, _ in
            guard characteristic == .targetAngle else { return }
            await firstFake.simulateDisconnect()
            try? await Task.sleep(for: .milliseconds(50))
        }
        let secondFake = FakeTransport()
        await secondFake.setReadValues([.systemState: 0, .servoAngle: 830, .motorRPM: 1200, .feedRPM: 88])
        await secondFake.setReadFailures([.servoAngle])
        var connectionAttempts = 0
        sut.onDemandConnection = {
            connectionAttempts += 1
            if connectionAttempts < 3 { throw TransportError.disconnected }
            try await sut.connect(transport: secondFake)
        }

        await sut.send(params)
        try await settle()

        XCTAssertEqual(connectionAttempts, 3)
        XCTAssertEqual(sleeps, [.seconds(1), .seconds(2)])
        XCTAssertEqual(sut.phase, .failure("push.unconfirmed"))
    }

    func test_send_whileGrinding_doesNotWriteParametersOrLeaveSession() async throws {
        let (sut, fake, _) = try makeSUT()
        try await sut.connect()
        await fake.setReadValues([.servoAngle: 830, .motorRPM: 1200, .feedRPM: 88])
        await sendRequiringAdjustment(params, to: sut, transport: fake)
        try await completeParameterAdjustment(fake)
        await sut.start()
        await fake.simulateNotification(characteristic: .systemState, value: 1)
        try await settle()
        let operationsBeforeSend = await fake.snapshotOps()

        await sendRequiringAdjustment(params, to: sut, transport: fake)

        guard case .grinding = sut.phase else { return XCTFail("研磨中发送不得退出真实会话") }
        let operationsAfterSend = await fake.snapshotOps()
        XCTAssertEqual(operationsAfterSend, operationsBeforeSend, "研磨中不得再次写入参数")
    }

    func test_send_whenParametersAlreadyInPlace_goesReadyWithoutWaitingForAdjustment() async throws {
        let (sut, fake, _) = try makeSUT()
        try await sut.connect()
        await fake.setReadValues([
            .systemState: 0, .servoAngle: 830, .motorRPM: 1200, .feedRPM: 88
        ])

        await sut.send(params)

        XCTAssertEqual(sut.phase, .readyToStart(params))
        XCTAssertFalse(sut.isParameterAdjusting)
        let operations = await fake.snapshotOps()
        XCTAssertFalse(operations.contains(.write(.bootSign, 5)))
        XCTAssertFalse(operations.contains(.write(.bootSign, 3)), "同步参数不得自动启动磨豆机")
    }

    func test_sendAlreadyInPlace_staleUnknownCache_usesFreshIdleRead() async throws {
        let (sut, fake, _) = try makeSUT()
        try await sut.connect()
        await fake.simulateNotification(characteristic: .systemState, value: 2)
        try await settle()
        await fake.setReadValues([
            .systemState: 0, .servoAngle: 830, .motorRPM: 1200, .feedRPM: 88
        ])

        await sut.send(params)

        XCTAssertEqual(sut.systemState, .idle)
        XCTAssertEqual(sut.phase, .readyToStart(params))
    }

    func test_sendAlreadyInPlace_newerGrindingNotification_isNotOverwrittenByEarlierIdleRead() async throws {
        let (sut, fake, _) = try makeSUT()
        try await sut.connect()
        await fake.setReadValues([
            .systemState: 0, .servoAngle: 830, .motorRPM: 1200, .feedRPM: 88
        ])
        await sendRequiringAdjustment(params, to: sut, transport: fake)
        await fake.simulateNotification(characteristic: .systemState, value: 1)
        try await settle()
        sut.cancelPreparation()
        try await settle()
        await fake.setOnRead { characteristic in
            guard characteristic == .feedRPM else { return }
            await fake.simulateNotification(characteristic: .systemState, value: 1)
            try? await Task.sleep(nanoseconds: 50_000_000)
        }

        await sut.send(params)

        XCTAssertEqual(sut.systemState, .grinding)
        XCTAssertEqual(sut.phase, .failure("grinder.busy"))
    }

    func test_finalVerification_whenFirstReadbackIsStale_retriesAfter300msWithoutRewriting() async throws {
        var sleeps: [Duration] = []
        let (sut, fake, _) = try makeSUT(sleep: { duration in
            sleeps.append(duration)
        })
        try await sut.connect()
        await fake.setReadValues([
            .systemState: 0, .servoAngle: 830, .motorRPM: 1200, .feedRPM: 88
        ])
        await sendRequiringAdjustment(params, to: sut, transport: fake)
        await fake.setOneShotReadValues([.servoAngle: 0])

        try await completeParameterAdjustment(fake)

        XCTAssertEqual(sut.phase, .readyToStart(params))
        XCTAssertEqual(sleeps, [.milliseconds(300)])
        let operations = await fake.snapshotOps()
        XCTAssertEqual(operations.filter { $0 == .write(.targetAngle, 830) }.count, 1)
    }

    func test_finalVerification_persistentMismatch_stopsAfterElevenRounds() async throws {
        var sleeps: [Duration] = []
        let (sut, fake, _) = try makeSUT(sleep: { duration in
            sleeps.append(duration)
        })
        try await sut.connect()
        await fake.setReadValues([
            .systemState: 0, .servoAngle: 0, .motorRPM: 1200, .feedRPM: 88
        ])
        await sendRequiringAdjustment(params, to: sut, transport: fake)
        let operationCount = await fake.snapshotOps().count

        try await completeParameterAdjustment(fake)

        XCTAssertEqual(sut.phase, .failure("push.not.in.place"))
        XCTAssertEqual(sleeps, Array(repeating: .milliseconds(300), count: 10))
        let verificationOperations = await fake.snapshotOps().dropFirst(operationCount)
        XCTAssertEqual(verificationOperations.filter { $0 == .read(.servoAngle) }.count, 11)
    }

    func test_finalVerification_delayedSleeps_stopAtThreeSecondWindowBeforeRoundCap() async throws {
        var currentTime = Date(timeIntervalSince1970: 1_000)
        var sleeps: [Duration] = []
        let (sut, fake, _) = try makeSUT(now: { currentTime }, sleep: { duration in
            sleeps.append(duration)
            currentTime = currentTime.addingTimeInterval(1)
        })
        try await sut.connect()
        await fake.setReadValues([
            .systemState: 0, .servoAngle: 0, .motorRPM: 1200, .feedRPM: 88
        ])
        await sendRequiringAdjustment(params, to: sut, transport: fake)
        let operationCount = await fake.snapshotOps().count

        try await completeParameterAdjustment(fake)

        XCTAssertEqual(sut.phase, .failure("push.not.in.place"))
        XCTAssertEqual(sleeps, Array(repeating: .milliseconds(300), count: 3))
        let verificationOperations = await fake.snapshotOps().dropFirst(operationCount)
        XCTAssertEqual(verificationOperations.filter { $0 == .read(.servoAngle) }.count, 4)
    }

    func test_finalVerification_activeReadBusy_abortsWithoutRetry() async throws {
        var sleeps: [Duration] = []
        // 最终校验的主动状态读取直接得到 grinding：中止且不重试。
        let (sut, fake, _) = try makeSUT(sleep: { duration in
            sleeps.append(duration)
        }, systemStateSnapshot: { .grinding })
        try await sut.connect()
        await fake.setReadValues([.systemState: 0, .servoAngle: 830, .motorRPM: 1200, .feedRPM: 88])
        await sendRequiringAdjustment(params, to: sut, transport: fake)
        try await completeParameterAdjustment(fake)

        XCTAssertEqual(sut.phase, .failure("grinder.busy"))
        XCTAssertEqual(sut.systemState, .grinding)
        XCTAssertTrue(sleeps.isEmpty)
    }

    func test_finalVerification_activeReadUnknown_abortsWithoutRetry() async throws {
        var sleeps: [Duration] = []
        // 最终校验的主动状态读取直接得到未知值：中止且不重试、不按空闲处理。
        let (sut, fake, _) = try makeSUT(sleep: { duration in
            sleeps.append(duration)
        }, systemStateSnapshot: { .unknown(2) })
        try await sut.connect()
        await fake.setReadValues([.systemState: 0, .servoAngle: 830, .motorRPM: 1200, .feedRPM: 88])
        await sendRequiringAdjustment(params, to: sut, transport: fake)
        try await completeParameterAdjustment(fake)

        XCTAssertEqual(sut.phase, .failure("ready.statePending"))
        XCTAssertEqual(sut.systemState, .unknown(2))
        XCTAssertTrue(sleeps.isEmpty)
    }

    func test_connect_thenSend_successMovesToReadyToStart() async throws {
        let (sut, fake, _) = try makeSUT()
        try await sut.connect()
        await fake.setReadValues([.servoAngle: 830, .motorRPM: 1200, .feedRPM: 88])
        await sendRequiringAdjustment(params, to: sut, transport: fake)
        try await completeParameterAdjustment(fake)
        XCTAssertEqual(sut.phase, .readyToStart(params))
    }

    func test_verifiedParameters_becomesTrueOnlyAfterReadbackSucceeds() async throws {
        let (sut, fake, _) = try makeSUT()
        try await sut.connect()
        await fake.setReadValues([.servoAngle: 830, .motorRPM: 1200, .feedRPM: 88])
        await fake.setWriteDelayNanos(200_000_000)

        let sendTask = Task { await sendRequiringAdjustment(params, to: sut, transport: fake) }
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
        await sendRequiringAdjustment(params, to: sut, transport: fake)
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

        let sendTask = Task { await sendRequiringAdjustment(params, to: sut, transport: fake) }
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

        await sendRequiringAdjustment(params, to: sut, transport: fake)
        await fake.setReadValues([
            .systemState: 0, .servoAngle: 830, .motorRPM: 1200, .feedRPM: 88
        ])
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
        let (sut, fake, _) = try makeSUT(sleep: { _ in })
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
        await sendRequiringAdjustment(params, to: sut, transport: fake)
        await fake.setReadValues([
            .systemState: 0, .servoAngle: 830, .motorRPM: 0, .feedRPM: 88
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
        await sendRequiringAdjustment(params, to: sut, transport: fake)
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
        let (sut, fake, _) = try makeSUT(sleep: { _ in })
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

        await sendRequiringAdjustment(params, to: sut, transport: fake)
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
        await sendRequiringAdjustment(params, to: sut, transport: fake)
        await fake.setReadValues([
            .systemState: 2, .servoAngle: 830, .motorRPM: 1200, .feedRPM: 88
        ])

        try await Task.sleep(nanoseconds: 450_000_000)

        XCTAssertEqual(sut.phase, .failure("ready.statePending"))
        XCTAssertFalse(sut.isReadyForStart)
        let operations = await fake.snapshotOps()
        XCTAssertFalse(operations.contains(.write(.bootSign, 4)))
    }

    func test_bootSign5Adjustment_singleTransientStateReadFailure_keepsWaitingAndRecovers() async throws {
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
        await sendRequiringAdjustment(params, to: sut, transport: fake)
        await fake.setOneShotReadFailures([.systemState])

        try await Task.sleep(nanoseconds: 450_000_000)
        XCTAssertEqual(sut.phase, .sending, "首次瞬时读取失败必须保留调磨等待")
        XCTAssertTrue(sut.isParameterAdjusting)

        await fake.setReadValues([
            .systemState: 0, .servoAngle: 830, .motorRPM: 1200, .feedRPM: 88
        ])
        try await Task.sleep(nanoseconds: 700_000_000)
        XCTAssertEqual(sut.phase, .readyToStart(params))
    }

    func test_bootSign5Adjustment_successfulStateReadBetweenFailures_resetsConsecutiveCount() async throws {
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
        await sendRequiringAdjustment(params, to: sut, transport: fake)
        await fake.setOneShotReadFailures([.systemState])
        try await Task.sleep(nanoseconds: 700_000_000) // 失败一次后，下一次成功读取

        await fake.setOneShotReadFailures([.systemState])
        try await Task.sleep(nanoseconds: 350_000_000)
        await fake.setOneShotReadFailures([.systemState])
        try await Task.sleep(nanoseconds: 350_000_000) // 成功后的连续两次失败，不得累计成三次

        await fake.setReadValues([
            .systemState: 0, .servoAngle: 830, .motorRPM: 1200, .feedRPM: 88
        ])
        try await Task.sleep(nanoseconds: 400_000_000)
        XCTAssertEqual(sut.phase, .readyToStart(params))
    }

    func test_bootSign5Adjustment_threeConsecutiveStateReadFailures_failInsteadOfWaitingForever() async throws {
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
        await sendRequiringAdjustment(params, to: sut, transport: fake)
        await fake.setReadFailures([.systemState])

        try await Task.sleep(nanoseconds: 450_000_000)
        XCTAssertEqual(sut.phase, .sending, "连续第 1、2 次读取失败仍须保持调磨上下文")
        XCTAssertTrue(sut.isParameterAdjusting)

        try await Task.sleep(nanoseconds: 700_000_000)
        XCTAssertEqual(sut.phase, .failure("push.unconfirmed"), "连续第 3 次读取失败属于结果未确认")
        XCTAssertFalse(sut.isReadyForStart)
    }

    func test_bootSign5Adjustment_lateThirdPollErrorAfterIdle_doesNotOverrideFinalVerification() async throws {
        let (sut, fake, _) = try makeSUT()
        let readCounter = PollingReadCounter()
        let thirdReadGate = FinalReadGate()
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
        await sendRequiringAdjustment(params, to: sut, transport: fake)
        await fake.setOnRead { characteristic in
            guard characteristic == .systemState else { return }
            let count = await readCounter.next()
            if count <= 2 { await fake.setOneShotReadFailures([.systemState]) }
            if count == 3 {
                await thirdReadGate.wait()
                await fake.setOneShotReadFailures([.systemState])
            }
        }
        await thirdReadGate.waitUntilWaiting()
        await fake.setReadValues([
            .systemState: 0, .servoAngle: 830, .motorRPM: 1200, .feedRPM: 88
        ])
        await fake.simulateNotification(characteristic: .systemState, value: 0)
        try await settle()

        await thirdReadGate.open()
        try await settle()

        XCTAssertEqual(sut.phase, .readyToStart(params))
    }

    func test_bootSign5Adjustment_undecodableStateRead_failsOnFirstAttempt() async throws {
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
        await sendRequiringAdjustment(params, to: sut, transport: fake)
        await fake.setReadDataOverrides([.systemState: Data([0x00])])

        try await Task.sleep(nanoseconds: 450_000_000)

        XCTAssertEqual(sut.phase, .failure("push.unconfirmed"))
        XCTAssertFalse(sut.isParameterAdjusting)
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
        await sendRequiringAdjustment(params, to: sut, transport: fake)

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
        await sendRequiringAdjustment(params, to: sut, transport: fake)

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
        await sendRequiringAdjustment(params, to: sut, transport: fake)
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

    func test_finalVerification_newerGrindingNotification_failsInsteadOfStayingSending() async throws {
        let (sut, fake, _) = try makeSUT()
        try await sut.connect()
        await fake.simulateNotification(characteristic: .systemState, value: 1)
        try await settle()
        await fake.setReadValues([
            .systemState: 0, .servoAngle: 830, .motorRPM: 1200, .feedRPM: 88
        ])
        await sendRequiringAdjustment(params, to: sut, transport: fake)
        await fake.setOnRead { characteristic in
            guard characteristic == .feedRPM else { return }
            await fake.simulateNotification(characteristic: .systemState, value: 1)
            try? await Task.sleep(nanoseconds: 50_000_000)
        }

        try await completeParameterAdjustment(fake)

        XCTAssertEqual(sut.systemState, .grinding)
        XCTAssertEqual(sut.phase, .failure("grinder.busy"))
    }

    func test_cancelDuringFinalParameterReadback_lateSuccessDoesNotReopenPreparation() async throws {
        let (sut, fake, _) = try makeSUT()
        try await sut.connect()
        await fake.setReadValues([
            .systemState: 0, .servoAngle: 830, .motorRPM: 1200, .feedRPM: 88
        ])
        await sendRequiringAdjustment(params, to: sut, transport: fake)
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

    func test_disconnectDuringFinalParameterReadback_lateMatchingResultDoesNotBecomeReady() async throws {
        let (sut, fake, _) = try makeSUT(sleep: { _ in })
        let finalReadGate = FinalReadGate()
        try await sut.connect()
        await fake.setReadValues([
            .systemState: 0, .servoAngle: 830, .motorRPM: 1200, .feedRPM: 88
        ])
        await sendRequiringAdjustment(params, to: sut, transport: fake)
        await fake.setOnRead { characteristic in
            if characteristic == .feedRPM { await finalReadGate.wait() }
        }
        await fake.simulateNotification(characteristic: .systemState, value: 1)
        await fake.simulateNotification(characteristic: .systemState, value: 0)
        await finalReadGate.waitUntilWaiting()

        await fake.reset()
        try await settle()
        await fake.setReadValues([
            .systemState: 0, .servoAngle: 830, .motorRPM: 1200, .feedRPM: 88
        ])
        await finalReadGate.open()
        try await settle()

        XCTAssertFalse(sut.isConnected)
        XCTAssertEqual(sut.phase, .failure("push.unconfirmed"))
        XCTAssertFalse(sut.isReadyForStart)
    }

    func test_cancelDuringSendFailureSnapshot_lateFailureDoesNotReopenPreparation() async throws {
        let snapshotGate = FinalReadGate()
        await snapshotGate.open()
        let (sut, fake, _) = try makeSUT(systemStateSnapshot: {
            await snapshotGate.wait()
            return GrinderSystemState.unknown(2)
        })
        try await sut.connect()
        await fake.setReadValues([.systemState: 2])
        await snapshotGate.close()
        let sendTask = Task { await sendRequiringAdjustment(params, to: sut, transport: fake) }
        await snapshotGate.waitUntilWaiting()

        sut.cancelPreparation()
        await snapshotGate.open()
        await sendTask.value

        XCTAssertEqual(sut.phase, .idle)
        XCTAssertNil(sut.pushedParameters)
    }

    func test_retryDuringPreviousFinalReadback_lateSuccessDoesNotReadyNewAttempt() async throws {
        let (sut, fake, _) = try makeSUT()
        let finalReadGate = FinalReadGate()
        try await sut.connect()
        await fake.setReadValues([
            .systemState: 0, .servoAngle: 830, .motorRPM: 1200, .feedRPM: 88
        ])
        await sendRequiringAdjustment(params, to: sut, transport: fake)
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
        await fake.setOneShotReadValues([.servoAngle: 0])
        await fake.setOnRead(nil)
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

        let sendTask = Task { await sendRequiringAdjustment(params, to: sut, transport: fake) }
        try await Task.sleep(nanoseconds: 250_000_000)
        await fake.simulateNotification(characteristic: .systemState, value: 1)
        try await Task.sleep(nanoseconds: 20_000_000)
        let isAdjustingDuringReadback = sut.isParameterAdjusting
        await fake.simulateNotification(characteristic: .systemState, value: 0)
        await sendTask.value
        try await settle()

        XCTAssertTrue(isAdjustingDuringReadback, "本次 BOOT=5 调整在回读完成前也必须显示调整中，不能显示磨豆机忙碌")
    }

    func test_parameterAdjustmentDisconnect_reconnectsReadOnlyAndCompletesFinalVerification() async throws {
        let (sut, firstFake, _) = try makeSUT()
        try await sut.connect()
        await firstFake.setReadValues([
            .systemState: 0, .servoAngle: 830, .motorRPM: 1200, .feedRPM: 88
        ])
        await sendRequiringAdjustment(params, to: sut, transport: firstFake)
        let secondFake = FakeTransport()
        await secondFake.setReadValues([
            .systemState: 0, .servoAngle: 830, .motorRPM: 1200, .feedRPM: 88
        ])
        sut.onDemandConnection = { try await sut.connect(transport: secondFake) }

        await firstFake.simulateDisconnect()
        try await Task.sleep(for: .milliseconds(700))

        XCTAssertEqual(sut.phase, .readyToStart(params))
        let secondOperations = await secondFake.snapshotOps()
        XCTAssertFalse(secondOperations.contains { if case .write = $0 { true } else { false } })
    }

    func test_bootSign5Adjustment_idleDoesNotCreatePhysicalRecord() async throws {
        let (sut, fake, context) = try makeSUT()
        try await sut.connect()
        await fake.setReadValues([.servoAngle: 830, .motorRPM: 1200, .feedRPM: 88])
        await fake.setWriteDelayNanos(50_000_000)

        let sendTask = Task { await sendRequiringAdjustment(params, to: sut, transport: fake) }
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

        await sendRequiringAdjustment(params, to: sut, transport: fake)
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

        let sendTask = Task { await sendRequiringAdjustment(params, to: sut, transport: fake) }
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
        await sendRequiringAdjustment(params, to: sut, transport: fake)
        try await settle()
        XCTAssertEqual(sut.phase, .readyToStart(params))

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
        await sendRequiringAdjustment(params, to: sut, transport: fake)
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

        await sendRequiringAdjustment(params, to: sut, transport: fake)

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
        await sendRequiringAdjustment(params, to: sut, transport: fake)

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
        await sendRequiringAdjustment(params, to: sut, transport: fake)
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
        await sendRequiringAdjustment(params, to: sut, transport: fake)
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

    func test_startPrecheckBusy_whenPhysicalNotificationArrives_doesNotClaimPhysicalSession() async throws {
        let (sut, fake, context) = try makeSUT()
        try await sut.connect()
        await fake.setReadValues([.servoAngle: 830, .motorRPM: 1200, .feedRPM: 88])
        await sendRequiringAdjustment(params, to: sut, transport: fake)
        try await completeParameterAdjustment(fake)
        await fake.setReadValues([.systemState: 1])
        await fake.setOnRead { characteristic in
            guard characteristic == .systemState else { return }
            await fake.simulateNotification(characteristic: .systemState, value: 1)
            try? await Task.sleep(for: .milliseconds(50))
        }

        await sut.start()
        await fake.simulateNotification(characteristic: .systemState, value: 0)
        try await settle()

        XCTAssertEqual(sut.startError, "grinder.busy")
        XCTAssertTrue(try context.fetch(FetchDescriptor<GrindRecord>()).isEmpty)
    }

    func test_physicalSessionEndingAfterBusyAttempt_allowsManualAppStart() async throws {
        let (sut, fake, _) = try makeSUT()
        try await sut.connect()
        await fake.setReadValues([.servoAngle: 830, .motorRPM: 1200, .feedRPM: 88])
        await sendRequiringAdjustment(params, to: sut, transport: fake)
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

        let sendTask = Task { await sendRequiringAdjustment(params, to: sut, transport: fake) }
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
        await sendRequiringAdjustment(params, to: sut, transport: fake)
        await fake.setReadFailures([])
        let operationCount = await fake.snapshotOps().count

        await fake.setOneShotReadValues([.servoAngle: 0])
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
        let sendTask = Task { await sendRequiringAdjustment(params, to: sut, transport: fake) }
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
        await sendRequiringAdjustment(params, to: sut, transport: fake)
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
        await sendRequiringAdjustment(params, to: sut, transport: fake)
        try await completeParameterAdjustment(fake)
        let operationsBeforeCancel = await fake.snapshotOps()

        sut.cancelPreparation()

        XCTAssertEqual(sut.phase, .idle, "返回配置列表必须退出本次可启动状态")
        XCTAssertNil(sut.pushedParameters)
        let operationsAfterCancel = await fake.snapshotOps()
        XCTAssertEqual(operationsAfterCancel, operationsBeforeCancel, "取消准备不得写入停止或清除命令")
    }

    func test_send_notInPlace_showsFailure_andStartBlocked() async throws {
        let (sut, fake, _) = try makeSUT(sleep: { _ in })
        try await sut.connect()
        await fake.setReadValues([.servoAngle: 0, .motorRPM: 1200, .feedRPM: 88]) // 最终回读研磨度未到位
        await sendRequiringAdjustment(params, to: sut, transport: fake)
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
        await sendRequiringAdjustment(params, to: sut, transport: fake)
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
        await sendRequiringAdjustment(params, to: sut, transport: fake)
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
        await sendRequiringAdjustment(params, to: sut, transport: fake)
        try await completeParameterAdjustment(fake)
        await fake.setReadValues([.systemState: 2])

        await sut.start()

        XCTAssertEqual(sut.startError, "start.failed")
    }

    func test_acknowledgeStartFailure_clearsStartError() async throws {
        let (sut, fake, _) = try makeSUT()
        try await sut.connect()
        await fake.setReadValues([.servoAngle: 830, .motorRPM: 1200, .feedRPM: 88])
        await sendRequiringAdjustment(params, to: sut, transport: fake)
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
        await sendRequiringAdjustment(params, to: sut, transport: fake)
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

        await sendRequiringAdjustment(params, to: sut, transport: fake)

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
        let (sut, fake, _) = try makeSUT(diagnostics: diagnostics, sleep: { _ in })
        try await sut.connect()
        await fake.setReadValues([.servoAngle: 0, .motorRPM: 1200, .feedRPM: 88])

        await sendRequiringAdjustment(params, to: sut, transport: fake)
        try await completeParameterAdjustment(fake)

        let exported = await diagnostics.export()
        XCTAssertTrue(exported.contains("parametersFailed"))
    }

    func test_finalVerification_mismatch_logsExpectedActualAndAttemptCountOnce() async throws {
        let diagnostics = DiagnosticLog()
        let (sut, fake, _) = try makeSUT(diagnostics: diagnostics, sleep: { _ in })
        try await sut.connect()
        await fake.setReadValues([.systemState: 0, .servoAngle: 0, .motorRPM: 1200, .feedRPM: 88])
        await sendRequiringAdjustment(params, to: sut, transport: fake)

        try await completeParameterAdjustment(fake)

        let exported = await diagnostics.export()
        let failures = exported.components(separatedBy: "\n").filter {
            $0.contains("parametersFailed kind=mismatch")
        }
        XCTAssertEqual(failures.count, 1)
        XCTAssertTrue(failures.first?.contains("characteristic=servoAngle") == true)
        XCTAssertTrue(failures.first?.contains("expected=830") == true)
        XCTAssertTrue(failures.first?.contains("actual=0") == true)
        XCTAssertTrue(failures.first?.contains("attempts=11") == true)
    }

    func test_finalVerification_transportFailure_retriesThreeTimesAndLogsTransportKind() async throws {
        let diagnostics = DiagnosticLog()
        var sleeps: [Duration] = []
        let (sut, fake, _) = try makeSUT(diagnostics: diagnostics, sleep: { duration in
            sleeps.append(duration)
        })
        try await sut.connect()
        await fake.setReadValues([.systemState: 0, .servoAngle: 830, .motorRPM: 1200, .feedRPM: 88])
        await sendRequiringAdjustment(params, to: sut, transport: fake)
        await fake.setReadFailures([.servoAngle])

        try await completeParameterAdjustment(fake)

        XCTAssertEqual(sut.phase, .failure("push.unconfirmed"))
        XCTAssertEqual(sleeps, [.milliseconds(300), .milliseconds(300)])
        let exported = await diagnostics.export()
        let failures = exported.components(separatedBy: "\n").filter {
            $0.contains("parametersFailed kind=transport")
        }
        XCTAssertEqual(failures.count, 1)
        XCTAssertTrue(failures.first?.contains("characteristic=servoAngle") == true)
        XCTAssertTrue(failures.first?.contains("attempts=3") == true)
    }

    func test_finalVerificationDisconnect_reconnectsImmediatelyAndContinuesReadOnly() async throws {
        var sleeps: [Duration] = []
        let (sut, firstFake, _) = try makeSUT(sleep: { sleeps.append($0) })
        try await sut.connect()
        await firstFake.setReadValues([.systemState: 0, .servoAngle: 830, .motorRPM: 1200, .feedRPM: 88])
        await sendRequiringAdjustment(params, to: sut, transport: firstFake)
        await firstFake.setOnRead { characteristic in
            guard characteristic == .servoAngle else { return }
            await firstFake.simulateDisconnect()
            try? await Task.sleep(for: .milliseconds(50))
        }
        let secondFake = FakeTransport()
        await secondFake.setReadValues([.systemState: 0, .servoAngle: 830, .motorRPM: 1200, .feedRPM: 88])
        sut.onDemandConnection = { try await sut.connect(transport: secondFake) }

        try await completeParameterAdjustment(firstFake)
        try await settle()

        XCTAssertEqual(sut.phase, .readyToStart(params))
        // 断连重连的首次检查立即执行、不计睡眠。
        XCTAssertTrue(sleeps.isEmpty)
        let secondWrites = await secondFake.snapshotOps().filter { if case .write = $0 { true } else { false } }
        XCTAssertTrue(secondWrites.isEmpty)
    }

    func test_finalVerification_validMismatchResult_resetsEarlierTransportFailures() async throws {
        var sleeps: [Duration] = []
        let (sut, fake, _) = try makeSUT(sleep: { sleeps.append($0) })
        try await sut.connect()
        await fake.setReadValues([.systemState: 0, .servoAngle: 830, .motorRPM: 1200, .feedRPM: 88])
        await sendRequiringAdjustment(params, to: sut, transport: fake)
        let readCounter = PollingReadCounter()
        await fake.setOnRead { characteristic in
            guard characteristic == .servoAngle else { return }
            switch await readCounter.next() {
            case 1, 3, 5:
                await fake.setOneShotReadFailures([.servoAngle])
            case 2, 4:
                await fake.setOneShotReadValues([.servoAngle: 0])
            default:
                await fake.setOneShotReadValues([.servoAngle: 830])
            }
        }

        try await completeParameterAdjustment(fake)

        XCTAssertEqual(sut.phase, .readyToStart(params))
        XCTAssertEqual(sleeps, Array(repeating: .milliseconds(300), count: 5))
        let readCount = await readCounter.current
        XCTAssertEqual(readCount, 6)
    }

    func test_finalVerification_decodeFailure_retriesThreeTimesAndLogsDecodeKind() async throws {
        let diagnostics = DiagnosticLog()
        var sleeps: [Duration] = []
        let (sut, fake, _) = try makeSUT(diagnostics: diagnostics, sleep: { duration in
            sleeps.append(duration)
        })
        try await sut.connect()
        await fake.setReadValues([.systemState: 0, .servoAngle: 830, .motorRPM: 1200, .feedRPM: 88])
        await sendRequiringAdjustment(params, to: sut, transport: fake)
        await fake.setReadDataOverrides([.servoAngle: Data([0x00])])

        try await completeParameterAdjustment(fake)

        XCTAssertEqual(sut.phase, .failure("push.unconfirmed"))
        // decode 进入统一三次检查，两次 300ms 重试。
        XCTAssertEqual(sleeps, [.milliseconds(300), .milliseconds(300)])
        let exported = await diagnostics.export()
        let failures = exported.components(separatedBy: "\n").filter {
            $0.contains("parametersFailed kind=decode")
        }
        XCTAssertEqual(failures.count, 1)
        XCTAssertTrue(failures.first?.contains("characteristic=servoAngle") == true)
        XCTAssertTrue(failures.first?.contains("attempts=3") == true)
    }

    func test_startSuccess_exportsCommandDiagnostic() async throws {
        let diagnostics = DiagnosticLog()
        let (sut, fake, _) = try makeSUT(diagnostics: diagnostics)
        try await sut.connect()
        await fake.setReadValues([.servoAngle: 830, .motorRPM: 1200, .feedRPM: 88])
        await sendRequiringAdjustment(params, to: sut, transport: fake)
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
        await sendRequiringAdjustment(params, to: sut, transport: fake)
        try await completeParameterAdjustment(fake)
        await fake.setReadValues([.systemState: 2])

        await sut.start()

        let exported = await diagnostics.export()
        XCTAssertTrue(exported.contains("startFailed"))
    }

    func test_stopWhenAlreadyIdle_doesNotExportStopCommandDiagnostic() async throws {
        let diagnostics = DiagnosticLog()
        let (sut, _, _) = try makeSUT(diagnostics: diagnostics)
        try await sut.connect()

        try await sut.stop()

        let exported = await diagnostics.export()
        XCTAssertFalse(exported.contains("stopCommand"))
    }

    func test_disconnectRecoveryAfterThreeFailedChecks_keepsSessionAndExposesConfirmationError() async throws {
        var sleeps: [Duration] = []
        let (sut, firstFake, context) = try makeSUT(sleep: { sleeps.append($0) })
        try await beginAppGrinding(sut, fake: firstFake)
        var connectionAttempts = 0
        sut.onDemandConnection = {
            connectionAttempts += 1
            throw TransportError.disconnected
        }

        await firstFake.simulateDisconnect()
        try await settle()

        XCTAssertEqual(connectionAttempts, 3)
        // 恢复检查为立即/1s/2s，失败前两次各睡一次。
        XCTAssertEqual(sleeps, [.seconds(1), .seconds(2)])
        XCTAssertEqual(sut.sessionResultError, "session.unconfirmed")
        guard case .grinding = sut.phase else {
            return XCTFail("确认失败不得退出原会话全屏")
        }
        XCTAssertTrue(try context.fetch(FetchDescriptor<GrindRecord>()).isEmpty)
    }

    func test_recheckAfterFailedSessionRecovery_readOnlyCompletesSessionAndClearsError() async throws {
        let (sut, firstFake, context) = try makeSUT(sleep: { _ in })
        try await beginAppGrinding(sut, fake: firstFake)
        sut.onDemandConnection = { throw TransportError.disconnected }
        await firstFake.simulateDisconnect()
        try await settle()
        XCTAssertEqual(sut.sessionResultError, "session.unconfirmed")
        let secondFake = FakeTransport()
        await secondFake.setReadValues([.systemState: 0])
        sut.onDemandConnection = { try await sut.connect(transport: secondFake) }

        await sut.recheckSessionResult()

        XCTAssertNil(sut.sessionResultError)
        XCTAssertEqual(try context.fetchCount(FetchDescriptor<GrindRecord>()), 1)
        let secondOperations = await secondFake.snapshotOps()
        XCTAssertFalse(secondOperations.contains { if case .write = $0 { true } else { false } })
    }

    func test_disconnectDuringAppSession_exportsRecoveryDiagnostic() async throws {
        let diagnostics = DiagnosticLog()
        let (sut, firstFake, _) = try makeSUT(diagnostics: diagnostics)
        try await beginAppGrinding(sut, fake: firstFake)
        let secondFake = FakeTransport()
        await secondFake.setReadValues([.systemState: 0])
        sut.onDemandConnection = { try await sut.connect(transport: secondFake) }

        await firstFake.simulateDisconnect()
        try await settle()

        let exported = await diagnostics.export()
        XCTAssertTrue(exported.contains("sessionRecovered state=idle"))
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
        await sendRequiringAdjustment(params, to: sut, transport: fake)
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
        await sendRequiringAdjustment(params, to: sut, transport: fake)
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

        await sendRequiringAdjustment(params, to: sut, transport: fake)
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

        await sendRequiringAdjustment(params, to: sut, transport: fake)
        await fake.simulateNotification(characteristic: .systemState, value: 0)
        try await settle()

        XCTAssertEqual(sut.phase, .failure("push.not.in.place"))
        XCTAssertTrue(try context.fetch(FetchDescriptor<GrindRecord>()).isEmpty)
    }

    func test_startNotificationArrivingDuringWrite_isNotOverwrittenByStarting() async throws {
        let (sut, fake, _) = try makeSUT()
        try await sut.connect()
        await fake.setReadValues([.servoAngle: 830, .motorRPM: 1200, .feedRPM: 88])
        await sendRequiringAdjustment(params, to: sut, transport: fake)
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
        await sendRequiringAdjustment(params, to: sut, transport: fake)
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

    func test_disconnectDuringAppSession_reconnectsReadOnlyAndCompletesOriginalRecord() async throws {
        let (sut, firstFake, context) = try makeSUT()
        try await beginAppGrinding(sut, fake: firstFake)
        let secondFake = FakeTransport()
        await secondFake.setReadValues([.systemState: 0])
        sut.onDemandConnection = { try await sut.connect(transport: secondFake) }

        await firstFake.simulateDisconnect()
        try await settle()

        let record = try XCTUnwrap(context.fetch(FetchDescriptor<GrindRecord>()).first)
        XCTAssertEqual(record.origin, .appSession)
        let secondWrites = await secondFake.snapshotOps().filter {
            if case .write = $0 { return true }
            return false
        }
        XCTAssertTrue(secondWrites.isEmpty)
    }

    func test_disconnectRecovery_recordKeepsOriginalStartAndUsesRecoveredIdleAsEnd() async throws {
        var currentTime = Date(timeIntervalSince1970: 1_800_000_000)
        let (sut, firstFake, context) = try makeSUT(now: { currentTime })
        try await beginAppGrinding(sut, fake: firstFake)
        guard case .grinding(let originalStart) = sut.phase else {
            return XCTFail("测试前置条件：必须已确认 App 会话")
        }
        currentTime = originalStart.addingTimeInterval(120)
        let secondFake = FakeTransport()
        await secondFake.setReadValues([.systemState: 0])
        sut.onDemandConnection = { try await sut.connect(transport: secondFake) }

        await firstFake.simulateDisconnect()
        try await settle()

        let record = try XCTUnwrap(context.fetch(FetchDescriptor<GrindRecord>()).first)
        XCTAssertEqual(record.startedAt, originalStart)
        XCTAssertEqual(record.endedAt, currentTime)
    }

    func test_sessionCompletion_exposesCreatedRecordForQuickCapture() async throws {
        let (sut, fake, context) = try makeSUT()
        try await sut.connect()
        await fake.setReadValues([.servoAngle: 830, .motorRPM: 1200, .feedRPM: 88])
        await sendRequiringAdjustment(params, to: sut, transport: fake)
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
        await sendRequiringAdjustment(params, to: sut, transport: fake)
        try await completeParameterAdjustment(fake)
        await sut.start()
        await fake.simulateNotification(characteristic: .systemState, value: 1)
        try await settle()
        await fake.setReadValues([.systemState: 1])
        try await sut.stop()
        await fake.simulateNotification(characteristic: .systemState, value: 0)
        try await settle()
        let records = try context.fetch(FetchDescriptor<GrindRecord>())
        XCTAssertEqual(records.first?.manuallyStopped, true, "手动停止也建档，带标记")
    }

    func test_stopWriteUnknown_recoveryIdleCompletesManualSessionWithoutReplay() async throws {
        let (sut, firstFake, context) = try makeSUT()
        try await beginAppGrinding(sut, fake: firstFake)
        await firstFake.setReadValues([.systemState: 1])
        await firstFake.setOnWrite { characteristic, value in
            guard characteristic == .bootSign, value == 4 else { return }
            await firstFake.simulateDisconnect()
            try? await Task.sleep(for: .milliseconds(50))
        }
        let secondFake = FakeTransport()
        await secondFake.setReadValues([.systemState: 0])
        sut.onDemandConnection = { try await sut.connect(transport: secondFake) }

        try await sut.stop()
        try await settle()

        let record = try XCTUnwrap(context.fetch(FetchDescriptor<GrindRecord>()).first)
        XCTAssertTrue(record.manuallyStopped)
        let secondStops = await secondFake.snapshotOps().filter { $0 == .write(.bootSign, 4) }
        XCTAssertTrue(secondStops.isEmpty)
    }

    func test_stopWhenAlreadyIdle_doesNotMarkLaterAppSessionAsManuallyStopped() async throws {
        let (sut, fake, context) = try makeSUT()
        try await sut.connect()
        await fake.setReadValues([.systemState: 0, .servoAngle: 830, .motorRPM: 1200, .feedRPM: 88])
        await sendRequiringAdjustment(params, to: sut, transport: fake)
        try await completeParameterAdjustment(fake)

        try await sut.stop()
        await sut.start()
        await fake.simulateNotification(characteristic: .systemState, value: 1)
        try await settle()
        await fake.simulateNotification(characteristic: .systemState, value: 0)
        try await settle()

        let record = try XCTUnwrap(context.fetch(FetchDescriptor<GrindRecord>()).first)
        XCTAssertFalse(record.manuallyStopped)
        let operations = await fake.snapshotOps()
        XCTAssertFalse(operations.contains(.write(.bootSign, 4)))
    }

    func test_stopWhenDisconnected_connectsOnDemandAndDoesNotWriteWhenAlreadyIdle() async throws {
        let (sut, firstFake, _) = try makeSUT()
        try await sut.connect()
        await firstFake.setReadValues([.systemState: 0, .servoAngle: 830, .motorRPM: 1200, .feedRPM: 88])
        await sendRequiringAdjustment(params, to: sut, transport: firstFake)
        try await completeParameterAdjustment(firstFake)
        await firstFake.simulateDisconnect()
        try await settle()
        let secondFake = FakeTransport()
        await secondFake.setReadValues([.systemState: 0])
        sut.onDemandConnection = { try await sut.connect(transport: secondFake) }

        try await sut.stop()

        let operations = await secondFake.snapshotOps()
        XCTAssertTrue(operations.contains(.read(.systemState)))
        XCTAssertFalse(operations.contains(.write(.bootSign, 4)))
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
        await sendRequiringAdjustment(params, to: sut, transport: fake)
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

private actor PollingReadCounter {
    private var count = 0
    var current: Int { count }

    func next() -> Int {
        count += 1
        return count
    }
}

private actor FinalReadGate {
    private var isOpen = false
    private var isWaiting = false
    private var continuation: CheckedContinuation<Void, Never>?

    func wait() async {
        isWaiting = true
        if isOpen { return }
        await withCheckedContinuation { continuation in
            if isOpen {
                continuation.resume()
            } else {
                self.continuation = continuation
            }
        }
    }

    func waitUntilWaiting() async {
        while !isWaiting { await Task.yield() }
    }

    func open() {
        isOpen = true
        isWaiting = false
        continuation?.resume()
        continuation = nil
    }

    func close() {
        isOpen = false
        isWaiting = false
    }
}

import XCTest
import SwiftData
import GrinderBLE
@testable import BochoyGrinder

/// M2c 配对登记：连接成功登记的磨豆机去重保存，供设置页管理与删除。
@MainActor
final class PairedGrinderTests: XCTestCase {

    private var model: AppModel!

    override func setUpWithError() throws {
        let container = try ModelContainer(
            for: Drink.self, GrindProfile.self, GrindRecord.self, Bean.self, Grinder.self,
            configurations: ModelConfiguration(isStoredInMemoryOnly: true)
        )
        model = AppModel(
            mode: .demo, container: container,
            deviceConnector: { _ in }, transportFactory: { _ in FakeTransport() }
        )
    }

    func test_connect_firstAttemptFails_retriesOnceAndSucceeds() async throws {
        var connectorCalls = 0
        model = AppModel(
            mode: .demo, container: model.container,
            deviceConnector: { _ in
                connectorCalls += 1
                if connectorCalls == 1 { throw TransportError.timeout }
            },
            transportFactory: { _ in FakeTransport() },
            connectRetryDelay: .zero
        )
        let id = UUID()
        model.registerPairedGrinder(id: id, name: "吧台磨")

        try await model.connectGrinder(id: id)

        XCTAssertEqual(connectorCalls, 2, "真机间歇广播下首次超时应自动再试一次")
        XCTAssertTrue(model.coordinator(for: id)?.isConnected == true)
    }

    func test_connect_bothAttemptsFail_throwsAfterExactlyTwoAttempts() async throws {
        var connectorCalls = 0
        model = AppModel(
            mode: .demo, container: model.container,
            deviceConnector: { _ in
                connectorCalls += 1
                throw TransportError.timeout
            },
            transportFactory: { _ in FakeTransport() },
            connectRetryDelay: .zero
        )
        let id = UUID()
        model.registerPairedGrinder(id: id, name: "吧台磨")

        do {
            try await model.connectGrinder(id: id)
            XCTFail("两次尝试都失败必须抛错，不得无限重试")
        } catch {
            XCTAssertEqual(connectorCalls, 2, "最多两次尝试")
        }
        XCTAssertFalse(model.coordinator(for: id)?.isConnected == true)
    }

    func test_freshDemo_canPrepareSeededProfile() throws {
        let container = try ModelContainer(
            for: Drink.self, GrindProfile.self, GrindRecord.self, Bean.self, Grinder.self,
            configurations: ModelConfiguration(isStoredInMemoryOnly: true)
        )
        let demo = AppModel(mode: .demo, container: container)

        XCTAssertTrue(demo.canPrepareCurrentProfile, "普通演示模式也必须让种子配置明确关联已登记的内置设备")
    }

    func test_selectAssignedProfile_createsCoordinatorWithoutTransport() throws {
        var fakes: [FakeTransport] = []
        model = AppModel(
            mode: .demo, container: model.container, deviceConnector: { _ in },
            transportFactory: { _ in
                let fake = FakeTransport()
                fakes.append(fake)
                return fake
            }
        )
        let id = UUID()
        model.registerPairedGrinder(id: id, name: "吧台磨")
        let profile = try XCTUnwrap(model.profile)
        let drink = try XCTUnwrap(model.drink)
        profile.grinderId = id

        model.selectProfile(profile, drink: drink)

        XCTAssertEqual(fakes.count, 0, "选择配置不得创建占位 Transport")
        XCTAssertTrue(model.coordinator(for: id) === model.coordinator)
    }

    func test_sendWithoutConnection_connectsOnDemand() async throws {
        let fake = FakeTransport()
        await fake.setReadValues([.systemState: 0, .servoAngle: 830, .motorRPM: 1200, .feedRPM: 88])
        var transportCalls = 0
        model = AppModel(
            mode: .demo, container: model.container, deviceConnector: { _ in },
            transportFactory: { _ in
                transportCalls += 1
                return fake
            }
        )
        let id = UUID()
        model.registerPairedGrinder(id: id, name: "吧台磨")
        let profile = try XCTUnwrap(model.profile)
        let drink = try XCTUnwrap(model.drink)
        profile.grinderId = id
        model.selectProfile(profile, drink: drink)
        let parameters = GrindParameters(grind: 830, motor: 1200, feed: 88)

        await model.coordinator.send(parameters)

        XCTAssertEqual(transportCalls, 1)
        XCTAssertEqual(model.coordinator.phase, .readyToStart(parameters))
    }

    func test_primaryDemo_connectByID_attachesWorkingDemoDevice() async throws {
        let container = try ModelContainer(
            for: Drink.self, GrindProfile.self, GrindRecord.self, Bean.self, Grinder.self,
            configurations: ModelConfiguration(isStoredInMemoryOnly: true)
        )
        let demo = AppModel(mode: .demo, container: container)
        let id = try XCTUnwrap(demo.profile.grinderId)

        do {
            try await demo.connectGrinder(id: id)
        } catch {
            XCTFail("普通 demo 按 ID 连接不应失败：\(error)")
            return
        }
        guard demo.beginCurrentProfilePreparation() else {
            XCTFail("已关联的 demo 配置应能开始准备")
            return
        }
        await demo.coordinator.synchronizePreparedParameters()
        for _ in 0..<20 where !demo.coordinator.isReadyForStart {
            try await Task.sleep(for: .milliseconds(100))
        }

        XCTAssertTrue(demo.coordinator.isReadyForStart)
    }

    func test_grinderIDForCoordinator_resolvesOwningDevice() throws {
        let container = try ModelContainer(
            for: Drink.self, GrindProfile.self, GrindRecord.self, Bean.self, Grinder.self,
            configurations: ModelConfiguration(isStoredInMemoryOnly: true)
        )
        let demo = AppModel(mode: .demo, container: container)

        XCTAssertEqual(demo.grinderID(for: demo.coordinator), demo.profile.grinderId)
    }

    func test_registerPairedGrinder_insertsOnce() throws {
        let id = UUID()
        model.registerPairedGrinder(id: id, name: "吧台磨")
        model.registerPairedGrinder(id: id, name: "吧台磨")

        let grinders = try model.context.fetch(FetchDescriptor<Grinder>())
        XCTAssertEqual(grinders.count, 1, "同一系统标识只登记一次")
        XCTAssertEqual(grinders.first?.name, "吧台磨")
    }

    func test_registerPairedGrinder_distinctDevicesBothKept() throws {
        model.registerPairedGrinder(id: UUID(), name: "吧台磨")
        model.registerPairedGrinder(id: UUID(), name: "手冲磨")

        XCTAssertEqual(try model.context.fetchCount(FetchDescriptor<Grinder>()), 2)
    }

    func test_existingGrindersWithoutDefault_migrateEarliestRegistration() throws {
        let first = Grinder(id: UUID(), name: "吧台磨", createdAt: Date(timeIntervalSince1970: 100))
        let second = Grinder(id: UUID(), name: "手冲磨", createdAt: Date(timeIntervalSince1970: 200))
        model.context.insert(second)
        model.context.insert(first)
        try model.context.save()

        model = AppModel(mode: .demo, container: model.container)

        let migrated = try model.context.fetch(FetchDescriptor<Grinder>())
        XCTAssertTrue(
            try XCTUnwrap(migrated.first(where: { $0.id == first.id })).isDefault,
            "既有数据没有默认标记时，沿用最早登记设备完成一次性迁移"
        )
        XCTAssertFalse(try XCTUnwrap(migrated.first(where: { $0.id == second.id })).isDefault)
    }

    func test_appCompletionOnNonselectedGrinder_presentsItsQuickCapture() async throws {
        var fakes: [UUID: FakeTransport] = [:]
        model = AppModel(
            mode: .demo, container: model.container, deviceConnector: { _ in },
            transportFactory: { id in
                let fake = FakeTransport()
                fakes[id] = fake
                return fake
            }
        )
        let firstID = UUID()
        let secondID = UUID()
        try await model.pairOnboarding(
            DiscoveredGrinder(id: firstID, name: "CRYSTAL-A12", rssi: -42), name: "吧台磨"
        )
        try await model.pairOnboarding(
            DiscoveredGrinder(id: secondID, name: "CRYSTAL-B07", rssi: -50), name: "手冲磨"
        )
        let first = try XCTUnwrap(model.coordinator(for: firstID))
        let fake = try XCTUnwrap(fakes[firstID])
        await fake.setReadValues([.servoAngle: 830, .motorRPM: 1200, .feedRPM: 88])
        await first.send(GrindParameters(grind: 830, motor: 1200, feed: 88))
        await fake.simulateNotification(characteristic: .systemState, value: 1)
        await fake.simulateNotification(characteristic: .systemState, value: 0)
        try await Task.sleep(for: .milliseconds(100))
        await first.start()
        await fake.simulateNotification(characteristic: .systemState, value: 1)
        try await Task.sleep(for: .milliseconds(100))
        await fake.simulateNotification(characteristic: .systemState, value: 0)
        try await Task.sleep(for: .milliseconds(150))

        let record = try XCTUnwrap(first.completedRecord)
        XCTAssertTrue(model.quickCaptureRecord === record)
    }

    func test_deleteGrinderDuringPhysicalGrinding_isRejected() async throws {
        let fake = FakeTransport()
        model = AppModel(
            mode: .demo, container: model.container, deviceConnector: { _ in },
            transportFactory: { _ in fake }
        )
        let id = UUID()
        try await model.pairOnboarding(
            DiscoveredGrinder(id: id, name: "CRYSTAL-A12", rssi: -42), name: "吧台磨"
        )
        await fake.simulateNotification(characteristic: .systemState, value: 1)
        try await Task.sleep(for: .milliseconds(100))
        let grinder = try XCTUnwrap(model.context.fetch(FetchDescriptor<Grinder>()).first)
        XCTAssertTrue(try XCTUnwrap(model.coordinator(for: id)).isPhysicalSessionActive)

        XCTAssertFalse(model.canDeleteGrinder(grinder))
        XCTAssertFalse(model.deleteGrinder(grinder))

        XCTAssertEqual(try model.context.fetchCount(FetchDescriptor<Grinder>()), 1)
        XCTAssertNotNil(model.coordinator(for: id))
    }

    func test_deleteGrinder_neverWritesStopCommand() async throws {
        let fake = FakeTransport()
        model = AppModel(
            mode: .demo, container: model.container, deviceConnector: { _ in },
            transportFactory: { _ in fake }
        )
        let id = UUID()
        try await model.pairOnboarding(
            DiscoveredGrinder(id: id, name: "CRYSTAL-A12", rssi: -42), name: "吧台磨"
        )
        let grinder = try XCTUnwrap(model.context.fetch(FetchDescriptor<Grinder>()).first)

        XCTAssertTrue(model.deleteGrinder(grinder))
        try await Task.sleep(for: .milliseconds(100))

        let stopWrites = await fake.snapshotOps().filter { $0 == .write(.bootSign, 4) }
        XCTAssertTrue(stopWrites.isEmpty)
    }

    func test_deleteGrinderFromAnotherContext_reloadsCurrentProfileAssociation() throws {
        let id = UUID()
        let grinder = LibraryStore(context: model.context).addGrinder(id: id, name: "吧台磨")
        model.profile.grinderId = id
        try model.context.save()
        model.selectProfile(model.profile, drink: model.drink)
        let viewContext = ModelContext(model.container)
        let viewGrinder = try XCTUnwrap(viewContext.fetch(FetchDescriptor<Grinder>()).first { $0.id == id })

        XCTAssertTrue(model.deleteGrinder(viewGrinder))

        XCTAssertNil(model.profile.grinderId)
        XCTAssertNil(model.coordinator(for: id))
        XCTAssertFalse(model.canPrepareCurrentProfile)
    }

    func test_deleteCurrentGrinderWithTransfer_selectsDestinationSession() async throws {
        model = AppModel(
            mode: .demo, container: model.container, deviceConnector: { _ in },
            transportFactory: { _ in FakeTransport() }
        )
        let firstID = UUID()
        let secondID = UUID()
        try await model.pairOnboarding(
            DiscoveredGrinder(id: firstID, name: "CRYSTAL-A12", rssi: -42), name: "吧台磨"
        )
        model.acceptProfileAssociationOffer()
        try await model.pairOnboarding(
            DiscoveredGrinder(id: secondID, name: "CRYSTAL-B07", rssi: -50), name: "手冲磨"
        )
        model.selectProfile(model.profile, drink: model.drink)
        let grinders = try model.context.fetch(FetchDescriptor<Grinder>())
        let deleted = try XCTUnwrap(grinders.first { $0.id == firstID })
        let destination = try XCTUnwrap(grinders.first { $0.id == secondID })

        XCTAssertTrue(model.deleteGrinder(deleted, transferProfilesTo: destination))

        XCTAssertEqual(model.profile.grinderId, secondID)
        XCTAssertTrue(model.coordinator === model.coordinator(for: secondID))
        XCTAssertEqual(model.grinderName, "手冲磨")
        XCTAssertEqual(model.editState.savedGrinderID, secondID)
        XCTAssertTrue(model.canPrepareCurrentProfile)
    }

    func test_deleteCurrentGrinder_clearsDeletedSessionAndAssociationOffer() async throws {
        model = AppModel(
            mode: .demo, container: model.container, deviceConnector: { _ in },
            transportFactory: { _ in FakeTransport() }
        )
        let id = UUID()
        try await model.pairOnboarding(
            DiscoveredGrinder(id: id, name: "CRYSTAL-A12", rssi: -42), name: "吧台磨"
        )
        let deletedSession = try XCTUnwrap(model.coordinator(for: id))
        let grinder = try XCTUnwrap(model.context.fetch(FetchDescriptor<Grinder>()).first)
        XCTAssertNotNil(model.profileAssociationOffer)

        XCTAssertTrue(model.deleteGrinder(grinder))

        XCTAssertNil(model.coordinator(for: id))
        XCTAssertFalse(model.coordinator === deletedSession)
        XCTAssertFalse(model.coordinator.isConnected)
        XCTAssertEqual(model.grinderName, "")
        XCTAssertNil(model.profileAssociationOffer)
        XCTAssertNil(model.profile.grinderId)
        XCTAssertFalse(model.canPrepareCurrentProfile)
    }

    func test_deleteGrinder_clearsDeferredAssociationOffer() async throws {
        let id = UUID()
        try await model.pairOnboarding(
            DiscoveredGrinder(id: id, name: "CRYSTAL-A12", rssi: -42),
            name: "吧台磨", deferAssociationOffer: true
        )
        let grinder = try XCTUnwrap(
            model.context.fetch(FetchDescriptor<Grinder>()).first(where: { $0.id == id })
        )
        XCTAssertNotNil(model.deferredAssociationOffer)

        XCTAssertTrue(model.deleteGrinder(grinder))

        XCTAssertNil(model.deferredAssociationOffer)
    }

    func test_deleteGrinder_appliesTransferAndDefaultReplacement() throws {
        model.registerPairedGrinder(id: UUID(), name: "吧台磨")
        model.registerPairedGrinder(id: UUID(), name: "手冲磨")
        model.registerPairedGrinder(id: UUID(), name: "意式磨")
        let grinders = try model.context.fetch(FetchDescriptor<Grinder>())
        let deleted = try XCTUnwrap(grinders.first { $0.name == "吧台磨" })
        let destination = try XCTUnwrap(grinders.first { $0.name == "手冲磨" })
        let replacement = try XCTUnwrap(grinders.first { $0.name == "意式磨" })
        let profile = LibraryStore(context: model.context).addProfile(name: "待转移", to: model.drink)

        XCTAssertTrue(model.deleteGrinder(
            deleted, transferProfilesTo: destination, replacementDefault: replacement
        ))

        XCTAssertEqual(profile.grinderId, destination.id)
        let remaining = try model.context.fetch(FetchDescriptor<Grinder>())
        XCTAssertEqual(remaining.count, 2)
        XCTAssertEqual(remaining.filter(\.isDefault).map(\.id), [replacement.id])
    }

    func test_canDeleteGrinderBetweenMultiStepRuns_isRejectedDuringWait() async throws {
        let fake = FakeTransport()
        let grinder = try await startTwoStepRunAndReachWait(fake: fake, id: UUID())
        XCTAssertEqual(model.coordinator.phase, .idle)
        XCTAssertEqual(model.coordinator.multiStepRun?.hasStarted, true)

        XCTAssertFalse(model.canDeleteGrinder(grinder), "段间等待仍属于已开始的多段运行，不得删除设备")
    }

    func test_canDeleteGrinderAfterMultiStepInterruption_isRejectedDuringFailure() async throws {
        let fake = FakeTransport()
        let grinder = try await startTwoStepRunAndReachWait(fake: fake, id: UUID())
        await fake.simulateNotification(characteristic: .systemState, value: 1)
        try await Task.sleep(for: .milliseconds(100))
        await fake.simulateNotification(characteristic: .systemState, value: 0)
        try await Task.sleep(for: .milliseconds(100))
        XCTAssertEqual(model.coordinator.phase, .failure("ready.resyncRequired"))
        XCTAssertEqual(model.coordinator.multiStepRun?.transition, .awaitingContinuation)

        XCTAssertFalse(model.canDeleteGrinder(grinder), "多段中断后的失败页仍持有未完成运行，不得删除设备")
    }

    func test_deleteGrinderDuringPreparation_keepsRegistrationAndConnection() async throws {
        model = AppModel(
            mode: .demo, container: model.container, deviceConnector: { _ in },
            transportFactory: { _ in FakeTransport() }
        )
        let id = UUID()
        try await model.pairOnboarding(
            DiscoveredGrinder(id: id, name: "CRYSTAL-A12", rssi: -42), name: "吧台磨"
        )
        model.acceptProfileAssociationOffer()
        XCTAssertTrue(model.beginCurrentProfilePreparation())
        let grinder = try XCTUnwrap(model.context.fetch(FetchDescriptor<Grinder>()).first)

        XCTAssertFalse(model.canDeleteGrinder(grinder))
        XCTAssertFalse(model.deleteGrinder(grinder))

        XCTAssertEqual(try model.context.fetchCount(FetchDescriptor<Grinder>()), 1)
        XCTAssertTrue(model.isConnected(to: id))
    }

    func test_deleteConnectedGrinder_disconnectsWithoutReconnecting() async throws {
        var fakes: [FakeTransport] = []
        model = AppModel(
            mode: .demo, container: model.container, deviceConnector: { _ in },
            transportFactory: { _ in
                let fake = FakeTransport()
                fakes.append(fake)
                return fake
            },
        )
        let id = UUID()
        try await model.pairOnboarding(
            DiscoveredGrinder(id: id, name: "CRYSTAL-A12", rssi: -42), name: "吧台磨"
        )
        let grinder = try XCTUnwrap(model.context.fetch(FetchDescriptor<Grinder>()).first)

        XCTAssertTrue(model.deleteGrinder(grinder))
        try await Task.sleep(for: .milliseconds(250))

        XCTAssertFalse(model.isConnected(to: id))
        XCTAssertEqual(fakes.count, 1)
        XCTAssertTrue(try model.context.fetch(FetchDescriptor<Grinder>()).isEmpty)
    }

    func test_realTransport_bluetoothStateCallback_writesSharedDiagnostics() async throws {
        model = AppModel(mode: .real, container: model.container)

        // stopScan 改为只在真在扫描时记录后，wiring 验证改用 CBCentralManager 初始化后
        // 必到的 didUpdateState 回调：BLUETOOTH 日志由真实 transport 写入 AppModel 的同一份日志。
        var exported = ""
        for _ in 0..<20 {
            exported = await model.exportDiagnostics()
            if exported.contains("BLUETOOTH: state=") { break }
            try await Task.sleep(for: .milliseconds(100))
        }
        XCTAssertTrue(exported.contains("BLUETOOTH: state="), "真实 transport 必须使用 AppModel 的同一份日志，实际：\(exported)")
    }

    func test_exportDiagnostics_includesEventsFromEveryConnectedGrinder() async throws {
        var fakes: [UUID: FakeTransport] = [:]
        model = AppModel(
            mode: .demo, container: model.container, deviceConnector: { _ in },
            transportFactory: { id in
                let fake = FakeTransport()
                fakes[id] = fake
                return fake
            }
        )
        let firstID = UUID()
        let secondID = UUID()
        try await model.pairOnboarding(
            DiscoveredGrinder(id: firstID, name: "CRYSTAL-A12", rssi: -42), name: "吧台磨"
        )
        try await model.pairOnboarding(
            DiscoveredGrinder(id: secondID, name: "CRYSTAL-B07", rssi: -50), name: "手冲磨"
        )
        for id in [firstID, secondID] {
            await fakes[id]?.simulateNotification(characteristic: .systemState, value: 1)
            try await Task.sleep(for: .milliseconds(100))
            await fakes[id]?.simulateNotification(characteristic: .systemState, value: 0)
            try await Task.sleep(for: .milliseconds(100))
        }

        let exported = await model.exportDiagnostics()

        XCTAssertTrue(exported.contains("吧台磨") && exported.contains("手冲磨"))
    }

    func test_failedOnboarding_logsOverallErrorWithoutChangingUIError() async {
        // 两次尝试各自独立的故障 transport：共享 fake 会被首次失败的 reset 清掉故障注入。
        var fakes: [FakeTransport] = []
        for _ in 0..<2 {
            let fake = FakeTransport()
            await fake.setReadFailures([.systemState])
            fakes.append(fake)
        }
        model = AppModel(
            mode: .demo, container: model.container,
            deviceConnector: { _ in },
            transportFactory: { _ in fakes.isEmpty ? FakeTransport() : fakes.removeFirst() },
            connectRetryDelay: .zero
        )
        let id = UUID()

        do {
            try await model.pairOnboarding(
                DiscoveredGrinder(id: id, name: "CRYSTAL-E310", rssi: -42), name: "厨房磨豆机"
            )
            XCTFail("初始化失败必须原样抛出")
        } catch {}

        XCTAssertEqual(model.connectionError, "error.connect")
        let exported = await model.exportDiagnostics()
        XCTAssertTrue(exported.contains("[ERROR] CONNECTION: pairingFailed id=\(id.uuidString)"))
        XCTAssertTrue(exported.contains("readFailed"))
        XCTAssertTrue(exported.contains("domain="))
        XCTAssertTrue(exported.contains("code="))
    }

    func test_successfulOnboardingPair_registersUserEnteredName() async throws {
        let id = UUID()
        model = AppModel(mode: .demo, container: model.container, deviceConnector: { _ in })
        let device = DiscoveredGrinder(id: id, name: "CRYSTAL-A12", rssi: -42)

        try await model.pairOnboarding(device, name: "厨房磨豆机")

        let grinders = try model.context.fetch(FetchDescriptor<Grinder>())
        XCTAssertEqual(grinders.map(\.name), ["厨房磨豆机"])
        XCTAssertEqual(grinders.map(\.id), [id])
        XCTAssertEqual(model.grinderName, "厨房磨豆机")
    }

    func test_connectedGrinder_doesNotBlockScanningForAnother() async throws {
        model = AppModel(
            mode: .demo, container: model.container, deviceConnector: { _ in },
            transportFactory: { _ in FakeTransport() }
        )
        try await model.pairOnboarding(
            DiscoveredGrinder(id: UUID(), name: "CRYSTAL-A12", rssi: -42), name: "吧台磨"
        )

        XCTAssertTrue(model.coordinator.isConnected)
        XCTAssertTrue(model.canStartScan, "已连接一台不能阻止继续配对其他设备")
    }

    func test_singlePairedGrinder_coldConnectActivatesUnassignedProfile() async throws {
        let id = UUID()
        model = AppModel(
            mode: .demo, container: model.container, deviceConnector: { _ in },
            transportFactory: { _ in FakeTransport() }
        )
        model.registerPairedGrinder(id: id, name: "吧台磨")
        XCTAssertNil(model.profile.grinderId)

        try await model.connectGrinder(id: id)

        XCTAssertTrue(model.coordinator === model.coordinator(for: id))
        XCTAssertTrue(model.coordinator.isConnected)
        XCTAssertEqual(model.grinderName, "吧台磨")
    }

    func test_unassignedProfile_cannotBeginPreparation() async throws {
        model = AppModel(
            mode: .demo, container: model.container, deviceConnector: { _ in },
            transportFactory: { _ in FakeTransport() }
        )
        let id = UUID()
        try await model.pairOnboarding(
            DiscoveredGrinder(id: id, name: "CRYSTAL-A12", rssi: -42), name: "吧台磨"
        )
        model.profile.grinderId = nil

        let began = model.beginCurrentProfilePreparation()

        XCTAssertFalse(began, "未关联配置必须先选择具体磨豆机")
        XCTAssertNil(model.coordinator.pushedParameters)
    }

    func test_connectingSecondDefaultlessProfile_doesNotStealCurrentGrinder() async throws {
        let firstID = UUID()
        let secondID = UUID()
        model = AppModel(
            mode: .demo, container: model.container, deviceConnector: { _ in },
            transportFactory: { _ in FakeTransport() }
        )
        model.registerPairedGrinder(id: firstID, name: "吧台磨")
        model.registerPairedGrinder(id: secondID, name: "手冲磨")

        try await model.connectGrinder(id: firstID)
        let selected = model.coordinator
        try await model.connectGrinder(id: secondID)

        XCTAssertTrue(model.coordinator === selected)
        XCTAssertTrue(model.coordinator === model.coordinator(for: firstID))
    }

    func test_connectingLaterRegisteredDefault_takesOverUnassignedProfile() async throws {
        let firstID = UUID()
        let secondID = UUID()
        model = AppModel(
            mode: .demo, container: model.container, deviceConnector: { _ in },
            transportFactory: { _ in FakeTransport() }
        )
        model.registerPairedGrinder(id: firstID, name: "模拟器")
        model.registerPairedGrinder(id: secondID, name: "真实磨豆机")
        let second = try XCTUnwrap(
            model.context.fetch(FetchDescriptor<Grinder>()).first(where: { $0.id == secondID })
        )
        LibraryStore(context: model.context).setDefaultGrinder(second)

        try await model.connectGrinder(id: firstID)
        try await model.connectGrinder(id: secondID)

        XCTAssertTrue(model.coordinator === model.coordinator(for: secondID))
        XCTAssertEqual(model.grinderName, "真实磨豆机")
    }

    func test_physicalSessionOnNonselectedGrinder_doesNotCreateRecord() async throws {
        var fakes: [UUID: FakeTransport] = [:]
        model = AppModel(
            mode: .demo, container: model.container, deviceConnector: { _ in },
            transportFactory: { id in
                let fake = FakeTransport()
                fakes[id] = fake
                return fake
            }
        )
        let firstID = UUID()
        let secondID = UUID()
        try await model.pairOnboarding(
            DiscoveredGrinder(id: firstID, name: "CRYSTAL-A12", rssi: -42), name: "吧台磨"
        )
        try await model.pairOnboarding(
            DiscoveredGrinder(id: secondID, name: "CRYSTAL-B07", rssi: -50), name: "手冲磨"
        )

        await fakes[firstID]?.simulateNotification(characteristic: .systemState, value: 1)
        try await Task.sleep(for: .milliseconds(150))
        await fakes[firstID]?.simulateNotification(characteristic: .systemState, value: 0)
        try await Task.sleep(for: .milliseconds(150))

        XCTAssertTrue(try model.context.fetch(FetchDescriptor<GrindRecord>()).isEmpty)
    }

    func test_unexpectedDisconnect_doesNotAutomaticallyReconnect() async throws {
        var fakes: [FakeTransport] = []
        model = AppModel(
            mode: .demo, container: model.container, deviceConnector: { _ in },
            transportFactory: { _ in
                let fake = FakeTransport()
                fakes.append(fake)
                return fake
            },
        )
        let id = UUID()
        try await model.pairOnboarding(
            DiscoveredGrinder(id: id, name: "CRYSTAL-A12", rssi: -42), name: "吧台磨"
        )

        await fakes[0].simulateDisconnect()
        try await Task.sleep(for: .milliseconds(400))

        XCTAssertEqual(fakes.count, 1, "没有命令或结果检查时，断连不得创建新 Transport")
        XCTAssertFalse(model.isConnected(to: id))
    }

    func test_manualReconnect_preservesCoordinatorWithFreshTransport() async throws {
        var fakes: [FakeTransport] = []
        model = AppModel(
            mode: .demo, container: model.container, deviceConnector: { _ in },
            transportFactory: { _ in
                let fake = FakeTransport()
                fakes.append(fake)
                return fake
            }
        )
        let id = UUID()
        try await model.pairOnboarding(
            DiscoveredGrinder(id: id, name: "CRYSTAL-A12", rssi: -42), name: "吧台磨"
        )
        let original = try XCTUnwrap(model.coordinator(for: id))

        await fakes[0].simulateDisconnect()
        try await Task.sleep(for: .milliseconds(50))
        try await model.connectGrinder(id: id)

        XCTAssertTrue(model.coordinator(for: id) === original)
        XCTAssertEqual(fakes.count, 2, "稳定领域会话必须使用新 Transport，而不是复用已断开的通知流")
    }

    func test_reconnectDuringPreparation_preservesReadyWithoutRewriting() async throws {
        var fakes: [FakeTransport] = []
        model = AppModel(
            mode: .demo, container: model.container, deviceConnector: { _ in },
            transportFactory: { _ in
                let fake = FakeTransport()
                fakes.append(fake)
                return fake
            }
        )
        let id = UUID()
        try await model.pairOnboarding(
            DiscoveredGrinder(id: id, name: "CRYSTAL-A12", rssi: -42), name: "吧台磨"
        )
        let parameters = GrindParameters(grind: 830, motor: 1200, feed: 88)
        let disconnected = try XCTUnwrap(model.coordinator(for: id))
        await fakes[0].setReadValues([.servoAngle: 830, .motorRPM: 1200, .feedRPM: 88])
        await disconnected.send(parameters)

        await fakes[0].simulateDisconnect()
        try await Task.sleep(for: .milliseconds(50))
        try await model.connectGrinder(id: id)

        XCTAssertEqual(fakes.count, 2)
        let reconnected = try XCTUnwrap(model.coordinator(for: id))
        XCTAssertEqual(reconnected.phase, .readyToStart(parameters))
        let writesAfterReconnect = await fakes[1].snapshotOps().filter {
            if case .write = $0 { true } else { false }
        }
        XCTAssertTrue(writesAfterReconnect.isEmpty, "恢复 ready 不得自动写入参数或启动")
    }

    func test_manualDisconnect_writesDiagnostic() async throws {
        model = AppModel(
            mode: .demo, container: model.container, deviceConnector: { _ in },
            transportFactory: { _ in FakeTransport() }
        )
        let id = UUID()
        try await model.pairOnboarding(
            DiscoveredGrinder(id: id, name: "CRYSTAL-A12", rssi: -42), name: "吧台磨"
        )

        model.disconnectGrinder(id: id)

        let exported = await model.exportDiagnostics()
        XCTAssertTrue(exported.contains("CONNECTION: manualDisconnect id=\(id.uuidString)"))
    }

    func test_manualDisconnect_doesNotAutomaticallyReconnect() async throws {
        var fakes: [FakeTransport] = []
        model = AppModel(
            mode: .demo, container: model.container, deviceConnector: { _ in },
            transportFactory: { _ in
                let fake = FakeTransport()
                fakes.append(fake)
                return fake
            },
        )
        let id = UUID()
        try await model.pairOnboarding(
            DiscoveredGrinder(id: id, name: "CRYSTAL-A12", rssi: -42), name: "吧台磨"
        )

        model.disconnectGrinder(id: id)
        try await Task.sleep(for: .milliseconds(200))

        XCTAssertFalse(model.isConnected(to: id))
        XCTAssertEqual(fakes.count, 1)
    }

    func test_foregroundAfterFailedSessionChecks_reusesConnectionForReadOnlyRecheck() async throws {
        let firstFake = FakeTransport()
        let secondFake = FakeTransport()
        let parameters = GrindParameters(grind: 830, motor: 1200, feed: 88)
        await firstFake.setReadValues([
            .systemState: 0, .servoAngle: 830, .motorRPM: 1200, .feedRPM: 88
        ])
        await secondFake.setReadFailures([.systemState])
        await secondFake.setOneShotReadValues([.systemState: 0])
        let fakes = [firstFake, secondFake]
        var transportCalls = 0
        model = AppModel(
            mode: .demo, container: model.container, deviceConnector: { _ in },
            transportFactory: { _ in
                let fake = fakes[transportCalls]
                transportCalls += 1
                return fake
            }
        )
        let id = UUID()
        model.registerPairedGrinder(id: id, name: "吧台磨")
        let profile = try XCTUnwrap(model.profile)
        let drink = try XCTUnwrap(model.drink)
        profile.grinderId = id
        model.selectProfile(profile, drink: drink)
        await model.coordinator.send(parameters)
        await model.coordinator.start()
        await firstFake.simulateNotification(characteristic: .systemState, value: 1)
        try await Task.sleep(for: .milliseconds(100))

        await firstFake.simulateDisconnect()
        try await Task.sleep(for: .milliseconds(1_000))
        XCTAssertEqual(model.coordinator.sessionResultError, "session.unconfirmed")
        await secondFake.setReadFailures([])
        await secondFake.setReadValues([.systemState: 0])

        model.setForeground(true)
        try await Task.sleep(for: .milliseconds(200))

        XCTAssertNil(model.coordinator.sessionResultError)
        XCTAssertEqual(try model.context.fetchCount(FetchDescriptor<GrindRecord>()), 1)
        XCTAssertEqual(transportCalls, 2)
    }

    func test_coldLaunchWithPairedGrinder_doesNotConnectWithoutCommand() async throws {
        var fakes: [FakeTransport] = []
        model = AppModel(
            mode: .real, container: model.container, deviceConnector: { _ in },
            transportFactory: { _ in
                let fake = FakeTransport()
                fakes.append(fake)
                return fake
            },
        )
        let id = UUID()
        model.registerPairedGrinder(id: id, name: "吧台磨")

        model.setForeground(true)
        try await Task.sleep(for: .milliseconds(250))

        XCTAssertEqual(fakes.count, 0, "冷启动和回前台不得为已配对设备自动创建 Transport")
    }

    func test_connectionTimeout_logsDeviceAndUnderlyingError() async {
        model = AppModel(
            mode: .real, container: model.container,
            deviceConnector: { _ in try await Task.sleep(for: .seconds(1)) },
            transportFactory: { _ in FakeTransport() },
            connectionTimeout: .milliseconds(20)
        )
        let id = UUID()
        model.registerPairedGrinder(id: id, name: "吧台磨")

        do {
            try await model.connectGrinder(id: id)
            XCTFail("手动连接超时必须抛出")
        } catch {
            XCTAssertEqual(error as? TransportError, .timeout)
        }

        let exported = await model.exportDiagnostics()
        XCTAssertTrue(exported.contains("[ERROR] CONNECTION: connectionTimeout id=\(id.uuidString)"))
        XCTAssertTrue(exported.contains("domain="))
        XCTAssertTrue(exported.contains("code="))
    }

    func test_manualConnectionFailure_logsUnderlyingError() async {
        model = AppModel(
            mode: .real, container: model.container,
            deviceConnector: { _ in throw TransportError.disconnected },
            transportFactory: { _ in FakeTransport() }
        )
        let id = UUID()
        model.registerPairedGrinder(id: id, name: "吧台磨")

        do {
            try await model.connectGrinder(id: id)
            XCTFail("连接失败必须原样抛出")
        } catch {}

        let exported = await model.exportDiagnostics()
        XCTAssertTrue(exported.contains("[ERROR] CONNECTION: connectionFailed id=\(id.uuidString)"))
        XCTAssertTrue(exported.contains("disconnected domain="))
        XCTAssertTrue(exported.contains("code="))
    }

    func test_deleteDuringReconnectAttempt_resetsNewAttemptTransportImmediately() async throws {
        let old = FakeTransport()
        let attempt = FakeTransport()
        var transports = [old, attempt]
        model = AppModel(
            mode: .demo, container: model.container,
            deviceConnector: { _ in },
            transportFactory: { _ in transports.removeFirst() },
        )
        let id = UUID()
        try await model.pairOnboarding(
            DiscoveredGrinder(id: id, name: "CRYSTAL-A12", rssi: -42), name: "吧台磨"
        )
        await old.reset()
        try await Task.sleep(for: .milliseconds(50))
        await attempt.setReadDelayNanos(400_000_000)
        let connection = Task { try await model.connectGrinder(id: id) }
        try await Task.sleep(for: .milliseconds(80))
        XCTAssertTrue(model.isConnecting(to: id))
        let grinder = try XCTUnwrap(model.context.fetch(FetchDescriptor<Grinder>()).first)

        XCTAssertTrue(model.deleteGrinder(grinder))
        try await Task.sleep(for: .milliseconds(20))
        let operations = await attempt.snapshotOps()

        XCTAssertTrue(operations.isEmpty, "删除必须重置正在初始化的新 Transport，不能只清理字典中的旧 Transport")
        _ = try? await connection.value
    }

    func test_deleteDuringConnectionAttempt_resetsTransportAfterLateCompletion() async throws {
        let fake = FakeTransport()
        model = AppModel(
            mode: .demo, container: model.container,
            deviceConnector: { _ in try await Task.sleep(for: .milliseconds(200)) },
            transportFactory: { _ in fake }
        )
        let id = UUID()
        let grinder = LibraryStore(context: model.context).addGrinder(id: id, name: "吧台磨")
        let connection = Task { try await model.connectGrinder(id: id) }
        try await Task.sleep(for: .milliseconds(50))
        XCTAssertTrue(model.deleteGrinder(grinder))

        _ = try? await connection.value
        let operations = await fake.snapshotOps()

        XCTAssertTrue(operations.isEmpty, "迟到初始化完成后仍必须清理已删除设备的 Transport")
    }

    func test_deleteDuringConnectionAttempt_cancelsWithoutThrowingFailure() async throws {
        model = AppModel(
            mode: .demo, container: model.container,
            deviceConnector: { _ in
                try await Task.sleep(for: .milliseconds(200))
                throw TransportError.disconnected
            },
            transportFactory: { _ in FakeTransport() }
        )
        let id = UUID()
        let grinder = LibraryStore(context: model.context).addGrinder(id: id, name: "吧台磨")
        let connection = Task { try await model.connectGrinder(id: id) }
        try await Task.sleep(for: .milliseconds(50))
        XCTAssertTrue(model.deleteGrinder(grinder))

        do {
            try await connection.value
        } catch {
            XCTFail("用户删除导致的连接取消不应作为连接失败抛给设置页或重连弹层：\(error)")
        }
    }

    func test_deleteDuringConnectionAttempt_doesNotRestoreDeletedSession() async throws {
        let fake = FakeTransport()
        model = AppModel(
            mode: .demo, container: model.container,
            deviceConnector: { _ in try await Task.sleep(for: .milliseconds(300)) },
            transportFactory: { _ in fake }
        )
        let id = UUID()
        let grinder = LibraryStore(context: model.context).addGrinder(id: id, name: "吧台磨")
        let connection = Task { try await model.connectGrinder(id: id) }
        try await Task.sleep(for: .milliseconds(80))
        XCTAssertTrue(model.isConnecting(to: id))

        XCTAssertTrue(model.deleteGrinder(grinder))
        _ = try? await connection.value

        XCTAssertNil(model.coordinator(for: id), "删除后完成的迟到连接不得重新安装已删除设备的会话")
        XCTAssertEqual(try model.context.fetchCount(FetchDescriptor<Grinder>()), 0)
    }

    func test_deleteDuringDiscoveredPair_doesNotReregisterGrinder() async throws {
        model = AppModel(
            mode: .demo, container: model.container,
            deviceConnector: { _ in try await Task.sleep(for: .milliseconds(300)) },
            transportFactory: { _ in FakeTransport() }
        )
        let device = DiscoveredGrinder(id: UUID(), name: "CRYSTAL-A12", rssi: -42)
        let grinder = LibraryStore(context: model.context).addGrinder(id: device.id, name: "吧台磨")
        let pairing = Task { try await model.pairOnboarding(device, name: "吧台磨") }
        try await Task.sleep(for: .milliseconds(80))
        XCTAssertTrue(model.isConnecting(to: device.id))

        XCTAssertTrue(model.deleteGrinder(grinder))
        _ = try? await pairing.value

        XCTAssertEqual(try model.context.fetchCount(FetchDescriptor<Grinder>()), 0, "删除后的迟到配对不得重新登记设备")
        XCTAssertNil(model.coordinator(for: device.id))
    }

    func test_deleteDuringDiscoveredPair_resetsTransportAfterLateCompletion() async throws {
        let fake = FakeTransport()
        model = AppModel(
            mode: .demo, container: model.container,
            deviceConnector: { _ in try await Task.sleep(for: .milliseconds(200)) },
            transportFactory: { _ in fake }
        )
        let device = DiscoveredGrinder(id: UUID(), name: "CRYSTAL-A12", rssi: -42)
        let grinder = LibraryStore(context: model.context).addGrinder(id: device.id, name: "吧台磨")
        let pairing = Task { try await model.pairOnboarding(device, name: "吧台磨") }
        try await Task.sleep(for: .milliseconds(50))
        XCTAssertTrue(model.deleteGrinder(grinder))

        _ = try? await pairing.value
        let operations = await fake.snapshotOps()

        XCTAssertTrue(operations.isEmpty, "迟到配对完成后仍必须清理已删除设备的 Transport")
    }

    func test_connectGrinder_exposesConnectingStateUntilInitializationFinishes() async throws {
        let id = UUID()
        model = AppModel(
            mode: .demo, container: model.container,
            deviceConnector: { _ in try await Task.sleep(for: .milliseconds(300)) },
            transportFactory: { _ in FakeTransport() }
        )
        model.registerPairedGrinder(id: id, name: "吧台磨")

        let connection = Task { try await model.connectGrinder(id: id) }
        try await Task.sleep(for: .milliseconds(80))
        XCTAssertTrue(model.isConnecting(to: id))
        try await connection.value
        XCTAssertFalse(model.isConnecting(to: id))
    }

    func test_concurrentConnectGrinder_secondCallerWaitsForSharedAttempt() async throws {
        var fakes: [FakeTransport] = []
        model = AppModel(
            mode: .demo, container: model.container,
            deviceConnector: { _ in try await Task.sleep(for: .milliseconds(300)) },
            transportFactory: { _ in
                let fake = FakeTransport()
                fakes.append(fake)
                return fake
            }
        )
        let id = UUID()
        model.registerPairedGrinder(id: id, name: "吧台磨")
        let secondCompletion = ConnectionCompletionRecorder()

        let first = Task { try await model.connectGrinder(id: id) }
        try await Task.sleep(for: .milliseconds(20))
        let second = Task { @MainActor in
            try await model.connectGrinder(id: id)
            await secondCompletion.mark()
        }
        try await Task.sleep(for: .milliseconds(50))

        let secondFinishedEarly = await secondCompletion.didFinish
        XCTAssertFalse(secondFinishedEarly, "并发调用必须等待同一次建连，而非提前返回")
        try await first.value
        try await second.value
        XCTAssertEqual(fakes.count, 1)
    }

    func test_disconnectAndReconnectOneGrinder_doesNotAffectTheOther() async throws {
        model = AppModel(
            mode: .demo, container: model.container, deviceConnector: { _ in },
            transportFactory: { _ in FakeTransport() }
        )
        let firstID = UUID()
        let secondID = UUID()
        try await model.pairOnboarding(
            DiscoveredGrinder(id: firstID, name: "CRYSTAL-A12", rssi: -42), name: "吧台磨"
        )
        try await model.pairOnboarding(
            DiscoveredGrinder(id: secondID, name: "CRYSTAL-B07", rssi: -50), name: "手冲磨"
        )

        model.disconnectGrinder(id: firstID)
        try await Task.sleep(for: .milliseconds(200))
        XCTAssertFalse(model.isConnected(to: firstID))
        XCTAssertTrue(model.isConnected(to: secondID))

        try await model.connectGrinder(id: firstID)
        XCTAssertTrue(model.isConnected(to: firstID))
        XCTAssertTrue(model.isConnected(to: secondID))
    }

    func test_sendToUnconnectedGrinder_usesItsOwnOnDemandConnection() async throws {
        let connectedID = UUID()
        let unconnectedID = UUID()
        let firstFake = FakeTransport()
        let secondFake = FakeTransport()
        for fake in [firstFake, secondFake] {
            await fake.setReadValues([.systemState: 0, .servoAngle: 830, .motorRPM: 1200, .feedRPM: 88])
        }
        let fakes = [connectedID: firstFake, unconnectedID: secondFake]
        model = AppModel(
            mode: .demo, container: model.container, deviceConnector: { _ in },
            transportFactory: { fakes[$0]! }
        )
        try await model.pairOnboarding(
            DiscoveredGrinder(id: connectedID, name: "CRYSTAL-A12", rssi: -42), name: "吧台磨"
        )
        model.registerPairedGrinder(id: unconnectedID, name: "手冲磨")
        let store = LibraryStore(context: model.context)
        let drink = store.addDrink(name: "手冲", type: .pourover)
        let profile = store.addProfile(name: "手冲配置", to: drink)
        profile.grinderId = unconnectedID

        model.selectProfile(profile, drink: drink)
        await model.coordinator.send(GrindParameters(grind: 830, motor: 1200, feed: 88))

        XCTAssertTrue(model.coordinator === model.coordinator(for: unconnectedID))
        let secondOps = await secondFake.snapshotOps()
        XCTAssertTrue(secondOps.contains(.read(.servoAngle)), "目标设备必须通过自己的新 Transport 完成预检")
        let firstWrites = await firstFake.snapshotOps().filter { if case .write = $0 { true } else { false } }
        XCTAssertTrue(firstWrites.isEmpty, "不得复用另一台磨豆机的连接发送参数")
    }

    func test_selectProfile_routesSendToItsAssignedGrinder() async throws {
        model = AppModel(
            mode: .demo, container: model.container, deviceConnector: { _ in },
            transportFactory: { _ in FakeTransport() }
        )
        let firstID = UUID()
        let secondID = UUID()
        try await model.pairOnboarding(
            DiscoveredGrinder(id: firstID, name: "CRYSTAL-A12", rssi: -42), name: "吧台磨"
        )
        try await model.pairOnboarding(
            DiscoveredGrinder(id: secondID, name: "CRYSTAL-B07", rssi: -50), name: "手冲磨"
        )
        let store = LibraryStore(context: model.context)
        let drink = store.addDrink(name: "拿铁", type: .espresso)
        let firstProfile = store.addProfile(name: "吧台配置", to: drink)
        firstProfile.grinderId = firstID
        let secondProfile = store.addProfile(name: "手冲配置", to: drink)
        secondProfile.grinderId = secondID

        model.selectProfile(firstProfile, drink: drink)
        XCTAssertTrue(model.coordinator === model.coordinator(for: firstID))
        model.selectProfile(secondProfile, drink: drink)
        XCTAssertTrue(model.coordinator === model.coordinator(for: secondID))
    }

    func test_pairingNewGrinder_offersOnlyCurrentlyUnassignedProfiles() async throws {
        model = AppModel(
            mode: .demo, container: model.container, deviceConnector: { _ in },
            transportFactory: { _ in FakeTransport() }
        )
        let firstID = UUID()
        try await model.pairOnboarding(
            DiscoveredGrinder(id: firstID, name: "CRYSTAL-A12", rssi: -42), name: "吧台磨"
        )
        let store = LibraryStore(context: model.context)
        for profile in try model.context.fetch(FetchDescriptor<GrindProfile>()) {
            profile.grinderId = firstID
        }
        try model.context.save()
        let drink = store.addDrink(name: "拿铁", type: .espresso)
        store.addProfile(name: "已关联", to: drink)
        let unassigned = store.addProfile(name: "未关联", to: drink)
        unassigned.grinderId = nil
        let secondID = UUID()

        try await model.pairOnboarding(
            DiscoveredGrinder(id: secondID, name: "CRYSTAL-B07", rssi: -50), name: "手冲磨"
        )

        XCTAssertEqual(model.profileAssociationOffer?.grinderID, secondID)
        XCTAssertEqual(model.profileAssociationOffer?.profileCount, 1)
        XCTAssertEqual(unassigned.grinderId, nil, "出现提醒本身不得修改配置")
    }

    func test_deferredPairing_doesNotPublishAssociationOfferBeforeSheetDismiss() async throws {
        let id = UUID()

        try await model.pairOnboarding(
            DiscoveredGrinder(id: id, name: "CRYSTAL-A12", rssi: -42),
            name: "吧台磨", deferAssociationOffer: true
        )

        XCTAssertNil(model.profileAssociationOffer)
    }

    func test_publishDeferredAssociationOffer_presentsPendingOffer() async throws {
        let id = UUID()
        try await model.pairOnboarding(
            DiscoveredGrinder(id: id, name: "CRYSTAL-A12", rssi: -42),
            name: "吧台磨", deferAssociationOffer: true
        )

        model.publishDeferredProfileAssociationOffer()

        XCTAssertEqual(model.profileAssociationOffer?.grinderID, id)
    }

    func test_dismissProfileAssociationOffer_keepsProfilesUnassigned() async throws {
        model = AppModel(
            mode: .demo, container: model.container, deviceConnector: { _ in },
            transportFactory: { _ in FakeTransport() }
        )
        try await model.pairOnboarding(
            DiscoveredGrinder(id: UUID(), name: "CRYSTAL-A12", rssi: -42), name: "吧台磨"
        )
        XCTAssertNotNil(model.profileAssociationOffer)

        model.dismissProfileAssociationOffer()

        XCTAssertNil(model.profileAssociationOffer)
        let profiles = try model.context.fetch(FetchDescriptor<GrindProfile>())
        XCTAssertTrue(profiles.allSatisfy { $0.grinderId == nil }, "暂不关联不得隐式修改配置")
    }

    func test_acceptedAssociationForCurrentProfile_survivesSubsequentSave() async throws {
        let id = UUID()
        try await model.pairOnboarding(
            DiscoveredGrinder(id: id, name: "CRYSTAL-A12", rssi: -42), name: "吧台磨"
        )

        model.acceptProfileAssociationOffer()
        model.saveConfig()

        XCTAssertEqual(model.profile.grinderId, id, "接受关联后，当前配置的旧编辑草稿不得在下一次保存时撤销关联")
    }

    func test_acceptProfileAssociationOffer_assignsOnlyUnassignedWithoutChangingDefault() async throws {
        model = AppModel(
            mode: .demo, container: model.container, deviceConnector: { _ in },
            transportFactory: { _ in FakeTransport() }
        )
        let firstID = UUID()
        try await model.pairOnboarding(
            DiscoveredGrinder(id: firstID, name: "CRYSTAL-A12", rssi: -42), name: "吧台磨"
        )
        let store = LibraryStore(context: model.context)
        for profile in try model.context.fetch(FetchDescriptor<GrindProfile>()) {
            profile.grinderId = firstID
        }
        let drink = store.addDrink(name: "拿铁", type: .espresso)
        let assigned = store.addProfile(name: "已关联", to: drink)
        let unassigned = store.addProfile(name: "未关联", to: drink)
        unassigned.grinderId = nil
        let secondID = UUID()
        try await model.pairOnboarding(
            DiscoveredGrinder(id: secondID, name: "CRYSTAL-B07", rssi: -50), name: "手冲磨"
        )

        model.acceptProfileAssociationOffer()

        XCTAssertEqual(unassigned.grinderId, secondID)
        XCTAssertEqual(assigned.grinderId, firstID, "已关联其他设备的配置完全不变")
        let grinders = try model.context.fetch(FetchDescriptor<Grinder>())
        XCTAssertEqual(grinders.filter(\.isDefault).map(\.id), [firstID], "接受关联不改变默认设备")
        XCTAssertNil(model.profileAssociationOffer)
    }

    func test_saveConfig_reassignsOnlyCurrentProfile() async throws {
        model = AppModel(
            mode: .demo, container: model.container, deviceConnector: { _ in },
            transportFactory: { _ in FakeTransport() }
        )
        let firstID = UUID()
        let secondID = UUID()
        try await model.pairOnboarding(
            DiscoveredGrinder(id: firstID, name: "CRYSTAL-A12", rssi: -42), name: "吧台磨"
        )
        try await model.pairOnboarding(
            DiscoveredGrinder(id: secondID, name: "CRYSTAL-B07", rssi: -50), name: "手冲磨"
        )
        let store = LibraryStore(context: model.context)
        let drink = store.addDrink(name: "拿铁", type: .espresso)
        let current = store.addProfile(name: "当前配置", to: drink)
        current.grinderId = firstID
        let other = store.addProfile(name: "其他配置", to: drink)
        other.grinderId = firstID
        model.selectProfile(current, drink: drink)
        model.editState.editingGrinderID = secondID

        XCTAssertEqual(current.grinderId, firstID, "修改草稿本身不得落库")
        model.saveConfig()

        XCTAssertEqual(current.grinderId, secondID)
        XCTAssertEqual(other.grinderId, firstID)
    }

    func test_pairingSecondGrinder_keepsBothDevicesConnectedIndependently() async throws {
        var fakes: [UUID: FakeTransport] = [:]
        model = AppModel(
            mode: .demo, container: model.container, deviceConnector: { _ in },
            transportFactory: { id in
                let fake = FakeTransport()
                fakes[id] = fake
                return fake
            }
        )
        let first = DiscoveredGrinder(id: UUID(), name: "CRYSTAL-A12", rssi: -42)
        let second = DiscoveredGrinder(id: UUID(), name: "CRYSTAL-B07", rssi: -50)

        try await model.pairOnboarding(first, name: "吧台磨")
        try await model.pairOnboarding(second, name: "手冲磨")

        XCTAssertTrue(model.isConnected(to: first.id))
        XCTAssertTrue(model.isConnected(to: second.id))
        XCTAssertFalse(fakes[first.id] === fakes[second.id], "每台设备必须有独立 transport 和串行写队列")
    }

    func test_failedOnboardingPair_showsErrorWithoutRegisteringDevice() async {
        enum Failure: Error { case connection }
        model = AppModel(mode: .demo, container: model.container, deviceConnector: { _ in
            throw Failure.connection
        })
        let device = DiscoveredGrinder(id: UUID(), name: "CRYSTAL-A12", rssi: -42)

        do {
            try await model.pairOnboarding(device, name: "厨房磨豆机")
            XCTFail("连接失败不应完成配对")
        } catch {}

        XCTAssertEqual(model.connectionError, "error.connect")
        XCTAssertEqual(try model.context.fetchCount(FetchDescriptor<Grinder>()), 0)
    }

    func test_manualReconnectFailure_recordsReasonWithoutGlobalAlert() async {
        enum Failure: Error { case connection }
        let id = UUID()
        model = AppModel(mode: .demo, container: model.container, deviceConnector: { _ in
            throw Failure.connection
        })
        model.registerPairedGrinder(id: id, name: "吧台磨")

        await model.reconnectGrinder(id: id)

        XCTAssertEqual(model.reconnectErrors[id], "error.connect")
        XCTAssertNil(model.connectionError)
    }

    func test_connectionErrorKey_bluetoothUnavailableUsesBluetoothMessage() {
        XCTAssertEqual(model.connectionErrorKey(for: TransportError.bluetoothUnavailable), "error.bluetooth")
    }

    func test_settingsPairingFailure_doesNotSetGlobalConnectionError() async {
        enum Failure: Error { case connection }
        model = AppModel(mode: .demo, container: model.container, deviceConnector: { _ in
            throw Failure.connection
        })
        let device = DiscoveredGrinder(id: UUID(), name: "CRYSTAL-A12", rssi: -42)

        do {
            try await model.pairOnboarding(
                device, name: "厨房磨豆机", deferAssociationOffer: true, reportsGlobalError: false
            )
            XCTFail("连接失败不应完成配对")
        } catch {}

        XCTAssertNil(model.connectionError)
    }

    func test_hungOnboardingInitialization_timesOutAndClearsConnectingState() async throws {
        // 两次尝试各自独立的挂起 transport：共享 fake 会被首次超时后的 reset 清掉延迟注入。
        var remaining: [FakeTransport] = []
        for _ in 0..<2 {
            let fake = FakeTransport()
            await fake.setReadDelayNanos(1_000_000_000)
            remaining.append(fake)
        }
        model = AppModel(
            mode: .demo, container: model.container,
            deviceConnector: { _ in },
            transportFactory: { _ in remaining.isEmpty ? FakeTransport() : remaining.removeFirst() },
            connectionTimeout: .milliseconds(20), connectRetryDelay: .zero
        )
        let device = DiscoveredGrinder(id: UUID(), name: "CRYSTAL-A12", rssi: -42)

        let pairing = Task { try await model.pairOnboarding(device, name: "吧台磨") }
        do {
            try await pairing.value
            XCTFail("初始化无响应必须在连接超时内失败")
        } catch {
            XCTAssertEqual(error as? TransportError, .timeout)
        }
        XCTAssertFalse(model.isConnecting(to: device.id))
    }

    func test_repeatedConnectToSameDiscoveredGrinder_startsOnlyOnePairing() async throws {
        var connectionCalls = 0
        model = AppModel(
            mode: .demo, container: model.container,
            deviceConnector: { _ in
                connectionCalls += 1
                try await Task.sleep(for: .milliseconds(100))
            },
            transportFactory: { _ in FakeTransport() }
        )
        let device = DiscoveredGrinder(id: UUID(), name: "CRYSTAL-A12", rssi: -42)

        model.connect(to: device)
        model.connect(to: device)
        try await Task.sleep(for: .milliseconds(250))

        XCTAssertEqual(connectionCalls, 1, "同一设备配对中重复点击只能发起一次连接")
        XCTAssertTrue(model.isConnected(to: device.id))
    }

    func test_concurrentPairOnboarding_secondCallerWaitsForSharedAttempt() async throws {
        var fakes: [FakeTransport] = []
        model = AppModel(
            mode: .demo, container: model.container,
            deviceConnector: { _ in try await Task.sleep(for: .milliseconds(300)) },
            transportFactory: { _ in
                let fake = FakeTransport()
                fakes.append(fake)
                return fake
            }
        )
        let device = DiscoveredGrinder(id: UUID(), name: "CRYSTAL-A12", rssi: -42)
        let secondCompletion = ConnectionCompletionRecorder()

        let first = Task { try await model.pairOnboarding(device, name: "吧台磨") }
        try await Task.sleep(for: .milliseconds(20))
        let second = Task { @MainActor in
            try await model.pairOnboarding(device, name: "吧台磨")
            await secondCompletion.mark()
        }
        try await Task.sleep(for: .milliseconds(50))

        let secondFinishedEarly = await secondCompletion.didFinish
        XCTAssertFalse(secondFinishedEarly, "重复配对必须等待同一次完整初始化与登记")
        try await first.value
        try await second.value
        XCTAssertEqual(fakes.count, 1)
        XCTAssertEqual(try model.context.fetchCount(FetchDescriptor<Grinder>()), 1)
    }

    func test_pairDuringManualConnection_registersAfterSharedAttempt() async throws {
        model = AppModel(
            mode: .demo, container: model.container,
            deviceConnector: { _ in try await Task.sleep(for: .milliseconds(200)) },
            transportFactory: { _ in FakeTransport() }
        )
        let device = DiscoveredGrinder(id: UUID(), name: "CRYSTAL-A12", rssi: -42)

        let connection = Task { try await model.connectGrinder(id: device.id) }
        try await Task.sleep(for: .milliseconds(20))
        try await model.pairOnboarding(device, name: "吧台磨")
        try await connection.value

        XCTAssertEqual(try model.context.fetchCount(FetchDescriptor<Grinder>()), 1)
    }

    func test_deleteDuringManualConnectionWithWaitingPair_doesNotReregisterGrinder() async throws {
        model = AppModel(
            mode: .demo, container: model.container,
            deviceConnector: { _ in try await Task.sleep(for: .milliseconds(200)) },
            transportFactory: { _ in FakeTransport() }
        )
        let device = DiscoveredGrinder(id: UUID(), name: "CRYSTAL-A12", rssi: -42)
        model.registerPairedGrinder(id: device.id, name: "吧台磨")
        let grinder = try XCTUnwrap(model.context.fetch(FetchDescriptor<Grinder>()).first)

        let connection = Task { try await model.connectGrinder(id: device.id) }
        try await Task.sleep(for: .milliseconds(20))
        let pairing = Task { try await model.pairOnboarding(device, name: "吧台磨") }
        try await Task.sleep(for: .milliseconds(20))
        XCTAssertTrue(model.deleteGrinder(grinder))
        try? await connection.value
        try? await pairing.value

        XCTAssertEqual(try model.context.fetchCount(FetchDescriptor<Grinder>()), 0)
        XCTAssertNil(model.coordinator(for: device.id))
    }

    func test_failedOnboardingPair_resetsAttemptTransport() async throws {
        var allFakes: [FakeTransport] = []
        for _ in 0..<2 {
            let fake = FakeTransport()
            await fake.setReadFailures([.systemState])
            allFakes.append(fake)
        }
        var remaining = allFakes
        model = AppModel(
            mode: .demo, container: model.container,
            deviceConnector: { _ in },
            transportFactory: { _ in remaining.isEmpty ? FakeTransport() : remaining.removeFirst() },
            connectRetryDelay: .zero
        )
        let device = DiscoveredGrinder(id: UUID(), name: "CRYSTAL-A12", rssi: -42)

        do {
            try await model.pairOnboarding(device, name: "吧台磨")
            XCTFail("两次尝试初始化都失败必须抛出")
        } catch {}

        for (index, fake) in allFakes.enumerated() {
            let operations = await fake.snapshotOps()
            XCTAssertTrue(operations.isEmpty, "第 \(index + 1) 次配对失败必须主动重置本次 transport，清理挂起订阅和读状态")
        }
    }

    func test_failedOnboardingRetry_usesFreshSession() async throws {
        var attempts = 0
        model = AppModel(
            mode: .demo, container: model.container,
            deviceConnector: { _ in
                attempts += 1
                if attempts <= 2 { throw TransportError.disconnected }
            },
            connectRetryDelay: .zero
        )
        let previous = model.coordinator
        let device = DiscoveredGrinder(id: UUID(), name: "CRYSTAL-A12", rssi: -42)

        do {
            try await model.pairOnboarding(device, name: "吧台磨")
            XCTFail("首次配对两次尝试都失败必须抛出")
        } catch {}
        try await model.pairOnboarding(device, name: "吧台磨")

        XCTAssertFalse(model.coordinator === previous, "失败后的重试必须创建新的会话，不能复用已关闭的通知流")
    }

    private func startTwoStepRunAndReachWait(fake: FakeTransport, id: UUID) async throws -> Grinder {
        model = AppModel(
            mode: .demo, container: model.container, deviceConnector: { _ in },
            transportFactory: { _ in fake }
        )
        try await model.pairOnboarding(
            DiscoveredGrinder(id: id, name: "CRYSTAL-A12", rssi: -42), name: "吧台磨"
        )
        model.acceptProfileAssociationOffer()
        let plan = try XCTUnwrap(GrindStepPlan(steps: [
            GrindStep(grind: 20, motor: 1100, feed: 60),
            GrindStep(grind: 50, motor: 1200, feed: 70)
        ]))
        model.editState.editingStepPlan = plan
        XCTAssertTrue(model.beginCurrentProfilePreparation())
        await fake.setReadValues([.systemState: 0, .servoAngle: 20, .motorRPM: 1100, .feedRPM: 60])
        await fake.setOneShotReadValues([.servoAngle: 0])
        await model.coordinator.synchronizePreparedParameters()
        await fake.simulateNotification(characteristic: .systemState, value: 1)
        await fake.simulateNotification(characteristic: .systemState, value: 0)
        try await Task.sleep(for: .milliseconds(100))
        await model.coordinator.start()
        await fake.simulateNotification(characteristic: .systemState, value: 1)
        try await Task.sleep(for: .milliseconds(100))
        await fake.simulateNotification(characteristic: .systemState, value: 0)
        try await Task.sleep(for: .milliseconds(100))
        return try XCTUnwrap(model.context.fetch(FetchDescriptor<Grinder>()).first)
    }
}

private actor ConnectionCompletionRecorder {
    private(set) var didFinish = false
    func mark() { didFinish = true }
}

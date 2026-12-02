import XCTest
import SwiftData
import GrinderBLE
@testable import BochoyGrinder

/// M2c 配对登记：连接成功登记的磨豆机去重保存，供设置页管理与解绑。
@MainActor
final class PairedGrinderTests: XCTestCase {

    private var model: AppModel!

    override func setUpWithError() throws {
        let container = try ModelContainer(
            for: Drink.self, GrindProfile.self, GrindRecord.self, Bean.self, Grinder.self,
            configurations: ModelConfiguration(isStoredInMemoryOnly: true)
        )
        model = AppModel(mode: .demo, container: container)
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

    func test_unbindConnectedGrinder_disconnectsWithoutReconnecting() async throws {
        var fakes: [FakeTransport] = []
        model = AppModel(
            mode: .demo, container: model.container, deviceConnector: { _ in },
            transportFactory: { _ in
                let fake = FakeTransport()
                fakes.append(fake)
                return fake
            },
            reconnectDelay: { _ in .milliseconds(10) }
        )
        let id = UUID()
        try await model.pairOnboarding(
            DiscoveredGrinder(id: id, name: "CRYSTAL-A12", rssi: -42), name: "吧台磨"
        )
        let grinder = try XCTUnwrap(model.context.fetch(FetchDescriptor<Grinder>()).first)

        model.unpairGrinder(grinder)
        try await Task.sleep(for: .milliseconds(250))

        XCTAssertFalse(model.isConnected(to: id))
        XCTAssertEqual(fakes.count, 1)
        XCTAssertTrue(try model.context.fetch(FetchDescriptor<Grinder>()).isEmpty)
    }

    func test_realTransport_stopScan_writesSharedDiagnostics() async {
        model = AppModel(mode: .real, container: model.container)

        model.stopScan()

        let exported = await model.exportDiagnostics()
        XCTAssertTrue(exported.contains("[INFO] SCAN: stopped"), "真实 transport 必须使用 AppModel 的同一份日志")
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
        let fake = FakeTransport()
        await fake.setReadFailures([.systemState])
        model = AppModel(
            mode: .demo, container: model.container,
            deviceConnector: { _ in }, transportFactory: { _ in fake }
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

    func test_unexpectedDisconnect_automaticallyReconnectsAndRereadsIdleState() async throws {
        var fakes: [FakeTransport] = []
        model = AppModel(
            mode: .demo, container: model.container, deviceConnector: { _ in },
            transportFactory: { _ in
                let fake = FakeTransport()
                fakes.append(fake)
                return fake
            },
            reconnectDelay: { _ in .milliseconds(10) }
        )
        let id = UUID()
        try await model.pairOnboarding(
            DiscoveredGrinder(id: id, name: "CRYSTAL-A12", rssi: -42), name: "吧台磨"
        )

        await fakes[0].reset()
        try await Task.sleep(for: .milliseconds(400))

        XCTAssertEqual(fakes.count, 2, "断线后必须创建新的 transport，不能复用已关闭的通知流")
        XCTAssertTrue(model.isConnected(to: id))
        XCTAssertEqual(model.coordinator(for: id)?.systemState, .idle, "重连后重新初始化和读取状态")
    }

    func test_reconnectDuringPreparation_requiresManualRetryToResendSameSnapshot() async throws {
        var fakes: [FakeTransport] = []
        model = AppModel(
            mode: .demo, container: model.container, deviceConnector: { _ in },
            transportFactory: { _ in
                let fake = FakeTransport()
                fakes.append(fake)
                return fake
            },
            reconnectDelay: { _ in .milliseconds(10) }
        )
        let id = UUID()
        try await model.pairOnboarding(
            DiscoveredGrinder(id: id, name: "CRYSTAL-A12", rssi: -42), name: "吧台磨"
        )
        let parameters = GrindParameters(grind: 830, motor: 1200, feed: 88)
        let disconnected = try XCTUnwrap(model.coordinator(for: id))
        await fakes[0].setReadValues([.servoAngle: 830, .motorRPM: 1200, .feedRPM: 88])
        await disconnected.send(parameters, localCountdownSeconds: 14.5)

        await fakes[0].reset()
        try await Task.sleep(for: .milliseconds(400))

        XCTAssertEqual(fakes.count, 2)
        let reconnected = try XCTUnwrap(model.coordinator(for: id))
        XCTAssertFalse(reconnected === disconnected)
        XCTAssertEqual(reconnected.pushedParameters, parameters)
        XCTAssertEqual(reconnected.pushedCountdownSeconds, 14.5)
        guard case .failure = reconnected.phase else {
            return XCTFail("重连后必须等待手动重新同步，不能直接恢复可启动状态")
        }
        let writesBeforeRetry = await fakes[1].snapshotOps().filter {
            if case .write = $0 { true } else { false }
        }
        XCTAssertTrue(writesBeforeRetry.isEmpty, "重连和恢复准备快照不得自动写入参数或启动")

        await fakes[1].setReadValues([.servoAngle: 830, .motorRPM: 1200, .feedRPM: 88])
        await reconnected.retryPreparation()
        await fakes[1].simulateNotification(characteristic: .systemState, value: 1)
        await fakes[1].simulateNotification(characteristic: .systemState, value: 0)
        try await Task.sleep(for: .milliseconds(100))

        XCTAssertEqual(reconnected.phase, .readyToStart(parameters))
        XCTAssertEqual(reconnected.pushedCountdownSeconds, 14.5)
        let retriedWrites = await fakes[1].snapshotOps().compactMap { operation -> FakeTransport.Op? in
            guard case .write = operation else { return nil }
            return operation
        }
        XCTAssertEqual(retriedWrites, [
            .write(.targetAngle, 830), .write(.bootSign, 5),
            .write(.motorRPM, 1200), .write(.feedRPM, 88)
        ])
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
            reconnectDelay: { _ in .milliseconds(10) }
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

    func test_reconnectLifecycle_logsAttemptsFailuresAndSuccess() async throws {
        var fakes: [FakeTransport] = []
        var connectionCalls = 0
        model = AppModel(
            mode: .demo, container: model.container,
            deviceConnector: { _ in
                connectionCalls += 1
                if connectionCalls == 2 { throw TransportError.disconnected }
            },
            transportFactory: { _ in
                let fake = FakeTransport()
                fakes.append(fake)
                return fake
            },
            reconnectDelay: { _ in .milliseconds(10) }
        )
        let id = UUID()
        try await model.pairOnboarding(
            DiscoveredGrinder(id: id, name: "CRYSTAL-A12", rssi: -42), name: "吧台磨"
        )

        await fakes[0].reset()
        try await Task.sleep(for: .milliseconds(500))

        let exported = await model.exportDiagnostics()
        XCTAssertTrue(exported.contains("[INFO] RECONNECT: scheduled id=\(id.uuidString) attempt=0"))
        XCTAssertTrue(exported.contains("[INFO] RECONNECT: started id=\(id.uuidString) attempt=0"))
        XCTAssertTrue(exported.contains("[ERROR] RECONNECT: failed id=\(id.uuidString)"))
        XCTAssertTrue(exported.contains("disconnected domain="))
        XCTAssertTrue(exported.contains("code="))
        XCTAssertTrue(exported.contains("[INFO] RECONNECT: succeeded id=\(id.uuidString)"))
    }

    func test_reconnectFailure_retriesWithNextBackoffAttempt() async throws {
        var fakes: [FakeTransport] = []
        var connectionCalls = 0
        var delays: [Int] = []
        model = AppModel(
            mode: .demo, container: model.container,
            deviceConnector: { _ in
                connectionCalls += 1
                if connectionCalls == 2 { throw TransportError.disconnected }
            },
            transportFactory: { _ in
                let fake = FakeTransport()
                fakes.append(fake)
                return fake
            },
            reconnectDelay: { attempt in
                delays.append(attempt)
                return .milliseconds(10)
            }
        )
        let id = UUID()
        try await model.pairOnboarding(
            DiscoveredGrinder(id: id, name: "CRYSTAL-A12", rssi: -42), name: "吧台磨"
        )

        await fakes[0].reset()
        try await Task.sleep(for: .milliseconds(500))

        XCTAssertEqual(connectionCalls, 3)
        XCTAssertEqual(delays, [0, 1])
        XCTAssertTrue(model.isConnected(to: id))
    }

    func test_backgroundDisconnect_waitsForForegroundBeforeReconnecting() async throws {
        var fakes: [FakeTransport] = []
        model = AppModel(
            mode: .demo, container: model.container, deviceConnector: { _ in },
            transportFactory: { _ in
                let fake = FakeTransport()
                fakes.append(fake)
                return fake
            },
            reconnectDelay: { _ in .milliseconds(10) }
        )
        let id = UUID()
        try await model.pairOnboarding(
            DiscoveredGrinder(id: id, name: "CRYSTAL-A12", rssi: -42), name: "吧台磨"
        )
        model.setForeground(false)

        await fakes[0].reset()
        try await Task.sleep(for: .milliseconds(150))
        XCTAssertEqual(fakes.count, 1)

        model.setForeground(true)
        try await Task.sleep(for: .milliseconds(250))
        XCTAssertEqual(fakes.count, 2)
        XCTAssertTrue(model.isConnected(to: id))
    }

    func test_coldLaunchWithPairedGrinder_automaticallyConnectsWithoutManualTap() async throws {
        var fakes: [FakeTransport] = []
        model = AppModel(
            mode: .real, container: model.container, deviceConnector: { _ in },
            transportFactory: { _ in
                let fake = FakeTransport()
                fakes.append(fake)
                return fake
            },
            reconnectDelay: { _ in .milliseconds(10) }
        )
        let id = UUID()
        model.registerPairedGrinder(id: id, name: "吧台磨")

        model.setForeground(true)
        try await Task.sleep(for: .milliseconds(250))

        XCTAssertTrue(model.isConnected(to: id))
        XCTAssertEqual(fakes.count, 1)
    }

    func test_hungColdLaunchConnection_timesOutAndRequestsManualPrompt() async throws {
        model = AppModel(
            mode: .real, container: model.container,
            deviceConnector: { _ in try await Task.sleep(for: .seconds(1)) },
            transportFactory: { _ in FakeTransport() },
            reconnectDelay: { _ in .milliseconds(10) },
            reconnectWindow: .milliseconds(80),
            connectionTimeout: .milliseconds(20)
        )
        let id = UUID()
        model.registerPairedGrinder(id: id, name: "吧台磨")

        model.setForeground(true)
        try await Task.sleep(for: .milliseconds(180))

        XCTAssertTrue(model.automaticReconnectTimedOut)
        XCTAssertFalse(model.isConnecting(to: id))
    }

    func test_reconnectWindowTimeout_logsManualPrompt() async {
        model = AppModel(
            mode: .real, container: model.container,
            deviceConnector: { _ in try await Task.sleep(for: .seconds(1)) },
            transportFactory: { _ in FakeTransport() },
            reconnectDelay: { _ in .milliseconds(10) },
            reconnectWindow: .milliseconds(80),
            connectionTimeout: .milliseconds(20)
        )
        let id = UUID()
        model.registerPairedGrinder(id: id, name: "吧台磨")

        model.setForeground(true)
        try? await Task.sleep(for: .milliseconds(180))

        let exported = await model.exportDiagnostics()
        XCTAssertTrue(exported.contains("[ERROR] RECONNECT: windowTimedOut id=\(id.uuidString) manualPrompt=true"))
    }

    func test_connectionTimeout_logsDeviceAndUnderlyingError() async {
        model = AppModel(
            mode: .real, container: model.container,
            deviceConnector: { _ in try await Task.sleep(for: .seconds(1)) },
            transportFactory: { _ in FakeTransport() },
            reconnectDelay: { _ in .milliseconds(10) },
            reconnectWindow: .milliseconds(80),
            connectionTimeout: .milliseconds(20)
        )
        let id = UUID()
        model.registerPairedGrinder(id: id, name: "吧台磨")

        model.setForeground(true)
        try? await Task.sleep(for: .milliseconds(180))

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

    func test_selectProfileWithUnconnectedGrinder_doesNotReuseAnotherConnection() async throws {
        var firstFake: FakeTransport?
        model = AppModel(
            mode: .demo, container: model.container, deviceConnector: { _ in },
            transportFactory: { _ in
                let fake = FakeTransport()
                if firstFake == nil { firstFake = fake }
                return fake
            }
        )
        let connectedID = UUID()
        try await model.pairOnboarding(
            DiscoveredGrinder(id: connectedID, name: "CRYSTAL-A12", rssi: -42), name: "吧台磨"
        )
        let unconnectedID = UUID()
        model.registerPairedGrinder(id: unconnectedID, name: "手冲磨")
        let store = LibraryStore(context: model.context)
        let drink = store.addDrink(name: "手冲", type: .pourover)
        let profile = store.addProfile(name: "手冲配置", to: drink)
        profile.grinderId = unconnectedID

        model.selectProfile(profile, drink: drink)
        await model.coordinator.send(GrindParameters(grind: 800, motor: 1000, feed: 80))

        XCTAssertFalse(model.coordinator.isConnected)
        let fake = try XCTUnwrap(firstFake)
        let ops = await fake.snapshotOps()
        XCTAssertFalse(ops.contains { if case .write = $0 { true } else { false } })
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
}

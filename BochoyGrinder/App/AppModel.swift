import Foundation
import SwiftData
import GrinderBLE

/// 磨豆机名称的可变盒子：让 contextProvider 在 self 完整初始化前即可捕获。
@MainActor
final class GrinderNameBox {
    var value = ""
}

/// 装配：磁盘 SwiftData（M2a）+ 可替换传输层。
/// - demo：FakeTransport + 演示设备脚本（模拟器默认，用于无硬件演示）。
/// - real：CoreBluetoothTransport（真机默认，连接 Mac 模拟器或真实磨豆机）。
/// 当前配置的建档快照上下文：随 selectProfile / 保存 / 关联豆子更新。
@MainActor
final class SessionConfigBox {
    var configId: UUID?
    var configName = ""
    var drinkName = ""
    var bagIds: [UUID] = []
    var bagNames: [String] = []
    var referenceDose: Double?
}

struct ProfileAssociationOffer: Identifiable, Equatable {
    let grinderID: UUID
    let grinderName: String
    let profileCount: Int

    var id: UUID { grinderID }
}

@MainActor
@Observable
final class AppModel {

    enum Mode {
        case demo, real

        static var `default`: Mode {
            #if targetEnvironment(simulator)
            .demo
            #else
            .real
            #endif
        }
    }

    let mode: Mode
    let container: ModelContainer
    let context: ModelContext
    let controlPreferences: GrinderControlPreferenceStore
    let languagePreferences: LanguagePreferenceStore
    let transport: any GATTTransport
    private let diagnostics = DiagnosticLog()
    private(set) var coordinator: GrindSessionCoordinator
    private var quickCaptureSession: GrindSessionCoordinator?
    var quickCaptureRecord: GrindRecord? { quickCaptureSession?.completedRecord }
    var showsQuickCapture: Bool { quickCaptureSession?.showsQuickCapture == true }
    func dismissQuickCapture() {
        quickCaptureSession?.showsQuickCapture = false
        quickCaptureSession = nil
        quickCaptureSession = connections.values.first { $0.showsQuickCapture }
    }
    func exportDiagnostics() async -> String { await diagnostics.export() }
    private(set) var editState: GrindProfileEditState
    var grinderName: String { nameBox.value }
    var isAppControlDisabled: Bool {
        get { controlPreferences.isAppControlDisabled }
        set { controlPreferences.isAppControlDisabled = newValue }
    }
    var appLanguage: AppLanguage {
        get { languagePreferences.appLanguage }
        set { languagePreferences.appLanguage = newValue }
    }
    private let nameBox: GrinderNameBox

    // 真实模式：扫描与连接
    private(set) var discoveredGrinders: [DiscoveredGrinder] = []
    private(set) var profileAssociationOffer: ProfileAssociationOffer?
    private(set) var deferredAssociationOffer: ProfileAssociationOffer?
    private(set) var isScanning = false
    private(set) var connectingGrinderIDs: Set<UUID> = []
    var canStartScan: Bool { !isScanning }
    var connectionError: String?
    private(set) var reconnectErrors: [UUID: String] = [:]
    private(set) var toastMessage: String?
    private var toastTask: Task<Void, Never>?

    private let realTransport: CoreBluetoothTransport?
    private let deviceConnector: ((UUID) async throws -> Void)?
    private let transportFactory: ((UUID) -> any GATTTransport)?
    private let connectionTimeout: Duration
    private let connectRetryDelay: Duration
    private var connections: [UUID: GrindSessionCoordinator] = [:]
    private var transports: [UUID: any GATTTransport] = [:]
    private var connectionTasks: [UUID: Task<Void, Error>] = [:]
    private var connectionAttemptIDs: [UUID: UUID] = [:]
    private var connectionAttemptTransports: [UUID: any GATTTransport] = [:]
    private var demoDevice: DemoGrinderDevice?
    private var demoDevices: [UUID: DemoGrinderDevice] = [:]
    private var didInjectReadyDisconnect = false
    private var usesPrimaryDemo: Bool {
        mode == .demo && deviceConnector == nil && transportFactory == nil
            && !CommandLine.arguments.contains("-ui-testing-onboarding")
            && !CommandLine.arguments.contains("-ui-testing-multiple-grinders")
    }
    private let multiStepDelay = MultiStepTiming.nextStepDelay(arguments: CommandLine.arguments)
    private var scanTask: Task<Void, Never>?
    private(set) var drink: Drink!
    private(set) var profile: GrindProfile!
    let sessionConfig = SessionConfigBox()

    var currentTitle: String {
        guard let drink, let profile else { return "" }
        return "\(drink.name) · \(profile.name)"
    }

    /// 切换当前配置：编辑区载入新配置的已保存值（Dirty 自然清零），会话上下文同步。
    func selectProfile(_ newProfile: GrindProfile, drink newDrink: Drink) {
        profile = newProfile
        drink = newDrink
        if let grinderID = newProfile.grinderId {
            if connections[grinderID] == nil {
                let config = sessionConfig
                let box = nameBox
                connections[grinderID] = GrindSessionCoordinator(
                    transport: nil, modelContext: context,
                    contextProvider: {
                        RecordFactory.ConfigContext(
                            configId: config.configId, configName: config.configName,
                            drinkName: config.drinkName,
                            bagIds: config.bagIds, bagNames: config.bagNames, grinderName: box.value,
                            referenceDose: config.referenceDose
                        )
                    },
                    controlPreferences: controlPreferences, diagnostics: diagnostics,
                    stepDelay: multiStepDelay
                )
            }
            if let selected = connections[grinderID] {
                observeDisconnects(selected, id: grinderID)
                coordinator = selected
            }
            let grinders = (try? context.fetch(FetchDescriptor<Grinder>())) ?? []
            let selectedName = grinders.first(where: { $0.id == grinderID })?.name ?? ""
            connections[grinderID]?.deviceName = selectedName
            nameBox.value = selectedName
        }
        let firstStep = GrindStep(
            grind: UInt16(newProfile.grind),
            motor: UInt16(newProfile.motor),
            feed: UInt16(newProfile.feed)
        )
        let stepPlan = GrindStepPlan(steps: newProfile.steps) ?? GrindStepPlan(first: firstStep)
        editState = GrindProfileEditState(
            savedStepPlan: stepPlan, savedDose: newProfile.dose, savedGrinderID: newProfile.grinderId
        )
        refreshSessionConfig()
    }

    func reselectCurrent() {
        if let selection = try? SeedData.selectCurrent(in: context) {
            selectProfile(selection.1, drink: selection.0)
            return
        }
        drink = nil
        profile = nil
        let suggestion = LibraryStore.defaultParameters()
        editState = GrindProfileEditState(
            savedParameters: GrindParameters(
                grind: UInt16(suggestion.grind), motor: UInt16(suggestion.motor), feed: UInt16(suggestion.feed)
            ),
            savedDose: suggestion.dose
        )
        refreshSessionConfig()
    }

    func linkBeanToCurrentProfile(_ bean: Bean) {
        guard let profile else { return }
        LibraryStore(context: context).linkBean(bean, to: profile)
        refreshSessionConfig()
    }

    /// 配对登记：同一系统标识只登记一次（设置页可删除）。
    func registerPairedGrinder(id: UUID, name: String) {
        let existing = (try? context.fetch(FetchDescriptor<Grinder>())) ?? []
        guard !existing.contains(where: { $0.id == id }) else { return }
        LibraryStore(context: context).addGrinder(id: id, name: name)
    }

    func isConnected(to grinderID: UUID) -> Bool {
        connections[grinderID]?.isConnected ?? false
    }

    func coordinator(for grinderID: UUID) -> GrindSessionCoordinator? {
        connections[grinderID]
    }

    func grinderID(for session: GrindSessionCoordinator) -> UUID? {
        connections.first(where: { $0.value === session })?.key
    }

    func isConnecting(to grinderID: UUID) -> Bool {
        connectingGrinderIDs.contains(grinderID)
    }

    func connectionErrorKey(for error: Error) -> String {
        error as? TransportError == .bluetoothUnavailable ? "error.bluetooth" : "error.connect"
    }

    private func observeDisconnects(_ session: GrindSessionCoordinator, id: UUID) {
        observeQuickCapture(session)
        session.onDemandConnection = { [weak self] in
            guard let self else { throw CancellationError() }
            try await self.connectGrinder(id: id)
        }
    }

    private func observeQuickCapture(_ session: GrindSessionCoordinator) {
        session.onQuickCapture = { [weak self, weak session] completed in
            guard let self, let session, self.quickCaptureSession == nil else { return }
            self.quickCaptureSession = completed
        }
    }

    func setForeground(_ active: Bool) {
        if !active {
            stopScan()
            return
        }
        for session in connections.values {
            Task { @MainActor in await session.recheckSessionResult() }
        }
    }

    private func withConnectionTimeout(
        _ timeout: Duration,
        id: UUID,
        transport: any GATTTransport,
        operation: @escaping @MainActor () async throws -> Void
    ) async throws {
        try await withThrowingTaskGroup(of: Void.self) { group in
            group.addTask { try await operation() }
            group.addTask {
                try await Task.sleep(for: timeout)
                try Task.checkCancellation()
                throw TransportError.timeout
            }
            do {
                try await group.next()
                group.cancelAll()
            } catch {
                group.cancelAll()
                if !(error is CancellationError) {
                    let nsError = error as NSError
                    let action = error as? TransportError == .timeout ? "connectionTimeout" : "connectionFailed"
                    diagnostics.logSync(
                        .error, category: "CONNECTION",
                        message: "\(action) id=\(id.uuidString) error=\(String(describing: error)) "
                            + "domain=\(nsError.domain) code=\(nsError.code)"
                    )
                }
                if let real = transport as? CoreBluetoothTransport {
                    real.disconnect()
                } else if let fake = transport as? FakeTransport {
                    await fake.reset()
                }
                throw error
            }
        }
    }

    /// 建连级操作统一的一次自动重试：真机广播/链路间歇不稳定，首次失败（含 10 秒超时）后
    /// 隔 connectRetryDelay 再完整尝试一次，两次都失败才抛错。
    /// 操作内部因取消/删除/手动断开而静默返回时不抛错，自然不重试。
    private func withOneConnectRetry(
        id: UUID, operation: @escaping @MainActor () async throws -> Void
    ) async throws {
        do {
            try await operation()
        } catch {
            if Task.isCancelled || error is CancellationError { throw error }
            diagnostics.logSync(
                .info, category: "CONNECTION",
                message: "retryConnect id=\(id.uuidString) attempt=2"
            )
            do {
                try await Task.sleep(for: connectRetryDelay)
            } catch {
                return
            }
            try await operation()
        }
    }

    func reconnectGrinder(id: UUID) async {
        do {
            try await connectGrinder(id: id)
            reconnectErrors[id] = nil
        } catch {
            reconnectErrors[id] = connectionErrorKey(for: error)
        }
    }

    private func makeDemoTransport(for id: UUID) -> FakeTransport {
        let fake = FakeTransport()
        var configuration = DemoGrinderConfiguration.make(arguments: CommandLine.arguments)
        if CommandLine.arguments.contains("-ui-testing-disconnect-after-ready"), !didInjectReadyDisconnect {
            configuration.disconnectsAfterParameterAdjustment = true
            didInjectReadyDisconnect = true
        }
        demoDevices[id] = DemoGrinderDevice(transport: fake, configuration: configuration)
        return fake
    }

    func connectGrinder(id: UUID) async throws {
        if connections[id]?.isConnected == true { return }
        if let connectionTask = connectionTasks[id] {
            try await connectionTask.value
            return
        }
        let connectionTask = Task { @MainActor [weak self] in
            guard let self else { throw CancellationError() }
            try await self.performConnectGrinder(id: id)
        }
        connectionTasks[id] = connectionTask
        defer { connectionTasks[id] = nil }
        try await connectionTask.value
    }

    private func performConnectGrinder(id: UUID) async throws {
        if connections[id]?.isConnected == true || connectingGrinderIDs.contains(id) { return }
        connectingGrinderIDs.insert(id)
        let attemptID = UUID()
        connectionAttemptIDs[id] = attemptID
        defer {
            connectingGrinderIDs.remove(id)
            if connectionAttemptIDs[id] == attemptID {
                connectionAttemptIDs[id] = nil
                connectionAttemptTransports[id] = nil
            }
        }
        // 真机广播/链路间歇不稳定：首次失败（含 10 秒超时）后隔 connectRetryDelay 再试一次，
        // 两次完整尝试都失败才抛错；取消/手动断开仍走单次尝试内的静默返回，不重试。
        try await withOneConnectRetry(id: id) {
            guard self.connectionAttemptIDs[id] == attemptID else { return }
            try await self.performConnectionAttemptOnce(id: id, attemptID: attemptID)
        }
    }

    private func performConnectionAttemptOnce(id: UUID, attemptID: UUID) async throws {
        let previous = connections[id]
        let sessionTransport: any GATTTransport
        if let transportFactory {
            sessionTransport = transportFactory(id)
        } else if mode == .demo {
            if CommandLine.arguments.contains("-ui-testing-send-connect-fail") {
                throw TransportError.notConnected
            }
            if CommandLine.arguments.contains("-ui-testing-demo-reconnect-fail"),
               demoDevices[id] != nil {
                throw TransportError.notConnected
            }
            if CommandLine.arguments.contains("-ui-testing-slow-connect") {
                try? await Task.sleep(for: .seconds(2))
            }
            sessionTransport = makeDemoTransport(for: id)
        } else {
            sessionTransport = CoreBluetoothTransport(diagnostics: diagnostics)
        }
        connectionAttemptTransports[id] = sessionTransport
        if mode == .demo, transportFactory == nil, let fake = sessionTransport as? FakeTransport {
            if CommandLine.arguments.contains("-ui-testing-unknown-state") {
                await fake.setReadValues([.systemState: 2])
            }
            if CommandLine.arguments.contains("-ui-testing-busy-on-send") {
                await fake.setReadValues([.systemState: 1])
            }
        }
        do {
            if let deviceConnector {
                try await withConnectionTimeout(connectionTimeout, id: id, transport: sessionTransport) {
                    try await deviceConnector(id)
                }
            } else if let real = sessionTransport as? CoreBluetoothTransport {
                try await withConnectionTimeout(connectionTimeout, id: id, transport: sessionTransport) {
                    try await real.connect(to: id)
                }
            } else if mode == .demo, sessionTransport is FakeTransport {
                // demo 的 FakeTransport 无需 CoreBluetooth 建链，仍走完整初始化与超时路径。
            } else {
                throw TransportError.notConnected
            }
        } catch {
            guard connectionAttemptIDs[id] == attemptID else { return }
            throw error
        }
        let config = sessionConfig
        let box = nameBox
        let session = previous ?? GrindSessionCoordinator(
            transport: sessionTransport, modelContext: context,
            contextProvider: {
                RecordFactory.ConfigContext(
                    configId: config.configId, configName: config.configName,
                    drinkName: config.drinkName,
                    bagIds: config.bagIds, bagNames: config.bagNames, grinderName: box.value,
                    referenceDose: config.referenceDose
                )
            },
            controlPreferences: controlPreferences, diagnostics: diagnostics,
            stepDelay: multiStepDelay
        )
        do {
            try await withConnectionTimeout(connectionTimeout, id: id, transport: sessionTransport) {
                if previous == nil {
                    try await session.connect()
                } else {
                    try await session.connect(transport: sessionTransport)
                }
            }
            if mode == .demo, transportFactory == nil, let fake = sessionTransport as? FakeTransport {
                if CommandLine.arguments.contains("-ui-testing-unknown-state") {
                    await fake.simulateNotification(characteristic: .systemState, value: 2)
                }
                if CommandLine.arguments.contains("-ui-testing-busy-on-send") {
                    await fake.simulateNotification(characteristic: .systemState, value: 1)
                    Task {
                        try? await Task.sleep(for: .seconds(4))
                        await fake.setReadValues([.systemState: 0])
                        await fake.simulateNotification(characteristic: .systemState, value: 0)
                    }
                }
            }
        } catch {
            guard connectionAttemptIDs[id] == attemptID else { return }
            throw error
        }
        guard connectionAttemptIDs[id] == attemptID else {
            if let real = sessionTransport as? CoreBluetoothTransport {
                real.disconnect()
            } else if let fake = sessionTransport as? FakeTransport {
                await fake.reset()
            }
            return
        }
        let grinders = (try? context.fetch(FetchDescriptor<Grinder>())) ?? []
        let storedName = grinders.first(where: { $0.id == id })?.name ?? ""
        session.deviceName = storedName
        connections[id] = session
        transports[id] = sessionTransport
        observeDisconnects(session, id: id)
        let isDefault = grinders.first(where: { $0.isDefault })?.id == id
        if coordinator === previous || profile?.grinderId == id || (profile?.grinderId == nil && isDefault) {
            coordinator = session
            nameBox.value = storedName
        }
    }

    func disconnectGrinder(id: UUID) {
        diagnostics.logSync(.info, category: "CONNECTION", message: "manualDisconnect id=\(id.uuidString)")
        if let real = transports[id] as? CoreBluetoothTransport {
            real.disconnect()
        } else if let fake = transports[id] as? FakeTransport {
            Task { await fake.reset() }
        }
    }

    func canDeleteGrinder(_ grinder: Grinder) -> Bool {
        guard let session = connections[grinder.id] else { return true }
        if session.isPhysicalSessionActive { return false }
        if let run = session.multiStepRun, run.hasStarted {
            if case .finished = run.transition {} else { return false }
        }
        switch session.phase {
        case .idle, .completedWithoutRecord, .failure:
            return true
        case .awaitingSync, .sending, .readyToStart, .starting, .grinding:
            return false
        }
    }

    @discardableResult
    func deleteGrinder(
        _ grinder: Grinder,
        transferProfilesTo destination: Grinder? = nil,
        replacementDefault: Grinder? = nil
    ) -> Bool {
        guard canDeleteGrinder(grinder) else { return false }
        let id = grinder.id
        let currentProfileID = profile?.id
        let currentDrinkID = drink?.id
        let currentProfileWasAffected = profile?.grinderId == id
        let deletionContext = grinder.modelContext ?? context
        guard LibraryStore(context: deletionContext).deleteGrinder(
            grinder, transferProfilesTo: destination, replacementDefault: replacementDefault
        ) else { return false }
        connectionTasks[id]?.cancel()
        connectionTasks[id] = nil
        connectionAttemptIDs[id] = nil
        let sessionTransports = [transports[id], connectionAttemptTransports[id]].compactMap { $0 }
        connectionAttemptTransports[id] = nil
        let wasCurrent = coordinator === connections[id]
        connections[id] = nil
        transports[id] = nil
        discoveredGrinders.removeAll { $0.id == id }
        for sessionTransport in sessionTransports {
            if let real = sessionTransport as? CoreBluetoothTransport {
                real.disconnect()
            } else if let fake = sessionTransport as? FakeTransport {
                Task { await fake.reset() }
            }
        }
        if profileAssociationOffer?.grinderID == id {
            profileAssociationOffer = nil
        }
        if deferredAssociationOffer?.grinderID == id {
            deferredAssociationOffer = nil
        }
        if wasCurrent {
            let config = sessionConfig
            let box = nameBox
            coordinator = GrindSessionCoordinator(
                transport: transport, modelContext: context,
                contextProvider: {
                    RecordFactory.ConfigContext(
                        configId: config.configId, configName: config.configName,
                        drinkName: config.drinkName,
                        bagIds: config.bagIds, bagNames: config.bagNames, grinderName: box.value,
                        referenceDose: config.referenceDose
                    )
                },
                controlPreferences: controlPreferences, diagnostics: diagnostics,
                stepDelay: multiStepDelay
            )
            observeQuickCapture(coordinator)
            nameBox.value = ""
        }
        if wasCurrent || currentProfileWasAffected,
           let currentProfileID, let currentDrinkID,
           let refreshedProfile = try? context.fetch(FetchDescriptor<GrindProfile>())
            .first(where: { $0.id == currentProfileID }),
           let refreshedDrink = try? context.fetch(FetchDescriptor<Drink>())
            .first(where: { $0.id == currentDrinkID }) {
            selectProfile(refreshedProfile, drink: refreshedDrink)
        }
        return true
    }

    func publishDeferredProfileAssociationOffer() {
        guard let offer = deferredAssociationOffer else { return }
        deferredAssociationOffer = nil
        profileAssociationOffer = offer
    }

    func dismissProfileAssociationOffer() {
        profileAssociationOffer = nil
    }

    func acceptProfileAssociationOffer() {
        guard let offer = profileAssociationOffer else { return }
        let grinder = (try? context.fetch(FetchDescriptor<Grinder>()))?.first(where: { $0.id == offer.grinderID })
        if let grinder {
            LibraryStore(context: context).associateUnassignedProfiles(with: grinder)
            if profile?.grinderId == grinder.id {
                editState.updateSavedGrinderID(grinder.id)
                refreshSessionConfig()
            }
        }
        profileAssociationOffer = nil
    }

    func setDefaultGrinder(_ grinder: Grinder) {
        LibraryStore(context: context).setDefaultGrinder(grinder)
    }

    func renameGrinder(_ grinder: Grinder, to name: String) {
        LibraryStore(context: context).renameGrinder(grinder, to: name)
        connections[grinder.id]?.deviceName = grinder.name
        if profile?.grinderId == grinder.id { nameBox.value = grinder.name }
    }

    func unlinkBeanFromCurrentProfile(_ bean: Bean) {
        guard let profile else { return }
        LibraryStore(context: context).unlinkBean(bean, from: profile)
        refreshSessionConfig()
    }

    /// 建档快照上下文与当前配置保持一致（豆名按 beanIds 顺序无损展开）。
    private func refreshSessionConfig() {
        guard let profile, let drink else {
            sessionConfig.configId = nil
            sessionConfig.configName = ""
            sessionConfig.drinkName = ""
            sessionConfig.bagIds = []
            sessionConfig.bagNames = []
            sessionConfig.referenceDose = nil
            return
        }
        let beans = (try? context.fetch(FetchDescriptor<Bean>())) ?? []
        sessionConfig.configId = profile.id
        sessionConfig.configName = profile.name
        sessionConfig.drinkName = drink.name
        sessionConfig.bagIds = profile.beanIds
        sessionConfig.bagNames = profile.beanIds.compactMap { id in
            beans.first(where: { $0.id == id })?.name
        }
        sessionConfig.referenceDose = profile.dose
    }

    init(
        mode: Mode = .default,
        container: ModelContainer? = nil,
        deviceConnector: ((UUID) async throws -> Void)? = nil,
        transportFactory: ((UUID) -> any GATTTransport)? = nil,
        connectionTimeout: Duration = .seconds(10),
        connectRetryDelay: Duration = .seconds(3),
        controlPreferences: GrinderControlPreferenceStore? = nil,
        languagePreferences: LanguagePreferenceStore? = nil
    ) {
        self.mode = mode
        let preferences = controlPreferences ?? GrinderControlPreferenceStore.makeDefault()
        self.controlPreferences = preferences
        self.languagePreferences = languagePreferences ?? LanguagePreferenceStore.makeDefault()
        self.transportFactory = transportFactory
        self.connectionTimeout = connectionTimeout
        // XCUITest 进程统一带 -ui-testing-in-memory：重试间隔缩短，避免两次尝试拖慢失败场景断言。
        self.connectRetryDelay = CommandLine.arguments.contains("-ui-testing-in-memory")
            ? .milliseconds(200) : connectRetryDelay
        if let deviceConnector {
            self.deviceConnector = deviceConnector
        } else if mode == .demo && (CommandLine.arguments.contains("-ui-testing-onboarding")
            || CommandLine.arguments.contains("-ui-testing-multiple-grinders")) {
            // 仅供 XCUITest：真实配对/设置页面 + 独立 fake transport，不影响普通演示模式。
            var failedCounts: [UUID: Int] = [:]
            self.deviceConnector = { id in
                if CommandLine.arguments.contains("-ui-testing-pairing-slow") {
                    try await Task.sleep(for: .milliseconds(1200))
                }
                if CommandLine.arguments.contains("-ui-testing-reconnect-always-fail") {
                    throw TransportError.disconnected
                }
                // 建连失败会自动重试一次（ADR 0019 后续）：fail-once 已不会暴露内联错误，
                // fail-twice 用于覆盖「两次尝试都失败 → 手动重试」路径。
                let failureBudget = CommandLine.arguments.contains("-ui-testing-reconnect-fail-twice") ? 2
                    : CommandLine.arguments.contains("-ui-testing-reconnect-fail-once") ? 1 : 0
                let count = failedCounts[id] ?? 0
                if count < failureBudget {
                    failedCounts[id] = count + 1
                    throw TransportError.disconnected
                }
            }
        } else {
            self.deviceConnector = nil
        }
        do {
            self.container = try container ?? PersistentStore.makeDefaultContainer()
        } catch {
            fatalError("持久化容器创建失败：\(error)")
        }
        context = ModelContext(self.container)
        LibraryStore(context: context).defaultGrinder()
        let usesPrimaryDemo = mode == .demo && deviceConnector == nil && transportFactory == nil
            && !CommandLine.arguments.contains("-ui-testing-onboarding")
            && !CommandLine.arguments.contains("-ui-testing-multiple-grinders")
        let demoID = UUID(uuidString: "00000000-0000-0000-0000-00000000E57C")!
        if usesPrimaryDemo,
           ((try? context.fetch(FetchDescriptor<Grinder>())) ?? []).isEmpty {
            LibraryStore(context: context).addGrinder(id: demoID, name: "CRYSTAL-E57C")
        }
        let box = GrinderNameBox()
        nameBox = box

        switch mode {
        case .demo:
            let fake = FakeTransport()
            demoDevice = DemoGrinderDevice(transport: fake)
            transport = fake
            realTransport = nil
            box.value = "CRYSTAL-E57C"
        case .real:
            let real = CoreBluetoothTransport(diagnostics: diagnostics)
            transport = real
            realTransport = real
        }

        do {
            let selection: (Drink, GrindProfile)?
            switch mode {
            case .demo:
                selection = try SeedData.ensureSeeded(in: context)
            case .real:
                selection = try SeedData.selectCurrent(in: context)
            }
            drink = selection?.0
            profile = selection?.1
            let selectedProfile = selection?.1
            let suggestion = LibraryStore.defaultParameters()
            let fallbackStep = GrindStep(
                grind: UInt16(selectedProfile?.grind ?? suggestion.grind),
                motor: UInt16(selectedProfile?.motor ?? suggestion.motor),
                feed: UInt16(selectedProfile?.feed ?? suggestion.feed)
            )
            let initialStepPlan = selectedProfile.flatMap { GrindStepPlan(steps: $0.steps) }
                ?? GrindStepPlan(first: fallbackStep)
            editState = GrindProfileEditState(
                savedStepPlan: initialStepPlan,
                savedDose: selectedProfile?.dose ?? suggestion.dose,
                savedGrinderID: selectedProfile?.grinderId
            )
        } catch {
            fatalError("种子数据初始化失败：\(error)")
        }

        if CommandLine.arguments.contains("-ui-testing-multiple-grinders") {
            LibraryStore(context: context).addGrinder(id: UUID(), name: "吧台磨")
            LibraryStore(context: context).addGrinder(id: UUID(), name: "手冲磨")
            if CommandLine.arguments.contains("-ui-testing-three-grinders") {
                LibraryStore(context: context).addGrinder(id: UUID(), name: "意式磨")
            }
        }

        let session = sessionConfig
        coordinator = GrindSessionCoordinator(
            transport: transport, modelContext: context,
            contextProvider: {
                RecordFactory.ConfigContext(
                    configId: session.configId, configName: session.configName,
                    drinkName: session.drinkName,
                    bagIds: session.bagIds, bagNames: session.bagNames, grinderName: box.value,
                    referenceDose: session.referenceDose
                )
            },
            controlPreferences: preferences, diagnostics: diagnostics,
            stepDelay: multiStepDelay
        )
        observeQuickCapture(coordinator)
        if usesPrimaryDemo {
            connections[demoID] = coordinator
            transports[demoID] = transport
            observeDisconnects(coordinator, id: demoID)
        }
        refreshSessionConfig()
    }

    /// 保存（打钩）：编辑区落库到 SwiftData（ADR 0004 唯一落库路径）。
    func saveConfig() {
        guard let profile else { return }
        editState.save()
        profile.steps = editState.savedStepPlan.steps
        profile.dose = editState.savedDose
        profile.grinderId = editState.savedGrinderID
        try? context.save()
        refreshSessionConfig()
        showToast(L10n.string("toast.saved", language: appLanguage))
    }

    var canPrepareCurrentProfile: Bool {
        guard let grinderID = profile?.grinderId else { return false }
        return connections[grinderID] === coordinator
    }

    @discardableResult
    func beginCurrentProfilePreparation() -> Bool {
        guard canPrepareCurrentProfile else { return false }
        coordinator.beginPreparation(editState.stepsToPush)
        return true
    }

    /// 原型 Toast：底部浮层，2.3 秒自动消失。
    func showToast(_ text: String) {
        toastMessage = text
        toastTask?.cancel()
        toastTask = Task { @MainActor [weak self] in
            try? await Task.sleep(for: .seconds(2.3))
            guard !Task.isCancelled else { return }
            self?.toastMessage = nil
        }
    }

    // MARK: - 真实模式：扫描 → 选择 → 连接

    func startScan() {
        if mode == .demo && CommandLine.arguments.contains("-ui-testing-onboarding") {
            scanTask?.cancel()
            discoveredGrinders.removeAll()
            connectionError = nil
            isScanning = true
            scanTask = Task { @MainActor [weak self] in
                try? await Task.sleep(for: .milliseconds(900))
                guard let self, !Task.isCancelled else { return }
                self.discoveredGrinders = [
                    DiscoveredGrinder(
                        id: UUID(uuidString: "00000000-0000-0000-0000-000000000A12")!,
                        name: "CRYSTAL-A12", rssi: -42
                    ),
                    DiscoveredGrinder(
                        id: UUID(uuidString: "00000000-0000-0000-0000-000000000B07")!,
                        name: "CRYSTAL-B07", rssi: -68
                    )
                ]
                self.isScanning = false
            }
            return
        }
        guard let realTransport, canStartScan else { return }
        connectionError = nil
        isScanning = true
        scanTask = Task { @MainActor [weak self] in
            guard let self else { return }
            do {
                let stream = try await realTransport.scanDevices()
                for await device in stream {
                    if !self.discoveredGrinders.contains(where: { $0.id == device.id }) {
                        self.discoveredGrinders.append(device)
                    }
                }
            } catch {
                if !Task.isCancelled { self.connectionError = "error.bluetooth" }
            }
            self.isScanning = false
        }
    }

    func stopScan() {
        scanTask?.cancel()
        realTransport?.stopScan()
        isScanning = false
    }

    /// 首次配对：外设连接和完整初始化都成功后，才登记用户输入的本地名称。
    func pairOnboarding(
        _ device: DiscoveredGrinder, name: String, deferAssociationOffer: Bool = false,
        reportsGlobalError: Bool = true
    ) async throws {
        if let connectionTask = connectionTasks[device.id] {
            try await connectionTask.value
            // 等待中的手动连接只建立会话；配对调用仍需完成自己的登记语义。
            // 删除会取消并清掉会话，此时不得借等待中的配对复活设备。
            guard connections[device.id] != nil else { return }
            try await withOneConnectRetry(id: device.id) {
                try await self.performPairOnboarding(
                    device, name: name,
                    deferAssociationOffer: deferAssociationOffer,
                    reportsGlobalError: reportsGlobalError
                )
            }
            return
        }
        let connectionTask = Task { @MainActor [weak self] in
            guard let self else { throw CancellationError() }
            try await self.withOneConnectRetry(id: device.id) {
                try await self.performPairOnboarding(
                    device, name: name,
                    deferAssociationOffer: deferAssociationOffer,
                    reportsGlobalError: reportsGlobalError
                )
            }
        }
        connectionTasks[device.id] = connectionTask
        defer { connectionTasks[device.id] = nil }
        try await connectionTask.value
    }

    private func performPairOnboarding(
        _ device: DiscoveredGrinder, name: String, deferAssociationOffer: Bool,
        reportsGlobalError: Bool
    ) async throws {
        guard !connectingGrinderIDs.contains(device.id) else { return }
        connectingGrinderIDs.insert(device.id)
        let attemptID = UUID()
        connectionAttemptIDs[device.id] = attemptID
        defer {
            connectingGrinderIDs.remove(device.id)
            if connectionAttemptIDs[device.id] == attemptID {
                connectionAttemptIDs[device.id] = nil
                connectionAttemptTransports[device.id] = nil
            }
        }
        stopScan()
        connectionError = nil
        var attemptTransport: (any GATTTransport)?
        do {
            if let connected = connections[device.id], connected.isConnected {
                connected.deviceName = name
                coordinator = connected
                nameBox.value = name
                registerPairedGrinder(id: device.id, name: name)
                return
            }
            let fallbackTransport: any GATTTransport = mode == .demo
                ? FakeTransport() : CoreBluetoothTransport(diagnostics: diagnostics)
            let sessionTransport = transportFactory?(device.id) ?? fallbackTransport
            attemptTransport = sessionTransport
            connectionAttemptTransports[device.id] = sessionTransport
            if let deviceConnector {
                try await withConnectionTimeout(connectionTimeout, id: device.id, transport: sessionTransport) {
                    try await deviceConnector(device.id)
                }
            } else if let real = sessionTransport as? CoreBluetoothTransport {
                try await withConnectionTimeout(connectionTimeout, id: device.id, transport: sessionTransport) {
                    try await real.connect(to: device.id)
                }
            } else {
                throw TransportError.notConnected
            }
            let config = sessionConfig
            let box = nameBox
            let session = GrindSessionCoordinator(
                transport: sessionTransport, modelContext: context,
                contextProvider: {
                    RecordFactory.ConfigContext(
                        configId: config.configId, configName: config.configName,
                        drinkName: config.drinkName,
                        bagIds: config.bagIds, bagNames: config.bagNames, grinderName: box.value,
                        referenceDose: config.referenceDose
                    )
                },
                controlPreferences: controlPreferences, diagnostics: diagnostics,
                stepDelay: multiStepDelay
            )
            try await withConnectionTimeout(connectionTimeout, id: device.id, transport: sessionTransport) {
                try await session.connect()
            }
            guard connectionAttemptIDs[device.id] == attemptID else {
                if let real = sessionTransport as? CoreBluetoothTransport {
                    real.disconnect()
                } else if let fake = sessionTransport as? FakeTransport {
                    await fake.reset()
                }
                return
            }
            session.deviceName = name
            connections[device.id] = session
            transports[device.id] = sessionTransport
            observeDisconnects(session, id: device.id)
            coordinator = session
            nameBox.value = name
            registerPairedGrinder(id: device.id, name: name)
            let unassigned = ((try? context.fetch(FetchDescriptor<GrindProfile>())) ?? []).filter { $0.grinderId == nil }
            if !unassigned.isEmpty {
                let offer = ProfileAssociationOffer(
                    grinderID: device.id, grinderName: name, profileCount: unassigned.count
                )
                if deferAssociationOffer {
                    deferredAssociationOffer = offer
                } else {
                    profileAssociationOffer = offer
                }
            }
        } catch {
            if let real = attemptTransport as? CoreBluetoothTransport {
                real.disconnect()
            } else if let fake = attemptTransport as? FakeTransport {
                await fake.reset()
            }
            let nsError = error as NSError
            diagnostics.logSync(
                .error, category: "CONNECTION",
                message: "pairingFailed id=\(device.id.uuidString) error=\(String(describing: error)) "
                    + "domain=\(nsError.domain) code=\(nsError.code)"
            )
            if reportsGlobalError, connectionAttemptIDs[device.id] == attemptID {
                connectionError = "error.connect"
            }
            throw error
        }
    }

    func connect(to device: DiscoveredGrinder) {
        Task { @MainActor [weak self] in
            guard let self else { return }
            try? await self.pairOnboarding(device, name: device.name)
        }
    }
}

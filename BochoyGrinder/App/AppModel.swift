import Foundation
import SwiftData
import GrinderBLE

/// 前台意外断线的指数退避；attempt 从 0 开始，最大 30 秒。
enum ReconnectBackoff {
    static func delay(forAttempt attempt: Int) -> TimeInterval {
        min(30, pow(2.0, Double(max(0, attempt))))
    }
}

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
    private(set) var isScanning = false
    private(set) var connectingGrinderIDs: Set<UUID> = []
    var canStartScan: Bool { !isScanning }
    var connectionError: String?
    private(set) var toastMessage: String?
    private var toastTask: Task<Void, Never>?

    private let realTransport: CoreBluetoothTransport?
    private let deviceConnector: ((UUID) async throws -> Void)?
    private let transportFactory: ((UUID) -> any GATTTransport)?
    private let reconnectDelay: (Int) -> Duration
    private let reconnectWindow: Duration
    private let connectionTimeout: Duration
    private(set) var automaticReconnectTimedOut = false
    private var connections: [UUID: GrindSessionCoordinator] = [:]
    private var transports: [UUID: any GATTTransport] = [:]
    private var reconnectTasks: [UUID: Task<Void, Never>] = [:]
    private var reconnectDeadlineTasks: [UUID: Task<Void, Never>] = [:]
    private var reconnectAttempts: [UUID: Int] = [:]
    private var intentionalDisconnects: Set<UUID> = []
    private var isInForeground = true
    private var demoDevice: DemoGrinderDevice?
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
                let fallbackTransport: any GATTTransport = mode == .demo ? FakeTransport() : CoreBluetoothTransport(diagnostics: diagnostics)
                let sessionTransport = transportFactory?(grinderID) ?? fallbackTransport
                let config = sessionConfig
                let box = nameBox
                connections[grinderID] = GrindSessionCoordinator(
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
                transports[grinderID] = sessionTransport
            }
            if let selected = connections[grinderID] { coordinator = selected }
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
        editState = GrindProfileEditState(savedStepPlan: stepPlan, savedDose: newProfile.dose)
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

    /// 配对登记：同一系统标识只登记一次（设置页可解绑）。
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

    func isConnecting(to grinderID: UUID) -> Bool {
        connectingGrinderIDs.contains(grinderID)
    }

    private func observeDisconnects(_ session: GrindSessionCoordinator, id: UUID) {
        observeQuickCapture(session)
        session.onDisconnect = { [weak self, weak session] in
            guard let self, let session, self.connections[id] === session else { return }
            if self.intentionalDisconnects.remove(id) != nil { return }
            self.scheduleReconnect(for: id)
        }
    }

    private func observeQuickCapture(_ session: GrindSessionCoordinator) {
        session.onQuickCapture = { [weak self, weak session] completed in
            guard let self, let session, self.quickCaptureSession == nil else { return }
            self.quickCaptureSession = completed
        }
    }

    private func startReconnectDeadlineIfNeeded(for id: UUID) {
        guard reconnectDeadlineTasks[id] == nil else { return }
        reconnectDeadlineTasks[id] = Task { @MainActor [weak self] in
            try? await Task.sleep(for: self?.reconnectWindow ?? .seconds(30))
            guard let self, !Task.isCancelled,
                  self.isInForeground, self.connections[id]?.isConnected != true else { return }
            self.diagnostics.logSync(
                .error, category: "RECONNECT",
                message: "windowTimedOut id=\(id.uuidString) manualPrompt=true"
            )
            self.automaticReconnectTimedOut = true
            for task in self.reconnectTasks.values { task.cancel() }
            self.reconnectTasks.removeAll()
            for (deviceID, transport) in self.transports where self.connections[deviceID]?.isConnected != true {
                if let real = transport as? CoreBluetoothTransport {
                    real.disconnect()
                } else if let fake = transport as? FakeTransport {
                    Task { await fake.reset() }
                }
            }
        }
    }

    private func scheduleReconnect(for id: UUID, immediate: Bool = false) {
        guard isInForeground, !automaticReconnectTimedOut,
              !intentionalDisconnects.contains(id), connections[id]?.isConnected != true else { return }
        startReconnectDeadlineIfNeeded(for: id)
        reconnectTasks[id]?.cancel()
        let attempt = reconnectAttempts[id] ?? 0
        reconnectAttempts[id] = immediate ? 0 : attempt + 1
        diagnostics.logSync(
            .info, category: "RECONNECT",
            message: "scheduled id=\(id.uuidString) attempt=\(attempt) immediate=\(immediate)"
        )
        reconnectTasks[id] = Task { @MainActor [weak self] in
            guard let self else { return }
            try? await Task.sleep(for: immediate ? .zero : self.reconnectDelay(attempt))
            guard !Task.isCancelled else { return }
            self.diagnostics.logSync(
                .info, category: "RECONNECT", message: "started id=\(id.uuidString) attempt=\(attempt)"
            )
            do {
                try await self.connectGrinder(id: id)
                self.diagnostics.logSync(
                    .info, category: "RECONNECT", message: "succeeded id=\(id.uuidString) attempt=\(attempt)"
                )
            } catch {
                let nsError = error as NSError
                self.diagnostics.logSync(
                    .error, category: "RECONNECT",
                    message: "failed id=\(id.uuidString) attempt=\(attempt) error=\(String(describing: error)) "
                        + "domain=\(nsError.domain) code=\(nsError.code)"
                )
                if !Task.isCancelled { self.scheduleReconnect(for: id) }
            }
        }
    }

    func setForeground(_ active: Bool) {
        isInForeground = active
        if active {
            automaticReconnectTimedOut = false
            for task in reconnectDeadlineTasks.values { task.cancel() }
            reconnectDeadlineTasks.removeAll()
            var ids = connections.compactMap { id, session in session.isConnected ? nil : id }
            if mode == .real || CommandLine.arguments.contains("-ui-testing-reconnect") {
                let pairedIDs = ((try? context.fetch(FetchDescriptor<Grinder>())) ?? []).map(\.id)
                ids.append(contentsOf: pairedIDs.filter { connections[$0]?.isConnected != true })
            }
            for id in Set(ids) { scheduleReconnect(for: id, immediate: true) }
        } else {
            stopScan()
            for task in reconnectTasks.values { task.cancel() }
            reconnectTasks.removeAll()
            for task in reconnectDeadlineTasks.values { task.cancel() }
            reconnectDeadlineTasks.removeAll()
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
                let nsError = error as NSError
                let action = error as? TransportError == .timeout ? "connectionTimeout" : "connectionFailed"
                diagnostics.logSync(
                    .error, category: "CONNECTION",
                    message: "\(action) id=\(id.uuidString) error=\(String(describing: error)) "
                        + "domain=\(nsError.domain) code=\(nsError.code)"
                )
                if let real = transport as? CoreBluetoothTransport {
                    real.disconnect()
                } else if let fake = transport as? FakeTransport {
                    await fake.reset()
                }
                throw error
            }
        }
    }

    func connectGrinder(id: UUID) async throws {
        if connections[id]?.isConnected == true || connectingGrinderIDs.contains(id) { return }
        intentionalDisconnects.remove(id)
        connectingGrinderIDs.insert(id)
        defer { connectingGrinderIDs.remove(id) }
        let previous = connections[id]
        let fallbackTransport: any GATTTransport = mode == .demo ? FakeTransport() : CoreBluetoothTransport(diagnostics: diagnostics)
        let sessionTransport = transportFactory?(id) ?? fallbackTransport
        if let deviceConnector {
            try await withConnectionTimeout(connectionTimeout, id: id, transport: sessionTransport) {
                try await deviceConnector(id)
            }
        } else if let real = sessionTransport as? CoreBluetoothTransport {
            try await withConnectionTimeout(connectionTimeout, id: id, transport: sessionTransport) {
                try await real.connect(to: id)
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
        try await withConnectionTimeout(connectionTimeout, id: id, transport: sessionTransport) {
            try await session.connect()
        }
        let grinders = (try? context.fetch(FetchDescriptor<Grinder>())) ?? []
        let storedName = grinders.first(where: { $0.id == id })?.name ?? ""
        session.deviceName = storedName
        if let previous { session.restorePreparation(from: previous) }
        connections[id] = session
        transports[id] = sessionTransport
        observeDisconnects(session, id: id)
        reconnectAttempts[id] = 0
        reconnectDeadlineTasks[id]?.cancel()
        reconnectDeadlineTasks[id] = nil
        reconnectTasks[id] = nil
        let isDefault = grinders.min(by: { $0.createdAt < $1.createdAt })?.id == id
        if coordinator === previous || profile?.grinderId == id || (profile?.grinderId == nil && isDefault) {
            coordinator = session
            nameBox.value = storedName
        }
    }

    func disconnectGrinder(id: UUID) {
        diagnostics.logSync(.info, category: "CONNECTION", message: "manualDisconnect id=\(id.uuidString)")
        reconnectTasks[id]?.cancel()
        reconnectTasks[id] = nil
        reconnectDeadlineTasks[id]?.cancel()
        reconnectDeadlineTasks[id] = nil
        intentionalDisconnects.insert(id)
        if let real = transports[id] as? CoreBluetoothTransport {
            real.disconnect()
        } else if let fake = transports[id] as? FakeTransport {
            Task { await fake.reset() }
        }
    }

    func unpairGrinder(_ grinder: Grinder) {
        let id = grinder.id
        reconnectTasks[id]?.cancel()
        reconnectTasks[id] = nil
        reconnectDeadlineTasks[id]?.cancel()
        reconnectDeadlineTasks[id] = nil
        reconnectAttempts[id] = nil
        let sessionTransport = transports[id]
        connections[id] = nil
        transports[id] = nil
        LibraryStore(context: context).deleteGrinder(grinder)
        if let real = sessionTransport as? CoreBluetoothTransport {
            real.disconnect()
        } else if let fake = sessionTransport as? FakeTransport {
            Task { await fake.reset() }
        }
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
        reconnectDelay: @escaping (Int) -> Duration = { .seconds(ReconnectBackoff.delay(forAttempt: $0)) },
        reconnectWindow: Duration = .seconds(30),
        connectionTimeout: Duration = .seconds(10),
        controlPreferences: GrinderControlPreferenceStore? = nil,
        languagePreferences: LanguagePreferenceStore? = nil
    ) {
        self.mode = mode
        let preferences = controlPreferences ?? GrinderControlPreferenceStore.makeDefault()
        self.controlPreferences = preferences
        self.languagePreferences = languagePreferences ?? LanguagePreferenceStore.makeDefault()
        self.transportFactory = transportFactory
        let isReconnectUITest = CommandLine.arguments.contains("-ui-testing-reconnect")
        self.reconnectDelay = isReconnectUITest ? { _ in .milliseconds(100) } : reconnectDelay
        self.reconnectWindow = isReconnectUITest ? .milliseconds(60) : reconnectWindow
        self.connectionTimeout = isReconnectUITest ? .milliseconds(20) : connectionTimeout
        if let deviceConnector {
            self.deviceConnector = deviceConnector
        } else if mode == .demo && (CommandLine.arguments.contains("-ui-testing-onboarding")
            || CommandLine.arguments.contains("-ui-testing-multiple-grinders")) {
            // 仅供 XCUITest：真实配对/设置页面 + 独立 fake transport，不影响普通演示模式。
            var failedIDs: Set<UUID> = []
            self.deviceConnector = { id in
                if CommandLine.arguments.contains("-ui-testing-reconnect-fail-once"),
                   !failedIDs.contains(id) {
                    failedIDs.insert(id)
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
                savedDose: selectedProfile?.dose ?? suggestion.dose
            )
        } catch {
            fatalError("种子数据初始化失败：\(error)")
        }

        if CommandLine.arguments.contains("-ui-testing-multiple-grinders") {
            LibraryStore(context: context).addGrinder(id: UUID(), name: "吧台磨")
            LibraryStore(context: context).addGrinder(id: UUID(), name: "手冲磨")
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
        if mode == .demo,
           CommandLine.arguments.contains("-ui-testing-in-memory"),
           !CommandLine.arguments.contains("-ui-testing-onboarding"),
           !CommandLine.arguments.contains("-ui-testing-multiple-grinders") {
            let demoID = UUID(uuidString: "00000000-0000-0000-0000-00000000E57C")!
            let registered = (try? context.fetch(FetchDescriptor<Grinder>())) ?? []
            if !registered.contains(where: { $0.id == demoID }) {
                LibraryStore(context: context).addGrinder(id: demoID, name: box.value)
            }
            connections[demoID] = coordinator
            transports[demoID] = transport
        }
        refreshSessionConfig()
    }

    /// 保存（打钩）：编辑区落库到 SwiftData（ADR 0004 唯一落库路径）。
    func saveConfig() {
        guard let profile else { return }
        editState.save()
        profile.steps = editState.savedStepPlan.steps
        profile.dose = editState.savedDose
        try? context.save()
        refreshSessionConfig()
        showToast(L10n.string("toast.saved", language: appLanguage))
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

    /// 演示模式：直接连接内置假设备。
    func connectGrinder() {
        Task { @MainActor in
            let fake = transport as? FakeTransport
            if CommandLine.arguments.contains("-ui-testing-unknown-state") {
                await fake?.setReadValues([.systemState: 2])
            }
            if CommandLine.arguments.contains("-ui-testing-busy-on-send") {
                await fake?.setReadValues([.systemState: 1])
            }
            try? await coordinator.connect()
            if CommandLine.arguments.contains("-ui-testing-unknown-state") {
                await fake?.simulateNotification(characteristic: .systemState, value: 2)
            }
            if CommandLine.arguments.contains("-ui-testing-busy-on-send"), let fake {
                await fake.simulateNotification(characteristic: .systemState, value: 1)
                Task {
                    try? await Task.sleep(for: .seconds(4))
                    await fake.setReadValues([.systemState: 0])
                    await fake.simulateNotification(characteristic: .systemState, value: 0)
                }
            }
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
    func pairOnboarding(_ device: DiscoveredGrinder, name: String) async throws {
        stopScan()
        connectionError = nil
        do {
            if let connected = connections[device.id], connected.isConnected {
                connected.deviceName = name
                coordinator = connected
                nameBox.value = name
                registerPairedGrinder(id: device.id, name: name)
                return
            }
            let usesPrimaryTransport = connections.isEmpty && transportFactory == nil
            let sessionTransport = transportFactory?(device.id)
                ?? (usesPrimaryTransport ? transport : CoreBluetoothTransport(diagnostics: diagnostics))
            if let deviceConnector {
                try await deviceConnector(device.id)
            } else if let real = sessionTransport as? CoreBluetoothTransport {
                try await real.connect(to: device.id)
            } else {
                throw TransportError.notConnected
            }
            let session: GrindSessionCoordinator
            if usesPrimaryTransport {
                session = coordinator
            } else {
                let config = sessionConfig
                let box = nameBox
                session = GrindSessionCoordinator(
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
            }
            try await session.connect()
            session.deviceName = name
            connections[device.id] = session
            transports[device.id] = sessionTransport
            observeDisconnects(session, id: device.id)
            reconnectAttempts[device.id] = 0
            coordinator = session
            nameBox.value = name
            registerPairedGrinder(id: device.id, name: name)
        } catch {
            let nsError = error as NSError
            diagnostics.logSync(
                .error, category: "CONNECTION",
                message: "pairingFailed id=\(device.id.uuidString) error=\(String(describing: error)) "
                    + "domain=\(nsError.domain) code=\(nsError.code)"
            )
            connectionError = "error.connect"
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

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
    let transport: any GATTTransport
    let coordinator: GrindSessionCoordinator
    private(set) var editState: GrindProfileEditState
    var grinderName: String { nameBox.value }
    private let nameBox: GrinderNameBox

    // 真实模式：扫描与连接
    private(set) var discoveredGrinders: [DiscoveredGrinder] = []
    private(set) var isScanning = false
    var connectionError: String?

    private let realTransport: CoreBluetoothTransport?
    private var demoDevice: DemoGrinderDevice?
    private var scanTask: Task<Void, Never>?
    private(set) var drink: Drink
    private(set) var profile: GrindProfile
    let sessionConfig = SessionConfigBox()

    var currentTitle: String { "\(drink.name) · \(profile.name)" }

    /// 切换当前配置：编辑区载入新配置的已保存值（Dirty 自然清零），会话上下文同步。
    func selectProfile(_ newProfile: GrindProfile, drink newDrink: Drink) {
        profile = newProfile
        drink = newDrink
        editState = GrindProfileEditState(
            savedParameters: GrindParameters(
                grind: UInt16(newProfile.grind),
                motor: UInt16(newProfile.motor),
                feed: UInt16(newProfile.feed)
            ),
            savedDose: newProfile.dose
        )
        refreshSessionConfig()
    }

    func linkBeanToCurrentProfile(_ bean: Bean) {
        LibraryStore(context: context).linkBean(bean, to: profile)
        refreshSessionConfig()
    }

    /// 配对登记：同一系统标识只登记一次（设置页可解绑）。
    func registerPairedGrinder(id: UUID, name: String) {
        let existing = (try? context.fetch(FetchDescriptor<Grinder>())) ?? []
        guard !existing.contains(where: { $0.id == id }) else { return }
        LibraryStore(context: context).addGrinder(id: id, name: name)
    }

    func unlinkBeanFromCurrentProfile(_ bean: Bean) {
        LibraryStore(context: context).unlinkBean(bean, from: profile)
        refreshSessionConfig()
    }

    /// 建档快照上下文与当前配置保持一致（豆名按 beanIds 顺序无损展开）。
    private func refreshSessionConfig() {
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

    init(mode: Mode = .default, container: ModelContainer? = nil) {
        self.mode = mode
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
            let real = CoreBluetoothTransport()
            transport = real
            realTransport = real
        }

        do {
            let (seededDrink, seededProfile) = try SeedData.ensureSeeded(in: context)
            drink = seededDrink
            profile = seededProfile
            editState = GrindProfileEditState(
                savedParameters: GrindParameters(
                    grind: UInt16(seededProfile.grind),
                    motor: UInt16(seededProfile.motor),
                    feed: UInt16(seededProfile.feed)
                ),
                savedDose: seededProfile.dose
            )
        } catch {
            fatalError("种子数据初始化失败：\(error)")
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
            }
        )
        refreshSessionConfig()
    }

    /// 保存（打钩）：编辑区落库到 SwiftData（ADR 0004 唯一落库路径）。
    func saveConfig() {
        editState.save()
        profile.grind = Int(editState.savedParameters.grind)
        profile.motor = Int(editState.savedParameters.motor)
        profile.feed = Int(editState.savedParameters.feed)
        profile.dose = editState.savedDose
        try? context.save()
        refreshSessionConfig()
    }

    /// 演示模式：直接连接内置假设备。
    func connectGrinder() {
        Task { try? await coordinator.connect() }
    }

    // MARK: - 真实模式：扫描 → 选择 → 连接

    func startScan() {
        guard let realTransport, !isScanning, !coordinator.isConnected else { return }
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

    func connect(to device: DiscoveredGrinder) {
        guard let realTransport else { return }
        stopScan()
        connectionError = nil
        nameBox.value = device.name
        Task { @MainActor [weak self] in
            guard let self else { return }
            do {
                try await realTransport.connect(to: device.id)
                try await coordinator.connect()
                self.registerPairedGrinder(id: device.id, name: device.name)
            } catch {
                self.connectionError = "error.connect"
            }
        }
    }
}

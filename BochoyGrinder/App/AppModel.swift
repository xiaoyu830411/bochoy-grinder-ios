import Foundation
import SwiftData
import GrinderBLE

/// 磨豆机名称的可变盒子：让 contextProvider 在 self 完整初始化前即可捕获。
@MainActor
final class GrinderNameBox {
    var value = ""
}

/// 装配：内存 SwiftData + 可替换传输层。
/// - demo：FakeTransport + 演示设备脚本（模拟器默认，用于无硬件演示）。
/// - real：CoreBluetoothTransport（真机默认，连接 Mac 模拟器或真实磨豆机）。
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
    let editState: GrindProfileEditState
    var grinderName: String { nameBox.value }
    private let nameBox: GrinderNameBox

    // 真实模式：扫描与连接
    private(set) var discoveredGrinders: [DiscoveredGrinder] = []
    private(set) var isScanning = false
    var connectionError: String?

    private let realTransport: CoreBluetoothTransport?
    private var demoDevice: DemoGrinderDevice?
    private var scanTask: Task<Void, Never>?
    private let drink: Drink
    private let profile: GrindProfile

    init(mode: Mode = .default) {
        self.mode = mode
        do {
            container = try ModelContainer(
                for: Drink.self, GrindProfile.self, GrindRecord.self,
                configurations: ModelConfiguration(isStoredInMemoryOnly: true)
            )
        } catch {
            fatalError("演示容器创建失败：\(error)")
        }
        context = ModelContext(container)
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

        drink = Drink(name: "拿铁", type: .espresso, sortOrder: 0)
        profile = GrindProfile(
            name: "拿铁标准", drinkId: drink.id, beanIds: [], grinderId: nil,
            dose: 18, grind: 830, motor: 1200, feed: 88
        )
        context.insert(drink)
        context.insert(profile)
        try? context.save()

        editState = GrindProfileEditState(
            savedParameters: GrindParameters(grind: 830, motor: 1200, feed: 88),
            savedDose: 18
        )
        let profileId = profile.id
        let profileName = profile.name
        let drinkName = drink.name
        let referenceDose = profile.dose
        coordinator = GrindSessionCoordinator(
            transport: transport, modelContext: context,
            contextProvider: {
                RecordFactory.ConfigContext(
                    configId: profileId, configName: profileName, drinkName: drinkName,
                    bagIds: [], bagNames: [], grinderName: box.value,
                    referenceDose: referenceDose
                )
            }
        )
    }

    /// 保存（打钩）：编辑区落库到 SwiftData（ADR 0004 唯一落库路径）。
    func saveConfig() {
        editState.save()
        profile.grind = Int(editState.savedParameters.grind)
        profile.motor = Int(editState.savedParameters.motor)
        profile.feed = Int(editState.savedParameters.feed)
        profile.dose = editState.savedDose
        try? context.save()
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
            } catch {
                self.connectionError = "error.connect"
            }
        }
    }
}

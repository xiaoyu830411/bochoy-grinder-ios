import Foundation
import CoreBluetooth

/// 扫描发现的磨豆机（广播名匹配 CRYSTAL- 前缀）。
public struct DiscoveredGrinder: Equatable, Sendable, Identifiable {
    public let id: UUID // CBPeripheral.identifier，系统分配的稳定设备标识
    public let name: String
    public let rssi: Int

    public init(id: UUID, name: String, rssi: Int) {
        self.id = id
        self.name = name
        self.rssi = rssi
    }
}

/// CoreBluetooth 真实传输层（PROTOCOL.md §2、DECISIONS.md §4）。
///
/// 薄适配器：请求/回调匹配、读与通知的区分、断链清理由 `GATTRequestRouter` 承担（有单测）；
/// 名称过滤与服务校验由 `CrystalDiscovery` 承担（有单测）。本层只做委托接线。
///
/// 生命周期：一台设备一条连接。断链后通知流结束、挂起与后续请求全部失败；
/// 重新连接请创建新实例（AppModel 负责重建 Coordinator）。
public final class CoreBluetoothTransport: NSObject, GATTTransport, @unchecked Sendable {

    private var central: CBCentralManager! // 依赖 self 作 delegate，须在 super.init 后创建
    private let lock = NSLock()
    private let broadcaster = Broadcaster<GATTNotification>()
    private let router: GATTRequestRouter
    private let diagnostics: CoreBluetoothDiagnostics

    private var centralState: CBManagerState = .unknown
    private var stateWaiters: [CheckedContinuation<Void, any Error>] = []
    private var scanContinuation: AsyncStream<DiscoveredGrinder>.Continuation?
    private var seenDeviceIDs: Set<UUID> = []

    private var peripheral: CBPeripheral?
    private var characteristics: [CrystalGATT.Characteristic: CBCharacteristic] = [:]
    private var connectContinuation: CheckedContinuation<Void, any Error>?
    private var servicesContinuation: CheckedContinuation<Void, any Error>?
    private var characteristicsContinuation: CheckedContinuation<Void, any Error>?

    public init(diagnostics: DiagnosticLog? = nil) {
        self.diagnostics = CoreBluetoothDiagnostics(log: diagnostics)
        router = GATTRequestRouter { [broadcaster] characteristic, data in
            broadcaster.yield(GATTNotification(characteristic: characteristic, data: data))
        }
        super.init()
        central = CBCentralManager(delegate: self, queue: DispatchQueue(label: "local.bocai.grinder.ble"))
    }

    // MARK: - GATTTransport

    public var notifications: AsyncStream<GATTNotification> {
        get async { broadcaster.stream }
    }

    public func writeWithResponse(
        _ data: Data,
        to characteristic: CrystalGATT.Characteristic
    ) async throws {
        let (peripheral, cb) = try connection(for: characteristic)
        try await router.waitWrite(for: characteristic) {
            peripheral.writeValue(data, for: cb, type: .withResponse)
        }
    }

    public func read(_ characteristic: CrystalGATT.Characteristic) async throws -> Data {
        let (peripheral, cb) = try connection(for: characteristic)
        return try await router.waitRead(for: characteristic) {
            peripheral.readValue(for: cb)
        }
    }

    public func setNotify(
        _ enabled: Bool,
        for characteristic: CrystalGATT.Characteristic
    ) async throws {
        let (peripheral, cb) = try connection(for: characteristic)
        try await router.waitNotify(for: characteristic) {
            peripheral.setNotifyValue(enabled, for: cb)
        }
    }

    private func connection(
        for characteristic: CrystalGATT.Characteristic
    ) throws -> (CBPeripheral, CBCharacteristic) {
        try lock.withLock {
            guard let peripheral, let cb = characteristics[characteristic] else {
                throw TransportError.notConnected
            }
            return (peripheral, cb)
        }
    }

    // MARK: - 扫描（§2：广播不含服务 UUID，必须全量扫描 + 名称前缀过滤）

    public func scanDevices() async throws -> AsyncStream<DiscoveredGrinder> {
        do {
            try await ensurePoweredOn()
        } catch {
            diagnostics.record(.scanFailed(error: error))
            throw error
        }
        let stream = AsyncStream<DiscoveredGrinder> { continuation in
            lock.withLock {
                scanContinuation?.finish()
                scanContinuation = continuation
                seenDeviceIDs.removeAll()
            }
            continuation.onTermination = { [weak self] _ in
                self?.stopScan()
            }
        }
        diagnostics.record(.scanStarted)
        central.scanForPeripherals(withServices: nil, options: nil)
        return stream
    }

    public func stopScan() {
        central.stopScan()
        // connect 等路径会前置调用 stopScan；只有真在扫描时才记录，避免日志出现无对应 started 的 stopped。
        let wasScanning = lock.withLock {
            let active = scanContinuation != nil
            scanContinuation?.finish()
            scanContinuation = nil
            return active
        }
        if wasScanning {
            diagnostics.record(.scanStopped)
        }
    }

    // MARK: - 连接与服务校验

    public func connect(to deviceID: UUID) async throws {
        diagnostics.record(.connectStarted(id: deviceID))
        stopScan()
        do {
            try await ensurePoweredOn()
        } catch {
            diagnostics.record(.connectFailed(id: deviceID, error: error))
            throw error
        }
        guard let peripheral = central.retrievePeripherals(withIdentifiers: [deviceID]).first else {
            diagnostics.record(.connectFailed(id: deviceID, error: TransportError.deviceNotFound))
            throw TransportError.deviceNotFound
        }
        lock.withLock { self.peripheral = peripheral }
        peripheral.delegate = self

        try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, any Error>) in
            lock.withLock { connectContinuation = continuation }
            central.connect(peripheral, options: nil)
        }

        // §2 连接后校验：必须发现 CRYSTAL 主服务，否则初始化失败并断开。
        diagnostics.record(.servicesStarted(id: deviceID))
        try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, any Error>) in
            lock.withLock { servicesContinuation = continuation }
            peripheral.discoverServices([CrystalGATT.serviceCBUUID])
        }
        let discoveredServices = peripheral.services?.map(\.uuid.uuidString) ?? []
        guard CrystalDiscovery.hasCrystalService(serviceUUIDs: discoveredServices),
              let service = peripheral.services?.first(where: { $0.uuid == CrystalGATT.serviceCBUUID }) else {
            diagnostics.record(.validationFailed(
                id: deviceID,
                reason: "missing service=\(CrystalGATT.serviceUUID) discovered=\(discoveredServices.joined(separator: ","))"
            ))
            diagnostics.record(.disconnectRequested(id: deviceID))
            central.cancelPeripheralConnection(peripheral)
            throw TransportError.missingCrystalService
        }

        diagnostics.record(.characteristicsStarted(id: deviceID))
        try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, any Error>) in
            lock.withLock { characteristicsContinuation = continuation }
            peripheral.discoverCharacteristics(
                CrystalGATT.Characteristic.allCases.map(\.cbUUID), for: service
            )
        }
        let discoveredCharacteristics = service.characteristics?.map(\.uuid.uuidString) ?? []
        if let missing = CrystalDiscovery.missingRequiredCharacteristics(in: discoveredCharacteristics).first {
            diagnostics.record(.validationFailed(
                id: deviceID, reason: "missing required characteristic=\(missing.uuid)"
            ))
            diagnostics.record(.disconnectRequested(id: deviceID))
            central.cancelPeripheralConnection(peripheral)
            throw TransportError.missingCharacteristic(missing.uuid)
        }

        var map: [CrystalGATT.Characteristic: CBCharacteristic] = [:]
        for characteristic in CrystalGATT.Characteristic.allCases {
            guard let cb = service.characteristics?.first(where: { $0.uuid == characteristic.cbUUID }) else {
                diagnostics.record(.optionalCharacteristicMissing(id: deviceID, characteristic: characteristic))
                continue
            }
            map[characteristic] = cb
        }
        lock.withLock { characteristics = map }
    }

    public func disconnect() {
        let peripheral = lock.withLock { self.peripheral }
        diagnostics.record(.disconnectRequested(id: peripheral?.identifier))
        if let peripheral { central.cancelPeripheralConnection(peripheral) }
        handleDisconnect()
    }

    private func ensurePoweredOn() async throws {
        try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, any Error>) in
            lock.withLock {
                switch centralState {
                case .poweredOn:
                    continuation.resume()
                case .unauthorized, .unsupported:
                    continuation.resume(throwing: TransportError.bluetoothUnavailable)
                default:
                    stateWaiters.append(continuation)
                }
            }
        }
    }
}

// MARK: - CBCentralManagerDelegate

extension CoreBluetoothTransport: CBCentralManagerDelegate {

    public func centralManagerDidUpdateState(_ central: CBCentralManager) {
        diagnostics.record(.bluetoothState(central.state))
        lock.lock()
        centralState = central.state
        let waiters = stateWaiters
        if central.state != .unknown, central.state != .resetting {
            stateWaiters.removeAll()
        }
        let poweredOffWhileConnected = central.state == .poweredOff && peripheral != nil
        let disconnectedID = poweredOffWhileConnected ? peripheral?.identifier : nil
        lock.unlock()

        switch central.state {
        case .poweredOn:
            for waiter in waiters { waiter.resume() }
        case .poweredOff, .unauthorized, .unsupported:
            for waiter in waiters { waiter.resume(throwing: TransportError.bluetoothUnavailable) }
        default:
            break
        }
        if poweredOffWhileConnected {
            if let disconnectedID {
                diagnostics.record(.disconnected(id: disconnectedID, error: TransportError.bluetoothUnavailable))
            }
            handleDisconnect()
        }
    }

    public func centralManager(
        _ central: CBCentralManager,
        didDiscover peripheral: CBPeripheral,
        advertisementData: [String: Any],
        rssi RSSI: NSNumber
    ) {
        processDiscovery(
            id: peripheral.identifier,
            advertisedName: advertisementData[CBAdvertisementDataLocalNameKey] as? String,
            peripheralName: peripheral.name,
            rssi: RSSI.intValue
        )
    }

    /// didDiscover 的可测主体：CBPeripheral 无法在测试中构造，广告名称与设备名作为参数传入。
    func processDiscovery(id: UUID, advertisedName: String?, peripheralName: String?, rssi: Int) {
        // 名称可能在广播包也可能在扫描响应中；两处都取不到则放弃（§2）。
        let name = advertisedName ?? peripheralName
        diagnostics.record(.rawDiscovered(id: id, name: name, rssi: rssi))
        guard CrystalDiscovery.isCrystalDevice(name: name) else { return }
        lock.lock()
        guard !seenDeviceIDs.contains(id), let continuation = scanContinuation else {
            lock.unlock()
            return
        }
        seenDeviceIDs.insert(id)
        lock.unlock()
        diagnostics.record(.discovered(id: id, name: name ?? "", rssi: rssi))
        continuation.yield(DiscoveredGrinder(id: id, name: name ?? "", rssi: rssi))
    }

    public func centralManager(_ central: CBCentralManager, didConnect peripheral: CBPeripheral) {
        diagnostics.record(.connectSucceeded(id: peripheral.identifier))
        lock.lock()
        let continuation = connectContinuation
        connectContinuation = nil
        lock.unlock()
        continuation?.resume()
    }

    public func centralManager(
        _ central: CBCentralManager,
        didFailToConnect peripheral: CBPeripheral,
        error: (any Error)?
    ) {
        diagnostics.record(.connectFailed(id: peripheral.identifier, error: error))
        lock.lock()
        let continuation = connectContinuation
        connectContinuation = nil
        lock.unlock()
        continuation?.resume(throwing: error ?? TransportError.disconnected)
    }

    public func centralManager(
        _ central: CBCentralManager,
        didDisconnectPeripheral peripheral: CBPeripheral,
        error: (any Error)?
    ) {
        diagnostics.record(.disconnected(id: peripheral.identifier, error: error))
        handleDisconnect()
    }

    private func handleDisconnect() {
        lock.lock()
        let pendingConnect = connectContinuation
        let pendingServices = servicesContinuation
        let pendingCharacteristics = characteristicsContinuation
        let pendingStateWaiters = stateWaiters
        connectContinuation = nil
        servicesContinuation = nil
        characteristicsContinuation = nil
        stateWaiters.removeAll()
        self.peripheral = nil
        characteristics.removeAll()
        lock.unlock()
        pendingConnect?.resume(throwing: TransportError.disconnected)
        pendingServices?.resume(throwing: TransportError.disconnected)
        pendingCharacteristics?.resume(throwing: TransportError.disconnected)
        for waiter in pendingStateWaiters { waiter.resume(throwing: TransportError.disconnected) }
        router.close(TransportError.disconnected)
        broadcaster.finish()
    }
}

// MARK: - CBPeripheralDelegate

extension CoreBluetoothTransport: CBPeripheralDelegate {

    public func peripheral(_ peripheral: CBPeripheral, didDiscoverServices error: (any Error)?) {
        diagnostics.record(.servicesFinished(
            id: peripheral.identifier,
            services: peripheral.services?.map(\.uuid.uuidString) ?? [],
            error: error
        ))
        lock.lock()
        let continuation = servicesContinuation
        servicesContinuation = nil
        lock.unlock()
        if let error { continuation?.resume(throwing: error) } else { continuation?.resume() }
    }

    public func peripheral(
        _ peripheral: CBPeripheral,
        didDiscoverCharacteristicsFor service: CBService,
        error: (any Error)?
    ) {
        diagnostics.record(.characteristicsFinished(
            id: peripheral.identifier,
            characteristics: service.characteristics?.map(\.uuid.uuidString) ?? [],
            error: error
        ))
        lock.lock()
        let continuation = characteristicsContinuation
        characteristicsContinuation = nil
        lock.unlock()
        if let error { continuation?.resume(throwing: error) } else { continuation?.resume() }
    }

    public func peripheral(
        _ peripheral: CBPeripheral,
        didWriteValueFor characteristic: CBCharacteristic,
        error: (any Error)?
    ) {
        guard let key = CrystalGATT.Characteristic(uuidString: characteristic.uuid.uuidString) else { return }
        diagnostics.record(.gattCallback(
            operation: "write", characteristic: key, data: characteristic.value, error: error
        ))
        router.handleWrite(key, error: error)
    }

    public func peripheral(
        _ peripheral: CBPeripheral,
        didUpdateValueFor characteristic: CBCharacteristic,
        error: (any Error)?
    ) {
        guard let key = CrystalGATT.Characteristic(uuidString: characteristic.uuid.uuidString) else { return }
        diagnostics.record(.gattCallback(
            operation: "valueUpdate", characteristic: key, data: characteristic.value, error: error
        ))
        router.handleValue(key, data: characteristic.value, error: error)
    }

    public func peripheral(
        _ peripheral: CBPeripheral,
        didUpdateNotificationStateFor characteristic: CBCharacteristic,
        error: (any Error)?
    ) {
        guard let key = CrystalGATT.Characteristic(uuidString: characteristic.uuid.uuidString) else { return }
        diagnostics.record(.gattCallback(
            operation: "notifyState", characteristic: key, data: characteristic.value, error: error
        ))
        router.handleNotifyState(key, error: error)
    }
}

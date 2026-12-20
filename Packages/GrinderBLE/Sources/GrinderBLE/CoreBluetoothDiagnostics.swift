import CoreBluetooth
import Foundation

/// CoreBluetooth 的同步 delegate 事件；由真实 transport 在调用与回调现场记录。
enum CoreBluetoothEvent {
    case bluetoothState(CBManagerState)
    case scanStarted
    case scanFailed(error: any Error)
    case scanStopped
    case discovered(id: UUID, name: String, rssi: Int)
    case rawDiscovered(id: UUID, name: String?, rssi: Int)
    case connectStarted(id: UUID)
    case connectSucceeded(id: UUID)
    case connectFailed(id: UUID, error: (any Error)?)
    case servicesStarted(id: UUID)
    case servicesFinished(id: UUID, services: [String], error: (any Error)?)
    case characteristicsStarted(id: UUID)
    case characteristicsFinished(id: UUID, characteristics: [String], error: (any Error)?)
    case validationFailed(id: UUID, reason: String)
    case optionalCharacteristicMissing(id: UUID, characteristic: CrystalGATT.Characteristic)
    case disconnectRequested(id: UUID?)
    case disconnected(id: UUID, error: (any Error)?)
    case gattCallback(
        operation: String,
        characteristic: CrystalGATT.Characteristic,
        data: Data?,
        error: (any Error)?
    )
}

struct CoreBluetoothDiagnostics {
    let log: DiagnosticLog?

    func record(_ event: CoreBluetoothEvent) {
        switch event {
        case .bluetoothState(let state):
            write(.info, "BLUETOOTH", "state=\(stateName(state)) rawValue=\(state.rawValue)")
        case .scanStarted:
            write(.info, "SCAN", "started services=all namePrefix=CRYSTAL-")
        case .scanFailed(let error):
            write(.error, "SCAN", "failed error=\(describe(error))")
        case .scanStopped:
            write(.info, "SCAN", "stopped")
        case .discovered(let id, let name, let rssi):
            write(.info, "DISCOVERY", "device=\(name) id=\(id.uuidString) rssi=\(rssi)")
        case .rawDiscovered(let id, let name, let rssi):
            // 过滤前的原始发现（含被丢弃设备）：区分「没广播」与「被过滤」；name=nil 表示首帧无名。
            write(.debug, "DISCOVERY", "raw id=\(id.uuidString) name=\(name ?? "nil") rssi=\(rssi)")
        case .connectStarted(let id):
            write(.info, "CONNECT", "started id=\(id.uuidString)")
        case .connectSucceeded(let id):
            write(.info, "CONNECT", "succeeded id=\(id.uuidString)")
        case .connectFailed(let id, let error):
            write(.error, "CONNECT", "failed id=\(id.uuidString) error=\(describe(error))")
        case .servicesStarted(let id):
            write(.info, "SERVICES", "started id=\(id.uuidString) service=\(CrystalGATT.serviceUUID)")
        case .servicesFinished(let id, let services, let error):
            let message = "id=\(id.uuidString) services=\(services.joined(separator: ","))"
            if let error {
                write(.error, "SERVICES", "failed \(message) error=\(describe(error))")
            } else {
                write(.info, "SERVICES", "succeeded \(message)")
            }
        case .characteristicsStarted(let id):
            write(.info, "CHARACTERISTICS", "started id=\(id.uuidString)")
        case .characteristicsFinished(let id, let characteristics, let error):
            let message = "id=\(id.uuidString) characteristics=\(characteristics.joined(separator: ","))"
            if let error {
                write(.error, "CHARACTERISTICS", "failed \(message) error=\(describe(error))")
            } else {
                write(.info, "CHARACTERISTICS", "succeeded \(message)")
            }
        case .validationFailed(let id, let reason):
            write(.error, "VALIDATION", "failed id=\(id.uuidString) reason=\(reason)")
        case .optionalCharacteristicMissing(let id, let characteristic):
            write(
                .warning, "CHARACTERISTICS",
                "optionalMissing id=\(id.uuidString) characteristic=\(characteristic) uuid=\(characteristic.uuid)"
            )
        case .disconnectRequested(let id):
            write(.info, "DISCONNECT", "requested device=\(id?.uuidString ?? "none")")
        case .disconnected(let id, let error):
            let message = "received id=\(id.uuidString)"
            if let error {
                write(.error, "DISCONNECT", "\(message) error=\(describe(error))")
            } else {
                write(.info, "DISCONNECT", "\(message) error=none")
            }
        case .gattCallback(let operation, let characteristic, let data, let error):
            let bytes = data.map(BLEDiagnostic.hex) ?? "none"
            let message = "operation=\(operation) characteristic=\(characteristic) "
                + "uuid=\(characteristic.uuid) bytes=\(bytes)"
            if let error {
                write(.error, "GATT_CALLBACK", "failed \(message) error=\(describe(error))")
            } else {
                write(.debug, "GATT_CALLBACK", "received \(message)")
            }
        }
    }

    private func write(_ level: DiagnosticLog.Level, _ category: String, _ message: String) {
        log?.logSync(level, category: category, message: message)
    }

    private func describe(_ error: (any Error)?) -> String {
        error.map(BLEDiagnostic.errorDescription) ?? "unspecified"
    }

    private func stateName(_ state: CBManagerState) -> String {
        switch state {
        case .unknown: "unknown"
        case .resetting: "resetting"
        case .unsupported: "unsupported"
        case .unauthorized: "unauthorized"
        case .poweredOff: "poweredOff"
        case .poweredOn: "poweredOn"
        @unknown default: "future"
        }
    }
}

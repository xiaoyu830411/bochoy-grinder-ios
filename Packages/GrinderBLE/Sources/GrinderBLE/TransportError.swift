import Foundation

/// 传输层错误（CoreBluetooth 适配层与请求路由共用）。
public enum TransportError: Error, Equatable, Sendable {
    case bluetoothUnavailable
    case deviceNotFound
    case missingCrystalService
    case missingCharacteristic(String)
    case notConnected
    case disconnected
    case duplicateRequest
    case timeout
}

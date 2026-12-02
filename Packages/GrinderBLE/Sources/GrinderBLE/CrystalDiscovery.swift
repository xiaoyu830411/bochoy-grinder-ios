import Foundation
import CoreBluetooth

/// 设备发现与服务校验（PROTOCOL.md §2）。
public enum CrystalDiscovery {

    /// 广播名以 `CRYSTAL-` 前缀认领设备；广播名不是身份认证（§2 注意）。
    public static func isCrystalDevice(name: String?) -> Bool {
        guard let name else { return false }
        return name.hasPrefix("CRYSTAL-")
    }

    /// 连接后必须发现 CRYSTAL 主服务，否则连接初始化失败（§2 连接后校验）。
    public static func hasCrystalService(serviceUUIDs: [String]) -> Bool {
        serviceUUIDs.contains { $0.lowercased() == CrystalGATT.serviceUUID }
    }
    static func missingRequiredCharacteristics(in discoveredUUIDs: [String]) -> [CrystalGATT.Characteristic] {
        let discovered = Set(discoveredUUIDs.map { $0.lowercased() })
        return CrystalGATT.requiredCharacteristics.filter { !discovered.contains($0.uuid) }
    }
}

public extension CrystalGATT {
    static var serviceCBUUID: CBUUID {
        CBUUID(string: serviceUUID)
    }
}

public extension CrystalGATT.Characteristic {
    var cbUUID: CBUUID {
        CBUUID(string: uuid)
    }

    /// 从 CoreBluetooth 回调的 UUID 反查特征（大小写不敏感）；未知 UUID 返回 nil。
    init?(uuidString: String) {
        let lowered = uuidString.lowercased()
        guard let match = Self.allCases.first(where: { $0.uuid == lowered }) else { return nil }
        self = match
    }
}

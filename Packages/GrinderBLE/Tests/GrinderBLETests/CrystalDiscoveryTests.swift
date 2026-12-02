import XCTest
@testable import GrinderBLE

/// DECISIONS.md §4 / PROTOCOL.md §2：按名称前缀发现（广播不含服务 UUID），连接后校验主服务。
final class CrystalDiscoveryTests: XCTestCase {

    func test_matchesCrystalPrefix() {
        XCTAssertTrue(CrystalDiscovery.isCrystalDevice(name: "CRYSTAL-E57C"))
        XCTAssertTrue(CrystalDiscovery.isCrystalDevice(name: "CRYSTAL-E580"))
        XCTAssertTrue(CrystalDiscovery.isCrystalDevice(name: "CRYSTAL-0000"))
    }

    func test_rejectsNonCrystalNames() {
        XCTAssertFalse(CrystalDiscovery.isCrystalDevice(name: "Bose SoundLink"))
        XCTAssertFalse(CrystalDiscovery.isCrystalDevice(name: "crystal-e57c"), "前缀大小写敏感（§2 广播名约定）")
        XCTAssertFalse(CrystalDiscovery.isCrystalDevice(name: "X-CRYSTAL-E57C"), "必须以前缀开头，不是包含")
        XCTAssertFalse(CrystalDiscovery.isCrystalDevice(name: ""))
    }

    func test_nilName_rejected() {
        // iOS 广播可能拿不到名称（名称在扫描响应中），不得误认领
        XCTAssertFalse(CrystalDiscovery.isCrystalDevice(name: nil))
    }

    func test_serviceValidation_requiresCrystalService() {
        XCTAssertTrue(CrystalDiscovery.hasCrystalService(serviceUUIDs: [
            "180F", "7fa2d10c-12f3-4b9e-9d77-1a9b65432100"
        ]))
        XCTAssertFalse(CrystalDiscovery.hasCrystalService(serviceUUIDs: ["180F"]))
        XCTAssertFalse(CrystalDiscovery.hasCrystalService(serviceUUIDs: []))
    }

    func test_serviceValidation_caseInsensitiveUUIDComparison() {
        // CoreBluetooth CBUUID 输出可能为大写
        XCTAssertTrue(CrystalDiscovery.hasCrystalService(serviceUUIDs: [
            "7FA2D10C-12F3-4B9E-9D77-1A9B65432100"
        ]))
    }

    func test_characteristicValidation_requiresOnlySystemState() {
        XCTAssertEqual(CrystalGATT.requiredCharacteristics, [.systemState])
    }

    func test_missingSystemState_failsCharacteristicValidation() {
        let discovered = CrystalGATT.Characteristic.allCases
            .filter { $0 != .systemState }
            .map(\.uuid)

        XCTAssertEqual(
            CrystalDiscovery.missingRequiredCharacteristics(in: discovered),
            [.systemState]
        )
    }

    func test_onlyOptionalCharacteristicsMissing_passesCharacteristicValidation() {
        XCTAssertEqual(
            CrystalDiscovery.missingRequiredCharacteristics(
                in: [CrystalGATT.Characteristic.systemState.uuid]
            ),
            []
        )
    }

    func test_cbuuidMapping_roundtrip() {
        XCTAssertEqual(CrystalGATT.serviceCBUUID.uuidString.lowercased(), CrystalGATT.serviceUUID)
        for characteristic in CrystalGATT.Characteristic.allCases {
            XCTAssertEqual(characteristic.cbUUID.uuidString.lowercased(), characteristic.uuid)
        }
    }

    func test_characteristicReverseLookup() {
        XCTAssertEqual(CrystalGATT.Characteristic(uuidString: "7fa2d10c-12f3-4b9e-9d77-1a9b65432104"), .systemState)
        XCTAssertEqual(CrystalGATT.Characteristic(uuidString: "7FA2D10C-12F3-4B9E-9D77-1A9B65432103"), .bootSign, "CBUUID 大写输出")
        XCTAssertNil(CrystalGATT.Characteristic(uuidString: "2A19"))
    }
}

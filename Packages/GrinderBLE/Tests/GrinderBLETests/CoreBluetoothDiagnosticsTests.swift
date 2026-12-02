import CoreBluetooth
import XCTest
@testable import GrinderBLE

final class CoreBluetoothDiagnosticsTests: XCTestCase {

    private let id = UUID(uuidString: "AAAAAAAA-BBBB-CCCC-DDDD-EEEEEEEEEEEE")!

    func test_scanLifecycle_logsDiscoveryIdentityAndRSSI() async {
        let log = DiagnosticLog()
        let diagnostics = CoreBluetoothDiagnostics(log: log)

        diagnostics.record(.scanStarted)
        diagnostics.record(.discovered(id: id, name: "CRYSTAL-E310", rssi: -42))
        diagnostics.record(.scanStopped)

        let entries = await log.entries()
        guard entries.count == 3 else { return XCTFail("扫描生命周期应有 3 条日志") }
        XCTAssertEqual(entries.map(\.category), ["SCAN", "DISCOVERY", "SCAN"])
        XCTAssertEqual(entries[1].message, "device=CRYSTAL-E310 id=\(id.uuidString) rssi=-42")
    }

    func test_scanFailure_preservesUnderlyingError() async {
        let log = DiagnosticLog()
        let diagnostics = CoreBluetoothDiagnostics(log: log)

        diagnostics.record(.scanFailed(error: TransportError.bluetoothUnavailable))

        let entries = await log.entries()
        guard let entry = entries.first else { return XCTFail("扫描失败必须记录") }
        XCTAssertEqual(entry.category, "SCAN")
        XCTAssertEqual(entry.level, .error)
        XCTAssertTrue(entry.message.contains("bluetoothUnavailable"))
        XCTAssertTrue(entry.message.contains("domain="))
        XCTAssertTrue(entry.message.contains("code="))
    }

    func test_connectionFailure_preservesUnderlyingError() async {
        let log = DiagnosticLog()
        let diagnostics = CoreBluetoothDiagnostics(log: log)
        let error = NSError(domain: CBErrorDomain, code: CBError.connectionTimeout.rawValue)

        diagnostics.record(.connectStarted(id: id))
        diagnostics.record(.connectFailed(id: id, error: error))

        let entries = await log.entries()
        guard entries.count == 2 else { return XCTFail("连接发起与失败应有 2 条日志") }
        XCTAssertEqual(entries.map(\.category), ["CONNECT", "CONNECT"])
        XCTAssertEqual(entries.map(\.level), [.info, .error])
        XCTAssertTrue(entries[0].message.contains("started id=\(id.uuidString)"))
        XCTAssertTrue(entries[1].message.contains("failed id=\(id.uuidString)"))
        XCTAssertTrue(entries[1].message.contains("domain=\(CBErrorDomain)"))
        XCTAssertTrue(entries[1].message.contains("code=\(CBError.connectionTimeout.rawValue)"))
    }

    func test_serviceAndCharacteristicResults_includeDiscoveredUUIDs() async {
        let log = DiagnosticLog()
        let diagnostics = CoreBluetoothDiagnostics(log: log)
        let services = [CrystalGATT.serviceUUID]
        let characteristics = [CrystalGATT.Characteristic.systemState.uuid]

        diagnostics.record(.servicesStarted(id: id))
        diagnostics.record(.servicesFinished(id: id, services: services, error: nil))
        diagnostics.record(.characteristicsStarted(id: id))
        diagnostics.record(.characteristicsFinished(id: id, characteristics: characteristics, error: nil))

        let entries = await log.entries()
        guard entries.count == 4 else { return XCTFail("服务与特征发现应有 4 条日志") }
        XCTAssertEqual(entries.map(\.category), ["SERVICES", "SERVICES", "CHARACTERISTICS", "CHARACTERISTICS"])
        XCTAssertTrue(entries[1].message.contains(CrystalGATT.serviceUUID))
        XCTAssertTrue(entries[3].message.contains(CrystalGATT.Characteristic.systemState.uuid))
    }

    func test_validationFailure_logsMissingRequirement() async {
        let log = DiagnosticLog()
        let diagnostics = CoreBluetoothDiagnostics(log: log)
        let reason = "missing characteristic=\(CrystalGATT.Characteristic.bootSign.uuid)"

        diagnostics.record(.validationFailed(id: id, reason: reason))

        let entries = await log.entries()
        guard let entry = entries.first else { return XCTFail("校验失败必须记录") }
        XCTAssertEqual(entry.category, "VALIDATION")
        XCTAssertEqual(entry.level, .error)
        XCTAssertTrue(entry.message.contains(reason))
    }

    func test_optionalCharacteristicMissing_logsWarningAndUUID() async {
        let log = DiagnosticLog()
        let diagnostics = CoreBluetoothDiagnostics(log: log)

        diagnostics.record(.optionalCharacteristicMissing(id: id, characteristic: .bootSign))

        let entries = await log.entries()
        guard let entry = entries.first else { return XCTFail("可选特征缺失必须记录") }
        XCTAssertEqual(entry.category, "CHARACTERISTICS")
        XCTAssertEqual(entry.level, .warning)
        XCTAssertTrue(entry.message.contains("optionalMissing id=\(id.uuidString)"))
        XCTAssertTrue(entry.message.contains("characteristic=bootSign"))
        XCTAssertTrue(entry.message.contains(CrystalGATT.Characteristic.bootSign.uuid))
    }

    func test_bluetoothAndDisconnectCallbacks_logStateAndError() async {
        let log = DiagnosticLog()
        let diagnostics = CoreBluetoothDiagnostics(log: log)
        let error = NSError(domain: CBErrorDomain, code: CBError.peripheralDisconnected.rawValue)

        diagnostics.record(.bluetoothState(.poweredOn))
        diagnostics.record(.disconnected(id: id, error: error))

        let entries = await log.entries()
        guard entries.count == 2 else { return XCTFail("蓝牙状态和断连应各有一条日志") }
        XCTAssertEqual(entries[0].category, "BLUETOOTH")
        XCTAssertTrue(entries[0].message.contains("poweredOn"))
        XCTAssertEqual(entries[1].category, "DISCONNECT")
        XCTAssertEqual(entries[1].level, .error)
        XCTAssertTrue(entries[1].message.contains("domain=\(CBErrorDomain)"))
    }

    func test_gattCallbackError_logsCharacteristicPayloadAndUnderlyingError() async {
        let log = DiagnosticLog()
        let diagnostics = CoreBluetoothDiagnostics(log: log)
        let error = NSError(domain: CBATTErrorDomain, code: CBATTError.readNotPermitted.rawValue)

        diagnostics.record(.gattCallback(
            operation: "read", characteristic: .systemState, data: Data([0x00, 0x01]), error: error
        ))

        let entries = await log.entries()
        guard let entry = entries.first else { return XCTFail("GATT 回调必须记录") }
        XCTAssertEqual(entry.category, "GATT_CALLBACK")
        XCTAssertEqual(entry.level, .error)
        XCTAssertTrue(entry.message.contains("operation=read"))
        XCTAssertTrue(entry.message.contains("characteristic=systemState"))
        XCTAssertTrue(entry.message.contains("bytes=00 01"))
        XCTAssertTrue(entry.message.contains("domain=\(CBATTErrorDomain)"))
        XCTAssertTrue(entry.message.contains("code=\(CBATTError.readNotPermitted.rawValue)"))
    }
}

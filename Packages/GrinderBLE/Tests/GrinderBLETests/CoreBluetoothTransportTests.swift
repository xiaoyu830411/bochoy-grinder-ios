import XCTest
@testable import GrinderBLE

final class CoreBluetoothTransportTests: XCTestCase {

    func test_discoveryFilteredOutByName_stillLogsRawDiscoveryBeforeFiltering() async {
        let log = DiagnosticLog()
        let transport = CoreBluetoothTransport(diagnostics: log)
        let id = UUID()

        transport.processDiscovery(id: id, advertisedName: nil, peripheralName: "SomeHeadphones", rssi: -62)

        let entries = await log.entries()
        guard let entry = entries.first(where: {
            $0.category == "DISCOVERY" && $0.level == .debug && $0.message.contains("raw")
        }) else {
            return XCTFail("被名称过滤丢弃的设备也必须留下过滤前 raw 发现记录，实际为 \(entries.map(\.message))")
        }
        XCTAssertTrue(entry.message.contains(id.uuidString))
        XCTAssertTrue(entry.message.contains("SomeHeadphones"))
    }

    func test_discoveryWithoutAnyName_logsRawDiscoveryWithNilName() async {
        let log = DiagnosticLog()
        let transport = CoreBluetoothTransport(diagnostics: log)

        transport.processDiscovery(id: UUID(), advertisedName: nil, peripheralName: nil, rssi: -80)

        let entries = await log.entries()
        guard let entry = entries.first(where: {
            $0.category == "DISCOVERY" && $0.level == .debug && $0.message.contains("raw")
        }) else {
            return XCTFail("首帧无名的设备也必须留下 raw 发现记录，实际为 \(entries.map(\.message))")
        }
        XCTAssertTrue(entry.message.contains("name=nil"), "无名必须显式记为 nil 以区分空串，实际为 \(entry.message)")
    }

    func test_stopScan_whenNotScanning_doesNotLogStopped() async {
        let log = DiagnosticLog()
        let transport = CoreBluetoothTransport(diagnostics: log)

        transport.stopScan()

        let entries = await log.entries()
        XCTAssertFalse(
            entries.contains { $0.category == "SCAN" && $0.message.contains("stopped") },
            "未在扫描时的 stopScan（如 connect 前置调用）不得记录 SCAN: stopped，实际为 \(entries.map(\.message))"
        )
    }

    func test_activeDisconnect_isLoggedSynchronously() async {
        let log = DiagnosticLog()
        let transport = CoreBluetoothTransport(diagnostics: log)

        transport.disconnect()

        let entries = await log.entries()
        guard let entry = entries.first(where: { $0.category == "DISCONNECT" }) else {
            return XCTFail("主动断开必须写入日志，实际为 \(entries.map(\.message))")
        }
        XCTAssertEqual(entry.level, .info)
        XCTAssertTrue(entry.message.contains("requested"))
    }
}

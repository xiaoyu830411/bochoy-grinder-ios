import XCTest
@testable import GrinderBLE

/// 本地诊断日志（DECISIONS.md §5）：BLE 收发与状态变迁可导出，真机排障必需。
final class DiagnosticLogTests: XCTestCase {

    private let t0 = Date(timeIntervalSince1970: 0)

    func test_appendsEntriesInOrder() async {
        let log = DiagnosticLog()
        await log.log(.info, category: "ble", message: "connected", at: t0)
        await log.log(.warning, category: "ble", message: "notify dropped", at: t0)
        let entries = await log.entries()
        XCTAssertEqual(entries.map(\.message), ["connected", "notify dropped"])
        XCTAssertEqual(entries.map(\.level), [.info, .warning])
        XCTAssertEqual(entries.map(\.category), ["ble", "ble"])
    }

    func test_evictsOldestBeyondCapacity() async {
        let log = DiagnosticLog(capacity: 3)
        for index in 0..<5 {
            await log.log(.debug, category: "ble", message: "m\(index)", at: t0)
        }
        let entries = await log.entries()
        XCTAssertEqual(entries.map(\.message), ["m2", "m3", "m4"], "环形缓冲：超容量淘汰最旧条目")
    }

    func test_export_formatsOneLinePerEntry_withISO8601() async {
        let log = DiagnosticLog()
        await log.log(.error, category: "ble", message: "write failed 0x2103", at: t0)
        let text = await log.export()
        XCTAssertEqual(text, "1970-01-01T00:00:00Z [ERROR] ble: write failed 0x2103\n")
    }

    func test_syncCallbackEntries_areImmediatelyExportedInCallOrder() async {
        let log = DiagnosticLog()
        log.logSync(.info, category: "BLE", message: "connect started", at: t0)
        log.logSync(.debug, category: "BLE", message: "services discovered", at: t0)

        let text = await log.export()

        XCTAssertEqual(
            text,
            "1970-01-01T00:00:00Z [INFO] BLE: connect started\n"
                + "1970-01-01T00:00:00Z [DEBUG] BLE: services discovered\n"
        )
    }

    func test_export_emptyLog_isEmptyString() async {
        let log = DiagnosticLog()
        let text = await log.export()
        XCTAssertEqual(text, "")
    }

    func test_clear_removesAllEntries() async {
        let log = DiagnosticLog()
        await log.log(.info, category: "ble", message: "x", at: t0)
        await log.clear()
        let entries = await log.entries()
        XCTAssertTrue(entries.isEmpty)
    }

    func test_exportMultiline_messagesJoinedByNewline() async {
        let log = DiagnosticLog()
        await log.log(.info, category: "a", message: "one", at: t0)
        await log.log(.info, category: "b", message: "two", at: t0)
        let text = await log.export()
        XCTAssertEqual(text, "1970-01-01T00:00:00Z [INFO] a: one\n1970-01-01T00:00:00Z [INFO] b: two\n")
    }
}

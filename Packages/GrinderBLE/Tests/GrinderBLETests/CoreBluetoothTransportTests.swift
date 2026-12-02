import XCTest
@testable import GrinderBLE

final class CoreBluetoothTransportTests: XCTestCase {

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

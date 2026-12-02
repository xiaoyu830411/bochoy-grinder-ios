import XCTest
@testable import GrinderBLE

final class LoggingGATTTransportTests: XCTestCase {

    func test_readFailure_logsCallAndUnderlyingError() async {
        let fake = FakeTransport()
        await fake.setReadFailures([.systemState])
        let log = DiagnosticLog()
        let transport = LoggingGATTTransport(transport: fake, diagnostics: log)

        await XCTAssertThrowsErrorAsync(try await transport.read(.systemState))

        let entries = await log.entries()
        guard entries.count == 2 else {
            return XCTFail("应记录读取发起与失败，实际为 \(entries.map(\.message))")
        }
        XCTAssertEqual(entries.map(\.category), ["GATT_READ", "GATT_READ"])
        XCTAssertEqual(entries.map(\.level), [.debug, .error])
        XCTAssertTrue(entries[0].message.contains("started characteristic=systemState"))
        XCTAssertTrue(entries[0].message.contains(CrystalGATT.Characteristic.systemState.uuid))
        XCTAssertTrue(entries[1].message.contains("failed characteristic=systemState"))
        XCTAssertTrue(entries[1].message.contains("readFailed"))
        XCTAssertTrue(entries[1].message.contains("domain="))
        XCTAssertTrue(entries[1].message.contains("code="))
    }

    func test_readSuccess_logsReturnedBytes() async throws {
        let fake = FakeTransport()
        await fake.setReadValues([.servoAngle: 0x0304])
        let log = DiagnosticLog()
        let transport = LoggingGATTTransport(transport: fake, diagnostics: log)

        let value = try await transport.read(.servoAngle)

        XCTAssertEqual(value, Data([0x03, 0x04]))
        let entries = await log.entries()
        guard entries.count == 2 else {
            return XCTFail("应记录读取发起与成功，实际为 \(entries.map(\.message))")
        }
        XCTAssertEqual(entries[1].category, "GATT_READ")
        XCTAssertEqual(entries[1].level, .info)
        XCTAssertTrue(entries[1].message.contains("succeeded characteristic=servoAngle"))
        XCTAssertTrue(entries[1].message.contains("bytes=03 04"))
    }

    func test_writeSuccess_logsCharacteristicUUIDAndPayload() async throws {
        let fake = FakeTransport()
        let log = DiagnosticLog()
        let transport = LoggingGATTTransport(transport: fake, diagnostics: log)

        try await transport.writeWithResponse(Data([0x00, 0x05]), to: .bootSign)

        let entries = await log.entries()
        guard entries.count == 2 else {
            return XCTFail("应记录写入发起与成功，实际为 \(entries.map(\.message))")
        }
        XCTAssertEqual(entries.map(\.category), ["GATT_WRITE", "GATT_WRITE"])
        XCTAssertEqual(entries.map(\.level), [.debug, .info])
        for entry in entries {
            XCTAssertTrue(entry.message.contains("characteristic=bootSign"))
            XCTAssertTrue(entry.message.contains(CrystalGATT.Characteristic.bootSign.uuid))
            XCTAssertTrue(entry.message.contains("bytes=00 05"))
        }
        XCTAssertTrue(entries[0].message.contains("started"))
        XCTAssertTrue(entries[1].message.contains("succeeded"))
    }

    func test_writeFailure_logsUnderlyingErrorAndRethrows() async {
        let fake = FakeTransport()
        await fake.setWriteFailures([.bootSign])
        let log = DiagnosticLog()
        let transport = LoggingGATTTransport(transport: fake, diagnostics: log)

        await XCTAssertThrowsErrorAsync(try await transport.writeWithResponse(Data([0x00, 0x04]), to: .bootSign))

        let entries = await log.entries()
        guard entries.count == 2 else {
            return XCTFail("应记录写入发起与失败，实际为 \(entries.map(\.message))")
        }
        XCTAssertEqual(entries[1].category, "GATT_WRITE")
        XCTAssertEqual(entries[1].level, .error)
        XCTAssertTrue(entries[1].message.contains("failed characteristic=bootSign"))
        XCTAssertTrue(entries[1].message.contains("bytes=00 04"))
        XCTAssertTrue(entries[1].message.contains("writeFailed"))
        XCTAssertTrue(entries[1].message.contains("domain="))
        XCTAssertTrue(entries[1].message.contains("code="))
    }

    func test_subscriptionChanges_logEnabledValueAndSuccessfulResults() async throws {
        let fake = FakeTransport()
        let log = DiagnosticLog()
        let transport = LoggingGATTTransport(transport: fake, diagnostics: log)

        try await transport.setNotify(true, for: .systemState)
        try await transport.setNotify(false, for: .systemState)

        let entries = await log.entries()
        guard entries.count == 4 else {
            return XCTFail("每次订阅变更应记录发起与成功，实际为 \(entries.map(\.message))")
        }
        XCTAssertEqual(entries.map(\.category), Array(repeating: "GATT_NOTIFY", count: 4))
        XCTAssertEqual(entries.map(\.level), [.debug, .info, .debug, .info])
        XCTAssertTrue(entries[0].message.contains("started characteristic=systemState"))
        XCTAssertTrue(entries[0].message.contains("enabled=true"))
        XCTAssertTrue(entries[0].message.contains(CrystalGATT.Characteristic.systemState.uuid))
        XCTAssertTrue(entries[1].message.contains("succeeded characteristic=systemState"))
        XCTAssertTrue(entries[1].message.contains("enabled=true"))
        XCTAssertTrue(entries[2].message.contains("enabled=false"))
        XCTAssertTrue(entries[3].message.contains("enabled=false"))
    }

    func test_subscriptionFailure_logsUnderlyingErrorAndRethrows() async {
        let fake = FakeTransport()
        await fake.setSubscribeFailures([.motorRPM])
        let log = DiagnosticLog()
        let transport = LoggingGATTTransport(transport: fake, diagnostics: log)

        await XCTAssertThrowsErrorAsync(try await transport.setNotify(true, for: .motorRPM))

        let entries = await log.entries()
        guard entries.count == 2 else {
            return XCTFail("应记录订阅发起与失败，实际为 \(entries.map(\.message))")
        }
        XCTAssertEqual(entries[1].category, "GATT_NOTIFY")
        XCTAssertEqual(entries[1].level, .error)
        XCTAssertTrue(entries[1].message.contains("failed characteristic=motorRPM"))
        XCTAssertTrue(entries[1].message.contains("enabled=true"))
        XCTAssertTrue(entries[1].message.contains("subscribeFailed"))
        XCTAssertTrue(entries[1].message.contains("domain="))
        XCTAssertTrue(entries[1].message.contains("code="))
    }
}

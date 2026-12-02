import Foundation

enum BLEDiagnostic {
    static func errorDescription(_ error: any Error) -> String {
        let nsError = error as NSError
        return "\(String(describing: error)) domain=\(nsError.domain) code=\(nsError.code)"
    }

    static func hex(_ data: Data) -> String {
        data.map { String(format: "%02X", $0) }.joined(separator: " ")
    }
}

/// 在真实与假传输层共同的 GATT 边界记录每一次设备调用。
public struct LoggingGATTTransport: GATTTransport {
    private let transport: any GATTTransport
    private let diagnostics: DiagnosticLog

    public init(transport: any GATTTransport, diagnostics: DiagnosticLog) {
        self.transport = transport
        self.diagnostics = diagnostics
    }

    public var notifications: AsyncStream<GATTNotification> {
        get async { await transport.notifications }
    }

    public func writeWithResponse(
        _ data: Data,
        to characteristic: CrystalGATT.Characteristic
    ) async throws {
        let identity = "characteristic=\(characteristic) uuid=\(characteristic.uuid)"
        diagnostics.logSync(
            .debug, category: "GATT_WRITE",
            message: "started \(identity) bytes=\(BLEDiagnostic.hex(data))"
        )
        do {
            try await transport.writeWithResponse(data, to: characteristic)
            diagnostics.logSync(
                .info, category: "GATT_WRITE",
                message: "succeeded \(identity) bytes=\(BLEDiagnostic.hex(data))"
            )
        } catch {
            diagnostics.logSync(
                .error, category: "GATT_WRITE",
                message: "failed \(identity) bytes=\(BLEDiagnostic.hex(data)) error=\(BLEDiagnostic.errorDescription(error))"
            )
            throw error
        }
    }

    public func read(_ characteristic: CrystalGATT.Characteristic) async throws -> Data {
        let identity = "characteristic=\(characteristic) uuid=\(characteristic.uuid)"
        diagnostics.logSync(.debug, category: "GATT_READ", message: "started \(identity)")
        do {
            let data = try await transport.read(characteristic)
            diagnostics.logSync(
                .info, category: "GATT_READ",
                message: "succeeded \(identity) bytes=\(BLEDiagnostic.hex(data))"
            )
            return data
        } catch {
            diagnostics.logSync(
                .error, category: "GATT_READ",
                message: "failed \(identity) error=\(BLEDiagnostic.errorDescription(error))"
            )
            throw error
        }
    }

    public func setNotify(
        _ enabled: Bool,
        for characteristic: CrystalGATT.Characteristic
    ) async throws {
        let identity = "characteristic=\(characteristic) uuid=\(characteristic.uuid) enabled=\(enabled)"
        diagnostics.logSync(.debug, category: "GATT_NOTIFY", message: "started \(identity)")
        do {
            try await transport.setNotify(enabled, for: characteristic)
            diagnostics.logSync(.info, category: "GATT_NOTIFY", message: "succeeded \(identity)")
        } catch {
            diagnostics.logSync(
                .error, category: "GATT_NOTIFY",
                message: "failed \(identity) error=\(BLEDiagnostic.errorDescription(error))"
            )
            throw error
        }
    }
}

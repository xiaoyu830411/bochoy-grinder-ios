import XCTest
@testable import GrinderBLE

/// PROTOCOL.md §3 GATT 服务与特征值、§5 命令定义、§4.3 写入校验。
final class CrystalGATTTests: XCTestCase {

    // MARK: - UUID（§3 表格逐条）

    func test_serviceUUID() {
        XCTAssertEqual(CrystalGATT.serviceUUID, "7fa2d10c-12f3-4b9e-9d77-1a9b65432100")
    }

    func test_characteristicUUIDs() {
        XCTAssertEqual(CrystalGATT.Characteristic.motorRPM.uuid, "7fa2d10c-12f3-4b9e-9d77-1a9b65432101")
        XCTAssertEqual(CrystalGATT.Characteristic.feedRPM.uuid, "7fa2d10c-12f3-4b9e-9d77-1a9b65432102")
        XCTAssertEqual(CrystalGATT.Characteristic.bootSign.uuid, "7fa2d10c-12f3-4b9e-9d77-1a9b65432103")
        XCTAssertEqual(CrystalGATT.Characteristic.systemState.uuid, "7fa2d10c-12f3-4b9e-9d77-1a9b65432104")
        XCTAssertEqual(CrystalGATT.Characteristic.servoAngle.uuid, "7fa2d10c-12f3-4b9e-9d77-1a9b65432105")
        XCTAssertEqual(CrystalGATT.Characteristic.targetAngle.uuid, "7fa2d10c-12f3-4b9e-9d77-1a9b65432106")
    }

    // MARK: - 订阅要求（§3.1）

    func test_requiredSubscriptions_areSystemStateServoAngleMotorRPM() {
        XCTAssertEqual(
            Set(CrystalGATT.requiredSubscriptions),
            [.systemState, .servoAngle, .motorRPM]
        )
    }

    func test_optionalSubscriptions_areTargetAngleFeedRPM() {
        XCTAssertEqual(Set(CrystalGATT.optionalSubscriptions), [.targetAngle, .feedRPM])
    }

    // MARK: - 数值范围（§3 有效值）

    func test_validRanges() {
        XCTAssertEqual(CrystalGATT.Characteristic.motorRPM.validRange, 0...1500)
        XCTAssertEqual(CrystalGATT.Characteristic.feedRPM.validRange, 0...150)
        XCTAssertEqual(CrystalGATT.Characteristic.targetAngle.validRange, 0...1500)
        XCTAssertEqual(CrystalGATT.Characteristic.servoAngle.validRange, 0...1500)
    }

    // MARK: - BOOT_SIGN 命令（§5.1）

    func test_bootSignCommands() {
        XCTAssertEqual(CrystalGATT.BootCommand.manualStart.rawValue, 1)
        XCTAssertEqual(CrystalGATT.BootCommand.timedStart.rawValue, 2)
        XCTAssertEqual(CrystalGATT.BootCommand.smartStart.rawValue, 3)
        XCTAssertEqual(CrystalGATT.BootCommand.stop.rawValue, 4)
        XCTAssertEqual(CrystalGATT.BootCommand.applyTarget.rawValue, 5)
    }

    func test_bootSign_rejectsReservedValues() {
        // §5.1：0、6–10 未定义/保留，不要发送
        for reserved: UInt16 in [0, 6, 7, 8, 9, 10] {
            XCTAssertNil(CrystalGATT.BootCommand(rawValue: reserved), "保留值 \(reserved) 不得构造出命令")
        }
    }

    // MARK: - 写入前校验（§4.3、§5：客户端应先校验再发送）

    func test_validatesInRangeValues() {
        XCTAssertTrue(CrystalGATT.validate(value: 1500, for: .motorRPM))
        XCTAssertTrue(CrystalGATT.validate(value: 150, for: .feedRPM))
        XCTAssertTrue(CrystalGATT.validate(value: 0, for: .targetAngle))
    }

    func test_rejectsOutOfRangeValues() {
        XCTAssertFalse(CrystalGATT.validate(value: 1501, for: .motorRPM))
        XCTAssertFalse(CrystalGATT.validate(value: 151, for: .feedRPM))
        XCTAssertFalse(CrystalGATT.validate(value: 1501, for: .targetAngle))
    }

    func test_rejectsWritesToReadOnlySemantics() {
        // §5.1/§10.7：不要向 SYS_STATE / SERVO_ANGLE 写入
        XCTAssertFalse(CrystalGATT.validate(value: 0, for: .systemState))
        XCTAssertFalse(CrystalGATT.validate(value: 830, for: .servoAngle))
    }
}

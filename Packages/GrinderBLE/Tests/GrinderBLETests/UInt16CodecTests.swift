import XCTest
@testable import GrinderBLE

/// PROTOCOL.md §13 测试向量：逐条对应一个测试。
/// 2 字节大端 uint16 编解码。
final class UInt16CodecTests: XCTestCase {

    func test_encode_autoStartSign3_produces00_03() {
        XCTAssertEqual(CrystalCodec.encode(3), Data([0x00, 0x03]))
    }

    func test_encode_stopSign4_produces00_04() {
        XCTAssertEqual(CrystalCodec.encode(4), Data([0x00, 0x04]))
    }

    func test_encode_applyTargetSign5_produces00_05() {
        XCTAssertEqual(CrystalCodec.encode(5), Data([0x00, 0x05]))
    }

    func test_encode_targetAngle830_produces03_3E() {
        XCTAssertEqual(CrystalCodec.encode(830), Data([0x03, 0x3E]))
    }

    func test_encode_motor1200_produces04_B0() {
        XCTAssertEqual(CrystalCodec.encode(1200), Data([0x04, 0xB0]))
    }

    func test_encode_feed88_produces00_58() {
        XCTAssertEqual(CrystalCodec.encode(88), Data([0x00, 0x58]))
    }

    func test_encode_boundary1500_produces05_DC() {
        XCTAssertEqual(CrystalCodec.encode(1500), Data([0x05, 0xDC]))
    }

    func test_encode_zero_produces00_00() {
        XCTAssertEqual(CrystalCodec.encode(0), Data([0x00, 0x00]))
    }

    func test_decode_03_3E_yields830() {
        XCTAssertEqual(CrystalCodec.decode(Data([0x03, 0x3E])), 830)
    }

    func test_decode_rejectsLittleEndianTrap() {
        // 3E 03 是小端排列，按大端解析必须得到 15875 而非 830（§4.2 常见错误表）
        XCTAssertEqual(CrystalCodec.decode(Data([0x3E, 0x03])), 15875)
    }

    func test_decode_rejectsASCIIStringBytes() {
        // "Az4=" 的 ASCII 字节不是合法协议值（§4.2）
        XCTAssertNil(CrystalCodec.decode(Data("Az4=".utf8)))
    }

    func test_decode_discardsWrongLength_insteadOfTreatingAsZero() {
        // §6.3：长度 ≠ 2 的数据应丢弃并记录，不能按 0 处理
        XCTAssertNil(CrystalCodec.decode(Data([0x00])))
        XCTAssertNil(CrystalCodec.decode(Data([0x00, 0x00, 0x00])))
        XCTAssertNil(CrystalCodec.decode(Data()))
    }

    func test_roundTrip_allDocumentedVectors() {
        for value in [0, 1, 3, 4, 5, 88, 150, 830, 1200, 1500] as [UInt16] {
            XCTAssertEqual(CrystalCodec.decode(CrystalCodec.encode(value)), value)
        }
    }
}

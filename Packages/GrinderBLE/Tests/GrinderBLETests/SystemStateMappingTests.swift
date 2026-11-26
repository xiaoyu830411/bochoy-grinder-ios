import XCTest
@testable import GrinderBLE

/// PROTOCOL.md §6.1 系统状态映射；§10.5：未定义状态不能被当作空闲。
final class SystemStateMappingTests: XCTestCase {

    func test_zero_mapsToIdle() {
        XCTAssertEqual(GrinderSystemState(rawValue: 0), .idle)
    }

    func test_one_mapsToGrinding() {
        XCTAssertEqual(GrinderSystemState(rawValue: 1), .grinding)
    }

    func test_undefinedValues_mapToUnknown_notIdle() {
        // §6.1：2–65535 协议未定义；现有插件"非 1 即 idle"是兼容性缺口，新客户端不得复制
        for raw: UInt16 in [2, 3, 100, 255, 830, 65535] {
            let state = GrinderSystemState(rawValue: raw)
            XCTAssertEqual(state, .unknown(raw), "未定义值 \(raw) 必须映射为 unknown")
            XCTAssertNotEqual(state, .idle, "未定义值 \(raw) 绝不能映射为 idle")
            XCTAssertFalse(state.isKnownSafeIdle, "未定义值 \(raw) 不得被视为安全空闲")
        }
    }

    func test_idle_isKnownSafeIdle() {
        XCTAssertTrue(GrinderSystemState.idle.isKnownSafeIdle)
    }

    func test_grinding_isNotIdle() {
        XCTAssertFalse(GrinderSystemState.grinding.isKnownSafeIdle)
    }

    func test_decodingNotification_usesBigEndianUint16() {
        // 通知同样按 2 字节大端解析（§6.3）
        XCTAssertEqual(GrinderSystemState(notificationData: Data([0x00, 0x01])), .grinding)
        XCTAssertEqual(GrinderSystemState(notificationData: Data([0x00, 0x00])), .idle)
    }

    func test_decodingNotification_discardsWrongLength() {
        // §6.3：长度 ≠ 2 的数据应丢弃，不能按 0（idle）处理
        XCTAssertNil(GrinderSystemState(notificationData: Data([0x01])))
        XCTAssertNil(GrinderSystemState(notificationData: Data()))
        XCTAssertNil(GrinderSystemState(notificationData: Data([0x00, 0x01, 0x00])))
    }
}

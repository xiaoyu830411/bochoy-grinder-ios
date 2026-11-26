import XCTest
@testable import GrinderBLE

/// 通知通道（§6）：GATT 通知以流形式进入控制器与上层；
/// FakeTransport 可模拟设备主动通知（§6.3 去重意味着通知不总是到达）。
final class NotificationStreamTests: XCTestCase {

    func test_simulatedNotification_isDeliveredToStream() async {
        let fake = FakeTransport()
        let stream = await fake.notifications
        let task = Task { await stream.first { _ in true } }
        await fake.simulateNotification(characteristic: .systemState, value: 1)
        let notification = await task.value
        XCTAssertEqual(notification?.characteristic, .systemState)
        XCTAssertEqual(CrystalCodec.decode(notification?.data ?? Data()), 1)
    }

    func test_simulatedNotification_wrongLengthStillDelivered_consumerMustDiscard() async {
        // 传输层原样转发字节；长度校验由消费方负责（§6.3）
        let fake = FakeTransport()
        let stream = await fake.notifications
        let task = Task { await stream.first { _ in true } }
        await fake.simulateRawNotification(characteristic: .servoAngle, data: Data([0x03]))
        let notification = await task.value
        XCTAssertEqual(notification?.characteristic, .servoAngle)
        XCTAssertNil(CrystalCodec.decode(notification?.data ?? Data()))
    }

    func test_reset_closesNotificationStream() async {
        let fake = FakeTransport()
        let stream = await fake.notifications
        let task = Task { await stream.first { _ in true } }
        await fake.reset()
        let notification = await task.value
        XCTAssertNil(notification, "reset 后流应结束，模拟断链（§7 断连后不再发布通知）")
    }
}

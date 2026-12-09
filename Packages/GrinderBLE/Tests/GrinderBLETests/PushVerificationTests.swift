import XCTest
@testable import GrinderBLE

/// DECISIONS.md §4：刀盘调整真实结束后，单次回读 SERVO_ANGLE / MT_RPM / XD_RPM 与目标值比对，
/// 一致才解锁滑动启动；不一致显示"未到位"，永不显示"已调整到位"。
final class PushVerificationTests: XCTestCase {

    private let apply = CrystalGATT.BootCommand.applyTarget.rawValue

    func test_adjustmentPushThenFinalVerification_writesThenReadsBackInOrder() async throws {
        let fake = FakeTransport()
        await fake.setReadValues([.servoAngle: 830, .motorRPM: 1200, .feedRPM: 88])
        let sut = GrinderController(transport: fake)
        try await sut.pushAllForAdjustment(grind: 830, motor: 1200, feed: 88)
        try await sut.verifyParameters(grind: 830, motor: 1200, feed: 88)
        let ops = await fake.snapshotOps()
        XCTAssertEqual(ops, [
            .read(.systemState),
            .write(.targetAngle, 830), .write(.bootSign, apply),
            .write(.motorRPM, 1200), .write(.feedRPM, 88),
            .read(.servoAngle), .read(.motorRPM), .read(.feedRPM)
        ])
    }

    func test_adjustmentPush_updatesSnapshotAfterWrites() async throws {
        let fake = FakeTransport()
        await fake.setReadValues([.servoAngle: 830, .motorRPM: 1200, .feedRPM: 88])
        let sut = GrinderController(transport: fake)
        try await sut.pushAllForAdjustment(grind: 830, motor: 1200, feed: 88)
        let snapshot = await sut.snapshot
        XCTAssertEqual(snapshot.currentSetting, 830)
        XCTAssertEqual(snapshot.motorRPM, 1200)
        XCTAssertEqual(snapshot.feed, 88)
    }

    func test_finalVerification_readsEachSettingExactlyOnce() async throws {
        let fake = FakeTransport()
        await fake.setReadValues([.servoAngle: 830, .motorRPM: 1200, .feedRPM: 88])
        let sut = GrinderController(transport: fake)

        try await sut.verifyParameters(grind: 830, motor: 1200, feed: 88)

        let ops = await fake.snapshotOps()
        XCTAssertEqual(ops, [
            .read(.servoAngle), .read(.motorRPM), .read(.feedRPM)
        ], "最终校验不轮询、不重写；真实空闲到达后只读取这一组三项值")
    }

    func test_finalVerification_mismatchDoesNotPollParameters() async {
        let fake = FakeTransport()
        await fake.setReadValues([.servoAngle: 0, .motorRPM: 1200, .feedRPM: 88])
        let sut = GrinderController(transport: fake)

        await XCTAssertThrowsErrorAsync(try await sut.verifyParameters(grind: 830, motor: 1200, feed: 88))

        let ops = await fake.snapshotOps()
        XCTAssertEqual(ops, [.read(.servoAngle), .read(.motorRPM), .read(.feedRPM)])
    }

    func test_finalVerification_throwsNotInPlace_whenServoMismatch() async {
        let fake = FakeTransport()
        // 模拟器 applyStall：目标值写入成功，但当前研磨度未到位
        await fake.setReadValues([.servoAngle: 0, .motorRPM: 1200, .feedRPM: 88])
        let sut = GrinderController(transport: fake)
        do {
            try await sut.verifyParameters(grind: 830, motor: 1200, feed: 88)
            XCTFail("研磨度未到位必须抛错，不得解锁启动")
        } catch let error as GrinderControllerError {
            XCTAssertEqual(error, .notInPlace(characteristic: .servoAngle, expected: 830, actual: 0))
        } catch {
            XCTFail("错误类型不符：\(error)")
        }
    }

    func test_finalVerification_throwsNotInPlace_whenMotorMismatch() async {
        let fake = FakeTransport()
        await fake.setReadValues([.servoAngle: 830, .motorRPM: 0, .feedRPM: 88])
        let sut = GrinderController(transport: fake)
        do {
            try await sut.verifyParameters(grind: 830, motor: 1200, feed: 88)
            XCTFail("电机值未生效必须抛错")
        } catch let error as GrinderControllerError {
            XCTAssertEqual(error, .notInPlace(characteristic: .motorRPM, expected: 1200, actual: 0))
        } catch {
            XCTFail("错误类型不符：\(error)")
        }
    }

    func test_finalVerification_throwsNotInPlace_whenFeedMismatch() async {
        let fake = FakeTransport()
        await fake.setReadValues([.servoAngle: 830, .motorRPM: 1200, .feedRPM: 0])
        let sut = GrinderController(transport: fake)
        do {
            try await sut.verifyParameters(grind: 830, motor: 1200, feed: 88)
            XCTFail("下豆值未生效必须抛错")
        } catch let error as GrinderControllerError {
            XCTAssertEqual(error, .notInPlace(characteristic: .feedRPM, expected: 88, actual: 0))
        } catch {
            XCTFail("错误类型不符：\(error)")
        }
    }

    func test_adjustmentPush_doesNotReadBack_whenWriteFails() async {
        let fake = FakeTransport()
        await fake.setWriteFailures([.motorRPM])
        let sut = GrinderController(transport: fake)
        await XCTAssertThrowsErrorAsync(try await sut.pushAllForAdjustment(grind: 830, motor: 1200, feed: 88))
        let ops = await fake.snapshotOps()
        XCTAssertEqual(ops, [
            .read(.systemState),
            .write(.targetAngle, 830), .write(.bootSign, apply), .write(.motorRPM, 1200)
        ], "写阶段失败即中断，不进入回读（§8 部分成功不回滚）")
    }
}

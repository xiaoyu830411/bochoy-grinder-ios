import XCTest
@testable import GrinderBLE

/// DECISIONS.md §4：发送完整成功后回读 SERVO_ANGLE / MT_RPM / XD_RPM 与目标值比对，
/// 一致才解锁滑动启动；不一致显示"未到位"，永不显示"已调整到位"。
final class PushVerificationTests: XCTestCase {

    private let apply = CrystalGATT.BootCommand.applyTarget.rawValue

    func test_verifiedPush_writesThenReadsBackInOrder() async throws {
        let fake = FakeTransport()
        await fake.setReadValues([.servoAngle: 830, .motorRPM: 1200, .feedRPM: 88])
        let sut = GrinderController(transport: fake)
        try await sut.pushAllAndVerify(grind: 830, motor: 1200, feed: 88)
        let ops = await fake.snapshotOps()
        XCTAssertEqual(ops, [
            .read(.systemState),
            .write(.targetAngle, 830), .write(.bootSign, apply),
            .write(.motorRPM, 1200), .write(.feedRPM, 88),
            .read(.servoAngle), .read(.motorRPM), .read(.feedRPM)
        ])
    }

    func test_verifiedPush_updatesSnapshotOnSuccess() async throws {
        let fake = FakeTransport()
        await fake.setReadValues([.servoAngle: 830, .motorRPM: 1200, .feedRPM: 88])
        let sut = GrinderController(transport: fake)
        try await sut.pushAllAndVerify(grind: 830, motor: 1200, feed: 88)
        let snapshot = await sut.snapshot
        XCTAssertEqual(snapshot.currentSetting, 830)
        XCTAssertEqual(snapshot.motorRPM, 1200)
        XCTAssertEqual(snapshot.feed, 88)
    }

    func test_verifiedPush_waits300MillisecondsThenRereadsAllThreeSettings() async throws {
        let fake = FakeTransport()
        await fake.setReadValues([.servoAngle: 0, .motorRPM: 0, .feedRPM: 0])
        await fake.setOnWrite { characteristic, _ in
            guard characteristic == .feedRPM else { return }
            Task {
                try? await Task.sleep(nanoseconds: 50_000_000)
                await fake.setReadValues([.servoAngle: 830, .motorRPM: 1200, .feedRPM: 88])
            }
        }
        let sut = GrinderController(transport: fake)
        let clock = ContinuousClock()
        let started = clock.now
        do {
            try await sut.pushAllAndVerify(grind: 830, motor: 1200, feed: 88)
        } catch {
            XCTFail("旧值只出现在第一组回读时，必须在300ms后重读三项而不是立即失败：\(error)")
            return
        }
        let elapsed = started.duration(to: clock.now)
        XCTAssertGreaterThanOrEqual(elapsed, .milliseconds(280))
        XCTAssertLessThan(elapsed, .seconds(3))
        let ops = await fake.snapshotOps()
        XCTAssertEqual(ops, [
            .read(.systemState),
            .write(.targetAngle, 830), .write(.bootSign, apply),
            .write(.motorRPM, 1200), .write(.feedRPM, 88),
            .read(.servoAngle), .read(.motorRPM), .read(.feedRPM),
            .read(.servoAngle), .read(.motorRPM), .read(.feedRPM)
        ])
    }

    func test_verifiedPush_stopsPollingAtThreeSecondDeadline() async {
        let fake = FakeTransport()
        await fake.setReadValues([.servoAngle: 0, .motorRPM: 1200, .feedRPM: 88])
        let sut = GrinderController(transport: fake)
        let clock = ContinuousClock()
        let started = clock.now
        do {
            try await sut.pushAllAndVerify(grind: 830, motor: 1200, feed: 88)
            XCTFail("三项始终未全部到位时必须失败")
        } catch {
            let elapsed = started.duration(to: clock.now)
            XCTAssertGreaterThanOrEqual(elapsed, .milliseconds(2_900), "不得在第一组旧值时提前失败")
            XCTAssertLessThan(elapsed, .seconds(5), "不得无限轮询")
        }
    }

    func test_verifiedPush_throwsNotInPlace_whenServoMismatch() async {
        let fake = FakeTransport()
        // 模拟器 applyStall：目标值写入成功，但当前研磨度未到位
        await fake.setReadValues([.servoAngle: 0, .motorRPM: 1200, .feedRPM: 88])
        let sut = GrinderController(transport: fake)
        do {
            try await sut.pushAllAndVerify(grind: 830, motor: 1200, feed: 88)
            XCTFail("研磨度未到位必须抛错，不得解锁启动")
        } catch let error as GrinderControllerError {
            XCTAssertEqual(error, .notInPlace(characteristic: .servoAngle, expected: 830, actual: 0))
        } catch {
            XCTFail("错误类型不符：\(error)")
        }
    }

    func test_verifiedPush_throwsNotInPlace_whenMotorMismatch() async {
        let fake = FakeTransport()
        await fake.setReadValues([.servoAngle: 830, .motorRPM: 0, .feedRPM: 88])
        let sut = GrinderController(transport: fake)
        do {
            try await sut.pushAllAndVerify(grind: 830, motor: 1200, feed: 88)
            XCTFail("电机值未生效必须抛错")
        } catch let error as GrinderControllerError {
            XCTAssertEqual(error, .notInPlace(characteristic: .motorRPM, expected: 1200, actual: 0))
        } catch {
            XCTFail("错误类型不符：\(error)")
        }
    }

    func test_verifiedPush_throwsNotInPlace_whenFeedMismatch() async {
        let fake = FakeTransport()
        await fake.setReadValues([.servoAngle: 830, .motorRPM: 1200, .feedRPM: 0])
        let sut = GrinderController(transport: fake)
        do {
            try await sut.pushAllAndVerify(grind: 830, motor: 1200, feed: 88)
            XCTFail("下豆值未生效必须抛错")
        } catch let error as GrinderControllerError {
            XCTAssertEqual(error, .notInPlace(characteristic: .feedRPM, expected: 88, actual: 0))
        } catch {
            XCTFail("错误类型不符：\(error)")
        }
    }

    func test_verifiedPush_doesNotReadBack_whenWriteFails() async {
        let fake = FakeTransport()
        await fake.setWriteFailures([.motorRPM])
        let sut = GrinderController(transport: fake)
        await XCTAssertThrowsErrorAsync(try await sut.pushAllAndVerify(grind: 830, motor: 1200, feed: 88))
        let ops = await fake.snapshotOps()
        XCTAssertEqual(ops, [
            .read(.systemState),
            .write(.targetAngle, 830), .write(.bootSign, apply), .write(.motorRPM, 1200)
        ], "写阶段失败即中断，不进入回读（§8 部分成功不回滚）")
    }
}

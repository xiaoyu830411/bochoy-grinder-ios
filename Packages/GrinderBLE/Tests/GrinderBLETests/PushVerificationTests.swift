import XCTest
@testable import GrinderBLE

/// DECISIONS.md §4：刀盘调整真实结束后，单次回读 SERVO_ANGLE / MT_RPM / XD_RPM 与目标值比对，
/// 一致才解锁滑动启动；不一致显示"未到位"，永不显示"已调整到位"。
final class PushVerificationTests: XCTestCase {

    private let apply = CrystalGATT.BootCommand.applyTarget.rawValue

    func test_adjustmentPushThenFinalVerification_writesThenReadsBackInOrder() async throws {
        let fake = FakeTransport()
        await fake.setReadValues([.systemState: 0, .servoAngle: 0, .motorRPM: 1200, .feedRPM: 88])
        let sut = GrinderController(transport: fake)
        try await sut.pushAllForAdjustment(grind: 830, motor: 1200, feed: 88)
        await fake.setReadValues([.servoAngle: 830, .motorRPM: 1200, .feedRPM: 88])
        try await sut.verifyParameters(grind: 830, motor: 1200, feed: 88)
        let ops = await fake.snapshotOps()
        XCTAssertEqual(ops, [
            .read(.systemState), .read(.servoAngle), .read(.motorRPM), .read(.feedRPM),
            .write(.targetAngle, 830), .write(.bootSign, apply),
            .write(.motorRPM, 1200), .write(.feedRPM, 88),
            .read(.systemState), .read(.servoAngle), .read(.motorRPM), .read(.feedRPM)
        ])
    }

    func test_adjustmentPush_updatesSnapshotAfterWrites() async throws {
        let fake = FakeTransport()
        await fake.setReadValues([.systemState: 0, .servoAngle: 0, .motorRPM: 1200, .feedRPM: 88])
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
            .read(.systemState), .read(.servoAngle), .read(.motorRPM), .read(.feedRPM)
        ], "单轮最终校验先确认真实空闲，再各读取一次三项参数；不轮询、不重写")
    }

    func test_finalVerification_mismatchDoesNotPollParameters() async {
        let fake = FakeTransport()
        await fake.setReadValues([.servoAngle: 0, .motorRPM: 1200, .feedRPM: 88])
        let sut = GrinderController(transport: fake)

        await XCTAssertThrowsErrorAsync(try await sut.verifyParameters(grind: 830, motor: 1200, feed: 88))

        let ops = await fake.snapshotOps()
        XCTAssertEqual(ops, [
            .read(.systemState), .read(.servoAngle), .read(.motorRPM), .read(.feedRPM)
        ])
    }

    func test_finalVerification_whenStateIsBusy_stopsBeforeParameterReads() async {
        let fake = FakeTransport()
        await fake.setReadValues([
            .systemState: 1, .servoAngle: 830, .motorRPM: 1200, .feedRPM: 88
        ])
        let sut = GrinderController(transport: fake)

        do {
            try await sut.verifyParameters(grind: 830, motor: 1200, feed: 88)
            XCTFail("非空闲状态不得通过最终校验")
        } catch let error as GrinderControllerError {
            XCTAssertEqual(error, .unsafeParameterState(.grinding))
        } catch {
            XCTFail("错误类型不符：\(error)")
        }

        let ops = await fake.snapshotOps()
        XCTAssertEqual(ops, [.read(.systemState)])
    }

    func test_finalVerification_parameterReadFailure_throwsTransportError() async {
        let fake = FakeTransport()
        await fake.setReadValues([.servoAngle: 830, .feedRPM: 88])
        await fake.setReadFailures([.motorRPM])
        let sut = GrinderController(transport: fake)

        do {
            try await sut.verifyParameters(grind: 830, motor: 1200, feed: 88)
            XCTFail("传输失败必须明确分类")
        } catch let error as GrinderControllerError {
            XCTAssertEqual(error, .parameterTransportFailed(.motorRPM))
        } catch {
            XCTFail("错误类型不符：\(error)")
        }
    }

    func test_finalVerification_undecodableParameter_throwsDecodeErrorInsteadOfActualZero() async {
        let fake = FakeTransport()
        await fake.setReadValues([.motorRPM: 1200, .feedRPM: 88])
        await fake.setReadDataOverrides([.servoAngle: Data([0x00])])
        let sut = GrinderController(transport: fake)

        do {
            try await sut.verifyParameters(grind: 830, motor: 1200, feed: 88)
            XCTFail("坏字节必须作为解码错误，不得按实际值 0 报参数不一致")
        } catch let error as GrinderControllerError {
            XCTAssertEqual(error, .parameterDecodeFailed(.servoAngle))
        } catch {
            XCTFail("错误类型不符：\(error)")
        }
    }

    func test_finalVerification_toleratesServoAngleWithinOneOfTarget() async throws {
        for actual: UInt16 in [829, 831] {
            let fake = FakeTransport()
            // 真机舵机位置存在 ±1 量化抖动（工厂确认正常）；目标 830 时 829/831 均算到位。
            await fake.setReadValues([.servoAngle: actual, .motorRPM: 1200, .feedRPM: 88])
            let sut = GrinderController(transport: fake)
            try await sut.verifyParameters(grind: 830, motor: 1200, feed: 88)
        }
    }

    func test_finalVerification_throwsNotInPlace_whenServoBeyondTolerance() async {
        let fake = FakeTransport()
        await fake.setReadValues([.servoAngle: 832, .motorRPM: 1200, .feedRPM: 88])
        let sut = GrinderController(transport: fake)
        do {
            try await sut.verifyParameters(grind: 830, motor: 1200, feed: 88)
            XCTFail("偏差超过 ±1 仍是真实 mismatch，不得解锁启动")
        } catch let error as GrinderControllerError {
            XCTAssertEqual(error, .notInPlace(characteristic: .servoAngle, expected: 830, actual: 832))
        } catch {
            XCTFail("错误类型不符：\(error)")
        }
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
            .read(.systemState), .read(.servoAngle), .read(.motorRPM), .read(.feedRPM),
            .write(.targetAngle, 830), .write(.bootSign, apply), .write(.motorRPM, 1200)
        ], "写阶段失败即中断，不进入回读（§8 部分成功不回滚）")
    }
}

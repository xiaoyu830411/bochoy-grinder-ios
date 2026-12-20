import Foundation
import XCTest
@testable import GrinderBLE

/// PROTOCOL.md §5.2、§7、§8：写序列、连接初始化时序、完整参数下发。
final class GrinderControllerTests: XCTestCase {

    private func makeSUT(
        configure: (FakeTransport) async -> Void = { _ in }
    ) async -> (GrinderController, FakeTransport) {
        let transport = FakeTransport()
        await configure(transport)
        let controller = GrinderController(transport: transport)
        return (controller, transport)
    }

    // MARK: - 主动状态读取

    func test_readSystemState_updatesSnapshotWithFreshValue() async throws {
        let (sut, transport) = await makeSUT { await $0.setReadValues([.systemState: 0]) }
        try await sut.initialize()
        await transport.setReadValues([.systemState: 1])

        let state = try await sut.readSystemState()

        XCTAssertEqual(state, .grinding)
        let snapshot = await sut.snapshot
        XCTAssertEqual(snapshot.state, .grinding)
    }

    func test_readSystemState_preservesUnknownRawValue() async throws {
        let (sut, _) = await makeSUT { await $0.setReadValues([.systemState: 9]) }

        let state = try await sut.readSystemState()

        XCTAssertEqual(state, .unknown(9))
    }

    func test_readSystemState_propagatesReadFailure() async {
        let (sut, _) = await makeSUT { await $0.setReadFailures([.systemState]) }

        await XCTAssertThrowsErrorAsync(try await sut.readSystemState())
    }

    func test_readSystemState_rejectsUndecodableData() async {
        let sut = GrinderController(transport: InvalidStateTransport())

        await XCTAssertThrowsErrorAsync(try await sut.readSystemState())
    }

    func test_readSystemState_waitsForPriorGrindAdjustmentUnit() async throws {
        let (sut, transport) = await makeSUT { await $0.setWriteDelayNanos(20_000_000) }
        async let writes: Void = sut.setGrindSetting(830)
        try await Task.sleep(nanoseconds: 5_000_000)

        async let read: GrinderSystemState = sut.readSystemState()
        _ = try await (writes, read)

        let ops = await transport.snapshotOps()
        XCTAssertEqual(ops, [
            .write(.targetAngle, 830),
            .write(.bootSign, CrystalGATT.BootCommand.applyTarget.rawValue),
            .read(.systemState)
        ])
    }

    // MARK: - §5.2 设置研磨度：必须按顺序写两次

    func test_setGrindSetting_writesTargetAngleThenApplySign_inOrder() async throws {
        let (sut, transport) = await makeSUT()
        try await sut.setGrindSetting(830)
        let ops = await transport.snapshotOps()
        XCTAssertEqual(ops, [
            .write(.targetAngle, 830),
            .write(.bootSign, CrystalGATT.BootCommand.applyTarget.rawValue)
        ])
    }

    func test_setGrindSetting_doesNotApply_whenTargetWriteFails() async {
        let (sut, transport) = await makeSUT { await $0.setWriteFailures([.targetAngle]) }
        await XCTAssertThrowsErrorAsync(try await sut.setGrindSetting(830))
        let ops = await transport.snapshotOps()
        // 第一步失败不得发送第二步（§5.2：非事务，调用方需保留未完成状态）
        XCTAssertEqual(ops, [.write(.targetAngle, 830)])
    }

    func test_setGrindSetting_validatesRangeBeforeTransport() async {
        let (sut, transport) = await makeSUT()
        await XCTAssertThrowsErrorAsync(try await sut.setGrindSetting(1501))
        let ops = await transport.snapshotOps()
        XCTAssertTrue(ops.isEmpty, "非法值不得触碰传输层（§4.3）")
    }

    // MARK: - §8/§10.3 串行化：并发命令不交错

    func test_concurrentGrindSettingWrites_doNotInterleave() async throws {
        let (sut, transport) = await makeSUT { await $0.setWriteDelayNanos(20_000_000) }
        async let first: Void = sut.setGrindSetting(830)
        try await Task.sleep(nanoseconds: 5_000_000) // 确保 830 先入队
        async let second: Void = sut.setGrindSetting(1200)
        _ = try await (first, second)
        let ops = await transport.snapshotOps()
        XCTAssertEqual(ops, [
            .write(.targetAngle, 830),
            .write(.bootSign, CrystalGATT.BootCommand.applyTarget.rawValue),
            .write(.targetAngle, 1200),
            .write(.bootSign, CrystalGATT.BootCommand.applyTarget.rawValue)
        ], "每个 TF 写后必须紧跟其 BOOT=5，不得交错（§5.2 全局写锁）")
    }

    // MARK: - §8 pushAll：研磨度 → 电机 → 下豆；任一步失败即中断

    func test_pushAll_sendsInProtocolOrder() async throws {
        let (sut, transport) = await makeSUT()
        try await sut.pushAll(grind: 830, motor: 1200, feed: 88)
        let ops = await transport.snapshotOps()
        XCTAssertEqual(ops, [
            .write(.targetAngle, 830),
            .write(.bootSign, CrystalGATT.BootCommand.applyTarget.rawValue),
            .write(.motorRPM, 1200),
            .write(.feedRPM, 88)
        ])
    }

    func test_pushAll_abortsRemainingSteps_onFailure() async {
        let (sut, transport) = await makeSUT { await $0.setWriteFailures([.motorRPM]) }
        await XCTAssertThrowsErrorAsync(try await sut.pushAll(grind: 830, motor: 1200, feed: 88))
        let ops = await transport.snapshotOps()
        // 电机失败后下豆不得发送；已成功的研磨度写入不回滚（§8 部分成功语义）
        XCTAssertEqual(ops, [
            .write(.targetAngle, 830),
            .write(.bootSign, CrystalGATT.BootCommand.applyTarget.rawValue),
            .write(.motorRPM, 1200)
        ])
    }

    // MARK: - 参数同步联锁：只有主动读到已知空闲才允许写入

    func test_pushAllForAdjustment_whenPreflightMatches_readsWithoutWriting() async throws {
        let (sut, transport) = await makeSUT {
            await $0.setReadValues([
                .systemState: 0, .servoAngle: 830, .motorRPM: 1200, .feedRPM: 88
            ])
        }

        try await sut.pushAllForAdjustment(grind: 830, motor: 1200, feed: 88)

        let ops = await transport.snapshotOps()
        XCTAssertEqual(ops, [
            .read(.systemState), .read(.servoAngle), .read(.motorRPM), .read(.feedRPM)
        ], "三项已与本次快照一致时不得再次写入或触发刀盘调整")
    }

    func test_pushAllForAdjustment_whenPreflightMatches_returnsAlreadyInPlace() async throws {
        let (sut, _) = await makeSUT {
            await $0.setReadValues([
                .systemState: 0, .servoAngle: 830, .motorRPM: 1200, .feedRPM: 88
            ])
        }

        let outcome = try await sut.pushAllForAdjustment(grind: 830, motor: 1200, feed: 88)

        XCTAssertEqual(outcome, .alreadyInPlace(.idle))
    }

    func test_pushAllForAdjustment_whenServoWithinTolerance_readsWithoutWriting() async throws {
        let (sut, transport) = await makeSUT {
            await $0.setReadValues([
                .systemState: 0, .servoAngle: 831, .motorRPM: 1200, .feedRPM: 88
            ])
        }

        let outcome = try await sut.pushAllForAdjustment(grind: 830, motor: 1200, feed: 88)

        XCTAssertEqual(outcome, .alreadyInPlace(.idle), "舵机 ±1 量化抖动算到位，不应再触发四写调磨")
        let ops = await transport.snapshotOps()
        XCTAssertEqual(ops, [
            .read(.systemState), .read(.servoAngle), .read(.motorRPM), .read(.feedRPM)
        ])
    }

    func test_pushAllForAdjustment_whenServoBeyondTolerance_writesFullSequenceAfterReads() async throws {
        let (sut, transport) = await makeSUT {
            await $0.setReadValues([
                .systemState: 0, .servoAngle: 832, .motorRPM: 1200, .feedRPM: 88
            ])
        }
        try await sut.pushAllForAdjustment(grind: 830, motor: 1200, feed: 88)
        let ops = await transport.snapshotOps()
        XCTAssertEqual(ops, [
            .read(.systemState), .read(.servoAngle), .read(.motorRPM), .read(.feedRPM),
            .write(.targetAngle, 830),
            .write(.bootSign, CrystalGATT.BootCommand.applyTarget.rawValue),
            .write(.motorRPM, 1200),
            .write(.feedRPM, 88)
        ], "偏差超过 ±1 仍必须完整四写")
    }

    func test_pushAllForAdjustment_whenPreflightDiffers_writesFullSequenceAfterReads() async throws {
        let (sut, transport) = await makeSUT {
            await $0.setReadValues([
                .systemState: 0, .servoAngle: 0, .motorRPM: 1200, .feedRPM: 88
            ])
        }
        try await sut.pushAllForAdjustment(grind: 830, motor: 1200, feed: 88)
        let ops = await transport.snapshotOps()
        XCTAssertEqual(ops, [
            .read(.systemState), .read(.servoAngle), .read(.motorRPM), .read(.feedRPM),
            .write(.targetAngle, 830),
            .write(.bootSign, CrystalGATT.BootCommand.applyTarget.rawValue),
            .write(.motorRPM, 1200),
            .write(.feedRPM, 88)
        ], "任一项不同都必须完整四写，不做部分写入")
    }

    func test_pushAllForAdjustment_whenTargetAngleWriteFails_reportsUnknownStep() async {
        let (sut, _) = await makeSUT {
            await $0.setReadValues([.systemState: 0, .servoAngle: 0, .motorRPM: 1200, .feedRPM: 88])
            await $0.setWriteFailures([.targetAngle])
        }
        do {
            _ = try await sut.pushAllForAdjustment(grind: 830, motor: 1200, feed: 88)
            XCTFail("目标研磨度写失败必须抛出错误")
        } catch {
            XCTAssertEqual(error as? GrinderCommandError, .writeUnknown(.targetAngle))
        }
    }

    func test_pushAllForAdjustment_whenApplyAdjustmentWriteFails_reportsUnknownStep() async {
        let (sut, _) = await makeSUT {
            await $0.setReadValues([.systemState: 0, .servoAngle: 0, .motorRPM: 1200, .feedRPM: 88])
            await $0.setWriteFailures([.bootSign])
        }
        do {
            _ = try await sut.pushAllForAdjustment(grind: 830, motor: 1200, feed: 88)
            XCTFail("应用研磨度写失败必须抛出错误")
        } catch {
            XCTAssertEqual(error as? GrinderCommandError, .writeUnknown(.applyAdjustment))
        }
    }

    func test_pushAllForAdjustment_whenMotorRPMWriteFails_reportsUnknownStep() async {
        let (sut, _) = await makeSUT {
            await $0.setReadValues([.systemState: 0, .servoAngle: 0, .motorRPM: 1200, .feedRPM: 88])
            await $0.setWriteFailures([.motorRPM])
        }
        do {
            _ = try await sut.pushAllForAdjustment(grind: 830, motor: 1200, feed: 88)
            XCTFail("电机转速写失败必须抛出错误")
        } catch {
            XCTAssertEqual(error as? GrinderCommandError, .writeUnknown(.motorRPM))
        }
    }

    func test_pushAllForAdjustment_whenFeedRPMWriteFails_reportsUnknownStep() async {
        let (sut, _) = await makeSUT {
            await $0.setReadValues([.systemState: 0, .servoAngle: 0, .motorRPM: 1200, .feedRPM: 88])
            await $0.setWriteFailures([.feedRPM])
        }
        do {
            _ = try await sut.pushAllForAdjustment(grind: 830, motor: 1200, feed: 88)
            XCTFail("下豆转速写失败必须抛出错误")
        } catch {
            XCTAssertEqual(error as? GrinderCommandError, .writeUnknown(.feedRPM))
        }
    }

    func test_pushAllForAdjustment_whenPreflightReadFails_reportsNotWrittenWithoutWriting() async {
        let (sut, transport) = await makeSUT {
            await $0.setReadValues([.systemState: 0])
            await $0.setReadFailures([.servoAngle])
        }

        do {
            _ = try await sut.pushAllForAdjustment(grind: 830, motor: 1200, feed: 88)
            XCTFail("三项预读失败不得回退完整写入")
        } catch {
            XCTAssertEqual(
                error as? GrinderCommandError,
                .notWritten(.parameterTransportFailed(.servoAngle))
            )
        }

        let ops = await transport.snapshotOps()
        XCTAssertEqual(ops, [.read(.systemState), .read(.servoAngle)])
    }

    func test_pushAllForAdjustment_whenPreflightDecodeFails_reportsNotWrittenWithoutWriting() async {
        let (sut, transport) = await makeSUT {
            await $0.setReadValues([.systemState: 0, .motorRPM: 1200, .feedRPM: 88])
            await $0.setReadDataOverrides([.servoAngle: Data([0x00])])
        }

        do {
            _ = try await sut.pushAllForAdjustment(grind: 830, motor: 1200, feed: 88)
            XCTFail("坏字节预读不得回退完整写入")
        } catch {
            XCTAssertEqual(
                error as? GrinderCommandError,
                .notWritten(.parameterDecodeFailed(.servoAngle))
            )
        }

        let ops = await transport.snapshotOps()
        XCTAssertEqual(ops, [
            .read(.systemState), .read(.servoAngle), .read(.motorRPM), .read(.feedRPM)
        ])
    }

    func test_pushAllForAdjustment_whenGrinding_reportsNotWritten() async {
        let (sut, transport) = await makeSUT {
            await $0.setReadValues([
                .systemState: 1, .servoAngle: 830, .motorRPM: 1200, .feedRPM: 88
            ])
        }
        do {
            _ = try await sut.pushAllForAdjustment(grind: 830, motor: 1200, feed: 88)
            XCTFail("运行中不得写参数")
        } catch {
            XCTAssertEqual(error as? GrinderCommandError, .notWritten(.unsafeParameterState(.grinding)))
        }
        let ops = await transport.snapshotOps()
        XCTAssertEqual(ops, [.read(.systemState)])
    }

    func test_pushAllForAdjustment_whenStateUndecodable_reportsNotWritten() async {
        let sut = GrinderController(transport: InvalidStateTransport())
        do {
            _ = try await sut.pushAllForAdjustment(grind: 830, motor: 1200, feed: 88)
            XCTFail("坏字节状态不得写参数")
        } catch {
            XCTAssertEqual(
                error as? GrinderCommandError,
                .notWritten(.parameterDecodeFailed(.systemState))
            )
        }
    }

    func test_pushAllForAdjustment_whenStateUnknown_doesNotWriteParameters() async {
        let (sut, transport) = await makeSUT {
            await $0.setReadValues([
                .systemState: 2, .servoAngle: 830, .motorRPM: 1200, .feedRPM: 88
            ])
        }
        _ = try? await sut.pushAllForAdjustment(grind: 830, motor: 1200, feed: 88)
        let ops = await transport.snapshotOps()
        XCTAssertEqual(ops, [.read(.systemState)])
    }

    func test_pushAllForAdjustment_whenStateReadFails_reportsNotWritten() async {
        let (sut, transport) = await makeSUT {
            await $0.setReadFailures([.systemState])
        }
        do {
            _ = try await sut.pushAllForAdjustment(grind: 830, motor: 1200, feed: 88)
            XCTFail("状态读取失败不得写参数")
        } catch {
            XCTAssertEqual(
                error as? GrinderCommandError,
                .notWritten(.parameterTransportFailed(.systemState))
            )
        }
        let ops = await transport.snapshotOps()
        XCTAssertEqual(ops, [.read(.systemState)])
    }

    // MARK: - §5.1 启动与停止

    func test_start_whenIdle_registersAppIntentBeforeWriting() async throws {
        let (sut, _) = await makeSUT {
            await $0.setReadValues([.systemState: 0])
        }
        let recorder = StartIntentRecorder()

        try await sut.start(onSmartStart: { await recorder.record() })

        let count = await recorder.count
        XCTAssertEqual(count, 1)
    }

    func test_start_defaultIsSmartStart() async throws {
        let (sut, transport) = await makeSUT()
        try await sut.start()
        let ops = await transport.snapshotOps()
        XCTAssertEqual(ops, [
            .read(.systemState),
            .write(.bootSign, CrystalGATT.BootCommand.smartStart.rawValue)
        ])
    }

    func test_start_whenIdle_readsStateThenWritesSmartStart() async throws {
        let (sut, transport) = await makeSUT {
            await $0.setReadValues([.systemState: 0])
        }
        try await sut.start()
        let ops = await transport.snapshotOps()
        XCTAssertEqual(ops, [
            .read(.systemState),
            .write(.bootSign, CrystalGATT.BootCommand.smartStart.rawValue)
        ])
    }

    func test_start_whenGrinding_doesNotRegisterIntentOrWriteSmartStart() async {
        let (sut, transport) = await makeSUT {
            await $0.setReadValues([.systemState: 1])
        }
        let recorder = StartIntentRecorder()
        do {
            try await sut.start(onSmartStart: { await recorder.record() })
            XCTFail("运行中不得启动")
        } catch {
            XCTAssertEqual(error as? GrinderCommandError, .notWritten(.unsafeStartState(.grinding)))
        }
        let ops = await transport.snapshotOps()
        XCTAssertEqual(ops, [.read(.systemState)])
        let count = await recorder.count
        XCTAssertEqual(count, 0)
    }

    func test_start_whenStateUnknown_doesNotWriteSmartStart() async {
        let (sut, transport) = await makeSUT {
            await $0.setReadValues([.systemState: 2])
        }
        await XCTAssertThrowsErrorAsync(try await sut.start())
        let ops = await transport.snapshotOps()
        XCTAssertEqual(ops, [.read(.systemState)])
    }

    func test_start_whenStateUnknown_updatesSnapshotToUnknown() async {
        let (sut, _) = await makeSUT {
            await $0.setReadValues([.systemState: 2])
        }
        await XCTAssertThrowsErrorAsync(try await sut.start())
        let snapshot = await sut.snapshot
        XCTAssertEqual(snapshot.state, .unknown(2))
    }

    func test_start_whenStateUndecodable_reportsNotWritten() async {
        let sut = GrinderController(transport: InvalidStateTransport())
        do {
            try await sut.start()
            XCTFail("坏字节不得启动")
        } catch {
            XCTAssertEqual(error as? GrinderCommandError, .notWritten(.systemStateUnavailable))
        }
    }

    func test_start_whenSmartStartWriteFailsAfterIdlePrecheck_updatesSnapshotToIdle() async {
        let (sut, transport) = await makeSUT {
            await $0.setReadValues([.systemState: 1])
        }
        _ = try? await sut.readSystemState()
        await transport.setReadValues([.systemState: 0])
        await transport.setWriteFailures([.bootSign])

        await XCTAssertThrowsErrorAsync(try await sut.start())

        let snapshot = await sut.snapshot
        XCTAssertEqual(snapshot.state, .idle, "启动写失败不得抹掉本次主动读取到的真实空闲")
    }

    func test_start_whenSmartStartWriteFails_reportsUnknown() async {
        let (sut, _) = await makeSUT {
            await $0.setReadValues([.systemState: 0])
            await $0.setWriteFailures([.bootSign])
        }

        do {
            try await sut.start()
            XCTFail("BOOT3 写失败必须抛出错误")
        } catch {
            XCTAssertEqual(error as? GrinderCommandError, .writeUnknown(.smartStart))
        }
    }

    func test_start_whenStateReadFails_doesNotWriteSmartStart() async {
        let (sut, transport) = await makeSUT {
            await $0.setReadFailures([.systemState])
        }
        do {
            try await sut.start()
            XCTFail("状态读取失败不得启动")
        } catch {
            XCTAssertEqual(
                error as? GrinderCommandError,
                .notWritten(.parameterTransportFailed(.systemState))
            )
        }
        let ops = await transport.snapshotOps()
        XCTAssertEqual(ops, [.read(.systemState)])
    }

    func test_stop_whenStateReadFails_reportsNotWritten() async {
        let (sut, transport) = await makeSUT {
            await $0.setReadFailures([.systemState])
        }

        do {
            _ = try await sut.stop()
            XCTFail("状态读取失败不得写停止")
        } catch {
            XCTAssertEqual(
                error as? GrinderCommandError,
                .notWritten(.parameterTransportFailed(.systemState))
            )
        }
        let ops = await transport.snapshotOps()
        XCTAssertEqual(ops, [.read(.systemState)])
    }

    func test_stop_whenBootWriteFails_reportsUnknownStop() async {
        let (sut, _) = await makeSUT {
            await $0.setReadValues([.systemState: 1])
            await $0.setWriteFailures([.bootSign])
        }

        do {
            _ = try await sut.stop()
            XCTFail("BOOT4 写失败必须抛出错误")
        } catch {
            XCTAssertEqual(error as? GrinderCommandError, .writeUnknown(.stop))
        }
    }

    func test_stop_whenStateUndecodable_reportsStateUnavailableWithoutWriting() async {
        let (sut, transport) = await makeSUT {
            await $0.setReadDataOverrides([.systemState: Data([0x00])])
        }

        do {
            _ = try await sut.stop()
            XCTFail("坏字节不得触发停止")
        } catch {
            XCTAssertEqual(error as? GrinderCommandError, .notWritten(.systemStateUnavailable))
        }
        let ops = await transport.snapshotOps()
        XCTAssertEqual(ops, [.read(.systemState)])
    }

    func test_stop_whenStateUnknown_doesNotWriteStop() async {
        let (sut, transport) = await makeSUT {
            await $0.setReadValues([.systemState: 2])
        }

        do {
            _ = try await sut.stop()
            XCTFail("unknown 不得触发停止")
        } catch {
            XCTAssertEqual(error as? GrinderCommandError, .notWritten(.unsafeStopState(.unknown(2))))
        }
        let ops = await transport.snapshotOps()
        XCTAssertEqual(ops, [.read(.systemState)])
    }

    func test_stop_whenAlreadyIdle_returnsAlreadyIdleWithoutWriting() async throws {
        let (sut, transport) = await makeSUT {
            await $0.setReadValues([.systemState: 0])
        }

        let outcome = try await sut.stop()

        XCTAssertEqual(outcome, .alreadyIdle)
        let ops = await transport.snapshotOps()
        XCTAssertEqual(ops, [.read(.systemState)])
    }

    func test_stop_whenGrinding_readsFreshStateThenWritesBootSign4() async throws {
        let (sut, transport) = await makeSUT {
            await $0.setReadValues([.systemState: 1])
        }
        try await sut.stop()
        let ops = await transport.snapshotOps()
        // §5.1：停止必须写 BOOT_SIGN=4；MT_RPM=0 不是等价停止
        XCTAssertEqual(ops, [
            .read(.systemState),
            .write(.bootSign, CrystalGATT.BootCommand.stop.rawValue)
        ])
    }

    func test_stop_whenGrinding_registersManualStopBeforeWriting() async throws {
        let (sut, transport) = await makeSUT {
            await $0.setReadValues([.systemState: 1])
        }
        let recorder = StopIntentRecorder()

        _ = try await sut.stop(onStopRequested: {
            let ops = await transport.snapshotOps()
            await recorder.record(ops)
        })

        let observedOps = await recorder.observedOps
        XCTAssertEqual(observedOps, [.read(.systemState)])
    }

    // MARK: - §7 连接初始化时序

    func test_initialize_subscribesRequiredThenOptionalThenReads() async throws {
        let (sut, transport) = await makeSUT()
        try await sut.initialize()
        let ops = await transport.snapshotOps()
        XCTAssertEqual(ops, [
            .subscribe(.systemState), .subscribe(.servoAngle), .subscribe(.motorRPM),
            .subscribe(.targetAngle), .subscribe(.feedRPM),
            .read(.systemState), .read(.servoAngle), .read(.targetAngle), .read(.motorRPM), .read(.feedRPM)
        ])
    }

    func test_initialize_fails_whenRequiredSubscriptionFails() async {
        let (sut, _) = await makeSUT { await $0.setSubscribeFailures([.systemState]) }
        await XCTAssertThrowsErrorAsync(try await sut.initialize())
    }

    func test_initialize_continues_whenOptionalSubscriptionFails() async throws {
        let (sut, _) = await makeSUT { await $0.setSubscribeFailures([.feedRPM]) }
        try await sut.initialize() // 可选订阅失败只记录，不中止（§3.1）
    }

    func test_initialize_toleratesIndividualReadFailures() async throws {
        let (sut, _) = await makeSUT { await $0.setReadFailures([.feedRPM]) }
        try await sut.initialize()
        let snapshot = await sut.snapshot
        XCTAssertEqual(snapshot.feed, nil, "读取失败的字段缺失（§7.6）")
        XCTAssertEqual(snapshot.motorRPM, 0, "其余字段正常")
    }

    func test_initialize_populatesSnapshotFromReads() async throws {
        let (sut, _) = await makeSUT {
            await $0.setReadValues([.systemState: 1, .servoAngle: 830, .targetAngle: 900, .motorRPM: 1200, .feedRPM: 88])
        }
        try await sut.initialize()
        let snapshot = await sut.snapshot
        XCTAssertEqual(snapshot.state, .grinding)
        XCTAssertEqual(snapshot.currentSetting, 830)
        XCTAssertEqual(snapshot.targetSetting, 900)
        XCTAssertEqual(snapshot.motorRPM, 1200)
        XCTAssertEqual(snapshot.feed, 88)
    }

    func test_initialize_acceptsUnknownTwoByteSystemState() async throws {
        let (sut, _) = await makeSUT {
            await $0.setReadValues([.systemState: 2])
        }
        try await sut.initialize()
        let snapshot = await sut.snapshot
        XCTAssertEqual(snapshot.state, .unknown(2))
    }

    func test_initialize_fails_whenStateReadFails() async {
        let (sut, _) = await makeSUT { await $0.setReadFailures([.systemState]) }
        await XCTAssertThrowsErrorAsync(try await sut.initialize())
    }

    func test_initialize_fails_whenStateReadHasNoDecodableValue() async {
        let sut = GrinderController(transport: InvalidStateTransport())
        await XCTAssertThrowsErrorAsync(try await sut.initialize())
    }
}

private actor StartIntentRecorder {
    private(set) var count = 0
    func record() { count += 1 }
}

private actor StopIntentRecorder {
    private(set) var observedOps: [FakeTransport.Op]?
    func record(_ ops: [FakeTransport.Op]) { observedOps = ops }
}

/// 仅注入无法解码的 SYS_STATE；其他初始读取仍返回合法的零值。
private actor InvalidStateTransport: GATTTransport {
    nonisolated let notifications = AsyncStream<GATTNotification> { _ in }

    func writeWithResponse(_ data: Data, to characteristic: CrystalGATT.Characteristic) async throws {}

    func read(_ characteristic: CrystalGATT.Characteristic) async throws -> Data {
        characteristic == .systemState ? Data([0x00]) : CrystalCodec.encode(0)
    }

    func setNotify(_ enabled: Bool, for characteristic: CrystalGATT.Characteristic) async throws {}
}

/// async 断言辅助：XCTAssertThrowsError 不支持 async 表达式。
func XCTAssertThrowsErrorAsync<T>(
    _ expression: @autoclosure () async throws -> T,
    file: StaticString = #filePath,
    line: UInt = #line
) async {
    do {
        _ = try await expression()
        XCTFail("期望抛出错误，但调用成功", file: file, line: line)
    } catch {}
}

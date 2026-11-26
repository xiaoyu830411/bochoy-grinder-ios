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

    // MARK: - §5.1 启动与停止

    func test_start_defaultIsSmartStart() async throws {
        let (sut, transport) = await makeSUT()
        try await sut.start()
        let ops = await transport.snapshotOps()
        XCTAssertEqual(ops, [.write(.bootSign, CrystalGATT.BootCommand.smartStart.rawValue)])
    }

    func test_stop_writesBootSign4_notMotorZero() async throws {
        let (sut, transport) = await makeSUT()
        try await sut.stop()
        let ops = await transport.snapshotOps()
        // §5.1：停止必须写 BOOT_SIGN=4；MT_RPM=0 不是等价停止
        XCTAssertEqual(ops, [.write(.bootSign, CrystalGATT.BootCommand.stop.rawValue)])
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

    func test_initialize_failedStateRead_leavesStateUnknown() async throws {
        let (sut, _) = await makeSUT { await $0.setReadFailures([.systemState]) }
        try await sut.initialize()
        let snapshot = await sut.snapshot
        XCTAssertNil(snapshot.state, "状态读取失败 = 客户端本地 unknown，不是设备空闲（§6.1）")
    }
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

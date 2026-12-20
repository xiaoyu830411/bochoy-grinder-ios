import XCTest
import GrinderBLE
import SwiftData
@testable import BochoyGrinder

@MainActor
final class MultiStepSessionCoordinatorTests: XCTestCase {

    private func makeSUT(
        contextProvider: @escaping () -> RecordFactory.ConfigContext = {
            RecordFactory.ConfigContext(
                configId: UUID(), configName: "两段", drinkName: "拿铁",
                bagIds: [], bagNames: [], grinderName: "吧台磨", referenceDose: 18
            )
        },
        sleep: @escaping @MainActor (Duration) async throws -> Void = { _ in },
        now: @escaping @MainActor () -> Date = Date.init,
        stepDelay: TimeInterval = MultiStepTiming.standardDelay,
        controlPreferences: GrinderControlPreferenceStore? = nil,
        diagnostics: DiagnosticLog? = nil
    ) throws -> (GrindSessionCoordinator, FakeTransport, ModelContext) {
        let container = try ModelContainer(
            for: Drink.self, GrindProfile.self, GrindRecord.self,
            configurations: ModelConfiguration(isStoredInMemoryOnly: true)
        )
        let context = ModelContext(container)
        let fake = FakeTransport()
        let coordinator = GrindSessionCoordinator(
            transport: fake, modelContext: context,
            contextProvider: contextProvider,
            controlPreferences: controlPreferences,
            diagnostics: diagnostics,
            now: now,
            stepDelay: stepDelay,
            sleep: sleep
        )
        return (coordinator, fake, context)
    }

    private func makeTwoStepPlan() throws -> GrindStepPlan {
        try XCTUnwrap(GrindStepPlan(steps: [
            GrindStep(grind: 20, motor: 1100, feed: 60),
            GrindStep(grind: 50, motor: 1200, feed: 70)
        ]))
    }

    func test_beginPreparation_capturesWholePlanAndLoadsOnlyFirstStep() throws {
        let (sut, _, _) = try makeSUT()
        let plan = try makeTwoStepPlan()

        sut.beginPreparation(plan)

        XCTAssertEqual(sut.multiStepRun?.plan, plan)
        XCTAssertEqual(sut.pushedParameters, plan.steps[0].parameters)
        XCTAssertEqual(sut.phase, .awaitingSync)
    }

    func test_singleStepPreparation_exposesCompleteReferenceDoseSnapshot() throws {
        let (sut, _, _) = try makeSUT()
        let first = GrindStep(grind: 20, motor: 1100, feed: 60, dose: StepDose(grams: 19))
        let plan = GrindStepPlan(first: first)

        sut.beginPreparation(plan)

        XCTAssertEqual(sut.currentPreparedStep, first)
    }

    func test_currentPreparedStep_followsCapturedPlanFromFirstToNextStep() async throws {
        let sleep = ControlledSleep()
        let (sut, fake, _) = try makeSUT(sleep: { try await sleep.sleep($0) })
        let plan = try XCTUnwrap(GrindStepPlan(steps: [
            GrindStep(grind: 20, motor: 1100, feed: 60, dose: StepDose(grams: 18)),
            GrindStep(grind: 50, motor: 1200, feed: 70, dose: StepDose(grams: 22))
        ]))
        try await prepareFirstStep(sut, fake: fake, plan: plan)
        XCTAssertEqual(sut.currentPreparedStep, plan.steps[0])

        await sut.start()
        await fake.simulateNotification(characteristic: .systemState, value: 1)
        try await settle()
        await fake.simulateNotification(characteristic: .systemState, value: 0)
        try await settle()

        XCTAssertEqual(sut.currentPreparedStep, plan.steps[1])
    }

    func test_preparationBackPolicy_beforeRealStart_allowsDirectCancellation() {
        let phases: [GrindSessionCoordinator.Phase] = [
            .awaitingSync, .sending, .readyToStart(GrindParameters(grind: 20, motor: 1100, feed: 60)),
            .failure("push.not.in.place")
        ]

        for phase in phases {
            XCTAssertEqual(
                GrindSessionCoordinator.preparationBackAction(for: phase, hasStarted: false),
                .cancelPreparation
            )
        }
    }

    func test_preparationBackPolicy_afterRealStart_requiresAbandonConfirmation() {
        let phases: [GrindSessionCoordinator.Phase] = [
            .idle, .awaitingSync, .sending,
            .readyToStart(GrindParameters(grind: 50, motor: 1200, feed: 70)),
            .failure("ready.resyncRequired")
        ]

        for phase in phases {
            XCTAssertEqual(
                GrindSessionCoordinator.preparationBackAction(for: phase, hasStarted: true),
                .confirmAbandon
            )
        }
    }

    func test_preparationBackPolicy_hidesBackDuringStartGrindingAndCompletion() {
        let phases: [GrindSessionCoordinator.Phase] = [
            .starting, .grinding(startedAt: Date(timeIntervalSince1970: 100)), .completedWithoutRecord
        ]

        for phase in phases {
            for hasStarted in [false, true] {
                XCTAssertEqual(
                    GrindSessionCoordinator.preparationBackAction(for: phase, hasStarted: hasStarted),
                    .hidden
                )
            }
        }
    }

    func test_firstStepRetry_synchronizesImmediatelyWithoutStepDelay() async throws {
        let sleep = ControlledSleep()
        let (sut, fake, _) = try makeSUT(sleep: { try await sleep.sleep($0) })
        let plan = try makeTwoStepPlan()
        try await sut.connect()
        await setFinalRegisters(fake,[
            .systemState: 0, .servoAngle: 20, .motorRPM: 1100, .feedRPM: 60
        ])
        await fake.setOneShotReadFailures([.servoAngle])
        sut.beginPreparation(plan)
        await sut.synchronizePreparedParameters()
        XCTAssertEqual(sut.phase, .failure("push.not.in.place"))

        await fake.setReadFailures([])
        await fake.setOneShotReadValues([.servoAngle: 0])
        await sut.retryPreparation()
        try await completeParameterAdjustment(fake)

        XCTAssertEqual(sut.phase, .readyToStart(plan.steps[0].parameters))
        XCTAssertTrue(sleep.durations.isEmpty, "首段及其重试只要主动读到空闲就立即同步，不等待 3 秒")
    }

    func test_firstStepCompletion_waitsThreeSecondsWithoutRecordingOrPushingNextStep() async throws {
        let sleep = ControlledSleep()
        let currentTime = Date(timeIntervalSince1970: 10_000)
        let (sut, fake, context) = try makeSUT(
            sleep: { try await sleep.sleep($0) }, now: { currentTime }
        )
        let plan = try makeTwoStepPlan()
        try await sut.connect()
        await setFinalRegisters(fake,[
            .systemState: 0, .servoAngle: 20, .motorRPM: 1100, .feedRPM: 60
        ])
        sut.beginPreparation(plan)
        await sut.synchronizePreparedParameters()
        try await completeParameterAdjustment(fake)
        await sut.start()
        await fake.simulateNotification(characteristic: .systemState, value: 1)
        try await settle()
        await setFinalRegisters(fake,[
            .systemState: 0, .servoAngle: 50, .motorRPM: 1200, .feedRPM: 70
        ])

        await fake.simulateNotification(characteristic: .systemState, value: 0)
        try await settle()

        XCTAssertEqual(sut.multiStepRun?.outcomes.count, 1)
        XCTAssertEqual(sut.multiStepRun?.currentStepIndex, 1)
        XCTAssertTrue(sut.multiStepRun?.hasStarted ?? false)
        XCTAssertEqual(sleep.durations, [.seconds(3)])
        XCTAssertEqual(
            sut.multiStepRun?.transition,
            .waiting(nextSyncAt: currentTime.addingTimeInterval(3))
        )
        XCTAssertTrue(try context.fetch(FetchDescriptor<GrindRecord>()).isEmpty)
        let operations = await fake.snapshotOps()
        XCTAssertEqual(operations.filter { $0 == .write(.targetAngle, 20) }.count, 1)
        XCTAssertFalse(operations.contains(.write(.targetAngle, 50)))
    }

    func test_secondStepRepeatedIdleNotification_doesNotRestartWaitDeadline() async throws {
        let sleep = ControlledSleep()
        var currentTime = Date(timeIntervalSince1970: 15_000)
        let (sut, fake, _) = try makeSUT(
            sleep: { try await sleep.sleep($0) }, now: { currentTime }
        )
        try await prepareFirstStep(sut, fake: fake, plan: makeTwoStepPlan())
        await sut.start()
        await fake.simulateNotification(characteristic: .systemState, value: 1)
        try await settle()
        await fake.simulateNotification(characteristic: .systemState, value: 0)
        try await settle()
        let originalTransition = sut.multiStepRun?.transition
        currentTime = currentTime.addingTimeInterval(1)

        await fake.simulateNotification(characteristic: .systemState, value: 0)
        try await settle()

        XCTAssertEqual(sut.multiStepRun?.transition, originalTransition)
        XCTAssertEqual(sleep.durations, [.seconds(3)])
    }

    func test_injectedStepDelay_drivesBothDeadlineAndSleep() async throws {
        let sleep = ControlledSleep()
        let currentTime = Date(timeIntervalSince1970: 20_000)
        let (sut, fake, _) = try makeSUT(
            sleep: { try await sleep.sleep($0) }, now: { currentTime }, stepDelay: 0.25
        )
        try await prepareFirstStep(sut, fake: fake, plan: makeTwoStepPlan())
        await sut.start()
        await fake.simulateNotification(characteristic: .systemState, value: 1)
        try await settle()

        await fake.simulateNotification(characteristic: .systemState, value: 0)
        try await settle()

        XCTAssertEqual(sleep.durations, [.seconds(0.25)])
        XCTAssertEqual(
            sut.multiStepRun?.transition,
            .waiting(nextSyncAt: currentTime.addingTimeInterval(0.25))
        )
    }

    func test_secondStepAfterFirstIdleCheck_waitsAgainBeforeParameterPreflight() async throws {
        let sleep = ControlledSleep()
        let (sut, fake, _) = try makeSUT(sleep: { try await sleep.sleep($0) })
        let plan = try makeTwoStepPlan()
        try await prepareFirstStep(sut, fake: fake, plan: plan)
        await sut.start()
        await fake.simulateNotification(characteristic: .systemState, value: 1)
        try await settle()
        await setFinalRegisters(fake,[
            .systemState: 0, .servoAngle: 50, .motorRPM: 1200, .feedRPM: 70
        ])
        await fake.simulateNotification(characteristic: .systemState, value: 0)
        try await settle()
        let operationCount = await fake.snapshotOps().count

        sleep.resume()
        try await settle()

        let gateOperations = await fake.snapshotOps().dropFirst(operationCount)
        XCTAssertEqual(gateOperations, [.read(.systemState)])
    }

    func test_secondStepAfterSecondIdleCheck_synchronizesWithoutAutomaticStart() async throws {
        let sleep = ControlledSleep()
        let (sut, fake, _) = try makeSUT(sleep: { try await sleep.sleep($0) })
        let plan = try makeTwoStepPlan()
        try await prepareFirstStep(sut, fake: fake, plan: plan)
        await sut.start()
        await fake.simulateNotification(characteristic: .systemState, value: 1)
        try await settle()
        await setFinalRegisters(fake,[
            .systemState: 0, .servoAngle: 50, .motorRPM: 1200, .feedRPM: 70
        ])
        await fake.simulateNotification(characteristic: .systemState, value: 0)
        try await settle()

        try await releaseNextStepGate(sleep)
        try await completeParameterAdjustment(fake)

        XCTAssertEqual(sleep.durations, [.seconds(3), .seconds(3)])
        XCTAssertEqual(sut.phase, .readyToStart(plan.steps[1].parameters))
        let operations = await fake.snapshotOps()
        XCTAssertEqual(operations.filter { $0 == .write(.bootSign, 3) }.count, 1)
    }

    func test_twoAppSteps_createOneCompleteAggregateRecordWithoutAutomaticSecondStart() async throws {
        let sleep = ControlledSleep()
        let (sut, fake, context) = try makeSUT(sleep: { try await sleep.sleep($0) })
        let plan = try XCTUnwrap(GrindStepPlan(steps: [
            GrindStep(grind: 20, motor: 1100, feed: 60, dose: StepDose(grams: 18)),
            GrindStep(grind: 50, motor: 1200, feed: 70, dose: StepDose(grams: nil))
        ]))
        try await prepareFirstStep(sut, fake: fake, plan: plan)
        await sut.start()
        await fake.simulateNotification(characteristic: .systemState, value: 1)
        try await settle()
        await setFinalRegisters(fake,[
            .systemState: 0, .servoAngle: 50, .motorRPM: 1200, .feedRPM: 70
        ])
        await fake.simulateNotification(characteristic: .systemState, value: 0)
        try await settle()

        try await releaseNextStepGate(sleep)
        try await completeParameterAdjustment(fake)
        XCTAssertEqual(sut.phase, .readyToStart(plan.steps[1].parameters))
        var operations = await fake.snapshotOps()
        XCTAssertEqual(operations.filter { $0 == .write(.bootSign, 3) }.count, 1)

        await sut.start()
        await fake.simulateNotification(characteristic: .systemState, value: 1)
        try await settle()
        await fake.simulateNotification(characteristic: .systemState, value: 0)
        try await settle()

        let records = try context.fetch(FetchDescriptor<GrindRecord>())
        XCTAssertEqual(records.count, 1)
        let record = try XCTUnwrap(records.first)
        XCTAssertEqual(record.plannedStepCount, 2)
        XCTAssertEqual(record.stepSnapshots.count, 2)
        XCTAssertEqual(record.stepSnapshots.map(\.parameters.dose?.grams), [18, nil])
        XCTAssertTrue(record.stepSnapshots.allSatisfy { $0.parameters.dose != nil })
        XCTAssertEqual(record.runStatus, .complete)
        XCTAssertEqual(record.grind, 20)
        XCTAssertTrue(sut.showsQuickCapture)
        XCTAssertNil(sut.multiStepRun)
        operations = await fake.snapshotOps()
        XCTAssertEqual(operations.filter { $0 == .write(.bootSign, 3) }.count, 2)
    }

    func test_physicalStartDuringWait_cancelsAutomaticNextStepSynchronization() async throws {
        let sleep = ControlledSleep()
        let (sut, fake, _) = try makeSUT(sleep: { try await sleep.sleep($0) })
        let plan = try makeTwoStepPlan()
        try await prepareFirstStep(sut, fake: fake, plan: plan)
        await sut.start()
        await fake.simulateNotification(characteristic: .systemState, value: 1)
        try await settle()
        await setFinalRegisters(fake,[
            .systemState: 0, .servoAngle: 50, .motorRPM: 1200, .feedRPM: 70
        ])
        await fake.simulateNotification(characteristic: .systemState, value: 0)
        try await settle()

        await fake.simulateNotification(characteristic: .systemState, value: 0)
        try await settle()
        guard case .waiting = sut.multiStepRun?.transition else {
            return XCTFail("重复 idle 不得取消 3 秒等待")
        }

        await fake.simulateNotification(characteristic: .systemState, value: 1)
        try await settle()
        sleep.resume()
        await setFinalRegisters(fake,[
            .systemState: 0, .servoAngle: 50, .motorRPM: 1200, .feedRPM: 70
        ])
        await fake.simulateNotification(characteristic: .systemState, value: 0)
        try await settle()

        XCTAssertEqual(sut.multiStepRun?.transition, .awaitingContinuation)
        XCTAssertEqual(sut.phase, .failure("ready.resyncRequired"))
        let operations = await fake.snapshotOps()
        XCTAssertFalse(operations.contains(.write(.targetAngle, 50)))
    }

    func test_continueAfterInterruption_restartsBothThreeSecondWaits() async throws {
        let sleep = ControlledSleep()
        let (sut, fake, _) = try makeSUT(sleep: { try await sleep.sleep($0) })
        let plan = try makeTwoStepPlan()
        try await prepareFirstStep(sut, fake: fake, plan: plan)
        await sut.start()
        await fake.simulateNotification(characteristic: .systemState, value: 1)
        try await settle()
        await fake.simulateNotification(characteristic: .systemState, value: 0)
        try await settle()
        await fake.simulateNotification(characteristic: .systemState, value: 2)
        try await settle()
        XCTAssertEqual(sut.multiStepRun?.transition, .awaitingContinuation)

        await setFinalRegisters(fake,[
            .systemState: 0, .servoAngle: 50, .motorRPM: 1200, .feedRPM: 70
        ])
        await fake.simulateNotification(characteristic: .systemState, value: 0)
        try await settle()
        await sut.continueToNextStep()
        try await settle()

        XCTAssertEqual(sleep.durations, [.seconds(3), .seconds(3)])
        var operations = await fake.snapshotOps()
        XCTAssertFalse(operations.contains(.write(.targetAngle, 50)))

        try await releaseNextStepGate(sleep)
        try await completeParameterAdjustment(fake)

        XCTAssertEqual(sut.phase, .readyToStart(plan.steps[1].parameters))
        XCTAssertEqual(sleep.durations, Array(repeating: .seconds(3), count: 3))
        operations = await fake.snapshotOps()
        XCTAssertEqual(operations.filter { $0 == .write(.targetAngle, 50) }.count, 1)
    }

    func test_physicalFirstStep_completesRunWithoutAppStopOrAutomaticRecord() async throws {
        let sleep = ControlledSleep()
        let (sut, fake, context) = try makeSUT(sleep: { try await sleep.sleep($0) })
        let plan = try makeTwoStepPlan()
        try await prepareFirstStep(sut, fake: fake, plan: plan)

        await fake.simulateNotification(characteristic: .systemState, value: 1)
        try await settle()

        guard case .grinding = sut.phase else {
            return XCTFail("就绪步骤的机身启动必须进入当前多段研磨")
        }
        XCTAssertEqual(sut.multiStepRun?.activeOrigin, .physicalButton)
        try await sut.stop()
        var operations = await fake.snapshotOps()
        XCTAssertFalse(operations.contains(.write(.bootSign, 4)))

        await setFinalRegisters(fake,[
            .systemState: 0, .servoAngle: 50, .motorRPM: 1200, .feedRPM: 70
        ])
        await fake.simulateNotification(characteristic: .systemState, value: 0)
        try await settle()
        try await releaseNextStepGate(sleep)
        try await completeParameterAdjustment(fake)
        await sut.start()
        await fake.simulateNotification(characteristic: .systemState, value: 1)
        try await settle()
        await fake.simulateNotification(characteristic: .systemState, value: 0)
        try await settle()

        XCTAssertEqual(sut.multiStepRun?.outcomes.map(\.originRaw), ["physicalButton", "appInitiated"])
        XCTAssertEqual(sut.multiStepRun?.transition, .finished(.complete))
        XCTAssertEqual(sut.phase, .completedWithoutRecord)
        XCTAssertFalse(sut.showsQuickCapture)
        XCTAssertTrue(try context.fetch(FetchDescriptor<GrindRecord>()).isEmpty)
        operations = await fake.snapshotOps()
        XCTAssertEqual(operations.filter { $0 == .write(.bootSign, 3) }.count, 1)
    }

    func test_offlineLateGrindingBetweenSteps_doesNotClaimCurrentStepOrWriteParameters() async throws {
        let sleep = ControlledSleep()
        let (sut, firstFake, _) = try makeSUT(sleep: { try await sleep.sleep($0) })
        let plan = try makeTwoStepPlan()
        try await prepareFirstStep(sut, fake: firstFake, plan: plan)
        await sut.start()
        await firstFake.simulateNotification(characteristic: .systemState, value: 1)
        try await settle()
        await firstFake.simulateNotification(characteristic: .systemState, value: 0)
        try await settle()
        let secondFake = FakeTransport()
        await setFinalRegisters(secondFake, [
            .systemState: 1, .servoAngle: 0, .motorRPM: 1200, .feedRPM: 70
        ])
        sut.onDemandConnection = { try await sut.connect(transport: secondFake) }

        await firstFake.simulateDisconnect()
        try await settle()

        XCTAssertEqual(sut.multiStepRun?.activeOrigin, nil)
        XCTAssertEqual(sut.multiStepRun?.outcomes.count, 1)
        XCTAssertEqual(sut.multiStepRun?.includesPhysicalStep, false)
        XCTAssertEqual(sut.phase, .failure("ready.resyncRequired"))
        let secondOperations = await secondFake.snapshotOps()
        XCTAssertFalse(secondOperations.contains { if case .write = $0 { true } else { false } })
    }

    func test_nextStepWriteUnknown_reconnectsReadOnlyWithoutReplayingOrRestartingGate() async throws {
        let sleep = ControlledSleep()
        let (sut, firstFake, _) = try makeSUT(sleep: { try await sleep.sleep($0) })
        let plan = try makeTwoStepPlan()
        try await prepareFirstStep(sut, fake: firstFake, plan: plan)
        await sut.start()
        await firstFake.simulateNotification(characteristic: .systemState, value: 1)
        try await settle()
        await setFinalRegisters(firstFake, [
            .systemState: 0, .servoAngle: 0, .motorRPM: 1200, .feedRPM: 70
        ])
        await firstFake.simulateNotification(characteristic: .systemState, value: 0)
        try await settle()
        await firstFake.setOnWrite { characteristic, value in
            guard characteristic == .targetAngle, value == 50 else { return }
            await firstFake.simulateDisconnect()
            try? await Task.sleep(for: .milliseconds(50))
        }
        let secondFake = FakeTransport()
        await setFinalRegisters(secondFake, [
            .systemState: 0, .servoAngle: 50, .motorRPM: 1200, .feedRPM: 70
        ])
        sut.onDemandConnection = { try await sut.connect(transport: secondFake) }

        try await releaseNextStepGate(sleep)
        try await settle()

        XCTAssertEqual(sut.phase, .readyToStart(plan.steps[1].parameters))
        XCTAssertEqual(sleep.durations, [.seconds(3), .seconds(3)])
        let secondOperations = await secondFake.snapshotOps()
        XCTAssertFalse(secondOperations.contains { if case .write = $0 { true } else { false } })
    }

    func test_nextStepPreflightDisconnect_restartsBothGatesBeforeWritingOnNewTransport() async throws {
        let sleep = ControlledSleep()
        let (sut, firstFake, _) = try makeSUT(sleep: { try await sleep.sleep($0) })
        let plan = try makeTwoStepPlan()
        try await prepareFirstStep(sut, fake: firstFake, plan: plan)
        await sut.start()
        await firstFake.simulateNotification(characteristic: .systemState, value: 1)
        try await settle()
        await setFinalRegisters(firstFake, [
            .systemState: 0, .servoAngle: 0, .motorRPM: 1200, .feedRPM: 70
        ])
        await firstFake.simulateNotification(characteristic: .systemState, value: 0)
        try await settle()
        await firstFake.setOnRead { characteristic in
            guard characteristic == .servoAngle else { return }
            await firstFake.simulateDisconnect()
            try? await Task.sleep(for: .milliseconds(50))
        }
        let secondFake = FakeTransport()
        await setFinalRegisters(secondFake, [
            .systemState: 0, .servoAngle: 0, .motorRPM: 1200, .feedRPM: 70
        ])
        sut.onDemandConnection = { try await sut.connect(transport: secondFake) }

        try await releaseNextStepGate(sleep)
        try await settle()

        XCTAssertEqual(sleep.durations.filter { $0 == .seconds(3) }, Array(repeating: .seconds(3), count: 3))
        var secondOperations = await secondFake.snapshotOps()
        XCTAssertFalse(secondOperations.contains(.write(.targetAngle, 50)))

        try await releaseNextStepGate(sleep)
        try await settle()

        // 闸门帧恰为 3 秒节奏；随后最终校验的 300ms 重读可能已开始，不计入闸门断言。
        XCTAssertEqual(sleep.durations.filter { $0 == .seconds(3) }, Array(repeating: .seconds(3), count: 4))
        secondOperations = await secondFake.snapshotOps()
        XCTAssertEqual(secondOperations.filter { $0 == .write(.targetAngle, 50) }.count, 1)
        XCTAssertFalse(secondOperations.contains(.write(.bootSign, 3)))
    }

    func test_disconnectBetweenSteps_reconnectsAndRestartsBothGatesWithoutManualContinuation() async throws {
        let sleep = ControlledSleep()
        let currentTime = Date(timeIntervalSince1970: 30_000)
        let (sut, firstFake, _) = try makeSUT(
            sleep: { try await sleep.sleep($0) }, now: { currentTime }
        )
        let plan = try makeTwoStepPlan()
        try await prepareFirstStep(sut, fake: firstFake, plan: plan)
        await sut.start()
        await firstFake.simulateNotification(characteristic: .systemState, value: 1)
        try await settle()
        await firstFake.simulateNotification(characteristic: .systemState, value: 0)
        try await settle()
        let secondFake = FakeTransport()
        await setFinalRegisters(secondFake, [
            .systemState: 0, .servoAngle: 0, .motorRPM: 1200, .feedRPM: 70
        ])
        sut.onDemandConnection = { try await sut.connect(transport: secondFake) }

        await firstFake.simulateDisconnect()
        try await settle()

        XCTAssertEqual(sut.multiStepRun?.transition, .waiting(nextSyncAt: currentTime.addingTimeInterval(3)))
        XCTAssertEqual(sleep.durations, [.seconds(3), .seconds(3)])
        var secondOperations = await secondFake.snapshotOps()
        XCTAssertFalse(secondOperations.contains(.write(.targetAngle, 50)))

        try await releaseNextStepGate(sleep)
        try await settle()

        XCTAssertEqual(sleep.durations.filter { $0 == .seconds(3) }, [.seconds(3), .seconds(3), .seconds(3)])
        secondOperations = await secondFake.snapshotOps()
        XCTAssertEqual(secondOperations.filter { $0 == .write(.targetAngle, 50) }.count, 1)
        XCTAssertFalse(secondOperations.contains(.write(.bootSign, 3)))
    }

    func test_disconnectDuringFirstAppStep_recoveryIdleKeepsRunAndStartsNextStepGate() async throws {
        let sleep = ControlledSleep()
        let (sut, firstFake, context) = try makeSUT(sleep: { try await sleep.sleep($0) })
        let plan = try makeTwoStepPlan()
        try await prepareFirstStep(sut, fake: firstFake, plan: plan)
        await sut.start()
        await firstFake.simulateNotification(characteristic: .systemState, value: 1)
        try await settle()
        let secondFake = FakeTransport()
        await setFinalRegisters(secondFake, [
            .systemState: 0, .servoAngle: 50, .motorRPM: 1200, .feedRPM: 70
        ])
        sut.onDemandConnection = { try await sut.connect(transport: secondFake) }

        await firstFake.simulateDisconnect()
        try await settle()

        XCTAssertEqual(sut.multiStepRun?.outcomes.count, 1)
        XCTAssertEqual(sut.multiStepRun?.currentStepIndex, 1)
        XCTAssertEqual(sleep.durations, [.seconds(3)])
        XCTAssertTrue(try context.fetch(FetchDescriptor<GrindRecord>()).isEmpty)
        let secondWrites = await secondFake.snapshotOps().filter {
            if case .write = $0 { return true }
            return false
        }
        XCTAssertTrue(secondWrites.isEmpty)
    }

    func test_appStopDuringFirstStep_createsOneIncompleteRecordAndAbandonsRemainingSteps() async throws {
        let sleep = ControlledSleep()
        let (sut, fake, context) = try makeSUT(sleep: { try await sleep.sleep($0) })
        let plan = try makeTwoStepPlan()
        try await prepareFirstStep(sut, fake: fake, plan: plan)
        await sut.start()
        await fake.simulateNotification(characteristic: .systemState, value: 1)
        try await settle()
        await fake.setReadValues([.systemState: 1])

        try await sut.stop()
        await fake.simulateNotification(characteristic: .systemState, value: 0)
        try await settle()

        let records = try context.fetch(FetchDescriptor<GrindRecord>())
        XCTAssertEqual(records.count, 1)
        let record = try XCTUnwrap(records.first)
        XCTAssertEqual(record.runStatus, .incomplete)
        XCTAssertEqual(record.plannedStepCount, 2)
        XCTAssertEqual(record.stepSnapshots.count, 1)
        XCTAssertTrue(record.manuallyStopped)
        XCTAssertTrue(sleep.durations.isEmpty)
        XCTAssertTrue(sut.showsQuickCapture)
        let operations = await fake.snapshotOps()
        XCTAssertEqual(operations.filter { $0 == .write(.bootSign, 4) }.count, 1)
    }

    func test_endRemainingStepsBetweenSteps_recordsIncompleteWithoutWritingStop() async throws {
        let sleep = ControlledSleep()
        let (sut, fake, context) = try makeSUT(sleep: { try await sleep.sleep($0) })
        let plan = try makeTwoStepPlan()
        try await prepareFirstStep(sut, fake: fake, plan: plan)
        await sut.start()
        await fake.simulateNotification(characteristic: .systemState, value: 1)
        try await settle()
        await fake.simulateNotification(characteristic: .systemState, value: 0)
        try await settle()
        let operationsBeforeEnding = await fake.snapshotOps()

        sut.endRemainingSteps()
        sleep.resume()
        try await settle()

        let record = try XCTUnwrap(context.fetch(FetchDescriptor<GrindRecord>()).first)
        XCTAssertEqual(record.runStatus, .incomplete)
        XCTAssertEqual(record.plannedStepCount, 2)
        XCTAssertEqual(record.stepSnapshots.count, 1)
        let operationsAfterEnding = await fake.snapshotOps()
        XCTAssertEqual(operationsAfterEnding, operationsBeforeEnding)
        XCTAssertFalse(operationsAfterEnding.contains(.write(.bootSign, 4)))
    }

    func test_endRemainingAfterDisconnectWithUnconfirmedAppSession_keepsFullScreenWithoutRecordOrStop() async throws {
        let (sut, fake, context) = try makeSUT()
        try await prepareFirstStep(sut, fake: fake, plan: makeTwoStepPlan())
        await sut.start()
        await fake.simulateNotification(characteristic: .systemState, value: 1)
        try await settle()
        await fake.reset()
        try await settle()
        XCTAssertEqual(sut.multiStepRun?.outcomes.count, 0)

        sut.endRemainingSteps()

        guard case .grinding = sut.phase else {
            return XCTFail("结果未确认的 App 会话不得被当成已完成或退出全屏")
        }
        XCTAssertNotEqual(sut.multiStepRun?.transition, .finished(.incomplete))
        XCTAssertTrue(try context.fetch(FetchDescriptor<GrindRecord>()).isEmpty)
        let operations = await fake.snapshotOps()
        XCTAssertFalse(operations.contains(.write(.bootSign, 4)))
    }

    func test_abandonDuringParameterAdjustment_ignoresLateEventsWithoutWritingStop() async throws {
        let sleep = ControlledSleep()
        let (sut, fake, context) = try makeSUT(sleep: { try await sleep.sleep($0) })
        try await prepareFirstStep(sut, fake: fake, plan: makeTwoStepPlan())
        await sut.start()
        await fake.simulateNotification(characteristic: .systemState, value: 1)
        try await settle()
        await setFinalRegisters(fake,[
            .systemState: 0, .servoAngle: 50, .motorRPM: 1200, .feedRPM: 70
        ])
        await fake.simulateNotification(characteristic: .systemState, value: 0)
        try await settle()
        try await releaseNextStepGate(sleep)
        XCTAssertTrue(sut.isParameterAdjusting)

        sut.endRemainingSteps()
        try await completeParameterAdjustment(fake)

        let record = try XCTUnwrap(context.fetch(FetchDescriptor<GrindRecord>()).first)
        XCTAssertEqual(record.runStatus, .incomplete)
        XCTAssertEqual(record.stepSnapshots.count, 1)
        XCTAssertEqual(sut.phase, .idle)
        XCTAssertNil(sut.multiStepRun)
        let operations = await fake.snapshotOps()
        XCTAssertFalse(operations.contains(.write(.bootSign, 4)))
        XCTAssertEqual(operations.filter { $0 == .write(.targetAngle, 50) }.count, 1)
    }

    func test_disablingRecordingAfterFirstAppStart_doesNotChangeCurrentMultiStepRecord() async throws {
        let suiteName = "MultiStepSessionCoordinatorTests.Recording.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suiteName)!
        defer { defaults.removePersistentDomain(forName: suiteName) }
        let preferences = GrinderControlPreferenceStore(defaults: defaults)
        let sleep = ControlledSleep()
        let (sut, fake, context) = try makeSUT(
            sleep: { try await sleep.sleep($0) }, controlPreferences: preferences
        )
        let plan = try makeTwoStepPlan()
        try await prepareFirstStep(sut, fake: fake, plan: plan)
        await sut.start()
        await fake.simulateNotification(characteristic: .systemState, value: 1)
        try await settle()
        XCTAssertEqual(sut.multiStepRun?.recordingEnabledAtFirstAppStart, true)
        await setFinalRegisters(fake,[
            .systemState: 0, .servoAngle: 50, .motorRPM: 1200, .feedRPM: 70
        ])
        await fake.simulateNotification(characteristic: .systemState, value: 0)
        try await settle()
        preferences.isRecordingEnabled = false
        try await releaseNextStepGate(sleep)
        try await completeParameterAdjustment(fake)

        await sut.start()
        await fake.simulateNotification(characteristic: .systemState, value: 1)
        try await settle()
        await fake.simulateNotification(characteristic: .systemState, value: 0)
        try await settle()

        XCTAssertEqual(try context.fetchCount(FetchDescriptor<GrindRecord>()), 1)
    }

    func test_cancelPreparationBeforeAnyRealStep_clearsRunWithoutRecordOrStop() async throws {
        let (sut, fake, context) = try makeSUT()
        let plan = try makeTwoStepPlan()
        try await prepareFirstStep(sut, fake: fake, plan: plan)
        let operationsBeforeCancel = await fake.snapshotOps()

        sut.cancelPreparation()

        XCTAssertNil(sut.multiStepRun)
        XCTAssertNil(sut.pushedParameters)
        XCTAssertEqual(sut.phase, .idle)
        XCTAssertTrue(try context.fetch(FetchDescriptor<GrindRecord>()).isEmpty)
        let operationsAfterCancel = await fake.snapshotOps()
        XCTAssertEqual(operationsAfterCancel, operationsBeforeCancel)
        XCTAssertFalse(operationsAfterCancel.contains(.write(.bootSign, 4)))
    }

    func test_dismissingNoRecordCompletion_clearsMultiStepRun() async throws {
        let suiteName = "MultiStepSessionCoordinatorTests.Dismiss.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suiteName)!
        defer { defaults.removePersistentDomain(forName: suiteName) }
        let preferences = GrinderControlPreferenceStore(defaults: defaults)
        preferences.isRecordingEnabled = false
        let sleep = ControlledSleep()
        let (sut, fake, _) = try makeSUT(
            sleep: { try await sleep.sleep($0) }, controlPreferences: preferences
        )
        try await completeTwoAppSteps(sut, fake: fake, sleep: sleep, plan: makeTwoStepPlan())
        XCTAssertEqual(sut.phase, .completedWithoutRecord)

        sut.dismissCompletedSession()

        XCTAssertEqual(sut.phase, .idle)
        XCTAssertNil(sut.multiStepRun)
    }

    func test_disconnectAfterCompletedRunWithoutRecord_keepsTerminalCompletion() async throws {
        let suiteName = "MultiStepSessionCoordinatorTests.CompletedDisconnect.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suiteName)!
        defer { defaults.removePersistentDomain(forName: suiteName) }
        let preferences = GrinderControlPreferenceStore(defaults: defaults)
        preferences.isRecordingEnabled = false
        let sleep = ControlledSleep()
        let (sut, fake, _) = try makeSUT(
            sleep: { try await sleep.sleep($0) }, controlPreferences: preferences
        )
        try await completeTwoAppSteps(sut, fake: fake, sleep: sleep, plan: makeTwoStepPlan())
        XCTAssertEqual(sut.phase, .completedWithoutRecord)

        await fake.reset()
        try await settle()

        XCTAssertFalse(sut.isConnected)
        XCTAssertEqual(sut.phase, .completedWithoutRecord)
        XCTAssertEqual(sut.multiStepRun?.transition, .finished(.complete))
        XCTAssertEqual(sut.preparationBackAction, .hidden)
    }

    func test_reconnectAfterCompletedRunWithoutRecord_restoresTerminalCompletion() async throws {
        let suiteName = "MultiStepSessionCoordinatorTests.CompletedReconnect.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suiteName)!
        defer { defaults.removePersistentDomain(forName: suiteName) }
        let preferences = GrinderControlPreferenceStore(defaults: defaults)
        preferences.isRecordingEnabled = false
        let sleep = ControlledSleep()
        let (previous, oldFake, _) = try makeSUT(
            sleep: { try await sleep.sleep($0) }, controlPreferences: preferences
        )
        try await completeTwoAppSteps(previous, fake: oldFake, sleep: sleep, plan: makeTwoStepPlan())
        await oldFake.reset()
        try await settle()
        let (restored, _, _) = try makeSUT(controlPreferences: preferences)
        try await restored.connect()

        restored.restorePreparation(from: previous)

        XCTAssertEqual(restored.phase, .completedWithoutRecord)
        XCTAssertEqual(restored.multiStepRun?.transition, .finished(.complete))
        XCTAssertEqual(restored.preparationBackAction, .hidden)
    }

    func test_reconnectBetweenSteps_restoresWholeRunForManualContinuationWithoutWriting() async throws {
        let firstSleep = ControlledSleep()
        let (previous, oldFake, _) = try makeSUT(sleep: { try await firstSleep.sleep($0) })
        let plan = try makeTwoStepPlan()
        try await prepareFirstStep(previous, fake: oldFake, plan: plan)
        await previous.start()
        await oldFake.simulateNotification(characteristic: .systemState, value: 1)
        try await settle()
        await oldFake.simulateNotification(characteristic: .systemState, value: 0)
        try await settle()
        await oldFake.reset()
        try await settle()

        let resumedSleep = ControlledSleep()
        let (restored, newFake, _) = try makeSUT(sleep: { try await resumedSleep.sleep($0) })
        try await restored.connect()
        restored.restorePreparation(from: previous)

        XCTAssertEqual(restored.multiStepRun?.plan, plan)
        XCTAssertEqual(restored.multiStepRun?.outcomes.count, 1)
        XCTAssertEqual(restored.multiStepRun?.currentStepIndex, 1)
        XCTAssertEqual(restored.multiStepRun?.recordingEnabledAtFirstAppStart, true)
        XCTAssertEqual(restored.multiStepRun?.transition, .awaitingContinuation)
        XCTAssertEqual(restored.phase, .failure("ready.resyncRequired"))
        var operations = await newFake.snapshotOps()
        XCTAssertFalse(operations.contains { if case .write = $0 { true } else { false } })

        await setFinalRegisters(newFake,[
            .systemState: 0, .servoAngle: 50, .motorRPM: 1200, .feedRPM: 70
        ])
        await restored.continueToNextStep()
        try await settle()
        try await releaseNextStepGate(resumedSleep)
        try await completeParameterAdjustment(newFake)

        XCTAssertEqual(restored.phase, .readyToStart(plan.steps[1].parameters))
        operations = await newFake.snapshotOps()
        XCTAssertEqual(operations.filter { $0 == .write(.targetAngle, 50) }.count, 1)
    }

    func test_multiStepRecord_keepsContextCapturedAtFirstPreparation() async throws {
        var config = RecordFactory.ConfigContext(
            configId: UUID(), configName: "首次配置", drinkName: "拿铁",
            bagIds: [], bagNames: [], grinderName: "吧台磨", referenceDose: 18
        )
        let sleep = ControlledSleep()
        let (sut, fake, context) = try makeSUT(
            contextProvider: { config }, sleep: { try await sleep.sleep($0) }
        )

        try await completeTwoAppSteps(
            sut, fake: fake, sleep: sleep, plan: makeTwoStepPlan(),
            afterFirstStep: { config.configName = "后续修改" }
        )

        let record = try XCTUnwrap(context.fetch(FetchDescriptor<GrindRecord>()).first)
        XCTAssertEqual(record.configName, "首次配置")
    }

    func test_retryAfterWaitInterruption_cannotBypassThreeSecondCheck() async throws {
        let sleep = ControlledSleep()
        let (sut, fake, _) = try makeSUT(sleep: { try await sleep.sleep($0) })
        let plan = try makeTwoStepPlan()
        try await prepareFirstStep(sut, fake: fake, plan: plan)
        await sut.start()
        await fake.simulateNotification(characteristic: .systemState, value: 1)
        try await settle()
        await fake.simulateNotification(characteristic: .systemState, value: 0)
        try await settle()
        await fake.simulateNotification(characteristic: .systemState, value: 2)
        try await settle()
        await setFinalRegisters(fake,[
            .systemState: 0, .servoAngle: 50, .motorRPM: 1200, .feedRPM: 70
        ])
        await fake.simulateNotification(characteristic: .systemState, value: 0)
        try await settle()

        await fake.setOneShotReadValues([.servoAngle: 0])
        await sut.retryPreparation()
        try await settle()

        XCTAssertEqual(sleep.durations, [.seconds(3), .seconds(3)])
        let operations = await fake.snapshotOps()
        XCTAssertFalse(operations.contains(.write(.targetAngle, 50)))
    }

    func test_secondReadGrinding_cancelsAutomaticSynchronizationAndRequiresContinuation() async throws {
        let sleep = ControlledSleep()
        let (sut, fake, _) = try makeSUT(sleep: { try await sleep.sleep($0) })
        let plan = try makeTwoStepPlan()
        try await prepareFirstStep(sut, fake: fake, plan: plan)
        await sut.start()
        await fake.simulateNotification(characteristic: .systemState, value: 1)
        try await settle()
        await fake.simulateNotification(characteristic: .systemState, value: 0)
        try await settle()
        await setFinalRegisters(fake,[
            .systemState: 1, .servoAngle: 50, .motorRPM: 1200, .feedRPM: 70
        ])

        sleep.resume()
        try await settle()

        XCTAssertEqual(sut.multiStepRun?.transition, .awaitingContinuation)
        XCTAssertEqual(sut.multiStepRun?.currentStepIndex, 1)
        let operations = await fake.snapshotOps()
        XCTAssertFalse(operations.contains(.write(.targetAngle, 50)))
    }

    func test_secondReadUnknown_cancelsAutomaticSynchronizationAndRequiresContinuation() async throws {
        let sleep = ControlledSleep()
        let (sut, fake, _) = try makeSUT(sleep: { try await sleep.sleep($0) })
        let plan = try makeTwoStepPlan()
        try await prepareFirstStep(sut, fake: fake, plan: plan)
        await sut.start()
        await fake.simulateNotification(characteristic: .systemState, value: 1)
        try await settle()
        await fake.simulateNotification(characteristic: .systemState, value: 0)
        try await settle()
        await setFinalRegisters(fake,[
            .systemState: 2, .servoAngle: 50, .motorRPM: 1200, .feedRPM: 70
        ])

        sleep.resume()
        try await settle()

        XCTAssertEqual(sut.multiStepRun?.transition, .awaitingContinuation)
        let operations = await fake.snapshotOps()
        XCTAssertFalse(operations.contains(.write(.targetAngle, 50)))
    }

    func test_secondReadFailure_cancelsAutomaticSynchronizationAndRequiresContinuation() async throws {
        let sleep = ControlledSleep()
        let (sut, fake, _) = try makeSUT(sleep: { try await sleep.sleep($0) })
        let plan = try makeTwoStepPlan()
        try await prepareFirstStep(sut, fake: fake, plan: plan)
        await sut.start()
        await fake.simulateNotification(characteristic: .systemState, value: 1)
        try await settle()
        await fake.simulateNotification(characteristic: .systemState, value: 0)
        try await settle()
        await fake.setReadFailures([.systemState])

        sleep.resume()
        try await settle()

        XCTAssertEqual(sut.multiStepRun?.transition, .awaitingContinuation)
        let operations = await fake.snapshotOps()
        XCTAssertFalse(operations.contains(.write(.targetAngle, 50)))
    }

    func test_secondStepSecondIdleCheckGrinding_interruptsWithoutAutomaticRetry() async throws {
        let sleep = ControlledSleep()
        let (sut, fake, _) = try makeSUT(sleep: { try await sleep.sleep($0) })
        try await prepareFirstStep(sut, fake: fake, plan: makeTwoStepPlan())
        await sut.start()
        await fake.simulateNotification(characteristic: .systemState, value: 1)
        try await settle()
        await setFinalRegisters(fake,[
            .systemState: 0, .servoAngle: 50, .motorRPM: 1200, .feedRPM: 70
        ])
        await fake.simulateNotification(characteristic: .systemState, value: 0)
        try await settle()
        sleep.resume()
        try await settle()
        await setFinalRegisters(fake,[
            .systemState: 1, .servoAngle: 50, .motorRPM: 1200, .feedRPM: 70
        ])

        sleep.resume()
        try await settle()

        XCTAssertEqual(sut.multiStepRun?.transition, .awaitingContinuation)
        XCTAssertEqual(sut.phase, .failure("ready.resyncRequired"))
        XCTAssertEqual(sleep.durations, [.seconds(3), .seconds(3)])
        let operations = await fake.snapshotOps()
        XCTAssertFalse(operations.contains(.write(.targetAngle, 50)))
    }

    func test_secondStepSecondIdleCheckUnknown_interruptsWithoutAutomaticRetry() async throws {
        let sleep = ControlledSleep()
        let (sut, fake, _) = try makeSUT(sleep: { try await sleep.sleep($0) })
        try await prepareFirstStep(sut, fake: fake, plan: makeTwoStepPlan())
        await sut.start()
        await fake.simulateNotification(characteristic: .systemState, value: 1)
        try await settle()
        await setFinalRegisters(fake,[
            .systemState: 0, .servoAngle: 50, .motorRPM: 1200, .feedRPM: 70
        ])
        await fake.simulateNotification(characteristic: .systemState, value: 0)
        try await settle()
        sleep.resume()
        try await settle()
        await setFinalRegisters(fake,[
            .systemState: 2, .servoAngle: 50, .motorRPM: 1200, .feedRPM: 70
        ])

        sleep.resume()
        try await settle()

        XCTAssertEqual(sut.multiStepRun?.transition, .awaitingContinuation)
        XCTAssertEqual(sut.phase, .failure("ready.resyncRequired"))
        XCTAssertEqual(sleep.durations, [.seconds(3), .seconds(3)])
        let operations = await fake.snapshotOps()
        XCTAssertFalse(operations.contains(.write(.targetAngle, 50)))
    }

    func test_secondStepSecondIdleCheckReadFailure_interruptsWithoutAutomaticRetry() async throws {
        let sleep = ControlledSleep()
        let (sut, fake, _) = try makeSUT(sleep: { try await sleep.sleep($0) })
        try await prepareFirstStep(sut, fake: fake, plan: makeTwoStepPlan())
        await sut.start()
        await fake.simulateNotification(characteristic: .systemState, value: 1)
        try await settle()
        await setFinalRegisters(fake,[
            .systemState: 0, .servoAngle: 50, .motorRPM: 1200, .feedRPM: 70
        ])
        await fake.simulateNotification(characteristic: .systemState, value: 0)
        try await settle()
        sleep.resume()
        try await settle()
        await fake.setOneShotReadFailures([.systemState])

        sleep.resume()
        try await settle()

        XCTAssertEqual(sut.multiStepRun?.transition, .awaitingContinuation)
        XCTAssertEqual(sut.phase, .failure("ready.resyncRequired"))
        XCTAssertEqual(sleep.durations, [.seconds(3), .seconds(3)])
        let operations = await fake.snapshotOps()
        XCTAssertFalse(operations.contains(.write(.targetAngle, 50)))
    }

    func test_currentStepSynchronizationFailure_retriesSameStepWithoutSkippingOrStarting() async throws {
        let sleep = ControlledSleep()
        let (sut, fake, context) = try makeSUT(sleep: { try await sleep.sleep($0) })
        let plan = try XCTUnwrap(GrindStepPlan(steps: [
            GrindStep(grind: 20, motor: 1100, feed: 60),
            GrindStep(grind: 50, motor: 1200, feed: 70),
            GrindStep(grind: 80, motor: 1300, feed: 80)
        ]))
        try await prepareFirstStep(sut, fake: fake, plan: plan)
        await sut.start()
        await fake.simulateNotification(characteristic: .systemState, value: 1)
        try await settle()
        await setFinalRegisters(fake,[
            .systemState: 0, .servoAngle: 50, .motorRPM: 1200, .feedRPM: 70
        ])
        await fake.simulateNotification(characteristic: .systemState, value: 0)
        try await settle()
        await fake.setOneShotReadFailures([.servoAngle])

        try await releaseNextStepGate(sleep)

        XCTAssertEqual(sut.phase, .failure("push.not.in.place"))
        XCTAssertEqual(sut.multiStepRun?.currentStepIndex, 1)
        XCTAssertEqual(sut.multiStepRun?.outcomes.count, 1)

        await fake.setReadFailures([])
        await fake.setOneShotReadValues([.servoAngle: 0])
        await sut.retryPreparation()
        try await settle()

        XCTAssertEqual(
            sleep.durations, [.seconds(3), .seconds(3), .seconds(3)],
            "后续段预读失败后的重试也必须从第一轮重新开始双 3 秒稳定空闲闸门"
        )
        var operations = await fake.snapshotOps()
        XCTAssertEqual(operations.filter { $0 == .write(.targetAngle, 50) }.count, 0)

        try await releaseNextStepGate(sleep)
        try await completeParameterAdjustment(fake)

        XCTAssertEqual(sut.phase, .readyToStart(plan.steps[1].parameters))
        XCTAssertEqual(sut.multiStepRun?.currentStepIndex, 1)
        operations = await fake.snapshotOps()
        XCTAssertEqual(operations.filter { $0 == .write(.targetAngle, 50) }.count, 1)
        XCTAssertFalse(operations.contains(.write(.targetAngle, 80)))
        XCTAssertEqual(operations.filter { $0 == .write(.bootSign, 3) }.count, 1)
        XCTAssertTrue(try context.fetch(FetchDescriptor<GrindRecord>()).isEmpty)
    }

    func test_firstStepCompletionDiagnostic_reportsCompletedStepNumberBeforeAdvancing() async throws {
        let diagnostics = DiagnosticLog()
        let sleep = ControlledSleep()
        let (sut, fake, _) = try makeSUT(
            sleep: { try await sleep.sleep($0) }, diagnostics: diagnostics
        )

        try await prepareFirstStep(sut, fake: fake, plan: makeTwoStepPlan())
        await sut.start()
        await fake.simulateNotification(characteristic: .systemState, value: 1)
        try await settle()
        await setFinalRegisters(fake, [
            .systemState: 0, .servoAngle: 50, .motorRPM: 1200, .feedRPM: 70
        ])
        await fake.simulateNotification(characteristic: .systemState, value: 0)
        try await settle()

        let exported = await diagnostics.export()
        XCTAssertTrue(
            exported.contains("step=1/2"),
            "第一段完成日志必须记 step=1/2（序号在进入等待前定格），实际：\(exported)"
        )
    }

    func test_completingMultiStepRun_exportsSessionCompletionDiagnostic() async throws {
        let diagnostics = DiagnosticLog()
        let sleep = ControlledSleep()
        let (sut, fake, _) = try makeSUT(
            sleep: { try await sleep.sleep($0) }, diagnostics: diagnostics
        )

        try await completeTwoAppSteps(sut, fake: fake, sleep: sleep, plan: makeTwoStepPlan())

        let exported = await diagnostics.export()
        XCTAssertTrue(exported.contains("sessionCompleted"), "多段最终完成必须保留会话诊断")
    }

    private func releaseNextStepGate(_ sleep: ControlledSleep) async throws {
        sleep.resume()
        try await settle()
        sleep.resume()
        try await settle()
    }

    private func completeTwoAppSteps(
        _ sut: GrindSessionCoordinator, fake: FakeTransport,
        sleep: ControlledSleep, plan: GrindStepPlan,
        afterFirstStep: () -> Void = {}
    ) async throws {
        try await prepareFirstStep(sut, fake: fake, plan: plan)
        await sut.start()
        await fake.simulateNotification(characteristic: .systemState, value: 1)
        try await settle()
        await setFinalRegisters(fake,[
            .systemState: 0, .servoAngle: 50, .motorRPM: 1200, .feedRPM: 70
        ])
        await fake.simulateNotification(characteristic: .systemState, value: 0)
        try await settle()
        afterFirstStep()
        try await releaseNextStepGate(sleep)
        try await completeParameterAdjustment(fake)
        await sut.start()
        await fake.simulateNotification(characteristic: .systemState, value: 1)
        try await settle()
        await fake.simulateNotification(characteristic: .systemState, value: 0)
        try await settle()
    }

    private func setFinalRegisters(
        _ fake: FakeTransport, _ values: [CrystalGATT.Characteristic: UInt16]
    ) async {
        await fake.setReadValues(values)
        await fake.setOneShotReadValues([.servoAngle: 0])
    }

    private func prepareFirstStep(
        _ sut: GrindSessionCoordinator, fake: FakeTransport, plan: GrindStepPlan
    ) async throws {
        try await sut.connect()
        await setFinalRegisters(fake,[
            .systemState: 0, .servoAngle: 20, .motorRPM: 1100, .feedRPM: 60
        ])
        sut.beginPreparation(plan)
        await sut.synchronizePreparedParameters()
        try await completeParameterAdjustment(fake)
    }

    private func settle() async throws {
        try await Task.sleep(nanoseconds: 150_000_000)
    }

    private func completeParameterAdjustment(_ fake: FakeTransport) async throws {
        await fake.simulateNotification(characteristic: .systemState, value: 1)
        await fake.simulateNotification(characteristic: .systemState, value: 0)
        try await settle()
    }
}

@MainActor
private final class ControlledSleep {
    private(set) var durations: [Duration] = []
    private var continuation: CheckedContinuation<Void, Error>?

    func sleep(_ duration: Duration) async throws {
        durations.append(duration)
        try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { continuation in
                self.continuation = continuation
            }
        } onCancel: {
            Task { @MainActor [weak self] in
                self?.continuation?.resume(throwing: CancellationError())
                self?.continuation = nil
            }
        }
    }

    func resume() {
        continuation?.resume()
        continuation = nil
    }
}

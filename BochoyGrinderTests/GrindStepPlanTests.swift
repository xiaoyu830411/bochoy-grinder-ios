import XCTest
@testable import BochoyGrinder

final class GrindStepPlanTests: XCTestCase {

    func test_appendStep_copiesEveryParameterFromCurrentLastStep() {
        let first = GrindStep(grind: 20, motor: 1100, feed: 60)
        var plan = GrindStepPlan(first: first)

        plan.appendStep()

        XCTAssertEqual(plan.steps, [first, first])
    }

    func test_appendStep_atFiveSteps_doesNotAddSixthStep() {
        var plan = GrindStepPlan(first: GrindStep(grind: 20, motor: 1100, feed: 60))
        for _ in 1..<GrindStepPlan.maximumStepCount {
            plan.appendStep()
        }

        plan.appendStep()

        XCTAssertEqual(plan.steps.count, GrindStepPlan.maximumStepCount)
    }

    func test_removeStep_atMiddle_preservesOrderOfRemainingSteps() throws {
        let first = GrindStep(grind: 20, motor: 1100, feed: 60)
        let second = GrindStep(grind: 50, motor: 1200, feed: 70)
        let third = GrindStep(grind: 80, motor: 1300, feed: 80)
        var plan = try XCTUnwrap(GrindStepPlan(steps: [first, second, third]))

        plan.removeStep(at: 1)

        XCTAssertEqual(plan.steps, [first, third])
    }

    func test_removeStep_whenOnlyOneStep_keepsThatStep() {
        let first = GrindStep(grind: 20, motor: 1100, feed: 60)
        var plan = GrindStepPlan(first: first)

        plan.removeStep(at: 0)

        XCTAssertEqual(plan.steps, [first])
    }

    func test_updateStep_replacesOnlyTheSelectedStep() throws {
        let first = GrindStep(grind: 20, motor: 1100, feed: 60)
        let second = GrindStep(grind: 50, motor: 1200, feed: 70)
        let updated = GrindStep(grind: 55, motor: 1250, feed: 75)
        var plan = try XCTUnwrap(GrindStepPlan(steps: [first, second]))

        plan.updateStep(updated, at: 1)

        XCTAssertEqual(plan.steps, [first, updated])
    }

    func test_init_withMoreThanFiveSteps_returnsNil() {
        let step = GrindStep(grind: 20, motor: 1100, feed: 60)

        let plan = GrindStepPlan(steps: Array(repeating: step, count: 6))

        XCTAssertNil(plan)
    }

    func test_init_withoutSteps_returnsNil() {
        XCTAssertNil(GrindStepPlan(steps: []))
    }

    func test_newStep_withoutReferenceDose_hasExplicitBlankDoseMarker() {
        let step = GrindStep(grind: 20, motor: 1100, feed: 60)

        XCTAssertNotNil(step.dose)
        XCTAssertNil(step.dose?.grams)
    }

    func test_legacyStepJSON_withoutDoseKey_decodesAsLegacyMarker() throws {
        let data = try XCTUnwrap(#"{"grind":20,"motor":1100,"feed":60}"#.data(using: .utf8))

        let step = try JSONDecoder().decode(GrindStep.self, from: data)

        XCTAssertNil(step.dose)
    }

    func test_explicitBlankDose_survivesJSONRoundTripAsExplicitBlank() throws {
        let encoded = try JSONEncoder().encode(GrindStep(grind: 20, motor: 1100, feed: 60))

        let decoded = try JSONDecoder().decode(GrindStep.self, from: encoded)

        XCTAssertNotNil(decoded.dose)
        XCTAssertNil(decoded.dose?.grams)
    }

    func test_valuedDose_survivesJSONRoundTrip() throws {
        let step = GrindStep(grind: 20, motor: 1100, feed: 60, dose: StepDose(grams: 18))

        let decoded = try JSONDecoder().decode(GrindStep.self, from: JSONEncoder().encode(step))

        XCTAssertEqual(decoded.dose?.grams, 18)
    }

    func test_appendStep_copiesReferenceDoseFromLastStep() {
        var plan = GrindStepPlan(first: GrindStep(
            grind: 20, motor: 1100, feed: 60, dose: StepDose(grams: 18)
        ))

        plan.appendStep()

        XCTAssertEqual(plan.steps[1].dose, StepDose(grams: 18))
    }

    func test_normalizedReferenceDoses_clampsEveryValueAndPreservesExplicitBlank() throws {
        var plan = try XCTUnwrap(GrindStepPlan(steps: [
            GrindStep(grind: 20, motor: 1100, feed: 60, dose: StepDose(grams: 101)),
            GrindStep(grind: 50, motor: 1200, feed: 70, dose: StepDose(grams: 0.5)),
            GrindStep(grind: 80, motor: 1300, feed: 80, dose: StepDose(grams: nil))
        ]))

        plan = plan.normalizedReferenceDoses()

        XCTAssertEqual(plan.steps.map(\.dose?.grams), [100, 1, nil])
        XCTAssertTrue(plan.steps.allSatisfy { $0.dose != nil })
    }
}

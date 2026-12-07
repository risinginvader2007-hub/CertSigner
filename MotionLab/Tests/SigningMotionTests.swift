import Foundation
import XCTest
#if canImport(PrismMotionCore)
@testable import PrismMotionCore
#else
@testable import CertSigner
#endif

final class SigningMotionTests: XCTestCase {
    private let active = MotionContext(isVisible: true, isSceneActive: true, reduceMotion: false)
    private let result = CommittedSigningResult(signedAppID: UUID())

    private func apply(
        _ event: SigningPresentation.Event,
        to state: inout SigningPresentation,
        sequence: UInt64,
        attempt: UUID? = nil,
        context: MotionContext? = nil
    ) -> Bool {
        let update = SigningPresentation.Update(attempt: attempt ?? state.attempt, sequence: sequence, event: event)
        return state.apply(update, context: context ?? active)
    }

    func testPackagingOneDoesNotCommitAndExplicitResultEmitsOnce() {
        let id = UUID()
        var state = SigningPresentation(attempt: id)
        XCTAssertTrue(apply(.progress(.packaging, .measured(1)), to: &state, sequence: 1))
        XCTAssertEqual(state.measuredFraction, 0.99)
        XCTAssertNil(state.takeFeedback())
        XCTAssertTrue(apply(.committed(result), to: &state, sequence: 2))
        XCTAssertEqual(state.phase, .succeeded(result))
        XCTAssertEqual(state.measuredFraction, 1)
        XCTAssertEqual(state.takeFeedback(), .success(id))
        XCTAssertFalse(apply(.committed(result), to: &state, sequence: 3))
        XCTAssertNil(state.takeFeedback())
    }

    func testHiddenCompletionRetainsResultAndCannotReplayOnReopen() {
        var state = SigningPresentation(attempt: UUID())
        var hidden = active
        hidden.isVisible = false
        XCTAssertTrue(apply(.committed(result), to: &state, sequence: 1, context: hidden))
        XCTAssertEqual(state.phase, .succeeded(result))
        XCTAssertNil(state.takeFeedback())
        XCTAssertFalse(apply(.committed(result), to: &state, sequence: 2, context: active))
        XCTAssertNil(state.takeFeedback())
    }

    func testRetryResetsWithoutTakingStaleAttemptEvents() {
        let first = UUID()
        var state = SigningPresentation(attempt: first)
        XCTAssertFalse(state.beginAttempt(UUID()))
        XCTAssertTrue(apply(.progress(.signing, .measured(0.64)), to: &state, sequence: 1))
        XCTAssertTrue(apply(.cancelled, to: &state, sequence: 2))
        XCTAssertTrue(state.beginAttempt(UUID()))
        XCTAssertNil(state.measuredFraction)
        XCTAssertEqual(state.phase, .inProgress(.preparing))
        XCTAssertFalse(apply(.committed(result), to: &state, sequence: 40, attempt: first))
        XCTAssertTrue(apply(.progress(.preparing, .measured(0.12)), to: &state, sequence: 1))
        XCTAssertEqual(state.measuredFraction, 0.12)
        XCTAssertNil(state.takeFeedback())
    }

    func testMalformedRegressiveAndOutOfOrderSamplesDoNotMoveBackward() {
        var state = SigningPresentation(attempt: UUID())
        XCTAssertTrue(apply(.progress(.signing, .measured(-3)), to: &state, sequence: 1))
        XCTAssertEqual(state.measuredFraction, 0)
        XCTAssertTrue(apply(.progress(.signing, .measured(0.70)), to: &state, sequence: 4))
        XCTAssertFalse(apply(.progress(.signing, .measured(0.92)), to: &state, sequence: 2))
        XCTAssertFalse(apply(.progress(.preparing, .measured(0.92)), to: &state, sequence: 5))
        XCTAssertFalse(apply(.progress(.signing, .measured(.nan)), to: &state, sequence: 6))
        XCTAssertTrue(apply(.progress(.signing, .measured(0.12)), to: &state, sequence: 7))
        XCTAssertEqual(state.measuredFraction, 0.70)
        XCTAssertTrue(apply(.progress(.packaging, .measured(1.4)), to: &state, sequence: 8))
        XCTAssertEqual(state.measuredFraction, 0.99)
    }

    func testIndeterminateAndWaitingDoNotInventPercentages() {
        var state = SigningPresentation(attempt: UUID())
        XCTAssertTrue(apply(.progress(.signing, .indeterminate), to: &state, sequence: 1))
        XCTAssertNil(state.measuredFraction)
        XCTAssertTrue(state.runsIndeterminateTrack(in: active))
        XCTAssertTrue(apply(.waiting, to: &state, sequence: 2))
        XCTAssertNil(state.measuredFraction)
        XCTAssertFalse(state.runsIndeterminateTrack(in: active))
        XCTAssertTrue(apply(.progress(.signing, .measured(0.46)), to: &state, sequence: 3))
        XCTAssertEqual(state.measuredFraction, 0.46)
    }

    func testFailureAndCancellationNeverDeliverSuccess() {
        let attempt = UUID()
        var failed = SigningPresentation(attempt: attempt)
        XCTAssertTrue(apply(.progress(.signing, .measured(0.46)), to: &failed, sequence: 1))
        XCTAssertTrue(apply(.failed("Fixture"), to: &failed, sequence: 2))
        XCTAssertEqual(failed.measuredFraction, 0.46)
        XCTAssertEqual(failed.takeFeedback(), .failure(attempt))
        XCTAssertFalse(apply(.committed(result), to: &failed, sequence: 3))
        XCTAssertNil(failed.takeFeedback())

        var cancelled = SigningPresentation(attempt: UUID())
        XCTAssertTrue(apply(.cancelled, to: &cancelled, sequence: 1))
        XCTAssertFalse(apply(.committed(result), to: &cancelled, sequence: 2))
        XCTAssertNil(cancelled.takeFeedback())
    }

    func testHiddenInactiveReducedAndLowPowerStopComet() {
        let state = SigningPresentation(attempt: UUID())
        XCTAssertTrue(state.runsIndeterminateTrack(in: active))
        var context = active
        context.isVisible = false
        XCTAssertFalse(state.runsIndeterminateTrack(in: context))
        context = active
        context.isSceneActive = false
        XCTAssertFalse(state.runsIndeterminateTrack(in: context))
        context = active
        context.reduceMotion = true
        XCTAssertFalse(state.runsIndeterminateTrack(in: context))
        context = active
        context.isLowPower = true
        XCTAssertFalse(state.runsIndeterminateTrack(in: context))
    }

    func testCurveRetargetsFromItsCurrentPoseAndNeverLeadsSample() {
        var curve = ProgressCurve(fraction: 0.1, at: 10)
        curve.retarget(to: 0.4, at: 10)
        let before = curve.pose(at: 10.04)
        curve.retarget(to: 0.62, at: 10.04)
        let after = curve.pose(at: 10.04)
        XCTAssertEqual(after.fraction, before.fraction, accuracy: 1e-12)
        XCTAssertEqual(after.velocity, before.velocity, accuracy: 1e-12)
        curve.retarget(to: 0.51, at: 10.05)
        var last = after.fraction
        for step in 1...180 {
            let pose = curve.pose(at: 10.04 + Double(step) / 120)
            XCTAssertGreaterThanOrEqual(pose.fraction + 1e-12, last)
            XCTAssertLessThanOrEqual(pose.fraction, 0.62)
            last = pose.fraction
        }
        XCTAssertEqual(last, 0.62)
    }

    func testCurveToleratesBurstsAndDoesNotRestartOnRepeatedTargets() {
        var curve = ProgressCurve(fraction: 0, at: 0)
        for sample in 1...100 {
            let time = Double(sample) / 600
            let goal = Double(sample) / 100
            let before = curve.pose(at: time).fraction
            curve.retarget(to: goal, at: time)
            XCTAssertEqual(curve.pose(at: time).fraction, before, accuracy: 1e-12)
            XCTAssertLessThanOrEqual(curve.pose(at: time + 0.001).fraction, goal)
        }
        let deadline = curve.deadline
        curve.retarget(to: 1, at: 0.5)
        XCTAssertEqual(deadline, curve.deadline)
        XCTAssertEqual(curve.pose(at: 2).fraction, 1)
    }
}

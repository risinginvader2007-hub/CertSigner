import XCTest
#if canImport(PrismMotionCore)
@testable import PrismMotionCore
#else
@testable import CertSigner
#endif

final class InteractionTests: XCTestCase {
    private let active = MotionContext(isVisible: true, isSceneActive: true, reduceMotion: false)

    func testCancelledGestureRestoresCommitAndIgnoresLateRelease() {
        var state = SelectionInteraction(committed: "Home")
        state.begin(at: "Home")
        state.move(to: "Settings")
        XCTAssertEqual(state.displayed, "Settings")
        XCTAssertEqual(state.committed, "Home")
        state.cancel()
        XCTAssertFalse(state.finish(at: "Settings"))
        XCTAssertEqual(state.displayed, "Home")
        XCTAssertFalse(state.isDragging)
    }

    func testReversedDragCommitsItsFinalDetent() {
        var state = SelectionInteraction(committed: 0)
        state.begin(at: 0)
        state.move(to: 3)
        state.move(to: 1)
        XCTAssertTrue(state.finish(at: 1))
        XCTAssertEqual(state.committed, 1)
        XCTAssertNil(state.preview)
        XCTAssertFalse(state.finish(at: 2))
    }

    func testExternalSelectionInvalidatesTransientDrag() {
        var state = SelectionInteraction(committed: 0)
        state.begin(at: 1)
        state.synchronize(to: 2)
        XCTAssertFalse(state.finish(at: 1))
        XCTAssertEqual(state.displayed, 2)
    }

    func testRapidActivationsOnOneRequestSubmitOnceAndIgnoreStaleTap() {
        var gate = SubmissionGate(request: "original")
        let results = (0..<20).map { _ in gate.submit(request: "original", isEnabled: true) }
        XCTAssertEqual(results.filter { $0 }.count, 1)
        gate.startRequest("original")
        XCTAssertFalse(gate.submit(request: "original", isEnabled: true))
        gate.startRequest("retry")
        XCTAssertFalse(gate.submit(request: "original", isEnabled: true))
        XCTAssertTrue(gate.submit(request: "retry", isEnabled: true))
    }

    func testDisabledActionCannotAcquireSubmissionGate() {
        var gate = SubmissionGate(request: 5)
        XCTAssertFalse(gate.submit(request: 5, isEnabled: false))
        XCTAssertFalse(gate.hasSubmitted)
        XCTAssertTrue(gate.submit(request: 5, isEnabled: true))
    }

    func testCancelledAndDisabledPressesClearPose() {
        XCTAssertTrue(PressPose(isPressed: true, isEnabled: true, isLoading: false, context: active).allowsCompression)
        XCTAssertFalse(PressPose(isPressed: false, isEnabled: true, isLoading: false, context: active).isEngaged)
        XCTAssertFalse(PressPose(isPressed: true, isEnabled: false, isLoading: false, context: active).isEngaged)
        XCTAssertFalse(PressPose(isPressed: true, isEnabled: true, isLoading: true, context: active).isEngaged)
    }

    func testReducedMotionKeepsPressFeedbackWithoutCompression() {
        var reduced = active
        reduced.reduceMotion = true
        let pose = PressPose(isPressed: true, isEnabled: true, isLoading: false, context: reduced)
        XCTAssertTrue(pose.isEngaged)
        XCTAssertFalse(pose.allowsCompression)
    }
}

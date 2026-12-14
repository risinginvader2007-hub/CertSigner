import XCTest
@testable import CertSigner

/// Synthetic monotonic times and service events. No display link, network or sleeps.
final class PrismFlowMotionTests: XCTestCase {
    func testInstallWaitAndByteCountsCannotCommit() {
        var session = InstallMotionSession()
        let id = session.attempt
        XCTAssertNil(session.receive(.waitingForPrompt, for: id, at: 0))
        XCTAssertNil(session.receive(.stalled(.noManifest), for: id, at: 15))
        XCTAssertEqual(session.curve.target, 0)
        XCTAssertNil(session.receive(.manifestSent, for: id, at: 16))
        XCTAssertNil(session.receive(.stalled(.noPayload), for: id, at: 46))
        XCTAssertNil(session.receive(.downloading(0.6), for: id, at: 47))
        let pose = session.curve.pose(at: 47.1)
        XCTAssertNil(session.receive(.downloading(0.1), for: id, at: 47.1))
        XCTAssertNil(session.receive(.downloading(.nan), for: id, at: 47.1))
        XCTAssertEqual(session.curve.target, 0.6)
        XCTAssertNil(session.receive(.downloading(1), for: id, at: 47.1))
        XCTAssertEqual(session.curve.pose(at: 47.1).fraction, pose.fraction, accuracy: 0.000001)
        XCTAssertLessThan(session.curve.target, 1)
        XCTAssertNil(session.outcome)
        XCTAssertEqual(session.receive(.installing, for: id, at: 48), .success)
        XCTAssertNil(session.receive(.installed, for: id, at: 49))
        XCTAssertNil(session.receive(.failed("late"), for: id, at: 50))
        XCTAssertEqual(session.curve.target, 1)
    }

    func testFailedInstallAndRetryHaveSeparateFeedbackOwnership() {
        var session = InstallMotionSession()
        let first = session.attempt
        XCTAssertNil(session.receive(.downloading(0.7), for: first, at: 1))
        XCTAssertEqual(session.receive(.failed("timeout"), for: first, at: 2), .failure)
        XCTAssertNil(session.receive(.failed("again"), for: first, at: 3))
        session = InstallMotionSession()
        let retry = session.attempt
        XCTAssertNotEqual(first, retry)
        XCTAssertNil(session.receive(.installing, for: first, at: 4))
        XCTAssertEqual(session.curve.target, 0)
        XCTAssertEqual(session.receive(.installing, for: retry, at: 5), .success)
    }

    func testDownloadRetryRejectsOldAndPostImportSamples() {
        var download = RepoDownload(expected: nil)
        let first = download.attempt
        download.receive(10, expected: nil, for: first, at: 0)
        XCTAssertNil(download.progress)
        download.receive(40, expected: 100, for: first, at: 1)
        XCTAssertEqual(download.curve.target, 0.4)
        download.receive(30, expected: 100, for: first, at: 2)
        XCTAssertEqual(download.received, 40)
        download = RepoDownload(expected: 100)
        let retry = download.attempt
        download.receive(100, expected: 100, for: first, at: 3)
        XCTAssertEqual(download.curve.target, 0)
        download.receive(60, expected: 100, for: retry, at: 4)
        download.importing = true
        download.receive(100, expected: 100, for: retry, at: 5)
        XCTAssertEqual(download.curve.target, 0.6)
    }

    func testCorrectedDownloadLengthCannotOverstateProgress() {
        var download = RepoDownload(expected: 50)
        let id = download.attempt
        download.receive(40, expected: nil, for: id, at: 0)
        download.receive(42, expected: 100, for: id, at: 1)
        XCTAssertEqual(download.curve.target, 0.42)
        download.receive(100, expected: 100, for: id, at: 2)
        XCTAssertLessThan(download.curve.target, 1)
    }

    func testUpdateUsesOnlyMeasuredSamplesAndRejectsRegressiveSteps() {
        var progress = UpdateStageProgress()
        progress.receive(.step(.patching), at: 0)
        progress.receive(.progress(0.4), at: 1)
        progress.receive(.step(.signing), at: 2)
        progress.receive(.progress(0.84), at: 3)
        XCTAssertTrue(progress.indeterminate)
        XCTAssertEqual(progress.curve.target, 0.4)
        progress.receive(.step(.packaging), at: 4)
        progress.receive(.progress(0.85), at: 5)
        progress.receive(.step(.signing), at: 6)
        progress.receive(.progress(.infinity), at: 7)
        progress.receive(.progress(0.6), at: 8)
        XCTAssertFalse(progress.indeterminate)
        XCTAssertEqual(progress.curve.target, 0.85)
        progress.receive(.progress(1), at: 9)
        XCTAssertEqual(progress.curve.target, 0.99)
        XCTAssertEqual(UpdateStageProgress().curve.target, 0)
    }

    func testReorderDropsStaleOffsetsAndNeverCompetesWithRemoval() {
        let order = [UUID(), UUID(), UUID()]
        func accepted(_ current: [UUID], from: Int = 0, to: Int = 3, deleting: Bool = false) -> Bool {
            RepositoryStore.canMove(from: IndexSet(integer: from), to: to, snapshot: order,
                                    current: current, deleting: deleting)
        }
        XCTAssertTrue(accepted(order))
        XCTAssertFalse(accepted(order, deleting: true))
        XCTAssertFalse(accepted([order[1], order[0], order[2]]))
        XCTAssertFalse(accepted(Array(order.dropFirst()), to: 2))
        XCTAssertFalse(accepted(order, from: 3))
        XCTAssertFalse(accepted(order, to: 4))
    }

    func testScrubCoordinatesMirrorVelocityAndClampEdges() throws {
        let left = try XCTUnwrap(ScrubSample(x: 48, width: 400, spacing: 4, count: 4, velocity: 200, rtl: false))
        let right = try XCTUnwrap(ScrubSample(x: 348, width: 400, spacing: 4, count: 4, velocity: -200, rtl: true))
        XCTAssertEqual(left.index, 0)
        XCTAssertEqual(left.slot, right.slot)
        XCTAssertEqual(left.velocity, 2)
        XCTAssertEqual(left.velocity, right.velocity)
        XCTAssertEqual(ScrubSample(x: 500, width: 400, spacing: 4, count: 4, velocity: 0, rtl: false)?.index, 3)
        XCTAssertNil(ScrubSample(x: 0, width: 0, spacing: 4, count: 4, velocity: 0, rtl: false))
        XCTAssertNil(ScrubSample(x: .nan, width: 400, spacing: 4, count: 4, velocity: 0, rtl: false))
        XCTAssertEqual(ScrubIntent.classify(CGSize(width: 15, height: 10)), .vertical)
    }
}

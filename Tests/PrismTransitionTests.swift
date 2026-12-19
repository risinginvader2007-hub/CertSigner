import SwiftUI
import XCTest
@testable import CertSigner

/// Regression: on the iPhone a certificate was gone for about 0.15 s on its way to its page and back,
/// because the system fades one screen out before the next one in. Now there is one certificate, and it
/// opens where it lies. These tests hold the rules of that; the taps are in `CertSignerUITests`.
@MainActor
final class PrismTransitionTests: XCTestCase {
    private func eventually(_ what: String, _ condition: () -> Bool) async throws {
        for _ in 0..<60 {
            if condition() { return }
            try await Task.sleep(for: .milliseconds(50))
        }
        XCTFail(what)
    }

    func testThePageComesInOnlyOnceItIsThere() async throws {
        let stage = CertificateStage(), id = UUID()
        stage.open(id)
        XCTAssertEqual(stage.shown, id)
        XCTAssertEqual(stage.progress, 0, "nothing leaves before the page is laid out")
        stage.arrived()
        XCTAssertEqual(stage.progress, 1)
        stage.close()
        XCTAssertFalse(stage.isOpen)
        XCTAssertEqual(stage.progress, 0)
        try await eventually("the page is let go once it has left") { stage.shown == nil }
    }

    func testOneCertificateAtATimeHoweverOftenItIsTapped() async throws {
        let stage = CertificateStage(), first = UUID()
        stage.open(first)
        stage.open(first)
        stage.open(UUID())
        XCTAssertEqual(stage.shown, first)
        stage.arrived()
        XCTAssertEqual(stage.progress, 1)
        // Closed and opened again at once: the overtaken close doesn't take the page away later.
        stage.close()
        stage.open(first)
        stage.arrived()
        XCTAssertEqual(stage.progress, 1)
        try await Task.sleep(for: .milliseconds(900))
        XCTAssertEqual(stage.shown, first)
        XCTAssertTrue(stage.isOpen)
    }

    func testTheWayBackFollowsTheFingerAndWhereItWasHeading() {
        let stage = CertificateStage()
        stage.pull(0.5)
        XCTAssertEqual(stage.progress, 0, "nothing is open, nothing is pulled")
        stage.open(UUID())
        stage.arrived()
        stage.pull(0.3)
        XCTAssertEqual(stage.progress, 0.7, accuracy: 0.001)
        stage.release(0.3, velocity: 0)
        XCTAssertTrue(stage.isOpen, "a short pull springs back")
        XCTAssertEqual(stage.progress, 1)
        stage.pull(0.3)
        stage.release(0.3, velocity: 2)
        XCTAssertFalse(stage.isOpen, "a flick closes it")
    }

    /// The screen's content and the page's share one place, so they must never both be readable.
    func testWhatLeavesAndWhatArrivesNeverLieOnEachOther() {
        for step in 0...100 {
            let p = CGFloat(step) / 100
            let screen = StageFade.opacity(.screen, at: p), page = StageFade.opacity(.page, at: p)
            XCTAssertLessThan(min(screen, page), 0.1, "at \(p)")
        }
        XCTAssertEqual(StageFade.opacity(.screen, at: 0), 1)
        XCTAssertEqual(StageFade.opacity(.page, at: 0), 0)
        XCTAssertEqual(StageFade.opacity(.screen, at: 1), 0)
        XCTAssertEqual(StageFade.opacity(.page, at: 1), 1)
    }

    // MARK: The stack

    func testTheStackDrawsACardOutAndLaysItOnTop() {
        let ids = (0..<4).map { _ in UUID() }
        var order = CertificateStackOrder(ids, active: ids[3])
        XCTAssertEqual(order.front, ids[3])
        order.lift(ids[1])
        XCTAssertEqual(order.front, ids[3], "on its way it isn't on top yet")
        XCTAssertFalse(order.isSettled)
        XCTAssertEqual(order.lifted, ids[1])
        XCTAssertEqual(order.ids, ids, "the others keep their places until they close up")
        order.closeUp()
        XCTAssertEqual(order.ids, [ids[0], ids[2], ids[3], ids[1]], "the gap closes under it")
        XCTAssertFalse(order.isSettled, "it is still held above them")
        order.land()
        XCTAssertEqual(order.ids, [ids[0], ids[2], ids[3], ids[1]], "the one before is right behind it")
        XCTAssertTrue(order.isSettled)
    }

    func testTheStackKeepsEveryCertificateThroughRapidChanges() {
        let ids = (0..<5).map { _ in UUID() }
        var order = CertificateStackOrder(ids, active: ids[0])
        for id in [ids[2], ids[4], ids[2], ids[1]] { order.lift(id) } // each overtakes the last
        order.land()
        XCTAssertEqual(order.front, ids[1])
        XCTAssertEqual(Set(order.ids), Set(ids))
        XCTAssertEqual(order.ids.count, ids.count)
        // Removed while in front, and one added.
        let new = UUID()
        order.sync([ids[0], ids[2], ids[3], ids[4], new], active: ids[2])
        XCTAssertEqual(order.front, ids[2])
        XCTAssertEqual(order.ids.first, new, "a new one starts at the back")
        XCTAssertFalse(order.ids.contains(ids[1]))
        order.lift(UUID())
        XCTAssertTrue(order.isSettled, "one that isn't there can't be drawn out")
    }
}

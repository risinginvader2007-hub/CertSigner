import XCTest
import UIKit
@testable import CertSigner

/// How a pan that starts on a sliding segmented control is read: only a predominantly horizontal
/// pan may begin (and scrub); vertical, short-vertical, mostly-vertical diagonal and motionless
/// pans are declined before they begin, so the form scrolls on the same swipe.
final class SlidingSegmentedControlTests: XCTestCase {
    func testVerticalSwipesAreDeclined() {
        XCTAssertEqual(ScrubIntent.classify(CGSize(width: 0, height: -12)), .vertical, "upward")
        XCTAssertEqual(ScrubIntent.classify(CGSize(width: 0, height: 12)), .vertical, "downward")
        XCTAssertEqual(ScrubIntent.classify(CGSize(width: 2, height: 10)), .vertical, "short swipe")
        XCTAssertEqual(ScrubIntent.classify(CGSize(width: 8, height: 11)), .vertical, "mostly vertical diagonal")
        XCTAssertEqual(ScrubIntent.classify(CGSize(width: 12, height: 10)), .vertical,
                       "a near-45° diagonal scrolls: horizontal must clearly win")
        XCTAssertEqual(ScrubIntent.classify(.zero), .vertical, "no movement never scrubs")
    }

    func testHorizontalDragsScrub() {
        XCTAssertEqual(ScrubIntent.classify(CGSize(width: 12, height: 0)), .horizontal)
        XCTAssertEqual(ScrubIntent.classify(CGSize(width: -12, height: 2)), .horizontal, "leftward")
        XCTAssertEqual(ScrubIntent.classify(CGSize(width: 16, height: 10)), .horizontal, "mostly horizontal")
    }

    /// The real UIKit recognizers on the layer: the pan is gated by the delegate, and the form's
    /// scroll-view pan is made to wait for it (so a declined vertical pan hands over at once).
    @MainActor
    func testGestureLayerRecognizers() throws {
        let layer = SegmentGestureLayer(onTap: { _ in }, onScrub: { _, _ in })
        let coordinator = layer.makeCoordinator()
        let pan = UIPanGestureRecognizer()
        let scrollView = UIScrollView()
        XCTAssertTrue(coordinator.gestureRecognizer(pan, shouldBeRequiredToFailBy: scrollView.panGestureRecognizer),
                      "the form's pan waits for the control's pan to begin or decline")
        XCTAssertFalse(coordinator.gestureRecognizer(UITapGestureRecognizer(), shouldBeRequiredToFailBy: scrollView.panGestureRecognizer),
                       "taps never hold the form back")
        XCTAssertFalse(coordinator.gestureRecognizerShouldBegin(pan), "a pan that hasn't moved doesn't begin")
        XCTAssertTrue(coordinator.gestureRecognizerShouldBegin(UITapGestureRecognizer()))
    }
}

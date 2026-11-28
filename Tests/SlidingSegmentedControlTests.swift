import XCTest
@testable import CertSigner

/// How a drag that starts on a sliding segmented control is read: only a predominantly horizontal
/// first movement scrubs; vertical, short-vertical and mostly-vertical diagonal swipes are left to
/// the form so it scrolls on the same swipe.
final class SlidingSegmentedControlTests: XCTestCase {
    func testVerticalSwipesScroll() {
        XCTAssertEqual(ScrubIntent.classify(CGSize(width: 0, height: -12)), .vertical, "upward")
        XCTAssertEqual(ScrubIntent.classify(CGSize(width: 0, height: 12)), .vertical, "downward")
        XCTAssertEqual(ScrubIntent.classify(CGSize(width: 2, height: 10)), .vertical, "short swipe just past the minimum")
        XCTAssertEqual(ScrubIntent.classify(CGSize(width: 8, height: 11)), .vertical, "mostly vertical diagonal")
        XCTAssertEqual(ScrubIntent.classify(CGSize(width: 12, height: 10)), .vertical,
                       "a near-45° diagonal scrolls: horizontal must clearly win")
    }

    func testHorizontalDragsScrub() {
        XCTAssertEqual(ScrubIntent.classify(CGSize(width: 12, height: 0)), .horizontal)
        XCTAssertEqual(ScrubIntent.classify(CGSize(width: -12, height: 2)), .horizontal, "leftward")
        XCTAssertEqual(ScrubIntent.classify(CGSize(width: 16, height: 10)), .horizontal, "mostly horizontal")
    }

    func testTapsAreNotDrags() {
        // The drag only starts after this much movement, so a tap (or a finger wobble) never scrubs.
        XCTAssertGreaterThanOrEqual(ScrubIntent.minimumDistance, 10)
    }
}

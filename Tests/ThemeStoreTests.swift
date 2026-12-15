import Combine
import XCTest
@testable import CertSigner

/// One accent change is one publish. SwiftUI interpolates the colours while it draws, so nothing in
/// the tree is rebuilt per frame.
@MainActor
final class ThemeStoreTests: XCTestCase {
    func testAnAccentChangePublishesOnceAndTheLatestWins() {
        let store = ThemeStore(accent: Accent(.purple))
        var publishes = 0
        let token = store.objectWillChange.sink { publishes += 1 }
        store.apply(Accent(.orange))
        XCTAssertEqual(store.accent.id, "orange")
        XCTAssertEqual(publishes, 1)
        store.apply(Accent(.orange))
        XCTAssertEqual(publishes, 1, "the same accent again does nothing")
        store.apply(Accent(.green))
        RunLoop.main.run(until: Date().addingTimeInterval(0.6))
        token.cancel()
        XCTAssertEqual(store.accent.id, "green")
        XCTAssertEqual(publishes, 2, "nothing is published while the colours move")
    }
}

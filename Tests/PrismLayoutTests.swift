import SwiftUI
import UIKit
import XCTest
@testable import CertSigner

/// Regression: opening Certificates froze the app. The card grew to any height it was offered, the deck
/// offered it the height it had just measured plus the cards behind, and layout never ended. (Seen on CI
/// run 49564885371, which stood on that screen for three hours.)
@MainActor
final class PrismLayoutTests: XCTestCase {
    private let width: CGFloat = 358
    private let heights: [CGFloat] = [60, 226, 900, 5000, .greatestFiniteMagnitude]

    private func height<V: View>(_ view: V, offered: CGFloat) -> CGFloat {
        UIHostingController(rootView: view).sizeThatFits(in: CGSize(width: width, height: offered)).height
    }

    private func face(_ index: Int = 0) -> CertificateFace {
        CertificateFace(name: index.isMultiple(of: 2) ? "Personal Development" : "A Certificate With a Very Long Name Indeed", kind: "Development",
                        material: PrismMaterial.allCases[index % 3], state: .valid, days: 212, remaining: 0.58, expires: Date())
    }

    func testTheWidthAloneDecidesACardsHeight() {
        for offered in heights {
            XCTAssertEqual(height(PrismCertificateCard(face: face()), offered: offered), 226, accuracy: 1, "offered \(offered)")
        }
    }

    func testADeckIsAsTallAsItsCardsWhateverItIsOffered() {
        for count in [1, 2, 3, 12] {
            let deck = CertificateDeck { ForEach(0..<count, id: \.self) { PrismCertificateCard(face: self.face($0)) } }
            for offered in heights {
                XCTAssertEqual(height(deck, offered: offered), 226 + 44 * CGFloat(count - 1), accuracy: 1, "\(count) cards, offered \(offered)")
            }
        }
        XCTAssertEqual(height(CertificateDeck { EmptyView() }, offered: 400), 0, accuracy: 1)
    }

    /// Home's stack shows less of each card, and squares up behind the one that opens.
    func testTheStackOnHomeIsCompactAndClosesUpBehindAnOpenCard() {
        func stack(_ count: Int, open: CGFloat) -> CGFloat {
            height(CertificateDeck(peek: 66, open: open) { ForEach(0..<count, id: \.self) { PrismCertificateCard(face: self.face($0)) } }, offered: 900)
        }
        XCTAssertEqual(stack(3, open: 0), 226 + 132, accuracy: 1)
        XCTAssertEqual(stack(3, open: 0.5), 226 + 66, accuracy: 1)
        XCTAssertEqual(stack(3, open: 1), 226, accuracy: 1)
        XCTAssertEqual(stack(1, open: 0), stack(1, open: 1), accuracy: 1, "a single certificate doesn't move at all")
    }

    func testAnAppsLifeStaysOnItsLine() {
        let signed = Date(timeIntervalSince1970: 0), stops = signed.addingTimeInterval(100)
        func passed(_ now: TimeInterval) -> Double { LifeLine.passed(signed: signed, stops: stops, now: signed.addingTimeInterval(now)) }
        XCTAssertEqual(passed(25), 0.25)
        XCTAssertEqual(passed(-10), 0)
        XCTAssertEqual(passed(400), 1)
        XCTAssertEqual(LifeLine.passed(signed: stops, stops: signed, now: signed), 1, "a date before the signing is over")
        let running = LifeLine.places(signed: signed, stops: stops, now: signed.addingTimeInterval(25))
        XCTAssertEqual([running.end, running.today], [1, 0.25])
        let over = LifeLine.places(signed: signed, stops: stops, now: signed.addingTimeInterval(400))
        XCTAssertEqual([over.end, over.today], [0.25, 1], "a life that is over ends before today")
    }

    /// Regression: the row grew by a line when the sizes came, and everything under it in Settings moved.
    func testMeasuringTheStorageMovesNothing() {
        let entry = StorageEntry(category: .signed, key: "1", name: "Tidepool", date: nil, urls: [], bytes: 27_000_000)
        let report = StorageReport(entries: [.signed: [entry]], calculatedAt: Date())
        for size in [DynamicTypeSize.large, .xxxLarge] {
            XCTAssertEqual(height(StorageRow(report: nil).dynamicTypeSize(size), offered: 900), height(StorageRow(report: report).dynamicTypeSize(size), offered: 900), accuracy: 0.5)
        }
    }

    /// Regression: "Version 5.41.7, 290.6\u{2026}, 39 versions" was cut in the middle of its figures.
    func testWhatASourceSaysAboutAnAppGetsShorterInsteadOfCut() {
        XCTAssertEqual(SourceAppRow.details(lead: nil, version: "5.41.7", size: "290.6 MB", versions: 39),
                       ["5.41.7 \u{00B7} 290.6 MB \u{00B7} 39 versions", "5.41.7 \u{00B7} 290.6 MB", "5.41.7"])
        XCTAssertEqual(SourceAppRow.details(lead: "A small, calm tool", version: "1.0", size: nil, versions: 1), ["A small, calm tool"])
        XCTAssertEqual(SourceAppRow.details(lead: "", version: "1.0", size: "2 MB", versions: 1), ["1.0 \u{00B7} 2 MB", "1.0"])
    }
}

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
                XCTAssertEqual(height(deck, offered: offered), 226 + 98 * CGFloat(count - 1), accuracy: 1, "\(count) cards, offered \(offered)")
            }
        }
        XCTAssertEqual(height(CertificateDeck { EmptyView() }, offered: 400), 0, accuracy: 1)
    }
}

import SwiftUI
import UIKit
import XCTest
@testable import CertSigner

/// Regression: opening a certificate showed it twice, one small and one large, because the page was
/// zoomed out of the card; pushed, the two pages slid past each other with one each. It is one object:
/// the same size in every frame, only ever between its two places.
@MainActor
final class PrismTransitionTests: XCTestCase {
    private final class Navigation: ObservableObject { @Published var path: [Int] = [] }

    /// Two real screens with nothing but the certificate, so every dark row in a frame belongs to it.
    private struct Pages: View {
        @ObservedObject var navigation: Navigation
        let face: CertificateFace
        /// How much lower than on its own page the certificate starts.
        let drop: CGFloat
        @Namespace private var zoom
        private let id = UUID()

        var body: some View {
            NavigationStack(path: $navigation.path) {
                PrismScreen("Home", style: .inline) {
                    PrismLiveCertificate(face: face, active: false)
                        .prismCertificateSource(id, namespace: zoom, isOpen: !navigation.path.isEmpty)
                        .prismEdge()
                        .padding(.top, PrismPageArea.certificateTop + drop)
                }
                .navigationDestination(for: Int.self) { _ in
                    PrismScreen("Certificate", style: .inline) {
                        PrismLiveCertificate(face: face, active: false).prismEdge().padding(.top, PrismPageArea.certificateTop)
                    }
                    .prismCertificatePage(id, namespace: zoom)
                }
            }
        }
    }

    /// The rows and columns holding the certificate, in points.
    private struct Extent: Equatable { var top: Int, bottom: Int, left: Int, right: Int }

    private func extent(_ window: UIWindow, save name: String) throws -> Extent? {
        let size = window.bounds.size, width = Int(size.width), height = Int(size.height)
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        format.preferredRange = .standard
        let image = UIGraphicsImageRenderer(size: size, format: format).image { _ in
            _ = window.drawHierarchy(in: window.bounds, afterScreenUpdates: false)
        }
        if let folder = ProcessInfo.processInfo.environment["CS_SCREENSHOTS"], !folder.isEmpty {
            try? image.jpegData(compressionQuality: 0.7)?.write(to: URL(fileURLWithPath: folder).appendingPathComponent("Motion-\(name).jpg"))
        }
        var grey = [UInt8](repeating: 255, count: width * height)
        let drawing = try XCTUnwrap(image.cgImage)
        try grey.withUnsafeMutableBytes { buffer in
            let context = try XCTUnwrap(CGContext(data: buffer.baseAddress, width: width, height: height, bitsPerComponent: 8, bytesPerRow: width,
                                                  space: CGColorSpaceCreateDeviceGray(), bitmapInfo: CGImageAlphaInfo.none.rawValue))
            context.draw(drawing, in: CGRect(x: 0, y: 0, width: width, height: height))
        }
        // Below the bars, where only the certificate is.
        let rows = 112..<(height - 60)
        func dark(_ x: Int, _ y: Int) -> Bool { grey[y * width + x] < 110 }
        let lines = rows.filter { y in (0..<width).reduce(0) { $0 + (dark($1, y) ? 1 : 0) } > width / 5 }
        guard let top = lines.first, let bottom = lines.last else { return nil }
        let columns = (0..<width).filter { x in (top...bottom).reduce(0) { $0 + (dark(x, $1) ? 1 : 0) } > (bottom - top) / 5 }
        return Extent(top: top, bottom: bottom, left: columns.first ?? 0, right: columns.last ?? 0)
    }

    func testTheCertificateIsOneObjectWhileItsPageOpensAndCloses() async throws {
        // As on Home, and scrolled or further down the deck.
        for drop in [12, 180] as [CGFloat] {
            let scene = try XCTUnwrap(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first)
            let navigation = Navigation()
            let face = CertificateFace(name: "Personal Development", kind: "Development", material: .obsidian, state: .valid, days: 212, remaining: 0.58, expires: Date())
            let window = UIWindow(windowScene: scene)
            window.windowLevel = .alert + 1
            window.overrideUserInterfaceStyle = .light
            window.rootViewController = UIHostingController(rootView: Pages(navigation: navigation, face: face, drop: drop))
            window.isHidden = false
            defer { window.isHidden = true }
            try await Task.sleep(for: .milliseconds(900))
            let name = "\(Int(drop))"
            let rest = try XCTUnwrap(try extent(window, save: "\(name)-rest"), "the certificate is on screen")
            let height = rest.bottom - rest.top
            XCTAssertGreaterThan(height, 120)
            let places = (rest.top - Int(drop) - 6)...(rest.top + 6)

            for (step, path) in [("open", [1]), ("close", [])] {
                navigation.path = path
                let end = ContinuousClock.now + .milliseconds(1100)
                var frame = 0
                while ContinuousClock.now < end {
                    try await Task.sleep(for: .milliseconds(16))
                    let now = try extent(window, save: "\(name)-\(step)-\(String(format: "%02d", frame))")
                    let at = "\(name) pt, \(step), frame \(frame): \(String(describing: now))"
                    frame += 1
                    guard let now else { XCTFail("the certificate disappeared, \(at)"); continue }
                    XCTAssertEqual(now.bottom - now.top, height, accuracy: 8, "a second certificate or another size, \(at)")
                    XCTAssertEqual(now.left, rest.left, accuracy: 6, "it moved sideways, \(at)")
                    XCTAssertEqual(now.right, rest.right, accuracy: 6, "it moved sideways, \(at)")
                    XCTAssertTrue(places.contains(now.top), "it left its way, \(at)")
                }
                let settled = try XCTUnwrap(try extent(window, save: "\(name)-\(step)-end"))
                XCTAssertEqual(settled.top, step == "open" ? rest.top - Int(drop) : rest.top, accuracy: 1, "\(step): ends in its place")
            }
        }
    }
}

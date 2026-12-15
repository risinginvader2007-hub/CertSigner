import SwiftUI
import UIKit
import XCTest
@testable import CertSigner

/// Regression: opening a certificate showed it twice, one small and one large, because the page was
/// zoomed out of the card. Now the page comes out of a source of its own size that holds the certificate
/// where the page has it, so the system has nothing to scale. These tests hold that geometry, and where
/// the certificate stands before and after. The frames in between belong to the system and can't be
/// photographed here (a photograph holds the transition up); they were judged on a screen recording.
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
                        .prismCertificateSource(id, namespace: zoom)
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

    func testTheSourceIsThePageWithTheCertificateInItsPlace() {
        var page = PrismPageArea()
        page.top = 116
        page.size = CGSize(width: 440, height: 956)
        let certificate = CGSize(width: 408, height: 257)
        let room = page.room(around: certificate)
        XCTAssertEqual(room.leading + certificate.width + room.trailing, page.size.width, "as wide as the page: nothing is scaled")
        XCTAssertEqual(room.top + certificate.height + room.bottom, page.size.height, "as tall as the page: nothing is scaled")
        XCTAssertEqual(room.top, 116 + PrismPageArea.certificateTop, "the certificate is where its page has it")
        XCTAssertEqual(room.leading, room.trailing)
        // Before the first measurement, and for a certificate taller than the page at large text sizes.
        XCTAssertGreaterThanOrEqual(PrismPageArea().room(around: certificate).leading, 0)
        XCTAssertEqual(page.room(around: CGSize(width: 408, height: 1200)).bottom, 0)
    }

    /// The certificate once it stands still in the place `top`, or the last thing seen.
    private func settled(_ window: UIWindow, at top: Int, save name: String) async throws -> Extent? {
        var seen: Extent?
        for _ in 0..<20 {
            try await Task.sleep(for: .milliseconds(500))
            seen = try extent(window, save: name)
            if let seen, abs(seen.top - top) <= 1 { break }
        }
        return seen
    }

    func testTheCertificateOpensAndClosesInItsPlaceAtOneSize() async throws {
        // As on Home, and scrolled or further down the deck.
        for drop in [12, 180] {
            let scene = try XCTUnwrap(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first)
            let navigation = Navigation()
            let face = CertificateFace(name: "Personal Development", kind: "Development", material: .obsidian, state: .valid, days: 212, remaining: 0.58, expires: Date())
            let window = UIWindow(windowScene: scene)
            window.windowLevel = .alert + 1
            window.overrideUserInterfaceStyle = .light
            window.rootViewController = UIHostingController(rootView: Pages(navigation: navigation, face: face, drop: CGFloat(drop)))
            window.isHidden = false
            defer { window.isHidden = true }
            try await Task.sleep(for: .milliseconds(1200))
            let rest = try XCTUnwrap(try extent(window, save: "\(drop)-rest"), "the certificate is on screen")
            XCTAssertGreaterThan(rest.bottom - rest.top, 120)

            func check(_ step: String, top: Int) async throws {
                let seen = try await settled(window, at: top, save: "\(drop)-\(step)")
                let now = try XCTUnwrap(seen, "\(drop) pt, \(step): the certificate is on screen")
                let expected = Extent(top: top, bottom: top + rest.bottom - rest.top, left: rest.left, right: rest.right)
                for (found, should, side) in [(now.top, expected.top, "top"), (now.bottom, expected.bottom, "bottom"), (now.left, expected.left, "left"), (now.right, expected.right, "right")] {
                    XCTAssertEqual(found, should, accuracy: 1, "\(drop) pt, \(step), \(side)")
                }
            }
            navigation.path = [1]
            try await check("open", top: rest.top - drop)
            navigation.path = []
            try await check("close", top: rest.top)
            // Closed while it is still opening: it ends on the first screen, whole.
            navigation.path = [1]
            try await Task.sleep(for: .milliseconds(120))
            navigation.path = []
            try await check("interrupted", top: rest.top)
        }
    }
}

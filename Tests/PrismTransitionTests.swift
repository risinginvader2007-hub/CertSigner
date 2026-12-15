import SwiftUI
import UIKit
import XCTest
@testable import CertSigner

/// Regression: opening a certificate showed it twice, one small and one large, because the page was
/// zoomed out of the card. The certificate now keeps its size in every frame, opening and closing;
/// where the page cross-fades (iOS 27) it doesn't move at all.
@MainActor
final class PrismTransitionTests: XCTestCase {
    private final class Navigation: ObservableObject { @Published var path: [Int] = [] }

    /// The certificate alone on a light page, so every dark row in a frame belongs to it.
    private struct Pages: View {
        @ObservedObject var navigation: Navigation
        let face: CertificateFace

        var body: some View {
            NavigationStack(path: $navigation.path) {
                page.navigationDestination(for: Int.self) { _ in page.prismCertificatePage() }
            }
        }

        private var page: some View {
            PrismLiveCertificate(face: face, active: false)
                .padding(.horizontal, 22)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .background(Color.white.ignoresSafeArea())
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
        let rows = 130..<(height - 60)
        func dark(_ x: Int, _ y: Int) -> Bool { grey[y * width + x] < 110 }
        let lines = rows.filter { y in (0..<width).reduce(0) { $0 + (dark($1, y) ? 1 : 0) } > width / 5 }
        guard let top = lines.first, let bottom = lines.last else { return nil }
        let columns = (0..<width).filter { x in (top...bottom).reduce(0) { $0 + (dark(x, $1) ? 1 : 0) } > (bottom - top) / 5 }
        return Extent(top: top, bottom: bottom, left: columns.first ?? 0, right: columns.last ?? 0)
    }

    func testTheCertificateKeepsItsSizeWhileItsPageOpensAndCloses() async throws {
        let scene = try XCTUnwrap(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first)
        let navigation = Navigation()
        let face = CertificateFace(name: "Personal Development", kind: "Development", material: .obsidian, state: .valid, days: 212, remaining: 0.58, expires: Date())
        let window = UIWindow(windowScene: scene)
        window.windowLevel = .alert + 1
        window.overrideUserInterfaceStyle = .light
        window.rootViewController = UIHostingController(rootView: Pages(navigation: navigation, face: face))
        window.isHidden = false
        defer { window.isHidden = true }
        try await Task.sleep(for: .milliseconds(900))
        let rest = try XCTUnwrap(try extent(window, save: "rest"), "the certificate is on screen")
        XCTAssertGreaterThan(rest.bottom - rest.top, 120)

        for (step, path) in [("open", [1]), ("close", [])] {
            navigation.path = path
            let end = ContinuousClock.now + .milliseconds(900)
            var frame = 0
            while ContinuousClock.now < end {
                try await Task.sleep(for: .milliseconds(16))
                let now = try extent(window, save: "\(step)-\(String(format: "%02d", frame))")
                frame += 1
                guard let now else { XCTFail("\(step), frame \(frame): the certificate disappeared"); continue }
                XCTAssertEqual(now.top, rest.top, accuracy: 6, "\(step), frame \(frame): the certificate changed size or place")
                XCTAssertEqual(now.bottom, rest.bottom, accuracy: 6, "\(step), frame \(frame): the certificate changed size or place")
                #if compiler(>=6.4)
                if #available(iOS 27, *) {
                    XCTAssertEqual(now.left, rest.left, accuracy: 6, "\(step), frame \(frame): a second certificate beside the first")
                    XCTAssertEqual(now.right, rest.right, accuracy: 6, "\(step), frame \(frame): a second certificate beside the first")
                }
                #endif
            }
            XCTAssertEqual(try extent(window, save: "\(step)-end"), rest, "\(step): ends as it stood")
        }
    }
}

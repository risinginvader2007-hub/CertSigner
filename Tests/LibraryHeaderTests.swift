import SwiftUI
import XCTest
@testable import CertSigner

@MainActor
final class LibraryHeaderTests: XCTestCase {
    private final class Shelf: ObservableObject {
        @Published var timeline: LibraryTimeline
        init(_ timeline: LibraryTimeline) { self.timeline = timeline }
    }

    private struct Page: View {
        @ObservedObject var shelf: Shelf
        var body: some View {
            LibraryTimelineTile(timeline: shelf.timeline, icons: [:], filter: .constant(.all), counts: [:]) { _ in }
                .padding(.horizontal, 24).padding(.top, 24)
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
                .background(PrismGround())
                .contentTransition(.identity)
        }
    }

    private func app(_ name: String, days: Int, now: Date) -> SignedApp {
        SignedApp(id: UUID(), name: name, bundleID: "org.example.\(days)", version: "1", signedAt: now, certificateID: UUID(), certificateName: "Test",
                  expiresAt: now.addingTimeInterval(Double(days) * 86_400), fileName: "a.ipa", iconFileName: nil, size: 1, sourceAppID: nil)
    }

    /// Regression: when the next date had two apps instead of one, the second line of their names lay over the date for a
    /// third of a second, and the number of days ran past the card. The words change at once, so their room does too.
    func testTheHeadersWordsNeverLieOverEachOther() async throws {
        let now = Date(), size = CGSize(width: 390, height: 420)
        let one = app("Tidepool", days: 6, now: now)
        let two = [app("Northstar Navigator", days: 112, now: now), app("Harbor Photo Editor", days: 112, now: now)]
        let shelf = Shelf(LibraryTimeline([one] + two, now: now))
        let scene = try XCTUnwrap(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first)
        let window = UIWindow(windowScene: scene)
        window.frame = CGRect(origin: .zero, size: size)
        window.windowLevel = .alert + 1
        window.overrideUserInterfaceStyle = .light
        let host = UIHostingController(rootView: Page(shelf: shelf).ignoresSafeArea())
        host.safeAreaRegions = []
        window.rootViewController = host
        window.isHidden = false
        defer { window.isHidden = true }
        try await Task.sleep(for: .milliseconds(800))
        let before = try picture(window)
        withAnimation(.linear(duration: 1.2)) { shelf.timeline = LibraryTimeline(two, now: now) }
        try await Task.sleep(for: .milliseconds(500))
        let during = try picture(window)
        try await Task.sleep(for: .milliseconds(1800))
        let after = try picture(window)
        // The words' side of the header, and the page beside the card, where nothing may ever be.
        for (name, area) in [("words", CGRect(x: 40, y: 40, width: 190, height: 96)), ("beside the card", CGRect(x: 369, y: 40, width: 21, height: 96))] {
            func far(_ a: [UInt8], _ b: [UInt8]) -> Int {
                var count = 0
                for y in Int(area.minY)..<Int(area.maxY) {
                    for x in Int(area.minX)..<Int(area.maxX) where abs(Int(a[y * 390 + x]) - Int(b[y * 390 + x])) > 40 { count += 1 }
                }
                return count
            }
            print("HEADER \(name): \(far(before, after)) points change, \(far(during, after)) are elsewhere on the way")
            XCTAssertLessThan(far(during, after), 25, name)
            if name == "words" { XCTAssertGreaterThan(far(before, after), 200, "the words did change, or this proves nothing") }
        }
    }

    /// One gray value a point.
    private func picture(_ window: UIWindow) throws -> [UInt8] {
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1; format.preferredRange = .standard
        let image = UIGraphicsImageRenderer(size: window.bounds.size, format: format).image { _ in _ = window.drawHierarchy(in: window.bounds, afterScreenUpdates: false) }
        let (w, h) = (Int(window.bounds.width), Int(window.bounds.height))
        var bytes = [UInt8](repeating: 0, count: w * h)
        try bytes.withUnsafeMutableBytes { buffer in
            let context = try XCTUnwrap(CGContext(data: buffer.baseAddress, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w,
                                                  space: CGColorSpaceCreateDeviceGray(), bitmapInfo: CGImageAlphaInfo.none.rawValue))
            context.draw(try XCTUnwrap(image.cgImage), in: CGRect(x: 0, y: 0, width: w, height: h))
        }
        return bytes
    }
}

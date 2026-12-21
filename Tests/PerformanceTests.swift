import QuartzCore
import SwiftUI
import XCTest
@testable import CertSigner

/// Times from the CI Mac's simulator. They only compare within one run and say nothing about an iPhone;
/// the limits are there to catch a tenfold mistake, not to promise a frame rate.
final class PerformanceTests: XCTestCase {
    @MainActor
    func testATimelineOfFiveHundredAppsIsLaidOutQuickly() {
        let now = Date()
        let apps = (0..<500).map { index in
            SignedApp(id: UUID(), name: "App \(index)", bundleID: "org.example.app\(index)", version: "1", signedAt: now, certificateID: UUID(), certificateName: "Test",
                      expiresAt: now.addingTimeInterval(Double(index) * 86_400), fileName: "a.ipa", iconFileName: nil, size: 1, sourceAppID: nil)
        }
        var start = CACurrentMediaTime()
        let line = LibraryTimeline(apps, now: now)
        let made = CACurrentMediaTime() - start
        start = CACurrentMediaTime()
        let stops = line.stops(width: 358, filter: .all)
        for x in 0..<358 { _ = LibraryTimeline.pick(stops, at: CGFloat(x)) }
        print(String(format: "PERF timeline of 500 apps: %.1f ms, a finger across it: %.2f ms", made * 1000, (CACurrentMediaTime() - start) * 1000))
        XCTAssertLessThan(made, 2)
    }

    func testTheNewestAppsOfALargeSourceAreFoundQuickly() {
        let now = Date()
        let apps = (0..<6000).map { index in
            RepoApp(name: "App \(index)", bundleID: "org.example.app\(index)", developer: nil, subtitle: nil, appDescription: nil, iconURL: nil,
                    category: nil, screenshotURLs: [], versions: [RepoVersion(version: "1", date: now.addingTimeInterval(-Double(index) * 60))])
        }
        let repo = Repository(id: UUID(), url: URL(string: "https://example.org/s.json")!, name: "Large", apps: apps, dateAdded: now)
        let start = CACurrentMediaTime()
        XCTAssertEqual(SourceNews.latest([repo], limit: 5, now: now).map(\.app.name), (0..<5).map { "App \($0)" })
        print(String(format: "PERF newest of 6000 apps: %.1f ms", (CACurrentMediaTime() - start) * 1000))
    }

    /// Counts how long the main thread leaves the screen waiting.
    @MainActor
    private final class Ticks: NSObject {
        private var link: CADisplayLink?, last: CFTimeInterval?
        private(set) var longest = 0.0

        func start() {
            link = CADisplayLink(target: self, selector: #selector(tick))
            link?.add(to: .main, forMode: .common)
        }

        func stop() { link?.invalidate() }

        @objc private func tick() {
            let now = CACurrentMediaTime()
            if let last { longest = max(longest, now - last) }
            last = now
        }
    }

    /// Light to dark on a full page, the way it is and the way it was until build 125 (a dissolve of the whole window
    /// with a forced layout inside it).
    @MainActor
    func testChangingTheLookLeavesTheMainThreadFree() async throws {
        let scene = try XCTUnwrap(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first)
        func measure(_ change: (UIWindow, UIUserInterfaceStyle) -> Void) async throws -> (tap: Double, gap: Double) {
            let window = UIWindow(windowScene: scene)
            window.windowLevel = .alert + 1
            window.overrideUserInterfaceStyle = .light
            window.rootViewController = UIHostingController(rootView: LookPage())
            window.isHidden = false
            defer { window.isHidden = true }
            window.layoutIfNeeded()
            try await Task.sleep(for: .milliseconds(1200))
            var taps: [Double] = [], gaps: [Double] = []
            for style in [UIUserInterfaceStyle.dark, .light, .dark, .light] {
                let ticks = Ticks()
                ticks.start()
                try await Task.sleep(for: .milliseconds(100))
                let start = CACurrentMediaTime()
                change(window, style)
                taps.append(CACurrentMediaTime() - start)
                try await Task.sleep(for: .milliseconds(700))
                ticks.stop()
                gaps.append(ticks.longest)
            }
            return (taps.sorted()[1] * 1000, gaps.sorted()[1] * 1000)
        }
        let was = try await measure { window, style in
            UIView.transition(with: window, duration: 0.3, options: [.transitionCrossDissolve, .allowUserInteraction, .curveEaseInOut]) {
                window.overrideUserInterfaceStyle = style
                window.layoutIfNeeded()
            }
        }
        let now = try await measure { AppearanceSwitch.set($1, on: $0, animated: true) }
        print(String(format: "PERF changing the look: the tap itself %.1f ms (a window dissolve: %.1f), longest wait for a frame %.0f ms (%.0f)", now.tap, was.tap, now.gap, was.gap))
        XCTAssertLessThan(now.tap, 250)
    }
}

/// Something of everything the look changes: recesses, tiles, words, controls and a certificate.
private struct LookPage: View {
    @State private var choice = 0

    var body: some View {
        VStack(spacing: 20) {
            PrismCertificateCard(face: .sample).padding(.horizontal, 40)
            SlidingSegmentedControl(selection: $choice, options: (0..<3).map { .init(value: $0, title: "Choice \($0)") })
            PrismGroup("Rows") {
                ForEach(0..<6, id: \.self) { PrismRow("Row \($0)", value: "142 MB") }
            }
        }
        .padding(20)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(PrismGround())
        .relit()
    }
}

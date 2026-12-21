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

    /// When the main thread let the screen have a frame.
    @MainActor
    private final class Ticks: NSObject {
        private var link: CADisplayLink?
        private(set) var times: [CFTimeInterval] = []

        func start() {
            link = CADisplayLink(target: self, selector: #selector(tick))
            link?.add(to: .main, forMode: .common)
        }

        func stop() { link?.invalidate() }

        @objc private func tick() { times.append(CACurrentMediaTime()) }
    }

    /// Light to dark on a full page, the way it is and the way it was until build 125: a dissolve of the whole window
    /// with a forced layout inside it, over colours SwiftUI was animating as well.
    @MainActor
    func testChangingTheLookLeavesTheMainThreadFree() async throws {
        struct Cost { var tap = 0.0, work = 0.0, longest = 0.0, frames = 0 }
        let scene = try XCTUnwrap(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first)
        func measure(_ name: String, relit: Bool, _ change: (UIWindow, UIUserInterfaceStyle) -> Void) async throws -> [Cost] {
            let window = UIWindow(windowScene: scene)
            window.windowLevel = .alert + 1
            window.overrideUserInterfaceStyle = .light
            window.rootViewController = UIHostingController(rootView: LookPage(relit: relit))
            window.isHidden = false
            defer { window.isHidden = true }
            window.layoutIfNeeded()
            try await Task.sleep(for: .milliseconds(1200))
            var costs: [Cost] = []
            for style in [UIUserInterfaceStyle.dark, .light, .dark, .light] {
                let ticks = Ticks()
                ticks.start()
                try await Task.sleep(for: .milliseconds(150))
                let start = CACurrentMediaTime(), work = clock_gettime_nsec_np(CLOCK_THREAD_CPUTIME_ID)
                change(window, style)
                let tap = (CACurrentMediaTime() - start) * 1000
                try await Task.sleep(for: .milliseconds(600))
                let spent = Double(clock_gettime_nsec_np(CLOCK_THREAD_CPUTIME_ID) - work) / 1e6
                ticks.stop()
                let after = zip(ticks.times, ticks.times.dropFirst()).filter { $1 > start }
                costs.append(Cost(tap: tap, work: spent, longest: (after.map { $1 - $0 }.max() ?? 0) * 1000, frames: after.filter { $1 < start + 0.35 }.count))
            }
            for (n, cost) in costs.enumerated() {
                print(String(format: "PERF look %@ %d: tap %.1f ms, main thread at work %.0f ms, %d frames in 350 ms, longest wait %.0f ms", name, n, cost.tap, cost.work, cost.frames, cost.longest))
            }
            return costs
        }
        _ = try await measure("dissolve", relit: false) { window, style in
            UIView.transition(with: window, duration: 0.3, options: [.transitionCrossDissolve, .allowUserInteraction, .curveEaseInOut]) {
                window.overrideUserInterfaceStyle = style
                window.layoutIfNeeded()
            }
        }
        let now = try await measure("now", relit: true) { AppearanceSwitch.set($1, on: $0, animated: true) }
        XCTAssertLessThan(now.map(\.tap).sorted()[1], 50, "the tap itself does nearly nothing")
        XCTAssertLessThan(now.map(\.work).sorted()[1], 2500)
    }
}

/// Something of everything the look changes: recesses, tiles, words, controls and a certificate.
private struct LookPage: View {
    let relit: Bool
    @State private var choice = 0

    var body: some View {
        let page = VStack(spacing: 20) {
            PrismCertificateCard(face: .sample).padding(.horizontal, 40)
            SlidingSegmentedControl(selection: $choice, options: (0..<3).map { .init(value: $0, title: "Choice \($0)") })
            PrismGroup("Rows") {
                ForEach(0..<6, id: \.self) { PrismRow("Row \($0)", value: "142 MB") }
            }
        }
        .padding(20)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(PrismGround())
        if relit { page.relit() } else { page.contentTransition(.identity) }
    }
}

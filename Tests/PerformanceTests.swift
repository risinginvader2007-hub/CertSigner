import QuartzCore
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
}

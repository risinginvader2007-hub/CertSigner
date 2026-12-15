import QuartzCore
import XCTest
@testable import CertSigner

/// Times from the CI Mac's simulator. They only compare within one run and say nothing about an iPhone;
/// the limits are there to catch a tenfold mistake, not to promise a frame rate.
final class PerformanceTests: XCTestCase {
    @MainActor
    func testACoverIsMadeInReasonableTime() throws {
        let icon = try XCTUnwrap(PrismScreenshotTests.icon(symbol: "flame", colors: [0xFFC071, 0xE0482B]).cgImage)
        let start = CACurrentMediaTime()
        XCTAssertNotNil(CoverArt.render(icon: icon, name: "Ember", layout: .source))
        let seconds = CACurrentMediaTime() - start
        print(String(format: "PERF cover 390x324@2x (debug build, simulator): %.0f ms", seconds * 1000))
        XCTAssertLessThan(seconds, 20)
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

import SwiftUI
import UIKit
import XCTest
@testable import CertSigner

/// What the new screens decide on their own: the library's stop dates, the state of a signing, the
/// newest apps, sizes, and pictures from the internet.
@MainActor
final class PrismContentTests: XCTestCase {
    private let now = Date(timeIntervalSince1970: 1_800_000_000)
    private var calendar: Calendar = {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "UTC")!
        return calendar
    }()

    // MARK: Pictures

    private func flat(_ color: UIColor, side: Int = 180) throws -> CGImage {
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        let size = CGSize(width: side, height: side)
        return try XCTUnwrap(UIGraphicsImageRenderer(size: size, format: format).image { context in
            color.setFill()
            context.fill(CGRect(origin: .zero, size: size))
        }.cgImage)
    }

    // MARK: Library

    private func app(_ name: String, days: Double?, signed: Double = 0) -> SignedApp {
        SignedApp(id: UUID(), name: name, bundleID: "org.example.\(name)", version: "1", signedAt: now.addingTimeInterval(signed * 86_400), certificateID: UUID(),
                  certificateName: "Test", expiresAt: days.map { now.addingTimeInterval($0 * 86_400) }, fileName: "a.ipa", iconFileName: nil, size: 1, sourceAppID: nil)
    }

    private func timeline(_ apps: [SignedApp]) -> LibraryTimeline { LibraryTimeline(apps, now: now, calendar: calendar) }

    func testEveryAppWithAStopDateIsInTheTimelineOnce() {
        for count in [0, 1, 5, 7, 20, 50, 100, 250, 500] {
            let apps = (0..<count).map { app("A\($0)", days: Double($0 % 97) * 4 - 20) } + [app("Undated", days: nil)]
            let line = timeline(apps)
            let shown = line.groups.flatMap(\.apps).map(\.id)
            XCTAssertEqual(shown.count, count, "\(count) apps")
            XCTAssertEqual(Set(shown).count, count)
            XCTAssertEqual(line.lanes.flatMap(\.apps).map(\.id), shown, "the lanes hold the same apps in the same order")
            XCTAssertEqual(line.stops(width: 320, filter: .all).flatMap { $0.groups.flatMap(\.apps) }.count, count, "and so do the places to point at")
            XCTAssertLessThanOrEqual(line.lanes.count, LibraryTimeline.laneLimit + 2)
        }
    }

    func testAppsOfOneDayShareAStopAndWhatEndedComesLast() {
        let line = timeline([app("D", days: 200), app("B", days: 2), app("Gone", days: -3), app("A", days: 2), app("Older", days: -30)])
        XCTAssertEqual(line.groups.map { $0.apps.map(\.name) }, [["A", "B"], ["D"], ["Older", "Gone"]])
        XCTAssertEqual(line.groups.map(\.day), [2, 200, -3])
        XCTAssertTrue(line.groups[0].isSoon(now: now))
        XCTAssertFalse(line.groups[1].isSoon(now: now))
        XCTAssertTrue(line.groups[2].isEnded)
        XCTAssertEqual(line.stops(width: 320, filter: .all).first?.groups.first?.isEnded, true, "on the line it stands before today")
    }

    func testTheRowsStandUnderTheSameDaysAndNoAppIsLost() {
        let apps = (0..<60).map { app("A\($0)", days: $0 % 7 == 0 ? nil : Double($0 % 13) * 3 - 6) }, line = timeline(apps)
        let rows = LibraryMotionRow.rows(tasks: [], apps: apps, results: [:], reduceMotion: false)
        for sort in SignedSort.allCases {
            let sections = LibrarySection.sections(rows, sort: sort, timeline: line)
            XCTAssertEqual(sections.flatMap { $0.rows.map(\.id) }.count, 60, "\(sort)")
            XCTAssertEqual(Set(sections.flatMap { $0.rows.map(\.id) }).count, 60, "\(sort)")
            XCTAssertEqual(Set(sections.map(\.id)).count, sections.count)
        }
        let dated = LibrarySection.sections(rows, sort: .expiry, timeline: line)
        XCTAssertEqual(dated.dropLast().map(\.id), line.groups.map { .stop($0.id) })
        XCTAssertEqual(dated.last?.id, .undated)
    }

    func testDatesAFingerCantTellApartAreOneStopWhichSaysSo() throws {
        let line = timeline([app("A", days: 100), app("B", days: 101), app("C", days: 102), app("D", days: 2)])
        let stops = line.stops(width: 320, filter: .all)
        XCTAssertEqual(stops.map(\.groups.count), [1, 3])
        let words = line.words(.stop(stops[1]), filter: .all)
        XCTAssertNil(words.figure, "three dates have no single number of days")
        XCTAssertEqual(words.key, "3 apps stop on 3 dates")
        for stop in stops { XCTAssertLessThanOrEqual(stop.x1 - stop.x0, LibraryTimeline.widest) }
    }

    func testTheNearestStopIsPickedAndNoneFromAfar() {
        let line = timeline([app("A", days: 5), app("B", days: 60), app("C", days: 300)]), stops = line.stops(width: 320, filter: .all)
        XCTAssertEqual(stops.count, 3)
        for stop in stops { XCTAssertEqual(LibraryTimeline.pick(stops, at: stop.x + 3), stop) }
        XCTAssertNil(LibraryTimeline.pick(stops, at: (stops[0].x + stops[1].x) / 2))
        XCTAssertNil(LibraryTimeline.pick([], at: 20))
    }

    func testTheScaleRunsForwardAndBackAndReachesTheLastDate() {
        for last in [0, 1, 30, 61, 365, 1095] {
            let scale = timeline([app("A", days: Double(last) + 0.1)]).scale
            XCTAssertEqual(scale.share(of: Double(LibraryTimeline.Scale.past)), 0)
            XCTAssertEqual(scale.share(of: Double(scale.end)), 1)
            XCTAssertGreaterThanOrEqual(scale.end, last)
            var before = -1.0
            for day in LibraryTimeline.Scale.past...scale.end {
                let share = scale.share(of: Double(day))
                XCTAssertGreaterThan(share, before)
                XCTAssertEqual(scale.day(at: share), Double(day), accuracy: 0.001)
                before = share
            }
        }
    }

    func testTheHeaderSpeaksOfWhatTheFilterShows() {
        let line = timeline([app("Ember", days: 2), app("Tidepool", days: 200), app("Gone", days: -3)])
        XCTAssertEqual(line.words(nil, filter: .all).name, "Ember")
        XCTAssertEqual(line.words(nil, filter: .all).figure, 2)
        for filter in StatusFilter.allCases {
            let shown = line.shown(filter).flatMap(\.apps)
            XCTAssertEqual(line.stops(width: 320, filter: filter).flatMap { $0.groups.flatMap(\.apps) }.count, shown.count, "\(filter)")
            if let first = shown.first { XCTAssertTrue(line.words(nil, filter: filter).name.contains(first.name), "\(filter)") }
        }
        XCTAssertFalse(timeline([]).summary(.all).isEmpty, "an empty chart still says something")
    }

    // MARK: Signing

    func testTheInstrumentTellsTheTruth() {
        func state(_ step: SigningStep?, _ progress: Double, failed: Bool = false, committed: Bool = false) -> InstrumentState {
            InstrumentState(step: step, progress: progress, failed: failed, isCommitted: committed)
        }
        XCTAssertEqual(state(nil, 0).phase, .running)
        XCTAssertTrue(state(.signing, 0.5).isEstimated, "a step nobody can measure isn't drawn as a share")
        XCTAssertFalse(state(.packaging, 0.9).isEstimated)
        XCTAssertNotEqual(state(.packaging, 1).phase, .done, "a full measure isn't a saved app")
        XCTAssertLessThan(state(.packaging, 1).share, 1)
        XCTAssertEqual(state(.packaging, 1, committed: true), .finished)
        XCTAssertEqual(state(.signing, 0.37, failed: true), InstrumentState(phase: .stopped, share: 0.37))
        for odd in [-1, 2, .nan, .infinity] as [Double] { XCTAssertTrue((0...1).contains(state(.unpacking, odd).share)) }
    }

    /// Regression: the instrument ended "preparing" at 37 % and the worker at 40 %, so a bit of the
    /// signing step was lit before anything was signed; and preparing said "0 %" until it was over.
    func testTheStepsFollowEachOtherWithoutAGap() {
        XCTAssertEqual(SigningStep.allCases.first?.range.lowerBound, 0)
        XCTAssertEqual(SigningStep.allCases.last?.range.upperBound, 1)
        for (step, next) in zip(SigningStep.allCases, SigningStep.allCases.dropFirst()) {
            XCTAssertEqual(step.range.upperBound, next.range.lowerBound)
            XCTAssertEqual(step.progress(1), next.progress(0), accuracy: 1e-9)
        }
        XCTAssertEqual(SigningStep.allCases.filter(\.isMeasured), [.unpacking, .packaging])
        XCTAssertEqual(InstrumentState.stopped(at: .packaging, share: 0.5).share, SigningStep.packaging.progress(0.5))
    }

    // MARK: Sources

    private func listed(_ name: String, days: Double?) -> RepoApp {
        RepoApp(name: name, bundleID: "org.example." + name.lowercased(), developer: nil, subtitle: nil, appDescription: nil, iconURL: nil,
                category: nil, screenshotURLs: [], versions: [RepoVersion(version: "1", date: days.map { now.addingTimeInterval($0 * 86_400) })])
    }

    private func source(_ apps: [RepoApp]) -> Repository {
        Repository(id: UUID(), url: URL(string: "https://example.org/\(UUID().uuidString).json")!, name: "Source", apps: apps, dateAdded: now)
    }

    func testNewestAppsAreOrderedOnceEachAndAWrongClockCantLead() {
        let a = source([listed("Old", days: -90), listed("Fresh", days: -1), listed("Undated", days: nil)])
        let b = source([listed("Fresh", days: -1), listed("Future", days: 400), listed("Week", days: -6)])
        let latest = SourceNews.latest([a, b], limit: 10, now: now)
        XCTAssertEqual(latest.prefix(3).map(\.app.name), ["Fresh", "Week", "Old"])
        XCTAssertEqual(latest.count, 5, "an app two sources list is shown once")
        XCTAssertTrue(SourceNews.isThisWeek(Array(latest.prefix(2)), now: now))
        XCTAssertFalse(SourceNews.isThisWeek(latest, now: now))
        XCTAssertFalse(SourceNews.isThisWeek([], now: now))
    }

    func testPicturesFromTheInternetAreDecodedSmallAndJunkIsRefused() throws {
        let large = try XCTUnwrap(UIImage(cgImage: try flat(.blue, side: 3000)).pngData())
        let image = try XCTUnwrap(RemoteImageCache.decode(large, maxPixels: 256)?.cgImage)
        XCTAssertLessThanOrEqual(max(image.width, image.height), 256)
        XCTAssertNil(RemoteImageCache.decode(Data("<html>not a picture</html>".utf8), maxPixels: 256))
    }

    /// A server that doesn't announce the size is stopped by what actually arrives.
    func testADownloadOfUnknownSizeStopsAtTheLimit() async throws {
        let settings = URLSessionConfiguration.ephemeral
        settings.protocolClasses = [UnannouncedPicture.self]
        let session = URLSession(configuration: settings), url = try XCTUnwrap(URL(string: "https://example.org/icon.png"))
        let within = await RemoteImageCache.download(url, limit: 5000, session: session)
        let over = await RemoteImageCache.download(url, limit: 4999, session: session)
        XCTAssertEqual(within?.count, 5000)
        XCTAssertNil(over)
    }

    private final class UnannouncedPicture: URLProtocol {
        override class func canInit(with request: URLRequest) -> Bool { true }
        override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
        override func startLoading() {
            guard let url = request.url, let answer = HTTPURLResponse(url: url, statusCode: 200, httpVersion: "HTTP/1.1", headerFields: nil) else { return }
            client?.urlProtocol(self, didReceive: answer, cacheStoragePolicy: .notAllowed)
            for _ in 0..<5 { client?.urlProtocol(self, didLoad: Data(repeating: 7, count: 1000)) }
            client?.urlProtocolDidFinishLoading(self)
        }
        override func stopLoading() {}
    }

    func testADownloadLargerThanTheLimitIsDropped() async throws {
        let file = FileManager.default.temporaryDirectory.appendingPathComponent("picture-\(UUID().uuidString)")
        try Data(repeating: 7, count: 5000).write(to: file)
        defer { try? FileManager.default.removeItem(at: file) }
        let within = await RemoteImageCache.download(file, limit: 5000), over = await RemoteImageCache.download(file, limit: 4999)
        XCTAssertEqual(within?.count, 5000)
        XCTAssertNil(over)
    }

    private actor Counter {
        private(set) var count = 0
        func add() { count += 1 }
    }

    func testRowsWaitingForOnePictureShareItsLoad() async throws {
        let loads = SharedLoads(), url = try XCTUnwrap(URL(string: "https://example.org/icon.png"))
        let picture = UIImage(cgImage: try flat(.blue, side: 8))
        let started = Counter(), (gate, open) = AsyncStream<Void>.makeStream()
        func row() -> Task<UIImage?, Never> {
            Task {
                await loads.value(url) {
                    await started.add()
                    for await _ in gate {}
                    return Task.isCancelled ? nil : picture
                }
            }
        }
        let first = row(), second = row(), third = row()
        while await started.count == 0 { await Task.yield() }
        while await loads.waiting(url) < 3 { await Task.yield() }
        first.cancel() // one row scrolls away; the others still get the picture
        while await loads.waiting(url) > 2 { await Task.yield() }
        open.finish()
        let b = await second.value, c = await third.value, count = await started.count
        XCTAssertNotNil(b)
        XCTAssertNotNil(c)
        XCTAssertEqual(count, 1)
    }

    func testALoadNobodyWaitsForIsStopped() async throws {
        let loads = SharedLoads(), url = try XCTUnwrap(URL(string: "https://example.org/icon.png"))
        let started = Counter(), stopped = expectation(description: "the load was cancelled")
        let row = Task {
            await loads.value(url) {
                await started.add()
                try? await Task.sleep(for: .seconds(60))
                if Task.isCancelled { stopped.fulfill() }
                return nil
            }
        }
        while await started.count == 0 { await Task.yield() }
        row.cancel()
        await fulfillment(of: [stopped], timeout: 20)
    }

    // MARK: Sizes

    func testAStorageFigureIsANumberAndAUnit() {
        XCTAssertEqual(StorageFigure(142_300_000).unit, "MB")
        XCTAssertEqual(StorageFigure(142_300_000).number, "142")
        XCTAssertEqual(StorageFigure(1_500_000_000).unit, "GB")
        XCTAssertEqual(StorageFigure(36_000).unit, "KB")
        XCTAssertEqual(StorageFigure(-1).number, "0")
    }
}

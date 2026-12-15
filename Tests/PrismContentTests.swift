import SwiftUI
import UIKit
import XCTest
@testable import CertSigner

/// What the new screens decide on their own: covers made from icons, the library's date order, the
/// lights of a signing, the newest apps, sizes, and pictures from the internet.
@MainActor
final class PrismContentTests: XCTestCase {
    private let now = Date(timeIntervalSince1970: 1_800_000_000)
    private var calendar: Calendar = {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "UTC")!
        return calendar
    }()

    // MARK: Covers

    private func flat(_ color: UIColor, side: Int = 180) throws -> CGImage {
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        let size = CGSize(width: side, height: side)
        return try XCTUnwrap(UIGraphicsImageRenderer(size: size, format: format).image { context in
            color.setFill()
            context.fill(CGRect(origin: .zero, size: size))
        }.cgImage)
    }

    private func bytes(_ image: CGImage) throws -> Data { try XCTUnwrap(image.dataProvider?.data) as Data }

    func testTheSameIconAlwaysMakesTheSameCover() throws {
        let icon = try XCTUnwrap(PrismScreenshotTests.icon(symbol: "flame", colors: [0xFFC071, 0xE0482B]).cgImage)
        let first = try XCTUnwrap(CoverArt.render(icon: icon, name: "Ember", layout: .source, scale: 1))
        let second = try XCTUnwrap(CoverArt.render(icon: icon, name: "Ember", layout: .source, scale: 1))
        XCTAssertEqual(try bytes(first.image), try bytes(second.image))
        XCTAssertEqual(first.image.width, 390)
        XCTAssertEqual(first.image.height, 324)
    }

    func testWordsStayReadableOnAnyIcon() throws {
        var icons: [(String, CGImage?)] = [("none", nil), ("one pixel", try flat(.red, side: 1)), ("white", try flat(.white)),
                                           ("black", try flat(.black)), ("yellow", try flat(.yellow)), ("transparent", try flat(.clear))]
        for (index, colors) in [[0xFFFFFF, 0xFFF2C0], [0x5CCBF6, 0x1E4FD8], [0x3A3F4F, 0x0B0D14]].enumerated() {
            icons.append(("icon \(index)", PrismScreenshotTests.icon(symbol: "star", colors: colors).cgImage))
        }
        for layout in [CoverArt.Layout.source, .app, .page] {
            for (name, icon) in icons {
                let cover = try XCTUnwrap(CoverArt.render(icon: icon, name: "Example", layout: layout, scale: 1), name)
                XCTAssertGreaterThanOrEqual(cover.textContrast, 4.5, "\(name), small words")
                XCTAssertGreaterThanOrEqual(cover.titleContrast, 3, "\(name), title")
            }
        }
    }

    func testACoverSurvivesOnDiskAndAChangedIconGetsItsOwn() async throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("covers-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: folder) }
        let a = PrismScreenshotTests.icon(symbol: "flame", colors: [0xFFC071, 0xE0482B])
        let b = PrismScreenshotTests.icon(symbol: "flame", colors: [0x6FDCA6, 0x13804F])
        XCTAssertNotEqual(CoverStore.key(icon: a, name: "X", layout: .source), CoverStore.key(icon: b, name: "X", layout: .source))
        let store = CoverStore(folder: folder)
        let name = "Cover \(UUID().uuidString)" // no icon: the name is what makes it unique in the shared memory cache
        let made = await store.cover(icon: nil, name: name, layout: .page)
        XCTAssertNotNil(made)
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: folder.path).count, 1)
        let again = await store.cover(icon: nil, name: name, layout: .page)
        XCTAssertTrue(made === again, "the second time it comes from memory")
    }

    // MARK: Library

    private func app(_ name: String, days: Double?) -> SignedApp {
        SignedApp(id: UUID(), name: name, bundleID: "org.example.\(name)", version: "1", signedAt: now, certificateID: UUID(), certificateName: "Test",
                  expiresAt: days.map { now.addingTimeInterval($0 * 86_400) }, fileName: "a.ipa", iconFileName: nil, size: 1, sourceAppID: nil)
    }

    func testADayIsNamedOnceAndAmberEndsAtTheLastUrgentDay() {
        let rows = [app("A", days: 2), app("B", days: 2), app("C", days: 5), app("D", days: 200)].map { LibraryMotionRow.signed($0, taskID: nil) }
        let marks = LibraryMotionRow.marks([.signedHeader] + rows, calendar: calendar, now: now)
        let each = rows.map { marks[$0.id]! }
        XCTAssertNotNil(each[0].day)
        XCTAssertNil(each[1].day, "the second app of a day doesn't repeat the date")
        XCTAssertNotNil(each[2].day)
        XCTAssertEqual(marks[.signedHeader]?.amber, .through)
        XCTAssertEqual(each[0].amber, .through)
        XCTAssertEqual(each[2].amber, .untilNotch)
        XCTAssertNotEqual(each[3].amber, .through)
        XCTAssertNotEqual(each[3].amber, .untilNotch)
        XCTAssertTrue(each[3].isLast)
    }

    func testACrowdedDayFoldsWithoutLosingAnApp() {
        let crowd = (0..<8).map { LibraryMotionRow.signed(app("C\($0)", days: 3), taskID: nil) }
        let pair = (0..<2).map { LibraryMotionRow.signed(app("P\($0)", days: 9), taskID: nil) }
        let folded = LibraryMotionRow.folding(crowd + pair, expanded: [], calendar: calendar)
        XCTAssertEqual(folded.compactMap(\.app).count, 5)
        guard case .more(let day, let hidden) = folded[3] else { return XCTFail("the fold stands after three apps") }
        XCTAssertEqual(hidden, 5)
        XCTAssertEqual(LibraryMotionRow.folding(crowd + pair, expanded: [day], calendar: calendar).compactMap(\.app).count, 10)
    }

    // MARK: Signing

    func testSigningLightsTellTheTruth() {
        func state(_ step: SigningStep?, _ progress: Double, estimated: Bool = false, failed: Bool = false, committed: Bool = false) -> SigningArcState {
            SigningArcState(step: step, progress: progress, isEstimated: estimated, failed: failed, isCommitted: committed)
        }
        XCTAssertEqual(state(nil, 0).lights, [.measured(0), .waiting, .waiting, .waiting])
        XCTAssertTrue(state(.signing, 0.5, estimated: true).isTravelling, "an unmeasured step travels, it doesn't fill")
        XCTAssertFalse(state(.packaging, 1).committed, "a full measure isn't a saved app")
        XCTAssertEqual(state(.packaging, 1, committed: true), .finished)
        let stopped = state(.signing, 0.37, failed: true)
        XCTAssertEqual(stopped.lights[1], .done)
        guard case .failed(let share) = stopped.lights[2] else { return XCTFail("it stops on the step that failed") }
        XCTAssertGreaterThan(share, 0, "a stop always leaves a mark")
        XCTAssertEqual(stopped.lights[3], .waiting)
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
        let folder = FileManager.default.temporaryDirectory
        let large = folder.appendingPathComponent("large-\(UUID().uuidString).png"), junk = folder.appendingPathComponent("junk-\(UUID().uuidString).png")
        defer { [large, junk].forEach { try? FileManager.default.removeItem(at: $0) } }
        try XCTUnwrap(UIImage(cgImage: try flat(.blue, side: 3000)).pngData()).write(to: large)
        let image = try XCTUnwrap(RemoteImageCache.decode(large, maxPixels: 256)?.cgImage)
        XCTAssertLessThanOrEqual(max(image.width, image.height), 256)
        try Data("<html>not a picture</html>".utf8).write(to: junk)
        XCTAssertNil(RemoteImageCache.decode(junk, maxPixels: 256))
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

import XCTest
@testable import CertSigner

/// Adding several sources at once: whatever order the answers come in, the list, what is saved and what
/// is said about it are the same. The addresses are answered by the test, one at a time.
@MainActor
final class SourceImportTests: XCTestCase {
    /// Other people's servers, which answer when they are told to.
    @MainActor
    private final class World {
        struct DiskFull: Error {}
        var asked: [String] = []
        var saved: [String: String] = [:]
        var writes: [[String]] = []
        var failsToSave = false
        private var waiting: [(url: URL, answer: CheckedContinuation<CheckedSource, Error>)] = []
        var open: [String] { waiting.map(\.url.absoluteString) }
        private(set) var most = 0

        func makeImport() -> SourceImport {
            SourceImport(.init(
                check: { [self] url in
                    asked.append(url.absoluteString)
                    return try await withCheckedThrowingContinuation {
                        waiting.append((url, $0))
                        most = max(most, waiting.count)
                    }
                },
                saved: { [self] in saved },
                save: { [self] sources in
                    if failsToSave { throw DiskFull() }
                    var added: Set<String> = []
                    for source in sources where saved[source.key] == nil {
                        saved[source.key] = source.parsed.name
                        added.insert(source.key)
                    }
                    writes.append(sources.map(\.parsed.name))
                    return added
                }
            ))
        }

        /// Until `count` requests stand open (a request starts on the next turn of the main actor).
        func opened(_ count: Int, _ message: String = "", line: UInt = #line) async {
            for _ in 0..<2000 where waiting.count < count { await Task.yield() }
            XCTAssertEqual(waiting.count, count, "open requests \(message)", line: line)
        }

        private func take(_ url: String, line: UInt) -> CheckedContinuation<CheckedSource, Error>? {
            guard let index = waiting.firstIndex(where: { $0.url.absoluteString == url }) else {
                XCTFail("\(url) wasn't asked for", line: line)
                return nil
            }
            return waiting.remove(at: index).answer
        }

        func answer(_ url: String, name: String? = nil, leadsTo final: String? = nil, line: UInt = #line) async {
            let address = URL(string: url)!
            take(url, line: line)?.resume(returning: CheckedSource(url: address, final: final.flatMap { URL(string: $0) } ?? address,
                                                                  parsed: RepositoryParser.Parsed(name: name ?? address.host ?? url, apps: [])))
            await settled()
        }

        func fail(_ url: String, _ error: Error, line: UInt = #line) async {
            take(url, line: line)?.resume(throwing: error)
            await settled()
        }

        func finish() {
            waiting.forEach { $0.answer.resume(throwing: CancellationError()) }
            waiting = []
        }

        func settled() async { for _ in 0..<60 { await Task.yield() } }
    }

    private func address(_ name: String) -> String { "https://\(name).example.org/apps.json" }
    private func states(_ run: SourceImport) -> [SourceImport.State] { run.rows.map(\.state) }

    // MARK: Checking

    func testSixAreCheckedAtATimeInTheListsOrderAndOneHundredInARound() async {
        let world = World(), run = world.makeImport()
        defer { world.finish() }
        let all = (0..<130).map { address("s\($0)") }
        XCTAssertNil(run.submit(all.joined(separator: "\n")))
        XCTAssertEqual(run.rows.count, 100)
        XCTAssertEqual(run.rest.count, 30)
        await world.opened(6)
        XCTAssertEqual(world.asked, Array(all.prefix(6)))
        for url in all.prefix(100) {
            for _ in 0..<2000 where !world.open.contains(url) { await Task.yield() }
            await world.answer(url)
        }
        XCTAssertEqual(world.most, SourceLimits.concurrent)
        XCTAssertEqual(run.counts.ready, 100)
        XCTAssertEqual(world.asked.count, 100, "nothing of the next round is asked for")
        run.nextRound()
        XCTAssertEqual(run.rows.count, 130)
        await world.opened(6)
    }

    func testADuplicateASavedOneAndWhatIsNoAddressAreNeverAskedFor() async {
        let world = World(), run = world.makeImport()
        defer { world.finish() }
        world.saved["here.example.org/apps.json"] = "Here"
        run.submit([address("a"), "https://A.example.org/apps.json/", address("here"), "not an address", "http://plain.example.org"].joined(separator: "\n"))
        await world.opened(1)
        XCTAssertEqual(states(run), [.checking, .duplicate, .present, .invalid, .invalid])
        XCTAssertEqual(run.rows[2].reason, "Here is already in your sources.")
        XCTAssertNotEqual(run.rows[3].reason, run.rows[4].reason, "plain http has its own reason")
        XCTAssertEqual(world.asked, [address("a")])
    }

    func testWhatAServerSaysDecidesWhatTheRowIs() async {
        let world = World(), run = world.makeImport()
        defer { world.finish() }
        run.submit(["a", "b", "c", "d", "e"].map(address).joined(separator: "\n"))
        await world.opened(5)
        await world.fail(address("a"), RepositoryError.http(404))
        await world.fail(address("b"), RepositoryError.notJSON)
        await world.fail(address("c"), URLError(.timedOut))
        await world.fail(address("d"), RepositoryError.insecureRedirect)
        await world.answer(address("e"))
        XCTAssertEqual(states(run), [.unavailable, .unsupported, .timedOut, .failed, .ready])
        XCTAssertEqual(run.counts.toFix, 4)
        run.retry(run.rows[2].id)
        await world.opened(1)
        await world.answer(address("c"))
        XCTAssertEqual(states(run), [.unavailable, .unsupported, .ready, .failed, .ready], "only the one that was asked again changed")
    }

    /// A late answer for an address that was edited meanwhile belongs to nobody.
    func testAnAnswerToAnAddressThatWasEditedIsIgnored() async {
        let world = World(), run = world.makeImport()
        defer { world.finish() }
        run.submit(address("old"))
        await world.opened(1)
        XCTAssertNil(run.edit(run.rows[0].id, address("new")))
        await world.opened(2)
        await world.answer(address("old"), name: "Old")
        XCTAssertEqual(states(run), [.checking])
        await world.answer(address("new"), name: "New")
        XCTAssertEqual(run.rows[0].entry.name, "New")
        XCTAssertEqual(run.rows.count, 1)
    }

    func testStopAndLosingTheConnectionPutWhatIsCheckedBackInLine() async {
        let world = World(), run = world.makeImport()
        defer { world.finish() }
        run.submit([address("a"), address("b")].joined(separator: "\n"))
        await world.opened(2)
        run.stop()
        XCTAssertEqual(states(run), [.waiting, .waiting])
        XCTAssertTrue(run.isStopped)
        run.resume()
        await world.opened(4, "the two cancelled ones never answered here")
        run.network(isOffline: true)
        XCTAssertEqual(states(run), [.waiting, .waiting])
        run.network(isOffline: false)
        await world.opened(6)
        XCTAssertEqual(states(run), [.checking, .checking])
        world.finish()
    }

    // MARK: A18, two addresses that lead to one source

    private func orders(_ items: [String]) -> [[String]] {
        guard items.count > 1 else { return [items] }
        return items.indices.flatMap { index -> [[String]] in
            var rest = items
            let first = rest.remove(at: index)
            return orders(rest).map { [first] + $0 }
        }
    }

    /// Pressed as early as it can be, in every order of the answers: the first address for a source is
    /// the one that is kept, and the source is there once.
    func testTheFirstAddressForASourceIsKeptInEveryOrderOfTheAnswers() async {
        let names = ["a", "b", "c", "d"], same = address("same")
        for order in orders(names) {
            let world = World(), run = world.makeImport()
            run.submit(names.map(address).joined(separator: "\n"))
            await world.opened(4)
            var pressed = false
            for name in order {
                await world.answer(address(name), name: name == "a" || name == "c" ? "Shared" : name, leadsTo: name == "a" || name == "c" ? same : nil)
                if !pressed, run.counts.ready > 0 {
                    run.add()
                    pressed = true
                }
            }
            run.add() // what wasn't there yet when it was first pressed
            await world.settled()
            XCTAssertEqual(states(run), [.added, .added, .duplicate, .added], "answers in the order \(order)")
            XCTAssertEqual(world.saved.count, 3, "answers in the order \(order)")
            XCTAssertEqual(world.writes.flatMap { $0 }.count, 3, "each written once")
            XCTAssertEqual(run.rows[2].reason, "It leads to the same source as Shared higher in this list.")
        }
    }

    func testWhileItWaitsItSaysSoAndOnlyWhatWasThereIsAdded() async {
        let world = World(), run = world.makeImport()
        defer { world.finish() }
        run.submit(["a", "b", "c"].map(address).joined(separator: "\n"))
        await world.opened(3)
        await world.answer(address("b"))
        XCTAssertEqual(run.waitingAbove, 1)
        run.add()
        run.add()
        XCTAssertNotNil(run.pending)
        XCTAssertTrue(world.writes.isEmpty, "nothing is saved yet")
        await world.answer(address("c"))
        XCTAssertTrue(world.writes.isEmpty)
        await world.fail(address("a"), URLError(.timedOut))
        XCTAssertNil(run.pending)
        XCTAssertEqual(world.writes, [["b.example.org"]], "c wasn't there when Add was pressed")
        XCTAssertEqual(states(run), [.timedOut, .added, .ready])
    }

    func testStopEndsTheWaitAndAddsNothing() async {
        let world = World(), run = world.makeImport()
        defer { world.finish() }
        run.submit(["a", "b"].map(address).joined(separator: "\n"))
        await world.opened(2)
        await world.answer(address("b"))
        run.add()
        run.stop()
        XCTAssertNil(run.pending)
        XCTAssertTrue(world.writes.isEmpty)
        run.add()
        XCTAssertEqual(world.writes, [["b.example.org"]], "stopped, nothing is waited for")
    }

    func testRemovingTheAddressAboveLetsTheOneBelowThrough() async {
        let world = World(), run = world.makeImport()
        defer { world.finish() }
        run.submit(["a", "b"].map(address).joined(separator: "\n"))
        await world.opened(2)
        await world.answer(address("b"))
        run.add()
        run.remove(run.rows[0].id)
        XCTAssertEqual(world.writes, [["b.example.org"]])
    }

    func testASourceTurnedOffStaysOffWhenAnEarlierAddressLeadsToIt() async {
        let world = World(), run = world.makeImport()
        defer { world.finish() }
        run.submit(["a", "b"].map(address).joined(separator: "\n"))
        await world.opened(2)
        await world.answer(address("b"), name: "Shared", leadsTo: address("same"))
        run.toggle(run.rows[1].id)
        XCTAssertEqual(run.counts.selected, 0)
        await world.answer(address("a"), name: "Shared", leadsTo: address("same"))
        XCTAssertEqual(states(run), [.ready, .duplicate])
        XCTAssertFalse(run.rows[0].isPicked)
        run.add()
        XCTAssertTrue(world.writes.isEmpty)
    }

    func testAFailedWriteAddsNothingAndCanBeTriedAgain() async {
        let world = World(), run = world.makeImport()
        defer { world.finish() }
        world.failsToSave = true
        run.submit(address("a"))
        await world.opened(1)
        await world.answer(address("a"))
        run.add()
        XCTAssertEqual(states(run), [.ready])
        XCTAssertNotNil(run.saveError)
        XCTAssertFalse(run.hasSaved)
        world.failsToSave = false
        run.add()
        XCTAssertEqual(states(run), [.added])
        XCTAssertNil(run.saveError)
        XCTAssertEqual(run.summary(), ["1 source added"])
    }

    // MARK: A19, one limit for everything that is typed, pasted, read or edited

    func testTheLimitIsTheSameEverywhereAndNothingIsTaken() async {
        let world = World(), run = world.makeImport()
        defer { world.finish() }
        let start = "https://big.example.org/"
        func long(_ count: Int) -> String { start + String(repeating: "a", count: count - start.count) }
        XCTAssertNil(SourceImport.refusal(of: long(200_000)))
        XCTAssertNotNil(SourceImport.refusal(of: long(200_001)))

        run.submit(address("a") + "\nnot an address")
        await world.opened(1)
        await world.answer(address("a"))
        let before = run.rows.map(\.entry.text), asked = world.asked
        XCTAssertNotNil(run.edit(run.rows[1].id, long(200_001)), "one entry")
        XCTAssertNotNil(run.edit(run.rows[1].id, Array(repeating: address("x"), count: 6500).joined(separator: "\n")), "many lines put into one entry")
        XCTAssertNotNil(run.submit(long(200_001)), "a new list")
        await world.settled()
        XCTAssertEqual(run.rows.map(\.entry.text), before)
        XCTAssertEqual(states(run), [.ready, .invalid])
        XCTAssertEqual(world.asked, asked)
    }

    func testSeveralAddressesInOneEntryBecomeSeveralInItsPlace() async {
        let world = World(), run = world.makeImport()
        defer { world.finish() }
        run.submit(["wrong one", address("z")].joined(separator: "\n"))
        await world.opened(1)
        run.edit(run.rows[0].id, [address("a"), address("b")].joined(separator: "\n"))
        XCTAssertEqual(run.rows.map(\.entry.text), [address("a"), address("b"), address("z")])
        XCTAssertEqual(Set(run.rows.map(\.id)).count, 3)
        run.edit(run.rows[1].id, "  \n ")
        XCTAssertEqual(run.rows.map(\.entry.text), [address("a"), address("z")], "an emptied entry goes")
    }

    // MARK: Reading a list

    func testOneAddressPerLineExactlyAsWritten() {
        XCTAssertEqual(SourceAddress.list("https://a.example.org/Apps.json?Key=A%2Fb#top\n\n  b.example.org/x  \r\n"),
                       ["https://a.example.org/Apps.json?Key=A%2Fb#top", "b.example.org/x"])
        XCTAssertEqual(SourceAddress.list("https://a.example.org/x, https://b.example.org/y; c.example.org/z"),
                       ["https://a.example.org/x", "https://b.example.org/y", "c.example.org/z"])
        XCTAssertEqual(SourceAddress.list("<https://a.example.org/x>"), ["https://a.example.org/x"])
        XCTAssertEqual(SourceAddress.list("https://a.example.org/x,"), ["https://a.example.org/x,"], "alone on its line the comma may be part of it")
        XCTAssertEqual(SourceAddress.list("my favourite source"), ["my favourite source"], "what is no address stays one entry")
        XCTAssertEqual(SourceAddress.list(" \n\n"), [])
    }

    func testPathsAndQueriesAreComparedWithTheirCase() throws {
        func key(_ text: String) throws -> String { SourceAddress.key(try SourceAddress.url(text)) }
        XCTAssertEqual(try key("https://A.Example.org:443/x/#end"), try key("a.example.org/x"))
        XCTAssertNotEqual(try key("https://a.example.org/X"), try key("https://a.example.org/x"))
        XCTAssertNotEqual(try key("https://a.example.org/x?k=A"), try key("https://a.example.org/x?k=a"))
        XCTAssertEqual(try SourceAddress.url("someapp://source?url=https%3A%2F%2Fa.example.org%2Fx%3Fk%3D1").absoluteString, "https://a.example.org/x?k=1")
    }

    func testNothingThatIsShownOrSpokenCarriesASecret() {
        for text in ["https://a.example.org/x?token=SECRET", "https://me:SECRET@a.example.org/x", "https://a.example.org/x#SECRET", "me:SECRET@bad host/x",
                     "not an address?key=SECRET", "ftp://me:SECRET@a.example.org/x"] {
            XCTAssertFalse(SourceAddress.shown(text).contains("SECRET"), text)
        }
        XCTAssertLessThanOrEqual(SourceAddress.shown(String(repeating: "x", count: 5000)).count, 80)
    }

    // MARK: The real store

    func testSeveralAreSavedWithOneWriteAndAreThereAfterARestart() async throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("import-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let store = RepositoryStore(documents: folder, refreshesOnLaunch: false)
        let first = RepositoryParser.Parsed(name: "One", apps: []), second = RepositoryParser.Parsed(name: "Two", apps: [])
        let one = URL(string: address("one"))!, two = URL(string: address("two"))!
        let added = try store.add([CheckedSource(url: one, final: one, parsed: first), CheckedSource(url: two, final: one, parsed: second),
                                   CheckedSource(url: two, final: two, parsed: second)])
        XCTAssertEqual(added.map(\.name), ["One", "Two"], "an address that leads to one that is here isn't added twice")
        XCTAssertEqual(RepositoryStore(documents: folder, refreshesOnLaunch: false).repositories.map(\.name), ["One", "Two"])
    }
}

/// Signing that was started without a usable certificate goes on once there is one, and only then.
@MainActor
final class SigningIntentTests: XCTestCase {
    func testAChosenCertificateCarriesOnOnceAndTheDefaultIsntTouched() throws {
        let importer = ImportCoordinator(), chosen = UUID()
        importer.needCertificate(for: .quickSign, reason: "The default expired", hasAnother: true)
        XCTAssertTrue(try XCTUnwrap(importer.choice).reason.hasPrefix("The default expired. "))
        XCTAssertFalse(importer.showCertificateImport)
        importer.chose(chosen)
        XCTAssertNil(importer.choice)
        let next = try XCTUnwrap(importer.carryOn())
        XCTAssertEqual(next.intent, .quickSign)
        XCTAssertEqual(next.certificateID, chosen)
        XCTAssertNil(importer.carryOn(), "once")
    }

    /// Regression: a small IPA was read before Files had closed. Its review was asked for in the middle of
    /// that, and iOS never showed it.
    func testTheReviewWaitsUntilNothingCoversTheApp() async throws {
        let documents = FileManager.default.temporaryDirectory.appendingPathComponent("review-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: documents) }
        let picked = try DemoWorld(documents: documents, defaults: .standard, pace: 0).pickedIPA()
        let importer = ImportCoordinator()
        var asked = 0, early = false
        importer.isCovered = { [weak importer] in
            asked += 1
            if importer?.review != nil { early = true }
            return asked < 4
        }
        await importer.importIPA(from: picked, name: "Tidepool.ipa", moveSource: true, quickSign: false,
                                 library: LibraryStore(documents: documents), toasts: ToastCenter())
        XCTAssertEqual(asked, 4, "asked until nothing covers it")
        XCTAssertFalse(early)
        XCTAssertEqual(importer.review?.app.bundleID, "org.example.tidepool")
    }

    /// Regression: the IPA was deleted when iOS swapped the review for another sheet, so signing it failed.
    func testOnlyAnAppWhoseReviewClosedUnsignedIsGivenUpAndOnlyOnce() {
        let importer = ImportCoordinator()
        func app(_ name: String) -> LibraryApp {
            LibraryApp(id: UUID(), name: name, bundleID: "org.example.\(name)", version: "1.0", build: "1", size: 1, dateAdded: Date(), fileName: "app.ipa")
        }
        let signed = app("signed"), closed = app("closed"), open = app("open")
        importer.review = ReviewRequest(app: signed, quickSign: false)
        XCTAssertTrue(importer.takeUnsigned().isEmpty, "nothing is given up while it is looked at")
        importer.started(signed)
        importer.review = nil
        XCTAssertTrue(importer.takeUnsigned().isEmpty, "it is being signed: its IPA stays")
        importer.review = ReviewRequest(app: closed, quickSign: false)
        importer.review = nil
        XCTAssertEqual(importer.takeUnsigned().map(\.id), [closed.id])
        XCTAssertTrue(importer.takeUnsigned().isEmpty, "once")
        importer.review = ReviewRequest(app: open, quickSign: false)
        importer.review = importer.review
        XCTAssertTrue(importer.takeUnsigned().isEmpty, "the same review again is no new one")
    }

    func testWithoutAnyCertificateOneIsImportedAndClosingForgetsTheRest() {
        let importer = ImportCoordinator(), app = UUID()
        importer.needCertificate(for: .resign(app), reason: nil, hasAnother: false)
        XCTAssertTrue(importer.showCertificateImport)
        XCTAssertEqual(importer.waiting, .resign(app))
        XCTAssertNil(importer.carryOn(), "closed without a certificate")
        XCTAssertNil(importer.waiting)
    }

    func testImportingInsteadOfChoosingKeepsWhatWasStarted() {
        let importer = ImportCoordinator(), task = UUID()
        importer.needCertificate(for: .retry(task), reason: nil, hasAnother: true)
        importer.importInstead()
        XCTAssertNil(importer.choice)
        XCTAssertNil(importer.carryOn(), "first the import opens")
        XCTAssertTrue(importer.showCertificateImport)
        XCTAssertEqual(importer.waiting, .retry(task))
    }
}

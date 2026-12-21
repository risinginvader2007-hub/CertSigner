import Foundation
import XCTest
@testable import CertSigner

@MainActor
final class SigningQueueTests: XCTestCase {
    @MainActor
    private struct Fixture {
        let directory: URL
        let suite: String
        let app: LibraryApp
        let selected: UUID
        let replacement: UUID
        let incompatible: UUID
        let certificates: CertificateStore
        let signedApps: SignedAppsStore
        let queue: SigningQueue
        let toasts: ToastCenter

        func cleanup() {
            UserDefaults(suiteName: suite)?.removePersistentDomain(forName: suite)
            try? FileManager.default.removeItem(at: directory)
        }

        func enqueue() -> SigningTask {
            queue.enqueue(app: app, certificateID: selected, options: SigningOptions(mode: .strict), installWhenDone: false)
        }
    }

    private enum FixtureError: Error {
        case unexpectedIdentity
    }

    private func makeFixture(workerUsesReplacement: Bool = false) async throws -> Fixture {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        let suite = "certsigner.queue-fixture.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        let libraryRoot = directory.appendingPathComponent("Library")
        let certificatesRoot = directory.appendingPathComponent("Certificates")
        let app = LibraryApp(id: UUID(), name: "Queue Fixture", bundleID: "org.example.queue.fixture", version: "1.0",
                             build: "1", size: 3, dateAdded: Date(), minimumOS: nil, fileName: "input.ipa",
                             iconFileName: nil, originalFileName: nil, extensionBundleIDs: nil, hasWatchApp: nil)
        let records = ["Selected", "Replacement", "Incompatible"].map {
            CertificateRecord(id: UUID(), nickname: $0, dateAdded: Date(), signingCertificate: nil, matchesProfile: nil)
        }
        let expectedID = records[workerUsesReplacement ? 1 : 0].id
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        do {
            let importedApp = libraryRoot.appendingPathComponent(app.id.uuidString)
            try FileManager.default.createDirectory(at: importedApp, withIntermediateDirectories: true)
            try Data("IPA".utf8).write(to: importedApp.appendingPathComponent(app.fileName))
            try encoder.encode([app]).write(to: libraryRoot.appendingPathComponent("index.json"))

            for (index, record) in records.enumerated() {
                let folder = certificatesRoot.appendingPathComponent(record.id.uuidString)
                try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
                let bundleID = index == 2 ? "org.example.incompatible" : app.bundleID
                let profile: [String: Any] = [
                    "Name": record.nickname, "UUID": record.id.uuidString,
                    "TeamIdentifier": ["TESTTEAM"], "ProvisionsAllDevices": true,
                    "ExpirationDate": Date().addingTimeInterval(86400 * 30),
                    "Entitlements": ["application-identifier": "TESTTEAM.\(bundleID)"]
                ]
                let data = try PropertyListSerialization.data(fromPropertyList: profile, format: .xml, options: 0)
                try data.write(to: folder.appendingPathComponent("embedded.mobileprovision"))
            }
            try encoder.encode(records).write(to: certificatesRoot.appendingPathComponent("index.json"))
        } catch {
            defaults.removePersistentDomain(forName: suite)
            try? FileManager.default.removeItem(at: directory)
            throw error
        }

        let certificates = CertificateStore(documents: directory, defaults: defaults)
        let library = LibraryStore(documents: directory)
        let signedApps = SignedAppsStore(documents: directory, defaults: defaults)
        let toasts = ToastCenter()
        let queue = SigningQueue(certificates: certificates, library: library, signedApps: signedApps,
                                 toasts: toasts, documents: directory, automaticallyProcesses: false) { input, emit in
            guard input.profileURL.deletingLastPathComponent().lastPathComponent == expectedID.uuidString else {
                throw FixtureError.unexpectedIdentity
            }
            emit(.step(.packaging))
            emit(.progress(1))
            try Data("SIGNED".utf8).write(to: input.outputURL)
            return SigningOutput(bundleID: app.bundleID, displayName: app.name, version: app.version, size: 6)
        }
        await library.load()
        return Fixture(directory: directory, suite: suite, app: app, selected: records[0].id,
                       replacement: records[1].id, incompatible: records[2].id, certificates: certificates,
                       signedApps: signedApps, queue: queue, toasts: toasts)
    }

    func testRapidSubmitAndLibraryMoveKeepOneRowIdentity() async throws {
        let fixture = try await makeFixture()
        defer { fixture.cleanup() }
        var gate = SubmissionGate(request: fixture.app.id)
        for _ in 0..<2 {
            if gate.submit(request: fixture.app.id, isEnabled: true) { _ = fixture.enqueue() }
        }
        XCTAssertEqual(fixture.queue.tasks.count, 1)
        let task = try XCTUnwrap(fixture.queue.tasks.first)
        let id = LibraryMotionRow.ID.task(task.id)
        await fixture.queue.process()
        let apps = fixture.signedApps.apps
        XCTAssertEqual(apps.count, 1)
        let results = fixture.queue.results
        let overlap = LibraryMotionRow.rows(tasks: [task], apps: apps, results: results, reduceMotion: false)
        XCTAssertEqual(overlap.filter { $0.id == id }.count, 1)
        let finished = LibraryMotionRow.rows(tasks: [], apps: apps, results: results, reduceMotion: false)
        XCTAssertEqual(finished.map(\.id), [id])
    }

    func testCertificateActivationAcceptsOnlyAChangedExistingIdentity() async throws {
        let fixture = try await makeFixture()
        defer { fixture.cleanup() }
        let store = fixture.certificates
        store.setActive(fixture.selected)
        XCTAssertFalse(store.activateFromUI(fixture.selected))
        XCTAssertFalse(store.activateFromUI(UUID()))
        XCTAssertEqual(store.activeID, fixture.selected)
        XCTAssertTrue(store.activateFromUI(fixture.replacement))
        XCTAssertFalse(store.activateFromUI(fixture.replacement))
        XCTAssertEqual(store.activeID, fixture.replacement)
    }

    func testImmediateUndoRestoresTheRowAndClearsItsExitOnce() async throws {
        let fixture = try await makeFixture()
        defer { fixture.cleanup() }
        _ = fixture.enqueue()
        await fixture.queue.process()
        let app = try XCTUnwrap(fixture.signedApps.apps.first)
        let toasts = ToastCenter()
        var restores = 0
        LibraryView.deleteWithUndo(app, signedApps: fixture.signedApps, toasts: toasts, reduceMotion: true) {
            restores += 1
        }
        XCTAssertTrue(fixture.signedApps.apps.isEmpty)
        toasts.performAction()
        toasts.performAction()
        XCTAssertEqual(restores, 1)
        XCTAssertEqual(fixture.signedApps.apps.map(\.id), [app.id])
    }

    func testCommittedResultSurvivesRemovalOfTaskAndLiveJob() async throws {
        let fixture = try await makeFixture()
        defer { fixture.cleanup() }
        let task = fixture.enqueue()
        await fixture.queue.process()

        XCTAssertFalse(fixture.queue.tasks.contains { $0.id == task.id })
        XCTAssertNil(fixture.queue.jobs[task.id])
        let result = try XCTUnwrap(fixture.queue.results[task.id])
        let signed = try XCTUnwrap(fixture.signedApps.apps.first { $0.id == result.signedAppID })
        XCTAssertEqual(result.taskID, task.id)
        XCTAssertEqual(signed.certificateID, fixture.selected)
        XCTAssertTrue(FileManager.default.fileExists(atPath: fixture.signedApps.ipaURL(for: signed).path))
        let logURL = try XCTUnwrap(result.logURL)
        XCTAssertTrue(FileManager.default.fileExists(atPath: logURL.path))
        fixture.signedApps.load()
        XCTAssertEqual(fixture.signedApps.apps.first?.id, result.signedAppID)
        await fixture.queue.process()
        XCTAssertEqual(fixture.queue.results[task.id]?.attemptID, result.attemptID)
        XCTAssertEqual(fixture.signedApps.apps.count, 1)
    }

    /// Regression: "Signed X" covered the title of the sheet that was already saying so.
    func testTheBannerStaysAwayWhileTheTasksOwnSheetIsOpen() async throws {
        let fixture = try await makeFixture()
        defer { fixture.cleanup() }
        let watched = fixture.enqueue()
        fixture.queue.watch(watched.id)
        await fixture.queue.process()
        XCTAssertNotNil(fixture.queue.results[watched.id])
        XCTAssertNil(fixture.toasts.current)
        fixture.queue.unwatch(watched.id)

        let other = try await makeFixture(workerUsesReplacement: true) // the wrong identity: it fails
        defer { other.cleanup() }
        _ = other.enqueue()
        await other.queue.process()
        XCTAssertEqual(other.toasts.current?.kind, .error)
    }

    /// Switching the certificate on Home is for the next app. What is already signing keeps its own.
    func testSwitchingTheActiveCertificateLeavesRunningAndWaitingJobsAlone() async throws {
        let fixture = try await makeFixture()
        defer { fixture.cleanup() }
        fixture.certificates.setActive(fixture.selected)
        let task = fixture.enqueue()
        XCTAssertTrue(fixture.certificates.activateFromUI(fixture.replacement))
        XCTAssertEqual(fixture.queue.tasks.first?.certificateID, fixture.selected)
        await fixture.queue.process() // the worker refuses any identity but the chosen one
        XCTAssertNotNil(fixture.queue.results[task.id]?.signedAppID)
        XCTAssertEqual(fixture.signedApps.apps.map(\.certificateID), [fixture.selected], "nothing is signed again")
        XCTAssertEqual(fixture.certificates.activeID, fixture.replacement)
        // Remembered for the next launch.
        let again = CertificateStore(documents: fixture.directory, defaults: try XCTUnwrap(UserDefaults(suiteName: fixture.suite)))
        XCTAssertEqual(again.activeID, fixture.replacement)
    }

    /// The signing screen offers the install itself, once. Closed before that, the app does.
    func testInstallingAfterSigningIsOfferedExactlyOnce() async throws {
        func sign(_ body: (Fixture, UUID) async -> Void) async throws {
            let fixture = try await makeFixture()
            defer { fixture.cleanup() }
            let task = fixture.queue.enqueue(app: fixture.app, certificateID: fixture.selected, options: SigningOptions(mode: .strict), installWhenDone: true)
            await body(fixture, task.id)
        }
        try await sign { fixture, id in
            await fixture.queue.process()
            XCTAssertNotNil(fixture.queue.installOffers.first, "nobody is looking: the app asks")
        }
        try await sign { fixture, id in
            fixture.queue.watch(id)
            await fixture.queue.process()
            XCTAssertNil(fixture.queue.installOffers.first, "nothing covers the screen that shows the result")
            XCTAssertNotNil(fixture.queue.claimInstall(id))
            XCTAssertNil(fixture.queue.claimInstall(id))
            fixture.queue.unwatch(id)
            XCTAssertNil(fixture.queue.installOffers.first)
        }
        try await sign { fixture, id in
            fixture.queue.watch(id)
            await fixture.queue.process()
            fixture.queue.unwatch(id)
            XCTAssertNotNil(fixture.queue.installOffers.first, "closed early: the app asks")
        }
    }

    /// Regression: a second job for the same file could only fail, because the first one had replaced it.
    func testTheSameFileIsNeverQueuedTwice() async throws {
        let fixture = try await makeFixture()
        defer { fixture.cleanup() }
        let first = fixture.enqueue()
        XCTAssertEqual(fixture.enqueue().id, first.id)
        await fixture.queue.process()
        let signed = try XCTUnwrap(fixture.signedApps.apps.first)
        let again = fixture.queue.enqueueResign(signed, certificateID: fixture.replacement)
        XCTAssertEqual(fixture.queue.enqueueResign(signed, certificateID: fixture.selected).id, again.id)
        XCTAssertEqual(fixture.queue.tasks.map(\.id), [again.id])
        XCTAssertEqual(fixture.queue.tasks.first?.certificateID, fixture.replacement, "the waiting job is untouched")
        // The worker refuses the replacement, so this fails; asking again starts the same job with the new choice.
        await fixture.queue.process()
        XCTAssertEqual(fixture.queue.tasks.first?.status, .failed)
        XCTAssertEqual(fixture.queue.enqueueResign(signed, certificateID: fixture.selected).id, again.id)
        await fixture.queue.process()
        XCTAssertTrue(fixture.queue.tasks.isEmpty)
        XCTAssertEqual(fixture.signedApps.apps.count, 1)
        XCTAssertNotEqual(fixture.signedApps.apps.first?.id, signed.id)
    }

    /// Regression: a run with nothing before it said for a moment that it waits its turn.
    func testOnlyARunBehindAnotherOneWaits() async throws {
        let fixture = try await makeFixture()
        defer { fixture.cleanup() }
        let first = fixture.enqueue()
        XCTAssertFalse(fixture.queue.waits(first.id), "nothing is before it")
        await fixture.queue.process()
        XCTAssertFalse(fixture.queue.waits(first.id), "it is over")
        let signed = try XCTUnwrap(fixture.signedApps.apps.first)
        let again = fixture.queue.enqueueResign(signed, certificateID: fixture.selected)
        let behind = fixture.enqueue()
        XCTAssertNotEqual(behind.id, again.id)
        XCTAssertFalse(fixture.queue.waits(again.id))
        XCTAssertTrue(fixture.queue.waits(behind.id))
        await fixture.queue.process()
        XCTAssertFalse(fixture.queue.waits(behind.id))
    }

    /// Regression: the second app to finish replaced the first one's install offer.
    func testEveryAppThatFinishesIsOfferedOnceInOrder() async throws {
        let fixture = try await makeFixture()
        defer { fixture.cleanup() }
        fixture.queue.enqueue(app: fixture.app, certificateID: fixture.selected, options: SigningOptions(mode: .strict), installWhenDone: true)
        await fixture.queue.process()
        let first = try XCTUnwrap(fixture.signedApps.apps.first)
        XCTAssertEqual(fixture.queue.installOffers.map(\.id), [first.id])
        // A second file of the same app, signed before the first offer was shown.
        let source = fixture.directory.appendingPathComponent("second.ipa")
        try FileManager.default.copyItem(at: fixture.signedApps.ipaURL(for: first), to: source)
        var copy = first
        copy.id = fixture.signedApps.reserve().0
        try FileManager.default.copyItem(at: source, to: fixture.signedApps.ipaURL(for: copy))
        copy.signingTaskID = nil
        try fixture.signedApps.add(copy, iconSource: nil)
        let task = fixture.queue.enqueueResign(copy, certificateID: fixture.selected)
        fixture.queue.watch(task.id)
        await fixture.queue.process()
        fixture.queue.unwatch(task.id)
        let offered = fixture.queue.takeInstallOffer()
        XCTAssertEqual(offered?.id, first.id)
        XCTAssertNotEqual(fixture.queue.installOffers.first?.id, first.id, "handed out once")
        // One that was deleted before its turn is skipped.
        for app in fixture.signedApps.apps { fixture.signedApps.delete(app) }
        XCTAssertNil(fixture.queue.takeInstallOffer())
        XCTAssertTrue(fixture.queue.installOffers.isEmpty)
    }

    /// Regression: closed between saving the signed app and taking the job off the list, the job said
    /// "Interrupted" and Retry said the IPA was gone.
    func testAJobThatHadSignedWhenTheAppClosedIsFinishedAtLaunch() async throws {
        let fixture = try await makeFixture()
        defer { fixture.cleanup() }
        let imported = fixture.directory.appendingPathComponent("Library/\(fixture.app.id.uuidString)")
        let kept = fixture.directory.appendingPathComponent("kept")
        let libraryIndex = fixture.directory.appendingPathComponent("Library/index.json")
        let before = try Data(contentsOf: libraryIndex)
        try FileManager.default.copyItem(at: imported, to: kept)
        var task = fixture.enqueue()
        await fixture.queue.process()
        XCTAssertEqual(fixture.signedApps.apps.first?.signingTaskID, task.id)

        // Back to the moment before the rest was done: the job still listed as running, the IPA still there.
        task.status = .running
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        try encoder.encode([task]).write(to: fixture.directory.appendingPathComponent("Signing/queue.json"))
        try FileManager.default.copyItem(at: kept, to: imported)
        try before.write(to: libraryIndex)

        let library = LibraryStore(documents: fixture.directory)
        await library.load()
        XCTAssertEqual(library.apps.count, 1)
        let defaults = try XCTUnwrap(UserDefaults(suiteName: fixture.suite))
        let signedApps = SignedAppsStore(documents: fixture.directory, defaults: defaults)
        let queue = SigningQueue(certificates: fixture.certificates, library: library, signedApps: signedApps, toasts: ToastCenter(),
                                 documents: fixture.directory, automaticallyProcesses: false)
        XCTAssertTrue(queue.tasks.isEmpty, "it isn't shown as interrupted")
        await queue.process()
        XCTAssertEqual(signedApps.apps.count, 1, "and not signed again")
        XCTAssertTrue(library.apps.isEmpty, "the imported IPA goes, as it would have")
        let after = SigningQueue(certificates: fixture.certificates, library: library, signedApps: signedApps, toasts: ToastCenter(),
                                 documents: fixture.directory, automaticallyProcesses: false)
        XCTAssertTrue(after.tasks.isEmpty)
    }

    func testSignedAppIndexWriteFailureKeepsOriginalAndReportsFailure() async throws {
        let fixture = try await makeFixture()
        defer { fixture.cleanup() }
        let signedRoot = fixture.directory.appendingPathComponent("Signed", isDirectory: true)
        let blockedIndex = signedRoot.appendingPathComponent("index.json", isDirectory: true)
        try FileManager.default.createDirectory(at: blockedIndex, withIntermediateDirectories: true)
        try Data([1]).write(to: blockedIndex.appendingPathComponent("obstruction"))
        let original = fixture.directory.appendingPathComponent("Library/\(fixture.app.id.uuidString)/\(fixture.app.fileName)")
        let task = fixture.enqueue()
        await fixture.queue.process()

        XCTAssertEqual(fixture.queue.tasks.first?.status, .failed)
        let result = try XCTUnwrap(fixture.queue.results[task.id])
        guard case .failed(let message) = result.outcome else { return XCTFail("Expected a failed attempt") }
        XCTAssertTrue(message.contains("Couldn't save the signed app record"))
        XCTAssertTrue(fixture.signedApps.apps.isEmpty)
        XCTAssertTrue(FileManager.default.fileExists(atPath: original.path))
        let remaining = try FileManager.default.contentsOfDirectory(atPath: signedRoot.path)
        XCTAssertEqual(remaining, ["index.json"])
    }

    func testRemovedCertificateRequiresExplicitValidatedReselection() async throws {
        let fixture = try await makeFixture(workerUsesReplacement: true)
        defer { fixture.cleanup() }
        let task = fixture.enqueue()
        // The active identity changes before the queued attempt starts.
        fixture.certificates.delete(fixture.selected)
        fixture.certificates.setActive(fixture.replacement)
        await fixture.queue.process()

        XCTAssertEqual(fixture.queue.tasks.first?.certificateID, fixture.selected)
        XCTAssertEqual(fixture.queue.tasks.first?.status, .failed)
        XCTAssertNil(fixture.queue.jobs[task.id])
        XCTAssertNil(fixture.queue.results[task.id])
        XCTAssertTrue(fixture.signedApps.apps.isEmpty)
        fixture.queue.retry(task.id)
        XCTAssertEqual(fixture.queue.tasks.first?.status, .failed)

        XCTAssertFalse(fixture.queue.retry(task.id, with: UUID()).isEmpty)
        XCTAssertFalse(fixture.queue.retry(task.id, with: fixture.incompatible).isEmpty)
        XCTAssertEqual(fixture.queue.tasks.first?.certificateID, fixture.selected)
        XCTAssertTrue(fixture.queue.retry(task.id, with: fixture.replacement).isEmpty)
        XCTAssertEqual(fixture.queue.tasks.first?.status, .queued)
        await fixture.queue.process()

        let result = try XCTUnwrap(fixture.queue.results[task.id])
        XCTAssertEqual(fixture.signedApps.apps.first?.id, result.signedAppID)
        XCTAssertEqual(fixture.signedApps.apps.first?.certificateID, fixture.replacement)
        XCTAssertTrue(fixture.queue.tasks.isEmpty)
    }
}

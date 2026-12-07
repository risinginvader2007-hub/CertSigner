import XCTest
@testable import CertSigner

/// Install ownership (CODEX-REVIEW P1): a cancelled or replaced session never advances after a
/// suspension point. Suspensions are explicit gates released by the test (no timing races).
@MainActor
final class InstallCancellationTests: XCTestCase {
    /// Suspends every caller until the test releases it, in call order (main actor only).
    @MainActor
    private final class Gate<Value> {
        private var waiters: [CheckedContinuation<Value, Never>] = []
        private(set) var calls = 0
        var waiting: Int { waiters.count }

        func wait() async -> Value {
            calls += 1
            return await withCheckedContinuation { waiters.append($0) }
        }

        func releaseFirst(_ value: Value) {
            guard !waiters.isEmpty else { return }
            waiters.removeFirst().resume(returning: value)
        }

        func releaseAll(_ value: Value) {
            while !waiters.isEmpty { releaseFirst(value) }
        }
    }

    private struct TimedOut: LocalizedError {
        let condition: String
        var errorDescription: String? { "Timed out waiting until \(condition)" }
    }

    private func makeIPA() throws -> URL {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("cancel-test-\(UUID().uuidString).ipa")
        try Data("not a real ipa".utf8).write(to: url)
        return url
    }

    private func makeApp() -> SignedApp {
        SignedApp(id: UUID(), name: "Fixture", bundleID: "com.example.fixture", version: "1.0", signedAt: Date(),
                  certificateID: UUID(), certificateName: "Test", expiresAt: nil, fileName: "Fixture-signed.ipa",
                  iconFileName: nil, size: 14, sourceAppID: nil)
    }

    private func waitUntil(_ what: String, timeout: TimeInterval = 10, _ condition: () -> Bool) async throws {
        let deadline = Date().addingTimeInterval(timeout)
        while !condition() {
            guard Date() < deadline else { throw TimedOut(condition: what) }
            try await Task.sleep(nanoseconds: 10_000_000)
        }
    }

    private func openedCount(_ session: InstallSession) -> Int {
        session.log.filter { $0.text.contains("Opened the install link") }.count
    }

    func testCancelDuringPreparationNeverOpensThePrompt() async throws {
        let session = InstallSession()
        let check = Gate<String?>()
        let opener = Gate<Bool>()
        session.checkManifestService = { await check.wait() }
        session.openSystemURL = { _ in await opener.wait() }
        let ipa = try makeIPA()
        defer {
            session.cancel()
            check.releaseAll(nil)
            opener.releaseAll(false)
            try? FileManager.default.removeItem(at: ipa)
        }
        let run = Task { await session.start(app: makeApp(), ipaURL: ipa, iconURL: nil, method: .semiLocal,
                                             certificates: ServerCertificateStore()) }

        try await waitUntil("preparation suspends") { check.waiting == 1 }
        session.cancel()
        check.releaseFirst(nil)
        await run.value

        XCTAssertEqual(opener.calls, 0, "a cancelled session must not open the system prompt")
        XCTAssertEqual(session.phase, .idle)
        XCTAssertNil(session.appID)
    }

    func testCancelWhileThePromptOpensLeavesTheSessionIdle() async throws {
        let session = InstallSession()
        let opener = Gate<Bool>()
        session.checkManifestService = { nil }
        session.openSystemURL = { _ in await opener.wait() }
        let ipa = try makeIPA()
        defer {
            session.cancel()
            opener.releaseAll(false)
            try? FileManager.default.removeItem(at: ipa)
        }
        let run = Task { await session.start(app: makeApp(), ipaURL: ipa, iconURL: nil, method: .semiLocal,
                                             certificates: ServerCertificateStore()) }

        try await waitUntil("the prompt open suspends") { opener.waiting == 1 }
        XCTAssertEqual(session.phase, .waitingForPrompt)
        session.cancel()
        opener.releaseFirst(true)
        await run.value

        XCTAssertEqual(session.phase, .idle, "a late open result must not revive a cancelled session")
        XCTAssertEqual(openedCount(session), 0, "no prompt timers or notes from the cancelled session")
    }

    func testReplacedSessionIgnoresTheOldPromptAndHandsOffOnce() async throws {
        let session = InstallSession()
        let opener = Gate<Bool>()
        session.checkManifestService = { nil }
        session.openSystemURL = { _ in await opener.wait() }
        let first = makeApp()
        let second = makeApp()
        let ipa = try makeIPA()
        defer {
            session.cancel()
            opener.releaseAll(false)
            try? FileManager.default.removeItem(at: ipa)
        }
        let runA = Task { await session.start(app: first, ipaURL: ipa, iconURL: nil, method: .semiLocal,
                                              certificates: ServerCertificateStore()) }
        try await waitUntil("attempt A waits for the prompt") { opener.waiting == 1 }

        let runB = Task { await session.start(app: second, ipaURL: ipa, iconURL: nil, method: .semiLocal,
                                              certificates: ServerCertificateStore()) }
        try await waitUntil("attempt B waits for the prompt") { opener.waiting == 2 }

        opener.releaseFirst(true) // A's late open must not log, time or advance B
        await runA.value
        XCTAssertEqual(session.phase, .waitingForPrompt)
        XCTAssertEqual(session.appID, second.id)
        XCTAssertEqual(openedCount(session), 0, "the replaced attempt never reports a hand-off")

        opener.releaseFirst(true)
        await runB.value
        XCTAssertEqual(openedCount(session), 1, "exactly one hand-off, from the current attempt")
        XCTAssertEqual(session.appID, second.id)
    }
}

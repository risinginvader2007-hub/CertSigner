import XCTest
@testable import CertSigner

/// The install server logs every request (status, bytes, time), serves the IPA in full, and a
/// restarted session gets a new port while the old one is really gone.
final class InstallServerTests: XCTestCase {
    private final class Recorder: @unchecked Sendable {
        private let lock = NSLock()
        private var items: [LocalHTTPServer.Event] = []
        func add(_ event: LocalHTTPServer.Event) { lock.lock(); items.append(event); lock.unlock() }
        var events: [LocalHTTPServer.Event] { lock.lock(); defer { lock.unlock() }; return items }
        var served: [String] { events.compactMap { if case .served(let text) = $0 { return text } else { return nil } } }
        var completed: Bool { completions > 0 }
        var completions: Int { events.filter { if case .payloadCompleted = $0 { return true } else { return false } }.count }
        var lastProgress: Double? { events.compactMap { if case .payloadProgress(let p) = $0 { return p } else { return nil } }.last }
    }

    // MARK: Ranges: progress and completion are about the whole IPA

    private let size = 1_500_000 // three 512 KB chunks

    private func makeServer() async throws -> (LocalHTTPServer, Recorder, Data, String, URL) {
        let ipa = FileManager.default.temporaryDirectory.appendingPathComponent("range-test-\(UUID().uuidString).ipa")
        let data = Data((0..<size).map { UInt8(truncatingIfNeeded: $0 &* 7 &+ 3) })
        try data.write(to: ipa)
        let recorder = Recorder()
        let server = LocalHTTPServer(identity: nil) { recorder.add($0) }
        let port = try await server.start()
        server.setRoute("/tok/app.ipa", .file(ipa, contentType: "application/octet-stream"))
        return (server, recorder, data, "http://127.0.0.1:\(port)/tok/app.ipa", ipa)
    }

    /// Sends one request and waits until the server has logged its response (so every chunk the
    /// server sent is already counted when this returns).
    private func get(_ url: String, range: String? = nil, method: String = "GET", recorder: Recorder) async throws -> (Data, HTTPURLResponse) {
        let before = recorder.served.count
        var request = URLRequest(url: URL(string: url)!)
        request.httpMethod = method
        request.cachePolicy = .reloadIgnoringLocalCacheData
        if let range { request.setValue(range, forHTTPHeaderField: "Range") }
        let (data, response) = try await URLSession.shared.data(for: request)
        let deadline = Date().addingTimeInterval(10)
        while recorder.served.count == before && Date() < deadline { try await Task.sleep(nanoseconds: 10_000_000) }
        XCTAssertGreaterThan(recorder.served.count, before, "the server logged the response")
        return (data, try XCTUnwrap(response as? HTTPURLResponse))
    }

    func testOneByteRangeIsNotTheWholeIPA() async throws {
        let (server, recorder, data, url, ipa) = try await makeServer()
        defer { server.stop(); try? FileManager.default.removeItem(at: ipa) }

        let (body, response) = try await get(url, range: "bytes=0-0", recorder: recorder)
        XCTAssertEqual(response.statusCode, 206)
        XCTAssertEqual(response.value(forHTTPHeaderField: "Content-Range"), "bytes 0-0/\(size)")
        XCTAssertEqual(body, data.prefix(1))
        XCTAssertEqual(recorder.completions, 0, "one byte is not the IPA")
        XCTAssertEqual(try XCTUnwrap(recorder.lastProgress), 1.0 / Double(size), accuracy: 1e-12)
    }

    func testOverlappingOutOfOrderRangesCompleteOnceWhenCovered() async throws {
        let (server, recorder, data, url, ipa) = try await makeServer()
        defer { server.stop(); try? FileManager.default.removeItem(at: ipa) }
        let last = size - 1

        let (tail, r1) = try await get(url, range: "bytes=\(last)-", recorder: recorder) // the last byte first
        XCTAssertEqual(r1.statusCode, 206)
        XCTAssertEqual(tail, data.suffix(1))
        let (_, r2) = try await get(url, range: "bytes=0-700000", recorder: recorder)
        XCTAssertEqual(r2.statusCode, 206)
        let (middle, _) = try await get(url, range: "bytes=600000-1000000", recorder: recorder) // overlaps the previous range
        XCTAssertEqual(middle, data.subdata(in: 600_000..<1_000_001))
        XCTAssertEqual(recorder.completions, 0, "a gap is left (1000001…\(last - 1))")
        XCTAssertEqual(try XCTUnwrap(recorder.lastProgress), Double(1_000_002) / Double(size), accuracy: 1e-12,
                       "overlapping bytes count once")

        let progressBeforeHead = recorder.lastProgress
        let (_, head) = try await get(url, method: "HEAD", recorder: recorder)
        XCTAssertEqual(head.statusCode, 200)
        XCTAssertEqual(recorder.lastProgress, progressBeforeHead, "HEAD sends no body and adds no coverage")
        XCTAssertEqual(recorder.completions, 0)

        let (gap, _) = try await get(url, range: "bytes=1000001-\(last - 1)", recorder: recorder)
        XCTAssertEqual(gap, data.subdata(in: 1_000_001..<last))
        XCTAssertEqual(recorder.completions, 1, "complete once the gap is filled")
        XCTAssertEqual(recorder.lastProgress, 1.0)

        let (again, full) = try await get(url, recorder: recorder) // iOS retrying the whole file
        XCTAssertEqual(full.statusCode, 200)
        XCTAssertEqual(again, data)
        XCTAssertEqual(recorder.completions, 1, "no second completion on a retry")
    }

    func testFullGetCompletesOnceAndANewPayloadStartsOver() async throws {
        let (server, recorder, data, url, ipa) = try await makeServer()
        defer { server.stop(); try? FileManager.default.removeItem(at: ipa) }
        let (body, response) = try await get(url, recorder: recorder)
        XCTAssertEqual(response.statusCode, 200)
        XCTAssertEqual(body, data)
        XCTAssertEqual(recorder.completions, 1)
        XCTAssertEqual(recorder.lastProgress, 1.0)

        // Registering the route again is a new payload: its coverage starts at zero.
        server.setRoute("/tok/app.ipa", .file(ipa, contentType: "application/octet-stream"))
        _ = try await get(url, range: "bytes=0-9", recorder: recorder)
        XCTAssertEqual(recorder.completions, 1)
        XCTAssertEqual(try XCTUnwrap(recorder.lastProgress), 10.0 / Double(size), accuracy: 1e-12)
    }

    func testByteCoverageMergesAndCountsUniqueBytes() {
        var coverage = ByteCoverage()
        coverage.insert(90..<100)
        coverage.insert(0..<10)
        coverage.insert(5..<20)   // overlap
        coverage.insert(20..<30)  // touching: merged
        coverage.insert(0..<10)   // retry
        XCTAssertEqual(coverage.ranges, [0..<30, 90..<100])
        XCTAssertEqual(coverage.count, 40)
        XCTAssertFalse(coverage.covers(0..<100))
        coverage.insert(30..<90)
        XCTAssertEqual(coverage.ranges, [0..<100])
        XCTAssertTrue(coverage.covers(0..<100))
    }

    func testRequestsAreLoggedAndRestartUsesFreshPort() async throws {
        let ipa = FileManager.default.temporaryDirectory.appendingPathComponent("server-test-\(UUID().uuidString).ipa")
        try Data((0..<300_000).map { UInt8($0 % 251) }).write(to: ipa)
        defer { try? FileManager.default.removeItem(at: ipa) }

        let recorder = Recorder()
        let first = LocalHTTPServer(identity: nil) { recorder.add($0) }
        let port = try await first.start()
        first.setRoute("/tok1/manifest.plist", .data(Data("<plist/>".utf8), contentType: "text/xml"))
        first.setRoute("/tok1/app.ipa", .file(ipa, contentType: "application/octet-stream"))

        let base = "http://127.0.0.1:\(port)"
        let (manifest, r1) = try await URLSession.shared.data(from: URL(string: base + "/tok1/manifest.plist")!)
        XCTAssertEqual((r1 as? HTTPURLResponse)?.statusCode, 200)
        XCTAssertEqual(String(decoding: manifest, as: UTF8.self), "<plist/>")
        let (payload, r2) = try await URLSession.shared.data(from: URL(string: base + "/tok1/app.ipa")!)
        XCTAssertEqual((r2 as? HTTPURLResponse)?.statusCode, 200)
        XCTAssertEqual(payload.count, 300_000)
        let (_, r3) = try await URLSession.shared.data(from: URL(string: base + "/old-token/app.ipa")!)
        XCTAssertEqual((r3 as? HTTPURLResponse)?.statusCode, 404)
        try await Task.sleep(nanoseconds: 300_000_000)

        print("served log:\n" + recorder.served.joined(separator: "\n"))
        XCTAssertTrue(recorder.served.contains { $0.hasPrefix("GET /…/manifest.plist → 200 · 8 bytes in") })
        XCTAssertTrue(recorder.served.contains { $0.hasPrefix("GET /…/app.ipa → 200 · ") && $0.contains(" in ") })
        XCTAssertTrue(recorder.served.contains { $0.contains("→ 404") })
        XCTAssertFalse(recorder.served.joined().contains("tok1"), "one-time token stays out of the log")
        XCTAssertTrue(recorder.completed)

        // A new session: the old server stops, the new one avoids the old port.
        first.stop()
        let second = LocalHTTPServer(identity: nil) { _ in }
        let newPort = try await second.start(avoiding: port)
        XCTAssertNotEqual(newPort, port)
        print("first port \(port), second port \(newPort)")
        var request = URLRequest(url: URL(string: base + "/tok1/manifest.plist")!)
        request.timeoutInterval = 3
        do {
            _ = try await URLSession.shared.data(for: request)
            XCTFail("the stopped server must not answer")
        } catch {
            print("old server refused: \((error as? URLError)?.code.rawValue ?? 0)")
        }
        second.stop()
    }
}

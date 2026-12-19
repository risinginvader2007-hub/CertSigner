import XCTest
@testable import CertSigner

/// A web server made of a table, for https requests in tests. Nothing leaves the test.
final class StubServer: URLProtocol, @unchecked Sendable {
    enum Answer {
        case json(String)
        case body(Data, status: Int, headers: [String: String])
        case redirect(String)
        /// Sends this many bytes in pieces without saying how many there will be.
        case stream(Int)
        case error(URLError.Code)
        /// Never answers.
        case silence
    }

    private static let lock = NSLock()
    nonisolated(unsafe) private static var answers: [String: Answer] = [:]
    nonisolated(unsafe) private static var asked: [String] = []

    static func start(_ table: [String: Answer]) {
        lock.withLock { answers = table; asked = [] }
    }

    static func set(_ url: String, _ answer: Answer) { lock.withLock { answers[url] = answer } }
    static var requests: [String] { lock.withLock { asked } }

    static var configuration: URLSessionConfiguration {
        let settings = URLSessionConfiguration.ephemeral
        settings.protocolClasses = [StubServer.self]
        return settings
    }

    private var stopped = false

    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func stopLoading() { stopped = true }

    override func startLoading() {
        guard let url = request.url else { return }
        let answer = Self.lock.withLock { () -> Answer? in
            Self.asked.append(url.absoluteString)
            return Self.answers[url.absoluteString]
        }
        func respond(_ status: Int, _ headers: [String: String] = [:]) {
            let response = HTTPURLResponse(url: url, statusCode: status, httpVersion: "HTTP/1.1", headerFields: headers)!
            client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
        }
        switch answer {
        case nil:
            respond(404)
            client?.urlProtocolDidFinishLoading(self)
        case .json(let text):
            respond(200, ["Content-Type": "application/json"])
            client?.urlProtocol(self, didLoad: Data(text.utf8))
            client?.urlProtocolDidFinishLoading(self)
        case let .body(data, status, headers):
            respond(status, headers)
            client?.urlProtocol(self, didLoad: data)
            client?.urlProtocolDidFinishLoading(self)
        case .redirect(let target):
            let response = HTTPURLResponse(url: url, statusCode: 302, httpVersion: "HTTP/1.1", headerFields: ["Location": target])!
            client?.urlProtocol(self, wasRedirectedTo: URLRequest(url: URL(string: target)!), redirectResponse: response)
            client?.urlProtocolDidFinishLoading(self)
        case .stream(let total):
            respond(200)
            let piece = Data(repeating: 0x20, count: 1_000_000)
            var sent = 0
            while sent < total, !stopped {
                client?.urlProtocol(self, didLoad: piece)
                sent += piece.count
            }
            client?.urlProtocolDidFinishLoading(self)
        case .error(let code):
            client?.urlProtocol(self, didFailWithError: URLError(code, userInfo: [NSURLErrorFailingURLErrorKey: url]))
        case .silence:
            break
        }
    }

    static func source(_ name: String, apps: Int = 1) -> Answer {
        let list = (0..<apps).map { #"{"name":"App \#($0)","bundleIdentifier":"org.example.\#($0)","version":"1","downloadURL":"https://files.example.org/\#($0).ipa"}"# }
        return .json(#"{"name":"\#(name)","apps":[\#(list.joined(separator: ","))]}"#)
    }
}

/// Source addresses and the requests made for them: which are the same, what is never logged, and
/// the limits on what another server may send.
@MainActor
final class SourceFetchTests: XCTestCase {
    private var folder: URL!
    private var store: RepositoryStore!

    override func setUp() async throws {
        folder = FileManager.default.temporaryDirectory.appendingPathComponent("sources-\(UUID().uuidString)", isDirectory: true)
        store = open()
        StubServer.start([:])
    }

    override func tearDown() async throws {
        try? FileManager.default.removeItem(at: folder)
        _ = StorageReports.shared.take()
    }

    private func open() -> RepositoryStore {
        RepositoryStore(documents: folder, refreshesOnLaunch: false, fetcher: SourceFetcher(configuration: StubServer.configuration))
    }

    private func key(_ text: String) throws -> String { SourceAddress.key(try SourceAddress.url(text)) }

    // MARK: Addresses

    /// Regression: the whole address was lowercased, so two different sources counted as one.
    func testOnlyTheHostIgnoresCase() throws {
        XCTAssertEqual(try key("https://Repo.Example.org/"), try key("repo.example.org"))
        XCTAssertEqual(try key("https://repo.example.org:443/a.json"), try key("https://repo.example.org/a.json#top"))
        XCTAssertNotEqual(try key("https://repo.example.org/A.json"), try key("https://repo.example.org/a.json"))
        XCTAssertNotEqual(try key("https://repo.example.org/a?k=Ab"), try key("https://repo.example.org/a?k=ab"))
        XCTAssertNotEqual(try key("https://repo.example.org:8443/a"), try key("https://repo.example.org/a"))
    }

    /// Regression: an inner address that wasn't encoded lost everything after its first "&".
    func testLinksThatCarryAnAddress() throws {
        func inner(_ text: String) throws -> String { try SourceAddress.url(text).absoluteString }
        XCTAssertEqual(try inner("app://source?url=https://a.example.com/x?p=1&q=2"), "https://a.example.com/x?p=1&q=2")
        XCTAssertEqual(try inner("app://source?url=https%3A%2F%2Fa.example.com%2Fx%3Fp%3D1%26q%3D2&from=web"), "https://a.example.com/x?p=1&q=2")
        XCTAssertEqual(try inner("app://source?URL=a.example.com/x+y"), "https://a.example.com/x+y")
        for bad in ["app://source", "app://source?url=", "app://source?url=ftp://a.example.com", "two words.example", "https://", ""] {
            XCTAssertThrowsError(try SourceAddress.url(bad), bad)
        }
        XCTAssertThrowsError(try SourceAddress.url("http://a.example.com")) { error in
            guard case RepositoryError.insecureURL = error else { return XCTFail("\(error)") }
        }
    }

    // MARK: Limits

    private func failure(_ address: String) async -> RepositoryError? {
        do {
            try await store.add(address)
            return nil
        } catch { return error as? RepositoryError }
    }

    /// Regression: an answer of any size was read into memory.
    func testAnAnswerThatIsTooLargeIsStopped() async throws {
        let announced = Data(repeating: 0x20, count: 1000)
        StubServer.start([
            "https://big.example.org/a": .body(announced, status: 200, headers: ["Content-Length": "64000000"]),
            "https://big.example.org/b": .stream(SourceLimits.bytes + 4_000_000)
        ])
        for path in ["a", "b"] {
            guard case .tooLarge? = await failure("https://big.example.org/\(path)") else { return XCTFail("\(path) wasn't stopped") }
        }
        XCTAssertTrue(store.repositories.isEmpty)
    }

    func testRedirectsAreCountedAndStayOnHTTPS() async throws {
        var table: [String: StubServer.Answer] = ["https://plain.example.org/a": .redirect("http://plain.example.org/b"),
                                                  "https://five.example.org/5": StubServer.source("Five")]
        for hop in 0..<5 { table["https://five.example.org/\(hop)"] = .redirect("https://five.example.org/\(hop + 1)") }
        for hop in 0..<9 { table["https://loop.example.org/\(hop)"] = .redirect("https://loop.example.org/\(hop + 1)") }
        StubServer.start(table)
        guard case .insecureRedirect? = await failure("https://plain.example.org/a") else { return XCTFail("http was followed") }
        guard case .tooManyRedirects? = await failure("https://loop.example.org/0") else { return XCTFail("it kept going") }
        let repo = try await store.add("https://five.example.org/0")
        XCTAssertEqual(repo.name, "Five")
        XCTAssertFalse(StubServer.requests.contains { $0.hasPrefix("http://") })
    }

    /// Two addresses that end at the same list are one source, and that is still known after a restart.
    func testAnAddressThatLeadsToASavedSourceIsADuplicate() async throws {
        StubServer.start(["https://a.example.org/list": .redirect("https://real.example.org/apps.json"),
                          "https://b.example.org/list": .redirect("https://real.example.org/apps.json"),
                          "https://real.example.org/apps.json": StubServer.source("Real")])
        try await store.add("https://a.example.org/list")
        store = open()
        XCTAssertEqual(store.repositories.map(\.name), ["Real"])
        for other in ["https://b.example.org/list", "https://real.example.org/apps.json"] {
            guard case .duplicate? = await failure(other) else { return XCTFail("\(other) was added again") }
        }
    }

    // MARK: Saving and privacy

    /// Regression: a source was shown as added although it couldn't be saved.
    func testASourceThatCantBeSavedIsntAdded() async throws {
        StubServer.start(["https://one.example.org/a": StubServer.source("One")])
        let index = folder.appendingPathComponent("Sources/sources.json/in the way")
        try FileManager.default.createDirectory(at: index, withIntermediateDirectories: true)
        do {
            try await store.add("https://one.example.org/a")
            XCTFail("it can't be saved")
        } catch {}
        XCTAssertTrue(store.repositories.isEmpty)
    }

    /// Regression: the full address, with whatever token it carries, ended up in the log and in "Details".
    func testAnAddressIsNeverWrittenToTheLog() async throws {
        let secret = "tok3n-\(UUID().uuidString)"
        let address = "https://private.example.org/\(secret)/apps.json?key=\(secret)"
        StubServer.start([address: StubServer.source("Private")])
        let repo = try await store.add(address)
        StubServer.set(address, .error(.cannotConnectToHost))
        await store.refresh(repo.id)
        let detail = try XCTUnwrap(store.repository(repo.id)?.lastErrorDetail)
        XCTAssertFalse(detail.contains(secret))
        XCTAssertTrue(detail.contains("private.example.org"))
        AppLog.infoNow("flushed")
        let log = try String(contentsOf: AppLog.fileURL, encoding: .utf8)
        XCTAssertTrue(log.contains("private.example.org"))
        XCTAssertFalse(log.contains(secret))
    }
}

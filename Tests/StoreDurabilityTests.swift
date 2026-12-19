import XCTest
@testable import CertSigner

/// The app's own lists on disk: nothing is lost by a damaged file, an unreadable one or a failed write.
@MainActor
final class StoreDurabilityTests: XCTestCase {
    private struct Item: Codable, Equatable { var id: Int; var name: String }

    private var folder: URL!
    private var defaults: UserDefaults!
    private var suite = ""

    override func setUpWithError() throws {
        folder = FileManager.default.temporaryDirectory.appendingPathComponent("durability-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        suite = "certsigner.durability.\(UUID().uuidString)"
        defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        _ = StorageReports.shared.take()
    }

    override func tearDown() {
        defaults.removePersistentDomain(forName: suite)
        try? FileManager.default.removeItem(at: folder)
        _ = StorageReports.shared.take()
    }

    // MARK: The file

    func testAMissingFileIsAnEmptyListAndCanBeWritten() throws {
        let file = IndexFile<Item>(url: folder.appendingPathComponent("list.json"))
        XCTAssertEqual(file.load(), [])
        XCTAssertNil(file.problem)
        try file.save([Item(id: 1, name: "A")])
        XCTAssertEqual(IndexFile<Item>(url: file.url).load(), [Item(id: 1, name: "A")])
    }

    /// Regression: one entry that couldn't be read emptied the whole list, and the next save made it permanent.
    func testOneDamagedEntryCostsOnlyItselfAndTheOriginalIsKept() throws {
        let url = folder.appendingPathComponent("list.json")
        let original = Data(#"[{"id":1,"name":"A"},{"id":"two","name":"B"},{"id":3,"name":"C"}]"#.utf8)
        try original.write(to: url)
        let file = IndexFile<Item>(url: url)
        XCTAssertEqual(file.load()?.map(\.id), [1, 3])
        guard case .damaged(let copy)? = file.problem else { return XCTFail("expected a damaged file") }
        XCTAssertEqual(try Data(contentsOf: copy), original)
        XCTAssertEqual(file.load()?.map(\.id), [1, 3])
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: folder.path).count, 2, "read twice, one copy")
        try file.save([Item(id: 1, name: "A")])
        XCTAssertEqual(try Data(contentsOf: copy), original, "saving leaves the copy alone")
    }

    func testATruncatedFileIsKeptToo() throws {
        let url = folder.appendingPathComponent("list.json")
        let original = Data(#"[{"id":1,"name":"A"},{"id":2,"#.utf8)
        try original.write(to: url)
        let file = IndexFile<Item>(url: url)
        XCTAssertEqual(file.load(), [])
        guard case .damaged(let copy)? = file.problem else { return XCTFail("expected a damaged file") }
        XCTAssertEqual(try Data(contentsOf: copy), original)
    }

    /// A file that exists but can't be opened (a folder stands in for it) blocks writing.
    func testAnUnreadableFileIsNeverReplaced() throws {
        let url = folder.appendingPathComponent("list.json", isDirectory: true)
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        let file = IndexFile<Item>(url: url)
        XCTAssertNil(file.load())
        XCTAssertEqual(file.problem, .unreadable)
        XCTAssertThrowsError(try file.save([]))
    }

    // MARK: The stores

    private func profile(_ name: String, days: Double = 30) throws -> Data {
        try PropertyListSerialization.data(fromPropertyList: [
            "Name": name, "UUID": UUID().uuidString, "TeamIdentifier": ["TESTTEAM"], "ProvisionsAllDevices": true,
            "ExpirationDate": Date().addingTimeInterval(86400 * days),
            "Entitlements": ["application-identifier": "TESTTEAM.*"]
        ] as [String: Any], format: .xml, options: 0)
    }

    /// Writes pairs to disk the way the app does.
    private func certificates(_ names: [String], days: [Double]? = nil) throws -> [CertificateRecord] {
        let root = folder.appendingPathComponent("Certificates")
        let records = names.map { CertificateRecord(id: UUID(), nickname: $0, dateAdded: Date(), signingCertificate: nil, matchesProfile: nil) }
        for (index, record) in records.enumerated() {
            let pair = root.appendingPathComponent(record.id.uuidString)
            try FileManager.default.createDirectory(at: pair, withIntermediateDirectories: true)
            try Data("p12 \(index)".utf8).write(to: pair.appendingPathComponent("certificate.p12"))
            try profile(record.nickname + " profile", days: days?[index] ?? 30).write(to: pair.appendingPathComponent("embedded.mobileprovision"))
        }
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        try encoder.encode(records).write(to: root.appendingPathComponent("index.json"))
        return records
    }

    private var certificateIndex: URL { folder.appendingPathComponent("Certificates/index.json") }

    func testCertificatesComeBackFromADamagedList() throws {
        let records = try certificates(["One", "Two"])
        try Data("not a list".utf8).write(to: certificateIndex)
        let store = CertificateStore(documents: folder, defaults: defaults)
        XCTAssertEqual(Set(store.certificates.map(\.id)), Set(records.map(\.id)), "their files are still there")
        XCTAssertEqual(Set(store.certificates.map(\.nickname)), ["One profile", "Two profile"])
        XCTAssertEqual(StorageReports.shared.take().count, 1, "it is said once")
        let again = CertificateStore(documents: folder, defaults: defaults)
        XCTAssertEqual(again.certificates.count, 2)
        XCTAssertTrue(StorageReports.shared.take().isEmpty, "the rebuilt list was saved")
    }

    /// Regression: a failed write was ignored, so the certificate was gone from the files but still listed.
    func testACertificateStaysWhenTheListCantBeWritten() throws {
        let records = try certificates(["One", "Two"])
        let store = CertificateStore(documents: folder, defaults: defaults)
        XCTAssertEqual(store.activeID, records[0].id)
        try FileManager.default.removeItem(at: certificateIndex)
        try FileManager.default.createDirectory(at: certificateIndex.appendingPathComponent("in the way"), withIntermediateDirectories: true)
        XCTAssertFalse(store.delete(records[0].id))
        XCTAssertEqual(store.certificates.count, 2)
        XCTAssertEqual(store.activeID, records[0].id)
        XCTAssertTrue(FileManager.default.fileExists(atPath: store.p12URL(for: records[0].id).path))
        store.rename(records[0].id, to: "Renamed")
        XCTAssertEqual(store.certificates[0].nickname, "One")
        // Can't be opened at all: neither the list nor the default changes.
        store.reload()
        XCTAssertEqual(store.certificates.count, 2)
        XCTAssertEqual(store.activeID, records[0].id)
        XCTAssertFalse(StorageReports.shared.take().isEmpty)
    }

    // MARK: The default certificate

    /// Regression: removing the default made the next one in the list the default, expired or not.
    func testRemovingTheDefaultPicksTheFirstThatCanSignOrNone() throws {
        let records = try certificates(["Default", "Expired", "Good", "Spare"], days: [30, -3, 60, 90])
        let store = CertificateStore(documents: folder, defaults: defaults)
        XCTAssertEqual(store.activeID, records[0].id)
        store.delete(records[3].id)
        XCTAssertEqual(store.activeID, records[0].id, "removing another one changes nothing")
        store.delete(records[0].id)
        XCTAssertEqual(store.activeID, records[2].id)
        store.delete(records[2].id)
        XCTAssertNil(store.activeID, "only an expired one is left")
        XCTAssertNil(CertificateStore(documents: folder, defaults: defaults).activeID, "and it stays that way")
    }

    /// Regression: tapping an expired card made it the one that signs.
    func testOneThatCantSignNeverBecomesTheDefault() throws {
        let records = try certificates(["Good", "Expired"], days: [30, -3])
        let store = CertificateStore(documents: folder, defaults: defaults)
        XCTAssertFalse(store.activateFromUI(records[1].id))
        XCTAssertFalse(store.setActive(records[1].id))
        XCTAssertFalse(store.setActive(UUID()))
        XCTAssertEqual(store.activeID, records[0].id)
    }

    /// A default that expires isn't swapped behind anyone's back.
    func testADefaultThatExpiresStaysTheDefault() throws {
        let records = try certificates(["Expired", "Good"], days: [-1, 30])
        defaults.set(records[0].id.uuidString, forKey: "certificates.activeID")
        XCTAssertEqual(CertificateStore(documents: folder, defaults: defaults).activeID, records[0].id)
    }

    func testWhyACertificateCantSign() throws {
        let now = Date(), good = try ProfileParser.parse(data: profile("P")), old = try ProfileParser.parse(data: profile("P", days: -1))
        func certificate(_ profile: ProvisioningProfile?, ends: Double = 100, matches: Bool? = nil) -> Certificate {
            Certificate(record: CertificateRecord(id: UUID(), nickname: "C", dateAdded: now,
                                                  signingCertificate: CertificateSummary(commonName: nil, organization: nil, organizationalUnit: nil,
                                                                                         notBefore: nil, notAfter: now.addingTimeInterval(86400 * ends)),
                                                  matchesProfile: matches), profile: profile, hasPassword: true)
        }
        XCTAssertNil(certificate(good).problem(now: now), "an unknown match doesn't stop it")
        XCTAssertEqual(certificate(good, ends: -1).problem(now: now), .expired)
        XCTAssertEqual(certificate(old).problem(now: now), .profileExpired)
        XCTAssertEqual(certificate(nil).problem(now: now), .noProfile)
        XCTAssertEqual(certificate(good, matches: false).problem(now: now), .notInProfile)
    }
}

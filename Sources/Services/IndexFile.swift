import CryptoKit
import Foundation

/// A store's list on disk: one JSON array, always written whole.
///
/// A file that can't be read is never taken for an empty list. A damaged one is copied aside before
/// anything is written over it, and every entry that can still be read is kept. While the file can't
/// be opened at all, nothing is written.
@MainActor
final class IndexFile<Record: Codable> {
    enum Problem: Equatable {
        /// The file is there but can't be opened right now.
        case unreadable
        /// Entries were lost. The original file is kept next to it.
        case damaged(copy: URL)
    }

    enum WriteError: LocalizedError {
        case notLoaded

        var errorDescription: String? { "The saved list couldn't be read, so it wasn't replaced. Reopen CertSigner and try again." }
    }

    let url: URL
    private let pretty: Bool
    /// What was wrong when it was last read. `unreadable` blocks writing.
    private(set) var problem: Problem?

    init(url: URL, pretty: Bool = false) {
        self.url = url
        self.pretty = pretty
    }

    /// The records, or nil when the file exists but can't be opened: the caller keeps what it has.
    func load() -> [Record]? {
        problem = nil
        guard FileManager.default.fileExists(atPath: url.path) else { return [] }
        guard let data = try? Data(contentsOf: url) else {
            problem = .unreadable
            return nil
        }
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        if let records = try? decoder.decode([Record].self, from: data) { return records }
        guard let copy = keepCopy(of: data) else {
            problem = .unreadable
            return nil
        }
        problem = .damaged(copy: copy)
        return ((try? decoder.decode([Entry].self, from: data)) ?? []).compactMap(\.record)
    }

    func save(_ records: [Record]) throws {
        if problem == .unreadable { throw WriteError.notLoaded }
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        if pretty { encoder.outputFormatting = [.prettyPrinted] }
        try encoder.encode(records).write(to: url, options: .atomic)
    }

    /// Named after its contents, so reading the same damaged file again doesn't pile up copies.
    private func keepCopy(of data: Data) -> URL? {
        let name = SHA256.hash(data: data).prefix(4).map { String(format: "%02x", $0) }.joined()
        let copy = url.deletingPathExtension().appendingPathExtension("damaged-\(name).json")
        if FileManager.default.fileExists(atPath: copy.path) { return copy }
        return (try? data.write(to: copy, options: .atomic)) == nil ? nil : copy
    }

    private struct Entry: Decodable {
        let record: Record?
        init(from decoder: Decoder) throws { record = try? Record(from: decoder) }
    }
}

/// What went wrong with saving or reading the app's own lists. Stores load before any screen exists,
/// so messages wait here until one can show them.
@MainActor
final class StorageReports: ObservableObject {
    static let shared = StorageReports()

    @Published private(set) var messages: [String] = []

    func add(_ message: String) {
        AppLog.error("storage: \(message)")
        if !messages.contains(message) { messages.append(message) }
    }

    func take() -> [String] {
        defer { if !messages.isEmpty { messages = [] } }
        return messages
    }

    /// `what` in the plural, e.g. "certificates".
    func couldNotSave(_ what: String, _ error: Error) {
        add("Couldn't save your \(what). \(error.localizedDescription)")
    }

    func loaded<Record>(_ what: String, _ file: IndexFile<Record>) {
        switch file.problem {
        case nil: break
        case .unreadable: add("Couldn't open your saved \(what). Nothing was changed: reopen CertSigner to try again.")
        case .damaged: add("The list of your \(what) was damaged. What could be read is here, and the original file was kept.")
        }
    }
}

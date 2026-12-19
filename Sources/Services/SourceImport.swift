import Foundation
import Observation

/// A source that answered with a list of apps, not saved yet.
struct CheckedSource: Sendable {
    let url: URL
    /// Where `url` led after redirects.
    let final: URL
    let parsed: RepositoryParser.Parsed

    var key: String { SourceAddress.key(final) }
}

/// One import of one or many source addresses.
///
/// Entries keep their id and their place for life. What each of them is follows from facts alone (its
/// address, the answer it got, what is saved), so answers may arrive in any order and the list ends up
/// the same. `SourceLimits.perRound` are checked at a time; earlier rounds stay in the list, so what they
/// left to do can still be done.
@MainActor
@Observable
final class SourceImport {
    enum State: Equatable {
        case waiting, checking, ready, added
        /// Saved before this import, or elsewhere meanwhile.
        case present
        case duplicate
        case invalid, unsupported, unavailable, timedOut, failed

        /// Something the person can do something about.
        var needsFixing: Bool { [.invalid, .unsupported, .unavailable, .timedOut, .failed].contains(self) }
        var isPending: Bool { self == .waiting || self == .checking }
        /// Nothing left to do.
        var isFinished: Bool { [.added, .present, .duplicate].contains(self) }
    }

    enum Answer {
        case found(CheckedSource)
        case refused(State, String, offline: Bool = false)
    }

    struct Entry: Identifiable {
        let id: Int
        let round: Int
        /// As it was written.
        fileprivate(set) var text: String
        fileprivate(set) var url: URL?
        fileprivate(set) var problem: RepositoryError?
        fileprivate(set) var answer: Answer?
        fileprivate(set) var isRunning = false
        fileprivate(set) var isAdded = false

        fileprivate init(id: Int, round: Int, text: String) {
            (self.id, self.round, self.text) = (id, round, text)
            read()
        }

        fileprivate mutating func read() {
            do { (url, problem) = (try SourceAddress.url(text), nil) } catch { (url, problem) = (nil, error as? RepositoryError ?? .invalidURL) }
        }

        var found: CheckedSource? { if case .found(let source) = answer { source } else { nil } }
    }

    /// An entry and what it is right now.
    struct Row: Identifiable {
        let entry: Entry
        let state: State
        let isPicked: Bool
        /// The source it already is, or the earlier entry it repeats.
        let other: String?
        var id: Int { entry.id }
    }

    struct Counts: Equatable {
        var all = 0, ready = 0, notPicked = 0, pending = 0, present = 0, duplicates = 0, added = 0
        var invalid = 0, unsupported = 0, unavailable = 0, timedOut = 0, failed = 0

        var toFix: Int { invalid + unsupported + unavailable + timedOut + failed }
        /// What asking again could change.
        var again: Int { unsupported + unavailable + timedOut + failed }
        var selected: Int { ready - notPicked }
    }

    /// What it needs from the app.
    struct Environment {
        var check: @MainActor (URL) async throws -> CheckedSource
        /// Key → name of every saved source.
        var saved: @MainActor () -> [String: String]
        /// Writes all of them at once and returns the keys that were really added.
        var save: @MainActor ([CheckedSource]) throws -> Set<String>
    }

    private(set) var rows: [Row] = []
    private(set) var counts = Counts()
    private(set) var round = 0
    /// Addresses kept for later rounds.
    private(set) var rest: [String] = []
    private(set) var isOffline = false
    private(set) var isStopped = false
    private(set) var saveError: String?
    /// True once a write has added something in this round or earlier.
    private(set) var hasSaved = false
    /// The sources that are added as soon as every address above them has answered.
    private(set) var pending: Set<String>?

    @ObservationIgnored private let environment: Environment
    @ObservationIgnored private var entries: [Entry] = []
    @ObservationIgnored private var lastID = 0
    @ObservationIgnored private var requests: [Int: (token: UUID, task: Task<Void, Never>)] = [:]
    /// Turned off belongs to the source, not to the line: when an earlier address leads to the same one, it stays off.
    @ObservationIgnored private var unpicked: Set<String> = []

    init(_ environment: Environment) { self.environment = environment }

    // MARK: What is checked

    /// Why this much text can't be checked at once, and that nothing was taken from it. The one gate for
    /// everything typed, pasted, read from a file or put into an entry.
    nonisolated static func refusal(of text: String) -> String? {
        let count = text.count
        guard count > SourceLimits.characters else { return nil }
        return "That\u{2019}s \(count.formatted()) characters. Up to \(SourceLimits.characters.formatted()) can be checked at once. Nothing was removed: check it in parts."
    }

    /// Starts over with these addresses. Returns why not, and then changes nothing.
    @discardableResult
    func submit(_ text: String) -> String? {
        if let refusal = Self.refusal(of: text) { return refusal }
        clear()
        rest = SourceAddress.list(text)
        nextRound()
        return nil
    }

    func nextRound() {
        guard !rest.isEmpty else { return }
        round += 1
        entries += rest.prefix(SourceLimits.perRound).map(entry)
        rest.removeFirst(min(SourceLimits.perRound, rest.count))
        hasSaved = false
        isStopped = false
        saveError = nil
        pump()
    }

    private func entry(_ text: String) -> Entry {
        lastID += 1
        return Entry(id: lastID, round: round, text: text)
    }

    /// Anything left to do: a list with none of it can be forgotten, every other one is kept.
    var isOpen: Bool { !rest.isEmpty || counts.pending > 0 || counts.toFix > 0 || counts.ready > 0 }

    // MARK: What each one is

    /// First mention wins; a later one with the same address, or one that ends at the same address after
    /// redirects, is the duplicate.
    func refresh() {
        let saved = environment.saved()
        var byKey: [String: Entry] = [:], byEnd: [String: Entry] = [:], counts = Counts()
        rows = entries.map { entry in
            let key = entry.url.map(SourceAddress.key), end = entry.found?.key
            var state: State, other: String?
            if entry.isAdded {
                state = .added
            } else if let key, let first = byKey[key] {
                (state, other) = (.duplicate, first.name)
            } else if let key, let name = saved[key] {
                (state, other) = (.present, name)
            } else if key == nil {
                state = .invalid
            } else if entry.isRunning {
                state = .checking
            } else {
                switch entry.answer {
                case nil: state = .waiting
                case .refused(let reason, _, _): state = reason
                case .found:
                    if let end, let first = byEnd[end] { (state, other) = (.duplicate, first.name) }
                    else if let end, let name = saved[end] { (state, other) = (.present, name) }
                    else { state = .ready }
                }
            }
            if let key, byKey[key] == nil { byKey[key] = entry }
            if let end, state == .ready || state == .added { byEnd[end] = entry }
            let isPicked = end.map { !unpicked.contains($0) } ?? true
            counts.all += 1
            switch state {
            case .waiting, .checking: counts.pending += 1
            case .ready:
                counts.ready += 1
                if !isPicked { counts.notPicked += 1 }
            case .added: counts.added += 1
            case .present: counts.present += 1
            case .duplicate: counts.duplicates += 1
            case .invalid: counts.invalid += 1
            case .unsupported: counts.unsupported += 1
            case .unavailable: counts.unavailable += 1
            case .timedOut: counts.timedOut += 1
            case .failed: counts.failed += 1
            }
            return Row(entry: entry, state: state, isPicked: isPicked, other: other)
        }
        self.counts = counts
    }

    // MARK: Checking

    /// At most `SourceLimits.concurrent` requests at once, in the list's order. An entry known to be a
    /// duplicate or saved is never asked for.
    private func pump() {
        refresh()
        guard !isOffline, !isStopped else { return }
        var running = requests.count, started = false
        for row in rows where row.state == .waiting {
            guard running < SourceLimits.concurrent, let url = row.entry.url else { break }
            start(row.id, url)
            running += 1
            started = true
        }
        if started { refresh() }
    }

    private func start(_ id: Int, _ url: URL) {
        guard let index = entries.firstIndex(where: { $0.id == id }) else { return }
        entries[index].isRunning = true
        let token = UUID(), check = environment.check
        requests[id] = (token, Task { [weak self] in
            let answer: Answer
            do { answer = .found(try await check(url)) } catch { answer = Self.answer(to: error) }
            self?.finish(id, token, answer)
        })
    }

    /// Only the request that is running for the entry may answer for it.
    private func finish(_ id: Int, _ token: UUID, _ answer: Answer) {
        guard requests[id]?.token == token else { return }
        requests[id] = nil
        guard let index = entries.firstIndex(where: { $0.id == id }) else { return }
        entries[index].isRunning = false
        entries[index].answer = answer
        pump()
        settle()
    }

    private func drop(_ index: Int) {
        let id = entries[index].id
        requests.removeValue(forKey: id)?.task.cancel()
        entries[index].isRunning = false
    }

    nonisolated static func answer(to error: Error) -> Answer {
        let reason = RepositoryStore.reason(for: error)
        if let error = error as? RepositoryError {
            switch error {
            case .http: return .refused(.unavailable, reason)
            case .notJSON: return .refused(.unsupported, "This address doesn\u{2019}t return a list of apps.")
            case .noApps: return .refused(.unsupported, reason)
            case .invalidURL, .insecureURL, .duplicate, .tooLarge, .tooManyRedirects, .insecureRedirect: return .refused(.failed, reason)
            }
        }
        switch (error as? URLError)?.code {
        case .timedOut: return .refused(.timedOut, reason)
        case .cannotFindHost, .dnsLookupFailed, .cannotConnectToHost: return .refused(.unavailable, reason)
        case .notConnectedToInternet, .dataNotAllowed, .internationalRoamingOff: return .refused(.failed, reason, offline: true)
        case .networkConnectionLost: return .refused(.failed, "The connection was lost.")
        default: return .refused(.failed, reason)
        }
    }

    func stop() {
        guard counts.pending > 0 || pending != nil else { return }
        isStopped = true
        pending = nil
        for index in entries.indices { drop(index) }
        refresh()
    }

    func resume() {
        isStopped = false
        pump()
    }

    /// Losing the connection puts what is being checked back in line: it is not an answer.
    func network(isOffline offline: Bool) {
        guard offline != isOffline else { return }
        isOffline = offline
        for index in entries.indices {
            if offline { drop(index) }
            if case .refused(_, _, offline: true) = entries[index].answer { entries[index].answer = nil }
        }
        pump()
    }

    func retry(_ id: Int) {
        guard let index = entries.firstIndex(where: { $0.id == id }), case .refused = entries[index].answer else { return }
        entries[index].answer = nil
        resume()
    }

    func retryAll() {
        for index in entries.indices { if case .refused = entries[index].answer { entries[index].answer = nil } }
        resume()
    }

    // MARK: Changing the list

    /// An edit is a new address: the old answer goes with the old one. Several written into one entry
    /// become several entries. Returns why not, and then changes nothing.
    @discardableResult
    func edit(_ id: Int, _ text: String) -> String? {
        guard let index = entries.firstIndex(where: { $0.id == id }), !entries[index].isAdded else { return nil }
        if let refusal = Self.refusal(of: text) { return refusal }
        let list = SourceAddress.list(text)
        guard let first = list.first else {
            remove(id)
            return nil
        }
        if list.count == 1, first == entries[index].text { return nil }
        drop(index)
        if let end = entries[index].found?.key { unpicked.remove(end) }
        entries[index].text = first
        entries[index].answer = nil
        entries[index].read()
        let more = Array(list.dropFirst()), room = max(0, SourceLimits.perRound - entries.count { $0.round == round })
        entries.insert(contentsOf: more.prefix(room).map(entry), at: index + 1)
        rest += more.dropFirst(room)
        pump()
        settle()
        return nil
    }

    func remove(_ id: Int) {
        guard let index = entries.firstIndex(where: { $0.id == id }) else { return }
        drop(index)
        entries.remove(at: index)
        pump()
        settle()
    }

    func toggle(_ id: Int) {
        guard pending == nil, let row = rows.first(where: { $0.id == id }), row.state == .ready, let key = row.entry.found?.key else { return }
        if unpicked.remove(key) == nil { unpicked.insert(key) }
        refresh()
    }

    func clear() {
        for index in entries.indices { drop(index) }
        entries = []
        rest = []
        unpicked = []
        round = 0
        pending = nil
        hasSaved = false
        isStopped = false
        saveError = nil
        refresh()
    }

    // MARK: Adding

    /// How many addresses above the last one to be added have no answer yet.
    ///
    /// The first address for a source is the one that stays. Where an address leads is only known once it
    /// has answered, so a ready one below it waits for that answer before it is saved.
    var waitingAbove: Int {
        guard let last = rows.lastIndex(where: { row in
            row.state == .ready && row.isPicked && (pending.map { $0.contains(row.entry.found?.key ?? "") } ?? true)
        }) else { return 0 }
        return rows[..<last].count { $0.state.isPending }
    }

    /// Adds everything that is ready and selected now: at once, or as soon as what is above it has
    /// answered. A second press changes nothing.
    func add() {
        guard pending == nil else { return }
        let chosen = rows.filter { $0.state == .ready && $0.isPicked }.compactMap(\.entry.found)
        guard !chosen.isEmpty else { return }
        saveError = nil
        pending = Set(chosen.map(\.key))
        settle()
    }

    private func settle() {
        guard let wanted = pending, isStopped || waitingAbove == 0 else { return }
        pending = nil
        refresh()
        let chosen = rows.filter { $0.state == .ready && $0.isPicked }.compactMap(\.entry.found).filter { wanted.contains($0.key) }
        guard !chosen.isEmpty else { return }
        do {
            let added = try environment.save(chosen)
            for index in entries.indices {
                if let key = entries[index].found?.key, added.contains(key), rows.contains(where: { $0.id == entries[index].id && $0.state == .ready }) {
                    entries[index].isAdded = true
                }
            }
            hasSaved = true
        } catch {
            saveError = "Couldn\u{2019}t save. Nothing was added."
        }
        refresh()
    }
}

extension SourceImport.Entry {
    /// The source's name once it is known, its server until then.
    var name: String { found?.parsed.name ?? url?.host ?? SourceAddress.shown(text) }
}

// MARK: - Words

extension SourceImport.Row {
    /// Why it can't be added, in a sentence.
    var reason: String? {
        switch state {
        case .present: return "\(other ?? "It") is already in your sources."
        case .duplicate: return entry.found == nil ? "The same address is higher in this list." : "It leads to the same source as \(other ?? "one") higher in this list."
        case .invalid: return entry.problem == .insecureURL ? "iOS blocks plain http addresses. Use an https address." : "This isn\u{2019}t a web address."
        default:
            guard case .refused(_, let reason, _) = entry.answer else { return nil }
            guard let last = entry.text.last, last == "," || last == ";" else { return reason }
            return "\(reason) The address ends with a \(last == "," ? "comma" : "semicolon"): remove it if it isn\u{2019}t part of it."
        }
    }
}

extension SourceImport.State {
    var title: String {
        switch self {
        case .waiting: "Waiting"
        case .checking: "Checking"
        case .ready: "Ready"
        case .added: "Added"
        case .present: "Already added"
        case .duplicate: "Duplicate"
        case .invalid: "Invalid address"
        case .unsupported: "Unsupported format"
        case .unavailable: "Unavailable"
        case .timedOut: "Timed out"
        case .failed: "Failed"
        }
    }
}

extension SourceImport {
    nonisolated static func counted(_ count: Int, _ one: String, _ many: String? = nil) -> String { "\(count) \(count == 1 ? one : many ?? one + "s")" }

    /// "8 sources added", "2 already added", "1 unavailable": only what happened. `short` says several
    /// kinds of problem as one number.
    func summary(short: Bool = false) -> [String] {
        let c = counts
        var parts = [c.added > 0 ? "\(Self.counted(c.added, "source")) added" : "No sources added"]
        func say(_ count: Int, _ words: String) { if count > 0 { parts.append("\(count) \(words)") } }
        say(c.present, "already added")
        if c.duplicates > 0 { parts.append(Self.counted(c.duplicates, "duplicate")) }
        if short, [c.unavailable, c.timedOut, c.unsupported, c.invalid, c.failed].count(where: { $0 > 0 }) > 1 {
            say(c.toFix, "to fix")
        } else {
            say(c.unavailable, "unavailable")
            say(c.timedOut, "timed out")
            say(c.unsupported, "unsupported")
            say(c.invalid, "invalid")
            say(c.failed, "failed")
        }
        say(c.selected, "ready")
        say(c.notPicked, "not selected")
        say(c.pending + (short ? 0 : rest.count), "not checked")
        return parts
    }

    /// While checking: how far it is. Afterwards: what came of it.
    var progress: [String] {
        let c = counts
        if c.pending > 0 {
            return ["\(c.all - c.pending) of \(c.all) checked", "\(c.ready) ready"] + (c.toFix > 0 ? ["\(c.toFix) to fix"] : [])
        }
        return (c.added > 0 ? ["\(c.added) added"] : []) + ["\(c.ready) ready"] + (c.present > 0 ? ["\(c.present) already added"] : [])
            + (c.duplicates > 0 ? [Self.counted(c.duplicates, "duplicate")] : []) + (c.toFix > 0 ? ["\(c.toFix) to fix"] : [])
    }
}

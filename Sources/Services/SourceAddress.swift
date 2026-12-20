import Foundation

/// The limits every request for a source's list has.
enum SourceLimits {
    /// Nothing arrived for this long.
    static let timeout: TimeInterval = 20
    /// The whole request, so a server that sends a byte now and then can't hold it open.
    static let total: TimeInterval = 120
    static let bytes = 20_000_000
    static let redirects = 5
    static let concurrent = 6
    static let perRound = 100
    static let characters = 200_000
}

/// What counts as a source address, when two are the same source, and how much of one may be shown.
enum SourceAddress {
    /// Accepts https links, bare hosts and `scheme://source?url=…` links.
    static func url(_ input: String) throws -> URL {
        var text = input.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty, !hasSpace(text) else { throw RepositoryError.invalidURL }
        if let scheme = scheme(of: text), !isWeb(scheme) {
            text = try inner(text)
        }
        if scheme(of: text) == nil { text = "https://" + text }
        guard let url = URL(string: text), url.host?.isEmpty == false else { throw RepositoryError.invalidURL }
        guard url.scheme?.lowercased() == "https" else { throw RepositoryError.insecureURL }
        return url
    }

    /// The address a `scheme://source?url=…` link carries. It is decoded once. When it was put there
    /// without being encoded, everything after `url=` belongs to it.
    private static func inner(_ link: String) throws -> String {
        guard let start = link.range(of: #"[?&]url="#, options: [.regularExpression, .caseInsensitive])?.upperBound else {
            throw RepositoryError.invalidURL
        }
        let rest = String(link[start...])
        let text: String
        if let scheme = scheme(of: rest), isWeb(scheme) {
            text = rest
        } else {
            text = String(rest.prefix { $0 != "&" && $0 != "#" }).removingPercentEncoding ?? ""
        }
        guard !text.isEmpty, !hasSpace(text) else { throw RepositoryError.invalidURL }
        if let scheme = scheme(of: text), !isWeb(scheme) { throw RepositoryError.invalidURL }
        return text
    }

    private static func scheme(of text: String) -> String? {
        guard let end = text.range(of: #"^[A-Za-z][A-Za-z0-9+.\-]*://"#, options: .regularExpression)?.upperBound else { return nil }
        return text[..<end].dropLast(3).lowercased()
    }

    private static func isWeb(_ scheme: String) -> Bool { scheme == "http" || scheme == "https" }
    private static func hasSpace(_ text: String) -> Bool { text.contains { $0.isWhitespace } }

    /// Two addresses with the same key are the same source. Only what can't matter is ignored: case in
    /// the host, the default port, slashes at the end, and the fragment, which is never sent.
    static func key(_ url: URL) -> String {
        guard let parts = URLComponents(url: url, resolvingAgainstBaseURL: true) else { return url.absoluteString }
        var path = parts.percentEncodedPath
        while path.hasSuffix("/") { path.removeLast() }
        let port = parts.port.map { $0 == 443 ? "" : ":\($0)" } ?? ""
        let query = parts.percentEncodedQuery.flatMap { $0.isEmpty ? nil : "?" + $0 } ?? ""
        return (parts.host ?? "").lowercased() + port + path + query
    }

    // MARK: Several at once

    /// The addresses in a text, one per line, exactly as written: query, case, escapes, fragment and
    /// closing punctuation can all be part of one. Only two things don't belong to an address: a matching
    /// pair around it, and, on a line with several, the comma or semicolon before the space between them.
    /// A line that is no address stays one entry, so it can be shown as a problem. Nothing is dropped.
    static func list(_ text: String) -> [String] {
        text.split(whereSeparator: \.isNewline).flatMap { line -> [String] in
            let words = line.split(whereSeparator: \.isWhitespace).map(String.init)
            guard let first = words.first else { return [] }
            guard words.count > 1 else { return [unwrapped(first)] }
            let parts = words.enumerated().map { index, word in
                unwrapped(index < words.count - 1 && endsInSeparator(word) ? String(word.dropLast()) : word)
            }.filter { !$0.isEmpty }
            return parts.count > 1 && parts.allSatisfy(looksLikeAddress) ? parts : [line.trimmingCharacters(in: .whitespaces)]
        }
    }

    private static let pairs: [Character: Character] = ["<": ">", "\"": "\"", "'": "'", "\u{201C}": "\u{201D}", "\u{2018}": "\u{2019}"]

    private static func endsInSeparator(_ text: String) -> Bool { text.hasSuffix(",") || text.hasSuffix(";") }

    private static func unwrapped(_ word: String) -> String {
        var inner = word
        if let first = word.first, let close = pairs[first] {
            let body = endsInSeparator(word) ? word.dropLast() : word[...]
            if body.count > 2, body.last == close { inner = String(body.dropFirst().dropLast()) }
        }
        guard looksLikeAddress(inner) else { return word }
        // A server's name can't end in a comma.
        return matches(inner, #"^(?:[a-z][a-z0-9+.\-]*://)?[^/?#]+[,;]$"#) ? String(inner.dropLast()) : inner
    }

    private static func looksLikeAddress(_ text: String) -> Bool {
        matches(text, #"^[a-z][a-z0-9+.\-]*://\S+$"#) || matches(text, #"^[^\s/:@?#]+\.[^\s./?#:]{2,}(:\d+)?([/?#]\S*)?$"#)
    }

    private static func matches(_ text: String, _ pattern: String) -> Bool {
        text.range(of: pattern, options: [.regularExpression, .caseInsensitive]) != nil
    }

    /// What a list, a message or a spoken label shows: never a query, a fragment, a user name or a
    /// password, also when it can't be read. The whole address is only in an entry the person opens.
    static func shown(_ text: String) -> String {
        if let url = try? url(text) {
            let path = url.path(percentEncoded: true)
            return short((url.host ?? "") + (path == "/" ? "" : path) + (url.query == nil ? "" : "?\u{2026}"))
        }
        var shown = text
        if let mark = text.firstIndex(where: { $0 == "?" || $0 == "#" }) { shown = text[...mark] + "\u{2026}" }
        shown = shown.replacingOccurrences(of: #"(^|//)[^/?#]*@"#, with: "$1\u{2026}@", options: .regularExpression)
        return short(shown)
    }

    private static func short(_ text: String) -> String { text.count > 80 ? text.prefix(79) + "\u{2026}" : text }

    /// What may be written to a log or a report. Paths, queries and user names can carry a token.
    static func logged(_ url: URL?) -> String { url?.host ?? "an unreadable address" }
}

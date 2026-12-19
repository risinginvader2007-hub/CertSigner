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

    /// What may be written to a log or a report. Paths, queries and user names can carry a token.
    static func logged(_ url: URL?) -> String { url?.host ?? "an unreadable address" }
}

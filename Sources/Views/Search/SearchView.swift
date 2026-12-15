import SwiftUI

/// Search across signed apps, certificates and every source. The system draws the field and its tab.
struct SearchView: View {
    @EnvironmentObject private var signedApps: SignedAppsStore
    @EnvironmentObject private var certificates: CertificateStore
    @EnvironmentObject private var repositories: RepositoryStore
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var query = ""
    /// Debounced, off the main thread, over every source.
    @StateObject private var sourceSearch = SourceSearch(sortByName: true, emptyQueryShowsAll: false)

    private var trimmed: String { query.trimmingCharacters(in: .whitespaces) }

    private func matches(_ texts: String?...) -> Bool {
        texts.contains { $0?.localizedCaseInsensitiveContains(trimmed) ?? false }
    }

    private var apps: [SignedApp] {
        trimmed.isEmpty ? [] : signedApps.apps.filter { matches($0.name, $0.bundleID) }
    }

    private var matchingCertificates: [Certificate] {
        trimmed.isEmpty ? [] : certificates.certificates.filter {
            matches($0.nickname, $0.displayName, $0.profile?.teamName, $0.profile?.teamID)
        }
    }

    private var sourceApps: [SourceEntry] { trimmed.isEmpty ? [] : sourceSearch.results }

    var body: some View {
        let apps = apps, found = matchingCertificates, entries = sourceApps
        NavigationStack {
            PrismScreen("Search", style: .system) {
                VStack(alignment: .leading, spacing: 30) {
                    if trimmed.isEmpty {
                        PrismStatement("Find anything here", message: "Signed apps by name or bundle ID, certificates by name or team, and every app in your sources.")
                            .padding(.top, Space.x6)
                            .emptyStateEntrance()
                    } else if apps.isEmpty && found.isEmpty && entries.isEmpty && sourceSearch.answeredQuery == trimmed {
                        PrismStatement("Nothing found", message: "No app, certificate or source matches \u{201C}\(trimmed)\u{201D}.")
                            .padding(.top, Space.x6)
                    }
                    if !apps.isEmpty {
                        section("In your library") {
                            ForEach(apps) { app in
                                NavigationLink { SignedAppDetailView(appID: app.id) } label: {
                                    AppRow(app.name, detail: detail(app), faded: app.isExpired(), highlight: trimmed) { side in
                                        AppIconView(image: signedApps.icons[app.id], name: app.name, size: side)
                                    } trailing: {
                                        PrismChevron()
                                    }
                                }
                                .buttonStyle(RowPressStyle())
                            }
                        }
                    }
                    if !found.isEmpty {
                        section("Certificates") {
                            ForEach(found) { certificate in
                                NavigationLink { CertificateDetailView(certificateID: certificate.id) } label: {
                                    CertificateRow(certificate, detail: certificate.validityLine, tone: certificate.validityTone)
                                }
                                .buttonStyle(RowPressStyle())
                            }
                        }
                    }
                    if !entries.isEmpty {
                        section("In your sources") { SourceAppRows(entries: entries, showsSource: true, highlight: trimmed) }
                    }
                }
                .animation(PrismMotion.animation(.appearance, reduceMotion: reduceMotion), value: trimmed.isEmpty)
            }
            .scrollDismissesKeyboard(.immediately)
            .searchable(text: $query, prompt: "Apps, certificates, sources")
            .onChange(of: query) { sourceSearch.query = $1 }
            .onReceive(repositories.$repositories) { list in
                sourceSearch.update(list.flatMap { repo in repo.apps.map { SourceEntry(repo: repo, app: $0) } })
            }
        }
        .prismBars()
    }

    private func section<Content: View>(_ title: String, @ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            PrismSectionHeader(title)
            content()
        }
    }

    private func detail(_ app: SignedApp) -> Text {
        // A match on the bundle ID alone has to show what matched.
        if !app.name.localizedCaseInsensitiveContains(trimmed) { return Text(app.bundleID) }
        guard !app.isExpired(), !app.needsAttention(), app.expiresAt != nil else {
            return Text(app.lifeLine()).foregroundStyle(app.isExpired() ? Prism.ink2 : Prism.warn)
        }
        return Text("Opens until \(app.stopDay())")
    }
}

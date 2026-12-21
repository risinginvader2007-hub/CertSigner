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

    /// What was signed last, to open without typing.
    private var recent: [SignedApp] { Array(signedApps.apps.sorted { $0.signedAt > $1.signedAt }.prefix(5)) }

    private var sourceApps: [SourceEntry] { trimmed.isEmpty ? [] : sourceSearch.results }

    var body: some View {
        let apps = apps, found = matchingCertificates, entries = sourceApps
        NavigationStack {
            PrismScreen("Search", style: .system) {
                VStack(alignment: .leading, spacing: 26) {
                    Group {
                        if trimmed.isEmpty && !recent.isEmpty {
                            section("Signed last") {
                                ForEach(recent) { app in
                                    appRow(app) { Text(app.signedAt.recentText()).prismText(.detail).monospacedDigit().foregroundStyle(Prism.ink2) }
                                }
                            }
                        } else if trimmed.isEmpty {
                            PrismStatement("Find anything here", message: "Signed apps by name or bundle ID, certificates by name or team, and every app in your sources.")
                                .padding(.top, Space.x6)
                                .emptyStateEntrance()
                        } else if apps.isEmpty && found.isEmpty && entries.isEmpty && sourceSearch.answeredQuery == trimmed {
                            PrismStatement("Nothing found", message: "No app, certificate or source matches \u{201C}\(trimmed)\u{201D}.")
                                .padding(.top, Space.x6)
                        }
                        if !apps.isEmpty {
                            section("Signed apps", count: apps.count) {
                                ForEach(apps) { app in appRow(app) { PrismChevron() } }
                            }
                        }
                        if !found.isEmpty {
                            section("Certificates", count: found.count) {
                                ForEach(found) { certificate in
                                    NavigationLink { CertificateDetailView(certificateID: certificate.id) } label: {
                                        CertificateRow(certificate, detail: certificate.validityLine, tone: certificate.validityTone) { PrismChevron() }
                                    }
                                    .buttonStyle(RowPressStyle())
                                }
                            }
                        }
                        if !entries.isEmpty {
                            VStack(alignment: .leading, spacing: 0) {
                                PrismGroupTitle("In your sources", note: "\(entries.count)")
                                SourceAppRows(entries: entries, showsSource: true, highlight: trimmed)
                            }
                        }
                    }
                    .transition(.handover)
                }
                .padding(.top, Space.x3)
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

    private func section<Content: View>(_ title: String, count: Int? = nil, @ViewBuilder content: () -> Content) -> some View {
        PrismGroup(title, note: count.map { "\($0)" }, content: content)
    }

    private func appRow<Trailing: View>(_ app: SignedApp, @ViewBuilder trailing: () -> Trailing) -> some View {
        NavigationLink { SignedAppDetailView(appID: app.id) } label: {
            AppRow(app.name, detail: detail(app), faded: app.isExpired(), highlight: trimmed) { side in
                AppIconView(image: signedApps.icons[app.id], name: app.name, size: side)
            } trailing: {
                trailing()
            }
        }
        .buttonStyle(RowPressStyle())
    }

    private func detail(_ app: SignedApp) -> Text {
        // A match on the bundle ID alone has to show what matched.
        if !trimmed.isEmpty, !app.name.localizedCaseInsensitiveContains(trimmed) { return Text(app.bundleID) }
        return Text(app.stopLine()).foregroundStyle(app.isExpired() || app.needsAttention() ? Prism.signal : Prism.ink2)
    }
}

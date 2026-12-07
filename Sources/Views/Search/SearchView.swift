import SwiftUI

/// iOS 26+ Search tab (rendered by the system as a separate Liquid Glass button).
/// Finds signed apps (name / bundle ID) and certificates (nickname / team).
struct SearchView: View {
    private enum Route: Hashable {
        case app(UUID)
        case certificate(UUID)
        case sourceApp(UUID, String)
    }

    @EnvironmentObject private var signedApps: SignedAppsStore
    @EnvironmentObject private var certificates: CertificateStore
    @EnvironmentObject private var repositories: RepositoryStore
    @State private var query = ""
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private var trimmed: String { query.trimmingCharacters(in: .whitespaces).lowercased() }

    private var apps: [SignedApp] {
        guard !trimmed.isEmpty else { return [] }
        return signedApps.apps.filter {
            $0.name.lowercased().contains(trimmed) || $0.bundleID.lowercased().contains(trimmed)
        }
    }

    private var matchingCertificates: [Certificate] {
        guard !trimmed.isEmpty else { return [] }
        return certificates.certificates.filter {
            $0.nickname.lowercased().contains(trimmed)
                || $0.displayName.lowercased().contains(trimmed)
                || ($0.profile?.teamName.lowercased().contains(trimmed) ?? false)
                || ($0.profile?.teamID.lowercased().contains(trimmed) ?? false)
        }
    }

    /// Debounced, off-main search over every source (one row per app per source).
    @StateObject private var sourceSearch = SourceSearch(sortByName: true, emptyQueryShowsAll: false)

    private var sourceApps: [SourceEntry] {
        trimmed.isEmpty ? [] : sourceSearch.results
    }

    var body: some View {
        NavigationStack {
            List {
                Group {
                if trimmed.isEmpty {
                    Section {
                        EmptyStateView(
                            systemImage: "magnifyingglass",
                            title: "Search",
                            message: "Find signed apps by name or bundle ID, certificates by nickname or team, and apps in your sources."
                        )
                        .padding(.top, Space.x6)
                        .prismPlainRow()
                    }
                } else if apps.isEmpty && matchingCertificates.isEmpty && sourceApps.isEmpty {
                    Section {
                        VStack(spacing: Space.x2) {
                            Image(systemName: "magnifyingglass").font(.title2.weight(.light)).foregroundStyle(Prism.ink3)
                            Text("No results for \u{201C}\(query)\u{201D}.")
                                .font(.subheadline)
                                .foregroundStyle(Prism.ink2)
                        }
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, Space.x8)
                        .prismPlainRow()
                    }
                } else {
                    if !apps.isEmpty {
                        Section {
                            ForEach(apps) { app in
                                NavigationLink(value: Route.app(app.id)) {
                                    HStack(spacing: Space.x3) {
                                        PrismLitIcon(id: app.id, image: signedApps.icons[app.id], name: app.name, size: 40)
                                        VStack(alignment: .leading, spacing: 2) {
                                            Text(app.name).font(.body.weight(.medium)).foregroundStyle(Prism.ink).lineLimit(1)
                                            Text(app.bundleID).font(Prism.Typeface.footnote).foregroundStyle(Prism.ink2).identifierText()
                                        }
                                        Spacer(minLength: Space.x2)
                                        PrismValidity(days: Self.days(app.expiresAt), warnBelow: CertificateStatus.warningThresholdDays)
                                    }
                                    .frame(minHeight: 52)
                                }
                                .prismSourceRow()
                            }
                        } header: {
                            SectionHeader("Signed apps")
                        }
                    }
                    if !sourceApps.isEmpty {
                        Section {
                            ForEach(sourceApps) { entry in
                                NavigationLink(value: Route.sourceApp(entry.repo.id, entry.app.id)) {
                                    SourceAppRow(repo: entry.repo, app: entry.app, showsSource: true)
                                }
                                .prismSourceRow()
                            }
                        } header: {
                            SectionHeader("In your sources")
                        }
                    }
                    if !matchingCertificates.isEmpty {
                        Section {
                            ForEach(matchingCertificates) { certificate in
                                NavigationLink(value: Route.certificate(certificate.id)) {
                                    HStack(spacing: Space.x3) {
                                        PrismSealTile(side: 36)
                                        VStack(alignment: .leading, spacing: 2) {
                                            Text(certificate.displayName).font(.body.weight(.medium)).foregroundStyle(Prism.ink)
                                                .identifierText(minimumScale: 0.85)
                                            Text(certificate.profile?.teamName ?? "Unknown team")
                                                .font(Prism.Typeface.footnote).foregroundStyle(Prism.ink2)
                                        }
                                        Spacer(minLength: Space.x2)
                                        PrismValidity(days: Self.days(certificate.expirationDate), warnBelow: CertificateStatus.warningThresholdDays)
                                    }
                                    .frame(minHeight: 52)
                                }
                                .prismSourceRow()
                            }
                        } header: {
                            SectionHeader("Certificates")
                        }
                    }
                }
                }
            }
            .listStyle(.insetGrouped)
            .scrollContentBackground(.hidden)
            .background(PrismGround())
            .animation(PrismMotion.animation(.listEdit, reduceMotion: reduceMotion), value: trimmed.isEmpty)
            .navigationTitle("Search")
            .searchable(text: $query, prompt: "Apps, certificates and sources")
            .onChange(of: query) { sourceSearch.query = $0 }
            .onReceive(repositories.$repositories) { list in
                sourceSearch.update(list.flatMap { repo in repo.apps.map { SourceEntry(repo: repo, app: $0) } })
            }
            .navigationDestination(for: Route.self) { route in
                // (Search results push without a zoom: the list rows are not shared elements.)
                switch route {
                case .app(let id): SignedAppDetailView(appID: id)
                case .certificate(let id): CertificateDetailView(certificateID: id)
                case .sourceApp(let repoID, let appID): SourceAppDetailView(repoID: repoID, appID: appID)
                }
            }
        }
    }

    /// Whole days left, −1 once expired (PrismValidity).
    static func days(_ date: Date?) -> Int? {
        guard let date else { return nil }
        if date < Date() { return -1 }
        return max(0, Int(ceil(date.timeIntervalSinceNow / 86_400)))
    }
}

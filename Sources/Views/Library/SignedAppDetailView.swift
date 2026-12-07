import SwiftUI

struct SignedAppDetailView: View {
    let appID: UUID

    @EnvironmentObject private var signedApps: SignedAppsStore
    @EnvironmentObject private var queue: SigningQueue
    @EnvironmentObject private var certificates: CertificateStore
    @EnvironmentObject private var toasts: ToastCenter
    @Environment(\.dismiss) private var dismiss
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    @State private var showInstall = false
    /// Delete tapped: the page fades a little while it pops back to the list.
    @State private var leaving = false
    /// Shareable copy of this app's signing log (apps signed before logs were saved have none).
    @State private var signingLog: URL?
    @State private var appeared = false

    private var app: SignedApp? { signedApps.apps.first { $0.id == appID } }

    var body: some View {
        Group {
            if let app {
                content(app)
            } else {
                EmptyStateView(systemImage: "trash", title: "App removed", message: "This signed app no longer exists.")
                    .frame(maxHeight: .infinity)
            }
        }
        .background(PrismGround())
        .navigationTitle(app?.name ?? "App")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            if let app {
                ToolbarItem(placement: .navigationBarTrailing) {
                    Menu {
                        Button { showInstall = true } label: { Label("Install", systemImage: "arrow.down.to.line") }
                        Button { resign(app) } label: { Label("Re-sign", systemImage: "checkmark.seal") }
                        Button {
                            UIPasteboard.general.string = app.bundleID
                            Haptics.selection()
                            toasts.show("Bundle ID copied", kind: .success)
                        } label: { Label("Copy Bundle ID", systemImage: "doc.on.doc") }
                        Button(role: .destructive) { deleteNow(app) } label: { Label("Delete App", systemImage: "trash") }
                    } label: {
                        Image(systemName: "ellipsis").glassIconButton()
                    }
                    .accessibilityLabel("More")
                }
            }
        }
        .onAppear {
            withAnimation(PrismMotion.animation(.sheetContent, reduceMotion: reduceMotion)) { appeared = true }
            if let app {
                signingLog = SigningLogStore.shareableCopy(of: SigningLogStore.url(forSignedApp: app.id), appName: app.name)
            }
        }
    }

    private func expiryPill(_ app: SignedApp) -> some View {
        let status = app.status()
        let text: String
        let glyph: String?
        switch status {
        case .valid(let days): text = "\(days) days left"; glyph = nil
        case .expiringSoon(let days): text = days <= 0 ? "Expires today" : "Expires in \(days) day\(days == 1 ? "" : "s")"; glyph = "clock"
        case .expired: text = "Expired"; glyph = "xmark"
        case .unknown: text = "Expiry unknown"; glyph = "questionmark"
        }
        return PrismStatusPill(text: text, tone: PrismTone(status), systemImage: glyph)
    }

    /// PrismF-AppDetail: the lit icon, name, version · size, the expiry pill; Install · Re-sign ·
    /// Share; the details group; Share Signing Log and Delete App.
    private func content(_ app: SignedApp) -> some View {
        ScrollView {
            VStack(alignment: .leading, spacing: Space.x5) {
                VStack(spacing: Space.x2) {
                    PrismLitIcon(id: app.id, image: signedApps.icons[app.id], name: app.name, size: 96)
                        .scaleEffect(appeared || reduceMotion ? 1 : 0.92)
                        .padding(.bottom, Space.x2)
                    Text(app.name)
                        .font(Prism.Typeface.title2.weight(.bold))
                        .tracking(-0.4)
                        .foregroundStyle(Prism.ink)
                        .multilineTextAlignment(.center)
                    Text("Version \(app.version) · \(app.size.byteString)")
                        .font(.subheadline)
                        .foregroundStyle(Prism.ink2)
                    expiryPill(app)
                        .padding(.top, Space.x1)
                }
                .frame(maxWidth: .infinity)
                .padding(.top, Space.x2)

                HStack(spacing: Space.x3) {
                    Button { showInstall = true } label: {
                        Label("Install", systemImage: "arrow.down.to.line").frame(maxWidth: .infinity)
                    }
                    .buttonStyle(.app(.primary))
                    Button { resign(app) } label: {
                        Label("Re-sign", systemImage: "checkmark.seal").frame(maxWidth: .infinity)
                    }
                    .buttonStyle(.app(.secondary))
                    ShareLink(item: signedApps.ipaURL(for: app)) {
                        Image(systemName: "square.and.arrow.up")
                            .font(.body.weight(.semibold))
                            .frame(width: AppButtonStyle.height, height: AppButtonStyle.height)
                            .prismGlass(in: Circle(), interactive: true)
                            .foregroundStyle(Prism.ink)
                    }
                    .buttonStyle(PressableButtonStyle(scale: 0.92))
                    .accessibilityLabel("Share IPA")
                }
                .opacity(appeared ? 1 : 0)

                VStack(alignment: .leading, spacing: Space.x2) {
                    SectionHeader("Details")
                    PrismGroup(cornerRadius: 24) {
                        detailRow("Bundle ID", app.bundleID, monospaced: true)
                        PrismHairline(inset: Space.x4)
                        detailRow("Signed with", Certificate.friendlyName(app.certificateName))
                        PrismHairline(inset: Space.x4)
                        detailRow("Signed on", app.signedAt.formatted(date: .abbreviated, time: .shortened))
                        if let expires = app.expiresAt {
                            PrismHairline(inset: Space.x4)
                            detailRow("App expires", expires.shortDate)
                        }
                        PrismHairline(inset: Space.x4)
                        detailRow("Size", app.size.byteString)
                    }
                }
                .opacity(appeared ? 1 : 0)
                .offset(y: appeared || reduceMotion ? 0 : 10)

                PrismGroup(cornerRadius: 24) {
                    if let signingLog {
                        ShareLink(item: signingLog) {
                            HStack {
                                Text("Share Signing Log").font(.body.weight(.medium)).foregroundStyle(Prism.ink)
                                Spacer()
                                PrismChevron()
                            }
                            .padding(.horizontal, Space.x4)
                            .frame(minHeight: 52)
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(RowPressStyle())
                        PrismHairline(inset: Space.x4)
                    }
                    Button { deleteNow(app) } label: {
                        HStack {
                            Text("Delete App").font(.body.weight(.medium)).foregroundStyle(Prism.bad)
                            Spacer()
                        }
                        .padding(.horizontal, Space.x4)
                        .frame(minHeight: 52)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(RowPressStyle())
                }
                .opacity(appeared ? 1 : 0)
            }
            .padding(.horizontal, Prism.Metrics.margin)
            .padding(.bottom, Space.x8)
        }
        .sheet(isPresented: $showInstall) {
            InstallSheet(app: app).sheetChrome()
        }
        .opacity(leaving ? 0.6 : 1)
        .allowsHitTesting(!leaving)
    }

    private func detailRow(_ label: String, _ value: String, monospaced: Bool = false) -> some View {
        HStack(spacing: Space.x3) {
            Text(label).font(.body.weight(.medium)).foregroundStyle(Prism.ink)
            Spacer(minLength: Space.x2)
            Text(value)
                .font(monospaced ? .system(.subheadline, design: .monospaced) : .body)
                .foregroundStyle(Prism.ink2)
                .identifierText(minimumScale: 0.8)
                .textSelection(.enabled)
        }
        .padding(.horizontal, Space.x4)
        .frame(minHeight: 52)
        .accessibilityElement(children: .combine)
    }

    /// No confirmation: pop back to the list first (normal transition, Back stays visible), then the
    /// list plays the shared row animation and removes the app. Falls back to a plain removal if
    /// no list shows it.
    private func deleteNow(_ app: SignedApp) {
        guard !leaving else { return }
        withAnimation(.easeOut(duration: 0.2)) { leaving = true }
        dismiss()
        let store = signedApps
        let toastCenter = toasts
        RowDeleteRequests.shared.request(app.id) {
            withAnimation(DeleteMotion.collapse) {
                LibraryView.deleteWithUndo(app, signedApps: store, toasts: toastCenter)
            }
        }
    }

    private func resign(_ app: SignedApp) {
        guard let active = certificates.active else {
            toasts.show("Add a certificate first.", kind: .warning)
            return
        }
        queue.enqueueResign(app, certificateID: active.id)
        toasts.show("Re-signing \(app.name) with \(active.displayName)", kind: .info)
        dismiss()
    }
}

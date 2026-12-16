import SwiftUI

/// One signed app: its own cover, the days it has left, the certificate that gives them, and what can
/// be done with it. The date decides which key leads.
struct SignedAppDetailView: View {
    let appID: UUID

    @EnvironmentObject private var signedApps: SignedAppsStore
    @EnvironmentObject private var queue: SigningQueue
    @EnvironmentObject private var certificates: CertificateStore
    @EnvironmentObject private var toasts: ToastCenter
    @EnvironmentObject private var router: TabRouter
    @Environment(\.dismiss) private var dismiss
    @Environment(\.dynamicTypeSize) private var typeSize

    @State private var showInstall = false
    /// Delete tapped: the page fades a little while it closes.
    @State private var leaving = false
    /// Shareable copy of this app's signing log. Apps signed before logs were saved have none.
    @State private var signingLog: URL?

    private var app: SignedApp? { signedApps.apps.first { $0.id == appID } }

    var body: some View {
        if let app {
            PrismScreen(app.name, style: .cover) {
                cover(app)
            } content: {
                content(app)
            }
            .toolbar {
                ToolbarItemGroup(placement: .primaryAction) {
                    ShareLink(item: signedApps.ipaURL(for: app)) { Image(systemName: "square.and.arrow.up") }
                        .accessibilityLabel("Share IPA")
                    Menu {
                        Button { showInstall = true } label: { Label("Install", systemImage: "arrow.down.to.line") }
                        Button { resign(app) } label: { Label("Re-sign", systemImage: "arrow.clockwise") }
                        Button { copyBundleID(app) } label: { Label("Copy Bundle ID", systemImage: "doc.on.doc") }
                        Button(role: .destructive) { deleteNow(app) } label: { Label("Delete App", systemImage: "trash") }
                    } label: {
                        Image(systemName: "ellipsis")
                    }
                    .accessibilityLabel("More")
                }
            }
            .sheet(isPresented: $showInstall) { InstallSheet(app: app).sheetChrome() }
            .opacity(leaving ? 0.6 : 1)
            .allowsHitTesting(!leaving)
            .task(id: app.id) {
                signingLog = SigningLogStore.shareableCopy(of: SigningLogStore.url(forSignedApp: app.id), appName: app.name)
            }
        } else {
            PrismScreen("App", style: .inline) {
                PrismStatement("This app isn\u{2019}t here any more", message: "It was deleted from this iPhone.") {
                    Button("Go Back") { dismiss() }.buttonStyle(.app(.secondary))
                }
                .padding(.top, Space.x6)
            }
        }
    }

    private func cover(_ app: SignedApp) -> some View {
        let layout = typeSize.isAccessibilitySize ? AnyLayout(VStackLayout(alignment: .leading, spacing: Space.x3))
                                                  : AnyLayout(HStackLayout(spacing: 14))
        return CoverView(name: app.name, icon: signedApps.icons[app.id], layout: .app) {
            layout {
                AppIconView(image: signedApps.icons[app.id], name: app.name, size: 64)
                CoverText(title: app.name, detail: "\(app.version), \(app.size.byteString)", role: app.name.count > 18 ? .name : .title)
            }
        }
    }

    private func content(_ app: SignedApp) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            life(app).padding(.top, 30)
            if let stops = app.expiresAt {
                LifeChannel(signed: app.signedAt, stops: stops, urgent: app.needsAttention()).padding(.top, Space.x5)
            }
            keys(app).prismEdge().padding(.top, 26)
            signedWith(app).padding(.top, Space.x5)
            PrismGroup {
                DetailRow("Bundle ID", app.bundleID, identifier: true)
                if let signingLog {
                    ShareLink(item: signingLog) {
                        PrismRow("Share signing log") {
                            Image(systemName: "square.and.arrow.up").foregroundStyle(Prism.ink2)
                        }
                    }
                    .buttonStyle(RowPressStyle())
                }
                Button { deleteNow(app) } label: { PrismRow("Delete App", tint: Prism.bad) }
                    .buttonStyle(RowPressStyle())
            }
            .padding(.top, Space.x3)
        }
    }

    @ViewBuilder
    private func life(_ app: SignedApp) -> some View {
        if app.isExpired() {
            PrismReadout(figure: "0", title: "days left", detail: "Stopped opening \(app.expiresAt?.longDate ?? "")", tone: .bad)
        } else if let days = app.daysLeft(), let expires = app.expiresAt {
            let urgent = app.needsAttention()
            PrismReadout(figure: "\(days)", title: days == 1 ? "day left" : "days left",
                         detail: urgent ? "Stops opening \(expires.formatted(.dateTime.weekday(.wide).month(.wide).day()))" : "Opens until \(expires.longDate)",
                         tone: urgent ? .warn : .neutral)
        } else {
            PrismStatement("No expiry date", message: "The certificate that signed this app didn\u{2019}t give one.")
        }
    }

    private func keys(_ app: SignedApp) -> some View {
        let urgent = app.needsAttention()
        let install = Button { showInstall = true } label: { Label("Install", systemImage: "arrow.down.to.line") }
        let again = Button { resign(app) } label: { Label("Re-sign", systemImage: "arrow.clockwise") }
        return KeyPair {
            if urgent { again.buttonStyle(.app(.primary)) } else { install.buttonStyle(.app(.primary)) }
        } other: {
            if urgent { install.buttonStyle(.app(.secondary)) } else { again.buttonStyle(.app(.secondary)) }
        }
    }

    @ViewBuilder
    private func signedWith(_ app: SignedApp) -> some View {
        let when = "Signed \(app.signedAt.formatted(date: .long, time: .shortened))"
        if let certificate = certificates.certificates.first(where: { $0.id == app.certificateID }) {
            NavigationLink {
                CertificateDetailView(certificateID: certificate.id)
            } label: {
                CertificateRow(certificate, detail: when)
            }
            .buttonStyle(RowPressStyle())
            .accessibilityHint("Opens the certificate")
        } else {
            // The certificate was removed since; the app keeps its name.
            PrismRow(Certificate.friendlyName(app.certificateName), detail: when)
        }
    }

    private func copyBundleID(_ app: SignedApp) {
        UIPasteboard.general.string = app.bundleID
        toasts.show("Bundle ID copied", kind: .success)
    }

    /// No confirmation: pop back to the list first (normal transition, Back stays visible), then the
    /// list plays the shared row animation and removes the app. Falls back to a plain removal if
    /// no list shows it.
    private func deleteNow(_ app: SignedApp) {
        guard !leaving else { return }
        withAnimation(PrismMotion.animation(.appearance)) { leaving = true }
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
        router.follow(queue.enqueueResign(app, certificateID: active.id), in: queue)
        dismiss()
    }
}

import SwiftUI

/// One signed app: the days it has left on its line, the certificate that gives them, and what can be done
/// with it. The date decides which key leads.
struct SignedAppDetailView: View {
    let appID: UUID

    @EnvironmentObject private var signedApps: SignedAppsStore
    @EnvironmentObject private var queue: SigningQueue
    @EnvironmentObject private var certificates: CertificateStore
    @EnvironmentObject private var toasts: ToastCenter
    @EnvironmentObject private var router: TabRouter
    @EnvironmentObject private var importer: ImportCoordinator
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
            PrismScreen(app.name, style: .named) { content(app) }
            .toolbar {
                ToolbarItemGroup(placement: .primaryAction) {
                    ShareLink(item: signedApps.ipaURL(for: app)) { Image(systemName: "square.and.arrow.up") }
                        .accessibilityLabel("Share IPA")
                    Menu {
                        Button { showInstall = true } label: { Label("Install", systemImage: "arrow.down.to.line") }
                        Button { resign(app) } label: { Label("Re-sign", systemImage: "arrow.trianglehead.2.clockwise") }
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

    private func content(_ app: SignedApp) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            heading(app).padding(.top, Space.x1)
            life(app).padding(.top, 18)
            keys(app).padding(.top, 14)
            signedWith(app).padding(.top, 26)
            PrismGroup("Information") {
                DetailRow("Bundle ID", app.bundleID, identifier: true)
                DetailRow("Signed", app.signedAt.formatted(date: .long, time: .shortened))
                DetailRow("Size", app.size.byteString)
            }
            .padding(.top, 26)
            PrismRows {
                ShareLink(item: signedApps.ipaURL(for: app)) { PrismRow("Share IPA", systemImage: "square.and.arrow.up") }
                    .buttonStyle(RowPressStyle())
                if let signingLog {
                    ShareLink(item: signingLog) { PrismRow("Share Signing Log", systemImage: "doc.text") }
                        .buttonStyle(RowPressStyle())
                }
            }
            .padding(.top, 22)
            PrismGroup(footer: "Removes the signed IPA from CertSigner. You can undo it for 5 seconds.") {
                Button { deleteNow(app) } label: { PrismRow("Delete App", tint: Prism.signal, systemImage: "trash") }
                    .buttonStyle(RowPressStyle())
            }
            .padding(.top, 22)
        }
    }

    private func heading(_ app: SignedApp) -> some View {
        let layout = typeSize.isAccessibilitySize ? AnyLayout(VStackLayout(alignment: .leading, spacing: Space.x3)) : AnyLayout(HStackLayout(spacing: Space.x4))
        return layout {
            AppIconView(image: signedApps.icons[app.id], name: app.name, size: 72)
            VStack(alignment: .leading, spacing: Space.x1) {
                Text(app.name).prismText(.name).foregroundStyle(Prism.ink).lineLimit(3).minimumScaleFactor(0.8).accessibilityAddTraits(.isHeader)
                Text("Version \(app.version) \u{00B7} \(app.size.byteString)").prismText(.detail).monospacedDigit().foregroundStyle(Prism.ink2)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func life(_ app: SignedApp) -> some View {
        VStack(alignment: .leading, spacing: Space.x3) {
            if app.isExpired() {
                HStack(alignment: .lastTextBaseline) {
                    Text("Stopped").prismText(.title).foregroundStyle(Prism.ink)
                    Spacer(minLength: Space.x3)
                    Text(app.expiresAt?.formatted(.dateTime.weekday(.wide).month(.abbreviated).day()) ?? "").prismText(.detail).foregroundStyle(Prism.ink2)
                }
            } else if let days = app.daysLeft(), let expires = app.expiresAt {
                PrismReadout(figure: "\(days)", unit: "day", title: days == 1 ? "day left" : "days left",
                             detail: "Opens until \(expires.formatted(.dateTime.weekday(.wide).month(.abbreviated).day().year()))",
                             tone: app.needsAttention() ? .signal : .neutral)
            } else {
                Text("No stop date").prismText(.heading).foregroundStyle(Prism.ink)
                Text("The certificate that signed this app didn\u{2019}t give one.").prismText(.detail).foregroundStyle(Prism.ink2)
            }
            if let stops = app.expiresAt { LifeLine(signed: app.signedAt, stops: stops).padding(.horizontal, -6) }
        }
        .padding(.horizontal, 18)
        .padding(.top, Space.x4)
        .padding(.bottom, Space.x2)
        .frame(maxWidth: .infinity, alignment: .leading)
        .prismTile()
    }

    private var run: SigningTask? { queue.tasks.first { $0.source == .signed(appID) } }

    @ViewBuilder
    private func keys(_ app: SignedApp) -> some View {
        let urgent = app.needsAttention()
        let install = Button { showInstall = true } label: { Label("Install", systemImage: "arrow.down.to.line") }
        if let run {
            KeyPair {
                install.buttonStyle(.app(.primary))
            } other: {
                Button("Show Signing") { router.signing = SigningRun(id: run.id) }.buttonStyle(.app(.secondary))
            }
        } else {
            let again = Button { resign(app) } label: { Label("Re-sign", systemImage: "arrow.trianglehead.2.clockwise") }
            KeyPair {
                if urgent { again.buttonStyle(.app(.primary)) } else { install.buttonStyle(.app(.primary)) }
            } other: {
                if urgent { install.buttonStyle(.app(.secondary)) } else { again.buttonStyle(.app(.secondary)) }
            }
        }
    }

    private func signedWith(_ app: SignedApp) -> some View {
        PrismGroup("Signed with") {
            if let certificate = certificates.certificates.first(where: { $0.id == app.certificateID }) {
                NavigationLink {
                    CertificateDetailView(certificateID: certificate.id)
                } label: {
                    CertificateRow(certificate, detail: certificate.validityLine, tone: certificate.validityTone, chipWidth: 96) { PrismChevron() }
                }
                .buttonStyle(RowPressStyle())
                .accessibilityHint("Opens the certificate")
            } else {
                // The certificate was removed since; the app keeps its name.
                PrismRow(Certificate.friendlyName(app.certificateName), detail: "No longer in CertSigner")
            }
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
        guard let active = certificates.active, active.canSign() else {
            return importer.needCertificate(for: .resign(app.id), reason: certificates.active?.problemLine, hasAnother: !certificates.signable.isEmpty)
        }
        router.follow(queue.enqueueResign(app, certificateID: active.id), in: queue)
        dismiss()
    }
}

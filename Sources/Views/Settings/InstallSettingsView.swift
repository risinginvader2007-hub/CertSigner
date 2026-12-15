import SwiftUI

/// How a signed app gets from CertSigner onto the Home Screen, and the server certificates for it.
struct InstallSettingsView: View {
    @EnvironmentObject private var serverCertificates: ServerCertificateStore
    @EnvironmentObject private var toasts: ToastCenter
    @AppStorage(SettingsKeys.installMethod) private var method: InstallMethod = .automatic
    @AppStorage(SettingsKeys.installPaleraFallback) private var paleraFallback = true
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        PrismScreen("Install", style: .inline) {
            VStack(alignment: .leading, spacing: 30) {
                methodChoice
                PrismGroup("Public certificate",
                           footer: "backloop.dev points to this iPhone and publishes a trusted certificate for it. It\u{2019}s free, run by someone else, and can lapse.") {
                    if let certificate = serverCertificates.backloop { serverRow(certificate) } else { PrismRow("backloop.dev", value: "Not downloaded") }
                    Button { Task { await refresh() } } label: {
                        PrismRow(serverCertificates.backloop == nil ? "Download it" : "Update it") {
                            if serverCertificates.isRefreshing {
                                StageCheck(state: .now).accessibilityLabel("Updating")
                            } else {
                                Image(systemName: "arrow.down").foregroundStyle(Prism.ink2).accessibilityHidden(true)
                            }
                        }
                    }
                    .buttonStyle(RowPressStyle())
                    .disabled(serverCertificates.isRefreshing)
                }
                PrismGroup("Your own domain",
                           footer: "The most dependable way: a hostname you own that points to 127.0.0.1, with a trusted certificate. It\u{2019}s used before backloop.dev while it\u{2019}s valid.") {
                    if let custom = serverCertificates.custom { serverRow(custom) }
                    NavigationLink { CustomServerCertificateView() } label: {
                        PrismRow(serverCertificates.custom == nil ? "Add my certificate" : "Replace my certificate") { PrismChevron() }
                    }
                    .buttonStyle(RowPressStyle())
                    if serverCertificates.custom != nil {
                        Button {
                            serverCertificates.removeCustom()
                            toasts.show("Your server certificate was removed", kind: .success)
                        } label: {
                            PrismRow("Remove my certificate", tint: Prism.bad)
                        }
                        .buttonStyle(RowPressStyle())
                    }
                }
                PrismGroup("If iOS says \u{201C}Unable to Install\u{201D}") {
                    PrismRow("This iPhone isn\u{2019}t in the profile", detail: "Check its UDID in Settings, Diagnostics.")
                    PrismRow("The certificate was revoked or expired", detail: "Sign the app again with another one.")
                    PrismRow("Another team\u{2019}s copy is installed", detail: "Delete the app with the same bundle ID first.")
                    PrismRow("There isn\u{2019}t enough free storage")
                }
            }
            .padding(.top, Space.x5)
        }
    }

    private var methodChoice: some View {
        VStack(alignment: .leading, spacing: 9) {
            SlidingSegmentedControl(selection: $method, options: InstallMethod.allCases.map { .init(value: $0, title: $0.shortTitle) },
                                    accessibilityTitle: "Install method")
                .prismEdge()
            Text(method.detail)
                .prismText(.detail)
                .foregroundStyle(Prism.ink2)
                .fixedSize(horizontal: false, vertical: true)
                .id(method)
                .transition(.opacity)
            if method != .localHTTPS {
                Toggle(isOn: $paleraFallback) {
                    SettingLabel("Fall back to Fully Local", "When api.palera.in doesn\u{2019}t answer, a server certificate is used instead.")
                }
                .frame(minHeight: 58)
                .transition(.opacity)
            }
        }
        .animation(PrismMotion.animation(.selection, reduceMotion: reduceMotion), value: method)
    }

    private func refresh() async {
        do {
            let info = try await serverCertificates.refreshBackloop()
            toasts.show("Certificate valid until \(info.notAfter?.shortDate ?? "?")", kind: .success)
        } catch {
            toasts.show(error.localizedDescription, kind: .error)
        }
    }

    private func serverRow(_ certificate: ServerCertificate) -> some View {
        let valid = certificate.isValid()
        return PrismRow(certificate.hostname, detail: certificate.notAfter.map { "\(valid ? "Until" : "Ended") \($0.longDate)" }) {
            Text(valid ? "Valid" : "Expired").prismText(.row).foregroundStyle(valid ? Prism.ok : Prism.bad)
        }
        .accessibilityElement(children: .combine)
    }
}

struct CustomServerCertificateView: View {
    private enum Pick { case certificate, key }

    @EnvironmentObject private var serverCertificates: ServerCertificateStore
    @EnvironmentObject private var toasts: ToastCenter
    @Environment(\.dismiss) private var dismiss

    @State private var hostname = ""
    @State private var certificatePEM: String?
    @State private var keyPEM: String?
    @State private var certificateName = ""
    @State private var keyName = ""
    @State private var pick: Pick = .certificate
    @State private var showPicker = false
    @State private var errorMessage: String?
    @State private var shakes = 0

    @FocusState private var focused: Bool

    var body: some View {
        PrismScreen("My certificate", style: .inline) {
            VStack(alignment: .leading, spacing: 0) {
                Text("Hostname").prismText(.group).foregroundStyle(Prism.ink2).padding(.bottom, 6).accessibilityHidden(true)
                TextField("install.example.com", text: $hostname)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                    .keyboardType(.URL)
                    .focused($focused)
                    .prismField(focused: focused)
                    .prismEdge()
                    .accessibilityLabel("Hostname")
                Text("It has to point to 127.0.0.1 and be covered by the certificate.")
                    .prismText(.detail)
                    .foregroundStyle(Prism.ink2)
                    .padding(.top, Space.x2)
                PrismGroup("Files", footer: "fullchain.pem and privkey.pem from your certificate tool, the key without a password. They stay on this iPhone.") {
                    fileRow("Certificate chain", name: certificatePEM == nil ? nil : certificateName, kind: .certificate)
                    fileRow("Private key", name: keyPEM == nil ? nil : keyName, kind: .key)
                }
                .padding(.top, 30)
                if let errorMessage { PrismNote(text: errorMessage).padding(.top, Space.x4).transition(.opacity) }
            }
            .padding(.top, Space.x5)
        }
        .scrollDismissesKeyboard(.interactively)
        .prismBottomBar(on: Prism.groundSolid) {
            PrimaryButton(title: "Save Certificate") { save() }
                .disabled(certificatePEM == nil || keyPEM == nil || hostname.isEmpty)
                .refusal(shakes)
        }
        .sheet(isPresented: $showPicker) {
            DocumentPicker(
                contentTypes: [.item],
                onPick: { url in
                    showPicker = false
                    load(url)
                },
                onCancel: { showPicker = false }
            )
            .ignoresSafeArea()
        }
    }

    private func fileRow(_ title: String, name: String?, kind: Pick) -> some View {
        Button {
            pick = kind
            showPicker = true
        } label: {
            PrismRow(title, detail: name) {
                if name == nil {
                    Text("Choose").prismText(.body).foregroundStyle(Prism.ink2)
                } else {
                    Image(systemName: "checkmark").font(.footnote.weight(.bold)).foregroundStyle(Prism.ok).accessibilityLabel("Chosen")
                }
            }
        }
        .buttonStyle(RowPressStyle())
    }

    private func load(_ url: URL) {
        defer { try? FileManager.default.removeItem(at: url) }
        guard let text = try? String(contentsOf: url, encoding: .utf8), text.contains("-----BEGIN") else {
            fail("\(url.lastPathComponent) isn't a PEM text file.")
            return
        }
        errorMessage = nil
        switch pick {
        case .certificate:
            guard text.contains("BEGIN CERTIFICATE") else { fail("That file has no certificate in it."); return }
            certificatePEM = text
            certificateName = url.lastPathComponent
            if hostname.isEmpty,
               let leaf = TLSIdentityFactory.certificateBlocks(text).first,
               let commonName = DERCertificateParser.parse(leaf)?.commonName {
                hostname = commonName.hasPrefix("*.") ? "local." + commonName.dropFirst(2) : commonName
            }
        case .key:
            guard text.contains("PRIVATE KEY") else { fail("That file has no private key in it."); return }
            guard !text.contains("ENCRYPTED") else { fail("The key is password-protected. Export it unencrypted."); return }
            keyPEM = text
            keyName = url.lastPathComponent
        }
        Haptics.success()
    }

    private func save() {
        guard let certificatePEM, let keyPEM else { return }
        do {
            let info = try serverCertificates.importCustom(certificatePEM: certificatePEM, keyPEM: keyPEM, hostname: hostname)
            toasts.show("Saved: \(info.hostname), valid until \(info.notAfter?.shortDate ?? "?")", kind: .success)
            dismiss()
        } catch {
            fail(error.localizedDescription)
        }
    }

    private func fail(_ message: String) {
        errorMessage = message
        Haptics.error()
        shakes += 1
    }
}

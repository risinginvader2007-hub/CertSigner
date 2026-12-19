import SwiftUI

/// One certificate as a page of its own, where nothing on the screen before can become it: from Search,
/// Settings, an app's page, or a card further back in the stack.
struct CertificateDetailView: View {
    let certificateID: UUID

    @EnvironmentObject private var certificates: CertificateStore
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        PrismScreen("Certificate", style: .inline) {
            if let certificate = certificates.certificates.first(where: { $0.id == certificateID }) {
                PrismLiveCertificate(face: CertificateFace(certificate))
                    .prismEdge()
                    .padding(.top, PrismPageArea.certificateTop)
            }
            CertificateDetails(certificateID: certificateID) { dismiss() }
        }
    }
}

/// What a certificate signs, where it works, how long it lasts, and everything inside it one level
/// down. It stands under the certificate, on its own page or opened in place (`CertificateStage`).
struct CertificateDetails: View {
    let certificateID: UUID
    /// False while the page is on its way out: its menu leaves the bar at once.
    var isShowing = true
    let onClose: () -> Void

    @EnvironmentObject private var certificates: CertificateStore
    @EnvironmentObject private var signedApps: SignedAppsStore
    @EnvironmentObject private var library: LibraryStore
    @EnvironmentObject private var importer: ImportCoordinator
    @EnvironmentObject private var toasts: ToastCenter
    @EnvironmentObject private var router: TabRouter
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @AppStorage(SettingsKeys.deviceUDID) private var udid = ""

    @State private var showRename = false
    @State private var showPassword = false
    @State private var confirmingRemove = false
    @State private var showPicker = false
    @State private var leaving = false
    @State private var draft = ""

    private var certificate: Certificate? {
        certificates.certificates.first { $0.id == certificateID }
    }

    var body: some View {
        Group {
            if let certificate {
                content(certificate)
            } else {
                PrismStatement("This certificate isn\u{2019}t here any more", message: "It was removed from this iPhone.") {
                    Button("Go Back") { onClose() }.buttonStyle(.app(.secondary))
                }
                .padding(.top, Space.x6)
            }
        }
        .toolbar {
            if let certificate, isShowing {
                ToolbarItem(placement: .primaryAction) { moreMenu(certificate) }
            }
        }
    }

    private func moreMenu(_ certificate: Certificate) -> some View {
        Menu {
            if certificate.id != certificates.activeID {
                Button {
                    makeActive(certificate)
                } label: {
                    Label("Sign with This One", systemImage: "checkmark.seal")
                }
            }
            Button {
                draft = certificate.nickname
                showRename = true
            } label: {
                Label("Rename", systemImage: "pencil")
            }
            Button {
                showPassword = true
            } label: {
                Label("Change Password", systemImage: "lock.rotation")
            }
            Button(role: .destructive) {
                confirmingRemove = true
            } label: {
                Label("Remove Certificate", systemImage: "trash")
            }
        } label: {
            Image(systemName: "ellipsis")
        }
        .accessibilityLabel("More")
    }

    private func content(_ certificate: Certificate) -> some View {
        let isActive = certificate.id == certificates.activeID
        return VStack(alignment: .leading, spacing: 0) {
            KeyPair(weights: (1, 1)) {
                // For this one app. What every other app is signed with changes only with "Make Active".
                PrimaryButton(title: "Sign an App") { showPicker = true }
                .disabled(certificate.status() == .expired)
            } other: {
                if !isActive {
                    Button("Make Active") { makeActive(certificate) }.buttonStyle(.app(.secondary))
                }
            }
            .prismEdge()
            .padding(.top, 26)
            PrismFacts(facts: facts(certificate)).padding(.top, Space.x8)
            links(certificate).padding(.top, Space.x6)
            HStack {
                Button("Rename") {
                    draft = certificate.nickname
                    showRename = true
                }
                .buttonStyle(.app(.text))
                Spacer(minLength: Space.x4)
                Button("Remove Certificate") { confirmingRemove = true }
                    .buttonStyle(.app(.destructiveText))
            }
            .padding(.top, Space.x6)
        }
        .animation(PrismMotion.animation(.selection, reduceMotion: reduceMotion), value: isActive)
        .alert("Rename Certificate", isPresented: $showRename) {
            TextField("Name", text: $draft)
            Button("Save") {
                certificates.rename(certificate.id, to: draft)
                Haptics.success()
            }
            Button("Cancel", role: .cancel) {}
        }
        .modifier(ChangePasswordAlert(certificateID: certificate.id, shown: $showPassword))
        .alert("Remove \u{201C}\(certificate.displayName)\u{201D}?", isPresented: $confirmingRemove) {
            Button("Cancel", role: .cancel) {}
            Button("Remove", role: .destructive) { deleteNow() }
        } message: {
            Text("The certificate and its saved password are deleted from this iPhone. Apps already signed keep working until they expire.")
        }
        .sheet(isPresented: $showPicker) {
            DocumentPicker(
                contentTypes: [.item],
                onPick: { url in
                    showPicker = false
                    Task {
                        await importer.importIPA(from: url, name: url.lastPathComponent, moveSource: true, quickSign: false,
                                                 certificateID: certificate.id, library: library, toasts: toasts)
                    }
                },
                onCancel: { showPicker = false }
            )
            .ignoresSafeArea()
        }
        .opacity(leaving ? 0.6 : 1)
        .allowsHitTesting(!leaving)
    }

    private func makeActive(_ certificate: Certificate) {
        guard certificates.activateFromUI(certificate.id) else { return }
        toasts.show("\(certificate.displayName) signs your apps now", kind: .success)
    }

    /// Closes this page first; then the list plays the shared row animation and runs the unchanged
    /// delete. Falls back to a plain delete if no list shows it.
    private func deleteNow() {
        guard let certificate, !leaving else { return }
        withAnimation(PrismMotion.animation(.appearance)) { leaving = true }
        onClose()
        let store = certificates
        let toastCenter = toasts
        let id = certificate.id
        let name = certificate.displayName
        RowDeleteRequests.shared.request(id) {
            guard withAnimation(DeleteMotion.collapse, { store.delete(id) }) else { return }
            toastCenter.show("Removed \(name)", kind: .success)
        }
    }

    // MARK: Facts

    private func facts(_ certificate: Certificate) -> [PrismFact] {
        let profile = certificate.profile
        let signed = signedApps.apps.filter { $0.certificateID == certificate.id }.count
        let device = thisIPhone(profile)
        return [
            PrismFact(label: "This iPhone", value: device.text, good: device.tone == .ok, tone: device.tone),
            PrismFact(label: "Devices", value: profile.map { $0.provisionsAllDevices ? "All" : "\($0.devices.count)" } ?? "Unknown"),
            PrismFact(label: "App ID", value: profile.map { $0.isWildcard ? "Wildcard" : $0.bundleIDPattern } ?? "Profile unreadable",
                      tone: profile == nil ? .bad : nil),
            PrismFact(label: "Signed with it", value: "\(signed) \(signed == 1 ? "app" : "apps")"),
            PrismFact(label: "Password", value: certificate.hasPassword ? "In the Keychain" : "Missing", tone: certificate.hasPassword ? nil : .bad)
        ]
    }

    private func thisIPhone(_ profile: ProvisioningProfile?) -> (text: String, tone: PrismTone) {
        guard !udid.trimmingCharacters(in: .whitespaces).isEmpty else { return ("Add its UDID", .neutral) }
        guard let included = profile?.containsDevice(udid) else { return ("Unknown", .neutral) }
        return included ? ("In the profile", .ok) : ("Not in the profile", .bad)
    }

    /// "aps-environment" → "Push", "com.apple.security.application-groups" → "App Groups".
    static func friendly(_ key: String) -> String {
        switch key {
        case "aps-environment": return "Push"
        case "com.apple.security.application-groups": return "App Groups"
        case "keychain-access-groups": return "Keychain"
        case "com.apple.developer.associated-domains": return "Domains"
        case "com.apple.developer.icloud-services", "com.apple.developer.icloud-container-identifiers": return "iCloud"
        case "get-task-allow": return "Debugging"
        case "com.apple.developer.team-identifier": return "Team"
        case "application-identifier": return "App ID"
        default:
            let last = key.split(separator: ".").last.map(String.init) ?? key
            return last.replacingOccurrences(of: "-", with: " ").capitalized
        }
    }

    // MARK: One level down

    private func links(_ certificate: Certificate) -> some View {
        PrismGroup {
            if let profile = certificate.profile {
                NavigationLink {
                    EntitlementsListView(items: profile.sortedEntitlements)
                } label: {
                    PrismRow("Entitlements", value: "\(profile.sortedEntitlements.count)", opens: true)
                }
            }
            NavigationLink {
                page("Provisioning Profile") { profileSection(certificate.profile) }
            } label: {
                PrismRow("Provisioning profile") { PrismChevron() }
            }
            NavigationLink {
                page("Signing Certificate") { signingSection(certificate) }
            } label: {
                PrismRow("Signing certificate") { PrismChevron() }
            }
            NavigationLink {
                page("Devices") { devicesSection(certificate.profile) }
            } label: {
                PrismRow("Devices") { PrismChevron() }
            }
        }
        .buttonStyle(RowPressStyle())
    }

    private func page<Content: View>(_ title: String, @ViewBuilder content: () -> Content) -> some View {
        let built = content()
        return PrismScreen(title, style: .inline) {
            VStack(alignment: .leading, spacing: Space.x7) { built }.padding(.top, Space.x4)
        }
    }

    @ViewBuilder
    private func profileSection(_ profile: ProvisioningProfile?) -> some View {
        if let profile {
            PrismGroup {
                DetailRow("Name", profile.name)
                DetailRow("Type", profile.type.rawValue)
                DetailRow("Team ID", profile.teamID, identifier: true)
                DetailRow("App ID", profile.bundleIDPattern, identifier: true)
                if !profile.appIDName.isEmpty { DetailRow("App ID name", profile.appIDName) }
                if let created = profile.creationDate { DetailRow("Created", created.shortDate) }
                if let expires = profile.expirationDate { DetailRow("Expires", expires.shortDate) }
                DetailRow("UUID", profile.uuid, identifier: true)
            }
            PrismGroup("Raw data") { ProfileRawDataView(profile: profile) }
        } else {
            PrismNote(text: "The provisioning profile couldn\u{2019}t be read.")
        }
    }

    @ViewBuilder
    private func signingSection(_ certificate: Certificate) -> some View {
        let summary = certificate.record.signingCertificate
        if summary == nil {
            PrismNote(text: "iOS couldn\u{2019}t open the .p12 with the saved password, so its details aren\u{2019}t available.", tone: .warn)
        }
        PrismGroup {
            if let name = summary?.commonName { DetailRow("Name", name) }
            if let unit = summary?.organizationalUnit { DetailRow("Team", unit, identifier: true) }
            if let notAfter = summary?.notAfter { DetailRow("Expires", notAfter.shortDate) }
            if let matches = certificate.record.matchesProfile {
                PrismRow("Matches the profile") {
                    Label(matches ? "Yes" : "No", systemImage: matches ? "checkmark" : "xmark")
                        .prismText(.row)
                        .foregroundStyle(matches ? Prism.ok : Prism.bad)
                }
            }
            PrismRow("Password") {
                Text(certificate.hasPassword ? "In the Keychain" : "Missing")
                    .prismText(.body)
                    .foregroundStyle(certificate.hasPassword ? Prism.ink2 : Prism.bad)
            }
        }
        ChangePasswordKey(certificateID: certificate.id).prismEdge()
    }

    @ViewBuilder
    private func devicesSection(_ profile: ProvisioningProfile?) -> some View {
        if udid.trimmingCharacters(in: .whitespaces).isEmpty {
            PrismStatement("Is this iPhone in it?", message: "iOS doesn\u{2019}t let apps read the device\u{2019}s UDID. Add it in Settings and CertSigner checks every profile for you.") {
                Button("Open Settings") { router.tab = .settings }.buttonStyle(.app(.secondary)).prismEdge()
            }
        } else if let included = profile?.containsDevice(udid) {
            if included {
                PrismStatement("This iPhone is covered",
                               message: profile?.provisionsAllDevices == true ? "An enterprise profile works on every device." : "Its UDID is listed in the profile.")
            } else {
                PrismStatement("This iPhone isn\u{2019}t covered",
                               message: "Apps signed with it won\u{2019}t install here. Register the UDID with whoever issued the certificate, then import the new profile.")
            }
        }
        if let profile, !profile.provisionsAllDevices {
            PrismGroup("\(profile.devices.count) \(profile.devices.count == 1 ? "device" : "devices")") {
                ForEach(profile.devices, id: \.self) { device in
                    let mine = !udid.isEmpty && ProvisioningProfile.normalize(device) == ProvisioningProfile.normalize(udid)
                    VStack(alignment: .leading, spacing: Space.hair) {
                        Text(device)
                            .prismText(.identifier)
                            .foregroundStyle(Prism.ink)
                            .textSelection(.enabled)
                        if mine { Text("This iPhone").prismText(.rowDetail).foregroundStyle(Prism.ok) }
                    }
                    .padding(.vertical, Space.x3)
                    .accessibilityElement(children: .combine)
                }
            }
        } else if profile == nil {
            PrismNote(text: "Can\u{2019}t check without a readable profile.")
        }
    }
}

/// Asks for the .p12's password on the page that wants it, so the question never belongs to a page
/// underneath. What is typed is dropped as soon as the alert closes.
private struct ChangePasswordAlert: ViewModifier {
    let certificateID: UUID
    @Binding var shown: Bool
    @State private var draft = ""
    @EnvironmentObject private var certificates: CertificateStore
    @EnvironmentObject private var toasts: ToastCenter

    func body(content: Content) -> some View {
        content
            .alert("Change Password", isPresented: $shown) {
                SecureField("Password of the .p12", text: $draft)
                Button("Save") { save(draft) }
                Button("Cancel", role: .cancel) {}
            } message: {
                Text("It\u{2019}s tried on the .p12 first, then kept in the Keychain.")
            }
            // The Save action above has its own copy by the time this runs.
            .onChange(of: shown) { draft = "" }
    }

    private func save(_ password: String) {
        Task {
            do {
                try await certificates.updatePassword(password, for: certificateID)
                toasts.show("Password updated", kind: .success)
            } catch {
                toasts.show(error.localizedDescription, kind: .error)
            }
        }
    }
}

private struct ChangePasswordKey: View {
    let certificateID: UUID
    @State private var asking = false

    var body: some View {
        Button("Change Password") { asking = true }
            .buttonStyle(.app(.secondary))
            .modifier(ChangePasswordAlert(certificateID: certificateID, shown: $asking))
    }
}

/// A label and its value; identifiers can be copied with a long press.
struct DetailRow: View {
    let label: String
    let value: String
    var identifier = false

    init(_ label: String, _ value: String, identifier: Bool = false) {
        self.label = label
        self.value = value
        self.identifier = identifier
    }

    var body: some View {
        // A long value gets its own line instead of being cut in the middle.
        ViewThatFits(in: .horizontal) {
            HStack(spacing: Space.x4) {
                name
                Spacer(minLength: 0)
                content.lineLimit(1)
            }
            .fixedSize(horizontal: false, vertical: true)
            VStack(alignment: .leading, spacing: 3) {
                name
                content.fixedSize(horizontal: false, vertical: true)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.vertical, Space.x3)
        }
        .frame(minHeight: Prism.Metrics.rowHeight)
        .contentShape(Rectangle())
        .contextMenu {
            Button {
                UIPasteboard.general.string = value
                Haptics.selection()
            } label: {
                Label("Copy", systemImage: "doc.on.doc")
            }
        }
        .accessibilityElement(children: .combine)
    }

    private var name: some View { Text(label).prismText(.body).foregroundStyle(Prism.ink).lineLimit(1) }
    private var content: some View {
        Text(value).prismText(identifier ? .identifier : .body).monospacedDigit().foregroundStyle(Prism.ink2)
    }
}

/// Every entitlement in the profile: a plain name, the real key and its value.
struct EntitlementsListView: View {
    let items: [KeyValue]

    var body: some View {
        PrismScreen("Entitlements", style: .inline) {
            if items.isEmpty {
                PrismStatement("No entitlements", message: "This profile doesn\u{2019}t grant any.").padding(.top, Space.x4)
            } else {
                PrismGroup {
                    ForEach(items) { item in
                        VStack(alignment: .leading, spacing: 3) {
                            Text(CertificateDetails.friendly(item.key)).prismText(.row).foregroundStyle(Prism.ink)
                            Group {
                                Text(item.key)
                                Text(item.value)
                            }
                            .font(.footnote.monospaced())
                            .foregroundStyle(Prism.ink2)
                            .textSelection(.enabled)
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(.vertical, Space.x3)
                    }
                }
                .padding(.top, Space.x2)
            }
        }
    }
}

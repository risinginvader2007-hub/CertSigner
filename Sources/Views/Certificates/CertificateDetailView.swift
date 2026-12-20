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
                    .padding(.top, PrismPageArea.certificateTop)
            }
            CertificateDetails(certificateID: certificateID) { dismiss() }
        }
    }
}

/// How a certificate stands, what can be done with it, how long it lasts, who it is, and everything
/// inside it one level down. It stands under the certificate, on its own page or opened in place (`CertificateStage`).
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
                ToolbarItem(placement: .primaryAction) { moreMenu(certificate).tint(Prism.ink) }
            }
        }
    }

    private func moreMenu(_ certificate: Certificate) -> some View {
        Menu {
            if certificate.id != certificates.activeID, certificate.canSign() {
                Button { if certificates.activateFromUI(certificate.id) { Haptics.selection() } } label: { Label("Make Default", systemImage: "checkmark.seal") }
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

    /// For this one app. What every other app is signed with changes only with "Make Default".
    private func keys(_ certificate: Certificate) -> some View {
        HStack(spacing: Space.x3) {
            if certificate.canSign() {
                let isDefault = certificate.id == certificates.activeID
                Button { showPicker = true } label: { Label(isDefault ? "Sign an App" : "Sign an App with It", systemImage: "scribble") }
                    .buttonStyle(.app(.primary))
                    .accessibilityHint(isDefault ? "Opens Files to choose an IPA" : "Only for this app. The default stays \(certificates.active?.displayName ?? "what it is")")
            } else {
                Button { importer.showCertificateImport = true } label: { Label("Replace Certificate", systemImage: "plus") }.buttonStyle(.app(.primary))
            }
            if certificate.profile != nil {
                ShareLink(item: certificates.profileURL(for: certificate.id)) { Image(systemName: "square.and.arrow.up") }
                    .buttonStyle(.app(.secondary))
                    .fixedSize(horizontal: true, vertical: false)
                    .frame(minWidth: 64)
                    .accessibilityLabel("Share provisioning profile")
            }
        }
    }

    private func content(_ certificate: Certificate) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            CertificateStatusLine(certificate: certificate).padding(.top, Space.x2)
            keys(certificate).padding(.top, Space.x2)
            validity(certificate).padding(.top, 26)
            identity(certificate).padding(.top, 26)
            links(certificate).padding(.top, 22)
            PrismRows {
                Button {
                    draft = certificate.nickname
                    showRename = true
                } label: {
                    PrismRow("Rename")
                }
                Button { confirmingRemove = true } label: { PrismRow("Remove Certificate", tint: Prism.signal) }
            }
            .buttonStyle(RowPressStyle())
            .padding(.top, 22)
        }
        .animation(PrismMotion.animation(.selection, reduceMotion: reduceMotion), value: certificates.activeID)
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

    // MARK: Validity

    private func validity(_ certificate: Certificate) -> some View {
        let profile = certificate.profile, issued = certificate.issued, until = certificate.record.signingCertificate?.notAfter ?? certificate.expirationDate
        return VStack(alignment: .leading, spacing: 0) {
            PrismGroupTitle("Validity", note: profile?.type.rawValue)
            VStack(alignment: .leading, spacing: Space.x3) {
                if certificate.status() == .expired {
                    HStack(alignment: .lastTextBaseline) {
                        Text("Expired").prismText(.title).foregroundStyle(Prism.ink)
                        Spacer(minLength: Space.x3)
                        Text(certificate.expirationDate?.longDate ?? "").prismText(.detail).foregroundStyle(Prism.ink2)
                    }
                } else if let days = certificate.daysLeft {
                    PrismReadout(figure: "\(days)", unit: "day", title: days == 1 ? "day left" : "days left",
                                 note: issued.flatMap { issued in until.map { "of \(Calendar.current.dateComponents([.day], from: issued, to: $0).day ?? 0)" } },
                                 tone: certificate.validityTone == .signal ? .signal : .neutral)
                } else {
                    Text("No expiry date").prismText(.heading).foregroundStyle(Prism.ink)
                }
                if let issued, let until { LifeLine(signed: issued, stops: until, start: "Issued", isCertificate: true).padding(.horizontal, -6) }
                if let ends = profile?.expirationDate, let until, ends.addingTimeInterval(86_400) < until {
                    Text(ends < Date() ? "The profile expired on \(ends.longDate): nothing can be signed with it." : "The profile ends earlier, on \(ends.longDate): apps signed now stop then.")
                        .prismText(.detail).foregroundStyle(Prism.ink2).fixedSize(horizontal: false, vertical: true)
                }
            }
            .padding(.horizontal, 18)
            .padding(.top, 18)
            .padding(.bottom, 14)
            .frame(maxWidth: .infinity, alignment: .leading)
            .prismTile()
        }
    }

    // MARK: Identity

    private func identity(_ certificate: Certificate) -> some View {
        let profile = certificate.profile, summary = certificate.record.signingCertificate, device = thisIPhone(profile)
        return PrismGroup("Identity") {
            if let hex = summary?.fingerprint { CertificateFingerprint(hex: hex) }
            if let team = profile?.teamID ?? summary?.organizationalUnit { DetailRow("Team ID", team, identifier: true) }
            DetailRow("App ID", profile?.bundleIDPattern ?? "The profile can\u{2019}t be read", identifier: profile != nil)
            if let serial = summary?.serial { DetailRow("Serial", serial, identifier: true) }
            DetailRow("Profile ends", profile == nil ? "Can\u{2019}t be read" : profile?.expirationDate?.longDate ?? "No date")
            if certificate.record.matchesProfile != true {
                DetailRow("In the profile", certificate.record.matchesProfile == false ? "No" : "Not known", tone: certificate.record.matchesProfile == false ? .signal : nil)
            }
            DetailRow("This iPhone", device.text, tone: device.tone)
            Button { showPassword = true } label: {
                PrismRow("Password", value: certificate.hasPassword ? "In the Keychain" : "Missing", opens: true)
            }
            .buttonStyle(RowPressStyle())
            .accessibilityHint("Changes the saved password")
        }
    }

    private func thisIPhone(_ profile: ProvisioningProfile?) -> (text: String, tone: PrismTone?) {
        guard profile != nil else { return ("Not known", nil) }
        if profile?.provisionsAllDevices == true { return ("Any device", .ok) }
        guard !udid.trimmingCharacters(in: .whitespaces).isEmpty else { return ("Not checked \u{00B7} add its UDID", nil) }
        return profile?.containsDevice(udid) == true ? ("In the profile", .ok) : ("Not in the profile", .signal)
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
        let signed = signedApps.apps.filter { $0.certificateID == certificate.id }, profile = certificate.profile
        return PrismRows {
            if signed.isEmpty {
                PrismRow("Signed with it", value: "0 apps")
            } else {
                NavigationLink { SignedWithView(certificateID: certificate.id) } label: {
                    PrismRow("Signed with it", value: LibraryTimeline.apps(signed.count), opens: true)
                }
            }
            NavigationLink { page("Provisioning Profile") { profileSection(profile) } } label: { PrismRow("Provisioning Profile") { PrismChevron() } }
            NavigationLink { page("Signing Certificate") { signingSection(certificate) } } label: { PrismRow("Signing Certificate") { PrismChevron() } }
            NavigationLink { page("Devices") { devicesSection(profile) } } label: {
                PrismRow("Devices", value: profile.map { $0.provisionsAllDevices ? "Any" : "\($0.devices.count)" } ?? "Unknown", opens: true)
            }
            if let profile {
                NavigationLink { EntitlementsListView(items: profile.sortedEntitlements) } label: {
                    PrismRow("Entitlements", value: "\(profile.sortedEntitlements.count)", opens: true)
                }
                NavigationLink {
                    page("Raw Profile Data") { ProfileRawDataView(profile: profile).padding(Prism.Metrics.inset).prismTile() }
                } label: {
                    PrismRow("Raw Profile Data") { PrismChevron() }
                }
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
        } else {
            PrismNote(text: "The provisioning profile couldn\u{2019}t be read.")
        }
    }

    @ViewBuilder
    private func signingSection(_ certificate: Certificate) -> some View {
        let summary = certificate.record.signingCertificate
        if summary == nil {
            PrismNote(text: "iOS couldn\u{2019}t open the .p12 with the saved password, so its details aren\u{2019}t available.", tone: .signal)
        }
        PrismGroup {
            if let name = summary?.commonName { DetailRow("Name", name) }
            if let unit = summary?.organizationalUnit { DetailRow("Team", unit, identifier: true) }
            if let notAfter = summary?.notAfter { DetailRow("Expires", notAfter.shortDate) }
            if let matches = certificate.record.matchesProfile { DetailRow("Matches the profile", matches ? "Yes" : "No", tone: matches ? .ok : .signal) }
            DetailRow("Password", certificate.hasPassword ? "In the Keychain" : "Missing", tone: certificate.hasPassword ? nil : .signal)
        }
        ChangePasswordKey(certificateID: certificate.id)
    }

    @ViewBuilder
    private func devicesSection(_ profile: ProvisioningProfile?) -> some View {
        if udid.trimmingCharacters(in: .whitespaces).isEmpty {
            PrismStatement("Is this iPhone in it?", message: "iOS doesn\u{2019}t let apps read the device\u{2019}s UDID. Add it in Settings and CertSigner checks every profile for you.") {
                Button("Open Settings") { router.tab = .settings }.buttonStyle(.app(.secondary, size: .medium))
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
    var tone: PrismTone?

    init(_ label: String, _ value: String, identifier: Bool = false, tone: PrismTone? = nil) {
        self.label = label
        self.value = value
        self.identifier = identifier
        self.tone = tone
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
        .frame(minHeight: 52)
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

    private var name: some View { Text(label).prismText(.detail).foregroundStyle(Prism.ink2).lineLimit(1) }
    private var content: some View {
        Text(value).prismText(identifier ? .identifier : .detail).fontWeight(.medium).monospacedDigit().foregroundStyle(tone?.color ?? Prism.ink)
    }
}

/// The fingerprint drawn, and the same in figures.
private struct CertificateFingerprint: View {
    let hex: String
    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        let digits = Array(hex.uppercased())
        let groups = stride(from: 0, to: digits.count, by: 4).map { String(digits[$0..<min($0 + 4, digits.count)]) }
        VStack(alignment: .leading, spacing: 14) {
            Text("SHA-1 fingerprint").prismText(.caption).foregroundStyle(Prism.ink2)
            FingerprintLines(hex: hex, centred: true).frame(height: 26)
            // From edge to edge, as wide as the lines over it.
            let columns = typeSize.isAccessibilitySize ? 2 : 5
            VStack(spacing: 6) {
                ForEach(Array(stride(from: 0, to: groups.count, by: columns)), id: \.self) { start in
                    HStack(spacing: 0) {
                        ForEach(start..<min(start + columns, groups.count), id: \.self) { index in
                            if index > start { Spacer(minLength: Space.x1) }
                            Text(groups[index]).prismText(.identifier).foregroundStyle(Prism.ink2)
                        }
                    }
                }
            }
            .environment(\.layoutDirection, .leftToRight)
        }
        .padding(.vertical, Prism.Metrics.inset)
        .contentShape(Rectangle())
        .contextMenu {
            Button {
                UIPasteboard.general.string = hex.uppercased()
                Haptics.selection()
            } label: {
                Label("Copy", systemImage: "doc.on.doc")
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("SHA-1 fingerprint \(groups.joined(separator: " "))")
    }
}

/// The apps one certificate signed.
private struct SignedWithView: View {
    let certificateID: UUID
    @EnvironmentObject private var signedApps: SignedAppsStore

    var body: some View {
        PrismScreen("Signed with It", style: .inline) {
            PrismRows {
                ForEach(signedApps.apps.filter { $0.certificateID == certificateID }) { app in
                    NavigationLink { SignedAppDetailView(appID: app.id) } label: {
                        AppRow(app.name, detail: Text("\(app.version) \u{00B7} \(app.stopLine())")) {
                            AppIconView(image: signedApps.icons[app.id], name: app.name, size: $0)
                        } trailing: {
                            PrismChevron()
                        }
                    }
                    .buttonStyle(RowPressStyle())
                }
            }
            .padding(.top, Space.x2)
        }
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

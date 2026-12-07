import SwiftUI

/// Certificate (PrismF-Certificate): the signature slab, a spec grid (expires, profile, devices,
/// this iPhone, type, apps signed), the entitlements row, Sign an App, Rename / Remove, and the
/// full profile, signing-certificate and device details one level down.
struct CertificateDetailView: View {
    let certificateID: UUID

    @EnvironmentObject private var certificates: CertificateStore
    @EnvironmentObject private var signedApps: SignedAppsStore
    @EnvironmentObject private var library: LibraryStore
    @EnvironmentObject private var importer: ImportCoordinator
    @EnvironmentObject private var toasts: ToastCenter
    @EnvironmentObject private var router: TabRouter
    @Environment(\.dismiss) private var dismiss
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
                EmptyStateView(
                    systemImage: "questionmark.folder",
                    title: "Certificate not found",
                    message: "This certificate isn\u{2019}t on this device any more. It may have been deleted.",
                    actionTitle: "Back",
                    actionSystemImage: "chevron.left",
                    action: { dismiss() }
                )
                .frame(maxHeight: .infinity)
            }
        }
        .background(PrismGround())
        .navigationTitle("Certificate")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            if let certificate {
                ToolbarItem(placement: .navigationBarTrailing) { moreMenu(certificate) }
            }
        }
    }

    private func moreMenu(_ certificate: Certificate) -> some View {
        Menu {
            if certificate.id != certificates.activeID {
                Button {
                    makeActive(certificate)
                } label: {
                    Label("Set as Active", systemImage: "checkmark.seal")
                }
            }
            Button {
                draft = certificate.nickname
                showRename = true
            } label: {
                Label("Rename", systemImage: "pencil")
            }
            Button {
                draft = ""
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
            Image(systemName: "ellipsis").glassIconButton()
        }
        .accessibilityLabel("More")
    }

    private func content(_ certificate: Certificate) -> some View {
        let isActive = certificate.id == certificates.activeID
        return ScrollView {
            VStack(alignment: .leading, spacing: Space.x3) {
                PrismCertificateSlab(certificate: certificate, caption: isActive ? "Active certificate" : "Certificate")
                    .rotation3DEffect(.degrees(reduceMotion ? 0 : 2), axis: (x: 1, y: -0.4, z: 0), perspective: 0.6)
                    .padding(.horizontal, Space.x2)
                    .padding(.bottom, Space.x5)
                specGrid(certificate)
                if let profile = certificate.profile {
                    entitlementsRow(profile)
                }
                VStack(spacing: Space.x3) {
                    PrimaryButton(title: "Sign an App", systemImage: "checkmark.seal") {
                        if !isActive { makeActive(certificate) }
                        showPicker = true
                    }
                    HStack(spacing: Space.x3) {
                        if isActive {
                            Button {
                                draft = certificate.nickname
                                showRename = true
                            } label: {
                                Label("Rename", systemImage: "pencil").frame(maxWidth: .infinity)
                            }
                            .buttonStyle(.app(.secondary))
                        } else {
                            Button {
                                makeActive(certificate)
                            } label: {
                                Label("Make Active", systemImage: "checkmark.circle").frame(maxWidth: .infinity)
                            }
                            .buttonStyle(.app(.secondary))
                        }
                        Button {
                            confirmingRemove = true
                        } label: {
                            Label("Remove", systemImage: "trash").frame(maxWidth: .infinity)
                        }
                        .buttonStyle(.app(.secondary))
                        .environment(\.themeAccent, Theme.danger)
                    }
                }
                .padding(.top, Space.x4)
                detailLinks(certificate)
                    .padding(.top, Space.x5)
            }
            .padding(.horizontal, Prism.Metrics.margin)
            .padding(.top, Space.x3)
            .padding(.bottom, Space.x8)
            .animation(PrismMotion.animation(.selection, reduceMotion: reduceMotion), value: isActive)
        }
        .alert("Rename Certificate", isPresented: $showRename) {
            TextField("Nickname", text: $draft)
            Button("Save") {
                certificates.rename(certificate.id, to: draft)
                Haptics.success()
            }
            Button("Cancel", role: .cancel) {}
        }
        .alert("Change Password", isPresented: $showPassword) {
            SecureField("p12 password", text: $draft)
            Button("Save") { savePassword(draft, for: certificate) }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("The password is verified against the .p12 and stored in the Keychain.")
        }
        // PrismF-RemoveCertificate: the system alert (Liquid Glass on iOS 26+).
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
                                                 library: library, toasts: toasts)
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
        Haptics.success()
        withAnimation(PrismMotion.animation(.success, reduceMotion: reduceMotion)) { certificates.setActive(certificate.id) }
        toasts.show("\(certificate.displayName) is now active", kind: .success)
    }

    /// Pop back to the Certificates list first, then the list plays the shared row animation and
    /// runs the unchanged delete. Falls back to a plain delete if no list shows it.
    private func deleteNow() {
        guard let certificate, !leaving else { return }
        withAnimation(.easeOut(duration: 0.2)) { leaving = true }
        dismiss()
        let store = certificates
        let toastCenter = toasts
        let id = certificate.id
        let name = certificate.displayName
        RowDeleteRequests.shared.request(id) {
            withAnimation(DeleteMotion.collapse) { store.delete(id) }
            toastCenter.show("Deleted \(name)", kind: .success)
        }
    }

    // MARK: Spec grid

    private func specGrid(_ certificate: Certificate) -> some View {
        let profile = certificate.profile
        let signedCount = signedApps.apps.filter { $0.certificateID == certificate.id }.count
        let cells: [(String, String, Color?)] = [
            ("Expires", certificate.expirationDate?.shortDate ?? "Unknown", nil),
            ("Profile", profile.map { $0.isWildcard ? "Wildcard" : "Explicit" } ?? "Unreadable", profile == nil ? Prism.bad : nil),
            ("Devices", profile.map { $0.provisionsAllDevices ? "All" : "\($0.devices.count)" } ?? "–", nil),
            ("This iPhone", thisIPhone(profile).0, thisIPhone(profile).1),
            ("Type", profile?.type.rawValue ?? "–", nil),
            ("Apps signed", "\(signedCount)", nil)
        ]
        return VStack(spacing: 0) {
            ForEach(0..<3, id: \.self) { row in
                if row > 0 { PrismHairline(inset: 0) }
                HStack(spacing: 0) {
                    specCell(cells[row * 2])
                    Rectangle().fill(Prism.line).frame(width: 0.5)
                    specCell(cells[row * 2 + 1])
                }
                .fixedSize(horizontal: false, vertical: true)
            }
        }
        .prismContent(cornerRadius: 24)
        .clipShape(RoundedRectangle(cornerRadius: 24, style: .continuous))
    }

    private func specCell(_ cell: (String, String, Color?)) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(cell.0)
                .font(.subheadline)
                .foregroundStyle(Prism.ink2)
            HStack(spacing: 4) {
                if cell.2 == Prism.ok { Image(systemName: "checkmark").font(.subheadline.weight(.bold)) }
                Text(cell.1)
                    .font(.body.weight(.semibold))
                    .lineLimit(1)
                    .minimumScaleFactor(0.75)
            }
            .foregroundStyle(cell.2 ?? Prism.ink)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, Space.x4)
        .padding(.vertical, 14)
        .accessibilityElement(children: .combine)
    }

    private func thisIPhone(_ profile: ProvisioningProfile?) -> (String, Color?) {
        guard !udid.trimmingCharacters(in: .whitespaces).isEmpty else { return ("Add UDID", Prism.ink3) }
        guard let included = profile?.containsDevice(udid) else { return ("Unknown", Prism.ink3) }
        return included ? ("Included", Prism.ok) : ("Not included", Prism.bad)
    }

    // MARK: Entitlements row

    private func entitlementsRow(_ profile: ProvisioningProfile) -> some View {
        let items = profile.sortedEntitlements
        return NavigationLink {
            EntitlementsListView(items: items)
        } label: {
            HStack(spacing: Space.x2) {
                Text("Entitlements")
                    .font(.body.weight(.semibold))
                    .foregroundStyle(Prism.ink)
                Spacer(minLength: Space.x2)
                ViewThatFits(in: .horizontal) {
                    chips(items, count: 2)
                    chips(items, count: 1)
                    chips(items, count: 0)
                }
                PrismChevron()
            }
            .padding(.horizontal, Space.x4)
            .frame(minHeight: 56)
            .prismContent(cornerRadius: 24)
            .contentShape(Rectangle())
        }
        .buttonStyle(PressableButtonStyle(scale: 0.985))
    }

    private func chips(_ items: [KeyValue], count: Int) -> some View {
        HStack(spacing: 6) {
            ForEach(items.prefix(count)) { item in chip(Self.friendly(item.key)) }
            if items.count > count { chip(count == 0 ? "\(items.count)" : "+\(items.count - count)") }
        }
        .fixedSize()
    }

    private func chip(_ text: String) -> some View {
        Text(text)
            .font(Prism.Typeface.footnote.weight(.medium))
            .foregroundStyle(Prism.ink2)
            .lineLimit(1)
            .padding(.horizontal, 9)
            .frame(height: 26)
            .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(Prism.ink.opacity(0.065)))
            .overlay(RoundedRectangle(cornerRadius: 8, style: .continuous).strokeBorder(Prism.line, lineWidth: 0.5))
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

    // MARK: Details (one level down)

    private func detailLinks(_ certificate: Certificate) -> some View {
        VStack(alignment: .leading, spacing: Space.x2) {
            SectionHeader("Details")
            PrismGroup(cornerRadius: 24) {
                NavigationLink {
                    detailPage("Provisioning Profile") {
                        if let profile = certificate.profile {
                            profileSection(profile)
                            CardSection("Raw Profile Data") { ProfileRawDataView(profile: profile) }
                        } else {
                            CardSection("Profile") {
                                Label("The provisioning profile couldn\u{2019}t be read.", systemImage: "exclamationmark.triangle.fill")
                                    .foregroundStyle(Prism.bad)
                                    .font(.subheadline)
                            }
                        }
                    }
                } label: {
                    ListRow("Provisioning profile", subtitle: certificate.profile?.name, systemImage: "doc.badge.gearshape") { PrismChevron() }
                        .padding(.horizontal, Space.x4)
                }
                PrismHairline(inset: 58)
                NavigationLink {
                    detailPage("Signing Certificate") { signingSection(certificate) }
                } label: {
                    ListRow("Signing certificate", subtitle: certificate.hasPassword ? "Password in Keychain" : "Password missing",
                            systemImage: "key") { PrismChevron() }
                        .padding(.horizontal, Space.x4)
                }
                PrismHairline(inset: 58)
                NavigationLink {
                    detailPage("Devices") {
                        deviceSection(certificate.profile)
                        if let profile = certificate.profile { devicesSection(profile) }
                    }
                } label: {
                    ListRow("Devices", subtitle: thisIPhone(certificate.profile).0, systemImage: "iphone") { PrismChevron() }
                        .padding(.horizontal, Space.x4)
                }
            }
            .buttonStyle(RowPressStyle())
        }
    }

    private func detailPage<Content: View>(_ title: String, @ViewBuilder content: () -> Content) -> some View {
        ScrollView {
            VStack(spacing: Space.x5) { content() }
                .padding(.horizontal, Prism.Metrics.margin)
                .padding(.vertical, Space.x4)
        }
        .background(PrismGround())
        .navigationTitle(title)
        .navigationBarTitleDisplayMode(.inline)
    }

    @ViewBuilder
    private func deviceSection(_ profile: ProvisioningProfile?) -> some View {
        CardSection("This Device") {
            if udid.trimmingCharacters(in: .whitespaces).isEmpty {
                VStack(alignment: .leading, spacing: Space.x3) {
                    Text("iOS doesn\u{2019}t let sideloaded apps read the UDID. Add it in Settings to check this profile.")
                        .font(.subheadline)
                        .foregroundStyle(Prism.ink2)
                    Button {
                        router.tab = .settings
                    } label: {
                        Label("Open Settings", systemImage: "gearshape")
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(Prism.ink)
                    }
                }
            } else if let included = profile?.containsDevice(udid) {
                if included {
                    Label(profile?.provisionsAllDevices == true ? "Enterprise profile: all devices allowed" : "This device is in the profile",
                          systemImage: "checkmark.circle.fill")
                        .foregroundStyle(Prism.ok)
                        .font(.subheadline.weight(.medium))
                } else {
                    VStack(alignment: .leading, spacing: Space.x2) {
                        Label("This device is NOT in the profile", systemImage: "xmark.octagon.fill")
                            .foregroundStyle(Prism.bad)
                            .font(.subheadline.weight(.semibold))
                        Text("Apps signed with it won't install. Register your UDID with the certificate provider, then re-import the new profile.")
                            .font(.footnote)
                            .foregroundStyle(Prism.ink2)
                    }
                }
            } else {
                Text("Can't check without a readable profile.")
                    .font(.subheadline)
                    .foregroundStyle(Prism.ink2)
            }
        }
    }

    private func profileSection(_ profile: ProvisioningProfile) -> some View {
        CardSection("Provisioning Profile") {
            InfoRow(label: "Name", value: profile.name)
            PrismHairline(inset: 0)
            InfoRow(label: "Type", value: profile.type.rawValue)
            PrismHairline(inset: 0)
            InfoRow(label: "Team ID", value: profile.teamID, monospaced: true, copyable: true)
            PrismHairline(inset: 0)
            InfoRow(label: "App ID", value: profile.bundleIDPattern, monospaced: true, copyable: true)
            if !profile.appIDName.isEmpty {
                PrismHairline(inset: 0)
                InfoRow(label: "App ID name", value: profile.appIDName)
            }
            if let created = profile.creationDate {
                PrismHairline(inset: 0)
                InfoRow(label: "Created", value: created.shortDate)
            }
            if let expires = profile.expirationDate {
                PrismHairline(inset: 0)
                InfoRow(label: "Expires", value: expires.shortDate)
            }
            PrismHairline(inset: 0)
            InfoRow(label: "UUID", value: profile.uuid, monospaced: true, copyable: true)
        }
    }

    private func signingSection(_ certificate: Certificate) -> some View {
        CardSection("Signing Certificate") {
            if let summary = certificate.record.signingCertificate {
                if let name = summary.commonName {
                    InfoRow(label: "Name", value: name)
                    PrismHairline(inset: 0)
                }
                if let unit = summary.organizationalUnit {
                    InfoRow(label: "Team", value: unit, monospaced: true)
                    PrismHairline(inset: 0)
                }
                if let notAfter = summary.notAfter {
                    InfoRow(label: "Expires", value: notAfter.shortDate)
                    PrismHairline(inset: 0)
                }
            } else {
                Text("Details unavailable: iOS couldn't open the .p12 with the saved password.")
                    .font(.footnote)
                    .foregroundStyle(Prism.ink2)
                PrismHairline(inset: 0)
            }
            if let matches = certificate.record.matchesProfile {
                HStack {
                    Text("Matches profile").foregroundStyle(Prism.ink2)
                    Spacer()
                    Image(systemName: matches ? "checkmark.circle.fill" : "xmark.circle.fill")
                        .foregroundStyle(matches ? Prism.ok : Prism.bad)
                    Text(matches ? "Yes" : "No")
                }
                .font(.subheadline)
                .accessibilityElement(children: .combine)
                PrismHairline(inset: 0)
            }
            HStack {
                Text("Password").foregroundStyle(Prism.ink2)
                Spacer()
                Text(certificate.hasPassword ? "Saved in Keychain" : "Missing")
                    .foregroundStyle(certificate.hasPassword ? Prism.ink : Prism.bad)
            }
            .font(.subheadline)
            Button {
                draft = ""
                showPassword = true
            } label: {
                Label("Change Password", systemImage: "lock.rotation")
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(Prism.ink)
            }
            .padding(.top, Space.hair)
        }
    }

    private func devicesSection(_ profile: ProvisioningProfile) -> some View {
        CardSection("Devices") {
            if profile.provisionsAllDevices {
                Text("All devices (enterprise profile)")
                    .font(.subheadline)
                    .foregroundStyle(Prism.ink2)
            } else if profile.devices.isEmpty {
                Text("No devices listed")
                    .font(.subheadline)
                    .foregroundStyle(Prism.ink2)
            } else {
                DisclosureGroup("\(profile.devices.count) device\(profile.devices.count == 1 ? "" : "s")") {
                    VStack(alignment: .leading, spacing: Space.x2) {
                        ForEach(profile.devices, id: \.self) { device in
                            let isMine = !udid.isEmpty && ProvisioningProfile.normalize(device) == ProvisioningProfile.normalize(udid)
                            HStack {
                                Text(device)
                                    .font(.system(.caption, design: .monospaced))
                                    .foregroundStyle(isMine ? Prism.ink : Prism.ink2)
                                    .textSelection(.enabled)
                                if isMine {
                                    Spacer()
                                    StatusBadge(text: "This iPhone", kind: .info)
                                }
                            }
                        }
                    }
                    .padding(.top, Space.x2)
                }
                .font(.subheadline)
            }
        }
    }

    private func savePassword(_ password: String, for certificate: Certificate) {
        Task {
            do {
                try await certificates.updatePassword(password, for: certificate.id)
                toasts.show("Password updated", kind: .success)
            } catch {
                toasts.show(error.localizedDescription, kind: .error)
            }
        }
    }
}

/// Every entitlement in the profile: friendly name, key and value (SF Mono), selectable.
struct EntitlementsListView: View {
    let items: [KeyValue]

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: Space.x2) {
                SectionHeader("\(items.count) entitlement\(items.count == 1 ? "" : "s")")
                PrismGroup(cornerRadius: 24) {
                    if items.isEmpty {
                        Text("None").font(.subheadline).foregroundStyle(Prism.ink2).padding(Space.x4)
                    }
                    ForEach(Array(items.enumerated()), id: \.element.id) { index, item in
                        if index > 0 { PrismHairline(inset: Space.x4) }
                        VStack(alignment: .leading, spacing: 3) {
                            Text(CertificateDetailView.friendly(item.key))
                                .font(.body.weight(.medium))
                                .foregroundStyle(Prism.ink)
                            Text(item.key)
                                .font(.system(.caption, design: .monospaced))
                                .foregroundStyle(Prism.ink2)
                                .textSelection(.enabled)
                            Text(item.value)
                                .font(.system(.caption2, design: .monospaced))
                                .foregroundStyle(Prism.ink3)
                                .textSelection(.enabled)
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(.horizontal, Space.x4)
                        .padding(.vertical, Space.x3)
                    }
                }
            }
            .padding(.horizontal, Prism.Metrics.margin)
            .padding(.vertical, Space.x4)
        }
        .background(PrismGround())
        .navigationTitle("Entitlements")
        .navigationBarTitleDisplayMode(.inline)
    }
}

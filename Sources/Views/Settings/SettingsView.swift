import SwiftUI

/// Settings: the certificate that signs, then rows in groups. What has more to say than a switch opens its own page.
struct SettingsView: View {
    @EnvironmentObject private var certificates: CertificateStore
    @EnvironmentObject private var library: LibraryStore
    @EnvironmentObject private var signedApps: SignedAppsStore
    @EnvironmentObject private var importer: ImportCoordinator
    @EnvironmentObject private var toasts: ToastCenter
    @ObservedObject private var updates = UpdateService.shared
    @ObservedObject private var storage = StorageModel.shared
    @AppStorage(SettingsKeys.appearance) private var appearance: AppearanceOption = .system
    @AppStorage(SettingsKeys.deviceUDID) private var udid = ""
    @AppStorage(SettingsKeys.installMethod) private var installMethod: InstallMethod = .automatic
    @AppStorage(SettingsKeys.autoInstall) private var autoInstall = false
    @AppStorage(SettingsKeys.autoCloseInstall) private var autoCloseInstall = true
    @AppStorage(SettingsKeys.signingMode) private var signingMode: SigningMode = .compatibility
    @AppStorage(SettingsKeys.deleteOriginal) private var deleteOriginal = true
    @AppStorage(SettingsKeys.defaultRemoveExtensions) private var defaultRemoveExtensions = false
    @AppStorage(SettingsKeys.defaultKeepBundleID) private var defaultKeepBundleID = false
    @AppStorage(UpdateService.Keys.autoCheck) private var autoCheckUpdates = true
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.prismAccent) private var accent
    @State private var showCertificatePicker = false
    @State private var logURL: URL?

    private static let repository = URL(string: "https://github.com/risinginvader2007-hub/CertSigner")

    private var updateStatus: String {
        UpdateService.settingsStatus(checkState: updates.checkState, dotBuild: updates.dotBuild,
                                     skippedBuild: updates.skippedBuild, installingBuild: updates.installingBuild)
    }

    static var appVersion: String {
        let info = Bundle.main.infoDictionary
        return "\(info?["CFBundleShortVersionString"] as? String ?? "?") (\(info?["CFBundleVersion"] as? String ?? "?"))"
    }

    var body: some View {
        NavigationStack {
            PrismScreen("Settings") {
                VStack(alignment: .leading, spacing: 26) {
                    identity
                    signing
                    install
                    phone
                    look
                    diagnostics
                    about
                }
            }
            .onAppear(perform: refreshStorage)
            .refreshable { refreshStorage() }
            .task { logURL = AppLog.exportCopy() }
        }
        .prismBars()
        .sheet(isPresented: $showCertificatePicker) {
            CertificatePickerSheet(title: "Default certificate", selectedID: certificates.activeID, playsSelectionHaptic: false) { id in
                if certificates.activateFromUI(id) { Haptics.success() }
            }
            .sheetChrome()
        }
    }

    // MARK: The certificate that signs

    private var identity: some View {
        let active = certificates.active, all = certificates.certificates
        return PrismGroup("Signs your apps", note: active.map { $0.canSign() ? "Default" : $0.validityLine }, tone: active?.canSign() == true ? .ok : .signal) {
            if let active {
                VStack(spacing: 0) {
                    NavigationLink { CertificateDetailView(certificateID: active.id) } label: {
                        PrismCertificateCard(face: CertificateFace(active))
                            .padding(Space.x3)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(CardPressStyle())
                    .id(active.id)
                    .transition(.opacity)
                    // The card lies in a recess; what is said about it is on the tile.
                    .background(Prism.recess)
                    PrismHairline()
                    PrismFacts(facts: facts(active), isPlain: true)
                }
                // The slot goes to the tile's edges.
                .padding(.horizontal, -Prism.Metrics.inset)
                .animation(PrismMotion.animation(.selection, reduceMotion: reduceMotion), value: certificates.activeID)
                if all.count > 1 {
                    Button { showCertificatePicker = true } label: { PrismRow("Change Default", systemImage: "arrow.left.arrow.right") { PrismChevron() } }
                        .buttonStyle(RowPressStyle())
                }
            } else if all.isEmpty {
                Button { importer.showCertificateImport = true } label: {
                    PrismRow("No certificate", detail: "Add a .p12 and its profile to sign apps", systemImage: "plus") { PrismChevron() }.frame(minHeight: 96)
                }
                .buttonStyle(RowPressStyle())
            } else {
                PrismRow("No certificate can sign", detail: "\(all.count == 1 ? "1 certificate" : "\(all.count) certificates") here, none valid. Add one to sign apps", tint: Prism.signal, systemImage: "exclamationmark.triangle")
            }
            if !all.isEmpty {
                NavigationLink { CertificatesView() } label: { PrismRow("All Certificates", systemImage: "rectangle.stack", value: "\(all.count)", opens: true) }
                    .buttonStyle(RowPressStyle())
                Button { importer.showCertificateImport = true } label: { PrismRow("Add Certificate", systemImage: "plus") }
                    .buttonStyle(RowPressStyle())
            }
        }
    }

    private func facts(_ certificate: Certificate) -> [PrismFact] {
        let tone: PrismTone? = certificate.validityTone == .signal ? .signal : nil
        let end = certificate.expirationDate?.formatted(.dateTime.month(.abbreviated).day().year()) ?? "No date"
        return [PrismFact(label: certificate.canSign() ? "Valid until" : "Ended", value: end, tone: tone),
                PrismFact(label: "This iPhone", value: device(certificate)),
                PrismFact(label: "Password", value: certificate.hasPassword ? "Saved" : "Not saved")]
    }

    /// Only known once the UDID has been added; never assumed.
    private func device(_ certificate: Certificate) -> String {
        guard let profile = certificate.profile else { return "Unknown" }
        if profile.provisionsAllDevices { return "Any device" }
        guard !udid.trimmingCharacters(in: .whitespaces).isEmpty, let included = profile.containsDevice(udid) else { return "Not checked" }
        return included ? "In the profile" : "Not in profile"
    }

    // MARK: Signing

    private var signing: some View {
        PrismGroup("Signing", note: signingMode.title, footer: "Review can change these for one app.") {
            VStack(alignment: .leading, spacing: 10) {
                SlidingSegmentedControl(selection: $signingMode, options: SigningMode.allCases.map { .init(value: $0, title: $0.title) },
                                        accessibilityTitle: "Signing mode")
                Text(signingMode.detail)
                    .prismText(.caption)
                    .foregroundStyle(Prism.ink2)
                    .fixedSize(horizontal: false, vertical: true)
                    .handsOver(signingMode)
            }
            .padding(.vertical, 14)
            toggle("Install after signing", $autoInstall)
            toggle("Delete original IPA", $deleteOriginal)
            toggle("Remove extensions by default", $defaultRemoveExtensions, "For Strict")
            toggle("Keep bundle ID by default", $defaultKeepBundleID, "For Strict")
        }
        .animation(PrismMotion.animation(.selection, reduceMotion: reduceMotion), value: signingMode)
    }

    private func toggle(_ title: String, _ value: Binding<Bool>, _ detail: String? = nil) -> some View {
        Toggle(isOn: value) { SettingLabel(title, detail) }.frame(minHeight: detail == nil ? 56 : 66)
    }

    // MARK: The rest

    private var install: some View {
        PrismGroup("Install", note: installMethod.shortTitle) {
            NavigationLink { InstallSettingsView() } label: { PrismRow("Method and server", value: installMethod.shortTitle, opens: true) }
                .buttonStyle(RowPressStyle())
            toggle("Close install sheet automatically", $autoCloseInstall)
        }
    }

    private var phone: some View {
        PrismGroup("This iPhone") {
            NavigationLink { DeviceIDView() } label: {
                PrismRow("UDID", detail: udid.isEmpty ? "Needed to check whether a profile includes this iPhone" : nil, systemImage: "iphone",
                         value: udid.isEmpty ? "Add" : "Added", opens: true)
            }
            .buttonStyle(RowPressStyle())
        }
    }

    private var look: some View {
        PrismGroup("App") {
            NavigationLink { AppearanceView() } label: {
                PrismRow("Appearance", systemImage: "circle.lefthalf.filled") {
                    HStack(spacing: Space.x2) {
                        Text("\(appearance.title) \u{00B7} \(accent.name)").prismText(.detail).foregroundStyle(Prism.ink2).lineLimit(1)
                        RoundedRectangle(cornerRadius: 5, style: .continuous)
                            .fill(LinearGradient(stops: AccentChip.stops(accent), startPoint: .topLeading, endPoint: .bottomTrailing))
                            .frame(width: 16, height: 16)
                            .accessibilityHidden(true)
                        PrismChevron()
                    }
                }
            }
            .buttonStyle(RowPressStyle())
            NavigationLink { StorageView() } label: { StorageRow(report: storage.report) }.buttonStyle(RowPressStyle())
        }
    }

    private var logBytes: Int64 {
        storage.report?.entries(.logs).filter { $0.name == "App log" }.reduce(0) { $0 + $1.bytes } ?? 0
    }

    private var diagnostics: some View {
        PrismGroup("Diagnostics", footer: "The log records imports, signing and installs. It never contains passwords.") {
            if let logURL {
                ShareLink(item: logURL) { PrismRow("Export Log File", systemImage: "square.and.arrow.up") { PrismChevron() } }
                    .buttonStyle(RowPressStyle())
            } else {
                PrismRow("Export Log File", detail: "Preparing", systemImage: "square.and.arrow.up") { PrismSpinner() }
                    .accessibilityElement(children: .combine)
            }
            Button(action: clearLog) {
                PrismRow("Clear Log", tint: logBytes > 0 ? Prism.signal : Prism.ink3, systemImage: "trash") { PrismValue(text: logBytes > 0 ? StorageService.format(logBytes) : "Empty") }
            }
            .buttonStyle(RowPressStyle())
            .disabled(logBytes == 0)
        }
    }

    private var about: some View {
        PrismGroup("About", note: updateStatus, tone: updates.showsDot ? .signal : updateStatus == "Up to date" ? .ok : .neutral) {
            PrismRow("Version", value: Self.appVersion, identifier: true).accessibilityElement(children: .combine)
            Button { updates.sheetShown = true } label: {
                PrismRow("Updates") {
                    HStack(spacing: Space.x2) {
                        if updates.showsDot { PrismDot(color: Prism.signal) }
                        PrismValue(text: updateStatus, opens: true)
                    }
                }
            }
            .buttonStyle(RowPressStyle())
            .accessibilityValue(updates.showsDot ? "Update available" : updateStatus)
            toggle("Check for updates automatically", $autoCheckUpdates)
            NavigationLink { PrivacyView() } label: { PrismRow("Privacy") { PrismChevron() } }.buttonStyle(RowPressStyle())
            if let url = Self.repository {
                Link(destination: url) {
                    PrismRow("Source on GitHub") {
                        Image(systemName: "arrow.up.right").font(.footnote.weight(.semibold)).foregroundStyle(Prism.ink3).accessibilityHidden(true)
                    }
                }
                .buttonStyle(RowPressStyle())
            }
        }
    }

    private func clearLog() {
        let freed = logBytes
        AppLog.clear()
        Haptics.impact(.light)
        logURL = nil
        toasts.show("Freed \(StorageService.format(freed))", kind: .success)
        refreshStorage()
        Task {
            // The log is written on its own queue; the next export starts after it is empty.
            try? await Task.sleep(nanoseconds: 200_000_000)
            logURL = AppLog.exportCopy()
        }
    }

    private func refreshStorage() {
        storage.refresh(signedApps: signedApps, library: library, certificates: certificates)
    }
}

// MARK: - Device UDID

struct DeviceIDView: View {
    @AppStorage(SettingsKeys.deviceUDID) private var udid = ""
    @FocusState private var focused: Bool

    var body: some View {
        PrismScreen("UDID", style: .inline) {
            PrismFieldBlock("This iPhone\u{2019}s UDID", message: "An app can\u{2019}t read this number by itself. Copy it from a computer and paste it here. It stays on this iPhone and only checks that your profiles include it.") {
                HStack(spacing: Space.x3) {
                    TextField("00008140-\u{2026}", text: $udid)
                        .prismText(.identifier)
                        .textInputAutocapitalization(.characters)
                        .autocorrectionDisabled()
                        .submitLabel(.done)
                        .focused($focused)
                        .accessibilityLabel("Device UDID")
                    if udid.isEmpty {
                        Button("Paste") {
                            guard let pasted = UIPasteboard.general.string else { return }
                            udid = pasted.trimmingCharacters(in: .whitespacesAndNewlines)
                            Haptics.selection()
                        }
                        .buttonStyle(.app(.text, size: .compact))
                        .fixedSize()
                    } else {
                        Button { udid = "" } label: { Image(systemName: "xmark.circle.fill").foregroundStyle(Prism.ink3).frame(width: 44, height: 44) }
                            .buttonStyle(.plain)
                            .padding(.trailing, -Space.x3)
                            .accessibilityLabel("Clear")
                    }
                }
                .prismField(focused: focused)
            }
            .padding(.top, Space.x3)
        }
        .scrollDismissesKeyboard(.interactively)
    }
}

// MARK: - Storage

/// How much CertSigner takes, on Settings.
struct StorageRow: View {
    let report: StorageReport?

    var body: some View {
        HStack(spacing: 14) {
            PrismWell(systemImage: "internaldrive")
            VStack(alignment: .leading, spacing: 9) {
                HStack {
                    Text("Storage").prismText(.row).foregroundStyle(Prism.ink)
                    Spacer(minLength: Space.x3)
                    Text(report.map { StorageService.format($0.total) } ?? "").prismText(.detail).monospacedDigit().foregroundStyle(Prism.ink2)
                }
                StorageBar(report: report, height: 6)
                // Its room is there while it is measured, so nothing below moves when the sizes come.
                Text(StorageView.order.prefix(2).map { kind in "\(kind.title) \(report.map { StorageService.format($0.bytes(kind)) } ?? "10 MB")" }.joined(separator: " \u{00B7} "))
                    .prismText(.caption).monospacedDigit().foregroundStyle(Prism.ink2).lineLimit(2)
                    .opacity(report == nil ? 0 : 1)
                    .accessibilityHidden(report == nil)
            }
            PrismChevron()
        }
        .padding(.vertical, 14)
        .contentShape(Rectangle())
        .accessibilityElement(children: .combine)
    }
}

// MARK: - Privacy

/// What stays on the device, and what the app is built with.
struct PrivacyView: View {
    var body: some View {
        PrismScreen("Privacy", style: .inline) {
            VStack(alignment: .leading, spacing: 26) {
                PrismGroup {
                    PrismRow("Passwords stay in the Keychain", detail: "Certificate passwords are kept in this iPhone\u{2019}s Keychain and never leave it.")
                    PrismRow("Signing happens here", detail: "Your .p12 and profile are never uploaded. The app is signed on this iPhone.")
                    PrismRow("The log has no secrets", detail: "It records imports, signing and installs, never passwords.")
                }
                PrismGroup("Built with", footer: "CertSigner \(SettingsView.appVersion). It signs apps with your own certificates, for your own devices.") {
                    PrismFactRow("zsign", "MIT")
                    PrismFactRow("OpenSSL", "Apache 2.0")
                    PrismFactRow("ZIPFoundation", "MIT")
                }
            }
            .padding(.top, Space.x2)
        }
    }
}

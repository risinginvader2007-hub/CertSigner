import SwiftUI

/// Settings: plain rows in groups. What has more to say than a switch opens its own page.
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
    @State private var showCertificatePicker = false
    @State private var logURL: URL?

    private static let repository = URL(string: "https://github.com/risinginvader2007-hub/CertSigner")

    private var updateStatus: String {
        UpdateService.settingsStatus(checkState: updates.checkState, dotBuild: updates.dotBuild,
                                     skippedBuild: updates.skippedBuild, installingBuild: updates.installingBuild)
    }

    static var appVersion: String {
        let info = Bundle.main.infoDictionary
        return "\(info?["CFBundleShortVersionString"] as? String ?? "?"), build \(info?["CFBundleVersion"] as? String ?? "?")"
    }

    var body: some View {
        NavigationStack {
            PrismScreen("Settings") {
                VStack(alignment: .leading, spacing: 30) {
                    certificateRows
                    signing
                    phone
                    install
                    updateRows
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
            CertificatePickerSheet(title: "Active certificate", selectedID: certificates.activeID, playsSelectionHaptic: false) { id in
                if certificates.activateFromUI(id) { Haptics.success() }
            }
            .sheetChrome()
        }
    }

    // MARK: Certificates

    private var certificateRows: some View {
        PrismGroup {
            if let active = certificates.active {
                if certificates.certificates.count > 1 {
                    Button { showCertificatePicker = true } label: { activeRow(active, symbol: "chevron.up.chevron.down") }
                        .buttonStyle(RowPressStyle())
                        .accessibilityHint("Changes the active certificate")
                } else {
                    NavigationLink { CertificateDetailView(certificateID: active.id) } label: { activeRow(active, symbol: "chevron.right") }
                        .buttonStyle(RowPressStyle())
                }
            }
            NavigationLink { CertificatesView() } label: {
                PrismRow("All certificates", value: "\(certificates.certificates.count)", opens: true)
            }
            .buttonStyle(RowPressStyle())
            Button { importer.showCertificateImport = true } label: { PrismRow("Add a certificate") { PrismChevron() } }
                .buttonStyle(RowPressStyle())
        }
    }

    private func activeRow(_ certificate: Certificate, symbol: String) -> some View {
        CertificateRow(certificate, detail: certificate.validityLine, tone: certificate.validityTone, chipWidth: 92) {
            Image(systemName: symbol).font(.footnote.weight(.semibold)).foregroundStyle(Prism.ink2).accessibilityHidden(true)
        }
        .id(certificate.id)
        .transition(.opacity)
        .animation(PrismMotion.animation(.selection, reduceMotion: reduceMotion), value: certificates.activeID)
    }

    // MARK: Signing

    private var signing: some View {
        VStack(alignment: .leading, spacing: 0) {
            Text("When signing").prismText(.group).foregroundStyle(Prism.ink2).padding(.bottom, 6).accessibilityAddTraits(.isHeader)
            SlidingSegmentedControl(selection: $signingMode, options: SigningMode.allCases.map { .init(value: $0, title: $0.title) },
                                    accessibilityTitle: "Signing mode")
                .prismEdge()
            Text(signingMode.detail)
                .prismText(.detail)
                .foregroundStyle(Prism.ink2)
                .fixedSize(horizontal: false, vertical: true)
                .id(signingMode)
                .transition(.opacity)
                .padding(.top, 9)
                .padding(.bottom, Space.x2)
            PrismGroup(footer: "Review and sign can change these for one app.") {
                toggle("Install when finished", $autoInstall)
                toggle("Delete the original IPA", $deleteOriginal)
                toggle("Remove extensions", $defaultRemoveExtensions, "Default for Strict")
                toggle("Keep the bundle ID", $defaultKeepBundleID, "Default for Strict")
            }
        }
        .animation(PrismMotion.animation(.selection, reduceMotion: reduceMotion), value: signingMode)
    }

    private func toggle(_ title: String, _ value: Binding<Bool>, _ detail: String? = nil) -> some View {
        Toggle(isOn: value) { SettingLabel(title, detail) }.frame(minHeight: detail == nil ? Prism.Metrics.rowHeight : 58)
    }

    // MARK: The rest

    private var phone: some View {
        PrismGroup("This iPhone") {
            NavigationLink { StorageView() } label: {
                PrismRow("Storage", value: storage.report.map { StorageService.format($0.total) } ?? "", opens: true)
            }
            .buttonStyle(RowPressStyle())
            NavigationLink { AppearanceView() } label: { PrismRow("Appearance", value: appearance.title, opens: true) }
                .buttonStyle(RowPressStyle())
        }
    }

    private var install: some View {
        PrismGroup("Install") {
            NavigationLink { InstallSettingsView() } label: { PrismRow("Method and server", value: installMethod.shortTitle, opens: true) }
                .buttonStyle(RowPressStyle())
            toggle("Close the sheet when done", $autoCloseInstall)
        }
    }

    private var updateRows: some View {
        PrismGroup("Updates") {
            PrismRow("Version", value: Self.appVersion).accessibilityElement(children: .combine)
            Button { updates.sheetShown = true } label: {
                PrismRow("Check for updates") {
                    HStack(spacing: Space.x2) {
                        if updates.showsDot { Circle().fill(Prism.stopped).frame(width: 8, height: 8).accessibilityHidden(true) }
                        PrismValue(text: updateStatus, opens: true)
                    }
                }
            }
            .buttonStyle(RowPressStyle())
            .accessibilityValue(updates.showsDot ? "Update available" : updateStatus)
            toggle("Check automatically", $autoCheckUpdates)
        }
    }

    private var logBytes: Int64 {
        storage.report?.entries(.logs).filter { $0.name == "App log" }.reduce(0) { $0 + $1.bytes } ?? 0
    }

    private var diagnostics: some View {
        PrismGroup("Diagnostics", footer: "The log records imports, signing and installs. It never contains passwords.") {
            NavigationLink { DeviceIDView() } label: { PrismRow("Device UDID", value: udid.isEmpty ? "Not set" : "Saved", opens: true) }
                .buttonStyle(RowPressStyle())
            if let logURL {
                ShareLink(item: logURL) {
                    PrismRow("Export log file") { Image(systemName: "square.and.arrow.up").foregroundStyle(Prism.ink2).accessibilityHidden(true) }
                }
                .buttonStyle(RowPressStyle())
            } else {
                PrismRow("Export log file", detail: "Preparing") { StageCheck(state: .now).accessibilityHidden(true) }
                    .accessibilityElement(children: .combine)
            }
            Button(action: clearLog) { PrismRow("Clear log", value: logBytes > 0 ? StorageService.format(logBytes) : "Empty") }
                .buttonStyle(RowPressStyle())
                .disabled(logBytes == 0)
        }
    }

    private var about: some View {
        PrismGroup("About") {
            NavigationLink { PrivacyView() } label: { PrismRow("Privacy") { PrismChevron() } }.buttonStyle(RowPressStyle())
            if let url = Self.repository {
                Link(destination: url) {
                    PrismRow("Source on GitHub") {
                        Image(systemName: "arrow.up.right").font(.footnote.weight(.semibold)).foregroundStyle(Prism.ink2).accessibilityHidden(true)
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
        PrismScreen("Device UDID", style: .inline) {
            VStack(alignment: .leading, spacing: Space.x4) {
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
                        .buttonStyle(.app(.text))
                    } else {
                        Button { udid = "" } label: { Image(systemName: "xmark.circle.fill").foregroundStyle(Prism.ink2).frame(width: 44, height: 44) }
                            .buttonStyle(.plain)
                            .padding(.trailing, -Space.x3)
                            .accessibilityLabel("Clear")
                    }
                }
                .prismField(focused: focused)
                .prismEdge()
                Text("An app can\u{2019}t read this number by itself. Copy it from a computer and paste it here. It stays on this iPhone and only checks that your profiles include it.")
                    .prismText(.detail)
                    .foregroundStyle(Prism.ink2)
            }
            .padding(.top, Space.x5)
        }
        .scrollDismissesKeyboard(.interactively)
    }
}

// MARK: - Privacy

/// What stays on the device, and what the app is built with.
struct PrivacyView: View {
    var body: some View {
        PrismScreen("Privacy", style: .inline) {
            VStack(alignment: .leading, spacing: Space.x6) {
                statement("Passwords stay in the Keychain", "Certificate passwords are kept in this iPhone\u{2019}s Keychain and never leave it.")
                statement("Signing happens here", "Your .p12 and profile are never uploaded. The app is signed on this iPhone.")
                statement("The log has no secrets", "It records imports, signing and installs, never passwords.")
                PrismGroup("Built with") {
                    PrismRow("zsign", value: "MIT")
                    PrismRow("OpenSSL", value: "Apache 2.0")
                    PrismRow("ZIPFoundation", value: "MIT")
                }
                Text("CertSigner \(SettingsView.appVersion). It signs apps with your own certificates, for your own devices.")
                    .prismText(.detail)
                    .foregroundStyle(Prism.ink2)
            }
            .padding(.top, Space.x5)
        }
    }

    private func statement(_ title: String, _ text: String) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(title).prismText(.section).foregroundStyle(Prism.ink)
            Text(text).prismText(.detail).foregroundStyle(Prism.ink2)
        }
        .fixedSize(horizontal: false, vertical: true)
        .accessibilityElement(children: .combine)
    }
}

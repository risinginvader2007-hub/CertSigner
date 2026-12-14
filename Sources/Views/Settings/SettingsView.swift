import SwiftUI

struct SettingsView: View {
    @EnvironmentObject private var certificates: CertificateStore
    @EnvironmentObject private var library: LibraryStore
    @EnvironmentObject private var queue: SigningQueue
    @EnvironmentObject private var importer: ImportCoordinator
    @EnvironmentObject private var toasts: ToastCenter
    @AppStorage(SettingsKeys.appearance) private var appearance: AppearanceOption = .system
    @AppStorage(SettingsKeys.accent) private var accent = Accent.defaultID
    @AppStorage(SettingsKeys.deviceUDID) private var udid = ""
    @AppStorage(SettingsKeys.installMethod) private var installMethod: InstallMethod = .automatic
    @AppStorage(SettingsKeys.autoInstall) private var autoInstall = false
    @AppStorage(SettingsKeys.autoCloseInstall) private var autoCloseInstall = true
    @AppStorage(SettingsKeys.signingMode) private var signingMode: SigningMode = .compatibility
    @AppStorage(SettingsKeys.backgroundAnimation) private var backgroundAnimation = true
    @AppStorage(SettingsKeys.glowIntensityLight) private var lightGlow: GlowLevel = .normal
    @AppStorage(SettingsKeys.glowIntensityDark) private var darkGlow: GlowLevel = .normal
    @Environment(\.colorScheme) private var colorScheme
    @ObservedObject private var updates = UpdateService.shared
    @AppStorage(UpdateService.Keys.autoCheck) private var autoCheckUpdates = true
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var showCertificatePicker = false
    @AppStorage(SettingsKeys.deleteOriginal) private var deleteOriginal = true
    @AppStorage(SettingsKeys.defaultRemoveExtensions) private var defaultRemoveExtensions = false
    @AppStorage(SettingsKeys.defaultKeepBundleID) private var defaultKeepBundleID = false

    @EnvironmentObject private var signedApps: SignedAppsStore
    @ObservedObject private var storageModel = StorageModel.shared
    @State private var logURL: URL?

    private var updateStatus: String {
        UpdateService.settingsStatus(checkState: updates.checkState, dotBuild: updates.dotBuild,
                                     skippedBuild: updates.skippedBuild, installingBuild: updates.installingBuild)
    }

    private var appVersion: String {
        let version = Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "?"
        let build = Bundle.main.infoDictionary?["CFBundleVersion"] as? String ?? "?"
        return "\(version) (\(build))"
    }

    var body: some View {
        NavigationStack {
            Form {
                Group {
                    certificatesSection
                    signingSection
                    installSection
                    deviceSection
                    appearanceSection
                    storageSection
                    logSection
                    aboutSection
                }
                .listRowBackground(RowSurface())
                .softRowSeparators()
            }
            .scrollContentBackground(.hidden)
            .background(PrismGround())
            .navigationTitle("Settings")
            .onAppear { refreshStorage() }
            .refreshable { refreshStorage() }
        }
    }

    /// A Prism settings row label: 30 pt bevelled tile with a coloured glyph, then the title (and
    /// an optional second line).
    private func rowLabel(_ title: String, systemImage: String, tint: Color = Prism.ink, subtitle: String? = nil) -> some View {
        HStack(spacing: Space.x3) {
            IconTile(systemImage: systemImage, color: tint)
            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                    .font(.body.weight(.medium))
                    .foregroundStyle(Prism.ink)
                if let subtitle {
                    Text(subtitle)
                        .font(Prism.Typeface.footnote)
                        .foregroundStyle(Prism.ink2)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
        }
        .padding(.vertical, 3)
    }

    private func header(_ title: String) -> some View {
        SectionHeader(title).textCase(nil).padding(.horizontal, -Space.x1)
    }

    private func footer(_ text: String) -> some View {
        Text(text).font(Prism.Typeface.footnote).foregroundStyle(Prism.ink2)
    }

    // MARK: Certificates

    private var certificatesSection: some View {
        Section {
            NavigationLink {
                CertificatesView()
            } label: {
                HStack(spacing: Space.x3) {
                    rowLabel("Active certificate", systemImage: "checkmark.seal", tint: certificates.active == nil ? Prism.ink3 : Prism.ok)
                    Spacer(minLength: Space.x2)
                    Text(certificates.active?.displayName ?? "None")
                        .font(.body)
                        .foregroundStyle(Prism.ink2)
                        .lineLimit(1)
                        .truncationMode(.tail)
                        .layoutPriority(-1)
                }
            }
            if certificates.certificates.count > 1 {
                // Same bottom sheet as Home's "Switch" (long certificate names don't fit a menu).
                Button {
                    showCertificatePicker = true
                } label: {
                    HStack {
                        rowLabel("Switch certificate", systemImage: "arrow.left.arrow.right")
                        Spacer(minLength: Space.x2)
                        Image(systemName: "chevron.up.chevron.down")
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(Prism.ink3)
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(RowPressStyle())
                .sheet(isPresented: $showCertificatePicker) {
                    CertificatePickerSheet(title: "Active Certificate", selectedID: certificates.activeID) { id in
                        withAnimation(PrismMotion.animation(.selection, reduceMotion: reduceMotion)) { certificates.setActive(id) }
                        Haptics.success()
                    }
                    .sheetChrome()
                }
            }
            Button {
                importer.showCertificateImport = true
            } label: {
                HStack {
                    rowLabel("Add Certificate", systemImage: "plus", tint: Prism.rgb(0x3D6BFF))
                    Spacer(minLength: Space.x2)
                    PrismChevron()
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(RowPressStyle())
        } header: {
            header("Certificates")
        } footer: {
            footer("\(certificates.certificates.count) certificate\(certificates.certificates.count == 1 ? "" : "s"). Open Certificates to see details, rename or remove.")
        }
    }

    // MARK: Signing

    private var signingSection: some View {
        Section {
            VStack(alignment: .leading, spacing: Space.x2) {
                SlidingSegmentedControl(
                    selection: $signingMode,
                    options: SigningMode.allCases.map { .init(value: $0, title: $0.title) },
                    accessibilityTitle: "Signing mode"
                )
                Text(signingMode.detail)
                    .font(Prism.Typeface.footnote)
                    .foregroundStyle(Prism.ink2)
                    .fixedSize(horizontal: false, vertical: true)
                    .id(signingMode)
                    .transition(.opacity)
            }
            .padding(.vertical, Space.x2)
            .animation(PrismMotion.animation(.selection, reduceMotion: reduceMotion), value: signingMode)
            Toggle(isOn: $autoInstall) {
                rowLabel("Install after signing", systemImage: "arrow.down.to.line", tint: Prism.rgb(0x3D6BFF))
            }
            Toggle(isOn: $deleteOriginal) {
                rowLabel("Delete original IPA", systemImage: "trash", tint: Prism.bad)
            }
            Toggle(isOn: $defaultRemoveExtensions) {
                rowLabel("Remove extensions", systemImage: "puzzlepiece.extension", subtitle: "Default for Strict mode")
            }
            Toggle(isOn: $defaultKeepBundleID) {
                rowLabel("Keep bundle ID", systemImage: "number", subtitle: "Default for Strict mode")
            }
        } header: {
            header("Signing")
        } footer: {
            footer("Applies to every signing job (Quick Sign, Sources, re-sign); Review & Sign can override it per app.")
        }
        .onChange(of: autoInstall) { _ in Haptics.selection() }
        .onChange(of: deleteOriginal) { _ in Haptics.selection() }
    }

    private var installSection: some View {
        Section {
            NavigationLink {
                InstallSettingsView()
            } label: {
                HStack {
                    rowLabel("Install method", systemImage: "server.rack")
                    Spacer(minLength: Space.x2)
                    Text(installMethod.title)
                        .foregroundStyle(Prism.ink2)
                        .lineLimit(1)
                }
            }
            Toggle(isOn: $autoCloseInstall) {
                rowLabel("Close install sheet", systemImage: "checkmark.rectangle.stack", subtitle: "Automatically, once installed")
            }
            .onChange(of: autoCloseInstall) { _ in Haptics.selection() }
        } header: {
            header("Install")
        }
    }

    @ViewBuilder
    private var deviceSection: some View {
        Section {
            HStack(spacing: Space.x3) {
                IconTile(systemImage: "iphone", color: Prism.ink)
                TextField("Paste your UDID", text: $udid)
                    .font(.system(.body, design: .monospaced))
                    .foregroundStyle(Prism.ink)
                    .textInputAutocapitalization(.characters)
                    .autocorrectionDisabled()
                if !udid.isEmpty {
                    Button {
                        Haptics.selection()
                        withAnimation(PrismMotion.animation(.listEdit, reduceMotion: reduceMotion)) { udid = "" }
                    } label: {
                        Image(systemName: "xmark.circle.fill")
                            .font(.body)
                            .foregroundStyle(Prism.ink3)
                            .frame(width: 44, height: 44)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("Clear UDID")
                    .transition(.scale.combined(with: .opacity))
                }
            }
            .frame(minHeight: 44)
        } header: {
            header("This Device")
        } footer: {
            footer("Sideloaded apps can\u{2019}t read the UDID. Copy it from a computer, then paste it here. It\u{2019}s only used to check this iPhone is in your profiles.")
        }
    }

    // MARK: Appearance

    private var appearanceSection: some View {
        Section {
            // System segmented control; the switch cross-fades the whole screen (no white / black flash).
            SlidingSegmentedControl(
                selection: Binding(
                    get: { appearance },
                    set: { newValue in
                        AppearanceCrossfade.run(reduceMotion: reduceMotion) { appearance = newValue }
                    }
                ),
                options: AppearanceOption.allCases.map { option in
                    .init(value: option, title: option.title)
                },
                accessibilityTitle: "Appearance"
            )
            .padding(.vertical, Space.x2)

            AccentPicker(selection: $accent)
                .padding(.vertical, Space.x1)

            Toggle(isOn: $backgroundAnimation) {
                rowLabel("Background light", systemImage: "sparkles", tint: Prism.rgb(0x7A5CFF),
                         subtitle: "Your colour in the light behind every screen")
            }

            // Stored per appearance: this edits the one on screen (light or dark).
            VStack(alignment: .leading, spacing: Space.x2) {
                Text("Light strength")
                    .font(.body.weight(.medium))
                    .foregroundStyle(Prism.ink)
                SlidingSegmentedControl(
                    selection: colorScheme == .dark ? $darkGlow : $lightGlow,
                    options: GlowLevel.allCases.map { .init(value: $0, title: $0.title) },
                    accessibilityTitle: "Light strength"
                )
                Text(colorScheme == .dark
                     ? "How bright the background light is in dark mode. Light mode has its own setting."
                     : "How strong the background light is in light mode. Dark mode has its own setting.")
                    .font(Prism.Typeface.footnote)
                    .foregroundStyle(Prism.ink2)
            }
            .padding(.vertical, Space.x2)

            VStack(alignment: .leading, spacing: Space.x3) {
                Text("App icon")
                    .font(.body.weight(.medium))
                    .foregroundStyle(Prism.ink)
                AppIconPicker()
            }
            .padding(.vertical, Space.x2)
        } header: {
            header("Appearance")
        }
    }

    // MARK: Storage

    /// Imported IPAs no signing job still needs.
    private var unusedImportIDs: Set<String> {
        let pending = Set(queue.tasks.compactMap { task -> UUID? in
            if case .library(let id) = task.source { return id }
            return nil
        })
        return Set(library.apps.filter { !pending.contains($0.id) }.map(\.id.uuidString))
    }

    private func bytes(_ entries: [StorageEntry]) -> Int64 { entries.reduce(0) { $0 + $1.bytes } }

    private var cacheBytes: Int64 { storageModel.report?.bytes(.cache) ?? 0 }
    private var unusedImportBytes: Int64 {
        let unused = unusedImportIDs
        return bytes(storageModel.report?.entries(.imports).filter { unused.contains($0.key) } ?? [])
    }
    private var appLogBytes: Int64 {
        bytes(storageModel.report?.entries(.logs).filter { $0.name == "App log" } ?? [])
    }
    /// Cache + unused imported IPAs + logs older than 30 days.
    private var reclaimableBytes: Int64 {
        cacheBytes + unusedImportBytes + bytes(storageModel.report?.oldLogs ?? [])
    }

    @ViewBuilder
    private var storageSection: some View {
        Section {
            StorageSummaryCard(report: storageModel.report, calculating: storageModel.calculating,
                               reclaimable: reclaimableBytes, onRefresh: refreshStorage)
            if let report = storageModel.report {
                ForEach(StorageCategory.allCases) { category in
                    NavigationLink {
                        StorageCategoryView(category: category)
                    } label: {
                        StorageCategoryRow(category: category, report: report)
                    }
                }
                storageExtras(report)
            } else {
                LoadingSkeleton(rows: 5)
                    .padding(.vertical, Space.x1)
            }
        } header: {
            header("Storage")
        }
        // Actions sit under the card as buttons, so the card keeps all four rounded corners.
        Section {
            storageAction(title: "Clear Cache", systemImage: "sparkles", bytes: cacheBytes, tint: nil) {
                let freed = cacheBytes
                CacheService.clear()
                finishStorageAction(freed: freed)
            }
            storageAction(title: "Remove Unused IPAs", systemImage: "trash", bytes: unusedImportBytes, tint: Theme.danger) {
                let freed = unusedImportBytes
                withAnimation(PrismMotion.animation(.listEdit, reduceMotion: reduceMotion)) { removeUnusedImports() }
                finishStorageAction(freed: freed)
            }
        }
    }

    /// A full-width action in the shared button style that says how much it frees.
    private func storageAction(title: String, systemImage: String, bytes: Int64, tint: Color?,
                               action: @escaping () -> Void) -> some View {
        PrimaryButton(title: bytes > 0 ? "\(title) · \(StorageService.format(bytes))" : "\(title) · Nothing to clear",
                      systemImage: systemImage, style: .tinted, action: action)
            .disabled(bytes <= 0 || storageModel.report == nil)
            .environment(\.themeAccent, tint ?? Prism.ink)
            .buttonRow()
    }

    @ViewBuilder
    private func storageExtras(_ report: StorageReport) -> some View {
        let tips = storageTips(report)
        if !tips.isEmpty || report.oldestSignedApp != nil || report.largestItem != nil {
            VStack(alignment: .leading, spacing: Space.x2) {
                ForEach(tips, id: \.self) { tip in
                    Label(tip, systemImage: "lightbulb.fill")
                        .font(TypeScale.caption)
                        .foregroundStyle(Prism.warn)
                        .fixedSize(horizontal: false, vertical: true)
                }
                if let largest = report.largestItem {
                    Label("Largest item: \(largest.name) · \(StorageService.format(largest.bytes))", systemImage: "arrow.up.circle")
                        .font(TypeScale.caption)
                        .foregroundColor(SemanticColor.textSecondary)
                        .lineLimit(1)
                        .truncationMode(.middle)
                }
                if let oldest = report.oldestSignedApp, let date = oldest.date {
                    Label("Oldest signed app: \(oldest.name) · \(date.formatted(date: .abbreviated, time: .omitted))",
                          systemImage: "clock")
                        .font(TypeScale.caption)
                        .foregroundColor(SemanticColor.textSecondary)
                        .lineLimit(1)
                        .truncationMode(.middle)
                }
            }
            .padding(.vertical, Space.x1)
        }
    }

    private func storageTips(_ report: StorageReport) -> [String] {
        var tips: [String] = []
        if report.bytes(.cache) > 50 * 1_000_000 {
            tips.append("The cache is over 50 MB. Clearing it is safe; files are recreated when needed.")
        }
        if report.bytes(.logs) > 10 * 1_000_000 {
            tips.append("Logs are over 10 MB. Export them below if you need them, then clear them.")
        }
        return tips
    }

    private func finishStorageAction(freed: Int64) {
        Haptics.impact(.light)
        toasts.show(freed > 0 ? "Freed \(StorageService.format(freed))" : "Nothing to clear", kind: .success)
        refreshStorage()
    }

    private func refreshStorage() {
        storageModel.refresh(signedApps: signedApps, library: library, certificates: certificates)
    }

    private func removeUnusedImports() {
        let pending = Set(queue.tasks.compactMap { task -> UUID? in
            if case .library(let id) = task.source { return id }
            return nil
        })
        let unused = library.apps.filter { !pending.contains($0.id) }
        unused.forEach { library.delete($0) }
    }

    // MARK: Log

    private var logSection: some View {
        Section {
            // Both log actions are buttons (same capsule as Clear Log), not a row next to a pill.
            if let logURL {
                ShareLink(item: logURL) {
                    Label("Export Log File", systemImage: "square.and.arrow.up")
                }
                .buttonStyle(.app(.secondary))
                .buttonRow()
            } else {
                Button {} label: {
                    Label("Preparing log\u{2026}", systemImage: "doc.text")
                }
                .buttonStyle(.app(.secondary))
                .disabled(true)
                .buttonRow()
            }
            storageAction(title: "Clear Log", systemImage: "trash", bytes: appLogBytes, tint: Theme.danger) {
                let freed = appLogBytes
                AppLog.clear()
                finishStorageAction(freed: freed)
                Task {
                    try? await Task.sleep(nanoseconds: 200_000_000)
                    logURL = AppLog.exportCopy()
                }
            }
        } header: {
            header("Diagnostics")
        } footer: {
            footer("The log records imports, signing and install events. It never contains passwords.")
        }
        .task { logURL = AppLog.exportCopy() }
    }

    // MARK: About

    private var aboutSection: some View {
        Section {
            Button {
                Haptics.impact(.light)
                updates.sheetShown = true
            } label: {
                HStack(spacing: Space.x3) {
                    PrismMarkTile(side: 30)
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Updates")
                            .font(.body.weight(.medium))
                            .foregroundStyle(Prism.ink)
                        Text(updateStatus)
                            .font(Prism.Typeface.footnote)
                            .foregroundStyle(updates.showsDot ? Prism.ink : Prism.ink2)
                            .lineLimit(1)
                    }
                    Spacer(minLength: Space.x2)
                    NotificationDot(visible: updates.showsDot)
                    PrismChevron()
                }
                .padding(.vertical, 3)
                .contentShape(Rectangle())
            }
            .buttonStyle(RowPressStyle())
            .accessibilityValue(updates.showsDot ? "Update available" : "")
            Toggle(isOn: $autoCheckUpdates) {
                rowLabel("Check automatically", systemImage: "arrow.clockwise")
            }
            NavigationLink {
                PrivacyView(appVersion: appVersion)
            } label: {
                rowLabel("Privacy", systemImage: "lock", tint: Prism.ok, subtitle: "Keys stay in this iPhone\u{2019}s Keychain")
            }
            HStack {
                rowLabel("Version", systemImage: "info.circle")
                Spacer()
                Text(appVersion)
                    .font(.body)
                    .monospacedDigit()
                    .foregroundStyle(Prism.ink2)
            }
            .accessibilityElement(children: .combine)
            if let url = URL(string: "https://github.com/risinginvader2007-hub/CertSigner") {
                Link(destination: url) {
                    HStack {
                        rowLabel("Source on GitHub", systemImage: "chevron.left.forwardslash.chevron.right")
                        Spacer()
                        Image(systemName: "arrow.up.right")
                            .font(.footnote.weight(.semibold))
                            .foregroundStyle(Prism.ink3)
                    }
                }
            }
        } header: {
            header("About")
        }
    }
}

/// About → Privacy: what stays on the device and what the app is built with.
struct PrivacyView: View {
    let appVersion: String

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: Space.x5) {
                CardSection("On this iPhone") {
                    Label("Certificate passwords are stored in the iOS Keychain and never leave the device.", systemImage: "lock")
                    PrismHairline(inset: 0)
                    Label("Signing runs on the iPhone. Your .p12 and profile are never uploaded.", systemImage: "iphone")
                    PrismHairline(inset: 0)
                    Label("The diagnostics log never contains passwords.", systemImage: "doc.text")
                }
                CardSection("Built with") {
                    Text("zsign (MIT), OpenSSL and ZIPFoundation.")
                    Text("CertSigner signs apps with your own certificates for your own devices.")
                        .foregroundStyle(Prism.ink2)
                }
                Text("CertSigner \(appVersion)")
                    .font(Prism.Typeface.footnote)
                    .foregroundStyle(Prism.ink3)
                    .frame(maxWidth: .infinity)
            }
            .font(.subheadline)
            .foregroundStyle(Prism.ink)
            .padding(.horizontal, Prism.Metrics.margin)
            .padding(.vertical, Space.x4)
        }
        .background(PrismGround())
        .navigationTitle("Privacy")
        .navigationBarTitleDisplayMode(.inline)
    }
}

/// The brand-neutral optical mark: a dark crystal tile with a thin triangle and the spectrum
/// leaving it (Updates row, update sheet). Static.
struct PrismMarkTile: View {
    var side: CGFloat = 30

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: side * 0.27, style: .continuous)
        ZStack {
            shape.fill(LinearGradient(colors: [Prism.rgb(0x2A3350), Prism.rgb(0x0A0E1B)], startPoint: .top, endPoint: .bottom))
            LinearGradient(colors: Prism.spectrum, startPoint: .leading, endPoint: .trailing)
                .frame(width: side * 0.42, height: side * 0.16)
                .rotationEffect(.degrees(-12))
                .offset(x: side * 0.2, y: side * 0.05)
                .blur(radius: side * 0.02)
            Image(systemName: "triangle")
                .font(.system(size: side * 0.5, weight: .light))
                .foregroundStyle(.white)
                .offset(x: -side * 0.06)
            shape.strokeBorder(LinearGradient(colors: [.white.opacity(0.35), .clear], startPoint: .top, endPoint: .center), lineWidth: 0.75)
        }
        .frame(width: side, height: side)
        .clipShape(shape)
        .shadow(color: .black.opacity(0.25), radius: 3, x: 0, y: 2)
        .accessibilityHidden(true)
    }
}

/// Accent swatches, grouped Solid / Blended with a sliding switch. One selection ring slides from
/// the old swatch to the new one (matchedGeometryEffect follower driven by local state, so it
/// animates with @AppStorage too). Blended ends with the user's custom blends and "+".
struct AccentPicker: View {
    @Binding var selection: String

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @ObservedObject private var library = AccentLibrary.shared
    @Namespace private var namespace
    @State private var shown: String?
    @State private var group: Accent.Group
    @State private var showCustom = false

    init(selection: Binding<String>) {
        _selection = selection
        _group = State(initialValue: Accent.resolve(id: selection.wrappedValue).group)
    }

    private var currentID: String { shown ?? selection }
    private var current: Accent { Accent.resolve(id: currentID) }
    private var visible: [Accent] { group == .solid ? Accent.solids : Accent.blends + library.customs }
    private var animation: Animation { PrismMotion.animation(.selection, reduceMotion: reduceMotion) }

    var body: some View {
        VStack(alignment: .leading, spacing: Space.x3) {
            SlidingSegmentedControl(
                selection: $group,
                options: Accent.Group.allCases.map { .init(value: $0, title: $0.title) },
                accessibilityTitle: "Accent type"
            )
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: Space.x3) {
                    ForEach(visible) { option in
                        swatch(option)
                    }
                    if group == .blended { addButton }
                }
                .background {
                    if visible.contains(where: { $0.id == currentID }) {
                        Circle()
                            .strokeBorder(Prism.ink, lineWidth: 2)
                            .matchedGeometryEffect(id: currentID, in: namespace, properties: .frame, isSource: false)
                            .allowsHitTesting(false)
                    }
                }
                .padding(.vertical, Space.hair)
                .padding(.horizontal, Space.hair)
            }
            .id(group)
            .transition(.opacity)
            HStack(spacing: Space.x2) {
                Capsule()
                    .fill(LinearGradient(colors: current.colors, startPoint: .topLeading, endPoint: .bottomTrailing))
                    .frame(width: 28, height: 10)
                Text(current.name)
                    .font(TypeScale.caption)
                    .foregroundStyle(Prism.ink2)
                    .lineLimit(1)
                if current.isCustom {
                    Text("· hold its swatch to delete")
                        .font(.caption2)
                        .foregroundStyle(Prism.ink2)
                        .lineLimit(1)
                        .minimumScaleFactor(0.8)
                }
            }
            .accessibilityElement(children: .combine)
            .accessibilityLabel("Selected accent: \(current.name)")
        }
        .animation(Motion.fade, value: group)
        .onChange(of: selection) { newValue in
            guard shown != newValue else { return }
            withAnimation(animation) { shown = newValue }
        }
        .sheet(isPresented: $showCustom) {
            CustomBlendSheet { name, hex in
                let accent = library.add(name: name, hex: hex)
                select(accent.id)
            }
            .sheetChrome()
        }
    }

    private func select(_ id: String) {
        guard id != selection else { return }
        Haptics.selection()
        withAnimation(animation) {
            shown = id
            selection = id
        }
    }

    @ViewBuilder
    private func swatch(_ option: Accent) -> some View {
        let selected = currentID == option.id
        let button = Button {
            select(option.id)
        } label: {
            ZStack {
                // Prism swatch: a lit sphere (key light top-left, contact shadow below).
                Circle()
                    .fill(LinearGradient(colors: option.colors, startPoint: .topLeading, endPoint: .bottomTrailing))
                    .overlay(Circle().fill(RadialGradient(colors: [.white.opacity(0.55), .clear], center: UnitPoint(x: 0.32, y: 0.28),
                                                          startRadius: 0, endRadius: 14)))
                    .overlay(Circle().strokeBorder(Color.black.opacity(0.08), lineWidth: 0.5))
                    .frame(width: 32, height: 32)
                    .shadow(color: option.tint.opacity(0.35), radius: 4, x: 0, y: 3)
            }
            .frame(width: 44, height: 44)
            .background(
                Circle().fill(Color.clear).frame(width: 42, height: 42)
                    .matchedGeometryEffect(id: option.id, in: namespace, properties: .frame, isSource: true)
            )
        }
        .buttonStyle(PressableButtonStyle(scale: 0.85))
        .accessibilityLabel(option.name)
        .accessibilityAddTraits(selected ? .isSelected : [])

        if option.isCustom {
            // Long press: delete this custom blend.
            button.contextMenu {
                Button(role: .destructive) {
                    Haptics.impact(.light)
                    if selection == option.id { select(Accent.defaultID) }
                    withAnimation(Motion.smooth) { library.delete(option.id) }
                } label: {
                    Label("Delete \(option.name)", systemImage: "trash")
                }
            }
        } else {
            button
        }
    }

    private var addButton: some View {
        Button {
            Haptics.impact(.light)
            showCustom = true
        } label: {
            Image(systemName: "plus")
                .font(.subheadline.weight(.bold))
                .foregroundStyle(Prism.ink2)
                .frame(width: 32, height: 32)
                .background(Circle().strokeBorder(Prism.line2, lineWidth: 1.5))
                .frame(width: 44, height: 44)
                .contentShape(Circle())
        }
        .buttonStyle(PressableButtonStyle(scale: 0.85))
        .accessibilityLabel("Custom blend")
    }
}

/// "Custom blend": two colours, a live preview, a name, Save.
struct CustomBlendSheet: View {
    let onSave: (_ name: String, _ hex: [String]) -> Void

    @Environment(\.dismiss) private var dismiss
    @State private var first = Color(red: 0.0, green: 0.71, blue: 0.86)
    @State private var second = Color(red: 0.77, green: 0.3, blue: 1.0)
    @State private var name = ""

    private var hex: [String] {
        let traits = UITraitCollection(userInterfaceStyle: .light)
        return [RGBA(first, traits: traits).hex, RGBA(second, traits: traits).hex]
    }

    var body: some View {
        // Live preview: the swatch, a button and small text exactly as the app will draw them.
        let accent = Accent(id: "preview", name: name, hex: hex)
        return NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: Space.x5) {
                    VStack(spacing: Space.x4) {
                        Circle()
                            .fill(LinearGradient(colors: accent.colors, startPoint: .topLeading, endPoint: .bottomTrailing))
                            .frame(width: 84, height: 84)
                            .overlay(Circle().strokeBorder(Color.white.opacity(0.25), lineWidth: Border.width))
                        Text("Preview")
                            .font(.body.weight(.semibold))
                            .foregroundColor(accent.onAccent)
                            .frame(maxWidth: .infinity)
                            .frame(height: AppButtonStyle.height)
                            .background(Capsule().fill(LinearGradient(colors: accent.gradient, startPoint: .topLeading, endPoint: .bottomTrailing)))
                        Label("Small text and icons use this colour", systemImage: "paintbrush.pointed.fill")
                            .font(TypeScale.caption)
                            .foregroundColor(accent.tint)
                    }
                    .frame(maxWidth: .infinity)
                    .padding(Space.x4)
                    .prismContent(cornerRadius: 24)
                    .accessibilityElement(children: .ignore)
                    .accessibilityLabel("Gradient preview")

                    VStack(spacing: 0) {
                        ColorPicker("Start colour", selection: $first, supportsOpacity: false)
                            .padding(.vertical, Space.x3)
                        PrismHairline(inset: 0)
                        ColorPicker("End colour", selection: $second, supportsOpacity: false)
                            .padding(.vertical, Space.x3)
                        PrismHairline(inset: 0)
                        TextField("Name (optional)", text: $name)
                            .padding(.vertical, Space.x3)
                    }
                    .padding(.horizontal, Space.x4)
                    .prismContent(cornerRadius: 24)

                    PrimaryButton(title: "Save Blend", systemImage: "checkmark") {
                        onSave(name, hex)
                        dismiss()
                    }
                }
                .padding(.horizontal, Prism.Metrics.margin)
                .padding(.vertical, Space.x4)
            }
            .navigationTitle("Custom Blend")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }
                }
            }
        }
        .presentationDetents([.large])
    }
}

/// Alternate app icons declared in the asset catalog (see project.yml).
struct AppIconPicker: View {
    private struct Option: Identifiable {
        let id: String
        let title: String
        /// nil = primary icon.
        let iconName: String?
        let preview: String
    }

    private let options = [
        Option(id: "default", title: "Ocean", iconName: nil, preview: "IconPreview-Default"),
        Option(id: "sunset", title: "Sunset", iconName: "AppIcon-Sunset", preview: "IconPreview-Sunset"),
        Option(id: "mint", title: "Mint", iconName: "AppIcon-Mint", preview: "IconPreview-Mint"),
        Option(id: "midnight", title: "Midnight", iconName: "AppIcon-Midnight", preview: "IconPreview-Midnight")
    ]

    @EnvironmentObject private var toasts: ToastCenter
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Namespace private var ringSpace
    @ObservedObject private var icons = AppIconStore.shared

    /// Space between the icon/label and the ring; the ring's radius is concentric with the icon's.
    private static let ringInset: CGFloat = 6
    private static let iconRadius = Radius.sm
    private var current: String? { icons.selected }

    private var currentOption: Option {
        options.first { $0.iconName == current } ?? options[0]
    }

    private var selectionAnimation: Animation { PrismMotion.animation(.selection, reduceMotion: reduceMotion) }

    var body: some View {
        VStack(alignment: .leading, spacing: Space.x3) {
            // Live preview: the chosen icon as it sits on the Home Screen.
            HStack(spacing: Space.x4) {
                Image(currentOption.preview)
                    .resizable()
                    .frame(width: 72, height: 72)
                    .clipShape(RoundedRectangle(cornerRadius: Radius.md, style: .continuous))
                    .overlay(RoundedRectangle(cornerRadius: Radius.md, style: .continuous).strokeBorder(Color.white.opacity(0.2), lineWidth: 0.75))
                    .shadow(color: Prism.rgb(0x1E2860).opacity(0.22), radius: 10, x: 0, y: 6)
                    .id(currentOption.id)
                    .transition(.scale(scale: 0.85).combined(with: .opacity))
                VStack(alignment: .leading, spacing: Space.hair) {
                    Text("CertSigner").font(.subheadline.weight(.semibold)).foregroundStyle(Prism.ink)
                    Text("\(currentOption.title) icon").font(.caption).foregroundStyle(Prism.ink2)
                }
            }
            .accessibilityElement(children: .combine)
            .accessibilityLabel("Current icon: \(currentOption.title)")
            picker
        }
        .onAppear { icons.sync() }
    }

    private var picker: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: Space.x4) {
                ForEach(options) { option in
                    let selected = current == option.iconName
                    Button {
                        select(option)
                    } label: {
                        VStack(spacing: Space.x2) {
                            Image(option.preview)
                                .resizable()
                                .frame(width: 58, height: 58)
                                .clipShape(RoundedRectangle(cornerRadius: Self.iconRadius, style: .continuous))
                            Text(option.title)
                                .font(.caption2.weight(selected ? .bold : .regular))
                                .foregroundStyle(selected ? Prism.ink : Prism.ink2)
                        }
                        .padding(Self.ringInset)
                        .background(
                            // Where the single sliding ring sits when this icon is selected.
                            RoundedRectangle(cornerRadius: Self.iconRadius + Self.ringInset, style: .continuous)
                                .fill(Color.clear)
                                .matchedGeometryEffect(id: option.id, in: ringSpace, properties: .frame, isSource: true)
                        )
                        .contentShape(RoundedRectangle(cornerRadius: Self.iconRadius + Self.ringInset, style: .continuous))
                    }
                    .buttonStyle(PressableButtonStyle(scale: 0.94))
                    .accessibilityLabel("\(option.title) icon")
                    .accessibilityAddTraits(selected ? .isSelected : [])
                }
            }
            .background {
                RoundedRectangle(cornerRadius: Self.iconRadius + Self.ringInset, style: .continuous)
                    .strokeBorder(Prism.ink, lineWidth: 2)
                    .matchedGeometryEffect(id: currentOption.id, in: ringSpace, properties: .frame, isSource: false)
                    .allowsHitTesting(false)
            }
            // Room around the grid so the ring is never clipped by the scroll view or the card.
            .padding(.horizontal, Space.x1)
            .padding(.vertical, Space.x2)
        }
        .padding(.horizontal, -Space.x1)
    }

    private func select(_ option: Option) {
        guard current != option.iconName else { return }
        guard icons.supportsAlternateIcons else {
            toasts.show("This copy of CertSigner can\'t change its icon.", kind: .warning)
            return
        }
        icons.select(option.iconName, animation: selectionAnimation) { message in
            toasts.show("Couldn't change icon: \(message)", kind: .error)
        }
    }
}


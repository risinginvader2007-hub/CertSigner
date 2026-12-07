import SwiftUI

/// Review an imported IPA: options + certificate + pre-sign checks → queue the sign job.
struct SignAppSheet: View {
    let app: LibraryApp
    /// Quick Sign: queue immediately with defaults if the pre-sign checks pass.
    var autoStart: Bool = false
    /// Remove the staged IPA if the sheet closes without queuing a job.
    var discardIfUnsigned: Bool = false
    /// Install after signing regardless of the saved "Install when done" setting.
    var installWhenDone: Bool = false

    @EnvironmentObject private var certificates: CertificateStore
    @EnvironmentObject private var library: LibraryStore
    @EnvironmentObject private var queue: SigningQueue
    @EnvironmentObject private var toasts: ToastCenter
    @EnvironmentObject private var router: TabRouter
    @EnvironmentObject private var importer: ImportCoordinator
    @Environment(\.dismiss) private var dismiss
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @AppStorage(SettingsKeys.deviceUDID) private var udid = ""
    @AppStorage(SettingsKeys.autoInstall) private var autoInstall = false

    @State private var certificateID: UUID?
    @State private var options = SigningOptions()
    @State private var keepOriginalBundleID = false
    @State private var prefilled = false
    @State private var installAfter = false
    @State private var showCertificatePicker = false
    /// Per-app override of the Settings signing mode.
    @State private var mode: SigningMode = SigningMode.defaultMode
    /// Passed checks start collapsed; failing / unchecked ones are always open.
    @State private var expandedChecks: Set<String> = []
    @State private var showsPassed = false
    @State private var showsProfile = false
    /// True once the job is queued (the staged IPA must then be kept).
    @State private var submission: SubmissionGate<UUID>?
    private var started: Bool { submission?.hasSubmitted == true }
    @State private var shakes = 0
    @State private var appeared = false

    private var certificate: Certificate? {
        certificates.certificates.first { $0.id == certificateID }
    }

    private var isCompatibility: Bool { mode == .compatibility }

    private var effectiveBundleID: String {
        if isCompatibility || keepOriginalBundleID { return app.bundleID }
        return options.trimmedBundleID.isEmpty ? app.bundleID : options.trimmedBundleID
    }

    private var issues: [SigningIssue] {
        SigningValidator.validate(
            certificate: certificate,
            bundleID: effectiveBundleID,
            originalBundleID: app.bundleID,
            extensionIDs: app.extensions,
            removeExtensions: isCompatibility ? false : options.removeExtensions,
            udid: udid,
            mode: mode
        )
    }

    private var checks: [PreSignCheck] {
        SigningValidator.checks(
            certificate: certificate,
            bundleID: effectiveBundleID,
            originalBundleID: app.bundleID,
            extensionIDs: app.extensions,
            removeExtensions: isCompatibility ? false : options.removeExtensions,
            udid: udid,
            mode: mode
        )
    }

    private var errors: [SigningIssue] { issues.filter { $0.severity == .error } }
    private var warnings: [SigningIssue] { issues.filter { $0.severity == .warning } }
    private var hasErrors: Bool { !errors.isEmpty }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: Space.x4) {
                    header
                        .opacity(appeared ? 1 : 0)
                        .offset(y: appeared || reduceMotion ? 0 : 8)
                    if certificates.certificates.isEmpty {
                        noCertificateCard
                    } else {
                        certificateSection
                        modeSection
                        checksSection
                        optionsSection
                    }
                }
                .padding(.horizontal, Prism.Metrics.margin)
                .padding(.top, Space.x2)
                .padding(.bottom, Space.x6)
                .animation(PrismMotion.animation(.sheetContent, reduceMotion: reduceMotion), value: checks)
                .animation(PrismMotion.animation(.sheetContent, reduceMotion: reduceMotion), value: keepOriginalBundleID)
                .animation(PrismMotion.animation(.selection, reduceMotion: reduceMotion), value: mode)
            }
            .safeAreaInset(edge: .bottom, spacing: 0) {
                if !certificates.certificates.isEmpty {
                    PrimaryButton(title: hasErrors ? "Fix the issues above" : "Sign \(app.name)", systemImage: "checkmark.seal",
                                  playsActivationHaptic: false) { start() }
                        .disabled(hasErrors)
                        .shake(shakes)
                        .padding(.horizontal, Prism.Metrics.margin)
                        .padding(.top, Space.x2)
                        .padding(.bottom, Space.x3)
                }
            }
            .scrollDismissesKeyboard(.interactively)
            .navigationTitle("Review & Sign")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }
                }
            }
            .modifier(ToastHost(center: toasts))
            .sheet(isPresented: $showCertificatePicker) {
                CertificatePickerSheet(title: "Certificate", selectedID: certificateID) { id in
                    withAnimation(PrismMotion.animation(.selection, reduceMotion: reduceMotion)) { certificateID = id }
                }
                .sheetChrome()
            }
        }
        .onAppear {
            prefill()
            withAnimation(PrismMotion.animation(.sheetContent, reduceMotion: reduceMotion)) { appeared = true }
            if autoStart && !started {
                if hasErrors {
                    toasts.show("Quick Sign paused. Review the checks before signing.", kind: .warning)
                } else {
                    start()
                }
            }
        }
        .onDisappear {
            if discardIfUnsigned && !started {
                library.delete(app)
            }
        }
        .onChange(of: certificateID) { _ in
            guard prefilled, !keepOriginalBundleID else { return }
            options.bundleID = SigningValidator.suggestedBundleID(appBundleID: app.bundleID, profile: certificate?.profile)
        }
        .onChange(of: keepOriginalBundleID) { keep in
            options.bundleID = keep ? "" : SigningValidator.suggestedBundleID(appBundleID: app.bundleID, profile: certificate?.profile)
            Haptics.selection()
        }
    }

    // MARK: Sections

    /// PrismF-ReviewSign: icon left, name, bundle ID in SF Mono, "version · size · extensions".
    private var header: some View {
        HStack(alignment: .center, spacing: Space.x4) {
            PrismLitIcon(id: app.id, image: library.icons[app.id], name: app.name, size: 76)
            VStack(alignment: .leading, spacing: 3) {
                Text(app.name)
                    .font(Prism.Typeface.title2)
                    .tracking(-0.4)
                    .foregroundStyle(Prism.ink)
                    .lineLimit(2)
                Text(app.bundleID)
                    .font(.system(.subheadline, design: .monospaced))
                    .foregroundStyle(Prism.ink2)
                    .identifierText()
                Text(metaLine)
                    .font(.subheadline)
                    .foregroundStyle(Prism.ink2)
                    .lineLimit(1)
            }
            Spacer(minLength: 0)
        }
        .padding(.vertical, Space.x2)
        .accessibilityElement(children: .combine)
    }

    private var metaLine: String {
        var parts = [app.version, app.size.byteString]
        if !app.extensions.isEmpty {
            parts.append("\(app.extensions.count) extension\(app.extensions.count == 1 ? "" : "s")")
        }
        return parts.joined(separator: " · ")
    }

    private var noCertificateCard: some View {
        VStack(spacing: Space.x3) {
            PrismSealTile(side: 52)
            Text("Add a certificate to sign")
                .font(Prism.Typeface.title2)
                .foregroundStyle(Prism.ink)
            Text("Import your .p12 and matching profile, then come back to this app.")
                .font(.subheadline)
                .foregroundStyle(Prism.ink2)
                .multilineTextAlignment(.center)
            PrimaryButton(title: "Import Certificate", systemImage: "square.and.arrow.down") {
                dismiss()
                importer.showCertificateImport = true
            }
            .padding(.top, Space.x2)
        }
        .frame(maxWidth: .infinity)
        .padding(Space.x5)
        .prismContent(cornerRadius: 30)
    }

    /// The signing identity: seal, name, "Type · N days left", Change. The raw profile data (App ID,
    /// entitlements) folds out below it.
    private var certificateSection: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: Space.x3) {
                PrismSealTile(side: 40)
                VStack(alignment: .leading, spacing: 2) {
                    Text(certificate?.displayName ?? "Choose a certificate")
                        .font(.body.weight(.semibold))
                        .foregroundStyle(Prism.ink)
                        .identifierText(minimumScale: 0.85)
                    if let certificate {
                        Text(certificateLine(certificate))
                            .font(Prism.Typeface.footnote)
                            .foregroundStyle(certificate.status() == .expired ? Prism.bad : Prism.ink2)
                            .lineLimit(1)
                    }
                }
                Spacer(minLength: Space.x2)
                Button("Change") { showCertificatePicker = true }
                    .buttonStyle(.app(.tinted, size: .compact))
                    .accessibilityLabel("Change certificate, \(certificate?.displayName ?? "none")")
            }
            .padding(.horizontal, Space.x4)
            .frame(minHeight: 72)
            if let profile = certificate?.profile {
                PrismHairline(inset: Space.x4)
                Button {
                    Haptics.selection()
                    withAnimation(PrismMotion.animation(.sheetContent, reduceMotion: reduceMotion)) { showsProfile.toggle() }
                } label: {
                    HStack {
                        Text("App ID")
                            .font(.subheadline.weight(.medium))
                            .foregroundStyle(Prism.ink)
                        Spacer(minLength: Space.x2)
                        Text(profile.bundleIDPattern)
                            .font(.system(.footnote, design: .monospaced))
                            .foregroundStyle(Prism.ink2)
                            .identifierText()
                        Image(systemName: "chevron.down")
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(Prism.ink3)
                            .rotationEffect(.degrees(showsProfile ? 180 : 0))
                    }
                    .padding(.horizontal, Space.x4)
                    .frame(minHeight: 44)
                    .contentShape(Rectangle())
                }
                .buttonStyle(RowPressStyle())
                .accessibilityHint(showsProfile ? "Hides the profile data" : "Shows the profile data")
                if showsProfile {
                    // Raw data as read from the profile, to verify the App ID / wildcard decision.
                    ProfileRawDataView(profile: profile, compactEntitlements: true)
                        .padding(.horizontal, Space.x4)
                        .padding(.bottom, Space.x3)
                        .transition(.opacity)
                }
            }
        }
        .prismContent(cornerRadius: 24)
        .clipShape(RoundedRectangle(cornerRadius: 24, style: .continuous))
    }

    private func certificateLine(_ certificate: Certificate) -> String {
        let type = certificate.profile?.type.rawValue ?? "Profile unreadable"
        switch certificate.status() {
        case .valid(let days), .expiringSoon(let days): return "\(type) · \(days) day\(days == 1 ? "" : "s") left"
        case .expired: return "\(type) · expired"
        case .unknown: return type
        }
    }

    private var modeSection: some View {
        VStack(alignment: .leading, spacing: Space.x2) {
            SlidingSegmentedControl(
                selection: $mode,
                options: SigningMode.allCases.map { .init(value: $0, title: $0.title) },
                accessibilityTitle: "Signing mode"
            )
            Text(mode.detail)
                .font(Prism.Typeface.footnote)
                .foregroundStyle(Prism.ink2)
                .fixedSize(horizontal: false, vertical: true)
                .padding(.horizontal, Space.x1)
                .id(mode)
                .transition(.opacity)
        }
    }

    /// PrismF-ReviewSign: passed checks fold into one "N checks passed" row (tap for each one);
    /// anything not passed, every warning and every blocking issue gets its own row.
    private var checksSection: some View {
        let list = checks
        let passed = list.filter { $0.state == .pass }
        let open = list.filter { $0.state != .pass }
        return PrismGroup(cornerRadius: 24) {
            if !passed.isEmpty {
                Button {
                    Haptics.selection()
                    withAnimation(PrismMotion.animation(.sheetContent, reduceMotion: reduceMotion)) { showsPassed.toggle() }
                } label: {
                    checkRow(state: .ok,
                             title: passed.count == list.count ? "\(passed.count) checks passed" : "\(passed.count) of \(list.count) checks passed",
                             detail: showsPassed ? nil : passed.map(\.title).joined(separator: ", "),
                             chevron: true)
                }
                .buttonStyle(RowPressStyle())
                .accessibilityHint(showsPassed ? "Hides the checks" : "Shows each check")
                if showsPassed {
                    ForEach(passed) { check in
                        checkRow(state: .ok, title: check.title, detail: check.detail, compact: true)
                            .transition(.opacity)
                    }
                }
            }
            ForEach(open) { check in
                PrismHairline(inset: 56)
                checkRow(state: check.state == .fail ? .bad : .warn, title: check.title, detail: check.detail)
            }
            ForEach(warnings) { issue in
                PrismHairline(inset: 56)
                checkRow(state: .warn, title: issue.message, detail: nil)
            }
            ForEach(errors) { issue in
                PrismHairline(inset: 56)
                checkRow(state: .bad, title: issue.message, detail: nil)
            }
        }
    }

    private func checkRow(state: PrismCheck.Kind, title: String, detail: String?, chevron: Bool = false, compact: Bool = false) -> some View {
        HStack(alignment: .top, spacing: Space.x3) {
            PrismCheck(state: state, size: compact ? 20 : 24)
                .padding(.top, 2)
                .padding(.leading, compact ? 2 : 0)
                .frame(width: 24)
            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                    .font(compact ? .subheadline.weight(.medium) : .body.weight(.medium))
                    .foregroundStyle(Prism.ink)
                    .fixedSize(horizontal: false, vertical: true)
                if let detail, !detail.isEmpty {
                    Text(detail)
                        .font(Prism.Typeface.footnote)
                        .foregroundStyle(Prism.ink2)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            Spacer(minLength: Space.x2)
            if chevron {
                Image(systemName: "chevron.down")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(Prism.ink3)
                    .rotationEffect(.degrees(showsPassed ? 180 : 0))
                    .padding(.top, 5)
            }
        }
        .padding(.horizontal, Space.x4)
        .padding(.vertical, compact ? Space.x2 : 14)
        .contentShape(Rectangle())
        .accessibilityElement(children: .combine)
    }

    private var optionsSection: some View {
        PrismGroup(cornerRadius: 24) {
            inlineField("Display name", placeholder: app.name, text: $options.displayName)
            PrismHairline(inset: Space.x4)
            if isCompatibility {
                optionNote("Keeps the original bundle ID", detail: app.bundleID, systemImage: "info.circle")
            } else {
                Toggle(isOn: $keepOriginalBundleID) {
                    optionLabel("Keep bundle ID", detail: keepOriginalBundleID ? app.bundleID : nil)
                }
                .padding(.horizontal, Space.x4)
                .frame(minHeight: 52)
                if !keepOriginalBundleID {
                    PrismHairline(inset: Space.x4)
                    inlineField("Bundle ID", placeholder: app.bundleID, text: $options.bundleID, monospaced: true)
                        .transition(.opacity.combined(with: .move(edge: .top)))
                }
            }
            PrismHairline(inset: Space.x4)
            inlineField("Version", placeholder: app.version, text: $options.version, monospaced: true)
            if !app.extensions.isEmpty {
                PrismHairline(inset: Space.x4)
                if isCompatibility {
                    optionNote("Keeps all \(app.extensions.count) extension\(app.extensions.count == 1 ? "" : "s")",
                               detail: "Each one is signed", systemImage: "puzzlepiece.extension")
                } else {
                    Toggle(isOn: $options.removeExtensions) {
                        optionLabel("Remove extensions", detail: "\(app.extensions.count) found (widgets, share extensions…)")
                    }
                    .padding(.horizontal, Space.x4)
                    .frame(minHeight: 52)
                }
            }
            if app.containsWatchApp {
                PrismHairline(inset: Space.x4)
                Toggle(isOn: $options.removeWatchApp) { optionLabel("Remove Watch app", detail: nil) }
                    .padding(.horizontal, Space.x4)
                    .frame(minHeight: 52)
            }
            PrismHairline(inset: Space.x4)
            Toggle(isOn: Binding(
                get: { installAfter },
                set: { installAfter = $0; autoInstall = $0 }
            )) {
                optionLabel("Install when done", detail: nil)
            }
            .padding(.horizontal, Space.x4)
            .frame(minHeight: 52)
        }
        .padding(.top, Space.x3)
    }

    private func optionLabel(_ title: String, detail: String?) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(title)
                .font(.body.weight(.medium))
                .foregroundStyle(Prism.ink)
            if let detail {
                Text(detail)
                    .font(Prism.Typeface.footnote)
                    .foregroundStyle(Prism.ink2)
                    .lineLimit(2)
            }
        }
    }

    private func optionNote(_ title: String, detail: String, systemImage: String) -> some View {
        HStack(spacing: Space.x3) {
            optionLabel(title, detail: detail)
            Spacer(minLength: 0)
            Image(systemName: systemImage)
                .font(.subheadline)
                .foregroundStyle(Prism.ink3)
        }
        .padding(.horizontal, Space.x4)
        .frame(minHeight: 52)
        .accessibilityElement(children: .combine)
        .transition(.opacity)
    }

    /// "Display name ··· Tidepool": label left, the editable value right-aligned (placeholder =
    /// the app's own value).
    private func inlineField(_ title: String, placeholder: String, text: Binding<String>, monospaced: Bool = false) -> some View {
        HStack(spacing: Space.x3) {
            Text(title)
                .font(.body.weight(.medium))
                .foregroundStyle(Prism.ink)
                .fixedSize()
            TextField(placeholder, text: text)
                .font(monospaced ? .system(.body, design: .monospaced) : .body)
                .foregroundStyle(Prism.ink2)
                .multilineTextAlignment(.trailing)
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
                .submitLabel(.done)
                .accessibilityLabel(title)
        }
        .padding(.horizontal, Space.x4)
        .frame(minHeight: 52)
    }

    // MARK: Actions

    private func prefill() {
        guard !prefilled else { return }
        mode = SigningMode.defaultMode
        certificateID = certificates.activeID ?? certificates.certificates.first?.id
        options.removeExtensions = SettingsKeys.bool(SettingsKeys.defaultRemoveExtensions, default: false) && !app.extensions.isEmpty
        let keep = SettingsKeys.bool(SettingsKeys.defaultKeepBundleID, default: false)
        keepOriginalBundleID = keep
        options.bundleID = keep ? "" : SigningValidator.suggestedBundleID(appBundleID: app.bundleID, profile: certificate?.profile)
        installAfter = autoInstall || installWhenDone
        prefilled = true
    }

    private func start() {
        // One submission per presented request: a second tap (or Quick Sign's onAppear firing
        // again) before the sheet finishes dismissing must not queue a duplicate job.
        guard !started else { return }
        guard !hasErrors, let certificate else {
            Haptics.error()
            if !reduceMotion { withAnimation(.linear(duration: 0.45)) { shakes += 1 } }
            return
        }
        var finalOptions = options
        if keepOriginalBundleID || finalOptions.trimmedBundleID == app.bundleID { finalOptions.bundleID = "" }
        finalOptions.mode = mode
        if mode == .compatibility {
            // No bundle ID override and every extension kept (the worker enforces this too).
            finalOptions.bundleID = ""
            finalOptions.removeExtensions = false
        }
        var gate = submission ?? SubmissionGate(request: app.id)
        guard gate.submit(request: app.id, isEnabled: true) else { return }
        submission = gate
        queue.enqueue(app: app, certificateID: certificate.id, options: finalOptions, installWhenDone: installAfter)
        toasts.show("Signing \(app.name)…", kind: .info)
        router.attentionOnly = false
        withAnimation(PrismMotion.animation(.navigation, reduceMotion: reduceMotion)) { router.tab = .library }
        dismiss()
    }
}

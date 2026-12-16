import SwiftUI

/// Review & Sign: which certificate, which app, what will change, and whether it will work.
struct SignAppSheet: View {
    let app: LibraryApp
    /// Quick Sign: queue immediately with defaults if the pre-sign checks pass.
    var autoStart: Bool = false
    /// Remove the staged IPA if the sheet closes without queuing a job.
    var discardIfUnsigned: Bool = false
    /// Install after signing regardless of the saved "Install when done" setting.
    var installWhenDone: Bool = false
    /// The certificate to start with (a certificate's own "Sign an App"); nil = the active one.
    var preferredCertificateID: UUID? = nil

    @EnvironmentObject private var certificates: CertificateStore

    var body: some View {
        let list = certificates.certificates
        SignAppForm(app: app, autoStart: autoStart, discardIfUnsigned: discardIfUnsigned, installWhenDone: installWhenDone,
                    certificate: list.first { $0.id == preferredCertificateID } ?? list.first { $0.id == certificates.activeID } ?? list.first)
    }
}

/// The form itself. Everything it starts with is there from its first frame: filled in on appearing,
/// its own animations played that change, and the rows flew into place while the sheet rose.
private struct SignAppForm: View {
    let app: LibraryApp
    let autoStart: Bool
    let discardIfUnsigned: Bool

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
    @State private var options: SigningOptions
    @State private var keepOriginalBundleID: Bool
    @State private var installAfter: Bool
    @State private var showCertificatePicker = false
    /// Per-app override of the Settings signing mode.
    @State private var mode: SigningMode = SigningMode.defaultMode
    @State private var showsChecks = false
    /// True once the job is queued (the staged IPA must then be kept).
    @State private var submission: SubmissionGate<UUID>?
    private var started: Bool { submission?.hasSubmitted == true }
    /// The run this sheet started. It shows here, where it was asked for: same sheet, next thing in it.
    @State private var run: UUID?
    @State private var shakes = 0
    @State private var scroll = ScrollPosition()

    init(app: LibraryApp, autoStart: Bool, discardIfUnsigned: Bool, installWhenDone: Bool, certificate: Certificate?) {
        self.app = app
        self.autoStart = autoStart
        self.discardIfUnsigned = discardIfUnsigned
        let keep = SettingsKeys.bool(SettingsKeys.defaultKeepBundleID, default: false)
        var options = SigningOptions()
        options.removeExtensions = SettingsKeys.bool(SettingsKeys.defaultRemoveExtensions, default: false) && !app.extensions.isEmpty
        options.bundleID = keep ? "" : SigningValidator.suggestedBundleID(appBundleID: app.bundleID, profile: certificate?.profile)
        _certificateID = State(initialValue: certificate?.id)
        _options = State(initialValue: options)
        _keepOriginalBundleID = State(initialValue: keep)
        _installAfter = State(initialValue: SettingsKeys.bool(SettingsKeys.autoInstall, default: false) || installWhenDone)
    }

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
        ZStack {
            if let run {
                SigningLogSheet(taskID: run).transition(.opacity.combined(with: .scale(scale: reduceMotion ? 1 : 0.94)))
            } else {
                review.transition(.opacity)
            }
        }
        .prismSheetSurface()
        .onAppear {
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
    }

    private var review: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 0) {
                    if certificates.certificates.isEmpty {
                        title
                        PrismStatement("Add a certificate to sign it", message: "Import the .p12 file and its profile, then come back to this app.")
                            .padding(.top, Space.x6)
                    } else {
                        card
                        title.padding(.top, Space.x5)
                        modeChoice.padding(.top, Space.x5)
                        details.padding(.top, Space.x4)
                    }
                }
                .padding(.horizontal, Space.x6)
                .padding(.top, Space.x1)
                .padding(.bottom, Space.x6)
                .animation(PrismMotion.animation(.sheetContent, reduceMotion: reduceMotion), value: checks)
                .animation(PrismMotion.animation(.sheetContent, reduceMotion: reduceMotion), value: keepOriginalBundleID)
                .animation(PrismMotion.animation(.sheetContent, reduceMotion: reduceMotion), value: showsChecks)
                .animation(PrismMotion.animation(.selection, reduceMotion: reduceMotion), value: mode)
            }
            .prismBottomBar {
                if certificates.certificates.isEmpty {
                    Button {
                        dismiss()
                        importer.showCertificateImport = true
                    } label: {
                        Label("Add a Certificate", systemImage: "square.and.arrow.down")
                    }
                    .buttonStyle(.app(.primary))
                } else {
                    // Blocked isn't a dead end: the key leads to what has to change.
                    PrimaryButton(title: hasErrors ? "Show What to Fix" : (installAfter ? "Sign and Install" : "Sign"), playsActivationHaptic: false) {
                        if hasErrors { showProblems() } else { start() }
                    }
                    .refusal(shakes)
                }
            }
            .scrollPosition($scroll)
            .scrollDismissesKeyboard(.interactively)
            .navigationTitle("Review and sign")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button { dismiss() } label: { Image(systemName: "xmark") }.accessibilityLabel("Cancel")
                }
            }
            .modifier(ToastHost(center: toasts))
            .sheet(isPresented: $showCertificatePicker) {
                CertificatePickerSheet(title: "Sign with", selectedID: certificateID) { id in
                    withAnimation(PrismMotion.animation(.selection, reduceMotion: reduceMotion)) { certificateID = id }
                }
                .sheetChrome()
            }
        }
        .prismBars()
        .onChange(of: certificateID) { _, _ in
            guard !keepOriginalBundleID else { return }
            options.bundleID = SigningValidator.suggestedBundleID(appBundleID: app.bundleID, profile: certificate?.profile)
        }
        .onChange(of: keepOriginalBundleID) { _, keep in
            options.bundleID = keep ? "" : SigningValidator.suggestedBundleID(appBundleID: app.bundleID, profile: certificate?.profile)
        }
    }

    // MARK: Sections

    @ViewBuilder
    private var card: some View {
        if let certificate {
            let several = certificates.certificates.count > 1
            Button {
                showCertificatePicker = true
            } label: {
                PrismLiveCertificate(face: CertificateFace(certificate),
                                     signing: .init(icon: library.icons[app.id], name: app.name, canChange: several))
            }
            .buttonStyle(PressableButtonStyle(scale: several ? 0.985 : 1))
            .allowsHitTesting(several)
            .id(certificate.id)
            .transition(.opacity)
            .padding(.horizontal, -4)
            .accessibilityLabel("Sign with \(certificate.displayName), \(certificate.validityLine)")
            .accessibilityHint(several ? "Changes the certificate" : "")
        } else {
            Button {
                showCertificatePicker = true
            } label: {
                CertificateSlot(title: "Choose a certificate", systemImage: "plus")
            }
            .buttonStyle(PressableButtonStyle(scale: 0.985))
            .padding(.horizontal, -4)
        }
    }

    private var title: some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(app.name)
                .prismText(.name)
                .foregroundStyle(Prism.ink)
                .lineLimit(3)
                .accessibilityAddTraits(.isHeader)
            Text("\(app.version), \(app.size.byteString)").prismText(.detail).monospacedDigit().foregroundStyle(Prism.ink2)
        }
        .accessibilityElement(children: .combine)
    }

    private var modeSentence: String {
        guard mode == .compatibility else { return mode.detail }
        switch app.extensions.count {
        case 0: return "Keeps the bundle ID."
        case 1: return "Keeps the bundle ID and the extension."
        case 2: return "Keeps the bundle ID and both extensions."
        default: return "Keeps the bundle ID and all \(app.extensions.count) extensions."
        }
    }

    private var modeChoice: some View {
        VStack(alignment: .leading, spacing: 9) {
            SlidingSegmentedControl(selection: $mode, options: SigningMode.allCases.map { .init(value: $0, title: $0.title) },
                                    accessibilityTitle: "Signing mode")
                .padding(.horizontal, -4)
            Text(modeSentence)
                .prismText(.detail)
                .foregroundStyle(Prism.ink2)
                .fixedSize(horizontal: false, vertical: true)
                .id(modeSentence)
                .transition(.opacity)
        }
    }

    private var details: some View {
        PrismGroup {
            if isCompatibility {
                DetailRow("Bundle ID", app.bundleID, identifier: true)
            } else {
                Toggle(isOn: $keepOriginalBundleID) { toggleLabel("Keep bundle ID", keepOriginalBundleID ? app.bundleID : nil) }
                    .frame(minHeight: Prism.Metrics.rowHeight)
                if !keepOriginalBundleID { EditRow(title: "Bundle ID", placeholder: app.bundleID, text: $options.bundleID, identifier: true) }
            }
            EditRow(title: "Name", placeholder: app.name, text: $options.displayName)
            EditRow(title: "Version", placeholder: app.version, text: $options.version)
            if !app.extensions.isEmpty {
                if isCompatibility {
                    PrismRow("Extensions", value: "\(app.extensions.count) kept")
                } else {
                    Toggle(isOn: $options.removeExtensions) {
                        toggleLabel("Remove extensions", "\(app.extensions.count) found, such as widgets and share extensions")
                    }
                    .frame(minHeight: Prism.Metrics.rowHeight)
                }
            }
            if app.containsWatchApp {
                Toggle(isOn: $options.removeWatchApp) { toggleLabel("Remove Watch app", nil) }.frame(minHeight: Prism.Metrics.rowHeight)
            }
            checksRow
            if showsChecks {
                ForEach(checks) { check in
                    checkLine(check.state == .pass ? .ok : (check.state == .fail ? .bad : .warn), check.title, check.detail)
                }
            }
            ForEach(warnings) { checkLine(.warn, $0.message, nil) }
            ForEach(errors) { checkLine(.bad, $0.message, nil) }
            if let profile = certificate?.profile {
                NavigationLink {
                    PrismScreen("Profile", style: .inline) { ProfileRawDataView(profile: profile).padding(.top, Space.x4) }
                } label: {
                    PrismRow("Profile covers", value: profile.bundleIDPattern, opens: true, identifier: true)
                }
                .buttonStyle(RowPressStyle())
            }
            Toggle(isOn: Binding(get: { installAfter }, set: { installAfter = $0; autoInstall = $0 })) { toggleLabel("Install when signed", nil) }
                .frame(minHeight: Prism.Metrics.rowHeight)
        }
    }

    private var checksRow: some View {
        let list = checks, passed = list.filter { $0.state == .pass }.count
        let clean = passed == list.count && issues.isEmpty
        return Button {
            Haptics.selection()
            showsChecks.toggle()
        } label: {
            PrismRow("Checks") {
                HStack(spacing: 6) {
                    Image(systemName: clean ? "checkmark" : (hasErrors ? "xmark" : "exclamationmark")).font(.footnote.weight(.bold))
                    Text(passed == list.count ? "All \(list.count) passed" : "\(passed) of \(list.count) passed").prismText(.row)
                    Image(systemName: "chevron.down")
                        .font(.footnote.weight(.semibold))
                        .foregroundStyle(Prism.ink2)
                        .rotationEffect(.degrees(showsChecks ? 180 : 0))
                }
                .foregroundStyle(clean ? Prism.ok : (hasErrors ? Prism.bad : Prism.warn))
            }
        }
        .buttonStyle(RowPressStyle())
        .accessibilityHint(showsChecks ? "Hides each check" : "Shows each check")
    }

    private func checkLine(_ state: PrismCheck.Kind, _ title: String, _ detail: String?) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: Space.x3) {
            PrismCheck(state: state, size: 18)
            VStack(alignment: .leading, spacing: Space.hair) {
                Text(title).prismText(.detail).fontWeight(.medium).foregroundStyle(Prism.ink)
                if let detail, !detail.isEmpty { Text(detail).prismText(.rowDetail).foregroundStyle(Prism.ink2) }
            }
            .fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 0)
        }
        .padding(.vertical, 11)
        .transition(.opacity)
        .accessibilityElement(children: .combine)
        .accessibilityValue(state == .ok ? "Passed" : (state == .bad ? "Failed" : "Not sure"))
    }

    private func toggleLabel(_ title: String, _ detail: String?) -> some View {
        VStack(alignment: .leading, spacing: Space.hair) {
            Text(title).prismText(.body).foregroundStyle(Prism.ink)
            if let detail { Text(detail).prismText(.rowDetail).foregroundStyle(Prism.ink2).lineLimit(2) }
        }
        .padding(.vertical, detail == nil ? 0 : Space.x2)
    }

    // MARK: Actions

    /// The checks open and the page moves to them; they are the last thing on it.
    private func showProblems() {
        Haptics.warning()
        withAnimation(PrismMotion.animation(.sheetContent, reduceMotion: reduceMotion)) {
            showsChecks = true
            scroll.scrollTo(edge: .bottom)
        }
    }

    private func start() {
        // One submission per presented request: a second tap (or Quick Sign's onAppear firing
        // again) before the sheet finishes dismissing must not queue a duplicate job.
        guard !started else { return }
        guard !hasErrors, let certificate else {
            Haptics.error()
            shakes += 1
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
        let task = queue.enqueue(app: app, certificateID: certificate.id, options: finalOptions, installWhenDone: installAfter)
        // Watched at once: a small app can be signed before its screen has come in.
        queue.watch(task.id)
        Haptics.impact(.medium)
        // Behind this sheet: hidden, the run is the first row there.
        router.attentionOnly = false
        router.tab = .library
        // Quick Sign opens on the run; otherwise the review gives way to it.
        withAnimation(autoStart ? nil : PrismMotion.animation(.sheetContent, reduceMotion: reduceMotion)) { run = task.id }
    }
}

/// A row whose value can be typed over. Empty keeps the app's own.
private struct EditRow: View {
    let title: String
    let placeholder: String
    @Binding var text: String
    var identifier = false
    @FocusState private var focused: Bool
    @Environment(\.prismAccent) private var accent
    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        let layout = typeSize.isAccessibilitySize ? AnyLayout(VStackLayout(alignment: .leading, spacing: Space.x1))
                                                  : AnyLayout(HStackLayout(spacing: Space.x4))
        layout {
            Text(title).prismText(.body).foregroundStyle(Prism.ink).fixedSize()
            TextField(placeholder, text: $text)
                .prismText(identifier ? .identifier : .body)
                .foregroundStyle(focused ? Prism.ink : Prism.ink2)
                .tint(accent.fill)
                .multilineTextAlignment(typeSize.isAccessibilitySize ? .leading : .trailing)
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
                .submitLabel(.done)
                .focused($focused)
                .accessibilityLabel(title)
        }
        .padding(.vertical, typeSize.isAccessibilitySize ? Space.x3 : 0)
        .frame(minHeight: Prism.Metrics.rowHeight)
        .contentShape(Rectangle())
        .onTapGesture { focused = true }
    }
}

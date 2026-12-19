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
    @Environment(\.dismiss) private var dismiss
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.dynamicTypeSize) private var typeSize
    @AppStorage(SettingsKeys.deviceUDID) private var udid = ""
    @AppStorage(SettingsKeys.autoInstall) private var autoInstall = false

    @State private var certificateID: UUID?
    @State private var options: SigningOptions
    @State private var keepOriginalBundleID: Bool
    @State private var installAfter: Bool
    @State private var showCertificatePicker = false
    @State private var showImport = false
    @State private var importsNext = false
    /// Per-app override of the Settings signing mode.
    @State private var mode: SigningMode = SigningMode.defaultMode
    private enum Page: Hashable { case checks, options, profile }
    @State private var path: [Page] = []
    /// True once the job is queued (the staged IPA must then be kept).
    @State private var submission: SubmissionGate<UUID>?
    private var started: Bool { submission?.hasSubmitted == true }
    /// The run this sheet started. It shows here, where it was asked for: same sheet, next thing in it.
    @State private var run: UUID?
    @State private var shakes = 0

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

    /// "Dunes" for "Dunes: A Walk".
    private var shortName: String { app.name.components(separatedBy: ":")[0] }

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
        NavigationStack(path: $path) {
            ScrollView {
                VStack(alignment: .leading, spacing: 0) {
                    if certificates.certificates.isEmpty {
                        CertificateSlot("Add a certificate to sign \(shortName)", message: "Import the .p12 file and its profile. \(shortName) is still here when you\u{2019}re back.") {
                            Button { showImport = true } label: { Label("Add Certificate", systemImage: "plus") }
                                .buttonStyle(.app(.primary, size: .medium))
                                .fixedSize(horizontal: true, vertical: false)
                        }
                    } else {
                        heading
                        card.padding(.top, 18)
                        signsWith.padding(.top, Space.x2)
                        choices.padding(.top, Space.x3)
                    }
                }
                .padding(.horizontal, Prism.Metrics.margin)
                .padding(.top, Space.x2)
                .padding(.bottom, Space.x6)
                .animation(PrismMotion.animation(.selection, reduceMotion: reduceMotion), value: mode)
            }
            .prismBottomBar {
                if !certificates.certificates.isEmpty {
                    // Blocked isn't a dead end: the key leads to what has to change.
                    PrimaryButton(title: hasErrors ? "Show What to Fix" : (installAfter ? "Sign and Install" : "Sign"), playsActivationHaptic: false) {
                        if hasErrors { showProblems() } else { start() }
                    }
                    .refusal(shakes)
                }
            }
            .navigationTitle("Review and Sign")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
            }
            .navigationDestination(for: Page.self) { page in
                switch page {
                case .checks: checksPage
                case .options: optionsPage
                case .profile:
                    PrismScreen("Profile", style: .inline) {
                        if let profile = certificate?.profile { ProfileRawDataView(profile: profile).padding(Prism.Metrics.inset).prismTile().padding(.top, Space.x2) }
                    }
                }
            }
            .modifier(ToastHost(center: toasts))
            .sheet(isPresented: $showCertificatePicker, onDismiss: { if importsNext { (importsNext, showImport) = (false, true) } }) {
                CertificatePickerSheet(selectedID: certificateID, onAdd: { importsNext = true }) { id in
                    withAnimation(PrismMotion.animation(.selection, reduceMotion: reduceMotion)) { certificateID = id }
                }
                .sheetChrome()
            }
            .sheet(isPresented: $showImport, onDismiss: certificateArrived) { ImportCertificateView().sheetChrome() }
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

    /// The import closed. What was asked for goes on with the new certificate, through the same checks.
    private func certificateArrived() {
        guard certificate == nil || certificate?.canSign() == false else { return }
        guard let new = certificates.active.flatMap({ $0.canSign() ? $0 : nil }) ?? certificates.signable.last else { return }
        certificateID = new.id
        if autoStart { Task { @MainActor in if !hasErrors { start() } } }
    }

    // MARK: Sections

    private var heading: some View {
        let layout = typeSize.isAccessibilitySize ? AnyLayout(VStackLayout(alignment: .leading, spacing: Space.x3)) : AnyLayout(HStackLayout(spacing: Space.x4))
        return layout {
            AppIconView(image: library.icons[app.id], name: app.name, size: 72)
            VStack(alignment: .leading, spacing: 5) {
                Text(app.name).prismText(.name).foregroundStyle(Prism.ink).lineLimit(2).minimumScaleFactor(0.75).accessibilityAddTraits(.isHeader)
                Text(app.bundleID).prismText(.identifier).foregroundStyle(Prism.ink2).lineLimit(1).truncationMode(.middle)
                ViewThatFits(in: .horizontal) {
                    HStack(spacing: 6) { tags }
                    Text("\(app.version) \u{00B7} \(app.size.byteString)").prismText(.detail).foregroundStyle(Prism.ink2)
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .onGround()
        .accessibilityElement(children: .combine)
    }

    @ViewBuilder
    private var tags: some View {
        PrismTag(app.version)
        PrismTag(app.size.byteString)
        PrismTag(app.extensions.isEmpty ? "No extensions" : app.extensions.count == 1 ? "1 extension" : "\(app.extensions.count) extensions")
    }

    @ViewBuilder
    private var card: some View {
        if let certificate {
            PrismLiveCertificate(face: CertificateFace(certificate), signing: .init(icon: library.icons[app.id], name: app.name))
                .id(certificate.id)
                .transition(.opacity)
                .accessibilityLabel("Signs with \(certificate.displayName), \(certificate.validityLine)")
        } else {
            CertificateSlot("No certificate chosen") {
                Button("Choose") { showCertificatePicker = true }
                    .buttonStyle(.app(.primary, size: .medium))
                    .fixedSize(horizontal: true, vertical: false)
            }
        }
    }

    @ViewBuilder
    private var signsWith: some View {
        if let certificate {
            HStack(spacing: Space.x3) {
                VStack(alignment: .leading, spacing: 2) {
                    (Text("Signs with ").foregroundStyle(Prism.ink2) + Text(certificate.displayName).fontWeight(.semibold).foregroundStyle(Prism.ink)).prismText(.detail)
                    if certificate.id != certificates.activeID {
                        Text("This app only \u{00B7} the default stays \(certificates.active?.displayName ?? "unset")").prismText(.caption).foregroundStyle(Prism.ink2)
                    }
                }
                .fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: 0)
                Button("Change") { showCertificatePicker = true }
                    .buttonStyle(.app(.secondary, size: .compact))
                    .fixedSize()
                    .accessibilityLabel("Change the certificate for this app")
            }
            .frame(minHeight: Prism.Metrics.minTarget)
            .onGround()
        }
    }

    private var modeSentence: String {
        guard mode == .compatibility else { return "Rewrites the bundle ID to match the profile." }
        switch app.extensions.count {
        case 0: return "Keeps the bundle ID."
        case 1: return "Keeps the bundle ID and the extension."
        case 2: return "Keeps the bundle ID and both extensions."
        default: return "Keeps the bundle ID and all \(app.extensions.count) extensions."
        }
    }

    private var choices: some View {
        PrismRows {
            VStack(alignment: .leading, spacing: 10) {
                SlidingSegmentedControl(selection: $mode, options: SigningMode.allCases.map { .init(value: $0, title: $0.title) }, accessibilityTitle: "Signing mode")
                Text(modeSentence).prismText(.detail).foregroundStyle(Prism.ink2).fixedSize(horizontal: false, vertical: true).contentTransition(.opacity)
            }
            .padding(.top, 14)
            .padding(.bottom, Space.x3)
            NavigationLink(value: Page.checks) { checksRow }.buttonStyle(RowPressStyle())
            Toggle(isOn: Binding(get: { installAfter }, set: { installAfter = $0; autoInstall = $0 })) { toggleLabel("Install when done", nil) }.frame(minHeight: 56)
            NavigationLink(value: Page.options) { PrismRow("Options", value: optionsSummary, opens: true) }.buttonStyle(RowPressStyle())
        }
    }

    private var checksRow: some View {
        let list = checks, passed = list.filter { $0.state == .pass }.count, failed = errors.count
        let clean = passed == list.count && issues.isEmpty
        return HStack(spacing: 14) {
            Image(systemName: failed > 0 ? "exclamationmark.triangle" : clean ? "checkmark" : "info.circle")
                .font(.system(size: 17, weight: .semibold))
                .foregroundStyle(failed > 0 ? Prism.signal : clean ? Prism.ok : Prism.ink2)
                .frame(width: 22)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 3) {
                Text(failed > 0 ? (failed == 1 ? "1 check failed" : "\(failed) checks failed") : passed == list.count ? "All \(list.count) checks passed" : "\(passed) of \(list.count) checks passed")
                    .prismText(.row).foregroundStyle(Prism.ink)
                if let first = errors.first?.message ?? warnings.first?.message ?? list.first(where: { $0.state != .pass })?.title {
                    Text(first).prismText(.rowDetail).foregroundStyle(Prism.ink2).lineLimit(2)
                }
            }
            Spacer(minLength: 0)
            PrismChevron()
        }
        .padding(.vertical, Space.x3)
        .frame(minHeight: 56)
        .contentShape(Rectangle())
        .accessibilityElement(children: .combine)
        .accessibilityHint("Shows each check")
    }

    /// What differs from the app as it came.
    private var optionsSummary: String {
        var changed: [String] = []
        if !options.displayName.trimmingCharacters(in: .whitespaces).isEmpty { changed.append("Name") }
        if !options.version.trimmingCharacters(in: .whitespaces).isEmpty { changed.append("version") }
        if !isCompatibility && options.removeExtensions { changed.append("no extensions") }
        if options.removeWatchApp { changed.append("no Watch app") }
        return changed.isEmpty ? "As it came" : changed.joined(separator: ", ").capitalizedFirst
    }

    private var checksPage: some View {
        PrismScreen("Checks", style: .inline) {
            VStack(alignment: .leading, spacing: 26) {
                if !issues.isEmpty {
                    PrismGroup(hasErrors ? "What to fix" : "Good to know") {
                        ForEach(errors) { checkLine(.fail, $0.message, nil) }
                        ForEach(warnings) { checkLine(.unknown, $0.message, nil) }
                    }
                }
                PrismGroup("Every check", note: certificate?.displayName) {
                    ForEach(checks) { checkLine($0.state, $0.title, $0.detail) }
                }
                if let profile = certificate?.profile {
                    PrismRows {
                        NavigationLink(value: Page.profile) { PrismRow("Profile covers", value: profile.bundleIDPattern, opens: true, identifier: true) }
                            .buttonStyle(RowPressStyle())
                    }
                }
                if hasErrors { Button("Choose Another Certificate") { showCertificatePicker = true }.buttonStyle(.app(.secondary)) }
            }
            .padding(.top, Space.x2)
        }
    }

    private var optionsPage: some View {
        PrismScreen("Options", style: .inline) {
            VStack(alignment: .leading, spacing: 22) {
                PrismGroup(footer: "Left empty, the app keeps its own.") {
                    EditRow(title: "Name", placeholder: app.name, text: $options.displayName)
                    EditRow(title: "Version", placeholder: app.version, text: $options.version)
                }
                PrismGroup(footer: isCompatibility ? "Compatibility keeps the bundle ID and every extension. Strict can change them." : nil) {
                    if isCompatibility {
                        DetailRow("Bundle ID", app.bundleID, identifier: true)
                    } else {
                        Toggle(isOn: $keepOriginalBundleID) { toggleLabel("Keep bundle ID", keepOriginalBundleID ? app.bundleID : nil) }.frame(minHeight: 56)
                        if !keepOriginalBundleID { EditRow(title: "Bundle ID", placeholder: app.bundleID, text: $options.bundleID, identifier: true) }
                    }
                    if !app.extensions.isEmpty {
                        if isCompatibility {
                            PrismRow("Extensions", value: "\(app.extensions.count) kept")
                        } else {
                            Toggle(isOn: $options.removeExtensions) {
                                toggleLabel("Remove extensions", "\(app.extensions.count) found, such as widgets and share extensions")
                            }
                            .frame(minHeight: 56)
                        }
                    }
                    if app.containsWatchApp {
                        Toggle(isOn: $options.removeWatchApp) { toggleLabel("Remove Watch app", nil) }.frame(minHeight: 56)
                    }
                }
            }
            .padding(.top, Space.x2)
            .animation(PrismMotion.animation(.sheetContent, reduceMotion: reduceMotion), value: keepOriginalBundleID)
        }
        .scrollDismissesKeyboard(.interactively)
    }

    private func checkLine(_ state: PreSignCheck.State, _ title: String, _ detail: String?) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 14) {
            Image(systemName: state == .pass ? "checkmark" : state == .fail ? "exclamationmark.triangle" : "info.circle")
                .font(.system(size: 16, weight: .semibold))
                .foregroundStyle(state == .pass ? Prism.ok : state == .fail ? Prism.signal : Prism.ink2)
                .frame(width: 22)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 3) {
                Text(title).prismText(.detail).fontWeight(.medium).foregroundStyle(Prism.ink)
                if let detail, !detail.isEmpty { Text(detail).prismText(.rowDetail).foregroundStyle(Prism.ink2) }
            }
            .fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 0)
        }
        .padding(.vertical, 14)
        .accessibilityElement(children: .combine)
        .accessibilityValue(state == .pass ? "Passed" : (state == .fail ? "Failed" : "Not sure"))
    }

    private func toggleLabel(_ title: String, _ detail: String?) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(title).prismText(.row).foregroundStyle(Prism.ink)
            if let detail { Text(detail).prismText(.rowDetail).foregroundStyle(Prism.ink2).lineLimit(3) }
        }
        .padding(.vertical, 10)
    }

    // MARK: Actions

    private func showProblems() {
        Haptics.warning()
        path = [.checks]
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
            Text(title).prismText(.row).foregroundStyle(Prism.ink).fixedSize()
            TextField(placeholder, text: $text)
                .prismText(identifier ? .identifier : .detail)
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
        .frame(minHeight: 56)
        .contentShape(Rectangle())
        .onTapGesture { focused = true }
    }
}

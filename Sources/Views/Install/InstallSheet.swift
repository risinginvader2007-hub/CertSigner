import SwiftUI

/// Installing one signed app: the steps, the share iOS has really taken, and what to do next. It never claims success before iOS has the whole app.
struct InstallSheet: View {
    let app: SignedApp

    @EnvironmentObject private var signedApps: SignedAppsStore
    @EnvironmentObject private var serverCertificates: ServerCertificateStore
    @EnvironmentObject private var certificates: CertificateStore
    @EnvironmentObject private var router: TabRouter
    @AppStorage(SettingsKeys.installPaleraFallback) private var paleraFallback = true
    @AppStorage(SettingsKeys.installMethod) private var method: InstallMethod = .automatic
    @AppStorage(SettingsKeys.autoCloseInstall) private var autoClose = true
    @Environment(\.dismiss) private var dismiss
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.dynamicTypeSize) private var typeSize

    /// One app-wide session: if this sheet is created twice (re-presented right after automatic
    /// signing) both show the same install, and nothing restarts the server iOS is talking to.
    @ObservedObject private var session = InstallSession.shared
    @State private var autoCloseTask: Task<Void, Never>?
    @State private var showsLog = false
    @State private var detent: PresentationDetent = .large
    private var height: Binding<PresentationDetent> {
        Binding(get: { typeSize.isAccessibilitySize ? .large : detent }, set: { detent = $0 })
    }

    // The shared server can still describe the previous app during presentation or replacement.
    private var phase: InstallPhase { session.appID == app.id ? session.phase : .preparing }

    private func owns(_ attempt: UUID) -> Bool {
        session.appID == app.id && session.motion.attempt == attempt
    }

    /// Changes when the sheet's words and keys change, not on every transferred byte.
    private var stage: Int {
        switch phase {
        case .idle, .preparing: return 0
        case .waitingForPrompt, .manifestSent: return 1
        case .stalled: return 2
        case .downloading: return 3
        case .installing, .installed: return 4
        case .failed: return 5
        }
    }

    private var failure: String? {
        if case .failed(let message) = phase { return message }
        return nil
    }

    private var isStalled: Bool {
        if case .stalled = phase { return true }
        return false
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 0) {
                    heading.padding(.top, Space.x2)
                    Group {
                        if let failure {
                            VStack(alignment: .leading, spacing: 26) {
                                PrismNotice(failure)
                                help
                            }
                        } else if isStalled {
                            PrismNotice(line, message: advice)
                        } else {
                            PrismSteps(steps: steps, current: step, curve: step == 2 ? session.motion.curve : nil).id(session.motion.attempt)
                        }
                    }
                    .transition(.opacity)
                    .padding(.top, Space.x6)
                    VStack(alignment: .leading, spacing: Space.x2) {
                        if failure == nil, !isStalled { Text(advice).prismText(.detail).foregroundStyle(Prism.ink2) }
                        if session.appID == app.id, !session.methodDescription.isEmpty, stage <= 2 {
                            Text(session.methodDescription).prismText(.caption).foregroundStyle(Prism.ink2)
                        }
                        if session.appID == app.id, let hint = session.installHint {
                            PrismNote(text: hint, tone: session.installHintIsWarning ? .signal : .neutral).transition(.opacity)
                        }
                    }
                    .fixedSize(horizontal: false, vertical: true)
                    .onGround()
                    .padding(.top, 14)
                }
                .padding(.horizontal, Prism.Metrics.margin)
                .padding(.bottom, Space.x4)
                .animation(PrismMotion.animation(.sheetContent, reduceMotion: reduceMotion), value: stage)
            }
            .scrollBounceBehavior(.basedOnSize)
            .prismBottomBar { actions }
            .navigationTitle("Install")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                let attempt = session.motion.attempt
                if failure != nil {
                    ToolbarItem(placement: .cancellationAction) {
                        Button("Done") {
                            guard owns(attempt), !phase.isActive else { return }
                            session.cancel()
                            dismiss()
                        }
                    }
                } else if !phase.isSuccess {
                    // Hide keeps the install running; iOS may still be fetching.
                    ToolbarItem(placement: .cancellationAction) { Button("Hide") { dismiss() } }
                    ToolbarItem(placement: .primaryAction) { Button("Cancel") { cancel(attempt) } }
                }
            }
        }
        .prismBars()
        .prismSheetSurface()
        .presentationDetents(typeSize.isAccessibilitySize ? [.large] : [.medium, .large], selection: height)
        // It opens with room for every step; after that the height is the person's, unless help needs it.
        .onChange(of: failure != nil) { _, failed in if failed { detent = .large } }
        .sheet(isPresented: $showsLog) {
            NavigationStack {
                LogLines(lines: session.log)
                    .navigationTitle("Install log")
                    .navigationBarTitleDisplayMode(.inline)
                    .toolbar {
                        if let file = session.logFileURL() {
                            ToolbarItem(placement: .primaryAction) {
                                ShareLink(item: file) { Image(systemName: "square.and.arrow.up") }.accessibilityLabel("Share log")
                            }
                        }
                    }
                    .prismBottomBar { Button("Done") { showsLog = false }.buttonStyle(.app(.secondary)) }
            }
            .prismBars()
            .prismSheetSurface()
            .sheetChrome()
        }
        .task {
            if session.isRunning(for: app.id) {
                AppLog.info("install: sheet shown again for \(app.name); keeping the running install")
                return
            }
            await begin()
        }
        // Closing the sheet mid-install leaves the server up (iOS may still be fetching); the prompt
        // watchdog or the grace period after the install shuts it down.
        .onChange(of: session.appID) { _, id in
            if let id, id != app.id { dismiss() }
        }
        // Success only (iOS took the whole app): stay a moment, then close. Failures never close.
        .onChange(of: phase.isSuccess) { _, installed in
            autoCloseTask?.cancel()
            guard installed, autoClose, session.appID == app.id else { return }
            let generation = session.generation
            autoCloseTask = Task {
                try? await Task.sleep(nanoseconds: 1_100_000_000)
                guard !Task.isCancelled, session.generation == generation, phase.isSuccess, session.appID == app.id else { return }
                dismiss()
            }
        }
        .onDisappear { autoCloseTask?.cancel() }
    }

    private func retry(_ attempt: UUID) {
        Task { @MainActor in
            guard owns(attempt), failure != nil || isStalled else { return }
            await startSession()
        }
    }

    /// Runs in an unstructured task: the sheet's own `.task` being cancelled (dismissed or
    /// re-presented) must never cancel the install session.
    private func begin() async {
        guard !Task.isCancelled else { return }
        let generation = session.generation
        let start = Task { @MainActor in
            guard session.generation == generation, !session.isRunning(for: app.id) else { return }
            await startSession()
        }
        await start.value
    }

    private func startSession() async {
        await session.start(
            app: app,
            ipaURL: signedApps.ipaURL(for: app),
            iconURL: app.iconFileName.map { signedApps.folder(for: app.id).appendingPathComponent($0) },
            method: method,
            certificates: serverCertificates,
            signingTeamID: certificates.certificates.first { $0.id == app.certificateID }?.profile?.teamID,
            paleraFallback: paleraFallback
        )
    }

    // MARK: What is said

    /// Exactly what is being installed.
    private var heading: some View {
        let layout = typeSize.isAccessibilitySize ? AnyLayout(VStackLayout(alignment: .leading, spacing: Space.x4)) : AnyLayout(HStackLayout(spacing: Space.x4))
        return layout {
            AppIconView(image: signedApps.icons[app.id], name: app.name, size: 72).saturation(failure == nil ? 1 : 0.35)
            VStack(alignment: .leading, spacing: Space.x1) {
                Text(eyebrow).prismText(.detail).fontWeight(.semibold).foregroundStyle(failure != nil || isStalled ? Prism.signal : phase.isSuccess ? Prism.ok : Prism.ink2)
                    .contentTransition(.opacity)
                Text(app.name).prismText(.name).foregroundStyle(Prism.ink).lineLimit(typeSize.isAccessibilitySize ? 4 : 2).minimumScaleFactor(0.7)
                    .accessibilityAddTraits(.isHeader)
                Text("Version \(app.version) \u{00B7} \(app.bundleID)").prismText(.caption).foregroundStyle(Prism.ink2).lineLimit(typeSize.isAccessibilitySize ? 4 : 2)
            }
            .fixedSize(horizontal: false, vertical: true)
        }
        .onGround()
        .accessibilityElement(children: .combine)
    }

    private var eyebrow: String {
        switch phase {
        case .failed: return "Not installed"
        case .stalled: return "Waiting for you"
        case .installed: return "Installed"
        case .installing: return "Handed to iOS"
        default: return "Installing"
        }
    }

    private var step: Int {
        switch phase {
        case .idle, .preparing, .failed: return 0
        case .waitingForPrompt, .manifestSent, .stalled: return 1
        case .downloading: return 2
        case .installing: return 3
        case .installed: return 4
        }
    }

    private var steps: [String] {
        var sending = "Sending the app"
        if case .downloading(let progress) = phase { sending += ", \(Int64(Double(app.size) * progress).byteString) of \(app.size.byteString)" }
        return ["Starting the install server", phase == .manifestSent ? "iOS is asking. Tap Install" : "Tap Install when iOS asks", sending, "Installing on the Home Screen"]
    }

    private var line: String {
        if case .stalled(.noManifest) = phase { return "iOS hasn\u{2019}t asked for the app yet" }
        return "iOS hasn\u{2019}t started yet"
    }

    private var advice: String {
        switch phase {
        case .stalled(.noManifest):
            return "The prompt may have been dismissed, or iOS couldn\u{2019}t reach CertSigner. Open the prompt again, or start over."
        case .stalled(.noPayload):
            return "If you tapped Cancel, open the prompt again. If iOS showed an error, start over or change the install method in Settings."
        case .installing: return "iOS has the whole app. It finishes on the Home Screen."
        case .installed: return "It\u{2019}s on the Home Screen. You can open it now."
        default: return "Keep CertSigner open until the icon finishes."
        }
    }

    private var help: some View {
        PrismGroup("If iOS showed a message") {
            PrismRow("The prompt is still there", detail: "Open the Home Screen and tap Install.")
            PrismRow("\u{201C}Unable to Install\u{201D}", detail: "This iPhone isn\u{2019}t in the profile, or the certificate was revoked.")
            PrismRow("\u{201C}Integrity could not be verified\u{201D}", detail: "The app has to be signed again.")
            PrismRow("Nothing happened", detail: "Turn off VPN. Semi-Local needs the internet; Fully Local doesn\u{2019}t. Settings, Install switches between them.")
        }
    }

    // MARK: Keys

    @ViewBuilder
    private var actions: some View {
        let attempt = session.motion.attempt
        if failure != nil {
            Button { retry(attempt) } label: { Label("Try Again", systemImage: "arrow.clockwise") }.buttonStyle(.app(.primary))
            KeyPair {
                Button("Settings") {
                    guard owns(attempt), failure != nil else { return }
                    session.cancel()
                    router.tab = .settings
                    dismiss()
                }
                .buttonStyle(.app(.secondary))
            } other: {
                log(.quiet)
            }
        } else if phase.isSuccess {
            Button("Done") { dismiss() }.buttonStyle(.app(.primary))
        } else if isStalled {
            Button {
                guard owns(attempt), isStalled else { return }
                session.reopenPrompt()
            } label: {
                Label("Open Prompt Again", systemImage: "arrow.clockwise")
            }
            .buttonStyle(.app(.primary))
            KeyPair {
                Button("Start Over") { retry(attempt) }.buttonStyle(.app(.secondary))
            } other: {
                log(.quiet)
            }
        } else {
            log(.secondary)
        }
    }

    private func log(_ kind: AppButtonStyle.Kind) -> some View {
        Button { showsLog = true } label: { Label("Show Log", systemImage: "doc.text") }.buttonStyle(.app(kind))
    }

    private func cancel(_ attempt: UUID) {
        guard owns(attempt), phase.isActive else { return }
        session.cancel()
        dismiss()
    }
}

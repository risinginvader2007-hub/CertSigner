import SwiftUI

/// Installing one signed app: the dial fills with what iOS has really taken, and the sheet says what
/// to do next. It never claims success before iOS has the whole app.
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
        ScrollView {
            VStack(alignment: .leading, spacing: Space.x6) {
                if failure != nil { failed } else { running }
                if session.appID == app.id, let hint = session.installHint {
                    PrismNote(text: hint, tone: session.installHintIsWarning ? .warn : .neutral).transition(.opacity)
                }
            }
            .padding(.horizontal, Space.x6)
            .padding(.top, Space.x8)
            .padding(.bottom, Space.x4)
            .animation(PrismMotion.animation(.sheetContent, reduceMotion: reduceMotion), value: stage)
        }
        .scrollBounceBehavior(.basedOnSize)
        .prismBottomBar { actions }
        .prismSheetSurface()
        .presentationDetents(typeSize.isAccessibilitySize ? [.large] : [.medium, .large])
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

    // MARK: Running

    private var running: some View {
        let layout = typeSize.isAccessibilitySize ? AnyLayout(VStackLayout(alignment: .leading, spacing: Space.x5))
                                                  : AnyLayout(HStackLayout(spacing: Space.x5))
        return VStack(alignment: .leading, spacing: Space.x5) {
            layout {
                InstallInstrument(phase: phase, motion: session.motion, icon: signedApps.icons[app.id], name: app.name)
                    .id(session.motion.attempt)
                    .transition(.opacity)
                    .padding(.leading, -10)
                VStack(alignment: .leading, spacing: 1) {
                    Text(eyebrow).prismText(.detail).foregroundStyle(Prism.ink2).contentTransition(.opacity)
                    Text(app.name)
                        .prismText(.name)
                        .foregroundStyle(Prism.ink)
                        .lineLimit(typeSize.isAccessibilitySize ? 4 : 2)
                        .minimumScaleFactor(0.7)
                        .accessibilityAddTraits(.isHeader)
                    identity
                    if case .downloading(let progress) = phase {
                        HStack(alignment: .firstTextBaseline, spacing: 3) {
                            Text("\(Int(progress * 100))").prismFigure(74).numericTransition()
                            Text("%").prismText(.heading).foregroundStyle(Prism.ink2)
                        }
                        .foregroundStyle(Prism.ink)
                        .padding(.vertical, -8)
                        .accessibilityElement(children: .ignore)
                        .accessibilityLabel("\(Int(progress * 100)) percent")
                        .transition(.opacity)
                    }
                }
            }
            .animation(PrismMotion.animation(.appearance, reduceMotion: reduceMotion), value: session.motion.attempt)
            VStack(alignment: .leading, spacing: Space.x1) {
                Text(line).prismText(.section).monospacedDigit().foregroundStyle(isStalled ? Prism.warn : Prism.ink)
                Text(advice).prismText(.detail).foregroundStyle(Prism.ink2)
                if session.appID == app.id, !session.methodDescription.isEmpty, stage <= 2 {
                    Text(session.methodDescription).prismText(.caption).foregroundStyle(Prism.ink2).padding(.top, Space.x1)
                }
            }
            .fixedSize(horizontal: false, vertical: true)
            .accessibilityElement(children: .combine)
        }
    }

    /// Exactly what is being installed.
    private var identity: some View {
        VStack(alignment: .leading, spacing: 0) {
            Text("Version \(app.version)").monospacedDigit()
            Text(app.bundleID).identifierText()
        }
        .prismText(.caption)
        .foregroundStyle(Prism.ink2)
        .accessibilityElement(children: .combine)
    }

    private var eyebrow: String {
        switch phase {
        case .installed: return "Installed"
        case .idle, .preparing: return "Getting ready"
        case .waitingForPrompt, .manifestSent, .stalled: return "Waiting for you"
        default: return "Installing"
        }
    }

    private var line: String {
        switch phase {
        case .idle, .preparing: return "Starting the install server"
        case .waitingForPrompt: return "Tap Install when iOS asks"
        case .manifestSent: return "iOS is asking. Tap Install"
        case .stalled(.noManifest): return "iOS hasn\u{2019}t asked for the app yet"
        case .stalled(.noPayload): return "iOS hasn\u{2019}t started yet"
        case .downloading(let progress):
            return "Copying, \(Int64(Double(app.size) * progress).byteString) of \(app.size.byteString)"
        case .installing: return "iOS has the whole app"
        case .installed: return "It\u{2019}s on your Home Screen"
        case .failed(let message): return message
        }
    }

    private var advice: String {
        switch phase {
        case .stalled(.noManifest):
            return "The prompt may have been dismissed, or iOS couldn\u{2019}t reach CertSigner. Open the prompt again, or start over."
        case .stalled(.noPayload):
            return "If you tapped Cancel, open the prompt again. If iOS showed an error, start over or change the install method in Settings."
        case .installing: return "It finishes on the Home Screen."
        case .installed: return "You can open it now."
        default: return "Keep CertSigner open until the icon finishes."
        }
    }

    // MARK: Failed

    private var failed: some View {
        VStack(alignment: .leading, spacing: Space.x6) {
            HStack(spacing: 14) {
                AppIconView(image: signedApps.icons[app.id], name: app.name, size: 56).saturation(0.35)
                VStack(alignment: .leading, spacing: 3) {
                    Text("\(app.name) isn\u{2019}t installed").prismText(.heading).foregroundStyle(Prism.ink).accessibilityAddTraits(.isHeader)
                    identity
                    Text(failure ?? "").prismText(.detail).foregroundStyle(Prism.ink2).padding(.top, Space.hair)
                }
            }
            VStack(alignment: .leading, spacing: 14) {
                tip(1, "Open the Home Screen. If the prompt is still there, tap Install.")
                tip(2, "\u{201C}Unable to Install\u{201D} means this iPhone isn\u{2019}t in the profile, or the certificate was revoked. \u{201C}Integrity could not be verified\u{201D} means it has to be signed again.")
                tip(3, "Turn off VPN. Semi-Local needs the internet; Fully Local doesn\u{2019}t. Settings, Install switches between them.")
            }
        }
        .fixedSize(horizontal: false, vertical: true)
    }

    private func tip(_ number: Int, _ text: String) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 14) {
            Text("\(number)").prismFigure(26).foregroundStyle(Prism.ink).frame(width: 16, alignment: .leading)
            Text(text).prismText(.detail).foregroundStyle(Prism.ink)
        }
        .accessibilityElement(children: .combine)
    }

    // MARK: Keys

    @ViewBuilder
    private var actions: some View {
        let attempt = session.motion.attempt
        if failure != nil {
            KeyPair {
                Button { retry(attempt) } label: { Label("Try Again", systemImage: "arrow.clockwise") }.buttonStyle(.app(.primary))
            } other: {
                Button("Settings") {
                    guard owns(attempt), failure != nil else { return }
                    session.cancel()
                    router.tab = .settings
                    dismiss()
                }
                .buttonStyle(.app(.secondary))
            }
            HStack {
                Button("Show Log") { showsLog = true }.buttonStyle(.app(.text))
                Spacer(minLength: Space.x4)
                Button("Done") {
                    guard owns(attempt), !phase.isActive else { return }
                    session.cancel()
                    dismiss()
                }
                .buttonStyle(.app(.text))
            }
            .padding(.horizontal, Space.x1)
        } else if phase.isSuccess {
            Button("Done") { dismiss() }.buttonStyle(.app(.primary))
        } else {
            if isStalled {
                KeyPair {
                    Button("Open Prompt Again") {
                        guard owns(attempt), isStalled else { return }
                        session.reopenPrompt()
                    }
                    .buttonStyle(.app(.primary))
                } other: {
                    Button("Start Over") { retry(attempt) }.buttonStyle(.app(.secondary))
                }
            } else {
                Button("Cancel") { cancel(attempt) }.buttonStyle(.app(.secondary))
            }
            HStack {
                // Hide keeps the install running; iOS may still be fetching.
                Button("Hide") { dismiss() }.buttonStyle(.app(.text))
                Spacer(minLength: Space.x4)
                Button("Show Log") { showsLog = true }.buttonStyle(.app(.text))
                if isStalled {
                    Spacer(minLength: Space.x4)
                    Button("Cancel") { cancel(attempt) }.buttonStyle(.app(.destructiveText))
                }
            }
            .padding(.horizontal, Space.x1)
        }
    }

    private func cancel(_ attempt: UUID) {
        guard owns(attempt), phase.isActive else { return }
        session.cancel()
        dismiss()
    }
}

/// The certificate's dial with the app in it. Its ticks light with the transferred share; while iOS
/// has not started, nothing is lit.
struct InstallInstrument: View {
    let phase: InstallPhase
    let motion: InstallMotionSession
    let icon: UIImage?
    let name: String
    var side: CGFloat = 168

    var body: some View {
        SigningDial(share: motion.curve.target, accent: PrismOptics.valid) {
            AppIconView(image: icon, name: name, size: side * 0.357)
        }
        .frame(width: side, height: side)
        .accessibilityHidden(true)
    }
}

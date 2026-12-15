import SwiftUI

struct InstallSheet: View {
    let app: SignedApp

    @EnvironmentObject private var signedApps: SignedAppsStore
    @EnvironmentObject private var serverCertificates: ServerCertificateStore
    @EnvironmentObject private var certificates: CertificateStore
    @AppStorage(SettingsKeys.installPaleraFallback) private var paleraFallback = true
    @EnvironmentObject private var router: TabRouter
    @Environment(\.dismiss) private var dismiss
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @AppStorage(SettingsKeys.installMethod) private var method: InstallMethod = .automatic

    /// One app-wide session: if this sheet is created twice (e.g. re-presented right after automatic
    /// signing) both copies show the same install, and nothing restarts the server iOS is talking to.
    @ObservedObject private var session = InstallSession.shared
    @State private var shakes = 0
    @AppStorage(SettingsKeys.autoCloseInstall) private var autoClose = true
    @State private var autoCloseTask: Task<Void, Never>?
    @State private var showsLog = false

    private enum Stage: Int, CaseIterable {
        case server, prompt, transfer, install

        var title: String {
            switch self {
            case .server: return "Starting server"
            case .prompt: return "Confirm the iOS prompt"
            case .transfer: return "Transferring"
            case .install: return "Installing"
            }
        }

        /// PrismF-Install: finished stages read as what happened.
        var doneTitle: String {
            switch self {
            case .server: return "Server ready"
            case .prompt: return "iOS asked for the app"
            case .transfer: return "Transferred"
            case .install: return "Installed"
            }
        }
    }

    // The shared server can still describe the previous app during presentation or replacement.
    private var presentedPhase: InstallPhase { session.appID == app.id ? session.phase : .preparing }

    private func owns(_ attempt: UUID) -> Bool {
        session.appID == app.id && session.motion.attempt == attempt
    }

    private var currentStage: Stage? {
        switch presentedPhase {
        case .idle, .preparing: return .server
        case .waitingForPrompt, .manifestSent, .stalled: return .prompt
        case .downloading: return .transfer
        case .installing, .installed: return .install
        case .failed: return nil
        }
    }

    private var failure: String? {
        if case .failed(let message) = presentedPhase { return message }
        return nil
    }

    var body: some View {
        let attempt = session.motion.attempt
        NavigationStack {
            ScrollView {
                VStack(spacing: Space.x5) {
                    VStack(spacing: Space.x4) {
                        ZStack {
                            InstallInstrument(phase: presentedPhase, motion: session.motion,
                                              icon: signedApps.icons[app.id], appID: app.id, name: app.name)
                                .id(session.motion.attempt)
                                .transition(.opacity)
                        }
                        .animation(.easeInOut(duration: PrismMotion.retryFade), value: session.motion.attempt)
                        .shake(shakes)
                        statusText
                    }
                    stages
                    if session.appID == app.id, let hint = session.installHint {
                        hintView(hint)
                    }
                    if failure != nil { troubleshooting }
                    if session.appID == app.id {
                        actions
                        logView
                    }
                }
                .padding(.horizontal, Prism.Metrics.margin)
                .padding(.top, Space.x2)
                .padding(.bottom, Space.x6)
                // Animate stage changes only: the phase also carries the transfer percentage, and
                // springing the whole sheet on every tick made the numbers jitter.
                .animation(PrismMotion.animation(.sheetContent, reduceMotion: reduceMotion), value: currentStage)
                .animation(PrismMotion.animation(.success, reduceMotion: reduceMotion), value: failure)
                .animation(PrismMotion.animation(.success, reduceMotion: reduceMotion), value: presentedPhase.isSuccess)
            }
            .navigationTitle(presentedPhase == .installed ? "Installed" : (failure != nil ? "Install" : "Installing"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    if presentedPhase.isActive {
                        // Hide keeps the install running (iOS may still be fetching); Cancel is below.
                        Button("Hide") { dismiss() }
                    } else {
                        Button("Done") {
                            guard owns(attempt), !presentedPhase.isActive else { return }
                            session.cancel()
                            dismiss()
                        }
                        .fontWeight(.semibold)
                    }
                }
            }
        }
        .task {
            if session.isRunning(for: app.id) {
                AppLog.info("install: sheet shown again for \(app.name); keeping the running install")
                return
            }
            await begin()
        }
        // Closing the sheet mid-install leaves the server up (iOS may still be fetching);
        // the prompt watchdog or the post-install grace period shuts it down.
        .onChange(of: session.appID) { _, id in
            if let id, id != app.id { dismiss() }
        }
        .onChange(of: failure) { _, newValue in
            if newValue != nil && !reduceMotion { withAnimation(.linear(duration: 0.45)) { shakes += 1 } }
        }
        // Success only (iOS took the whole app): show the checkmark ~1 s, then close.
        // Failures never auto-close. The server keeps its existing post-install grace period and stops itself.
        .onChange(of: presentedPhase.isSuccess) { _, installed in
            autoCloseTask?.cancel()
            guard installed, autoClose, session.appID == app.id else { return }
            let generation = session.generation
            autoCloseTask = Task {
                try? await Task.sleep(nanoseconds: 1_100_000_000)
                guard !Task.isCancelled, session.generation == generation, presentedPhase.isSuccess, session.appID == app.id else { return }
                dismiss() // the success haptic already played when iOS took the app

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

    // MARK: Pieces

    private var statusText: some View {
        VStack(spacing: Space.x1) {
            Text(headline)
                .font(Prism.Typeface.title2.weight(.bold))
                .tracking(-0.4)
                .foregroundStyle(Prism.ink)
                .multilineTextAlignment(.center)
            Text(subheadline)
                .font(.subheadline)
                .monospacedDigit()
                .foregroundStyle(failure != nil ? Prism.bad : (isStalled ? Prism.warn : Prism.ink2))
                .multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
                .transaction { $0.animation = nil }
            if session.appID == app.id, !session.methodDescription.isEmpty {
                Text(session.methodDescription)
                    .font(Prism.Typeface.caption)
                    .foregroundStyle(Prism.ink3)
                    .multilineTextAlignment(.center)
                    .padding(.top, 2)
            }
        }
        .accessibilityElement(children: .combine)
    }

    private func hintView(_ hint: String) -> some View {
        HStack(alignment: .top, spacing: Space.x3) {
            PrismCheck(state: session.installHintIsWarning ? .warn : .wait, size: 22)
                .overlay {
                    if !session.installHintIsWarning {
                        Image(systemName: "info").font(.system(size: 11, weight: .bold)).foregroundStyle(Prism.ink2)
                    }
                }
            Text(hint)
                .font(.footnote)
                .foregroundStyle(Prism.ink)
                .fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 0)
        }
        .padding(Space.x4)
        .prismContent(cornerRadius: 20, shadowed: false)
        .transition(.opacity)
    }

    private var headline: String {
        switch presentedPhase {
        case .stalled(.noManifest): return "iOS hasn\u{2019}t asked for the app yet"
        case .stalled(.noPayload): return "Waiting for iOS"
        case .failed: return "Couldn\u{2019}t install \(app.name)"
        case .installed: return "\(app.name) is installed"
        default: return app.name
        }
    }

    private var subheadline: String {
        switch presentedPhase {
        case .idle, .preparing: return "Starting the local install server\u{2026}"
        case .waitingForPrompt: return "Tap \u{201C}Install\u{201D} on the prompt. Stay in CertSigner until the transfer finishes."
        case .manifestSent: return "iOS read the install manifest. Confirm the prompt to continue."
        case .stalled(.noManifest):
            return "The prompt may have been dismissed, or iOS couldn\u{2019}t reach CertSigner\u{2019}s local server. Reopen the prompt, or try again."
        case .stalled(.noPayload):
            return "If you tapped Cancel, reopen the prompt. If iOS showed an error, try again or switch the install method in Settings → Install."
        case .downloading(let progress):
            let sent = Int64(Double(app.size) * progress)
            return "Transferring · \(sent.byteString) of \(app.size.byteString)"
        case .installing: return "Go to your Home Screen to watch it install."
        case .installed: return "It\u{2019}s on your Home Screen."
        case .failed(let message): return message
        }
    }

    private var isStalled: Bool {
        if case .stalled = presentedPhase { return true }
        return false
    }

    private var stages: some View {
        PrismGroup(cornerRadius: 24) {
            ForEach(Stage.allCases, id: \.rawValue) { stage in
                if stage != .server { PrismHairline(inset: 56) }
                let state = stageState(stage)
                HStack(spacing: Space.x3) {
                    StageCheck(state: state)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(state == .ok ? stage.doneTitle : stage.title)
                            .font(.body.weight(state == .now ? .semibold : .medium))
                            .foregroundStyle(state == .wait ? Prism.ink3 : Prism.ink)
                        if stage == .transfer, case .downloading(let progress) = presentedPhase {
                            Text("\(Int(progress * 100)) %")
                                .font(Prism.Typeface.footnote)
                                .monospacedDigit()
                                .foregroundStyle(Prism.ink2)
                                .transaction { $0.animation = nil }
                        }
                    }
                    Spacer(minLength: 0)
                }
                .padding(.horizontal, Space.x4)
                .frame(minHeight: 52)
                .accessibilityElement(children: .combine)
                .accessibilityValue(stateLabel(state))
            }
        }
    }

    private func stageState(_ stage: Stage) -> PrismCheck.Kind {
        if presentedPhase == .installed || (currentStage.map { stage.rawValue < $0.rawValue } ?? false) { return .ok }
        if failure != nil { return .wait }
        if stage == currentStage { return isStalled ? .warn : .now }
        return .wait
    }

    private func stateLabel(_ state: PrismCheck.Kind) -> String {
        switch state {
        case .ok: return "Done"
        case .now: return "In progress"
        case .warn: return "Waiting"
        case .bad: return "Failed"
        case .wait: return "Pending"
        }
    }

    private var troubleshooting: some View {
        CardSection("Try this", systemImage: "lightbulb") {
            VStack(alignment: .leading, spacing: Space.x2) {
                tip("Fully Local failing? Switch to Semi-Local in Settings → Install (needs internet).")
                tip("Semi-Local failing? Check you're online; it uses api.palera.in for the manifest.")
                tip("“Unable to Install” from iOS usually means the device isn't in the profile, or the certificate is revoked.")
                tip("“Integrity could not be verified” means the signature is bad: re-sign with a valid certificate.")
            }
        }
    }

    private func tip(_ text: String) -> some View {
        HStack(alignment: .top, spacing: Space.x2) {
            Text("•")
            Text(text).fixedSize(horizontal: false, vertical: true)
        }
        .font(.footnote)
        .foregroundStyle(Prism.ink2)
    }

    private var logView: some View {
        VStack(alignment: .leading, spacing: 0) {
            Button {
                Haptics.selection()
                withAnimation(PrismMotion.animation(.sheetContent, reduceMotion: reduceMotion)) { showsLog.toggle() }
            } label: {
                HStack(spacing: Space.x3) {
                    Image(systemName: "text.alignleft").font(.subheadline.weight(.medium)).foregroundStyle(Prism.ink2).frame(width: 24)
                    Text("Install log").font(.body.weight(.medium)).foregroundStyle(Prism.ink)
                    Spacer(minLength: Space.x2)
                    Image(systemName: "chevron.right")
                        .font(.footnote.weight(.semibold))
                        .foregroundStyle(Prism.ink3)
                        .rotationEffect(.degrees(showsLog ? 90 : 0))
                }
                .padding(.horizontal, Space.x4)
                .frame(minHeight: 50)
                .contentShape(Rectangle())
            }
            .buttonStyle(RowPressStyle())
            .accessibilityLabel(showsLog ? "Hide install log" : "Show install log")
            if showsLog {
                PrismHairline(inset: Space.x4)
                VStack(alignment: .leading, spacing: 3) {
                    ForEach(session.log) { line in
                        Text(line.text)
                            .font(.system(.caption2, design: .monospaced))
                            .foregroundStyle(line.isError ? Prism.bad : Prism.ink2)
                            .textSelection(.enabled)
                            .frame(maxWidth: .infinity, alignment: .leading)
                    }
                }
                .padding(Space.x4)
                .transition(.opacity)
            }
        }
        .prismContent(cornerRadius: 24)
        .clipShape(RoundedRectangle(cornerRadius: 24, style: .continuous))
    }

    @ViewBuilder
    private var actions: some View {
        let attempt = session.motion.attempt
        if failure != nil {
            VStack(spacing: Space.x3) {
                PrimaryButton(title: "Try Again", systemImage: "arrow.clockwise") {
                    retry(attempt)
                }
                HStack(spacing: Space.x3) {
                    if let logURL = session.logFileURL() {
                        ShareLink(item: logURL) {
                            Label("Share Log", systemImage: "square.and.arrow.up").frame(maxWidth: .infinity)
                        }
                        .buttonStyle(.app(.secondary))
                    }
                    Button {
                        guard owns(attempt), failure != nil else { return }
                        session.cancel()
                        router.tab = .settings
                        dismiss()
                    } label: {
                        Label("Settings", systemImage: "gearshape").frame(maxWidth: .infinity)
                    }
                    .buttonStyle(.app(.secondary))
                }
            }
        } else if presentedPhase.isSuccess {
            PrimaryButton(title: "Done", systemImage: "checkmark") {
                dismiss()
            }
        } else if presentedPhase.isActive {
            VStack(spacing: Space.x3) {
                if isStalled {
                    Button {
                        retry(attempt)
                    } label: {
                        Label("Try Again", systemImage: "arrow.clockwise").frame(maxWidth: .infinity)
                    }
                    .buttonStyle(.app(.primary))
                }
                HStack(spacing: Space.x3) {
                    Button {
                        guard owns(attempt), isStalled else { return }
                        session.reopenPrompt()
                    } label: {
                        Text("Reopen Prompt").frame(maxWidth: .infinity)
                    }
                    .buttonStyle(.app(.secondary))
                    .disabled(!isStalled)
                    Button {
                        guard owns(attempt), presentedPhase.isActive else { return }
                        session.cancel()
                        dismiss()
                    } label: {
                        Text("Cancel").frame(maxWidth: .infinity)
                    }
                    .buttonStyle(.app(.secondary))
                    .environment(\.themeAccent, Theme.danger)
                }
                Text("Keep this app open until the icon appears on your Home Screen.")
                    .font(Prism.Typeface.footnote)
                    .foregroundStyle(Prism.ink2)
                    .multilineTextAlignment(.center)
            }
        }
    }
}

/// PrismF-Install: the app icon in a pearl well inside a 150 pt spectral ring. Transferring fills
/// the ring with a white bead at its head; waiting phases show a short spectral arc that turns
/// (static with Reduce Motion); installed closes the ring and adds the check badge; a failure
/// turns the ring red with a cross.
struct InstallInstrument: View {
    let phase: InstallPhase
    let motion: InstallMotionSession
    let icon: UIImage?
    let appID: UUID
    let name: String

    @Environment(\.colorScheme) private var scheme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private let side: CGFloat = 150
    private let line: CGFloat = 8

    private var transferring: Bool {
        if case .downloading = phase { return true }
        return phase.isSuccess
    }

    private var failed: Bool { if case .failed = phase { return true }; return false }
    private var waiting: Bool {
        if case .stalled = phase { return true }
        return false
    }

    private var description: String {
        switch phase {
        case .installed: return "Installed"
        case .installing: return "Transferred to iOS, installing"
        case .failed: return "Install failed"
        case .downloading: return "Transfer \(Int(motion.curve.target * 100)) percent"
        case .stalled: return "Waiting for iOS"
        default: return "Preparing transfer"
        }
    }

    var body: some View {
        let dark = scheme == .dark
        ZStack {
            // Soft spectral bloom behind the ring (static).
            Circle()
                .fill(AngularGradient(colors: Prism.spectrum + [Prism.spectrum[0]], center: .center))
                .frame(width: side * 0.9, height: side * 0.9)
                .blur(radius: 30)
                .opacity(failed ? 0 : (dark ? 0.22 : 0.16))
            Circle()
                .stroke(Prism.well, lineWidth: line)
                .frame(width: side, height: side)
            if failed {
                Circle()
                    .stroke(Prism.bad.opacity(0.85), lineWidth: line)
                    .frame(width: side, height: side)
                    .transition(.opacity)
            } else if transferring {
                PrismProgressFrames(curve: motion.curve) { progress, _ in
                    ZStack {
                        Circle()
                            .trim(from: 0, to: CGFloat(max(progress, 0.002)))
                            .stroke(AngularGradient(colors: Prism.spectrum, center: .center,
                                                    startAngle: .degrees(0), endAngle: .degrees(360 * max(progress, 0.01))),
                                    style: StrokeStyle(lineWidth: line, lineCap: .round))
                            .rotationEffect(.degrees(-90))
                            .frame(width: side, height: side)
                        if progress < 0.999 {
                            Circle()
                                .fill(.white)
                                .frame(width: line + 6, height: line + 6)
                                .shadow(color: Prism.rgb(0xAA96FF).opacity(0.8), radius: 4)
                                .overlay(Circle().strokeBorder(Prism.rgb(0x1E2860).opacity(0.2), lineWidth: 0.5))
                                .offset(y: -side / 2)
                                .rotationEffect(.degrees(360 * progress))
                        }
                    }
                }
            } else {
                PrismProgressFrames(turning: phase.isActive) { _, turn in
                    Circle()
                        .trim(from: 0, to: 0.22)
                        .stroke(AngularGradient(colors: Prism.spectrum, center: .center, startAngle: .degrees(0), endAngle: .degrees(80)),
                                style: StrokeStyle(lineWidth: line, lineCap: .round))
                        .rotationEffect(.degrees(-90 + turn * 360))
                        .frame(width: side, height: side)
                }
                .opacity(waiting ? 0.72 : 1)
                .animation(.easeInOut(duration: 0.2), value: waiting)
            }
            // The pearl / smoked well holding the icon.
            Circle()
                .fill(RadialGradient(colors: dark ? [Prism.rgb(0x2A2E3D), Prism.rgb(0x12141C)] : [.white, Prism.rgb(0xE9ECF5)],
                                     center: UnitPoint(x: 0.4, y: 0.3), startRadius: 4, endRadius: side * 0.45))
                .overlay(Circle().strokeBorder(Prism.line, lineWidth: 0.75))
                .frame(width: side - 44, height: side - 44)
                .shadow(color: dark ? .black.opacity(0.5) : Prism.rgb(0x1E2860).opacity(0.12), radius: 8, x: 0, y: 5)
            PrismLitIcon(id: appID, image: icon, name: name, size: 64)
                .saturation(failed ? 0.4 : 1)
                .overlay(alignment: .bottomTrailing) {
                    if failed || phase.isSuccess {
                        PrismCheck(state: failed ? .bad : .ok, size: 28)
                            .background(Circle().fill(Prism.surfaceSolid).padding(-3))
                            .offset(x: 8, y: 8)
                            .transition(reduceMotion ? .opacity : .scale(scale: 0.4).combined(with: .opacity))
                    }
                }
        }
        .frame(width: side + 20, height: side + 20)
        .accessibilityElement()
        .accessibilityLabel(description)
    }
}

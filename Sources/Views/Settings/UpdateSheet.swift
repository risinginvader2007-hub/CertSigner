import SwiftUI

/// Updating CertSigner itself: what is new, what signs it, then download, check, sign and install.
/// iOS asks to confirm and closes CertSigner while it replaces it.
struct UpdateSheet: View {
    @EnvironmentObject private var certificates: CertificateStore
    @EnvironmentObject private var serverCertificates: ServerCertificateStore
    @ObservedObject private var updates = UpdateService.shared
    @ObservedObject private var install = InstallSession.shared
    @AppStorage(SettingsKeys.deviceUDID) private var udid = ""
    @AppStorage(SettingsKeys.installMethod) private var method: InstallMethod = .automatic
    @AppStorage(SettingsKeys.installPaleraFallback) private var paleraFallback = true
    @Environment(\.dismiss) private var dismiss
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.dynamicTypeSize) private var typeSize

    @State private var plan: UpdatePlan?
    @State private var submission = SubmissionGate(request: UUID())
    @State private var preflight: Task<Void, Never>?

    /// Never borrow another app's progress or completion from the shared install server.
    private var updatePhase: InstallPhase {
        guard updates.runState == .installing, let id = updates.trackedInstallAppID else { return .idle }
        if id == install.appID { return install.phase }
        return updates.trackedInstallReachedIOS ? .installing : .preparing
    }

    @State private var showAllNotes = false
    @State private var showsChecks = false
    /// A certificate picked on this sheet (nil = the best match for the installed copy).
    @State private var preferredCertificateID: UUID?
    @State private var showCertificatePicker = false
    /// The app log, for "Share Log" when the check itself fails.
    @State private var appLogURL: URL?
    @AppStorage(SettingsKeys.autoCloseInstall) private var autoClose = true
    @State private var autoCloseTask: Task<Void, Never>?

    var body: some View {
        ScrollView {
            Group {
                switch updates.sheetContent {
                case .update(let update):
                    switch updates.runState {
                    case .idle: offer(update)
                    case .running(let stage, _): running(stage)
                    case .installing: installing
                    case .failed(let stage, let message): failed(stage, message)
                    }
                case .loading(let saved):
                    VStack(alignment: .leading, spacing: Space.x5) {
                        PrismStatement(saved.map { "Build \($0) is out" } ?? "Checking for updates", message: "Getting the details.")
                        PrismWaitingBar()
                    }
                case .failed(let message):
                    PrismStatement("Couldn\u{2019}t check for updates", message: message)
                case .upToDate:
                    PrismReadout(figure: "\(UpdateRules.installedBuild)", eyebrow: "Build", title: "You\u{2019}re up to date",
                                 detail: "Checked just now", size: 108)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, Space.x6)
            .padding(.top, 34)
            .padding(.bottom, Space.x5)
            .animation(PrismMotion.animation(.sheetContent, reduceMotion: reduceMotion), value: stateName)
        }
        .scrollBounceBehavior(.basedOnSize)
        .prismBottomBar { actions }
        .prismSheetSurface()
        .presentationDetents(typeSize.isAccessibilitySize ? [.large] : [.medium, .large], selection: height)
        // The offer needs the room; starting the update gives it back once. After that the height is
        // the person's: no stage, failure or finish moves the sheet under their finger.
        .onChange(of: stateName == "offer", initial: true) { _, offers in detent = offers ? .large : .medium }
        .task {
            AppLog.info("update: sheet opened (\(updates.sheetContent.logName), installed \(UpdateRules.installedBuild), saved latest \(updates.cache.map { String($0.latestBuild) } ?? "none"))")
            // No release details yet (fresh launch with only the saved check, a failed or older
            // check, or one still running): load them, or wait for the running check.
            if updates.available == nil { await updates.check() }
            appLogURL = AppLog.exportCopy()
        }
        .task(id: preferredCertificateID) {
            let fresh = await updates.plan(certificates: certificates, udid: udid, preferredID: preferredCertificateID)
            guard !Task.isCancelled, !submission.hasSubmitted else { return }
            plan = fresh
        }
        .sheet(isPresented: $showCertificatePicker) {
            CertificatePickerSheet(title: "Sign the update with", selectedID: plan?.certificate?.id) { id in
                if id != preferredCertificateID {
                    plan = nil
                    preferredCertificateID = id
                }
            }
            .sheetChrome()
        }
        // iOS has the update: close the sheet like the normal install sheet does (failures stay open).
        .onChange(of: updatePhase) { _, phase in
            autoCloseTask?.cancel()
            guard autoClose, phase.isSuccess, updates.runState == .installing,
                  let appID = updates.trackedInstallAppID, install.appID == appID else { return }
            let generation = install.generation
            autoCloseTask = Task {
                try? await Task.sleep(nanoseconds: 1_200_000_000)
                guard !Task.isCancelled, install.generation == generation, install.phase.isSuccess,
                      install.appID == appID, updates.trackedInstallAppID == appID else { return }
                dismiss()
            }
        }
        .onDisappear {
            autoCloseTask?.cancel()
            cancelPreflight()
        }
    }

    @State private var detent: PresentationDetent = .medium
    /// Always one of the heights on offer: accessibility text sizes only have the large one.
    private var height: Binding<PresentationDetent> {
        Binding(get: { typeSize.isAccessibilitySize ? .large : detent }, set: { detent = $0 })
    }

    /// Which of the sheet's faces is showing; its numbers change without moving anything.
    private var stateName: String {
        guard case .update = updates.sheetContent else { return updates.sheetContent.logName }
        switch updates.runState {
        case .idle: return "offer"
        case .running(let stage, _): return "run\(stage.rawValue)"
        case .installing:
            if case .failed = updatePhase { return "installFailed" }
            return "installing"
        case .failed: return "failed"
        }
    }

    private var installedVersion: String { Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "" }

    // MARK: The offer

    private func offer(_ update: AvailableUpdate) -> some View {
        // A new version number is the news; between builds of one version, the build is.
        let isNewVersion = update.manifest.version != installedVersion
        return VStack(alignment: .leading, spacing: Space.x6) {
            PrismReadout(figure: isNewVersion ? update.manifest.version : "\(update.build)",
                         eyebrow: isNewVersion ? "Build \(update.build)" : "New build",
                         title: "You have \(isNewVersion ? "\(installedVersion), " : "")build \(UpdateRules.installedBuild)",
                         detail: update.manifest.publishedDate?.longDate, size: isNewVersion ? 158 : 108)
            if !update.manifest.notes.isEmpty { notes(update.manifest.notes) }
            signing(update).disabled(submission.hasSubmitted)
        }
    }

    private func notes(_ notes: [String]) -> some View {
        VStack(alignment: .leading, spacing: Space.x3) {
            ForEach(Array((showAllNotes ? notes : Array(notes.prefix(4))).enumerated()), id: \.offset) { _, note in
                Text(note).prismText(.body).foregroundStyle(Prism.ink).fixedSize(horizontal: false, vertical: true)
            }
            if notes.count > 4 {
                Button(showAllNotes ? "Show less" : "All \(notes.count) changes") {
                    withAnimation(PrismMotion.animation(.sheetContent, reduceMotion: reduceMotion)) { showAllNotes.toggle() }
                }
                .buttonStyle(.app(.text))
            }
        }
    }

    @ViewBuilder
    private func signing(_ update: AvailableUpdate) -> some View {
        PrismGroup(footer: "iOS asks before it installs, then closes CertSigner while it replaces it. Your certificates, apps and settings stay.") {
            PrismRow("Download", value: update.manifest.ipa.size.byteString)
            if let plan {
                if certificates.certificates.count > 1 {
                    Button { showCertificatePicker = true } label: {
                        PrismRow(signer(plan.certificate), detail: plan.certificate.flatMap(identity), value: plan.certificate == nil ? "Choose" : "", opens: true)
                    }
                    .buttonStyle(RowPressStyle())
                    .accessibilityHint("An update needs the same team as the installed copy")
                } else if let certificate = plan.certificate {
                    PrismRow(signer(certificate), detail: identity(certificate))
                }
                PrismRow("Bundle ID") {
                    Label("Kept", systemImage: "checkmark").prismText(.row).foregroundStyle(Prism.ok)
                }
                .accessibilityElement(children: .combine)
                .accessibilityHint(plan.running.bundleID)
                checksRow(plan)
                ForEach(plan.checks.filter { showsChecks || $0.passed != true }) { check in checkLine(check) }
            } else {
                PrismRow("Signs with") { StageCheck(state: .now).accessibilityLabel("Checking") }
            }
        }
        .animation(PrismMotion.animation(.sheetContent, reduceMotion: reduceMotion), value: showsChecks)
    }

    private func signer(_ certificate: Certificate?) -> String {
        certificate.map { "Signs with \($0.displayName)" } ?? "Signs with"
    }

    /// What has to fit the installed copy: the team, and how long the result lasts.
    private func identity(_ certificate: Certificate) -> String? {
        let team = certificate.profile.map { "Team \($0.teamID)" }, until = certificate.expirationDate.map { "until \($0.shortDate)" }
        let parts = [team, until].compactMap { $0 }
        return parts.isEmpty ? nil : parts.joined(separator: ", ")
    }

    private func checksRow(_ plan: UpdatePlan) -> some View {
        let passed = plan.checks.filter { $0.passed == true }.count, total = plan.checks.count
        let blocked = plan.checks.contains { $0.passed == false }
        return Button {
            Haptics.selection()
            showsChecks.toggle()
        } label: {
            PrismRow("Checks") {
                HStack(spacing: 6) {
                    Text(passed == total ? "All \(total) passed" : "\(passed) of \(total) passed").prismText(.row)
                    Image(systemName: "chevron.down").font(.footnote.weight(.semibold)).foregroundStyle(Prism.ink2)
                        .rotationEffect(.degrees(showsChecks ? 180 : 0))
                }
                .foregroundStyle(passed == total ? Prism.ok : (blocked ? Prism.bad : Prism.warn))
            }
        }
        .buttonStyle(RowPressStyle())
        .accessibilityHint(showsChecks ? "Hides each check" : "Shows each check")
    }

    private func checkLine(_ check: UpdatePlan.Check) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: Space.x3) {
            PrismCheck(state: check.passed == true ? .ok : (check.passed == false ? .bad : .warn), size: 18)
            VStack(alignment: .leading, spacing: Space.hair) {
                Text(check.title).prismText(.detail).fontWeight(.medium).foregroundStyle(Prism.ink)
                Text(check.detail).prismText(.rowDetail).foregroundStyle(Prism.ink2)
            }
            .fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 0)
        }
        .padding(.vertical, 11)
        .transition(.opacity)
        .accessibilityElement(children: .combine)
    }

    // MARK: Running

    private func running(_ stage: UpdateService.Stage) -> some View {
        let measured = stage != .verify && !updates.stageProgress.indeterminate
        let percent = updates.stageProgress.curve.target.formatted(.percent.precision(.fractionLength(0)))
        return VStack(alignment: .leading, spacing: Space.x5) {
            PrismReadout(figure: "\(stage.rawValue + 1)", eyebrow: "of \(UpdateService.Stage.allCases.count)",
                         title: measured ? "\(stage.title), \(percent)" : stage.title,
                         detail: "Build \(UpdateRules.installedBuild) keeps working until iOS replaces it.", size: 108)
                .accessibilityAddTraits(.updatesFrequently)
            if measured {
                PrismProgressFrames(curve: updates.stageProgress.curve) { fraction, _ in ProgressBar(progress: fraction, interpolated: true) }
                    .id(updates.runAttempt)
            } else {
                PrismWaitingBar()
            }
        }
    }

    @ViewBuilder
    private var installing: some View {
        if case .failed(let message) = updatePhase {
            PrismStatement("iOS didn\u{2019}t install the update", message: "\(message) Build \(UpdateRules.installedBuild) is untouched and keeps working.")
        } else {
            let last = UpdateService.Stage.allCases.count
            VStack(alignment: .leading, spacing: Space.x5) {
                PrismReadout(figure: "\(last)", eyebrow: "of \(last)", title: installHeadline, detail: installDetail, size: 108)
                if case .downloading = updatePhase {
                    PrismProgressFrames(curve: install.motion.curve) { fraction, _ in ProgressBar(progress: fraction, interpolated: true) }
                } else if updatePhase.isSuccess {
                    ProgressBar(progress: 1)
                } else {
                    PrismWaitingBar()
                }
            }
        }
    }

    private var installHeadline: String {
        switch updatePhase {
        case .idle, .preparing: return "Getting ready"
        case .waitingForPrompt, .manifestSent: return "Tap Install when iOS asks"
        case .stalled(.noManifest): return "iOS hasn\u{2019}t asked yet"
        case .stalled(.noPayload): return "Waiting for iOS"
        case .downloading(let fraction): return "Copying, \(fraction.formatted(.percent.precision(.fractionLength(0))))"
        case .installing, .installed: return "iOS is installing it"
        case .failed: return "Not installed"
        }
    }

    private var installDetail: String {
        switch updatePhase {
        case .installing, .installed: return "CertSigner closes now. Open it again from the Home Screen."
        case .stalled: return "If you closed the prompt, open it again."
        default: return "Keep CertSigner open until it has copied."
        }
    }

    private func failed(_ stage: UpdateService.Stage, _ message: String) -> some View {
        VStack(alignment: .leading, spacing: Space.x4) {
            PrismStatement(stage == .sign ? "The update couldn\u{2019}t be signed" : "The update didn\u{2019}t finish",
                           message: message, large: true)
            Text("Build \(UpdateRules.installedBuild) is untouched and keeps working, with your certificates and apps.")
                .prismText(.detail)
                .foregroundStyle(Prism.ink2)
        }
    }

    // MARK: Keys

    @ViewBuilder
    private var actions: some View {
        let request = submission.request
        switch updates.sheetContent {
        case .update(let update):
            switch updates.runState {
            case .idle:
                PrimaryButton(title: "Update", systemImage: "arrow.down.to.line", isLoading: submission.hasSubmitted, playsActivationHaptic: false) {
                    start(update, request: request)
                }
                .disabled(!(plan?.canUpdate ?? false))
                HStack {
                    if updates.skippedBuild != update.build {
                        Button("Skip This Build") {
                            updates.skip(update)
                            dismiss()
                        }
                        .buttonStyle(.app(.text))
                    }
                    Spacer(minLength: Space.x4)
                    Button("Later", action: close).buttonStyle(.app(.text))
                }
                .padding(.horizontal, Space.x1)
                .disabled(submission.hasSubmitted)
            case .running:
                Button("Cancel") { updates.cancel() }.buttonStyle(.app(.secondary))
            case .installing:
                if case .stalled = updatePhase {
                    Button("Open Prompt Again") { install.reopenPrompt() }.buttonStyle(.app(.primary))
                } else if case .failed = updatePhase {
                    retryKeys(update, request: request)
                }
                if !updatePhase.isSuccess { Button("Close", action: close).buttonStyle(.app(.text)) }
            case .failed:
                retryKeys(update, request: request)
            }
        case .failed:
            KeyPair {
                Button("Try Again") {
                    Task {
                        await updates.check()
                        appLogURL = AppLog.exportCopy()
                    }
                }
                .buttonStyle(.app(.primary))
            } other: {
                Button("Close", action: close).buttonStyle(.app(.secondary))
            }
            if let appLogURL { ShareLink(item: appLogURL) { Text("Share Log") }.buttonStyle(.app(.text)) }
        case .loading, .upToDate:
            Button("Close", action: close).buttonStyle(.app(.secondary))
        }
    }

    @ViewBuilder
    private func retryKeys(_ update: AvailableUpdate, request: UUID) -> some View {
        KeyPair {
            PrimaryButton(title: "Try Again", systemImage: "arrow.clockwise", isLoading: submission.hasSubmitted, playsActivationHaptic: false) {
                start(update, request: request)
            }
        } other: {
            Button("Later", action: close).buttonStyle(.app(.secondary))
        }
        if let url = updates.logFileURL { ShareLink(item: url) { Text("Share Log") }.buttonStyle(.app(.text)) }
    }

    private func close() {
        cancelPreflight()
        if updates.isRunning { updates.cancel() }
        dismiss()
    }

    private func cancelPreflight() {
        preflight?.cancel()
        preflight = nil
        submission.startRequest(UUID())
    }

    private func start(_ update: AvailableUpdate, request: UUID) {
        if case .failed(let message) = updatePhase { updates.endInstall(message) }
        let initial = updates.runState
        guard submission.submit(request: request, isEnabled: !updates.isRunning && initial != .installing) else { return }
        let preferred = preferredCertificateID ?? plan?.certificate?.id
        preflight = Task { @MainActor in
            let fresh = await updates.plan(certificates: certificates, udid: udid, preferredID: preferred)
            guard !Task.isCancelled, request == submission.request else { return }
            defer {
                preflight = nil
                submission.startRequest(UUID())
            }
            guard updates.runState == initial else { return }
            guard updates.available == update else {
                updates.resetRun()
                return
            }
            plan = fresh
            guard fresh.canUpdate, preferred == nil || preferred == fresh.certificate?.id else {
                preferredCertificateID = nil
                updates.resetRun()
                Haptics.warning()
                return
            }
            Haptics.impact(.medium)
            updates.start(update, plan: fresh, certificates: certificates, serverCertificates: serverCertificates,
                          method: method, paleraFallback: paleraFallback)
        }
    }
}

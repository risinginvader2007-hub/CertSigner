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
        NavigationStack {
            ScrollView {
                Group {
                    switch updates.sheetContent {
                    case .update(let update):
                        switch updates.runState {
                        case .idle: offer(update)
                        case .running(let stage, _): running(stage, update)
                        case .installing: installing(update)
                        case .failed(let stage, let message): failed(stage, message)
                        }
                    case .loading(let saved):
                        VStack(spacing: 0) {
                            PrismStatement(saved.map { "Build \($0) is out" } ?? "Checking for updates", message: "Getting the details.") { PrismSpinner(size: 24) }
                        }
                    case .failed(let message):
                        PrismStatement("Couldn\u{2019}t check for updates", message: message)
                    case .upToDate:
                        VStack(alignment: .leading, spacing: Space.x6) {
                            PrismReadout(figure: "\(UpdateRules.installedBuild)", title: "You\u{2019}re up to date", detail: "Build \(UpdateRules.installedBuild) \u{00B7} checked just now", height: 64)
                        }
                        .onGround()
                    }
                }
                .transition(.handover)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.horizontal, Prism.Metrics.margin)
                .padding(.top, Space.x4)
                .padding(.bottom, Space.x5)
                .animation(PrismMotion.animation(.sheetContent, reduceMotion: reduceMotion), value: stateName)
            }
            .scrollBounceBehavior(.basedOnSize)
            .prismBottomBar { actions }
            .navigationTitle("Update")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                if !updates.isRunning, !updatePhase.isSuccess {
                    ToolbarItem(placement: .cancellationAction) { Button(stateName == "offer" ? "Later" : "Close", action: close) }
                }
            }
        }
        .prismBars()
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
        VStack(alignment: .leading, spacing: 26) {
            summary(update)
            if !update.manifest.notes.isEmpty { notes(update.manifest.notes) }
            signing(update).disabled(submission.hasSubmitted)
        }
    }

    /// A new version number is the news; between builds of one version, the build is.
    private func summary(_ update: AvailableUpdate) -> some View {
        let isNewVersion = update.manifest.version != installedVersion
        return PrismReadout(figure: "\(update.build)", title: isNewVersion ? "CertSigner \(update.manifest.version)" : "New build",
                            detail: [update.manifest.ipa.size.byteString, update.manifest.publishedDate?.shortDate].compactMap { $0 }.joined(separator: " \u{00B7} ")
                                + "\nYou have \(isNewVersion ? "\(installedVersion), " : "")build \(UpdateRules.installedBuild)", height: 64)
            .onGround()
    }

    private func notes(_ notes: [String]) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            PrismGroupTitle("What\u{2019}s new")
            VStack(alignment: .leading, spacing: 10) {
                ForEach(Array((showAllNotes ? notes : Array(notes.prefix(3))).enumerated()), id: \.offset) { _, note in
                    HStack(alignment: .firstTextBaseline, spacing: 10) {
                        Capsule().fill(Prism.ink3).frame(width: 8, height: 1.5).alignmentGuide(.firstTextBaseline) { $0[.bottom] + 4 }.accessibilityHidden(true)
                        Text(note).prismText(.body).foregroundStyle(Prism.ink2).fixedSize(horizontal: false, vertical: true)
                    }
                }
                if notes.count > 3 {
                    Button(showAllNotes ? "Show less" : "All \(notes.count) changes") {
                        withAnimation(PrismMotion.animation(.sheetContent, reduceMotion: reduceMotion)) { showAllNotes.toggle() }
                    }
                    .buttonStyle(.app(.text, size: .compact))
                }
            }
            .padding(Prism.Metrics.inset)
            .frame(maxWidth: .infinity, alignment: .leading)
            .prismTile()
        }
    }

    private func signing(_ update: AvailableUpdate) -> some View {
        PrismGroup("Signs with", footer: "iOS asks before it installs, then closes CertSigner while it replaces it. Your certificates, apps and settings stay.") {
            if let plan {
                if certificates.certificates.count > 1 {
                    Button { showCertificatePicker = true } label: { signer(plan.certificate) { PrismValue(text: plan.certificate == nil ? "Choose" : "Change", opens: true) } }
                        .buttonStyle(RowPressStyle())
                        .accessibilityHint("An update needs the same team as the installed copy")
                } else {
                    signer(plan.certificate) { EmptyView() }
                }
                PrismRow("Bundle ID") {
                    Label("Kept", systemImage: "checkmark").prismText(.detail).fontWeight(.medium).foregroundStyle(Prism.ok)
                }
                .accessibilityElement(children: .combine)
                .accessibilityHint(plan.running.bundleID)
                checksRow(plan)
                ForEach(plan.checks.filter { showsChecks || $0.passed != true }) { check in checkLine(check) }
            } else {
                PrismRow("Checking your certificates") { PrismSpinner() }
            }
        }
        .animation(PrismMotion.animation(.sheetContent, reduceMotion: reduceMotion), value: showsChecks)
    }

    @ViewBuilder
    private func signer<Trailing: View>(_ certificate: Certificate?, @ViewBuilder trailing: () -> Trailing) -> some View {
        if let certificate {
            CertificateRow(certificate, detail: identity(certificate), tone: certificate.canSign() ? .neutral : .signal, trailing: trailing)
        } else {
            PrismRow("No certificate", detail: "Add one to update CertSigner", trailing: trailing)
        }
    }

    /// What has to fit the installed copy: the team, and how long the result lasts.
    private func identity(_ certificate: Certificate) -> String {
        let team = certificate.profile.map { "Team \($0.teamID)" }, until = certificate.canSign() ? certificate.expirationDate.map { "until \($0.shortDate)" } : certificate.validityLine
        return [team, until].compactMap { $0 }.joined(separator: " \u{00B7} ")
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
                    Text(passed == total ? "All \(total) passed" : "\(passed) of \(total) passed").prismText(.detail).fontWeight(.medium)
                    Image(systemName: "chevron.down").font(.footnote.weight(.semibold)).foregroundStyle(Prism.ink2)
                        .rotationEffect(.degrees(showsChecks ? 180 : 0))
                }
                .foregroundStyle(passed == total ? Prism.ok : blocked ? Prism.signal : Prism.ink2)
            }
        }
        .buttonStyle(RowPressStyle())
        .accessibilityHint(showsChecks ? "Hides each check" : "Shows each check")
    }

    private func checkLine(_ check: UpdatePlan.Check) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: Space.x3) {
            PrismCheck(state: check.passed == true ? .ok : check.passed == false ? .bad : .wait, size: 18)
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

    private static let steps = UpdateService.Stage.allCases.map(\.title)
    private var isCopying: Bool { if case .downloading = updatePhase { true } else { false } }

    private func running(_ stage: UpdateService.Stage, _ update: AvailableUpdate) -> some View {
        let measured = stage != .verify && !updates.stageProgress.indeterminate
        var steps = Self.steps
        if measured { steps[stage.rawValue] += ", \(updates.stageProgress.curve.target.formatted(.percent.precision(.fractionLength(0))))" }
        return VStack(alignment: .leading, spacing: Space.x6) {
            summary(update)
            PrismSteps(steps: steps, current: stage.rawValue, curve: measured ? updates.stageProgress.curve : nil).id(updates.runAttempt)
            Text("Build \(UpdateRules.installedBuild) keeps working until iOS replaces it.").prismText(.detail).foregroundStyle(Prism.ink2).onGround()
        }
    }

    @ViewBuilder
    private func installing(_ update: AvailableUpdate) -> some View {
        if case .failed(let message) = updatePhase {
            PrismStatement("iOS didn\u{2019}t install the update", message: "\(message) Build \(UpdateRules.installedBuild) is untouched and keeps working.")
        } else {
            VStack(alignment: .leading, spacing: Space.x6) {
                summary(update)
                PrismSteps(steps: Self.steps.dropLast() + [installHeadline], current: Self.steps.count - 1, curve: isCopying ? install.motion.curve : nil)
                Text(installDetail).prismText(.detail).foregroundStyle(Prism.ink2).onGround()
            }
        }
    }

    private var installHeadline: String {
        switch updatePhase {
        case .idle, .preparing: return "Starting the install server"
        case .waitingForPrompt, .manifestSent: return "Tap Install when iOS asks"
        case .stalled(.noManifest): return "iOS hasn\u{2019}t asked yet"
        case .stalled(.noPayload): return "Waiting for iOS"
        case .downloading(let fraction): return "Sending the app, \(fraction.formatted(.percent.precision(.fractionLength(0))))"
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
        PrismStatement(stage == .sign ? "The update couldn\u{2019}t be signed" : "The update didn\u{2019}t finish",
                       message: "\(message)\n\nBuild \(UpdateRules.installedBuild) is untouched and keeps working, with your certificates and apps.")
    }

    // MARK: Keys

    @ViewBuilder
    private var actions: some View {
        let request = submission.request
        switch updates.sheetContent {
        case .update(let update):
            switch updates.runState {
            case .idle:
                KeyPair {
                    PrimaryButton(title: "Update", systemImage: "arrow.down.to.line", isLoading: submission.hasSubmitted, playsActivationHaptic: false) {
                        start(update, request: request)
                    }
                    .disabled(!(plan?.canUpdate ?? false))
                } other: {
                    if updates.skippedBuild != update.build {
                        Button("Skip This Build") {
                            updates.skip(update)
                            dismiss()
                        }
                        .buttonStyle(.app(.quiet))
                        .frame(maxWidth: .infinity)
                        .disabled(submission.hasSubmitted)
                    }
                }
            case .running:
                Button("Cancel") { updates.cancel() }.buttonStyle(.app(.secondary))
            case .installing:
                if case .stalled = updatePhase {
                    Button { install.reopenPrompt() } label: { Label("Open Prompt Again", systemImage: "arrow.clockwise") }.buttonStyle(.app(.primary))
                } else if case .failed = updatePhase {
                    retryKeys(update, request: request)
                }
            case .failed:
                retryKeys(update, request: request)
            }
        case .failed:
            Button {
                Task {
                    await updates.check()
                    appLogURL = AppLog.exportCopy()
                }
            } label: {
                Label("Try Again", systemImage: "arrow.clockwise")
            }
            .buttonStyle(.app(.primary))
            if let appLogURL { ShareLink(item: appLogURL) { Text("Share Log") }.buttonStyle(.app(.quiet)) }
        case .loading: EmptyView()
        case .upToDate: Button("Done", action: close).buttonStyle(.app(.primary))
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
        if let url = updates.logFileURL { ShareLink(item: url) { Text("Share Log") }.buttonStyle(.app(.quiet)) }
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

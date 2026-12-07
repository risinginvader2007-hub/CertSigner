import SwiftUI

/// "Update CertSigner": what's new, which certificate signs it, the pre-update checks, then
/// Download → Verify → Sign → Install with progress. Installing goes through the same install
/// session as every app: iOS asks to confirm and closes CertSigner while it updates it.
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

    @State private var plan: UpdatePlan?
    @State private var showAllNotes = false
    @State private var showLog = false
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
                VStack(alignment: .leading, spacing: Space.x5) {
                    switch updates.sheetContent {
                    case .update(let update):
                        header(update)
                        if updates.runState == .idle {
                            notes(update)
                            signing
                        } else {
                            progress(update)
                        }
                    case .loading(let savedBuild):
                        loading(savedBuild)
                    case .failed(let message):
                        ErrorState(title: "Couldn't check for updates", message: message,
                                   onRetry: {
                                       Task {
                                           await updates.check()
                                           appLogURL = AppLog.exportCopy()
                                       }
                                   })
                        appLogLink
                    case .upToDate:
                        upToDate
                    }
                }
                .padding(.horizontal, Prism.Metrics.margin)
                .padding(.vertical, Space.x3)
                .animation(PrismMotion.animation(.sheetContent, reduceMotion: reduceMotion), value: updates.runState == .idle)
            }
            .navigationTitle("Update CertSigner")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Close") {
                        if updates.isRunning { updates.cancel() }
                        dismiss()
                    }
                }
            }
            .safeAreaInset(edge: .bottom) {
                actions
                    .padding(.horizontal, Prism.Metrics.margin)
                    .padding(.top, Space.x2)
                    .padding(.bottom, Space.x3)
            }
        }
        .task {
            AppLog.info("update: sheet opened (\(updates.sheetContent.logName), installed \(UpdateRules.installedBuild), saved latest \(updates.cache.map { String($0.latestBuild) } ?? "none"))")
            // No release details yet (fresh launch with only the saved check, a failed or older
            // check, or one still running): load them, or wait for the running check.
            if updates.available == nil { await updates.check() }
            appLogURL = AppLog.exportCopy()
            plan = await updates.plan(certificates: certificates, udid: udid)
        }
        .sheet(isPresented: $showCertificatePicker) {
            CertificatePickerSheet(title: "Sign the Update With", selectedID: plan?.certificate?.id) { id in
                preferredCertificateID = id
                Task { plan = await updates.plan(certificates: certificates, udid: udid, preferredID: id) }
            }
            .sheetChrome()
        }
        // iOS has the update: close the sheet like the normal install sheet does (failures stay open).
        .onChange(of: install.phase) { phase in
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
        .onDisappear { autoCloseTask?.cancel() }
    }

    // MARK: Pieces

    /// PrismF-Update: the optical mark, "Build N is available", what is installed now.
    private func header(_ update: AvailableUpdate) -> some View {
        VStack(spacing: Space.x3) {
            PrismMarkTile(side: 84)
            Text("Build \(update.build) is available")
                .font(Prism.Typeface.title2.weight(.bold))
                .tracking(-0.4)
                .foregroundStyle(Prism.ink)
                .multilineTextAlignment(.center)
            Text(subtitle(update))
                .font(.subheadline)
                .foregroundStyle(Prism.ink2)
                .multilineTextAlignment(.center)
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, Space.x2)
        .accessibilityElement(children: .combine)
    }

    private func subtitle(_ update: AvailableUpdate) -> String {
        var parts = ["You have build \(UpdateRules.installedBuild)", update.manifest.ipa.size.byteString]
        if let date = update.manifest.publishedDate { parts.append(date.formatted(date: .abbreviated, time: .omitted)) }
        return parts.joined(separator: " · ")
    }

    @ViewBuilder
    private func notes(_ update: AvailableUpdate) -> some View {
        if !update.manifest.notes.isEmpty {
            VStack(alignment: .leading, spacing: Space.x2) {
                SectionHeader("What\u{2019}s New")
                VStack(alignment: .leading, spacing: Space.x3) {
                    let shown = showAllNotes ? update.manifest.notes : Array(update.manifest.notes.prefix(5))
                    ForEach(Array(shown.enumerated()), id: \.offset) { _, note in
                        HStack(alignment: .firstTextBaseline, spacing: Space.x3) {
                            Circle()
                                .fill(AngularGradient(colors: Prism.spectrum, center: .center))
                                .frame(width: 7, height: 7)
                                .alignmentGuide(.firstTextBaseline) { $0[.bottom] - 1 }
                            Text(note)
                                .font(.body)
                                .foregroundStyle(Prism.ink)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                    }
                    if update.manifest.notes.count > 5 {
                        Button(showAllNotes ? "Show Less" : "Show All \(update.manifest.notes.count)") {
                            withAnimation(PrismMotion.animation(.sheetContent, reduceMotion: reduceMotion)) { showAllNotes.toggle() }
                        }
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(Prism.ink)
                    }
                }
                .padding(Space.x4)
                .frame(maxWidth: .infinity, alignment: .leading)
                .prismContent(cornerRadius: 24)
            }
        }
    }

    @ViewBuilder
    private var signing: some View {
        if let plan {
            VStack(alignment: .leading, spacing: Space.x2) {
                SectionHeader("Signs with")
                PrismGroup(cornerRadius: 24) {
                    if let certificate = plan.certificate {
                        valueRow("Certificate", certificate.nickname)
                        if let team = certificate.profile?.teamID {
                            PrismHairline(inset: Space.x4)
                            valueRow("Team", team, monospaced: true)
                        }
                        if let expiry = certificate.expirationDate {
                            PrismHairline(inset: Space.x4)
                            valueRow("Expires", expiry.formatted(date: .abbreviated, time: .omitted))
                        }
                        PrismHairline(inset: Space.x4)
                    }
                    HStack {
                        Text("Bundle ID").font(.body.weight(.medium)).foregroundStyle(Prism.ink)
                        Spacer(minLength: Space.x2)
                        Label("Kept", systemImage: "checkmark")
                            .font(.body.weight(.medium))
                            .foregroundStyle(Prism.ok)
                    }
                    .padding(.horizontal, Space.x4)
                    .frame(minHeight: 52)
                    .accessibilityElement(children: .combine)
                    .accessibilityHint(plan.running.bundleID)
                    if certificates.certificates.count > 1 {
                        PrismHairline(inset: Space.x4)
                        Button {
                            Haptics.selection()
                            showCertificatePicker = true
                        } label: {
                            HStack {
                                Text("Use Another Certificate").font(.body.weight(.medium)).foregroundStyle(Prism.ink)
                                Spacer()
                                PrismChevron()
                            }
                            .padding(.horizontal, Space.x4)
                            .frame(minHeight: 52)
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(RowPressStyle())
                        .accessibilityHint("The same team as the installed copy is needed for an update")
                    }
                }
            }
            VStack(alignment: .leading, spacing: Space.x2) {
                SectionHeader("Checks")
                PrismGroup(cornerRadius: 24) {
                    ForEach(Array(plan.checks.enumerated()), id: \.element.id) { index, check in
                        if index > 0 { PrismHairline(inset: 56) }
                        HStack(alignment: .top, spacing: Space.x3) {
                            PrismCheck(state: check.passed == true ? .ok : check.passed == false ? .bad : .wait)
                                .padding(.top, 1)
                            VStack(alignment: .leading, spacing: 2) {
                                Text(check.title).font(.body.weight(.medium)).foregroundStyle(Prism.ink)
                                Text(check.detail).font(Prism.Typeface.footnote).foregroundStyle(Prism.ink2)
                                    .fixedSize(horizontal: false, vertical: true)
                            }
                            Spacer(minLength: 0)
                        }
                        .padding(.horizontal, Space.x4)
                        .padding(.vertical, Space.x3)
                        .accessibilityElement(children: .combine)
                    }
                }
            }
            Text("iOS shows an install prompt: tap Install. CertSigner closes while iOS updates it; open it again from the Home Screen. Your certificates, apps and settings stay.")
                .font(Prism.Typeface.footnote)
                .foregroundStyle(Prism.ink2)
                .padding(.horizontal, Space.x1)
        } else {
            LoadingSkeleton()
        }
    }

    private func valueRow(_ label: String, _ value: String, monospaced: Bool = false) -> some View {
        HStack(spacing: Space.x3) {
            Text(label).font(.body.weight(.medium)).foregroundStyle(Prism.ink)
            Spacer(minLength: Space.x2)
            Text(value)
                .font(monospaced ? .system(.subheadline, design: .monospaced) : .body)
                .foregroundStyle(Prism.ink2)
                .identifierText(minimumScale: 0.85)
        }
        .padding(.horizontal, Space.x4)
        .frame(minHeight: 52)
        .accessibilityElement(children: .combine)
    }

    private func progress(_ update: AvailableUpdate) -> some View {
        VStack(alignment: .leading, spacing: Space.x2) {
            SectionHeader("Updating to build \(update.build)")
            PrismGroup(cornerRadius: 24) {
                ForEach(Array(UpdateService.Stage.allCases.enumerated()), id: \.element) { index, stage in
                    if index > 0 { PrismHairline(inset: 56) }
                    stageRow(stage)
                }
            }
            if updates.runState == .installing {
                VStack(alignment: .leading, spacing: 2) {
                    Text(installHeadline)
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(Prism.ink)
                    Text(installDetail)
                        .font(Prism.Typeface.footnote)
                        .foregroundStyle(Prism.ink2)
                }
                .padding(.horizontal, Space.x1)
                .padding(.top, Space.x2)
            }
            if case .failed(let stage, let message) = updates.runState {
                ErrorState(title: stage == .sign ? "Signing the update failed" : "Update didn\u{2019}t finish", message: message,
                           details: updates.log.suffix(30).map { ($0.isError ? "⚠︎ " : "") + $0.text }.joined(separator: "\n"),
                           compact: true)
            }
            if case .failed(let message) = install.phase, updates.runState == .installing {
                ErrorState(title: "Install didn\u{2019}t finish", message: message, compact: true)
            }
        }
    }

    private func stageRow(_ stage: UpdateService.Stage) -> some View {
        let state = stageState(stage)
        return HStack(alignment: .center, spacing: Space.x3) {
            PrismCheck(state: {
                switch state {
                case .done: return .ok
                case .active: return .now
                case .failed: return .bad
                case .waiting: return .wait
                }
            }())
            VStack(alignment: .leading, spacing: Space.x1) {
                Text(stage.title)
                    .font(.body.weight(state == .active ? .semibold : .medium))
                    .foregroundStyle(state == .waiting ? Prism.ink3 : Prism.ink)
                if case .running(stage, let value) = updates.runState, stage != .verify {
                    ProgressBar(progress: value)
                }
                if stage == .install, case .downloading(let value) = install.phase {
                    ProgressBar(progress: value)
                }
            }
            Spacer(minLength: 0)
        }
        .padding(.horizontal, Space.x4)
        .frame(minHeight: 52)
        .accessibilityElement(children: .combine)
    }

    private enum StageState { case waiting, active, done, failed }

    private func stageState(_ stage: UpdateService.Stage) -> StageState {
        switch updates.runState {
        case .idle: return .waiting
        case .running(let current, _):
            return stage.rawValue < current.rawValue ? .done : stage == current ? .active : .waiting
        case .installing:
            if stage != .install { return .done }
            if case .failed = install.phase { return .failed }
            return install.phase.isSuccess ? .done : .active
        case .failed(let current, _):
            return stage.rawValue < current.rawValue ? .done : stage == current ? .failed : .waiting
        }
    }

    private var installHeadline: String {
        switch install.phase {
        case .idle, .preparing: return "Preparing the install…"
        case .waitingForPrompt, .manifestSent: return "Tap “Install” on the iOS prompt"
        case .stalled(.noManifest): return "iOS hasn't asked for the update yet"
        case .stalled(.noPayload): return "Waiting for iOS to download the update"
        case .downloading: return "Sending the update to iOS…"
        case .installing, .installed: return "iOS is installing the update"
        case .failed: return "Install didn't finish"
        }
    }

    private var installDetail: String {
        switch install.phase {
        case .installing, .installed:
            return "CertSigner closes now. Open it again from the Home Screen to finish."
        case .stalled:
            return "If you dismissed the prompt, reopen it. Keep CertSigner open until the transfer finishes."
        default:
            return "Keep CertSigner open until the transfer finishes."
        }
    }

    /// Visible progress while the release details load (never an empty sheet).
    private func loading(_ savedBuild: Int?) -> some View {
        VStack(spacing: Space.x3) {
            ProgressView()
                .controlSize(.large)
            Text(savedBuild.map { "Loading build \($0)…" } ?? "Checking for updates…")
                .font(.headline)
            Text("Getting the release details from GitHub.")
                .font(.subheadline)
                .foregroundStyle(Prism.ink2)
        }
        .frame(maxWidth: .infinity)
        .padding(.top, Space.x8)
        .accessibilityElement(children: .combine)
    }

    @ViewBuilder
    private var appLogLink: some View {
        if let url = appLogURL {
            ShareLink(item: url) {
                Label("Share Log", systemImage: "square.and.arrow.up")
            }
            .buttonStyle(.app(.secondary))
            .frame(maxWidth: .infinity)
        }
    }

    /// PrismF-UpToDate: the optical mark with its check, "CertSigner is up to date", the build.
    private var upToDate: some View {
        VStack(spacing: Space.x3) {
            PrismMarkTile(side: 84)
                .overlay(alignment: .bottomTrailing) {
                    PrismCheck(state: .ok, size: 30)
                        .background(Circle().fill(Prism.surfaceSolid).padding(-3))
                        .offset(x: 8, y: 8)
                }
            Text("CertSigner is up to date")
                .font(Prism.Typeface.title2.weight(.bold))
                .foregroundStyle(Prism.ink)
                .padding(.top, Space.x2)
            Text("Build \(UpdateRules.installedBuild)")
                .font(.subheadline)
                .monospacedDigit()
                .foregroundStyle(Prism.ink2)
        }
        .frame(maxWidth: .infinity)
        .padding(.top, Space.x8)
        .accessibilityElement(children: .combine)
    }

    // MARK: Actions

    @ViewBuilder
    private var actions: some View {
        if let update = updates.available {
            VStack(spacing: Space.x2) {
                switch updates.runState {
                case .idle:
                    PrimaryButton(title: "Update to Build \(update.build)", systemImage: "arrow.down.to.line") { start(update) }
                        .disabled(!(plan?.canUpdate ?? false))
                    if updates.skippedBuild != update.build {
                        Button("Skip This Build") {
                            updates.skip(update)
                            dismiss()
                        }
                        .buttonStyle(.app(.plain, size: .medium))
                    }
                case .running:
                    Button("Cancel") { updates.cancel() }
                        .buttonStyle(.app(.secondary))
                        .environment(\.themeAccent, Theme.danger)
                case .installing:
                    if case .stalled = install.phase {
                        PrimaryButton(title: "Reopen Prompt", systemImage: "hand.tap") { install.reopenPrompt() }
                    }
                    if case .failed = install.phase {
                        PrimaryButton(title: "Try Again", systemImage: "arrow.clockwise") { updates.resetRun(); start(update) }
                        shareLog
                    }
                case .failed:
                    PrimaryButton(title: "Try Again", systemImage: "arrow.clockwise") {
                        updates.resetRun()
                        start(update)
                    }
                    shareLog
                }
            }
        }
    }

    @ViewBuilder
    private var shareLog: some View {
        if let url = updates.logFileURL {
            ShareLink(item: url) {
                Label("Share Log", systemImage: "square.and.arrow.up")
            }
            .buttonStyle(.app(.secondary))
        }
    }

    private func start(_ update: AvailableUpdate) {
        Task {
            let fresh = await updates.plan(certificates: certificates, udid: udid, preferredID: preferredCertificateID)
            plan = fresh
            guard fresh.canUpdate else {
                Haptics.warning()
                return
            }
            Haptics.impact(.medium)
            updates.start(update, plan: fresh, certificates: certificates, serverCertificates: serverCertificates,
                          method: method, paleraFallback: paleraFallback)
        }
    }
}

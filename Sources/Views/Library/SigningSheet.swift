import SwiftUI

/// One signing attempt, live: the dial with the app in it, the four real steps around it, and what is
/// happening in words. Signing runs in the queue, so closing this hides it and stops nothing.
struct SigningLogSheet: View {
    let taskID: UUID

    @EnvironmentObject private var queue: SigningQueue
    @EnvironmentObject private var library: LibraryStore
    @EnvironmentObject private var signedApps: SignedAppsStore
    @EnvironmentObject private var toasts: ToastCenter
    @EnvironmentObject private var certificates: CertificateStore
    @Environment(\.dismiss) private var dismiss
    @State private var appName = "App"
    @State private var certificateName: String?
    @State private var choosingCertificate = false
    @State private var showsLog = false
    @State private var installTarget: SignedApp?
    @State private var shareableLog: URL?
    /// Captured on open: a staged IPA and its icon can be deleted once signing succeeds.
    @State private var icon: UIImage?
    /// The last live job seen for this task. The queue drops a finished job at once; holding it lets
    /// the dial finish on the result instead of disappearing.
    @State private var heldJob: SigningJob?

    private var task: SigningTask? { queue.tasks.first { $0.id == taskID } }
    private var result: SigningAttemptResult? { queue.results[taskID] }

    private var job: SigningJob? {
        if let current = queue.jobs[taskID] { return current }
        if task?.status == .queued { return nil }
        return result?.attemptID == heldJob?.attemptID ? heldJob : nil
    }

    private var signedApp: SignedApp? {
        guard let id = result?.signedAppID, task == nil || result?.attemptID == job?.attemptID else { return nil }
        return signedApps.apps.first { $0.id == id }
    }

    private var failure: String? {
        if task?.status == .failed { return task?.errorMessage ?? "Signing stopped." }
        if task == nil, case .failed(let message)? = result?.outcome { return message }
        return nil
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                heading
                Group {
                    if let job {
                        LiveSigningInstrument(job: job, icon: icon, name: appName)
                    } else {
                        SigningInstrument(state: settledState, share: signedApp == nil ? 0 : 1, icon: icon, name: appName)
                    }
                }
                .frame(maxWidth: 372)
                .frame(maxWidth: .infinity)
                .padding(.horizontal, -4)
                .padding(.top, Space.x4)
                words.padding(.top, Space.x5)
            }
            .padding(.horizontal, Prism.Metrics.margin)
            .padding(.top, Space.x8)
            .padding(.bottom, Space.x5)
        }
        .scrollBounceBehavior(.basedOnSize)
        .accessibilityIdentifier("signing-run")
        .background(PrismGround(tone: .work))
        .prismBottomBar(on: Prism.groundFoot) { actions }
        .onReceive(queue.$jobs) { jobs in
            if let job = jobs[taskID] { heldJob = job }
        }
        .onAppear {
            queue.watch(taskID)
            withTransaction(\.disablesAnimations, true) { capture() }
        }
        .onDisappear { queue.unwatch(taskID) }
        .task(id: signedApp?.id) {
            // The ring closes first; then iOS asks, when installing was wanted.
            guard signedApp != nil else { return }
            try? await Task.sleep(for: .milliseconds(900))
            guard !Task.isCancelled, let app = queue.claimInstall(taskID) else { return }
            installTarget = app
        }
        .task(id: result?.logURL ?? job?.logFileURL) {
            guard let url = result?.logURL ?? job?.logFileURL else { return }
            shareableLog = SigningLogStore.shareableCopy(of: url, appName: appName)
        }
        .sheet(isPresented: $choosingCertificate) {
            CertificatePickerSheet(title: "Certificate for \(appName)", selectedID: nil) { id in
                if let first = queue.retry(taskID, with: id).first { toasts.show(first.message, kind: .error) }
            }
            .sheetChrome()
        }
        .sheet(isPresented: $showsLog) {
            SigningLogView(job: job, file: result?.logURL, share: shareableLog).sheetChrome()
        }
        .sheet(item: $installTarget) { InstallSheet(app: $0).sheetChrome() }
        .modifier(ToastHost(center: toasts))
    }

    private func capture() {
        appName = task?.name ?? result?.appName ?? appName
        if let task {
            certificateName = certificates.certificates.first { $0.id == task.certificateID }?.displayName
        }
        switch task?.source {
        case .library(let id)?: icon = library.icons[id]
        case .signed(let id)?: icon = signedApps.icons[id]
        case nil: icon = result?.signedAppID.flatMap { signedApps.icons[$0] }
        }
    }

    private var settledState: SigningArcState {
        if signedApp != nil { return .finished }
        // A run from before the last launch doesn't say where it stopped, so nothing is claimed.
        if failure != nil, let step = result?.stoppedAt { return .stopped(at: step, share: result?.stoppedShare ?? 0) }
        return SigningArcState()
    }

    private var heading: some View {
        let verb = signedApp != nil ? "Signed with" : (failure != nil ? "Couldn\u{2019}t be signed with" : "Signing with")
        return VStack(alignment: .leading, spacing: Space.x1) {
            Text(appName)
                .prismText(.title)
                .foregroundStyle(Prism.ink)
                .lineLimit(2)
                .minimumScaleFactor(0.7)
                .accessibilityAddTraits(.isHeader)
            if let name = certificateName ?? signedApp.map({ Certificate.friendlyName($0.certificateName) }) {
                Text("\(verb) \(name)")
                    .prismText(.detail)
                    .foregroundStyle(Prism.ink2)
                    .contentTransition(.opacity)
            }
        }
    }

    // MARK: Words

    @ViewBuilder
    private var words: some View {
        if let app = signedApp {
            PrismReadout(figure: app.daysLeft().map { "\($0)" } ?? "\u{2013}", title: app.daysLeft() == 1 ? "day" : "days",
                         detail: app.expiresAt.map { "Opens until \($0.longDate)" } ?? "No expiry date", size: 132)
                .transition(.opacity)
        } else if result?.signedAppID != nil, task == nil {
            PrismStatement("Signed", message: "The signed app was deleted from this iPhone since.")
        } else if let failure {
            PrismStatement(failure, message: stopNote)
        } else if let job {
            LiveSigningWords(job: job)
        } else if task?.status == .queued {
            PrismStatement("Waiting its turn", message: "Apps are signed one at a time. You can hide this, it starts by itself.")
        } else if task != nil {
            PrismStatement("Starting")
        } else {
            PrismStatement("This run is over", message: "Look for the app in Library, or sign it again.")
        }
    }

    private var stopNote: String {
        guard let step = job?.step ?? result?.stoppedAt else { return "Nothing was changed. The original IPA is still in your library." }
        return "It stopped at \(step.ordinal) of four steps. The original IPA is still in your library."
    }

    // MARK: Keys

    @ViewBuilder
    private var actions: some View {
        if let app = signedApp {
            KeyPair {
                Button { installTarget = app } label: { Label("Install", systemImage: "arrow.down.to.line") }.buttonStyle(.app(.primary))
            } other: {
                ShareLink(item: signedApps.ipaURL(for: app)) { Label("Share IPA", systemImage: "square.and.arrow.up") }.buttonStyle(.app(.secondary))
            }
            links("Done")
        } else if failure != nil {
            let missing = task.map { queue.needsCertificate($0) } ?? false
            KeyPair {
                if task != nil {
                    Button {
                        if missing { choosingCertificate = true } else { queue.retry(taskID) }
                    } label: {
                        Label(missing ? "Choose Certificate" : "Try Again", systemImage: missing ? "person.text.rectangle" : "arrow.clockwise")
                    }
                    .buttonStyle(.app(.primary))
                }
            } other: {
                if let shareableLog {
                    ShareLink(item: shareableLog) { Label("Share Log", systemImage: "square.and.arrow.up") }.buttonStyle(.app(.secondary))
                }
            }
            links("Done")
        } else {
            links(task == nil ? "Done" : "Hide")
        }
    }

    private func links(_ close: String) -> some View {
        HStack {
            Button(close) { dismiss() }.buttonStyle(.app(.text))
            Spacer(minLength: Space.x4)
            if job != nil || result?.logURL != nil {
                Button("Show Log") { showsLog = true }.buttonStyle(.app(.text))
            }
        }
        .padding(.horizontal, Space.x1)
    }
}

extension SigningStep {
    /// Said inside "It stopped at …".
    var ordinal: String {
        switch self {
        case .unpacking: return "the first"
        case .patching: return "the second"
        case .signing: return "the third"
        case .packaging: return "the last"
        }
    }

    /// The step in plain words.
    var sentence: String {
        switch self {
        case .unpacking: return "Unpacking"
        case .patching: return "Preparing the app"
        case .signing: return "Signing the code"
        case .packaging: return "Packaging"
        }
    }

    var next: String {
        switch self {
        case .unpacking: return "Then patching, signing and packaging."
        case .patching: return "Then signing and packaging."
        case .signing: return "Then packaging. You can hide this, it keeps going."
        case .packaging: return "The last step. You can hide this, it keeps going."
        }
    }
}

// MARK: - State of the arc

extension SigningArcState {
    static let finished = SigningArcState(lights: Array(repeating: .done, count: parts.count), committed: true)

    static func stopped(at step: SigningStep, share: Double) -> SigningArcState {
        var state = SigningArcState()
        for index in parts.indices where index <= step.rawValue {
            // A stop always leaves a visible red mark, even at the very start of a step.
            state.lights[index] = index == step.rawValue ? .failed(max(0.06, share)) : .done
        }
        return state
    }

    /// The lights for a job. Success needs the saved app; a full measure alone never closes the ring,
    /// and the step nobody measures travels instead of filling.
    init(step: SigningStep?, progress: Double, isEstimated: Bool, failed: Bool, isCommitted: Bool) {
        if isCommitted {
            self = .finished
            return
        }
        let step = step ?? .unpacking, share = Self.share(of: progress, in: step)
        if failed {
            self = .stopped(at: step, share: share)
            return
        }
        var state = SigningArcState()
        for index in Self.parts.indices where index <= step.rawValue {
            state.lights[index] = index < step.rawValue ? .done : (isEstimated ? .travelling : .measured(share))
        }
        self = state
    }

    /// How much of one step is done when the whole run is at `progress`.
    static func share(of progress: Double, in step: SigningStep?) -> Double {
        let part = parts[(step ?? .unpacking).rawValue]
        return min(1, max(0, (progress - part.lowerBound) / (part.upperBound - part.lowerBound)))
    }

    @MainActor
    init(job: SigningJob) {
        self.init(step: job.step, progress: job.progress, isEstimated: job.isProgressEstimated,
                  failed: job.result == .failure, isCommitted: job.result == .success && job.signedApp != nil)
    }
}

// MARK: - Instrument

private struct LiveSigningInstrument: View {
    @ObservedObject var job: SigningJob
    let icon: UIImage?
    let name: String

    var body: some View {
        SigningInstrument(state: SigningArcState(job: job), share: job.result == .success ? 1 : job.progress, icon: icon, name: name)
    }
}

/// The dial, the channel around it and the app's icon at the centre.
struct SigningInstrument: View {
    let state: SigningArcState
    let share: Double
    let icon: UIImage?
    let name: String

    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.tabVisible) private var tabVisible
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @ObservedObject private var power = PowerMonitor.shared
    @State private var visible = true
    /// What the arc shows. It starts dark and follows, so a run that was over before its screen was up
    /// still lights step by step.
    @State private var lit = SigningArcState()
    @State private var delays = SigningArcState.together
    @State private var began = false

    private var failed: Bool {
        state.lights.contains { if case .failed = $0 { return true } else { return false } }
    }

    var body: some View {
        GeometryReader { proxy in
            let side = proxy.size.width, unit = side / PrismSigningArc.side
            ZStack {
                PrismSigningArc(state: lit, delays: delays, animates: visible && tabVisible && scenePhase == .active && !power.lowPower)
                SigningDial(share: share, accent: failed ? PrismOptics.expired : PrismOptics.valid) {
                    AppIconView(image: icon, name: name, size: 106 * unit)
                        .saturation(failed ? 0.35 : 1)
                        .animation(PrismMotion.animation(.failure, reduceMotion: reduceMotion), value: failed)
                }
                .frame(width: 302 * unit, height: 302 * unit)
            }
            .frame(width: side, height: side)
        }
        .aspectRatio(1, contentMode: .fit)
        .onScrollVisibilityChange(threshold: 0.05) { visible = $0 }
        .onChange(of: state) { _, next in follow(next) }
        // After the first frame, so there is something for the lights to grow from.
        .task { if !began { follow(state) } }
        .accessibilityHidden(true)
    }
}

private extension SigningInstrument {
    func follow(_ next: SigningArcState) {
        began = true
        delays = SigningArcState.delays(from: lit, to: next)
        lit = next
    }
}

/// "3 of 4 / Signing the code / Then packaging."
private struct LiveSigningWords: View {
    @ObservedObject var job: SigningJob

    var body: some View {
        if let step = job.step {
            // Only the step nobody can measure needs to say that it is still alive.
            TimelineView(.periodic(from: .now, by: job.isProgressEstimated ? 1 : 3600)) { _ in
                PrismReadout(figure: "\(step.rawValue + 1)", eyebrow: "of \(SigningStep.allCases.count)",
                             title: title(step), detail: quiet ? "The signer is still working. Large apps take a while here." : step.next, size: 132)
            }
            .accessibilityElement(children: .ignore)
            .accessibilityLabel("Step \(step.rawValue + 1) of \(SigningStep.allCases.count), \(title(step))")
            .accessibilityAddTraits(.updatesFrequently)
        } else {
            PrismStatement("Starting")
        }
    }

    /// Nothing heard from the signer for a while.
    private var quiet: Bool {
        guard job.isProgressEstimated, let last = job.lastSignerActivity else { return false }
        return ProcessInfo.processInfo.systemUptime - last >= 6
    }

    private func title(_ step: SigningStep) -> String {
        guard !job.isProgressEstimated else { return step.sentence }
        let share = SigningArcState.share(of: job.progress, in: step)
        return "\(step.sentence), \(share.formatted(.percent.precision(.fractionLength(0))))"
    }
}

// MARK: - Log

/// What the signer said, line by line. Live while it runs, from the saved file afterwards.
struct SigningLogView: View {
    let job: SigningJob?
    let file: URL?
    let share: URL?
    @Environment(\.dismiss) private var dismiss
    @State private var saved: [LogLine] = []

    var body: some View {
        NavigationStack {
            Group {
                if let job { LiveLog(job: job) } else { LogLines(lines: saved) }
            }
            .navigationTitle("Signing log")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                if let share {
                    ToolbarItem(placement: .primaryAction) {
                        ShareLink(item: share) { Image(systemName: "square.and.arrow.up") }.accessibilityLabel("Share log")
                    }
                }
            }
            .prismBottomBar { Button("Done") { dismiss() }.buttonStyle(.app(.secondary)) }
        }
        .prismBars()
        .prismSheetSurface()
        .task {
            guard job == nil, let file, let text = try? String(contentsOf: file, encoding: .utf8) else { return }
            saved = text.split(separator: "\n").map { LogLine(text: String($0), isError: $0.hasPrefix("[error]")) }
        }
    }

    private struct LiveLog: View {
        @ObservedObject var job: SigningJob
        var body: some View { LogLines(lines: job.log) }
    }
}

struct LogLines: View {
    let lines: [LogLine]

    var body: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 7) {
                if lines.isEmpty { Text("Nothing written yet.").prismText(.detail).foregroundStyle(Prism.ink2) }
                ForEach(lines) { line in
                    Text(line.text)
                        .font(.footnote.monospaced())
                        .foregroundStyle(line.isError ? Prism.bad : Prism.ink)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
            }
            .textSelection(.enabled)
            .padding(.horizontal, Space.x6)
            .padding(.vertical, Space.x4)
        }
        .defaultScrollAnchor(.bottom, for: .sizeChanges)
    }
}

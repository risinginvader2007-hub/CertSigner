import SwiftUI

/// One signing attempt, live: the app under the crystal, the run as marks around it, what is happening
/// in words, and the signer's own lines. Signing runs in the queue, so closing this hides it and stops
/// nothing.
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
    /// the instrument finish on the result instead of disappearing.
    @State private var heldJob: SigningJob?
    /// The end is on screen in words and keys. The instrument shows it first.
    @State private var saysEnd = false
    /// iOS asks by itself when the ring has closed, so there is no Install key to press.
    @State private var installFollows = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.dynamicTypeSize) private var typeSize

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

    /// What the words and the keys say: the end only after the instrument has shown it.
    private enum Stage { case live, signed, failed }
    private var stage: Stage { signedApp != nil ? (saysEnd ? .signed : .live) : failure != nil ? (saysEnd ? .failed : .live) : .live }
    private var isOver: Bool { signedApp != nil || failure != nil }

    var body: some View {
        GeometryReader { proxy in
            ScrollView {
                VStack(spacing: 0) {
                    heading
                    Group {
                        let size = max(1, min(typeSize.isAccessibilitySize ? 236 : 316, proxy.size.width - 72))
                        if let job {
                            LiveSigningInstrument(job: job, icon: icon, name: appName, size: size)
                        } else {
                            SigningInstrument(state: settledState, icon: icon, name: appName, size: size)
                        }
                    }
                    .modifier(InstrumentEntrance())
                    // By the sheet's height, not by what the keys leave: the instrument stays where it is when they change.
                    .padding(.top, proxy.size.height + proxy.safeAreaInsets.bottom < 800 ? Space.x6 : 48)
                    words
                        .multilineTextAlignment(.center)
                        .frame(maxWidth: typeSize.isAccessibilitySize ? .infinity : 264)
                        .padding(.top, 34)
                }
                .frame(maxWidth: .infinity)
                .padding(.horizontal, Prism.Metrics.text)
                .padding(.top, 28)
                .padding(.bottom, Space.x5)
            }
            .scrollBounceBehavior(.basedOnSize)
        }
        .accessibilityIdentifier("signing-run")
        .background(PrismGround())
        .prismBottomBar { actions }
        .onReceive(queue.$jobs) { jobs in
            if let job = jobs[taskID] { heldJob = job }
        }
        .onAppear {
            queue.watch(taskID)
            withTransaction(\.disablesAnimations, true) { capture() }
        }
        .onDisappear { queue.unwatch(taskID) }
        .task(id: isOver) {
            guard isOver else { return saysEnd = false }
            installFollows = signedApp != nil && queue.installFollows(taskID)
            // Opened on a run that was over already: it says so at once.
            if job?.result != nil || saysEnd == false && heldJob != nil {
                try? await Task.sleep(for: .milliseconds(reduceMotion ? 200 : signedApp != nil ? 640 : 160))
                guard !Task.isCancelled else { return }
            }
            withAnimation(.easeOut(duration: 0.28)) { saysEnd = true }
            // The ring has closed and the words are there; then iOS asks, when installing was wanted.
            guard installFollows else { return }
            try? await Task.sleep(for: .milliseconds(900))
            guard !Task.isCancelled else { return }
            if let app = queue.claimInstall(taskID) { installTarget = app } else { installFollows = false }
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
            SigningLogView(name: appName, icon: icon, job: job, file: result?.logURL, share: shareableLog)
                .presentationDetents([.fraction(0.62), .large])
                .sheetChrome()
        }
        .sheet(item: $installTarget, onDismiss: { installFollows = false }) { InstallSheet(app: $0).sheetChrome() }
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

    private var settledState: InstrumentState {
        if signedApp != nil { return .finished }
        // A run from before the last launch doesn't say where it stopped, so nothing is claimed.
        if failure != nil, let step = result?.stoppedAt { return .stopped(at: step, share: result?.stoppedShare ?? 0) }
        return InstrumentState()
    }

    private var heading: some View {
        let verb = signedApp != nil ? "Signed with" : (failure != nil ? "Couldn\u{2019}t be signed with" : "Signing with")
        return VStack(spacing: 5) {
            Text(appName)
                .prismText(.name)
                .foregroundStyle(Prism.ink)
                .lineLimit(2)
                .minimumScaleFactor(0.7)
                .accessibilityAddTraits(.isHeader)
            Text("\(verb) \(certificateName ?? signedApp.map { Certificate.friendlyName($0.certificateName) } ?? "a removed certificate")")
                .prismText(.detail)
                .foregroundStyle(Prism.ink2)
                .id(verb)
                .transition(.handover)
        }
        .multilineTextAlignment(.center)
        .fixedSize(horizontal: false, vertical: true)
        .animation(.easeOut(duration: 0.28), value: verb)
    }

    // MARK: Words

    @ViewBuilder
    private var words: some View {
        ZStack(alignment: .top) {
            if stage == .signed, let app = signedApp {
                SignedWords(app: app, installFollows: installFollows).transition(.handover)
            } else if result?.signedAppID != nil, task == nil, signedApp == nil {
                SigningWords(headline: "Signed", context: "The signed app was deleted from this iPhone since.")
            } else if stage == .failed, let failure {
                SigningWords(eyebrow: stopLine, headline: failure, context: stopNote).transition(.handover)
            } else if let job {
                LiveSigningWords(job: job).transition(.handover)
            } else if task?.status == .queued {
                SigningWords(eyebrow: "Queued", headline: "Waiting its turn", context: "Apps are signed one at a time. You can hide this; it starts by itself.")
            } else if task != nil {
                SigningWords(headline: "Starting")
            } else if !isOver {
                SigningWords(headline: "This run is over", context: "Look for the app in Library, or sign it again.")
            }
        }
    }

    private var stoppedStep: SigningStep? { job?.step ?? result?.stoppedAt }

    private var stopLine: String {
        guard let step = stoppedStep else { return "Not started" }
        return "Stopped at step \(step.rawValue + 1) of \(SigningStep.allCases.count) \u{00B7} \(step.sentence)"
    }

    /// Says where the original is only while it is there.
    private var stopNote: String {
        let kept = switch task?.source {
        case .library(let id)?: library.apps.contains { $0.id == id } ? "The original IPA is still in your library. " : ""
        case .signed(let id)?: signedApps.apps.contains { $0.id == id } ? "The app you had is unchanged. " : ""
        case nil: ""
        }
        return "Nothing was installed. \(kept)\(job != nil || result?.logURL != nil ? "Show Log has the signer\u{2019}s own message." : "")".trimmingCharacters(in: .whitespaces)
    }

    // MARK: Keys

    @ViewBuilder
    private var actions: some View {
        Group {
            if stage == .signed, let app = signedApp {
                KeyPair(weights: (1.25, 1)) {
                    if !installFollows {
                        Button { installTarget = app } label: { Label("Install", systemImage: "arrow.down.to.line") }.buttonStyle(.app(.primary))
                    }
                } other: {
                    ShareLink(item: signedApps.ipaURL(for: app)) { Label("Share IPA", systemImage: "square.and.arrow.up") }.buttonStyle(.app(.secondary))
                }
                links("Done")
            } else if stage == .failed {
                let missing = task.map { queue.needsCertificate($0) } ?? false
                KeyPair(weights: (1.25, 1)) {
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
                if let job { SignerTape(job: job) }
                links(task == nil && !isOver ? "Done" : "Hide")
            }
        }
        .transition(.handover)
    }

    private func links(_ close: String) -> some View {
        HStack {
            Button(close) { dismiss() }.buttonStyle(.app(.text))
                .accessibilityHint(close == "Hide" ? "Signing keeps going" : "")
            Spacer(minLength: Space.x4)
            if job != nil || result?.logURL != nil {
                Button("Show Log") { showsLog = true }.buttonStyle(.app(.text))
            }
        }
        .onGround()
    }
}

private extension AnyTransition {
    /// What was said goes before the next is there: two lines of words never lie over each other.
    static let handover = asymmetric(insertion: .opacity.animation(.easeOut(duration: 0.24).delay(0.13)), removal: .opacity.animation(.easeOut(duration: 0.12)))
}

/// The instrument comes up out of the page as the sheet opens.
private struct InstrumentEntrance: ViewModifier {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var isHere = false

    func body(content: Content) -> some View {
        content
            .scaleEffect(isHere || reduceMotion ? 1 : 0.86)
            .opacity(isHere ? 1 : 0)
            .onAppear { withAnimation(PrismMotion.animation(.instrument, reduceMotion: reduceMotion)) { isHere = true } }
    }
}

extension SigningStep {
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
        case .unpacking: return "Then preparing, signing and packaging. You can hide this; it keeps going."
        case .patching: return "Then signing and packaging. You can hide this; it keeps going."
        case .signing: return "Then packaging. You can hide this; it keeps going."
        case .packaging: return "The last step."
        }
    }
}

// MARK: - The instrument, live

extension InstrumentState {
    @MainActor
    init(job: SigningJob) {
        self.init(step: job.step, progress: job.progress, activity: job.log.count, isQuiet: job.isQuiet,
                  failed: job.result == .failure, isCommitted: job.result == .success && job.signedApp != nil)
    }
}

extension SigningJob {
    /// Nothing heard from the signer for a while.
    var isQuiet: Bool {
        guard isRunning, step == .signing, let last = lastSignerActivity else { return false }
        return ProcessInfo.processInfo.systemUptime - last >= 6
    }
}

struct LiveSigningInstrument: View {
    @ObservedObject var job: SigningJob
    let icon: UIImage?
    let name: String
    let size: CGFloat

    var body: some View {
        // Only the step nobody can measure has to be looked at again without news.
        TimelineView(.periodic(from: .now, by: job.step == .signing && job.isRunning ? 1 : 3600)) { _ in
            SigningInstrument(state: InstrumentState(job: job), icon: icon, name: name, size: size)
        }
    }
}

// MARK: - Words

/// What is going on: a quiet line, the headline, and what comes next.
private struct SigningWords: View {
    var eyebrow: String?
    let headline: String
    var context: String?

    var body: some View {
        VStack(spacing: 7) {
            if let eyebrow { Text(eyebrow).prismText(.caption).monospacedDigit().foregroundStyle(Prism.ink2) }
            Text(headline)
                .prismText(.say)
                .monospacedDigit()
                .foregroundStyle(Prism.ink)
                .numericTransition()
            if let context { Text(context).prismText(.detail).foregroundStyle(Prism.ink2) }
        }
        .fixedSize(horizontal: false, vertical: true)
        .accessibilityElement(children: .combine)
    }
}

/// How long the app will open, in days that are counted up to.
private struct SignedWords: View {
    let app: SignedApp
    let installFollows: Bool
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var shown = 0

    var body: some View {
        if let days = app.daysLeft(), let end = app.expiresAt {
            VStack(spacing: Space.x3) {
                HStack(alignment: .bottom, spacing: 10) {
                    LineFigure(shown, unit: shown == 1 ? "day" : "days", height: 44)
                    Text(days == 1 ? "day" : "days").prismText(.row).foregroundStyle(Prism.ink2).accessibilityHidden(true)
                }
                Text(installFollows ? "Signed. iOS will ask to install it." : "Opens until \(end.longDate)")
                    .prismText(.detail).foregroundStyle(Prism.ink2).contentTransition(.opacity)
            }
            .fixedSize(horizontal: false, vertical: true)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel("Signed. Opens until \(end.longDate)")
            .onAppear { shown = max(0, days) }
        } else {
            SigningWords(headline: "Signed", context: "The profile\u{2019}s end date can\u{2019}t be read.")
        }
    }
}

/// "Step 3 of 4 / Signing the code / Then packaging."
private struct LiveSigningWords: View {
    @ObservedObject var job: SigningJob

    var body: some View {
        if let step = job.step {
            let place = "Step \(step.rawValue + 1) of \(SigningStep.allCases.count)"
            TimelineView(.periodic(from: .now, by: step == .signing && job.isRunning ? 1 : 3600)) { _ in
                SigningWords(eyebrow: place, headline: title(step),
                             context: job.isQuiet ? "The signer is still working. Large apps take a while here." : step.next)
            }
            .accessibilityElement(children: .ignore)
            .accessibilityLabel("\(place), \(title(step))")
            .accessibilityAddTraits(.updatesFrequently)
            // Spoken once for each step, never once for each percent.
            .onChange(of: step) { _, next in
                AccessibilityNotification.Announcement("Step \(next.rawValue + 1) of \(SigningStep.allCases.count), \(next.sentence)").post()
            }
        } else {
            SigningWords(headline: "Starting")
        }
    }

    private func title(_ step: SigningStep) -> String {
        // No figure before there is one.
        guard step.isMeasured, step.share(of: job.progress) >= 0.005 else { return step.sentence }
        return "\(step.sentence), \(step.share(of: job.progress).formatted(.percent.precision(.fractionLength(0))))"
    }
}

// MARK: - The signer's own lines

/// One line of the log as the strip shows it: what is done, and to what. Lines that say neither are left
/// to the log itself.
struct TapeLine: Equatable {
    let verb: String
    let object: String

    init?(_ line: LogLine) {
        let text = line.text.replacingOccurrences(of: ">>> ", with: "").replacingOccurrences(of: "\t", with: "")
        func after(_ start: String) -> String? {
            guard text.hasPrefix(start) else { return nil }
            let rest = text.dropFirst(start.count).trimmingCharacters(in: CharacterSet(charactersIn: " \u{2026}"))
            return rest.isEmpty ? nil : rest
        }
        if line.isError { (verb, object) = ("error", text) }
        else if let file = after("Unpacking ") { (verb, object) = ("unpack", file) }
        else if let app = after("Found ") { (verb, object) = ("found", app) }
        else if let name = after("Profile: ") { (verb, object) = ("profile", name.components(separatedBy: ", expires").first ?? name) }
        else if let file = after("SignFile: ") { (verb, object) = ("sign", file) }
        else if let folder = after("SignFolder: ") { (verb, object) = ("sign", folder.components(separatedBy: ", (").first ?? folder) }
        else if let what = after("Compressing ") { (verb, object) = ("pack", what) }
        else if let file = after("Wrote ") { (verb, object) = ("pack", file) }
        else { return nil }
    }
}

/// The last three things the signer reported, newest at the bottom. Never a guess about what comes next.
private struct SignerTape: View {
    @ObservedObject var job: SigningJob
    @Environment(\.prismAccent) private var accent
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.dynamicTypeSize) private var typeSize

    private struct Entry: Identifiable { let id: UUID; let line: TapeLine }

    private var entries: [Entry] {
        var found: [Entry] = []
        for line in job.log.reversed() {
            if let tape = TapeLine(line) { found.append(Entry(id: line.id, line: tape)) }
            if found.count == 3 { break }
        }
        return found.reversed()
    }

    var body: some View {
        let entries = entries
        if !entries.isEmpty, !typeSize.isAccessibilitySize {
            VStack(alignment: .leading, spacing: 0) {
                ForEach(entries) { entry in
                    let isLast = entry.id == entries.last?.id
                    HStack(spacing: 10) {
                        Circle().fill(accent.fill).frame(width: 6, height: 6).opacity(isLast ? 1 : 0)
                        Text(entry.line.verb).frame(width: 54, alignment: .leading)
                        Text(entry.line.object).truncationMode(.middle).frame(maxWidth: .infinity, alignment: .leading)
                    }
                    .font(.system(size: 12.5, weight: .medium, design: .monospaced))
                    .foregroundStyle(isLast ? Prism.ink : Prism.ink3)
                    .lineLimit(1)
                    .frame(height: 22)
                    .transition(reduceMotion ? .opacity : .asymmetric(insertion: .offset(y: 22).combined(with: .opacity), removal: .offset(y: -22).combined(with: .opacity)))
                }
            }
            .padding(.horizontal, Space.x4)
            .padding(.bottom, 11)
            .frame(height: 90, alignment: .bottom)
            .frame(maxWidth: .infinity, alignment: .leading)
            .clipShape(RoundedRectangle(cornerRadius: Prism.Radius.well, style: .continuous))
            .prismRecess()
            .animation(.easeOut(duration: 0.18), value: entries.last?.id)
            .transition(.opacity)
            .accessibilityHidden(true)
        }
    }
}

// MARK: - Log

/// What the signer said, line by line. Live while it runs, from the saved file afterwards.
struct SigningLogView: View {
    var name: String?
    var icon: UIImage?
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
            .background(PrismGround())
            .navigationTitle("Signing Log")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Close", systemImage: "xmark") { dismiss() } }
                if let share {
                    ToolbarItem(placement: .primaryAction) {
                        ShareLink(item: share) { Image(systemName: "square.and.arrow.up") }.accessibilityLabel("Share log")
                    }
                }
            }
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
            LazyVStack(alignment: .leading, spacing: 6) {
                if lines.isEmpty { Text("Nothing written yet.").prismText(.detail).foregroundStyle(Prism.ink2) }
                ForEach(lines) { line in
                    Text(line.text)
                        .prismText(.identifier)
                        .foregroundStyle(line.isError ? Prism.signal : Prism.ink2)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
            }
            .textSelection(.enabled)
            .padding(.horizontal, 14)
            .padding(.vertical, Space.x3)
            .prismRecess()
            .padding(.horizontal, Prism.Metrics.margin)
            .padding(.vertical, Space.x4)
        }
        .defaultScrollAnchor(.bottom, for: .sizeChanges)
    }
}

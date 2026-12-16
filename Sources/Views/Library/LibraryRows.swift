import SwiftUI

// What a line in Library can be: a job that is running, waiting or stopped, and a signed app.

// MARK: - Timeline

/// Where a row stands on the timeline, and what is cut into the channel beside it.
struct TimelineMark: Equatable {
    /// The day an app stops opening. Only the first app of a day carries it.
    var day: Date?
    var isToday = false
    var isFirst = false
    var isLast = false
    /// The stretch between today and the last day that needs attention is amber.
    var amber = Amber.none
    var tone: PrismTone = .neutral

    enum Amber: Equatable { case none, through, untilNotch }
}

/// One row's stretch of the recessed channel, with its notch and its date.
struct TimelineRail: View {
    let mark: TimelineMark
    @Environment(\.colorScheme) private var scheme

    /// The notch sits level with the app's name.
    static let notch: CGFloat = 22
    /// Rows start here, counted from the screen's edge.
    static let inset: CGFloat = 80
    private static let x: CGFloat = 57

    private var dark: Bool { scheme == .dark }

    var body: some View {
        ZStack(alignment: .topLeading) {
            channel
            if mark.isToday { tick(width: 7, height: 3.5, opacity: 1).offset(x: Self.x, y: 10 - 1.75) }
            if let day = mark.day {
                tick(width: 4, height: 1.5, opacity: 0.6).offset(x: Self.x + 1.5, y: Self.notch - 0.75)
                date(day)
            }
        }
        .frame(width: Self.inset, alignment: .topLeading)
        .frame(maxHeight: .infinity, alignment: .topLeading)
        .accessibilityHidden(true)
    }

    /// The cut of the channel: dark where the light can't reach, a bright far edge.
    static func recess(dark: Bool, from start: UnitPoint, to end: UnitPoint) -> LinearGradient {
        LinearGradient(stops: dark
            ? [.init(color: .black.opacity(0.62), location: 0), .init(color: .black.opacity(0.34), location: 0.45),
               .init(color: .black.opacity(0.28), location: 0.86), .init(color: .white.opacity(0.10), location: 1)]
            : [.init(color: Prism.rgb(0x362E26).opacity(0.30), location: 0), .init(color: Prism.rgb(0x362E26).opacity(0.11), location: 0.42),
               .init(color: Prism.rgb(0x362E26).opacity(0.08), location: 0.84), .init(color: .white.opacity(0.9), location: 1)],
            startPoint: start, endPoint: end)
    }

    private var channel: some View {
        let top: CGFloat = mark.isFirst ? 3.5 : 0, bottom: CGFloat = mark.isLast ? 3.5 : 0
        return UnevenRoundedRectangle(topLeadingRadius: top, bottomLeadingRadius: bottom, bottomTrailingRadius: bottom, topTrailingRadius: top)
            .fill(Self.recess(dark: dark, from: .leading, to: .trailing))
            .frame(width: 7)
            .overlay(alignment: .top) { amber }
            .offset(x: Self.x)
            .padding(.top, mark.isFirst ? 2 : 0)
            .padding(.bottom, mark.isLast ? 8 : 0)
    }

    @ViewBuilder
    private var amber: some View {
        switch mark.amber {
        case .none: EmptyView()
        case .through: Prism.warn.frame(width: 3)
        case .untilNotch: Prism.warn.frame(width: 3, height: Self.notch)
        }
    }

    private func tick(width: CGFloat, height: CGFloat, opacity: Double) -> some View {
        Capsule().fill(Prism.ink.opacity(opacity)).frame(width: width, height: height)
    }

    private func date(_ day: Date) -> some View {
        VStack(alignment: .leading, spacing: -3) {
            Text(day.formatted(.dateTime.day())).prismFigure(30)
            Text(day.formatted(.dateTime.month(.abbreviated))).font(.system(size: 13, weight: .medium)).foregroundStyle(Prism.ink2)
        }
        .foregroundStyle(mark.tone == .warn || mark.tone == .bad ? mark.tone.color : Prism.ink)
        .lineLimit(1)
        .fixedSize()
        .frame(width: 34, alignment: .leading)
        .padding(.leading, Prism.Metrics.margin)
        .padding(.top, 2)
    }
}

/// One app's life on the same channel, lying down: signed at one end, the day it stops opening at the
/// other, and today's mark between them. What is left is amber when it needs attention.
struct LifeChannel: View {
    let signed: Date
    let stops: Date
    var urgent = false
    var now = Date()
    @Environment(\.colorScheme) private var scheme

    /// How much of the life has passed, 0 … 1.
    static func passed(signed: Date, stops: Date, now: Date) -> Double {
        let span = stops.timeIntervalSince(signed)
        guard span > 0 else { return 1 }
        return min(1, max(0, now.timeIntervalSince(signed) / span))
    }

    var body: some View {
        let passed = Self.passed(signed: signed, stops: stops, now: now)
        VStack(spacing: Space.x2) {
            GeometryReader { proxy in
                let width = proxy.size.width, today = 3.5 + (width - 7) * passed
                ZStack(alignment: .topLeading) {
                    Capsule().fill(TimelineRail.recess(dark: scheme == .dark, from: .top, to: .bottom))
                    if urgent, passed < 1 {
                        Prism.warn.frame(width: max(0, width - today), height: 3).offset(x: today)
                    }
                }
                .clipShape(Capsule())
                Capsule().fill(Prism.ink).frame(width: 3.5, height: 15).offset(x: today - 1.75, y: -4)
            }
            .frame(height: 7)
            HStack {
                Text("Signed \(signed.shortDate)")
                Spacer(minLength: Space.x3)
                Text(stops.shortDate)
            }
            .prismText(.detail)
            .monospacedDigit()
            .foregroundStyle(Prism.ink2)
        }
        // The days left and both dates are read out beside it.
        .accessibilityHidden(true)
    }
}

// MARK: - A signing job

struct SigningTaskRow: View {
    let task: SigningTask
    let job: SigningJob?
    let icon: UIImage?
    let onLog: () -> Void

    var body: some View {
        if let job {
            LiveSigningRow(task: task, job: job, icon: icon, onLog: onLog)
        } else {
            SigningRowContent(task: task, icon: icon, step: nil, progress: nil, onLog: onLog)
        }
    }
}

/// A run that is waiting, working or stopped, in Library and on Home. A tap shows it.
struct SigningTaskButton: View {
    let task: SigningTask
    @EnvironmentObject private var queue: SigningQueue
    @EnvironmentObject private var library: LibraryStore
    @EnvironmentObject private var signedApps: SignedAppsStore
    @EnvironmentObject private var router: TabRouter

    private var icon: UIImage? {
        switch task.source {
        case .library(let id): return library.icons[id]
        case .signed(let id): return signedApps.icons[id]
        }
    }

    var body: some View {
        Button { router.signing = SigningRun(id: task.id) } label: {
            SigningTaskRow(task: task, job: queue.jobs[task.id], icon: icon) { router.signing = SigningRun(id: task.id) }
        }
        .buttonStyle(RowPressStyle())
        .accessibilityHint("Shows this run")
    }
}

private struct LiveSigningRow: View {
    let task: SigningTask
    @ObservedObject var job: SigningJob
    let icon: UIImage?
    let onLog: () -> Void

    var body: some View {
        SigningRowContent(task: task, icon: icon, step: job.step, progress: job.isProgressEstimated ? nil : job.progress, onLog: onLog)
    }
}

private struct SigningRowContent: View {
    let task: SigningTask
    let icon: UIImage?
    let step: SigningStep?
    /// `nil` while nothing is being measured.
    let progress: Double?
    let onLog: () -> Void

    @EnvironmentObject private var queue: SigningQueue
    @EnvironmentObject private var toasts: ToastCenter
    @Environment(\.dynamicTypeSize) private var typeSize
    @State private var choosingCertificate = false

    private var failed: Bool { task.status == .failed }

    private var status: String {
        switch task.status {
        case .failed: return task.errorMessage ?? "Signing stopped"
        case .queued:
            guard let ahead = queue.tasks.first(where: { $0.status == .running }) else { return "Waiting" }
            return "Waiting for \(ahead.name)"
        case .running: return step?.line ?? "Starting"
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            AppRow(task.name, detail: Text(status).foregroundStyle(failed ? Prism.bad : Prism.ink2)) { side in
                AppIconView(image: icon, name: task.name, size: side)
            } trailing: {
                if failed {
                    // A job whose certificate is gone never retries with another one on its own:
                    // the user picks it and the checks run again.
                    let missing = queue.needsCertificate(task)
                    Button(missing ? "Choose" : "Retry") {
                        if missing { choosingCertificate = true } else { queue.retry(task.id) }
                    }
                    .buttonStyle(.app(.secondary, size: .compact))
                    .accessibilityLabel(missing ? "Choose a certificate for \(task.name)" : "Retry \(task.name)")
                } else if task.status == .running, let progress {
                    Text(progress.formatted(.percent.precision(.fractionLength(0))))
                        .prismFigure(30)
                        .foregroundStyle(Prism.ink)
                        .numericTransition()
                }
            }
            if failed {
                HStack(spacing: Space.x5) {
                    Button("Show Log", action: onLog).buttonStyle(.app(.text))
                    Button("Remove") { withAnimation(PrismMotion.animation(.listEdit)) { queue.remove(task.id) } }
                        .buttonStyle(.app(.destructiveText))
                }
                // Under the words, not under the icon.
                .padding(.leading, typeSize.isAccessibilitySize ? 0 : AppRow<EmptyView>.side(.regular) + 13)
            }
            if task.status == .running {
                if let progress { ProgressBar(progress: progress) } else { PrismWaitingBar() }
            }
        }
        .padding(.bottom, task.status == .running ? Space.x3 : 0)
        .accessibilityElement(children: .contain)
        .accessibilityLabel("\(task.name), \(status)")
        .sheet(isPresented: $choosingCertificate) {
            CertificatePickerSheet(title: "Certificate for \(task.name)", selectedID: nil) { id in
                if let first = queue.retry(task.id, with: id).first { toasts.show(first.message, kind: .error) }
            }
            .sheetChrome()
        }
    }
}

extension SigningStep {
    /// "Packaging, last of 4 steps"
    var line: String {
        rawValue == SigningStep.allCases.count - 1
            ? "\(title), last of \(SigningStep.allCases.count) steps"
            : "\(title), step \(rawValue + 1) of \(SigningStep.allCases.count)"
    }
}

// MARK: - A signed app

/// One signed app. The first one to stop opening is larger and carries its two keys; in a long
/// library every row gets smaller. Install, Re-sign and Share stay a swipe or a long press away.
struct SignedAppListRow: View {
    enum Style { case lead, regular, dense }
    enum Value { case none, daysLeft, dateSigned }

    let app: SignedApp
    let icon: UIImage?
    let fileURL: URL
    var style: Style = .regular
    var value: Value = .none
    let onOpen: () -> Void
    let onInstall: () -> Void
    let onResign: () -> Void
    /// The icon opens into the app's page.
    var zoom: Namespace.ID?
    /// The only app there is: its days are the page.
    var isAlone = false

    @Environment(\.dynamicTypeSize) private var typeSize

    private var expired: Bool { app.isExpired() }

    private var detail: Text {
        let life = Text(app.lifeLine())
        if isAlone { return Text("\(app.version), \(app.size.byteString)") }
        if expired { return life }
        if app.needsAttention() {
            let line = style == .lead ? "Stops opening \(app.daysLeft() == 0 ? "today" : "in \(app.lifeLine().replacingOccurrences(of: " left", with: ""))")" : app.lifeLine()
            return Text(line).foregroundStyle(Prism.warn).fontWeight(.medium)
        }
        if style == .lead || typeSize.isAccessibilitySize { return life }
        return Text(style == .dense ? app.version : "\(app.version), \(app.size.byteString)")
    }

    private var size: AppRow<AnyView>.Size {
        switch style {
        case .lead: return .lead
        case .regular: return .regular
        case .dense: return .dense
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: Space.x3) {
                Button(action: onOpen) {
                    AppRow(app.name, detail: detail, size: size, faded: expired) { side in
                        let art = AppIconView(image: icon, name: app.name, size: side)
                        if let zoom {
                            art.prismZoomSource(.appIcon(app.id), side: side, namespace: zoom, enabled: true)
                        } else {
                            art
                        }
                    } trailing: {
                        AnyView(trailingValue)
                    }
                }
                .buttonStyle(RowPressStyle())
                .accessibilityHint("Opens the app\u{2019}s page")
                .accessibilityAction(named: "Install", onInstall)
                .accessibilityAction(named: "Re-sign", onResign)
                if expired && style != .lead {
                    Button("Re-sign", action: onResign)
                        .buttonStyle(.app(.secondary, size: .compact))
                        .accessibilityLabel("Re-sign \(app.name)")
                }
            }
            if isAlone, let days = app.daysLeft(), let end = app.expiresAt {
                Button(action: onOpen) {
                    PrismReadout(figure: "\(days)", title: days == 1 ? "day left" : "days left",
                                 detail: app.needsAttention() ? "Stops opening \(end.longDate)" : "Opens until \(end.longDate)",
                                 tone: app.needsAttention() ? .warn : .neutral, size: 104)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .contentShape(Rectangle())
                }
                .buttonStyle(RowPressStyle())
                .padding(.top, Space.x4)
                .padding(.bottom, Space.x3)
                .accessibilityHint("Opens the app\u{2019}s page")
            }
            if style == .lead { keys.padding(.bottom, Space.x3) }
        }
        .contextMenu {
            Button(action: onInstall) { Label("Install", systemImage: "arrow.down.to.line") }
            Button(action: onResign) { Label("Re-sign", systemImage: "arrow.clockwise") }
            ShareLink(item: fileURL) { Label("Share IPA", systemImage: "square.and.arrow.up") }
        }
    }

    @ViewBuilder
    private var trailingValue: some View {
        switch value {
        case .none: EmptyView()
        case .dateSigned:
            Text(app.signedAt.recentText()).prismText(.detail).monospacedDigit().foregroundStyle(Prism.ink2)
        case .daysLeft:
            if !expired, let days = app.daysLeft() {
                Text("\(days)")
                    .prismFigure(25)
                    .foregroundStyle(app.needsAttention() ? Prism.warn : Prism.ink)
                    .accessibilityLabel("\(days) days left")
            }
        }
    }

    /// The date decides which key leads.
    @ViewBuilder
    private var keys: some View {
        let urgent = app.needsAttention()
        KeyPair(weights: urgent ? (1.3, 1) : (1, 1)) {
            Button(urgent ? "Re-sign" : "Install", action: urgent ? onResign : onInstall).buttonStyle(.app(.primary, size: .medium))
        } other: {
            Button(urgent ? "Install" : "Re-sign", action: urgent ? onInstall : onResign).buttonStyle(.app(.secondary, size: .medium))
        }
    }
}

// MARK: - Sort and filter

struct LibraryFilterSheet: View {
    @Binding var sort: SignedSort
    @Binding var statusFilter: StatusFilter
    @Binding var certificateFilter: UUID?
    let certificates: [(id: UUID, name: String)]
    let isFiltering: Bool
    let onClear: () -> Void

    @EnvironmentObject private var store: CertificateStore
    @Environment(\.dismiss) private var dismiss
    @Environment(\.prismAccent) private var accent
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: Space.x5) {
                Text("Sort and filter")
                    .prismText(.heading)
                    .foregroundStyle(Prism.ink)
                    .accessibilityAddTraits(.isHeader)
                labelled("Sort by") {
                    SlidingSegmentedControl(selection: $sort, options: [SignedSort.expiry, .name, .date].map { .init(value: $0, title: $0.title) },
                                            accessibilityTitle: "Sort by")
                }
                labelled("Show") {
                    SlidingSegmentedControl(selection: $statusFilter, options: StatusFilter.allCases.map { .init(value: $0, title: $0.title) },
                                            accessibilityTitle: "Show")
                }
                if !certificates.isEmpty {
                    PrismGroup("Certificate") {
                        row(nil, name: "All certificates")
                        ForEach(certificates, id: \.id) { row($0.id, name: $0.name) }
                    }
                }
            }
            .padding(.horizontal, Space.x6)
            .padding(.top, Space.x8)
            .padding(.bottom, Space.x5)
        }
        .scrollBounceBehavior(.basedOnSize)
        .prismBottomBar {
            KeyPair {
                Button("Done") { dismiss() }.buttonStyle(.app(.primary))
            } other: {
                Button("Clear Filters") { onClear() }.buttonStyle(.app(.secondary)).disabled(!isFiltering)
            }
        }
        .prismSheetSurface()
        .presentationDetents([.medium, .large])
    }

    private func labelled<Content: View>(_ title: String, @ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(title).prismText(.group).foregroundStyle(Prism.ink2).accessibilityHidden(true)
            content().padding(.horizontal, -4)
        }
    }

    private func row(_ id: UUID?, name: String) -> some View {
        let selected = certificateFilter == id
        return Button {
            guard !selected else { return }
            Haptics.selection()
            withAnimation(PrismMotion.animation(.selection, reduceMotion: reduceMotion)) { certificateFilter = id }
        } label: {
            if let certificate = store.certificates.first(where: { $0.id == id }) {
                CertificateRow(certificate, detail: certificate.validityLine, tone: certificate.validityTone, chipWidth: 56) { check(selected) }
            } else {
                PrismRow(name) { check(selected) }
            }
        }
        .buttonStyle(RowPressStyle())
        .accessibilityAddTraits(selected ? .isSelected : [])
    }

    private func check(_ selected: Bool) -> some View {
        Image(systemName: "checkmark")
            .font(.body.weight(.semibold))
            .foregroundStyle(accent.text)
            .opacity(selected ? 1 : 0)
            .accessibilityHidden(true)
    }
}

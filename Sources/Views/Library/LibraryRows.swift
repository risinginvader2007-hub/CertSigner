import SwiftUI

/// One app's life as a line: signed at one end, today's light, and what is left until it stops opening.
/// The same drawing as its lane in Library.
struct LifeLine: View {
    let signed: Date
    let stops: Date
    /// What happened at its start: an app is signed, a certificate is issued.
    var start = "Signed"
    var isCertificate = false
    var now = Date()
    @Environment(\.prismAccent) private var accent

    /// How much of the life has passed, 0 … 1.
    static func passed(signed: Date, stops: Date, now: Date) -> Double {
        let span = stops.timeIntervalSince(signed)
        guard span > 0 else { return 1 }
        return min(1, max(0, now.timeIntervalSince(signed) / span))
    }

    /// Where its end and today stand. A life that is over ends before today.
    static func places(signed: Date, stops: Date, now: Date) -> (end: Double, today: Double) {
        guard now > stops else { return (1, passed(signed: signed, stops: stops, now: now)) }
        return (passed(signed: signed, stops: now, now: stops), 1)
    }

    var body: some View {
        let places = Self.places(signed: signed, stops: stops, now: now), over = now > stops
        let soon: Bool = if case .expiringSoon = CertificateStatus.evaluate(expiration: stops, now: now) { true } else { false }
        Canvas { context, size in
            let y: CGFloat = 20, span = size.width - 12, today = 6 + span * places.today, end = 6 + span * places.end
            let lit = GraphicsContext.Shading.color(soon ? Prism.signal : Prism.ink), unlit = GraphicsContext.Shading.color(Prism.unlit)
            context.fill(Path(CGRect(x: 6, y: y - 0.6, width: max(0, min(today, end) - 6), height: 1.25)), with: unlit)
            context.fill(Path(CGRect(x: 6, y: y - 4, width: 1.25, height: 8)), with: unlit)
            if over {
                var cross = Path()
                cross.move(to: CGPoint(x: end - 3.5, y: y - 3.5))
                cross.addLine(to: CGPoint(x: end + 3.5, y: y + 3.5))
                cross.move(to: CGPoint(x: end + 3.5, y: y - 3.5))
                cross.addLine(to: CGPoint(x: end - 3.5, y: y + 3.5))
                context.stroke(cross, with: .color(Prism.ink3), lineWidth: 1.6)
            } else {
                context.fill(Path(CGRect(x: today, y: y - 1.5, width: max(0, end - today), height: 3)), with: lit)
                context.fill(Path(CGRect(x: end - 2, y: y - 6, width: 2, height: 12)), with: lit)
            }
            context.fill(Path(ellipseIn: CGRect(x: today - 5.5, y: y - 5.5, width: 11, height: 11)), with: .color(Prism.tile))
            context.fill(Path(ellipseIn: CGRect(x: today - 3.5, y: y - 3.5, width: 7, height: 7)), with: .color(accent.fill))
            func label(_ text: String, _ size: CGFloat, _ weight: Font.Weight, _ color: Color, at point: CGPoint, anchor: UnitPoint) {
                context.draw(Text(text).font(.system(size: size, weight: weight)).foregroundStyle(color), at: point, anchor: anchor)
            }
            label("Today", 11, .semibold, Prism.ink, at: CGPoint(x: min(size.width - 18, max(18, today)), y: y - 7), anchor: .bottom)
            let day = Date.FormatStyle().month(.abbreviated).day()
            label("\(start) \(signed.formatted(isCertificate ? day.year() : day))", 12, .medium, Prism.ink2, at: CGPoint(x: 6, y: y + 10), anchor: .topLeading)
            if !over {
                label(stops.formatted(isCertificate ? day.year() : day.weekday(.abbreviated)), 12, .medium, Prism.ink2, at: CGPoint(x: size.width - 6, y: y + 10), anchor: .topTrailing)
            }
        }
        .frame(height: 48)
        .accessibilityElement()
        .accessibilityLabel("\(start) \(signed.longDate). \(isCertificate ? (over ? "Expired" : "Expires") : (over ? "Stopped opening" : "Stops opening")) \(stops.longDate)")
    }
}

extension SignedApp {
    /// "6 days left", "Stops opening today", "Stopped opening Dec 2"
    func stopLine(now: Date = Date()) -> String {
        guard let expiresAt else { return "No stop date" }
        if expiresAt <= now { return "Stopped opening \(expiresAt.formatted(.dateTime.month(.abbreviated).day()))" }
        if Calendar.current.isDate(expiresAt, inSameDayAs: now) { return "Stops opening today" }
        return lifeLine(now: now)
    }
}

// MARK: - A signing job

/// A run that is waiting, working or stopped, on Home and in Library: the instrument, small. A tap shows it.
struct SigningTaskRow: View {
    let task: SigningTask
    @EnvironmentObject private var queue: SigningQueue
    @EnvironmentObject private var library: LibraryStore
    @EnvironmentObject private var signedApps: SignedAppsStore
    @EnvironmentObject private var router: TabRouter
    @EnvironmentObject private var toasts: ToastCenter
    @State private var choosingCertificate = false

    private var icon: UIImage? {
        switch task.source {
        case .library(let id): return library.icons[id]
        case .signed(let id): return signedApps.icons[id]
        }
    }

    var body: some View {
        Button { router.signing = SigningRun(id: task.id) } label: {
            if let job = queue.jobs[task.id] {
                LiveSigningRow(task: task, job: job, icon: icon)
            } else {
                SigningRowContent(task: task, icon: icon, step: nil, state: InstrumentState(phase: task.status == .failed ? .stopped : .waiting))
            }
        }
        .buttonStyle(RowPressStyle())
        .accessibilityHint("Shows this run")
        .contextMenu { if task.status != .running { actions } }
        .accessibilityActions { if task.status != .running { actions } }
        .sheet(isPresented: $choosingCertificate) {
            CertificatePickerSheet(reason: "Choose one to sign it again. The default doesn\u{2019}t change.", selectedID: nil) { id in
                if let first = queue.retry(task.id, with: id).first { toasts.show(first.message, kind: .error) }
            }
            .sheetChrome()
        }
    }

    @ViewBuilder
    private var actions: some View {
        if task.status == .failed {
            // A job whose certificate is gone never retries with another one on its own: it is chosen, and
            // the checks run again.
            if queue.needsCertificate(task) {
                Button { choosingCertificate = true } label: { Label("Choose Certificate", systemImage: "person.text.rectangle") }
            } else {
                Button { queue.retry(task.id) } label: { Label("Try Again", systemImage: "arrow.clockwise") }
            }
        }
        Button(role: .destructive) {
            withAnimation(PrismMotion.animation(.listEdit)) { queue.remove(task.id) }
        } label: {
            Label("Remove", systemImage: "trash")
        }
    }
}

/// The same row as a tile of its own.
struct SigningTaskTile: View {
    let task: SigningTask

    var body: some View {
        SigningTaskRow(task: task)
            .padding(.leading, Space.x3)
            .padding(.trailing, Prism.Metrics.inset)
            .clipShape(RoundedRectangle(cornerRadius: Prism.Radius.tile, style: .continuous))
            .prismTile()
    }
}

private struct LiveSigningRow: View {
    let task: SigningTask
    @ObservedObject var job: SigningJob
    let icon: UIImage?

    var body: some View { SigningRowContent(task: task, icon: icon, step: job.step, state: InstrumentState(job: job)) }
}

private struct SigningRowContent: View {
    let task: SigningTask
    let icon: UIImage?
    let step: SigningStep?
    let state: InstrumentState

    private var title: String {
        switch task.status {
        case .failed: return "Stopped \(task.name)"
        case .queued: return "Waiting: \(task.name)"
        case .running: return "Signing \(task.name)"
        }
    }

    private var detail: String {
        switch task.status {
        case .failed: return "Couldn\u{2019}t be signed \u{00B7} tap for details"
        case .queued: return "Starts when the app before it is done"
        case .running:
            guard let step else { return "Starting" }
            return "\(step.sentence) \u{00B7} step \(step.rawValue + 1) of \(SigningStep.allCases.count)"
        }
    }

    var body: some View {
        HStack(spacing: 14) {
            SigningInstrument(state: state, icon: icon, name: task.name, size: 52).accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 3) {
                Text(title).prismText(.row).foregroundStyle(Prism.ink).lineLimit(2)
                Text(detail).prismText(.rowDetail).monospacedDigit().foregroundStyle(task.status == .failed ? Prism.signal : Prism.ink2).lineLimit(2)
            }
            Spacer(minLength: 0)
            PrismChevron()
        }
        .padding(.vertical, Space.x3)
        .contentShape(Rectangle())
        .accessibilityElement(children: .combine)
    }
}

// MARK: - A signed app

/// One signed app. Its stop date is in the heading over it, or in its own line when the list isn't in
/// that order. Install, Re-sign and Share stay a swipe or a long press away.
struct SignedAppListRow: View {
    let app: SignedApp
    let icon: UIImage?
    let fileURL: URL
    /// Says how long it opens by itself: no heading does.
    var saysLife = false
    /// The run that is signing it again.
    var run: SigningTask?
    let onOpen: () -> Void
    let onInstall: () -> Void
    let onResign: () -> Void
    let onShowRun: () -> Void
    /// The icon opens into the app's page.
    var zoom: Namespace.ID?

    @Environment(\.dynamicTypeSize) private var typeSize

    private var detail: String {
        let life = app.stopLine()
        if typeSize.isAccessibilitySize { return life }
        return "\(app.version) \u{00B7} \(saysLife ? life : app.size.byteString)"
    }

    var body: some View {
        let attention = app.needsAttention(), expired = app.isExpired()
        HStack(spacing: Space.x3) {
            Button(action: onOpen) {
                AppRow(app.name, detail: Text(detail), detailInk: saysLife && attention ? Prism.signal : Prism.ink2, faded: expired) { side in
                    let art = AppIconView(image: icon, name: app.name, size: side)
                    if let zoom { art.prismZoomSource(.appIcon(app.id), side: side, namespace: zoom, enabled: true) } else { art }
                } trailing: {
                    if run == nil && !attention { PrismChevron() }
                }
            }
            .buttonStyle(RowPressStyle())
            .accessibilityLabel("\(app.name), version \(app.version), \(app.stopLine())")
            .accessibilityHint("Opens the app\u{2019}s page")
            .accessibilityAction(named: "Install", onInstall)
            .accessibilityAction(named: "Re-sign", onResign)
            if let run {
                Button(run.status == .failed ? "Stopped" : run.status == .queued ? "Waiting" : "Signing", action: onShowRun)
                    .buttonStyle(.app(.secondary, size: .compact))
                    .fixedSize()
                    .accessibilityLabel("Show the signing of \(app.name)")
            } else if attention {
                Button("Re-sign", action: onResign)
                    .buttonStyle(.app(.secondary, size: .compact))
                    .fixedSize()
                    .accessibilityLabel("Re-sign \(app.name)")
            }
        }
        .contextMenu {
            Button(action: onInstall) { Label("Install", systemImage: "arrow.down.to.line") }
            Button(action: onResign) { Label("Re-sign", systemImage: "arrow.trianglehead.2.clockwise") }
            ShareLink(item: fileURL) { Label("Share IPA", systemImage: "square.and.arrow.up") }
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
    /// "Showing 3 of 7 apps."
    let shown: String
    let onClear: () -> Void

    @EnvironmentObject private var store: CertificateStore
    @Environment(\.dismiss) private var dismiss
    @Environment(\.prismAccent) private var accent
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 26) {
                    labelled("Sort by") {
                        SlidingSegmentedControl(selection: $sort, options: [SignedSort.date, .name, .expiry].map { .init(value: $0, title: $0.title) },
                                                accessibilityTitle: "Sort by")
                    }
                    labelled("Status") {
                        SlidingSegmentedControl(selection: $statusFilter, options: StatusFilter.allCases.map { .init(value: $0, title: $0.title) },
                                                accessibilityTitle: "Status")
                    }
                    if !certificates.isEmpty {
                        PrismGroup("Certificate", footer: shown) {
                            row(nil, name: "All Certificates")
                            ForEach(certificates, id: \.id) { row($0.id, name: $0.name) }
                        }
                    }
                }
                .padding(.horizontal, Prism.Metrics.margin)
                .padding(.vertical, Space.x3)
            }
            .navigationTitle("Sort and Filter")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Clear") { onClear() }.disabled(!isFiltering) }
                ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } }
            }
        }
        .prismBars()
        .prismSheetSurface()
        .presentationDetents([.medium, .large])
    }

    private func labelled<Content: View>(_ title: String, @ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            PrismGroupTitle(title)
            content()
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

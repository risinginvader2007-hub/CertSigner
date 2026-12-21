import SwiftUI
import UniformTypeIdentifiers

/// What was started in the Add Source sheet. Closing the sheet stops the checks and keeps what is left to
/// do, until it is done, cleared or the app closes.
@MainActor
@Observable
final class SourceDraft {
    var text = ""
    /// One address goes straight in and never sees a list.
    private(set) var isSingle = false
    private(set) var run: SourceImport?
    var problem: String?
    var filter = AddSourceFilter.all
    var openEntry: Int?
    var showsFinished = false

    func start(_ store: RepositoryStore, single: Bool, animation: Animation?) {
        let run = store.newImport(animation: animation)
        if let refusal = run.submit(text) {
            problem = refusal
            return
        }
        (problem, isSingle, filter, openEntry, showsFinished) = (nil, single, .all, nil, false)
        self.run = run
    }

    /// The one address didn't work out: back to the field, which says why.
    func giveUp(_ reason: String) {
        run?.clear()
        (run, isSingle, problem) = (nil, false, reason)
    }

    func clear() {
        run?.clear()
        (run, text, isSingle, problem, filter, openEntry, showsFinished) = (nil, "", false, nil, .all, nil, false)
    }

    /// The sheet has closed.
    func rest() {
        openEntry = nil
        guard let run else { return }
        run.stop()
        if isSingle {
            run.clear()
            (self.run, isSingle) = (nil, false)
        } else if !run.isOpen {
            clear()
        }
    }
}

enum AddSourceFilter: Hashable, CaseIterable {
    case all, ready, toFix
}

/// Add Source: a field that grows with what is written. With two or more addresses the same sheet becomes
/// the list of sources being checked.
struct AddSourceSheet: View {
    let draft: SourceDraft

    @EnvironmentObject private var store: RepositoryStore
    @EnvironmentObject private var toasts: ToastCenter
    @ObservedObject private var connectivity = Connectivity.shared
    @Environment(\.dismiss) private var dismiss
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    /// The lines were here before the list: only then the list grows out of them.
    @State private var showedField = false

    private var list: SourceImport? { draft.isSingle ? nil : draft.run }
    private var hasSomething: Bool { draft.run != nil ? !draft.isSingle : !draft.text.isEmpty }

    var body: some View {
        NavigationStack {
            // A stack of its own: at the root of the navigation a transition on a group is not used.
            ZStack {
                if let list {
                    SourceImportList(draft: draft, run: list, growsFromField: showedField, onDone: finish).transition(.handover)
                } else {
                    SourceField(draft: draft, onAdded: finish)
                        .onAppear { showedField = true }
                        .transition(.handover)
                }
            }
            .navigationTitle(list == nil ? "Add Source" : "Add Sources")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    // What was added stays, so there is nothing left to cancel.
                    Button((list?.counts.added ?? 0) > 0 ? "Close" : "Cancel") { dismiss() }
                }
                if hasSomething {
                    ToolbarItem(placement: .primaryAction) {
                        Button("Clear") { withAnimation(PrismMotion.animation(.sheetContent, reduceMotion: reduceMotion)) { draft.clear() } }
                    }
                }
            }
        }
        .prismBars()
        .prismSheetSurface()
        .onAppear { draft.run?.network(isOffline: connectivity.isOffline) }
        .onChange(of: connectivity.isOffline) { _, offline in draft.run?.network(isOffline: offline) }
        .onReceive(store.$repositories) { _ in Task { @MainActor in draft.run?.refresh() } }
        .onDisappear { draft.rest() }
    }

    private func finish(_ message: String?) {
        if let message { toasts.show(message, kind: .success) }
        dismiss()
    }
}

// MARK: - The field

private struct SourceField: View {
    @Bindable var draft: SourceDraft
    let onAdded: (String?) -> Void

    @EnvironmentObject private var store: RepositoryStore
    @ObservedObject private var connectivity = Connectivity.shared
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @FocusState private var focused: Bool
    @State private var choosesFile = false
    @State private var refusals = 0
    /// Counted when the text changes, not while it is drawn.
    @State private var addresses: Int
    @State private var refusal: String?

    private var isChecking: Bool { draft.run != nil }

    /// What was typed before is counted before the first frame, so the sheet opens as it will stay.
    init(draft: SourceDraft, onAdded: @escaping (String?) -> Void) {
        self.draft = draft
        self.onAdded = onAdded
        let found = Self.read(draft.text)
        _addresses = State(initialValue: found.addresses)
        _refusal = State(initialValue: found.refusal)
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                PrismFieldBlock("Source address", message: message, isError: draft.problem != nil || refusal != nil) {
                    TextField("https://", text: $draft.text, prompt: .prismPrompt("https://"), axis: .vertical)
                        .lineLimit(1...7)
                        // With a text already in it, it would only be as wide as it thinks it needs.
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .keyboardType(.URL)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                        .font(.system(.subheadline, design: .monospaced).weight(.medium))
                        .focused($focused)
                        .disabled(isChecking)
                        .accessibilityLabel("Source address")
                        .padding(.vertical, 15)
                        .prismField(focused: focused, invalid: draft.problem != nil || refusal != nil)
                }
                .refusal(refusals)
                HStack(spacing: Space.x4) {
                    Button {
                        insert(UIPasteboard.general.string)
                    } label: {
                        Label("Paste", systemImage: "doc.on.clipboard")
                    }
                    .buttonStyle(.app(.secondary, size: .medium))
                    .accessibilityLabel("Paste from the clipboard")
                    Button { choosesFile = true } label: { Label("Text File", systemImage: "doc.text") }
                        .buttonStyle(.app(.quiet, size: .medium))
                        .accessibilityHint("Chooses a text file with addresses")
                }
                .fixedSize(horizontal: true, vertical: false)
                .disabled(isChecking)
                .padding(.top, 14)
                Text("A source lists apps and their versions. Add one address, or several, one per line. Each is checked before it is added.")
                    .prismText(.caption)
                    .foregroundStyle(Prism.ink2)
                    .fixedSize(horizontal: false, vertical: true)
                    .onGround()
                    .padding(.top, 14)
            }
            .padding(.horizontal, Prism.Metrics.margin)
            .padding(.top, Space.x3)
            .padding(.bottom, Space.x6)
            .animation(PrismMotion.animation(.sheetContent, reduceMotion: reduceMotion), value: message)
        }
        .scrollDismissesKeyboard(.interactively)
        .prismBottomBar {
            PrimaryButton(title: title, systemImage: addresses > 1 ? "checkmark" : "plus", isLoading: isChecking) { submit() }
                .disabled(addresses == 0 || refusal != nil)
                .keyboardShortcut(.return, modifiers: .command)
        }
        .onAppear { focused = true }
        .onChange(of: draft.text) {
            draft.problem = nil
            count()
        }
        .onChange(of: draft.run?.rows.first?.state) { follow() }
        .fileImporter(isPresented: $choosesFile, allowedContentTypes: [.plainText, .text]) { result in
            if case .success(let url) = result { read(url) }
        }
    }

    private var title: String {
        if isChecking { return "Checking" }
        if addresses > 1 || refusal != nil { return addresses > 1 ? "Check \(min(addresses, SourceLimits.perRound)) Sources" : "Check Sources" }
        return draft.problem == nil ? "Add Source" : "Try Again"
    }

    private var message: String? {
        if let reason = draft.problem ?? refusal { return reason }
        guard addresses > 1 else { return nil }
        return "\(addresses.formatted()) addresses" + (addresses > SourceLimits.perRound ? ". \(SourceLimits.perRound) are checked at a time; the rest are kept" : "")
    }

    private func count() { (addresses, refusal) = Self.read(draft.text) }

    private static func read(_ text: String) -> (addresses: Int, refusal: String?) {
        let refusal = SourceImport.refusal(of: text)
        return (refusal == nil ? SourceAddress.list(text).count : 0, refusal)
    }

    /// What is pasted or read from a file comes after what is already there. Too much of it is left where
    /// it was, and so is what is in the field.
    private func insert(_ new: String?) {
        guard let new, !new.isEmpty else { return }
        if let refusal = SourceImport.refusal(of: new) {
            draft.problem = refusal
            Haptics.error()
            return
        }
        let lines = SourceAddress.list(new).joined(separator: "\n"), there = draft.text.trimmingCharacters(in: .whitespacesAndNewlines)
        draft.text = there.isEmpty ? lines : there + "\n" + lines
        Haptics.selection()
        focused = true
    }

    private func read(_ url: URL) {
        let opened = url.startAccessingSecurityScopedResource()
        defer { if opened { url.stopAccessingSecurityScopedResource() } }
        // A character takes at most four bytes: a larger file can't be short enough.
        let size = (try? url.resourceValues(forKeys: [.fileSizeKey]))?.fileSize ?? 0
        guard size <= SourceLimits.characters * 4 else {
            draft.problem = "That file is too large. Up to \(SourceLimits.characters.formatted()) characters can be checked at once. Nothing was changed."
            return Haptics.error()
        }
        guard let data = try? Data(contentsOf: url), let text = String(data: data, encoding: .utf8) ?? String(data: data, encoding: .isoLatin1) else {
            draft.problem = "That file can\u{2019}t be read. Nothing was changed."
            return Haptics.error()
        }
        insert(text)
    }

    private func submit() {
        guard draft.run == nil, addresses > 0, refusal == nil else { return }
        if connectivity.isOffline {
            draft.problem = "You\u{2019}re offline. Check Wi-Fi or mobile data."
            refusals += 1
            return Haptics.error()
        }
        Haptics.impact(.light)
        focused = false
        withAnimation(PrismMotion.animation(.sheetContent, reduceMotion: reduceMotion)) {
            draft.start(store, single: addresses == 1, animation: PrismMotion.animation(.listEdit, reduceMotion: reduceMotion))
        }
        if let problem = draft.problem { AppLog.info("Add Source: \(problem)") }
        follow()
    }

    /// One address: checked and added in one step. What is wrong with it is said under the field.
    private func follow() {
        guard draft.isSingle, let run = draft.run, let row = run.rows.first else { return }
        switch row.state {
        case .waiting where !run.isOffline, .checking: return
        case .ready:
            run.add()
            if let error = run.saveError { refuse(error) }
        case .added:
            let name = row.entry.name, apps = row.entry.found?.parsed.apps.count ?? 0
            draft.clear()
            onAdded("\(name) added, \(LibraryTimeline.apps(apps))")
        case .waiting: refuse("You\u{2019}re offline. Check Wi-Fi or mobile data.")
        default: refuse(row.reason ?? "This source can\u{2019}t be added.")
        }
    }

    private func refuse(_ reason: String) {
        draft.giveUp(reason)
        refusals += 1
        focused = true
        Haptics.error()
    }
}

// MARK: - The list

private struct SourceImportList: View {
    @Bindable var draft: SourceDraft
    let run: SourceImport
    let onDone: (String?) -> Void

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @AccessibilityFocusState private var headingFocused: Bool
    @State private var arrived: Bool
    /// Of the row whose address is shown: it grows with what is typed.
    @State private var openHeight: CGFloat = 0

    init(draft: SourceDraft, run: SourceImport, growsFromField: Bool, onDone: @escaping (String?) -> Void) {
        self.draft = draft
        self.run = run
        self.onDone = onDone
        _arrived = State(initialValue: !growsFromField)
    }

    var body: some View {
        ScrollViewReader { reader in
            page
                // An address being put right is shown with the keys under it, over the keyboard.
                .onChange(of: openHeight) { show(reader) }
                .onReceive(NotificationCenter.default.publisher(for: UIResponder.keyboardDidShowNotification)) { _ in show(reader) }
        }
    }

    private func show(_ reader: ScrollViewProxy) {
        guard let open = draft.openEntry else { return }
        withAnimation(PrismMotion.animation(.sheetContent, reduceMotion: reduceMotion)) { reader.scrollTo(open) }
    }

    @ViewBuilder
    private var page: some View {
        let rows = run.rows, counts = run.counts
        ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                heading(counts)
                if rows.count(where: { $0.entry.round == run.round }) > 1 {
                    ImportTicks(marks: rows.filter { $0.entry.round == run.round }.map(ImportTicks.Mark.init)).padding(.top, Space.x3).onGround()
                }
                note.padding(.top, 14)
                SlidingSegmentedControl(selection: $draft.filter, options: [
                    .init(value: .all, title: "All", count: counts.all), .init(value: .ready, title: "Ready", count: counts.ready),
                    .init(value: .toFix, title: "To fix", count: counts.toFix)
                ], accessibilityTitle: "Show")
                .padding(.top, Space.x4)
                list(rows).padding(.top, 14)
            }
            .padding(.horizontal, Prism.Metrics.margin)
            .padding(.top, Space.x2)
            .padding(.bottom, Space.x6)
        }
        .scrollDismissesKeyboard(.interactively)
        .prismBottomBar { bar(counts) }
        .animation(PrismMotion.animation(.listEdit, reduceMotion: reduceMotion), value: draft.filter)
        .animation(PrismMotion.animation(.listEdit, reduceMotion: reduceMotion), value: rows.map(\.id))
        .onAppear {
            headingFocused = true
            withAnimation(PrismMotion.animation(.sheetContent, reduceMotion: reduceMotion)) { arrived = true }
        }
        .onChange(of: counts) { old, new in told(old, new) }
        .onChange(of: run.saveError) { _, error in
            guard let error else { return }
            Haptics.error()
            say(error)
        }
    }

    // MARK: How it goes

    private func heading(_ counts: SourceImport.Counts) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(run.hasSaved ? run.summary(short: true)[0] : SourceImport.counted(counts.all, "address", "addresses"))
                .prismText(.name)
                .monospacedDigit()
                .foregroundStyle(Prism.ink)
                .contentTransition(.opacity)
                .accessibilityAddTraits(.isHeader)
                .accessibilityFocused($headingFocused)
            // Breaks between facts, never inside one.
            Text(facts(counts).map { $0.replacingOccurrences(of: " ", with: "\u{00A0}") }.joined(separator: " \u{00B7} "))
                .prismText(.detail)
                .monospacedDigit()
                .foregroundStyle(Prism.ink2)
                .fixedSize(horizontal: false, vertical: true)
                .accessibilityLabel(facts(counts).joined(separator: ", "))
        }
        .onGround()
    }

    private func facts(_ counts: SourceImport.Counts) -> [String] {
        if run.pending != nil {
            return ["Waiting for \(SourceImport.counted(run.waitingAbove, "address", "addresses")) above, so the first one for a source is kept"]
        }
        guard run.hasSaved, counts.pending == 0 else { return run.progress }
        let rest = Array(run.summary(short: true).dropFirst())
        return !rest.isEmpty ? rest : run.rest.isEmpty ? ["Nothing left to do"] : ["\(run.rest.count) left to check"]
    }

    @ViewBuilder
    private var note: some View {
        if run.isOffline {
            PrismNotice("You\u{2019}re offline", message: "Finished checks are kept. The rest continue when you\u{2019}re back online.", tone: .neutral) {}
        } else if let error = run.saveError {
            PrismNotice(error, message: "The checks are kept. Try adding them again.") {}
        } else if !run.rest.isEmpty {
            PrismNotice("\(SourceLimits.perRound) at a time", message: "\(run.rest.count.formatted()) more are kept for the next round.", tone: .neutral) {}
        }
    }

    /// Spoken: when checking ends and what was added. Never row by row.
    private func told(_ old: SourceImport.Counts, _ new: SourceImport.Counts) {
        if new.added > old.added {
            Haptics.success()
            say(run.summary().joined(separator: ", "))
            if !run.isOpen {
                let words = run.summary(short: true).joined(separator: " \u{00B7} ")
                Task { @MainActor in
                    try? await Task.sleep(nanoseconds: 700_000_000)
                    if !run.isOpen, draft.run === run { done(words) }
                }
            }
        } else if old.pending > 0, new.pending == 0, !run.isOffline {
            say(run.progress.joined(separator: ", "))
        }
    }

    private func say(_ words: String) { AccessibilityNotification.Announcement(words).post() }

    private func done(_ words: String?) {
        draft.clear()
        onDone(words)
    }

    // MARK: Rows

    private func shows(_ row: SourceImport.Row) -> Bool {
        switch draft.filter {
        case .all: draft.showsFinished || !folded(row)
        case .ready: row.state == .ready
        case .toFix: row.state.needsFixing
        }
    }

    /// What earlier rounds finished is one line; what they left to do stays in the list.
    private func folded(_ row: SourceImport.Row) -> Bool { row.entry.round < run.round && row.state.isFinished }

    @ViewBuilder
    private func list(_ rows: [SourceImport.Row]) -> some View {
        let shown = rows.filter(shows), finished = draft.filter == .all ? rows.count(where: folded) : 0
        if finished > 0 {
            Button {
                withAnimation(PrismMotion.animation(.listEdit, reduceMotion: reduceMotion)) { draft.showsFinished.toggle() }
            } label: {
                HStack {
                    Text("\(finished) finished in earlier rounds").foregroundStyle(Prism.ink2)
                    Spacer(minLength: Space.x3)
                    Text(draft.showsFinished ? "Hide" : "Show").fontWeight(.semibold).foregroundStyle(Prism.ink)
                }
                .prismText(.detail)
                .frame(minHeight: 44)
                .onGround()
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
        }
        if shown.isEmpty {
            Text(draft.filter == .toFix ? "Nothing to fix." : draft.filter == .ready ? (run.counts.added > 0 ? "All ready sources are added." : "No source is ready yet.") : "Nothing left to do here.")
                .prismText(.detail).foregroundStyle(Prism.ink2).onGround().padding(.top, 6)
        } else {
            LazyVStack(alignment: .leading, spacing: 0) {
                ForEach(Array(shown.enumerated()), id: \.element.id) { index, row in
                    VStack(spacing: 0) {
                        if index > 0 { PrismHairline() }
                        ImportRow(run: run, row: row, isOpen: Binding(get: { draft.openEntry == row.id }, set: { draft.openEntry = $0 ? row.id : nil }))
                    }
                    .padding(.horizontal, Prism.Metrics.inset)
                    .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { if draft.openEntry == row.id { openHeight = $0 } }
                    // The lines that were written become the rows: each starts where its line was.
                    .offset(y: arrived || reduceMotion || index > 8 ? 0 : -120 - CGFloat(index) * 44)
                    .opacity(arrived ? 1 : 0)
                    .transition(.opacity)
                }
            }
            .clipShape(RoundedRectangle(cornerRadius: Prism.Radius.tile, style: .continuous))
            .prismTile()
        }
    }

    // MARK: Keys

    private struct Act {
        let title: String
        var spoken: String?
        let run: () -> Void
    }

    private func second(_ c: SourceImport.Counts) -> Act? {
        if c.pending > 0 {
            if run.isStopped { return Act(title: "Continue", spoken: "Continue checking") { run.resume() } }
            return run.isOffline ? nil : Act(title: "Stop", spoken: "Stop checking") { run.stop() }
        }
        if c.again > 0 { return Act(title: "Retry \(c.again)", spoken: "Check the \(SourceImport.counted(c.again, "failed source")) again") { run.retryAll() } }
        if c.selected > 0, !run.rest.isEmpty {
            let next = min(SourceLimits.perRound, run.rest.count)
            return Act(title: "Next \(next)", spoken: "Check the next \(next). What is ready stays ready") { nextRound() }
        }
        return nil
    }

    @ViewBuilder
    private func bar(_ c: SourceImport.Counts) -> some View {
        KeyPair(weights: second(c) == nil ? (1, 0) : (1.5, 1)) {
            if let pending = run.pending {
                PrimaryButton(title: "Adding \(pending.count) Next", isLoading: true) {}
            } else if c.selected > 0 {
                PrimaryButton(title: c.selected == 1 ? "Add Source" : "Add \(c.selected) Sources", systemImage: "plus") { run.add() }
            } else if !run.rest.isEmpty, c.pending == 0 {
                PrimaryButton(title: "Check the Next \(min(SourceLimits.perRound, run.rest.count))") { nextRound() }
            } else if c.pending == 0, run.hasSaved || (c.ready == 0 && c.toFix == 0) {
                PrimaryButton(title: "Done") { done(c.added > 0 ? run.summary(short: true).joined(separator: " \u{00B7} ") : nil) }
            } else {
                PrimaryButton(title: "Add Sources") {}.disabled(true)
            }
        } other: {
            if let second = second(c) {
                Button(second.title, action: second.run)
                    .buttonStyle(.app(.secondary))
                    .accessibilityLabel(second.spoken ?? second.title)
            }
        }
    }

    private func nextRound() {
        withAnimation(PrismMotion.animation(.sheetContent, reduceMotion: reduceMotion)) {
            (draft.filter, draft.openEntry, draft.showsFinished) = (.all, nil, false)
            run.nextRound()
        }
        headingFocused = true
    }
}

/// One mark per address of the round, in order. It fills only when an answer has arrived.
private struct ImportTicks: View, Equatable {
    enum Mark {
        case waiting, checking, ready, notPicked, same, problem

        init(_ row: SourceImport.Row) {
            switch row.state {
            case .waiting: self = .waiting
            case .checking: self = .checking
            case .ready, .added: self = row.isPicked ? .ready : .notPicked
            case .present, .duplicate: self = .same
            default: self = .problem
            }
        }
    }

    let marks: [Mark]
    @Environment(\.prismAccent) private var accent

    nonisolated static func == (a: Self, b: Self) -> Bool { a.marks == b.marks }

    var body: some View {
        let accent = accent.fill
        Canvas { context, size in
            let step = min(14, size.width / CGFloat(max(1, marks.count)))
            for (index, mark) in marks.enumerated() {
                let x = CGFloat(index) * step
                func line(_ height: CGFloat, _ color: Color, y: CGFloat? = nil) {
                    let rect = CGRect(x: x, y: y ?? (size.height - height) / 2, width: 2, height: height)
                    context.fill(Path(roundedRect: rect, cornerRadius: 1), with: .color(color))
                }
                switch mark {
                case .waiting: line(6, Prism.ink3)
                case .checking: line(12, accent)
                case .ready: line(18, Prism.ink)
                case .notPicked: line(18, Prism.unlit)
                case .same: context.fill(Path(ellipseIn: CGRect(x: x, y: size.height / 2 - 1.5, width: 3, height: 3)), with: .color(Prism.ink3))
                case .problem:
                    // Broken in the middle, so it doesn't rest on colour alone.
                    line(7, Prism.signal, y: 1)
                    line(7, Prism.signal, y: 12)
                }
            }
        }
        .frame(height: 20)
        .accessibilityHidden(true)
    }
}

private struct ImportRow: View {
    let run: SourceImport
    let row: SourceImport.Row
    @Binding var isOpen: Bool

    @State private var text = ""
    @State private var problem: String?
    @FocusState private var focused: Bool
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private var entry: SourceImport.Entry { row.entry }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 14) {
                Button {
                    withAnimation(PrismMotion.animation(.sheetContent, reduceMotion: reduceMotion)) { isOpen.toggle() }
                } label: {
                    HStack(spacing: 14) {
                        SourceGlyph(url: entry.found?.parsed.iconURL, name: entry.found == nil ? nil : entry.name, size: 40)
                        VStack(alignment: .leading, spacing: 3) {
                            // The address gives way to the name at once: never one over the other.
                            Text(entry.name).prismText(.row).foregroundStyle(Prism.ink).lineLimit(1)
                                .id(entry.name).transition(.asymmetric(insertion: .opacity, removal: .identity))
                            detail
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityElement(children: .ignore)
                .accessibilityLabel(spoken)
                .accessibilityAddTraits(.isButton)
                .accessibilityHint(isOpen ? "Hides its address" : "Shows its address")
                control
            }
            .padding(.vertical, 10)
            .frame(minHeight: 66)
            if isOpen { opened.transition(.opacity) }
        }
        .animation(PrismMotion.animation(.appearance, reduceMotion: reduceMotion), value: row.state)
    }

    private var spoken: String {
        [entry.name, entry.found == nil ? nil : entry.url?.host, row.state == .ready ? LibraryTimeline.apps(entry.found?.parsed.apps.count ?? 0) : row.state.title, row.reason]
            .compactMap { $0 }.joined(separator: ". ")
    }

    /// When there is little room the server gives way, never the fact.
    @ViewBuilder
    private var detail: some View {
        let facts = switch row.state {
        case .ready, .added: LibraryTimeline.apps(entry.found?.parsed.apps.count ?? 0) + (row.state == .added ? " \u{00B7} Added" : "")
        case .invalid where entry.problem == .insecureURL: "Invalid address \u{00B7} http"
        default: row.state.title
        }
        HStack(spacing: 4) {
            if row.state.needsFixing { Image(systemName: "exclamationmark.triangle").imageScale(.small) }
            if entry.found != nil, let host = entry.url?.host {
                Text(host).truncationMode(.middle)
                Text("\u{00B7}")
            }
            Text(facts).layoutPriority(1)
        }
        .prismText(.rowDetail)
        .monospacedDigit()
        .lineLimit(1)
        .foregroundStyle(row.state.needsFixing ? Prism.signal : Prism.ink2)
        // Other words are other text: the old go at once and the new come in, never one over the other.
        .id("\(facts)\(entry.found == nil)")
        .transition(.asymmetric(insertion: .opacity, removal: .identity))
    }

    @ViewBuilder
    private var control: some View {
        switch row.state {
        case .ready:
            Button {
                run.toggle(row.id)
                Haptics.selection()
            } label: {
                Image(systemName: "checkmark")
                    .font(.system(size: 12, weight: .bold))
                    .foregroundStyle(row.isPicked ? Prism.onSolid : .clear)
                    .frame(width: 26, height: 26)
                    .background { if row.isPicked { Circle().fill(Prism.solid) } else { Circle().strokeBorder(Prism.ink3, lineWidth: 1.5) } }
                    .frame(width: 44, height: 44)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Add \(entry.name)")
            .accessibilityAddTraits(row.isPicked ? [.isToggle, .isSelected] : .isToggle)
        case .checking: PrismSpinner().frame(width: 44, height: 44)
        case .waiting: Circle().strokeBorder(Prism.unlit, lineWidth: 2).frame(width: 20, height: 20).frame(width: 44, height: 44).accessibilityHidden(true)
        case .added, .present: mark("checkmark", row.state == .added ? Prism.ok : Prism.ink3)
        case .duplicate: mark("doc.on.doc", Prism.ink3)
        case .invalid:
            Button("Edit") { withAnimation(PrismMotion.animation(.sheetContent, reduceMotion: reduceMotion)) { isOpen = true } }
                .buttonStyle(.app(.secondary, size: .compact)).fixedSize().accessibilityLabel("Edit \(entry.name)")
        default:
            Button("Retry") { run.retry(row.id) }
                .buttonStyle(.app(.secondary, size: .compact)).fixedSize().accessibilityLabel("Check \(entry.name) again")
        }
    }

    private func mark(_ symbol: String, _ color: Color) -> some View {
        Image(systemName: symbol).font(.system(size: 16, weight: .semibold)).foregroundStyle(color).frame(width: 44, height: 44).accessibilityHidden(true)
    }

    private var opened: some View {
        VStack(alignment: .leading, spacing: 10) {
            if let reason = row.reason { Text(reason).prismText(.detail).foregroundStyle(Prism.ink2) }
            if row.state == .added {
                Text(entry.text).prismText(.identifier).foregroundStyle(Prism.ink2).textSelection(.enabled)
            } else {
                TextField("https://", text: $text, prompt: .prismPrompt("https://"), axis: .vertical)
                    .lineLimit(1...6)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .prismText(.identifier)
                    .foregroundStyle(Prism.ink)
                    .keyboardType(.URL)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                    .focused($focused)
                    .padding(Space.x3)
                    .frame(minHeight: 44)
                    .prismRecess(radius: Prism.Radius.small)
                    .accessibilityLabel("Address")
                    // Return would begin a second line; there is one address here.
                    .onChange(of: text) { old, new in
                        guard new.hasSuffix("\n"), new.count == old.count + 1 else { return }
                        text = old
                        save(old)
                    }
                if let problem { PrismNote(text: problem) }
                HStack(spacing: Space.x2) {
                    Button("Check Again") { save(text) }.buttonStyle(.app(.secondary, size: .compact))
                    Button("Remove") {
                        Haptics.impact(.light)
                        isOpen = false
                        run.remove(row.id)
                    }
                    .buttonStyle(.app(.destructiveText, size: .compact))
                    .accessibilityLabel("Remove \(entry.name) from this list")
                }
                .fixedSize()
            }
        }
        .fixedSize(horizontal: false, vertical: true)
        .padding(.leading, 54)
        .padding(.bottom, 14)
        .onAppear {
            (text, problem) = (entry.text, nil)
            if row.state == .invalid { focused = true }
        }
    }

    private func save(_ text: String) {
        if text == entry.text {
            run.retry(row.id)
        } else if let refusal = run.edit(row.id, text) {
            problem = refusal
            return Haptics.error()
        }
        withAnimation(PrismMotion.animation(.sheetContent, reduceMotion: reduceMotion)) { isOpen = false }
    }
}

import SwiftUI

/// Which card stands where in a stack of certificates, back to front. Plain values: the store says
/// which certificate signs, this says what is seen of it, and the two meet again after every change.
struct CertificateStackOrder: Equatable {
    /// Back to front.
    private(set) var ids: [UUID]
    /// Drawn out, above all the others, and not laid down yet.
    private(set) var lifted: UUID?

    init(_ ids: [UUID], active: UUID?) {
        self.ids = []
        sync(ids, active: active)
    }

    var front: UUID? { ids.last }
    var isSettled: Bool { lifted == nil }

    /// Takes the store's certificates over. Cards keep their places, new ones start at the back, and
    /// the active one stands in front.
    mutating func sync(_ all: [UUID], active: UUID?) {
        let known = Set(ids)
        ids = all.filter { !known.contains($0) } + ids.filter(all.contains)
        lifted = nil
        raise(active)
    }

    /// Draws a card out of the stack. It stands above the others; they keep their places.
    mutating func lift(_ id: UUID) {
        guard ids.contains(id) else { return }
        lifted = id == front && isSettled ? nil : id
    }

    /// The others close up: the one that was in front is now right behind the card drawn out.
    mutating func closeUp() { raise(lifted) }

    /// The card drawn out lies in front.
    mutating func land() {
        raise(lifted)
        lifted = nil
    }

    private mutating func raise(_ id: UUID?) {
        guard let id, let place = ids.firstIndex(of: id) else { return }
        ids.append(ids.remove(at: place))
    }
}

/// Cards stacked back to front, each showing `peek` points above the next. One layout pass from the
/// width, with nothing measured into state, so it can't feed back on itself.
struct CertificateDeck: Layout {
    /// Points of each card that stay visible above the next one, at the drawing's size.
    var peek: CGFloat = 44
    /// 0: the stack. 1: squared up behind the card in front, which then stands at the top.
    var open: CGFloat = 0
    /// How far above the stack a card is held while it is drawn out.
    static let hold: CGFloat = 26

    struct IsLifted: LayoutValueKey { static let defaultValue = false }

    var animatableData: CGFloat {
        get { open }
        set { open = newValue }
    }

    private func step(_ width: CGFloat) -> CGFloat { peek * width / PrismCertificateCard.design.width }

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let width = proposal.width ?? PrismCertificateCard.design.width
        let heights = subviews.map { $0.sizeThatFits(ProposedViewSize(width: width, height: nil)).height }
        let step = step(width) * (1 - open)
        // A card drawn out passes over what is around the stack; it doesn't push it away.
        return CGSize(width: width, height: heights.enumerated().map { CGFloat($0.offset) * step + $0.element }.max() ?? 0)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        let size = ProposedViewSize(width: bounds.width, height: nil), step = step(bounds.width)
        for (index, card) in subviews.enumerated() {
            let y = card[IsLifted.self] ? -Self.hold * bounds.width / PrismCertificateCard.design.width : CGFloat(index) * step * (1 - open)
            card.place(at: CGPoint(x: bounds.minX, y: bounds.minY + y), anchor: .topLeading, proposal: size)
        }
    }
}

/// The certificates as objects that lie on each other. The one in front signs the apps and opens; a
/// tap on another draws it out and lays it on top.
struct CertificateStack<Actions: View>: View {
    let certificates: [Certificate]
    let activeID: UUID?
    /// Points of each card behind that stay visible.
    var peek: CGFloat = 44
    /// The most cards shown at once; the rest are one level down.
    var limit = Int.max
    /// 0: the stack … 1: the front card alone, on its page.
    var open: CGFloat = 0
    /// A page is showing, or on its way in or out. The card it belongs to keeps its place until then.
    var isHeld = false
    /// False while something covers the stack.
    var isLive = true
    let onSelect: (Certificate) -> Void
    let onOpen: (Certificate) -> Void
    @ViewBuilder var actions: (Certificate) -> Actions

    @State private var order: CertificateStackOrder
    /// Counts the changes, so an overtaken one doesn't finish.
    @State private var flight = 0
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.dynamicTypeSize) private var typeSize

    init(certificates: [Certificate], activeID: UUID?, peek: CGFloat = 44, limit: Int = .max, open: CGFloat = 0, isHeld: Bool = false,
         isLive: Bool = true, onSelect: @escaping (Certificate) -> Void,
         onOpen: @escaping (Certificate) -> Void, @ViewBuilder actions: @escaping (Certificate) -> Actions) {
        self.certificates = certificates
        self.activeID = activeID
        self.peek = peek
        self.limit = limit
        self.open = open
        self.isHeld = isHeld
        self.isLive = isLive
        self.onSelect = onSelect
        self.onOpen = onOpen
        self.actions = actions
        _order = State(initialValue: CertificateStackOrder(Self.resting(certificates), active: activeID))
    }

    /// Where cards start: the first certificate nearest the front, expired ones at the very back.
    static func resting(_ certificates: [Certificate]) -> [UUID] {
        let reversed = certificates.reversed()
        return (reversed.filter { $0.status() == .expired } + reversed.filter { $0.status() != .expired }).map(\.id)
    }

    private struct Change: Equatable {
        var ids: [UUID]
        var active: UUID?
        var isHeld: Bool
    }

    private var shown: [Certificate] {
        let byID = Dictionary(certificates.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        return order.ids.suffix(max(1, limit)).compactMap { byID[$0] }
    }

    var body: some View {
        let shown = shown
        Group {
            if typeSize.isAccessibilitySize {
                // Large text needs the whole card, so nothing overlaps.
                VStack(spacing: Space.x4) {
                    ForEach(shown.reversed()) { certificate in
                        if certificate.id == order.front || open == 0 { card(certificate, behind: 0) }
                    }
                }
            } else {
                // With Reduce Motion nothing travels: one arrangement fades into the next.
                ZStack(alignment: .top) {
                    CertificateDeck(peek: peek, open: open) {
                        ForEach(Array(shown.enumerated()), id: \.element.id) { index, certificate in
                            card(certificate, behind: shown.count - 1 - index)
                                .layoutValue(key: CertificateDeck.IsLifted.self, value: order.lifted == certificate.id)
                                .zIndex(order.lifted == certificate.id ? Double(shown.count) : Double(index))
                        }
                    }
                    .id(reduceMotion ? "\(order.front?.uuidString ?? "")\(open)" : "")
                    .transition(.opacity)
                }
            }
        }
        .onChange(of: Change(ids: certificates.map(\.id), active: activeID, isHeld: isHeld)) { old, new in follow(old, new) }
    }

    private func card(_ certificate: Certificate, behind: Int) -> some View {
        let isFront = certificate.id == order.front
        // One line is all that shows of a card behind. A card drawn out keeps it until it is laid down.
        let isLifted = order.lifted == certificate.id
        let isTucked = (!isFront || isLifted) && !typeSize.isAccessibilitySize
        let face = CertificateFace(certificate)
        return Button {
            tap(certificate)
        } label: {
            PrismLiveCertificate(face: face, active: isLive && isFront && order.isSettled, isTucked: isTucked)
                .background { if face.material == .crystal, certificates.count > 1 { CardBacking() } }
                // One face goes as the other comes, while the card is on its way. The line of a card laid
                // behind waits until the front one is clear of it, so no edge crosses the words.
                .animation(.easeOut(duration: 0.2).delay(reduceMotion ? 0 : isTucked ? 0.24 : 0.05), value: isTucked)
        }
        .buttonStyle(PressableButtonStyle(scale: 0.985))
        .scaleEffect(isLifted ? 1.012 : 1)
        .contextMenu { actions(certificate) }
        // Squared up behind the front card it can't be seen; its shadow shouldn't be either.
        .modifier(StageFade(progress: isFront ? 0 : open, part: .behind, isReachable: isFront || !isHeld))
        .transition(.opacity)
        .accessibilityHint(isFront || !certificate.canSign() ? (open == 0 ? "Opens the certificate" : "") : "Makes it the default")
        .accessibilityAddTraits(isFront ? .isSelected : [])
        .accessibilitySortPriority(Double(-behind))
        .accessibilityIdentifier(isFront ? "certificate-front" : "certificate-behind")
    }

    private func tap(_ certificate: Certificate) {
        if certificate.id != activeID {
            onSelect(certificate)
        } else if order.isSettled, order.front == certificate.id, !isHeld {
            onOpen(certificate)
        }
    }

    // MARK: Following the store

    private func follow(_ old: Change, _ new: Change) {
        // A page is open: what is under it changes once it has closed.
        if new.isHeld, let front = order.front, new.ids.contains(front) {
            if old.ids != new.ids { order.sync(new.ids, active: front) }
            return
        }
        guard let active = new.active, active != order.front || !order.isSettled || Set(order.ids) != Set(new.ids) else { return }
        let drawsOut = !reduceMotion && !typeSize.isAccessibilitySize && Set(order.ids) == Set(new.ids)
            && order.ids.suffix(max(1, limit)).contains(active)
        flight += 1
        guard drawsOut else {
            return withAnimation(PrismMotion.animation(.elevation, reduceMotion: reduceMotion)) { order.sync(new.ids, active: active) }
        }
        let mine = flight
        Task { @MainActor in
            // Overtaken by another tap: that one carries every card to its place.
            @MainActor func step(after milliseconds: Int, _ animation: Animation, _ change: () -> Void) async {
                if milliseconds > 0 { try? await Task.sleep(for: .milliseconds(milliseconds)) }
                guard mine == flight else { return }
                withAnimation(animation, change)
            }
            await step(after: 0, PrismMotion.animation(.lift)) { order.lift(active) }
            await step(after: 70, PrismMotion.animation(.closeUp)) { order.closeUp() }
            await step(after: 80, PrismMotion.animation(.land)) { order.land() }
        }
    }
}

/// Clouded crystal is see-through. On top of another card it stands on solid ground instead, so the
/// figures of the card behind don't show between its own.
private struct CardBacking: View {
    var body: some View {
        GeometryReader { proxy in
            RoundedRectangle(cornerRadius: PrismCertificateCard.radius * proxy.size.width / PrismCertificateCard.design.width, style: .continuous)
                .inset(by: 1)
                .fill(Prism.ground)
        }
        .allowsHitTesting(false)
    }
}

import SwiftUI

/// Which card stands where in a stack of certificates, back to front. Plain values: the store says
/// which certificate signs, this says what is seen of it, and the two meet again after every change.
struct CertificateStackOrder: Equatable {
    /// Back to front.
    private(set) var ids: [UUID]
    /// Drawn out of the stack, and not on top yet: two cards can't pass through each other.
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

    /// Draws a card out of the stack. The order changes only when it lands.
    mutating func lift(_ id: UUID) {
        guard ids.contains(id) else { return }
        lifted = id == front ? nil : id
    }

    /// The card drawn out goes on top; the one that was there is now right behind it.
    mutating func land() {
        raise(lifted)
        lifted = nil
    }

    private mutating func raise(_ id: UUID?) {
        guard let id, let place = ids.firstIndex(of: id) else { return }
        ids.append(ids.remove(at: place))
    }

    /// How a card moves while another is drawn out, as a share of the way that takes: it goes up, what
    /// lies on it makes room, and everything else stays.
    func lift(of id: UUID) -> CGFloat {
        guard let lifted, let from = ids.firstIndex(of: lifted), let place = ids.firstIndex(of: id) else { return 0 }
        return place == from ? -0.42 : (place > from ? 0.58 : 0)
    }
}

/// Cards stacked back to front, each showing `peek` points above the next. One layout pass from the
/// width, with nothing measured into state, so it can't feed back on itself.
struct CertificateDeck: Layout {
    /// Points of each card that stay visible above the next one, at the drawing's size.
    var peek: CGFloat = 98
    /// 0: the stack. 1: squared up behind the card in front, which then stands at the top.
    var open: CGFloat = 0
    /// Air between a card drawn out and the ones it lay under.
    static let gap: CGFloat = 12

    struct Lift: LayoutValueKey { static let defaultValue: CGFloat = 0 }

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
            let lift = card[Lift.self]
            let clear = lift == 0 ? 0 : lift * (card.sizeThatFits(size).height - step + Self.gap)
            card.place(at: CGPoint(x: bounds.minX, y: bounds.minY + CGFloat(index) * step * (1 - open) + clear), anchor: .topLeading, proposal: size)
        }
    }
}

/// The certificates as objects that lie on each other. The one in front signs the apps and opens; a
/// tap on another draws it out and lays it on top.
struct CertificateStack<Actions: View>: View {
    let certificates: [Certificate]
    let activeID: UUID?
    /// Points of each card behind that stay visible.
    var peek: CGFloat = 98
    /// The most cards shown at once; the rest are one level down.
    var limit = Int.max
    /// 0: the stack … 1: the front card alone, on its page.
    var open: CGFloat = 0
    /// A page is showing, or on its way in or out. The card it belongs to keeps its place until then.
    var isHeld = false
    /// False while something covers the stack.
    var isLive = true
    var deleting: [UUID: DeletePhase] = [:]
    let onSelect: (Certificate) -> Void
    let onOpen: (Certificate) -> Void
    @ViewBuilder var actions: (Certificate) -> Actions

    @State private var order: CertificateStackOrder
    /// Counts the changes, so an overtaken one doesn't finish.
    @State private var flight = 0
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.dynamicTypeSize) private var typeSize

    init(certificates: [Certificate], activeID: UUID?, peek: CGFloat = 98, limit: Int = .max, open: CGFloat = 0, isHeld: Bool = false,
         isLive: Bool = true, deleting: [UUID: DeletePhase] = [:], onSelect: @escaping (Certificate) -> Void,
         onOpen: @escaping (Certificate) -> Void, @ViewBuilder actions: @escaping (Certificate) -> Actions) {
        self.certificates = certificates
        self.activeID = activeID
        self.peek = peek
        self.limit = limit
        self.open = open
        self.isHeld = isHeld
        self.isLive = isLive
        self.deleting = deleting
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
                                .layoutValue(key: CertificateDeck.Lift.self, value: order.lift(of: certificate.id))
                                .zIndex(Double(index))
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
        // Its name takes one line while another card covers the second.
        let isTucked = !isFront && order.lifted != certificate.id && !typeSize.isAccessibilitySize
        let face = CertificateFace(certificate)
        return Button {
            tap(certificate)
        } label: {
            PrismLiveCertificate(face: face, active: isLive && isFront && order.isSettled, isTucked: isTucked)
                .background { if face.material == .crystal, certificates.count > 1 { CardBacking() } }
        }
        .buttonStyle(PressableButtonStyle(scale: 0.985))
        .rotationEffect(.degrees(order.lifted == certificate.id ? -0.9 : 0), anchor: .bottomTrailing)
        .deleteExit(deleting[certificate.id], clip: false)
        .contextMenu { actions(certificate) }
        // Squared up behind the front card it can't be seen; its shadow shouldn't be either.
        .modifier(StageFade(progress: isFront ? 0 : open, part: .behind, isReachable: isFront || !isHeld))
        .transition(.opacity)
        .accessibilityHint(isFront ? (open == 0 ? "Opens the certificate" : "") : "Makes it the one that signs your apps")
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
        withAnimation(PrismMotion.animation(.lift)) {
            order.lift(active)
        } completion: {
            // Overtaken by another tap: the cards are already on their way somewhere else.
            guard mine == flight else { return }
            withAnimation(PrismMotion.animation(.land)) { order.land() }
        }
    }
}

/// Clouded crystal is see-through. On top of another card it stands on solid ground instead, so the
/// figures of the card behind don't show between its own.
private struct CardBacking: View {
    var body: some View {
        GeometryReader { proxy in
            RoundedRectangle(cornerRadius: 28 * proxy.size.width / PrismCertificateCard.design.width, style: .continuous)
                .inset(by: 1)
                .fill(Prism.groundSolid)
        }
        .allowsHitTesting(false)
    }
}

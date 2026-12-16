import SwiftUI
import UIKit

/// Opens a certificate where it lies. The card on the screen is the card of the page: it is never
/// copied, covered or drawn again, so it can't flash, double or jump. Only what is around it changes.
///
/// The system's zoom did this before and can't: between two screens it fades the first one out before
/// it fades the second one in, and on the iPhone the certificate was gone for about 0.15 s.
@MainActor
@Observable
final class CertificateStage {
    /// The certificate whose page is in place, or on its way in or out.
    private(set) var shown: UUID?
    /// Where things are going.
    private(set) var isOpen = false
    /// 0: the screen … 1: the certificate's page. Follows the finger on the way back.
    private(set) var progress: CGFloat = 0

    /// Counts the changes of direction, so an overtaken one doesn't finish.
    @ObservationIgnored private var flight = 0
    @ObservationIgnored private var reduceMotion = false

    /// For the stack. With Reduce Motion the cards don't travel, so they only know before and after.
    func openness(reduceMotion: Bool) -> CGFloat { reduceMotion ? (isOpen ? 1 : 0) : progress }

    func open(_ id: UUID, reduceMotion: Bool = false) {
        guard !isOpen, shown == nil || shown == id else { return }
        self.reduceMotion = reduceMotion
        let isMounted = shown != nil
        withAnimation(PrismMotion.animation(.sharedElement, reduceMotion: reduceMotion)) {
            isOpen = true
            shown = id
        }
        // The page's content has to be there before it can come in (`arrived`); caught on its way out, it is.
        if isMounted { settle() }
    }

    /// The page's content is laid out.
    func arrived() {
        guard isOpen, progress == 0 else { return }
        settle()
    }

    func close(reduceMotion: Bool? = nil) {
        guard shown != nil, isOpen else { return }
        if let reduceMotion { self.reduceMotion = reduceMotion }
        withAnimation(PrismMotion.animation(.close, reduceMotion: self.reduceMotion)) { isOpen = false }
        settle()
    }

    /// The finger has pulled the page this share of the way back.
    func pull(_ share: CGFloat) {
        guard isOpen else { return }
        flight += 1
        withAnimation(.interactiveSpring(response: 0.16, dampingFraction: 1)) { progress = 1 - min(1, max(0, share)) }
    }

    /// Let go. Where the movement was heading decides, not only how far it got.
    func release(_ share: CGFloat, velocity: CGFloat) {
        guard isOpen else { return }
        if share + velocity * 0.18 > 0.42 { close() } else { settle() }
    }

    private func settle() {
        flight += 1
        let mine = flight, target: CGFloat = isOpen ? 1 : 0
        withAnimation(PrismMotion.animation(isOpen ? .sharedElement : .close, reduceMotion: reduceMotion)) {
            progress = target
        } completion: { [weak self] in
            guard let self, self.flight == mine, !self.isOpen else { return }
            self.shown = nil
        }
    }
}

/// One of the two things that stand under the certificate, at a point of the way between them. One
/// leaves before the other arrives, so they never lie on each other.
struct StageFade: ViewModifier, Animatable {
    enum Part { case screen, page, behind }

    var progress: CGFloat
    let part: Part
    /// Can be tapped and is read out. Said apart from the movement: what VoiceOver sees isn't animated, and
    /// taken from the movement it stayed as it was at the start.
    var isReachable = true
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var animatableData: CGFloat {
        get { progress }
        set { progress = newValue }
    }

    static func opacity(_ part: Part, at progress: CGFloat) -> Double {
        let p = Double(min(1, max(0, progress)))
        switch part {
        case .screen: return 1 - min(1, p / 0.5)
        case .page: return min(1, max(0, (p - 0.42) / 0.58))
        case .behind: return 1 - max(0, (p - 0.8) / 0.2)
        }
    }

    func body(content: Content) -> some View {
        let p = min(1, max(0, progress))
        content
            .opacity(Self.opacity(part, at: p))
            .offset(y: reduceMotion ? 0 : part == .screen ? 22 * p : (part == .page ? 30 * (1 - p) : 0))
            .allowsHitTesting(isReachable)
            .accessibilityHidden(!isReachable)
    }
}

/// The screen's own content and the page's, in one place. Its height goes from one to the other, so a
/// long screen leaves no empty scrolling under a short page.
struct StageLayout: Layout {
    var progress: CGFloat

    var animatableData: CGFloat {
        get { progress }
        set { progress = newValue }
    }

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let heights = subviews.map { $0.sizeThatFits(ProposedViewSize(width: proposal.width, height: nil)).height }
        let screen = heights.first ?? 0, page = heights.count > 1 ? heights[1] : screen
        return CGSize(width: proposal.width ?? 0, height: max(0, screen + (page - screen) * progress))
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        for part in subviews { part.place(at: bounds.origin, anchor: .topLeading, proposal: ProposedViewSize(width: bounds.width, height: nil)) }
    }
}

/// What stands under a certificate that opens in place: the screen's content, or the certificate's page.
struct CertificateStageContent<Screen: View>: View {
    let stage: CertificateStage
    @ViewBuilder var screen: Screen

    var body: some View {
        StageLayout(progress: stage.progress) {
            VStack(alignment: .leading, spacing: 0) { screen }
                .frame(maxWidth: .infinity, alignment: .leading)
                .modifier(StageFade(progress: stage.progress, part: .screen, isReachable: !stage.isOpen))
            if let id = stage.shown {
                CertificateDetails(certificateID: id, isShowing: stage.isOpen) { stage.close() }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .modifier(StageFade(progress: stage.progress, part: .page, isReachable: stage.isOpen))
                    .transition(.identity)
                    .onAppear { stage.arrived() }
            }
        }
    }
}

private struct CertificateStageChrome: ViewModifier {
    let stage: CertificateStage
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    func body(content: Content) -> some View {
        content
            .navigationBarBackButtonHidden(stage.isOpen)
            .toolbar {
                if stage.isOpen {
                    ToolbarItem(placement: .topBarLeading) {
                        Button { stage.close(reduceMotion: reduceMotion) } label: { Image(systemName: "chevron.backward") }
                            .accessibilityLabel("Back")
                    }
                }
            }
            .gesture(BackPan(isEnabled: stage.isOpen, onChange: { stage.pull($0) }, onEnd: { stage.release($0, velocity: $1) }))
            .accessibilityAction(.escape) { stage.close(reduceMotion: reduceMotion) }
    }
}

extension View {
    /// The way back from a certificate that was opened in place: the bar's button, a swipe that
    /// follows the finger, and VoiceOver's escape.
    func certificateStage(_ stage: CertificateStage) -> some View { modifier(CertificateStageChrome(stage: stage)) }
}

/// Swiping back from anywhere on the page, as the system's own pages do.
private struct BackPan: UIGestureRecognizerRepresentable {
    let isEnabled: Bool
    /// Share of the screen's width pulled.
    let onChange: (CGFloat) -> Void
    /// The share, and how many widths a second it was moving.
    let onEnd: (CGFloat, CGFloat) -> Void

    func makeCoordinator(converter: CoordinateSpaceConverter) -> Coordinator { Coordinator() }

    func makeUIGestureRecognizer(context: Context) -> UIPanGestureRecognizer {
        let pan = UIPanGestureRecognizer()
        pan.maximumNumberOfTouches = 1
        pan.delegate = context.coordinator
        pan.isEnabled = isEnabled
        return pan
    }

    func updateUIGestureRecognizer(_ pan: UIPanGestureRecognizer, context: Context) {
        if pan.isEnabled != isEnabled { pan.isEnabled = isEnabled }
    }

    func handleUIGestureRecognizerAction(_ pan: UIPanGestureRecognizer, context: Context) {
        let width = max(1, pan.view?.bounds.width ?? 1)
        let share = pan.translation(in: pan.view).x / width
        switch pan.state {
        case .changed: onChange(share)
        case .ended: onEnd(share, pan.velocity(in: pan.view).x / width)
        case .cancelled, .failed: onEnd(0, 0)
        default: break
        }
    }

    final class Coordinator: NSObject, UIGestureRecognizerDelegate {
        /// Only a movement toward the trailing edge, so scrolling stays what it is.
        func gestureRecognizerShouldBegin(_ recognizer: UIGestureRecognizer) -> Bool {
            guard let pan = recognizer as? UIPanGestureRecognizer else { return false }
            let velocity = pan.velocity(in: pan.view)
            return velocity.x > 0 && velocity.x > abs(velocity.y) * 1.2
        }
    }
}

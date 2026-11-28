import SwiftUI
import UIKit

/// Segmented control: ONE highlight capsule slides between equal-width segments
/// (matchedGeometryEffect follower), labels cross-fade between selected / secondary colours, a
/// light haptic on tap, drag across to scrub, clipped to its capsule, 44 pt+ tall, read by
/// VoiceOver as an adjustable picker. Reduce Motion: the highlight cross-fades instead of sliding.
///
/// Inside a scrolling form, a vertical (or mostly vertical) swipe that starts on the control
/// scrolls the form on that same swipe and changes nothing: the control's pan recognizer declines
/// such a pan before it begins (`SegmentGestureLayer`).
///
/// The highlight follows a local copy of the selection, so it animates even when the binding is
/// backed by @AppStorage (whose writes don't carry the animation transaction).
struct SlidingSegmentedControl<Value: Hashable>: View {
    struct Option: Identifiable {
        let value: Value
        let title: String
        var systemImage: String? = nil
        var id: Value { value }
    }

    @Binding var selection: Value
    let options: [Option]
    /// VoiceOver name of the control ("Appearance", "Sort by"…).
    var accessibilityTitle: String = "Options"

    @Environment(\.themeAccent) private var accent
    @Environment(\.themeGradient) private var gradient
    @Environment(\.themeOnAccent) private var onAccent
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.isEnabled) private var isEnabled
    @Namespace private var namespace

    @State private var shown: Value?
    @State private var width: CGFloat = 0

    private var current: Value { shown ?? selection }
    private var animation: Animation { reduceMotion ? Motion.fade : Motion.selection }

    var body: some View {
        HStack(spacing: 0) {
            ForEach(options) { option in
                segment(option)
            }
        }
        .background(alignment: .leading) {
            if !reduceMotion, options.contains(where: { $0.value == current }) {
                highlight
                    .matchedGeometryEffect(id: current, in: namespace, properties: .frame, isSource: false)
            }
        }
        .padding(Space.x1)
        .background(Capsule().fill(Color.primary.opacity(0.06)))
        .overlay(Capsule().strokeBorder(SemanticColor.hairline, lineWidth: Border.width))
        .clipShape(Capsule())
        .contentShape(Capsule())
        .background(GeometryReader { geo in
            Color.clear
                .onAppear { width = geo.size.width }
                .onChange(of: geo.size.width) { width = $0 }
        })
        // Taps and scrubbing come from UIKit recognizers, so a vertical pan can be declined before
        // it begins and the enclosing form scrolls on that same swipe.
        .overlay(
            SegmentGestureLayer(onTap: { x in commit(index(at: x)) }, onScrub: scrub)
                .allowsHitTesting(isEnabled)
        )
        .opacity(isEnabled ? 1 : 0.5)
        .onChange(of: selection) { newValue in
            guard shown != newValue else { return }
            withAnimation(animation) { shown = newValue }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(accessibilityTitle)
        .accessibilityValue(options.first { $0.value == current }?.title ?? "")
        .accessibilityHint("Swipe up or down to change")
        .accessibilityAdjustableAction { direction in
            guard let index = options.firstIndex(where: { $0.value == current }) else { return }
            switch direction {
            case .increment: commit(min(index + 1, options.count - 1))
            case .decrement: commit(max(index - 1, 0))
            @unknown default: break
            }
        }
    }

    private var highlight: some View {
        Capsule()
            .fill(LinearGradient(colors: gradient, startPoint: .leading, endPoint: .trailing))
            .overlay(Capsule().strokeBorder(Color.white.opacity(0.25), lineWidth: Border.width))
            .shadow(color: accent.opacity(0.3), radius: 6, y: 2)
    }

    private func segment(_ option: Option) -> some View {
        let selected = option.value == current
        return HStack(spacing: Space.x1 + 2) {
            if let image = option.systemImage {
                Image(systemName: image)
                    .symbolBounce(value: selected)
            }
            Text(option.title)
                .lineLimit(1)
                .minimumScaleFactor(0.75)
        }
        .font(TypeScale.subheadline.weight(.semibold))
        .foregroundColor(selected ? onAccent : SemanticColor.textSecondary)
        .padding(.horizontal, Space.x2)
        .frame(maxWidth: .infinity, minHeight: 40)
        .background {
            if reduceMotion {
                highlight.opacity(selected ? 1 : 0)
            }
        }
        .background(
            Color.clear.matchedGeometryEffect(id: option.value, in: namespace, properties: .frame, isSource: true)
        )
        .contentShape(Rectangle())
    }

    // MARK: Interaction

    private func index(at x: CGFloat) -> Int {
        guard !options.isEmpty, width > 0 else { return 0 }
        let segmentWidth = width / CGFloat(options.count)
        return min(max(Int(x / segmentWidth), 0), options.count - 1)
    }

    /// A deliberate horizontal pan (vertical ones never begin) previews the segment under the
    /// finger, commits where it's released, and restores the highlight if the system cancels it.
    private func scrub(_ phase: SegmentGestureLayer.Phase, x: CGFloat) {
        switch phase {
        case .changed:
            let target = options[index(at: x)].value
            guard target != current else { return }
            Haptics.selection()
            withAnimation(animation) { shown = target }
        case .ended:
            commit(index(at: x))
        case .cancelled:
            restoreHighlight()
        }
    }

    private func restoreHighlight() {
        guard shown != selection else { return }
        withAnimation(animation) { shown = selection }
    }

    private func commit(_ index: Int) {
        let target = options[index].value
        let changed = target != selection
        if target != current || changed { Haptics.impact(.light) }
        withAnimation(animation) {
            shown = target
            if changed { selection = target }
        }
    }
}

/// How a pan that starts on a segmented control is read (pure, unit-tested).
enum ScrubIntent {
    enum Direction: Equatable { case horizontal, vertical }

    /// Horizontal must beat vertical by this factor to scrub; ties, diagonals and no movement scroll.
    static let horizontalBias: CGFloat = 1.5

    /// Decided once, when the pan would begin.
    static func classify(_ movement: CGSize) -> Direction {
        abs(movement.width) > abs(movement.height) * horizontalBias ? .horizontal : .vertical
    }
}

/// A transparent UIKit layer over a segmented control. A tap selects; a pan scrubs, but only if it
/// starts predominantly horizontal: `gestureRecognizerShouldBegin` declines any other pan before it
/// begins, so the enclosing scroll view (the Settings form) takes that swipe at once. A SwiftUI
/// DragGesture can't do this: it recognizes first and can only ignore the movement afterwards.
/// The enclosing scroll view waits for this pan to decline (instantly for a vertical swipe), so a
/// horizontal scrub doesn't also move the page. Hidden from VoiceOver (the control is adjustable).
struct SegmentGestureLayer: UIViewRepresentable {
    enum Phase { case changed, ended, cancelled }

    var onTap: (CGFloat) -> Void
    var onScrub: (Phase, CGFloat) -> Void

    func makeCoordinator() -> Coordinator { Coordinator(self) }

    func makeUIView(context: Context) -> UIView {
        let view = UIView()
        view.backgroundColor = .clear
        view.isAccessibilityElement = false
        view.accessibilityElementsHidden = true
        let pan = UIPanGestureRecognizer(target: context.coordinator, action: #selector(Coordinator.pan(_:)))
        pan.delegate = context.coordinator
        pan.maximumNumberOfTouches = 1
        let tap = UITapGestureRecognizer(target: context.coordinator, action: #selector(Coordinator.tap(_:)))
        view.addGestureRecognizer(pan)
        view.addGestureRecognizer(tap)
        return view
    }

    func updateUIView(_ view: UIView, context: Context) {
        context.coordinator.layer = self
    }

    final class Coordinator: NSObject, UIGestureRecognizerDelegate {
        var layer: SegmentGestureLayer

        init(_ layer: SegmentGestureLayer) { self.layer = layer }

        @objc func tap(_ recognizer: UITapGestureRecognizer) {
            guard recognizer.state == .ended else { return }
            layer.onTap(recognizer.location(in: recognizer.view).x)
        }

        @objc func pan(_ recognizer: UIPanGestureRecognizer) {
            let x = recognizer.location(in: recognizer.view).x
            switch recognizer.state {
            case .began, .changed: layer.onScrub(.changed, x)
            case .ended: layer.onScrub(.ended, x)
            case .cancelled, .failed: layer.onScrub(.cancelled, x)
            default: break
            }
        }

        /// Only a predominantly horizontal pan begins (by its movement so far, else its velocity).
        func gestureRecognizerShouldBegin(_ recognizer: UIGestureRecognizer) -> Bool {
            guard let pan = recognizer as? UIPanGestureRecognizer else { return true }
            let moved = pan.translation(in: pan.view)
            let velocity = pan.velocity(in: pan.view)
            let movement = moved == .zero ? CGSize(width: velocity.x, height: velocity.y) : CGSize(width: moved.x, height: moved.y)
            return ScrubIntent.classify(movement) == .horizontal
        }

        /// A scroll view's pan (the form) waits for this pan to begin or decline.
        func gestureRecognizer(_ recognizer: UIGestureRecognizer,
                               shouldBeRequiredToFailBy other: UIGestureRecognizer) -> Bool {
            recognizer is UIPanGestureRecognizer && other.view is UIScrollView && other is UIPanGestureRecognizer
        }
    }
}

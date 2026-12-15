import SwiftUI
import UIKit

/// For custom fallback controls. On iOS 26 use the native segmented picker and tab shell.
struct PrismSelection<Value: Hashable, Label: View, Lens: View>: View {
    @Binding private var selection: Value
    let options: [Value]
    let spacing: CGFloat
    @Environment(\.layoutDirection) private var direction
    let accessibilityTitle: String
    let title: (Value) -> String
    let onCommit: (Value) -> Void
    let label: (Value, Bool) -> Label
    let lens: (Bool) -> Lens
    @State private var interaction: SelectionInteraction<Value>
    @State private var dragSlot: CGFloat?
    @Environment(\.isEnabled) private var isEnabled
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.prismReduceMotionOverride) private var forceReduceMotion

    init(selection: Binding<Value>, options: [Value], spacing: CGFloat = 0, accessibilityTitle: String, title: @escaping (Value) -> String,
         onCommit: @escaping (Value) -> Void = { _ in },
         @ViewBuilder label: @escaping (Value, Bool) -> Label, @ViewBuilder lens: @escaping (Bool) -> Lens) {
        _selection = selection
        _interaction = State(initialValue: SelectionInteraction(committed: selection.wrappedValue))
        self.options = options
        self.spacing = spacing
        self.accessibilityTitle = accessibilityTitle
        self.title = title
        self.onCommit = onCommit
        self.label = label
        self.lens = lens
    }

    private var reduced: Bool { reduceMotion || forceReduceMotion }
    private var active: Bool { isEnabled && scenePhase == .active }

    var body: some View {
        HStack(spacing: spacing) {
            ForEach(options, id: \.self) { value in
                label(value, interaction.displayed == value)
                    .frame(maxWidth: .infinity, minHeight: 44)
                    .background {
                        if reduced {
                            lens(false).opacity(value == interaction.displayed ? 1 : 0)
                                .animation(PrismMotion.animation(.selection, reduceMotion: true), value: interaction.displayed)
                        }
                    }
            }
        }
        .background(alignment: .leading) {
            if !reduced, let index = options.firstIndex(of: interaction.displayed) {
                GeometryReader { proxy in
                    let slot = (proxy.size.width + spacing) / CGFloat(options.count)
                    lens(interaction.isDragging)
                        .frame(width: max(0, slot - spacing), height: proxy.size.height)
                        .offset(x: (direction == .rightToLeft ? -slot : slot) * (dragSlot ?? CGFloat(index)))
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
                .allowsHitTesting(false)
            }
        }
        .overlay {
            if active && !options.isEmpty {
                GeometryReader { proxy in
                    let width = proxy.size.width + spacing
                    SegmentGestureLayer(onTap: { x in
                        receive(.tapped, x: x, width: width)
                    }, onScrub: { phase, x in
                        receive(phase, x: x, width: width)
                    }, onDragEnd: { x, velocity in
                        receive(.ended, x: x, width: width, velocity: velocity)
                    })
                    .accessibilityHidden(true)
                }
            }
        }
        .onAppear { interaction.synchronize(to: selection) }
        .onChange(of: direction) { _, _ in cancel() }
        .onChange(of: selection) { _, value in
            withAnimation(PrismMotion.animation(.selection, reduceMotion: reduced)) {
                if interaction.committed != value { dragSlot = nil }
                interaction.synchronize(to: value)
            }
        }
        .onChange(of: active) { _, value in if !value { cancel() } }
        .onChange(of: options) { _, _ in cancel() }
        .onChange(of: reduced) { _, _ in cancel() }
        .onDisappear { interaction.cancel(); dragSlot = nil }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(accessibilityTitle)
        .accessibilityValue(options.contains(selection) ? title(selection) : "")
        .accessibilityAdjustableAction { direction in
            guard active, let current = options.firstIndex(of: selection) else { return }
            switch direction {
            case .increment: if current + 1 < options.count { commit(options[current + 1], fromDrag: false) }
            case .decrement: if current > 0 { commit(options[current - 1], fromDrag: false) }
            @unknown default: break
            }
        }
    }

    private func receive(_ event: SegmentGestureLayer.Phase, x: CGFloat, width: CGFloat, velocity: CGFloat = 0) {
        guard active, event != .cancelled, interaction.committed == selection,
              let sample = ScrubSample(x: x, width: width, spacing: spacing, count: options.count,
                                       velocity: velocity, rtl: direction == .rightToLeft) else {
            cancel()
            return
        }
        let value = options[sample.index]
        switch event {
        case .began:
            withAnimation(PrismMotion.animation(.elevation, reduceMotion: reduced)) {
                interaction.begin(at: value)
                dragSlot = reduced ? nil : sample.slot
            }
        case .changed:
            guard interaction.isDragging else { return }
            var tracking = Transaction()
            tracking.disablesAnimations = !reduced
            withTransaction(tracking) {
                interaction.move(to: value)
                dragSlot = reduced ? nil : sample.slot
            }
        case .ended:
            commit(value, fromDrag: true, index: sample.index, velocity: sample.velocity)
        case .tapped: commit(value, fromDrag: false)
        case .cancelled: break
        }
    }

    private func cancel() {
        withAnimation(PrismMotion.animation(.selection, reduceMotion: reduced)) {
            interaction.cancel()
            dragSlot = nil
        }
    }

    private func commit(_ value: Value, fromDrag: Bool, index: Int = 0, velocity: CGFloat = 0) {
        guard !fromDrag || interaction.isDragging else { return }
        let settled = dragSlot.map {
            PrismMotion.selectionRelease(velocity: velocity, distance: CGFloat(index) - $0, reduceMotion: reduced)
        }
        let changed = withAnimation(settled ?? PrismMotion.animation(.selection, reduceMotion: reduced)) {
            let changed = fromDrag ? interaction.finish(at: value) : interaction.activate(value)
            dragSlot = nil
            if changed { selection = value }
            return changed
        }
        if changed { onCommit(value) }
    }
}

/// A physical touch in the common hit surface, expressed in logical detents per second.
/// The supplied width includes one final gap so each slot has the same pitch as the lens.
struct ScrubSample {
    let index: Int
    let slot: CGFloat
    let velocity: CGFloat

    init?(x: CGFloat, width: CGFloat, spacing: CGFloat, count: Int, velocity: CGFloat, rtl: Bool) {
        guard width.isFinite, width > 0, x.isFinite, spacing.isFinite, count > 0, velocity.isFinite else { return nil }
        let physical = (x + spacing / 2) / width
        let ratio = rtl ? 1 - physical : physical
        let raw = max(0, min(1, ratio)) * CGFloat(count)
        index = min(count - 1, Int(raw))
        slot = min(CGFloat(count - 1), max(0, raw - 0.5))
        self.velocity = (rtl ? -velocity : velocity) * CGFloat(count) / width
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
    enum Phase: Equatable { case began, changed, ended, cancelled, tapped }

    var onTap: (CGFloat) -> Void
    var onScrub: (Phase, CGFloat) -> Void
    var onDragEnd: ((CGFloat, CGFloat) -> Void)? = nil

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
        tap.require(toFail: pan)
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
            case .began: layer.onScrub(.began, x)
            case .changed: layer.onScrub(.changed, x)
            case .ended:
                if let onDragEnd = layer.onDragEnd {
                    onDragEnd(x, recognizer.velocity(in: recognizer.view).x)
                } else {
                    layer.onScrub(.ended, x)
                }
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

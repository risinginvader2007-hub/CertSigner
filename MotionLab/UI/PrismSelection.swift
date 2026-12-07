import SwiftUI
import UIKit

/// For custom fallback controls. On iOS 26 use the native segmented picker and tab shell.
struct PrismSelection<Value: Hashable, Label: View, Lens: View>: View {
    @Binding private var selection: Value
    let options: [Value]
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

    init(selection: Binding<Value>, options: [Value], accessibilityTitle: String, title: @escaping (Value) -> String,
         onCommit: @escaping (Value) -> Void = { _ in },
         @ViewBuilder label: @escaping (Value, Bool) -> Label, @ViewBuilder lens: @escaping (Bool) -> Lens) {
        _selection = selection
        _interaction = State(initialValue: SelectionInteraction(committed: selection.wrappedValue))
        self.options = options
        self.accessibilityTitle = accessibilityTitle
        self.title = title
        self.onCommit = onCommit
        self.label = label
        self.lens = lens
    }

    private var reduced: Bool { reduceMotion || forceReduceMotion }
    private var active: Bool { isEnabled && scenePhase == .active }

    var body: some View {
        HStack(spacing: 0) {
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
                    let slot = proxy.size.width / CGFloat(options.count)
                    lens(interaction.isDragging)
                        .frame(width: slot, height: proxy.size.height)
                        .offset(x: slot * (dragSlot ?? CGFloat(index)))
                }
                .allowsHitTesting(false)
            }
        }
        .overlay {
            if !options.isEmpty {
                PrismScrubOverlay { event, ratio, velocity in
                    receive(event, ratio: ratio, velocity: velocity)
                }
                .allowsHitTesting(active)
                .accessibilityHidden(true)
            }
        }
        .onChange(of: selection) { value in
            withAnimation(PrismMotion.animation(.selection, reduceMotion: reduced)) {
                if interaction.committed != value { dragSlot = nil }
                interaction.synchronize(to: value)
            }
        }
        .onChange(of: active) { value in if !value { cancel() } }
        .onChange(of: options) { _ in cancel() }
        .onChange(of: reduced) { _ in cancel() }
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

    private func receive(_ event: PrismScrubOverlay.Event, ratio: CGFloat, velocity: CGFloat) {
        guard active, !options.isEmpty else { cancel(); return }
        guard event != .cancelled else { cancel(); return }
        let rawSlot = max(0, min(1, ratio)) * CGFloat(options.count)
        let index = min(options.count - 1, Int(rawSlot))
        let slot = min(CGFloat(options.count - 1), max(0, rawSlot - 0.5))
        let value = options[index]
        switch event {
        case .began:
            withAnimation(PrismMotion.animation(.elevation, reduceMotion: reduced)) {
                interaction.begin(at: value)
                dragSlot = reduced ? nil : slot
            }
        case .changed:
            guard interaction.isDragging else { return }
            var tracking = Transaction()
            tracking.disablesAnimations = true
            withTransaction(tracking) {
                interaction.move(to: value)
                dragSlot = reduced ? nil : slot
            }
        case .ended:
            commit(value, fromDrag: true, index: index, velocity: velocity * CGFloat(options.count))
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

/// Keeps the production recognizer's 1.5× horizontal-intent rule and decline-before-scroll behavior.
/// A tap waits for the pan to fail. Failed/cancelled pans never enter the commit path.
private struct PrismScrubOverlay: UIViewRepresentable {
    enum Event: Equatable { case began, changed, ended, cancelled, tapped }
    let onEvent: (Event, CGFloat, CGFloat) -> Void

    func makeUIView(context: Context) -> UIView {
        let surface = UIView()
        surface.backgroundColor = .clear
        surface.accessibilityElementsHidden = true
        let pan = UIPanGestureRecognizer(target: context.coordinator, action: #selector(Coordinator.pan(_:)))
        pan.delegate = context.coordinator
        pan.maximumNumberOfTouches = 1
        let tap = UITapGestureRecognizer(target: context.coordinator, action: #selector(Coordinator.tap(_:)))
        tap.require(toFail: pan)
        surface.addGestureRecognizer(pan)
        surface.addGestureRecognizer(tap)
        return surface
    }

    func makeCoordinator() -> Coordinator { Coordinator(onEvent: onEvent) }
    func updateUIView(_ view: UIView, context: Context) { context.coordinator.onEvent = onEvent }

    final class Coordinator: NSObject, UIGestureRecognizerDelegate {
        var onEvent: (Event, CGFloat, CGFloat) -> Void

        init(onEvent: @escaping (Event, CGFloat, CGFloat) -> Void) { self.onEvent = onEvent }

        @objc func pan(_ recognizer: UIPanGestureRecognizer) {
            let location = fraction(recognizer)
            let width = recognizer.view?.bounds.width ?? 0
            let velocity = width > 0 ? recognizer.velocity(in: recognizer.view).x / width : 0
            switch recognizer.state {
            case .began: onEvent(.began, location, velocity)
            case .changed: onEvent(.changed, location, velocity)
            case .ended: onEvent(.ended, location, velocity)
            case .cancelled, .failed: onEvent(.cancelled, location, 0)
            default: break
            }
        }

        @objc func tap(_ recognizer: UITapGestureRecognizer) {
            guard recognizer.state == .ended else { return }
            onEvent(.tapped, fraction(recognizer), 0)
        }

        private func fraction(_ recognizer: UIGestureRecognizer) -> CGFloat {
            guard let view = recognizer.view, view.bounds.width > 0 else { return 0 }
            return recognizer.location(in: view).x / view.bounds.width
        }

        func gestureRecognizerShouldBegin(_ recognizer: UIGestureRecognizer) -> Bool {
            guard let pan = recognizer as? UIPanGestureRecognizer else { return true }
            let translated = pan.translation(in: pan.view)
            let motion = translated == .zero ? pan.velocity(in: pan.view) : translated
            return abs(motion.x) > abs(motion.y) * 1.5
        }

        func gestureRecognizer(_ recognizer: UIGestureRecognizer,
                               shouldBeRequiredToFailBy other: UIGestureRecognizer) -> Bool {
            recognizer is UIPanGestureRecognizer && other.view is UIScrollView && other is UIPanGestureRecognizer
        }
    }
}

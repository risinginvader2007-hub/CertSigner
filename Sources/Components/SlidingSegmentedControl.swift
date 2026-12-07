import SwiftUI
import UIKit

/// System segmented picker on iOS 26, Prism lens with the existing horizontal UIKit scrubber on older releases.
struct SlidingSegmentedControl<Value: Hashable>: View {
    struct Option: Identifiable {
        let value: Value
        let title: String
        var systemImage: String? = nil
        var id: Value { value }
    }

    @Binding var selection: Value
    let options: [Option]
    var accessibilityTitle: String = "Options"

    var body: some View {
        #if compiler(>=6.2)
        if #available(iOS 26.0, *) {
            Picker(accessibilityTitle, selection: $selection) {
                ForEach(options) { option in
                    if let symbol = option.systemImage {
                        Label(option.title, systemImage: symbol).tag(option.value)
                    } else {
                        Text(option.title).tag(option.value)
                    }
                }
            }
            .pickerStyle(.segmented)
        } else {
            legacy
        }
        #else
        legacy
        #endif
    }

    private var legacy: some View {
        LegacyPrismSegment(selection: $selection, options: options, accessibilityTitle: accessibilityTitle)
    }
}

private struct LegacyPrismSegment<Value: Hashable>: View {
    @Binding var selection: Value
    let options: [SlidingSegmentedControl<Value>.Option]
    let accessibilityTitle: String
    @State private var interaction: SelectionInteraction<Value>
    @State private var slot: CGFloat?
    @State private var width: CGFloat = 0
    @Environment(\.layoutDirection) private var direction
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.isEnabled) private var isEnabled
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    init(selection: Binding<Value>, options: [SlidingSegmentedControl<Value>.Option], accessibilityTitle: String) {
        _selection = selection
        _interaction = State(initialValue: SelectionInteraction(committed: selection.wrappedValue))
        self.options = options
        self.accessibilityTitle = accessibilityTitle
    }

    private var available: Bool { isEnabled && scenePhase == .active }
    private var animation: Animation { PrismMotion.animation(.selection, reduceMotion: reduceMotion) }

    var body: some View {
        HStack(spacing: 0) {
            ForEach(options) { option in
                let selected = option.value == interaction.displayed
                HStack(spacing: Space.x1 + 2) {
                    if let symbol = option.systemImage { Image(systemName: symbol) }
                    Text(option.title).lineLimit(1).minimumScaleFactor(0.75)
                }
                .font(TypeScale.subheadline.weight(.semibold))
                .foregroundStyle(selected ? Prism.ink : Prism.ink2)
                .padding(.horizontal, Space.x2)
                .frame(maxWidth: .infinity, minHeight: 44)
                .background {
                    if reduceMotion {
                        PrismLens().opacity(selected ? 1 : 0).animation(animation, value: selected)
                    }
                }
            }
        }
        .background(alignment: .leading) {
            if !reduceMotion, let selectedIndex = options.firstIndex(where: { $0.value == interaction.displayed }) {
                GeometryReader { proxy in
                    let segment = proxy.size.width / CGFloat(options.count)
                    PrismLens(lifted: interaction.isDragging)
                        .frame(width: segment, height: proxy.size.height)
                        .offset(x: (direction == .rightToLeft ? -1 : 1) * segment * (slot ?? CGFloat(selectedIndex)))
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
                .allowsHitTesting(false)
            }
        }
        .background(GeometryReader { proxy in
            Color.clear.onAppear { width = proxy.size.width }
                .onChange(of: proxy.size.width) { width = $0 }
        })
        .overlay {
            if available && !options.isEmpty {
                SegmentGestureLayer(onTap: { x in
                    if let index = index(at: x) { commit(index) }
                }, onScrub: scrub, onDragEnd: { x, velocity in
                    if let index = index(at: x) { commit(index, dragVelocity: velocity) }
                    else { cancel() }
                })
                .accessibilityHidden(true)
            }
        }
        .padding(Space.x1)
        .prismGlass(in: Capsule())
        .opacity(isEnabled ? 1 : 0.5)
        .onChange(of: selection) { value in
            guard interaction.committed != value else { return }
            withAnimation(animation) { interaction.synchronize(to: value); slot = nil }
        }
        .onChange(of: available) { if !$0 { cancel() } }
        .onChange(of: options.map(\.value)) { _ in cancel() }
        .onChange(of: reduceMotion) { _ in cancel() }
        .onDisappear { interaction.cancel(); slot = nil }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(accessibilityTitle)
        .accessibilityValue(options.first { $0.value == selection }?.title ?? "")
        .accessibilityAdjustableAction { adjustment in
            guard available, let index = options.firstIndex(where: { $0.value == selection }) else { return }
            switch adjustment {
            case .increment: if index + 1 < options.count { commit(index + 1) }
            case .decrement: if index > 0 { commit(index - 1) }
            @unknown default: break
            }
        }
    }

    private func rawSlot(at x: CGFloat) -> CGFloat? {
        guard available, !options.isEmpty, width > 0, x.isFinite else { return nil }
        let logicalX = direction == .rightToLeft ? width - x : x
        return min(CGFloat(options.count), max(0, logicalX / width * CGFloat(options.count)))
    }

    private func index(at x: CGFloat) -> Int? {
        rawSlot(at: x).map { min(Int($0), options.count - 1) }
    }

    private func scrub(_ phase: SegmentGestureLayer.Phase, x: CGFloat) {
        guard phase == .changed, let raw = rawSlot(at: x) else { cancel(); return }
        let value = options[min(Int(raw), options.count - 1)].value
        let position = min(CGFloat(options.count - 1), max(0, raw - 0.5))
        if !interaction.isDragging {
            withAnimation(animation) {
                interaction.begin(at: value)
                slot = reduceMotion ? nil : position
            }
        } else {
            var tracking = Transaction()
            tracking.disablesAnimations = !reduceMotion
            withTransaction(tracking) {
                interaction.move(to: value)
                slot = reduceMotion ? nil : position
            }
        }
    }

    private func commit(_ index: Int, dragVelocity: CGFloat? = nil) {
        guard available, options.indices.contains(index),
              dragVelocity == nil || interaction.isDragging else { return }
        let target = options[index].value
        let settle: Animation
        if let slot, let dragVelocity, width > 0 {
            let velocity = (direction == .rightToLeft ? -dragVelocity : dragVelocity) * CGFloat(options.count) / width
            settle = PrismMotion.selectionRelease(velocity: velocity, distance: CGFloat(index) - slot, reduceMotion: reduceMotion)
        } else {
            settle = animation
        }
        let changed = withAnimation(settle) {
            let changed = dragVelocity == nil ? interaction.activate(target) : interaction.finish(at: target)
            slot = nil
            if changed { selection = target }
            return changed
        }
        if changed { Haptics.selection() }
    }

    private func cancel() {
        withAnimation(animation) { interaction.cancel(); slot = nil }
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
    enum Phase: Equatable { case changed, ended, cancelled }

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
            case .began, .changed: layer.onScrub(.changed, x)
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

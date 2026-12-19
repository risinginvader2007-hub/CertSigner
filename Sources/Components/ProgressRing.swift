import SwiftUI

/// Measured progress where there is no instrument: a thin line that fills with ink.
struct ProgressBar: View {
    var progress: Double
    /// The signal for a transfer that stopped. `nil` is ink.
    var color: Color? = nil
    /// The caller already animates the value.
    var interpolated = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private var fraction: Double { progress.isFinite ? min(1, max(0, progress)) : 0 }

    var body: some View {
        GeometryReader { proxy in
            Capsule().fill(Prism.unlit)
            Capsule()
                .fill(color ?? Prism.ink)
                .frame(width: proxy.size.width * fraction)
                .animation(interpolated ? nil : PrismMotion.animation(.progress, reduceMotion: reduceMotion), value: fraction)
        }
        .frame(height: 4)
        .accessibilityElement()
        .accessibilityLabel("Progress")
        .accessibilityValue("\(Int(fraction * 100)) percent")
    }
}

/// Work with no measure: a light travels the line instead of pretending to fill it.
struct PrismWaitingBar: View {
    var body: some View {
        GeometryReader { geometry in
            PrismProgressFrames(turning: true) { _, turn in
                let position = 0.5 - 0.5 * cos(turn * 2 * Double.pi)
                ZStack(alignment: .leading) {
                    Capsule().fill(Prism.unlit)
                    Capsule().fill(Prism.ink)
                        .frame(width: geometry.size.width * 0.34)
                        .offset(x: geometry.size.width * 0.66 * CGFloat(position))
                }
            }
        }
        .frame(height: 4)
        .accessibilityElement()
        .accessibilityLabel("In progress")
    }
}

/// Shares a monotonic clock across surfaces. Only the moving mark redraws at display cadence.
@MainActor
struct PrismProgressFrames<Content: View>: View {
    let curve: ProgressCurve?
    let turning: Bool
    private let content: (Double, Double) -> Content

    init(curve: ProgressCurve? = nil, turning: Bool = false,
         @ViewBuilder content: @escaping (Double, Double) -> Content) {
        self.curve = curve
        self.turning = turning
        self.content = content
    }

    @Environment(\.scenePhase) private var scene
    @Environment(\.tabVisible) private var activeTab
    @Environment(\.accessibilityReduceMotion) private var reduced
    @ObservedObject private var power = PowerMonitor.shared
    @State private var visible = true
    @State private var onscreen = true
    @State private var finished: TimeInterval?
    @State private var settledFloor = 0.0

    private var animated: Bool { visible && onscreen && activeTab && scene == .active && !reduced && !power.lowPower }

    var body: some View {
        let deadline = curve?.deadline
        let settling = deadline.map { $0 != finished && $0 > ProcessInfo.processInfo.systemUptime } ?? false
        let live = animated && (turning || settling)
        let mark = TimelineView(.animation(paused: !live)) { _ in
            let now = ProcessInfo.processInfo.systemUptime
            let target = curve?.target ?? 0
            let pose = curve?.pose(at: now).fraction ?? target
            let fraction = live ? min(target, max(settledFloor, pose)) : target
            let turn = live && turning ? (now / PrismMotion.indeterminatePeriod).truncatingRemainder(dividingBy: 1) : 0
            content(fraction, turn)
                .transaction { $0.animation = nil }
        }
        mark
        .onScrollVisibilityChange(threshold: 0.05) { onscreen = $0 }
        .onAppear { visible = true }
        .onDisappear { visible = false }
        .onChange(of: animated) { _, _ in settledFloor = curve?.target ?? 0 }
        .task(id: animated ? deadline : nil) {
            guard animated, let deadline else { return }
            let remaining = max(0, deadline - ProcessInfo.processInfo.systemUptime)
            do { try await Task.sleep(nanoseconds: UInt64(remaining * 1_000_000_000)) }
            catch { return }
            if !Task.isCancelled { finished = deadline }
        }
    }
}

struct StageCheck: View {
    let state: PrismCheck.Kind
    var size: CGFloat = 24
    @Environment(\.accessibilityReduceMotion) private var reduced

    var body: some View {
        ZStack {
            PrismCheck(state: state, size: size)
                .id(state)
                .transition(reduced ? .opacity : .scale(scale: 0.75).combined(with: .opacity))
        }
        .animation(PrismMotion.animation(.success, reduceMotion: reduced), value: state)
        .accessibilityHidden(true)
    }
}

/// What is done, what is being done and what is left, one under the other. Only a step that is measured
/// has a bar.
struct PrismSteps: View {
    let steps: [String]
    /// Everything before it is done. As many as there are steps: all of it.
    let current: Int
    /// How far the current step is, when that is known.
    var curve: ProgressCurve?
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            ForEach(Array(steps.enumerated()), id: \.offset) { index, step in
                HStack(spacing: 14) {
                    StageCheck(state: index < current ? .ok : index == current ? .now : .wait)
                    Text(step)
                        .prismText(.row)
                        .fontWeight(.medium)
                        .monospacedDigit()
                        .foregroundStyle(index == current ? Prism.ink : Prism.ink2)
                        .contentTransition(.opacity)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .padding(.vertical, 12)
                .frame(minHeight: 50)
                .accessibilityElement(children: .combine)
                .accessibilityValue(index < current ? "Done" : index == current ? "Now" : "Not yet")
                .accessibilityAddTraits(index == current ? .updatesFrequently : [])
                if index == current, let curve {
                    PrismProgressFrames(curve: curve) { fraction, _ in ProgressBar(progress: fraction, interpolated: true) }
                        .padding(.leading, 38)
                        .padding(.bottom, Space.x3)
                        .transition(.opacity)
                }
            }
        }
        .padding(.horizontal, 18)
        .padding(.vertical, 6)
        .frame(maxWidth: .infinity, alignment: .leading)
        .prismTile()
        .animation(PrismMotion.animation(.sheetContent, reduceMotion: reduceMotion), value: current)
    }
}

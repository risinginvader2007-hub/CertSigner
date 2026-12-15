import SwiftUI

/// Measured progress where there is no dial: a thin line that fills with the accent.
struct ProgressBar: View {
    var progress: Double
    /// Red for a transfer that stopped. `nil` is the accent.
    var color: Color? = nil
    /// The caller already animates the value.
    var interpolated = false
    @Environment(\.prismAccent) private var accent
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private var fraction: Double { progress.isFinite ? min(1, max(0, progress)) : 0 }

    var body: some View {
        GeometryReader { proxy in
            Capsule().fill(Prism.track)
            Capsule()
                .fill(color.map { AnyShapeStyle($0) }
                      ?? AnyShapeStyle(LinearGradient(colors: accent.gradient, startPoint: .leading, endPoint: .trailing)))
                .frame(width: proxy.size.width * fraction)
                .animation(interpolated ? nil : PrismMotion.animation(.progress, reduceMotion: reduceMotion), value: fraction)
        }
        .frame(height: 3)
        .accessibilityElement()
        .accessibilityLabel("Progress")
        .accessibilityValue("\(Int(fraction * 100)) percent")
    }
}

/// Work with no measure: a light travels the line instead of pretending to fill it.
struct PrismWaitingBar: View {
    /// On a cover the line is pale.
    var onCover = false
    @Environment(\.prismAccent) private var accent

    var body: some View {
        GeometryReader { geometry in
            PrismProgressFrames(turning: true) { _, turn in
                let position = 0.5 - 0.5 * cos(turn * 2 * Double.pi)
                ZStack(alignment: .leading) {
                    Capsule().fill(onCover ? Color.white.opacity(0.28) : Prism.track)
                    Capsule().fill(onCover ? Prism.coverKey : accent.fill)
                        .frame(width: geometry.size.width * 0.34)
                        .offset(x: geometry.size.width * 0.66 * CGFloat(position))
                }
            }
        }
        .frame(height: 3)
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
        let mark = TimelineView(.animation(minimumInterval: 1 / 60, paused: !live)) { _ in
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
    var size: CGFloat = 22
    @Environment(\.accessibilityReduceMotion) private var reduced

    var body: some View {
        ZStack {
            if state == .now {
                PrismProgressFrames(turning: true) { _, turn in
                    PrismCheck(state: .now, size: size).rotationEffect(.degrees(turn * 360))
                }
            } else {
                PrismCheck(state: state, size: size)
                    .id(state)
                    .transition(reduced ? .opacity : .scale(scale: 0.75).combined(with: .opacity))
            }
        }
        .animation(PrismMotion.animation(.success, reduceMotion: reduced), value: state)
        .accessibilityHidden(true)
    }
}

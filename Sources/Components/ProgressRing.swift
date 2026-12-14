import SwiftUI

/// Prism determinate ring (downloads, small progress): a recessed well track with the spectral
/// light arc. Spectral colour is earned here: progress is light leaving the glass.
struct ProgressRing: View {
    var progress: Double
    var lineWidth: CGFloat = 10
    /// A status colour replaces the spectrum (e.g. a failed transfer).
    var color: Color? = nil
    var showsPercentage: Bool = true
    var interpolated = false

    private var clamped: Double { min(max(progress, 0), 1) }

    var body: some View {
        ZStack {
            Circle()
                .stroke(Prism.well, lineWidth: lineWidth)
                .overlay(Circle().stroke(Prism.line, lineWidth: 0.5).padding(lineWidth / 2))
            Circle()
                .trim(from: 0, to: CGFloat(max(clamped, 0.001)))
                .stroke(arcStyle, style: StrokeStyle(lineWidth: lineWidth, lineCap: .round))
                .rotationEffect(.degrees(-90))
                .animation(interpolated ? nil : .linear(duration: 0.25), value: clamped)
            if showsPercentage {
                Text("\(Int(clamped * 100))%")
                    .font(.system(.title2, design: .default).weight(.light))
                    .monospacedDigit()
                    .foregroundStyle(Prism.ink)
                    .transaction { $0.animation = nil }
            }
        }
        .accessibilityElement()
        .accessibilityLabel("Progress")
        .accessibilityValue("\(Int(clamped * 100)) percent")
    }

    private var arcStyle: AnyShapeStyle {
        if let color { return AnyShapeStyle(color) }
        return AnyShapeStyle(AngularGradient(colors: Prism.spectrum, center: .center,
                                             startAngle: .degrees(0), endAngle: .degrees(360 * max(clamped, 0.01))))
    }
}

/// Prism progress bar: a 6 pt recessed well, the spectral fill with a top sheen and a white bead
/// at its head.
struct ProgressBar: View {
    var progress: Double
    var height: CGFloat = 6
    var interpolated = false
    var color: Color? = nil

    var body: some View {
        GeometryReader { geo in
            let fraction = CGFloat(min(max(progress, 0), 1))
            let width = max(height, geo.size.width * fraction)
            ZStack(alignment: .leading) {
                Capsule().fill(Prism.well)
                    .overlay(Capsule().strokeBorder(Prism.line, lineWidth: 0.5))
                Capsule()
                    .fill(color.map { AnyShapeStyle($0) }
                          ?? AnyShapeStyle(LinearGradient(colors: Prism.spectrum, startPoint: .leading, endPoint: .trailing)))
                    .overlay(Capsule().fill(LinearGradient(colors: [.white.opacity(0.55), .clear],
                                                           startPoint: .top, endPoint: .center)))
                    .shadow(color: Prism.rgb(0x788CFF).opacity(color == nil ? 0.45 : 0), radius: 5)
                    .frame(width: width)
                if fraction > 0.01 && fraction < 0.999 {
                    Circle()
                        .fill(.white)
                        .frame(width: height + 4, height: height + 4)
                        .shadow(color: Prism.rgb(0xAA96FF).opacity(0.8), radius: 4)
                        .overlay(Circle().strokeBorder(Prism.rgb(0x1E2860).opacity(0.2), lineWidth: 0.5))
                        .offset(x: width - (height + 4) / 2 - 1)
                }
            }
            .animation(interpolated ? nil : .linear(duration: 0.25), value: progress)
        }
        .frame(height: height + 4)
        .accessibilityElement()
        .accessibilityLabel("Progress")
        .accessibilityValue("\(Int(min(max(progress, 0), 1) * 100)) percent")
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
    @Environment(\.auroraActive) private var activeTab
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
        Group {
            if #available(iOS 18, *) {
                mark.onScrollVisibilityChange(threshold: 0.05) { onscreen = $0 }
            } else {
                mark
            }
        }
        .onAppear { visible = true }
        .onDisappear { visible = false }
        .onChange(of: animated) { _ in settledFloor = curve?.target ?? 0 }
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

/// A short travelling highlight signals unknown work without implying a full or empty transfer.
struct PrismWaitingBar: View {
    var body: some View {
        GeometryReader { geometry in
            PrismProgressFrames(turning: true) { _, turn in
                let position = 0.5 - 0.5 * cos(turn * 2 * Double.pi)
                Capsule().fill(Prism.well)
                    .overlay(alignment: .leading) {
                        Capsule().fill(LinearGradient(colors: Prism.spectrum, startPoint: .leading, endPoint: .trailing))
                            .frame(width: geometry.size.width * 0.28)
                            .offset(x: geometry.size.width * 0.72 * CGFloat(position))
                    }
                    .frame(height: 6)
            }
            .frame(height: 10)
        }
        .frame(height: 10)
        .accessibilityElement()
        .accessibilityLabel("In progress")
    }
}

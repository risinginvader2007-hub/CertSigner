import SwiftUI

/// The app icon, well, spectrum and progress geometry can be supplied by the approved component.
@MainActor
struct PrismSigningInstrument<AppIcon: View, OpticalWell: View>: View {
    @ObservedObject var session: SigningMotionSession
    var context: MotionContext
    var spectrum: [Color]
    var title: String
    var status: String
    let appIcon: AppIcon
    let opticalWell: OpticalWell

    @ScaledMetric(relativeTo: .largeTitle) private var readoutSize: CGFloat = 60
    @Environment(\.colorSchemeContrast) private var contrast
    @State private var sleptDeadline: TimeInterval?

    private var deadline: TimeInterval? {
        session.snapshot.deadline(in: context)
    }

    private var live: Bool {
        session.snapshot.presentation.runsIndeterminateTrack(in: context)
            || deadline.map { $0 != sleptDeadline && $0 > ProcessInfo.processInfo.systemUptime } == true
    }

    var body: some View {
        let snapshot = session.snapshot
        let cutoff = deadline
        VStack(spacing: 14) {
            TimelineView(.animation(paused: !live)) { _ in
                let now = ProcessInfo.processInfo.systemUptime
                let frame = snapshot.frame(at: now, in: context)
                let opacity = snapshot.retryOpacity(at: now, in: context)
                VStack(spacing: 14) {
                    ZStack {
                        if opacity > 0, let outgoing = snapshot.outgoing {
                            PrismArc(frame: outgoing, spectrum: spectrum)
                                .opacity(opacity)
                        }
                        PrismArc(frame: frame, spectrum: spectrum)
                            .opacity(1 - opacity)
                        appIcon
                            .frame(maxWidth: .infinity, maxHeight: .infinity)
                            .accessibilityHidden(true)
                    }
                    .aspectRatio(1, contentMode: .fit)
                    .frame(maxWidth: 310)
                    .overlay(alignment: .center) {
                        if frame.badge {
                            Image(systemName: "checkmark.circle.fill")
                                .font(.title)
                                .symbolRenderingMode(.palette)
                                .foregroundStyle(.white, Color.green)
                                .offset(x: 37, y: 35)
                                .transition(.opacity)
                                .accessibilityHidden(true)
                        }
                    }
                    .animation(PrismMotion.animation(.success, reduceMotion: context.reduceMotion), value: frame.badge)
                    Text(title).font(.title2.weight(.semibold))
                    ZStack {
                        if opacity > 0, let outgoing = snapshot.outgoing {
                            readout(outgoing.fraction).opacity(opacity)
                        }
                        readout(frame.fraction).opacity(1 - opacity)
                    }
                    .animation(PrismMotion.animation(.failure, reduceMotion: true), value: frame.fraction == nil)
                }
            }
            .background(alignment: .top) {
                PrismDial(opticalWell: opticalWell, strongerContrast: contrast == .increased)
                    .aspectRatio(1, contentMode: .fit)
                    .frame(maxWidth: 310)
                    .allowsHitTesting(false)
            }
            .accessibilityHidden(true)
            Text(status)
                .font(.callout)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(title)
        .accessibilityValue(accessibilityStatus(snapshot.presentation))
        .task(id: cutoff) {
            guard let cutoff else { return }
            let delay = max(0, cutoff - ProcessInfo.processInfo.systemUptime)
            do {
                try await Task.sleep(nanoseconds: UInt64(delay * 1_000_000_000))
            } catch { return }
            guard !Task.isCancelled else { return }
            sleptDeadline = cutoff
        }
    }

    @ViewBuilder
    private func readout(_ fraction: Double?) -> some View {
        if let fraction {
            let percent = Int((fraction * 100).rounded(.down))
            (Text(percent.formatted())
                .font(.system(size: readoutSize, weight: .light))
                .monospacedDigit()
             + Text("%").font(.title2).foregroundColor(.secondary))
                .lineLimit(1)
                .minimumScaleFactor(0.55)
        } else {
            Text("—")
                .font(.system(size: readoutSize, weight: .light))
                .accessibilityHidden(true)
        }
    }

    private func accessibilityStatus(_ presentation: SigningPresentation) -> String {
        guard !presentation.phase.isTerminal, let sample = presentation.measuredFraction else { return status }
        return status + ", " + sample.formatted(.percent.precision(.fractionLength(0)))
    }
}

private struct PrismDial<OpticalWell: View>: View {
    let opticalWell: OpticalWell
    let strongerContrast: Bool
    private static var tickCount: Int { 60 }

    var body: some View {
        GeometryReader { proxy in
            let width = min(proxy.size.width, proxy.size.height)
            ZStack {
                opticalWell
                    .clipShape(Circle())
                    .frame(width: width * 0.70, height: width * 0.70)
                Circle()
                    .strokeBorder(Color.primary.opacity(strongerContrast ? 0.35 : 0.12), lineWidth: 11)
                    .padding(width * 0.065)
                Canvas { context, size in
                    let center = CGPoint(x: size.width / 2, y: size.height / 2)
                    let radius = min(size.width, size.height) * 0.48
                    var major = Path()
                    var minor = Path()
                    for tick in 0..<Self.tickCount {
                        let angle = Double(tick) * 2 * .pi / Double(Self.tickCount)
                        if tick.isMultiple(of: 5) {
                            addTick(to: &major, center: center, radius: radius, length: 6, angle: angle)
                        } else {
                            addTick(to: &minor, center: center, radius: radius, length: 3, angle: angle)
                        }
                    }
                    context.stroke(major, with: .color(.primary.opacity(strongerContrast ? 0.64 : 0.32)), style: StrokeStyle(lineWidth: 1.25, lineCap: .round))
                    context.stroke(minor, with: .color(.secondary.opacity(strongerContrast ? 0.60 : 0.24)), style: StrokeStyle(lineWidth: 0.75, lineCap: .round))
                }
            }
        }
    }

    private func addTick(to path: inout Path, center: CGPoint, radius: CGFloat, length: CGFloat, angle: Double) {
        let x = CGFloat(cos(angle))
        let y = CGFloat(sin(angle))
        path.move(to: CGPoint(x: center.x + (radius - length) * x, y: center.y + (radius - length) * y))
        path.addLine(to: CGPoint(x: center.x + radius * x, y: center.y + radius * y))
    }
}

private struct PrismArc: View {
    let frame: SigningMotionFrame
    let spectrum: [Color]

    var body: some View {
        GeometryReader { proxy in
            let width = min(proxy.size.width, proxy.size.height)
            let inset = width * 0.065 + 5.5
            let radius = max(0, width / 2 - inset)
            let isComet = frame.comet != nil
            let progress = frame.fraction ?? (isComet ? 0.11 : 0)
            let rotation = (frame.comet ?? 0) * 360 - 90
            let colors = frame.failed ? [.pink, .red] : sanitizedColors
            ZStack {
                if progress > 0 {
                    Circle()
                        .trim(from: 0, to: CGFloat(progress))
                        .stroke(AngularGradient(colors: colors, center: .center), style: StrokeStyle(lineWidth: 11, lineCap: .round))
                    Circle()
                        .trim(from: 0, to: CGFloat(progress))
                        .stroke(.white.opacity(0.55), style: StrokeStyle(lineWidth: 1.5, lineCap: .round))
                    if progress < 1 {
                        let angle = progress * 2 * .pi
                        Circle().fill(.white)
                            .frame(width: 12, height: 12)
                            .shadow(color: colors.last ?? .white, radius: 5)
                            .offset(x: radius * CGFloat(cos(angle)), y: radius * CGFloat(sin(angle)))
                    }
                }
            }
            .frame(width: max(0, radius * 2), height: max(0, radius * 2))
            .rotationEffect(.degrees(rotation))
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .overlay {
                if let sweep = frame.sweep {
                    Circle()
                        .trim(from: 0, to: 0.08)
                        .stroke(.white.opacity(0.7 * sin(sweep * .pi)), style: StrokeStyle(lineWidth: 3, lineCap: .round))
                        .frame(width: max(0, radius * 2), height: max(0, radius * 2))
                        .rotationEffect(.degrees(sweep * 360 - 90))
                }
            }
            .allowsHitTesting(false)
        }
    }

    private var sanitizedColors: [Color] { spectrum.count >= 2 ? spectrum : [.pink, .purple] }
}

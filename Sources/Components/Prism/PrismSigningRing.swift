import SwiftUI

/// The large spectral signing instrument (Prism visual, Codex motion). Everything that moves comes
/// from `SigningMotionSession`: the arc, bead and readout follow one bounded curve of real samples,
/// an unmeasured stage shows the indeterminate comet, and success (closed ring, one sweep, badge)
/// needs a committed result. The ring reaching its end never means success on its own.
@MainActor
struct PrismSigningRing<Icon: View>: View {
    @ObservedObject var session: SigningMotionSession
    var context: MotionContext
    let title: String
    let status: String
    var queuedRetry = false
    @ViewBuilder var icon: () -> Icon

    @ScaledMetric(relativeTo: .largeTitle) private var readoutSize: CGFloat = 64
    @Environment(\.colorScheme) private var scheme
    @Environment(\.colorSchemeContrast) private var contrast
    @State private var sleptDeadline: TimeInterval?

    private var deadline: TimeInterval? { session.snapshot.deadline(in: context) }

    /// The timeline runs only while real work runs or a bounded transition is still settling.
    private var live: Bool {
        session.snapshot.presentation.runsIndeterminateTrack(in: context)
            || deadline.map { $0 != sleptDeadline && $0 > ProcessInfo.processInfo.systemUptime } == true
    }

    var body: some View {
        let snapshot = session.snapshot
        let cutoff = deadline
        let description = statusText(snapshot.presentation)
        TimelineView(.animation(paused: !live)) { _ in
            let now = ProcessInfo.processInfo.systemUptime
            let frame = snapshot.frame(at: now, in: context)
            let fade = snapshot.retryOpacity(at: now, in: context)
            VStack(spacing: Space.x4) {
                ZStack {
                    Color.clear
                    if fade > 0, let outgoing = snapshot.outgoing {
                        PrismRingArc(frame: outgoing).opacity(fade)
                    }
                    PrismRingArc(frame: frame).opacity(1 - fade)
                    icon()
                        .overlay(alignment: .bottomTrailing) {
                            if frame.badge {
                                Image(systemName: "checkmark")
                                    .font(.body.weight(.bold))
                                    .foregroundStyle(.white)
                                    .frame(width: 38, height: 38)
                                    .background(Circle().fill(Prism.ok))
                                    .overlay(Circle().strokeBorder(Prism.groundSolid, lineWidth: 3))
                                    .offset(x: 14, y: 14)
                                    .transition(context.reduceMotion ? AnyTransition.opacity : AnyTransition.scale(scale: 0.4).combined(with: .opacity))
                            }
                        }
                        .animation(PrismMotion.animation(.success, reduceMotion: context.reduceMotion), value: frame.badge)
                }
                .frame(maxWidth: 300)
                .aspectRatio(1, contentMode: .fit)
                .accessibilityHidden(true)

                Text(title)
                    .font(Prism.Typeface.title2)
                    .foregroundStyle(Prism.ink)
                    .multilineTextAlignment(.center)
                    .fixedSize(horizontal: false, vertical: true)
                ZStack {
                    readout(queuedRetry ? nil : frame.fraction).opacity(1 - fade)
                }
                .animation(.easeInOut(duration: PrismMotion.retryFade), value: queuedRetry)
                Text(description)
                    .font(Prism.Typeface.body)
                    .foregroundStyle(Prism.ink2)
                    .multilineTextAlignment(.center)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .background(alignment: .top) {
            PrismDialFace(dark: scheme == .dark, strong: contrast == .increased)
                .equatable()
                .aspectRatio(1, contentMode: .fit)
                .frame(maxWidth: 300)
                .allowsHitTesting(false)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(title)
        .accessibilityValue(accessibilityValue(snapshot.presentation))
        .task(id: cutoff) {
            guard let cutoff else { return }
            let delay = max(0, cutoff - ProcessInfo.processInfo.systemUptime)
            do { try await Task.sleep(nanoseconds: UInt64(delay * 1_000_000_000)) } catch { return }
            guard !Task.isCancelled else { return }
            sleptDeadline = cutoff
        }
    }

    @ViewBuilder
    private func readout(_ fraction: Double?) -> some View {
        if let fraction {
            HStack(alignment: .firstTextBaseline, spacing: 2) {
                Text("\(Int((fraction * 100).rounded(.down)))")
                    .font(.system(size: readoutSize, weight: .light))
                    .monospacedDigit()
                    .tracking(-2.2)
                Text("%")
                    .font(Prism.Typeface.title2.weight(.light))
                    .foregroundStyle(Prism.ink2)
            }
            .foregroundStyle(Prism.ink)
            .lineLimit(1)
            .minimumScaleFactor(0.55)
        } else {
            // Unmeasured work: no invented percentage.
            Text("—")
                .font(.system(size: readoutSize, weight: .light))
                .foregroundStyle(Prism.ink4)
        }
    }

    private func accessibilityValue(_ presentation: SigningPresentation) -> String {
        let description = statusText(presentation)
        guard !queuedRetry, !presentation.phase.isTerminal, let sample = presentation.measuredFraction else { return description }
        return description + ", " + sample.formatted(.percent.precision(.fractionLength(0)))
    }

    private func statusText(_ presentation: SigningPresentation) -> String {
        if queuedRetry { return status }
        if case .waiting = presentation.phase { return "Waiting for the signer…" }
        return status
    }
}

/// Static parts of the instrument: tick bezel, recessed track and the optical well. Drawn once.
private struct PrismDialFace: View, Equatable {
    let dark: Bool
    let strong: Bool

    var body: some View {
        GeometryReader { proxy in
            let side = min(proxy.size.width, proxy.size.height)
            ZStack {
                Canvas { context, size in
                    let center = CGPoint(x: size.width / 2, y: size.height / 2)
                    let radius = min(size.width, size.height) / 2
                    var major = Path(), minor = Path()
                    for tick in 0..<60 {
                        let angle = Double(tick) / 60 * 2 * .pi - .pi / 2
                        let length: CGFloat = tick.isMultiple(of: 5) ? 9 : 5
                        let dx = CGFloat(cos(angle)), dy = CGFloat(sin(angle))
                        var path = tick.isMultiple(of: 5) ? major : minor
                        path.move(to: CGPoint(x: center.x + (radius - length) * dx, y: center.y + (radius - length) * dy))
                        path.addLine(to: CGPoint(x: center.x + radius * dx, y: center.y + radius * dy))
                        if tick.isMultiple(of: 5) { major = path } else { minor = path }
                    }
                    let ink = dark ? Color.white : Prism.rgb(0x0B1020)
                    context.stroke(major, with: .color(ink.opacity(strong ? 0.7 : 0.34)), style: StrokeStyle(lineWidth: 1.4, lineCap: .round))
                    context.stroke(minor, with: .color(ink.opacity(strong ? 0.5 : 0.18)), style: StrokeStyle(lineWidth: 1, lineCap: .round))
                }
                // Recessed track.
                Circle()
                    .stroke(dark ? Color.white.opacity(strong ? 0.22 : 0.08) : Prism.rgb(0x0B1020).opacity(strong ? 0.2 : 0.06),
                            lineWidth: PrismRingArc.lineWidth + 4)
                    .padding(side * PrismRingArc.inset)
                // Optical well behind the icon.
                Circle()
                    .fill(RadialGradient(colors: dark ? [Prism.rgb(0x2A2E40), Prism.rgb(0x14161F)]
                                                      : [Prism.rgb(0xF2F6FF), Prism.rgb(0xE7EAF3)],
                                         center: .init(x: 0.42, y: 0.32), startRadius: 0, endRadius: side * 0.42))
                    .overlay(PrismRim(shape: Circle()))
                    .padding(side * 0.18)
            }
        }
        .drawingGroup()
    }
}

/// The moving parts: spectral arc with a light core and bead, the comet, the completion sweep.
private struct PrismRingArc: View {
    let frame: SigningMotionFrame
    static let lineWidth: CGFloat = 12
    static let inset: CGFloat = 0.085

    var body: some View {
        GeometryReader { proxy in
            let side = min(proxy.size.width, proxy.size.height)
            let radius = max(0, side / 2 - side * Self.inset - Self.lineWidth / 2 - 2)
            let isComet = frame.comet != nil
            let length = frame.fraction ?? (isComet ? 0.14 : 0)
            let rotation = (frame.comet ?? 0) * 360 - 90
            let colors: [Color] = frame.failed ? [Prism.bad.opacity(0.7), Prism.bad] : Prism.spectrumLoop
            ZStack {
                if length > 0 {
                    Circle()
                        .trim(from: 0, to: CGFloat(length))
                        .stroke(AngularGradient(colors: colors, center: .center),
                                style: StrokeStyle(lineWidth: Self.lineWidth, lineCap: .round))
                    Circle()
                        .trim(from: 0, to: CGFloat(length))
                        .stroke(.white.opacity(0.55), style: StrokeStyle(lineWidth: 1.5, lineCap: .round))
                    if length < 1 {
                        let angle = length * 2 * .pi
                        Circle().fill(.white)
                            .frame(width: 14, height: 14)
                            .shadow(color: .black.opacity(0.25), radius: 3, y: 1)
                            .offset(x: radius * CGFloat(cos(angle)), y: radius * CGFloat(sin(angle)))
                    }
                }
                if let sweep = frame.sweep {
                    Circle()
                        .trim(from: 0, to: 0.08)
                        .stroke(.white.opacity(0.8 * sin(sweep * .pi)), style: StrokeStyle(lineWidth: 4, lineCap: .round))
                        .rotationEffect(.degrees(sweep * 360))
                }
            }
            .frame(width: radius * 2, height: radius * 2)
            .rotationEffect(.degrees(rotation))
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .allowsHitTesting(false)
    }
}

// MARK: - Production adapter

/// Feeds a live `SigningJob` into a `SigningMotionSession` as ordered, attempt-scoped events.
/// The job's zsign stage is estimated, so it goes in as indeterminate; success is only the
/// committed signed app. The queue's terminal toast owns feedback; the session plays none.
@MainActor
final class SigningJobMotion: ObservableObject {
    static let stallInterval: TimeInterval = 2
    let session: SigningMotionSession
    private var observedAttempt: SigningJob
    private var sequence: UInt64 = 0
    private var lastEvent: SigningPresentation.Event?

    init(job: SigningJob) {
        observedAttempt = job
        session = SigningMotionSession(attempt: job.attemptID)
    }

    func replaceAttempt(with job: SigningJob, context: MotionContext) {
        guard observedAttempt.attemptID != job.attemptID else { return }
        // If SwiftUI coalesced the previous terminal update with the replacement, apply it
        // silently first. The new attempt can then cross-fade from that settled result.
        var detached = context
        detached.isVisible = false
        let now = ProcessInfo.processInfo.systemUptime
        sync(observedAttempt, context: detached, now: now)
        session.beginAttempt(job.attemptID, at: now, in: context)
        observedAttempt = job
        sequence = 0
        lastEvent = nil
        sync(job, context: context, now: now)
    }

    /// Brings the presentation to the job's current state. `visible` false (first sync when a
    /// screen opens) applies it silently: a finished attempt shows settled, without replaying.
    func sync(_ job: SigningJob, context: MotionContext, now: TimeInterval = ProcessInfo.processInfo.systemUptime) {
        guard session.snapshot.presentation.attempt == job.attemptID else { return }
        let event: SigningPresentation.Event
        if job.result == .success, let signed = job.signedApp {
            event = .committed(CommittedSigningResult(signedAppID: signed.id))
        } else if job.result == .failure {
            event = .failed(job.errorMessage ?? "Signing failed.")
        } else {
            let stage: SigningPresentation.Stage
            switch job.step {
            case .signing?: stage = .signing
            case .packaging?: stage = .packaging
            default: stage = .preparing
            }
            if job.isProgressEstimated, let last = job.lastSignerActivity, now - last >= Self.stallInterval,
               session.snapshot.presentation.phase.stage == .signing {
                event = .waiting
            } else {
                event = .progress(stage, job.isProgressEstimated ? .indeterminate : .measured(job.progress))
            }
        }
        guard event != lastEvent else { return }
        lastEvent = event
        sequence += 1
        session.receive(.init(attempt: job.attemptID, sequence: sequence, event: event),
                        at: now, in: context, hapticsEnabled: false)
    }
}

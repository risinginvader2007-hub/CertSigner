import SwiftUI

struct SigningMotionFrame: Equatable {
    var fraction: Double?
    var comet: Double? = nil
    var sweep: Double? = nil
    var badge = false
    var failed = false
}

/// Owned above the signing presentation so dismiss/reopen keeps the attempt and its consumed feedback.
@MainActor
final class SigningMotionSession: ObservableObject {
    struct Snapshot {
        var presentation: SigningPresentation
        var curve: ProgressCurve?
        var workStarted: TimeInterval
        var successStarted: TimeInterval?
        var outgoing: SigningMotionFrame?
        var retryStarted: TimeInterval?

        func frame(at now: TimeInterval, in context: MotionContext) -> SigningMotionFrame {
            let isSuccess: Bool
            let failed: Bool
            if case .succeeded = presentation.phase { isSuccess = true } else { isSuccess = false }
            if case .failed = presentation.phase { failed = true } else { failed = false }

            let terminalHold: Bool
            if case .cancelled = presentation.phase { terminalHold = true } else { terminalHold = failed }
            let fraction = terminalHold || context.allowsSpatialMotion
                ? curve?.pose(at: now).fraction ?? presentation.measuredFraction
                : presentation.measuredFraction
            let comet = presentation.runsIndeterminateTrack(in: context)
                ? (max(0, now - workStarted) / PrismMotion.indeterminatePeriod).truncatingRemainder(dividingBy: 1)
                : nil
            let sinceSuccess = context.allowsDecorativeMotion ? successStarted.map { max(0, now - $0) } : nil
            let swept = sinceSuccess.flatMap { elapsed -> Double? in
                let travel = elapsed - ProgressCurve.settlingTime
                guard travel >= 0, travel < PrismMotion.completionSweep else { return nil }
                return travel / PrismMotion.completionSweep
            }
            return SigningMotionFrame(
                fraction: fraction,
                comet: comet,
                sweep: swept,
                badge: isSuccess && (sinceSuccess.map { $0 >= PrismMotion.confirmationDelay } ?? true),
                failed: failed
            )
        }

        func retryOpacity(at now: TimeInterval, in context: MotionContext) -> Double {
            guard context.canPresent, let started = retryStarted else { return 0 }
            return 1 - min(1, max(0, now - started) / PrismMotion.retryFade)
        }

        func deadline(in context: MotionContext) -> TimeInterval? {
            guard context.canPresent else { return nil }
            let curveEnd = context.allowsSpatialMotion ? curve?.deadline : nil
            let sweepEnd = context.allowsDecorativeMotion
                ? successStarted.map { $0 + ProgressCurve.settlingTime + PrismMotion.completionSweep }
                : nil
            let retryEnd = retryStarted.map { $0 + PrismMotion.retryFade }
            return [curveEnd, sweepEnd, retryEnd].compactMap { $0 }.max()
        }
    }

    @Published private(set) var snapshot: Snapshot

    init(attempt: UUID = UUID(), now: TimeInterval = ProcessInfo.processInfo.systemUptime) {
        snapshot = Snapshot(presentation: SigningPresentation(attempt: attempt), workStarted: now)
    }

    func beginAttempt(_ id: UUID, at now: TimeInterval, in context: MotionContext) {
        var next = snapshot
        let outgoing = next.frame(at: now, in: context)
        guard next.presentation.beginAttempt(id) else { return }
        next.curve = nil
        next.workStarted = now
        next.successStarted = nil
        next.outgoing = context.canPresent ? outgoing : nil
        next.retryStarted = context.canPresent ? now : nil
        snapshot = next
    }

    func receive(_ update: SigningPresentation.Update, at now: TimeInterval,
                 in context: MotionContext, hapticsEnabled: Bool) {
        var next = snapshot
        let previousFraction = next.presentation.measuredFraction
        guard next.presentation.apply(update, context: context) else { return }
        let feedback = next.presentation.takeFeedback()

        if let fraction = next.presentation.measuredFraction {
            if case .failed = next.presentation.phase {
                let visible = next.frame(at: now, in: context).fraction ?? fraction
                next.curve = ProgressCurve(fraction: visible, at: now)
            } else if case .cancelled = next.presentation.phase {
                let visible = next.frame(at: now, in: context).fraction ?? fraction
                next.curve = ProgressCurve(fraction: visible, at: now)
            } else if !context.allowsSpatialMotion {
                next.curve = ProgressCurve(fraction: fraction, at: now)
            } else if previousFraction == nil {
                next.curve = ProgressCurve(fraction: fraction, at: now)
            } else {
                if next.curve == nil {
                    next.curve = ProgressCurve(fraction: previousFraction ?? fraction, at: now)
                }
                next.curve?.retarget(to: fraction, at: now)
            }
        } else {
            next.curve = nil
        }

        if case .success? = feedback, context.allowsDecorativeMotion {
            next.successStarted = now
        }
        snapshot = next

        switch feedback {
        case .success?: PrismFeedback.success.play(enabled: hapticsEnabled)
        case .failure?: PrismFeedback.error.play(enabled: hapticsEnabled)
        case nil: break
        }
    }

    /// Called by the owner when hiding, deactivating the scene or enabling a reduction.
    func settlePresentation(at now: TimeInterval) {
        var next = snapshot
        next.successStarted = nil
        next.retryStarted = nil
        next.outgoing = nil
        if let fraction = next.presentation.measuredFraction {
            // Terminal failures and cancellation hold their last on-screen value.
            switch next.presentation.phase {
            case .failed, .cancelled: break
            default: next.curve = ProgressCurve(fraction: fraction, at: now)
            }
        }
        snapshot = next
    }
}

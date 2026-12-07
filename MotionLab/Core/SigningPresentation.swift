import Foundation

public struct CommittedSigningResult: Equatable {
    public let signedAppID: UUID
    public init(signedAppID: UUID) { self.signedAppID = signedAppID }
}

public struct SigningPresentation: Equatable {
    public enum Stage: Int, CaseIterable, Equatable {
        case preparing, signing, packaging
    }

    public enum Quantification: Equatable {
        case indeterminate
        /// Measured, attempt-wide progress in 0...1. Stage-local percentages require an upstream mapping.
        case measured(Double)
    }

    public enum Phase: Equatable {
        case inProgress(Stage)
        case waiting(Stage)
        case failed(Stage, message: String)
        case cancelled(Stage)
        case succeeded(CommittedSigningResult)

        public var stage: Stage {
            switch self {
            case let .inProgress(stage), let .waiting(stage), let .failed(stage, _), let .cancelled(stage):
                return stage
            case .succeeded: return .packaging
            }
        }

        public var isTerminal: Bool {
            switch self {
            case .failed, .cancelled, .succeeded: return true
            case .inProgress, .waiting: return false
            }
        }
    }

    public enum Event: Equatable {
        case progress(Stage, Quantification)
        case waiting
        case failed(String)
        case cancelled
        case committed(CommittedSigningResult)
    }

    public struct Update: Equatable {
        public let attempt: UUID
        public let sequence: UInt64
        public let event: Event

        public init(attempt: UUID, sequence: UInt64, event: Event) {
            self.attempt = attempt
            self.sequence = sequence
            self.event = event
        }
    }

    /// An edge-triggered result. Keep one output owner for haptics and announcements per attempt.
    public enum Feedback: Equatable {
        case success(UUID)
        case failure(UUID)
    }

    public private(set) var attempt: UUID
    public private(set) var phase: Phase = .inProgress(.preparing)
    public private(set) var measuredFraction: Double?
    public private(set) var feedback: Feedback?
    private var lastSequence: UInt64?
    private var measurementFloor: Double = 0
    private static let uncommittedCeiling = 0.99

    public init(attempt: UUID) { self.attempt = attempt }

    /// Retrying requires a fresh attempt identity. Present the old result until it fades away.
    @discardableResult
    public mutating func beginAttempt(_ id: UUID) -> Bool {
        guard id != attempt, phase.isTerminal else { return false }
        self = SigningPresentation(attempt: id)
        return true
    }

    @discardableResult
    public mutating func apply(_ update: Update, context: MotionContext) -> Bool {
        guard update.attempt == attempt, !phase.isTerminal,
              lastSequence.map({ update.sequence > $0 }) ?? true else { return false }

        switch update.event {
        case let .progress(stage, quantity):
            guard stage.rawValue >= phase.stage.rawValue else { return false }
            switch quantity {
            case .indeterminate:
                measuredFraction = nil
            case let .measured(sample):
                guard sample.isFinite else { return false }
                measurementFloor = max(measurementFloor, min(sample, Self.uncommittedCeiling))
                measuredFraction = measurementFloor
            }
            phase = .inProgress(stage)
        case .waiting:
            phase = .waiting(phase.stage)
        case let .failed(message):
            phase = .failed(phase.stage, message: message)
            if context.canPresent { feedback = .failure(attempt) }
        case .cancelled:
            phase = .cancelled(phase.stage)
        case let .committed(result):
            phase = .succeeded(result)
            measuredFraction = 1
            if context.canPresent { feedback = .success(attempt) }
        }

        lastSequence = update.sequence
        return true
    }

    public func runsIndeterminateTrack(in context: MotionContext) -> Bool {
        guard case .inProgress = phase else { return false }
        return measuredFraction == nil && context.allowsDecorativeMotion
    }

    public mutating func takeFeedback() -> Feedback? {
        defer { feedback = nil }
        return feedback
    }
}

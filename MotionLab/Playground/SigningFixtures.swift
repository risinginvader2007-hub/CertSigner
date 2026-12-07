import SwiftUI

enum SigningFixture: String, CaseIterable, Identifiable {
    case standard = "Irregular progress"
    case stall = "Indeterminate and waiting"
    case failure = "Failure and retry"
    case burst = "Burst and stale samples"

    var id: Self { self }

    struct Sample {
        let seconds: TimeInterval
        let event: SigningPresentation.Event
        let fromCurrentAttempt: Bool

        init(_ seconds: TimeInterval, _ event: SigningPresentation.Event, current: Bool = true) {
            self.seconds = seconds
            self.event = event
            self.fromCurrentAttempt = current
        }
    }

    func samples(result: CommittedSigningResult) -> [Sample] {
        switch self {
        case .standard:
            return [
                Sample(0.55, .progress(.preparing, .measured(0.13))),
                Sample(1.1, .progress(.signing, .measured(0.32))),
                Sample(1.8, .progress(.signing, .measured(0.53))),
                Sample(2.1, .progress(.signing, .measured(0.64))),
                Sample(3.25, .progress(.packaging, .measured(0.87))),
                Sample(4.2, .progress(.packaging, .measured(1))),
                Sample(5.1, .committed(result)),
                Sample(5.3, .committed(result))
            ]
        case .stall:
            return [
                Sample(0.7, .progress(.signing, .indeterminate)),
                Sample(2.8, .waiting),
                Sample(4.2, .progress(.signing, .measured(0.64))),
                Sample(5.1, .progress(.packaging, .measured(0.85))),
                Sample(6.4, .committed(result))
            ]
        case .failure:
            return [
                Sample(0.6, .progress(.signing, .measured(0.22))),
                Sample(1.25, .progress(.signing, .measured(0.46))),
                Sample(2.4, .failed("Could not sign the sample Share extension."))
            ]
        case .burst:
            return [
                Sample(0.5, .progress(.signing, .measured(0.14))),
                Sample(0.73, .progress(.signing, .measured(0.40))),
                Sample(0.74, .progress(.signing, .measured(0.64))),
                Sample(0.77, .progress(.signing, .measured(0.50))),
                Sample(0.80, .committed(result), current: false),
                Sample(1.3, .progress(.packaging, .measured(0.90))),
                Sample(2.7, .committed(result)),
                Sample(2.8, .committed(result))
            ]
        }
    }
}

@MainActor
final class SigningFixtureDriver: ObservableObject {
    struct Run: Identifiable {
        let id: UUID
        let staleID: UUID
        let started: TimeInterval
        let samples: [SigningFixture.Sample]
    }

    enum Install: Int, CaseIterable {
        case ready, handedOff, transferred, confirmed

        var status: String {
            switch self {
            case .ready: return "Waiting for the simulated install request"
            case .handedOff: return "Requested by iOS"
            case .transferred: return "Payload delivered · awaiting confirmation"
            case .confirmed: return "Installation confirmed by the fixture"
            }
        }

        var nextAction: String {
            switch self {
            case .ready: return "Send simulated request"
            case .handedOff: return "Simulate payload delivery"
            case .transferred: return "Confirm simulated installation"
            case .confirmed: return "Done"
            }
        }
    }

    let session = SigningMotionSession()
    @Published private(set) var run: Run?
    @Published private(set) var install: Install = .ready
    @Published private(set) var hasStarted = false

    var context = MotionContext(isVisible: false, isSceneActive: false, reduceMotion: false)
    var hapticsEnabled = false
    private var gate: SubmissionGate<UUID>?

    init() {
        session.receive(.init(attempt: session.snapshot.presentation.attempt, sequence: 0, event: .cancelled),
                        at: ProcessInfo.processInfo.systemUptime, in: context, hapticsEnabled: false)
    }

    func updateContext(_ context: MotionContext) {
        let before = self.context
        self.context = context
        if (before.canPresent && !context.canPresent)
            || (before.allowsDecorativeMotion && !context.allowsDecorativeMotion)
            || (before.allowsSpatialMotion && !context.allowsSpatialMotion) {
            session.settlePresentation(at: ProcessInfo.processInfo.systemUptime)
        }
    }

    func start(_ fixture: SigningFixture) {
        guard session.snapshot.presentation.phase.isTerminal else { return }
        let id = UUID()
        let previous = session.snapshot.presentation.attempt
        gate = SubmissionGate(request: id)
        let now = ProcessInfo.processInfo.systemUptime
        session.beginAttempt(id, at: now, in: context)
        install = .ready
        hasStarted = true
        run = Run(id: id, staleID: previous, started: now,
                  samples: fixture.samples(result: CommittedSigningResult(signedAppID: UUID())))
    }

    func play(_ request: Run) async {
        guard gate?.submit(request: request.id, isEnabled: run?.id == request.id) == true else { return }
        for (index, sample) in request.samples.enumerated() {
            let remaining = max(0, request.started + sample.seconds - ProcessInfo.processInfo.systemUptime)
            do {
                try await Task.sleep(nanoseconds: UInt64(remaining * 1_000_000_000))
            } catch { return }
            guard !Task.isCancelled, run?.id == request.id else { return }
            let id = sample.fromCurrentAttempt ? request.id : request.staleID
            session.receive(.init(attempt: id, sequence: UInt64(index + 1), event: sample.event),
                            at: ProcessInfo.processInfo.systemUptime, in: context, hapticsEnabled: hapticsEnabled)
        }
    }

    func cancel() {
        session.receive(.init(attempt: session.snapshot.presentation.attempt, sequence: UInt64.max, event: .cancelled),
                        at: ProcessInfo.processInfo.systemUptime, in: context, hapticsEnabled: false)
        run = nil
    }

    func advanceInstall() {
        guard case .succeeded = session.snapshot.presentation.phase,
              let next = Install(rawValue: install.rawValue + 1) else { return }
        install = next
    }
}

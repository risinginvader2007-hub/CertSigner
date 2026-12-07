import Foundation

/// Critically damped track for ordered, bounded samples. Time is supplied by the caller.
public struct ProgressCurve: Equatable {
    public struct Pose: Equatable {
        public let fraction: Double
        public let velocity: Double
    }

    public static let response: TimeInterval = 0.60
    public static let settlingTime: TimeInterval = 1.05
    private static let frequency = 2 * Double.pi / response

    public private(set) var target: Double
    private var origin: Pose
    private var start: TimeInterval

    public init(fraction: Double, at time: TimeInterval) {
        let bounded = fraction.isFinite ? min(1, max(0, fraction)) : 0
        target = bounded
        origin = Pose(fraction: bounded, velocity: 0)
        start = time
    }

    public var deadline: TimeInterval? {
        target > origin.fraction ? start + Self.settlingTime : nil
    }

    public func pose(at time: TimeInterval) -> Pose {
        guard let deadline, time < deadline else { return Pose(fraction: target, velocity: 0) }
        let elapsed = max(0, time - start)
        let delta = origin.fraction - target
        let curl = origin.velocity + Self.frequency * delta
        let decay = exp(-Self.frequency * elapsed)
        return Pose(
            fraction: min(target, max(origin.fraction, target + (delta + curl * elapsed) * decay)),
            velocity: max(0, (origin.velocity - Self.frequency * curl * elapsed) * decay)
        )
    }

    public mutating func retarget(to fraction: Double, at time: TimeInterval) {
        guard fraction.isFinite, fraction > target else { return }
        let bounded = min(1, fraction)
        guard bounded > target else { return }
        let current = pose(at: time)
        target = bounded
        start = time
        // The analytical solution stays monotonic when the new starting velocity is inside this bound.
        origin = Pose(fraction: current.fraction, velocity: min(current.velocity, Self.frequency * (target - current.fraction)))
    }
}

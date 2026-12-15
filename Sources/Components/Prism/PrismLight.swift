import CoreMotion
import SwiftUI

/// Where the studio's key light stands. Tilting the phone or dragging on the certificate moves it a
/// little; it rests otherwise. Each live certificate owns one, so motion never touches global state.
@MainActor
@Observable
final class PrismLight {
    /// The approved still position.
    nonisolated static let rest = CGPoint(x: 0.34, y: 0.52)
    /// How far the light may leave its rest position; keeps the engraved text readable.
    nonisolated static let travel: CGFloat = 0.24
    /// Smallest change worth drawing. Below it the certificate stays a still image.
    nonisolated static let deadband: CGFloat = 0.004

    private(set) var position = PrismLight.rest

    @ObservationIgnored private let motion = CMMotionManager()
    @ObservationIgnored private var tilt = CGPoint.zero
    @ObservationIgnored private var touch: CGPoint?
    @ObservationIgnored private var neutral: (roll: Double, pitch: Double)?

    /// Follows the device. Safe to call repeatedly; does nothing where there is no gyroscope.
    func start() {
        guard motion.isDeviceMotionAvailable, !motion.isDeviceMotionActive else { return }
        neutral = nil
        motion.deviceMotionUpdateInterval = 1 / 60
        motion.startDeviceMotionUpdates(to: .main) { [weak self] sample, _ in
            guard let attitude = sample?.attitude else { return }
            MainActor.assumeIsolated { self?.receive(roll: attitude.roll, pitch: attitude.pitch) }
        }
    }

    /// Stops the sensor and returns the light to its rest position.
    func stop() {
        if motion.isDeviceMotionActive { motion.stopDeviceMotionUpdates() }
        neutral = nil
        tilt = .zero
        touch = nil
        position = Self.rest
    }

    /// The first sample is the neutral pose, and the neutral pose drifts toward how the phone is
    /// held, so the light always comes back to rest when the hand is still.
    func receive(roll: Double, pitch: Double) {
        guard roll.isFinite, pitch.isFinite else { return }
        guard let base = neutral else { neutral = (roll, pitch); return }
        let drift = 0.006
        var dRoll = roll - base.roll
        if dRoll > .pi { dRoll -= 2 * .pi } else if dRoll < -.pi { dRoll += 2 * .pi }
        let dPitch = pitch - base.pitch
        neutral = (base.roll + dRoll * drift, base.pitch + dPitch * drift)
        let goal = CGPoint(x: -CGFloat(dRoll) * 0.7, y: CGFloat(dPitch) * 0.7)
        tilt.x += (goal.x - tilt.x) * 0.14
        tilt.y += (goal.y - tilt.y) * 0.14
        if touch == nil { move(to: Self.bounded(tilt)) }
    }

    /// A finger on the certificate holds the light. `unit` is −1…1 from the centre, y up; nil lets go.
    func hold(_ unit: CGPoint?) {
        touch = unit
        move(to: Self.bounded(unit.map { CGPoint(x: $0.x * Self.travel, y: $0.y * Self.travel) } ?? tilt))
    }

    nonisolated static func bounded(_ offset: CGPoint) -> CGPoint {
        let length = max(hypot(offset.x, offset.y), 0.0001), scale = min(1, travel / length)
        return CGPoint(x: rest.x + offset.x * scale, y: rest.y + offset.y * scale)
    }

    private func move(to target: CGPoint) {
        guard hypot(target.x - position.x, target.y - position.y) >= Self.deadband else { return }
        position = target
    }
}

/// When a certificate may be alive: on screen, app active, nothing asking for less.
struct PrismLiveliness: Equatable {
    var onscreen: Bool
    var sceneActive: Bool
    var covered: Bool
    var reduceMotion: Bool
    var lowPower: Bool
    var hot: Bool

    var allowsMotion: Bool { onscreen && sceneActive && !covered && !reduceMotion && !lowPower && !hot }
}

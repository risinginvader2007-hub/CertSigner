import CoreMotion
import OSLog
import SwiftUI

/// Where the studio's key light stands. Tilting the phone or dragging on the certificate moves it a
/// little; it rests otherwise. Each live certificate owns one, so motion never touches global state;
/// the sensor itself is shared (`TiltSource`).
@MainActor
@Observable
final class PrismLight {
    /// The approved still position.
    nonisolated static let rest = CGPoint(x: -0.30, y: 0.50)
    /// How far the light may leave its rest position; keeps the engraved text readable.
    nonisolated static let travel: CGFloat = 0.24
    /// A light at rest stays a still image until it has this far to go. Once it moves, it moves
    /// smoothly: every sample counts until it has settled again.
    nonisolated static let wake: CGFloat = 0.008
    /// Staying within this for half a second is holding still.
    nonisolated static let calm: CGFloat = 0.004

    private(set) var position = PrismLight.rest
    /// Nothing left to draw until the phone really moves.
    @ObservationIgnored private(set) var isSettled = true

    @ObservationIgnored private var tilt = CGPoint.zero
    @ObservationIgnored private var touch: CGPoint?
    @ObservationIgnored private var neutral: (roll: Double, pitch: Double)?
    @ObservationIgnored private var anchor = PrismLight.rest
    @ObservationIgnored private var calmFor: TimeInterval = 0

    /// Follows the device. Safe to call repeatedly; does nothing where there is no gyroscope.
    func start(_ source: TiltSource? = nil) {
        if (source ?? .shared).add(self) { neutral = nil }
    }

    /// Lets go of the sensor and returns the light to its rest position.
    func stop(_ source: TiltSource? = nil) {
        (source ?? .shared).remove(self)
        neutral = nil
        tilt = .zero
        touch = nil
        position = Self.rest
        isSettled = true
    }

    /// The first sample is the neutral pose, and the neutral pose drifts toward how the phone is
    /// held, so the light always comes back to rest when the hand is still. `elapsed` keeps the
    /// speed the same whatever the sensor's rate is.
    func receive(roll: Double, pitch: Double, elapsed: TimeInterval = 1 / 60) {
        guard roll.isFinite, pitch.isFinite else { return }
        guard let base = neutral else { neutral = (roll, pitch); return }
        let frames = min(8, max(0, elapsed * 60))
        let drift = 1 - pow(1 - 0.006, frames), ease = 1 - pow(1 - 0.14, frames)
        var dRoll = roll - base.roll
        if dRoll > .pi { dRoll -= 2 * .pi } else if dRoll < -.pi { dRoll += 2 * .pi }
        let dPitch = pitch - base.pitch
        neutral = (base.roll + dRoll * drift, base.pitch + dPitch * drift)
        tilt.x += (-dRoll * 0.7 - tilt.x) * ease
        tilt.y += (dPitch * 0.7 - tilt.y) * ease
        if touch == nil { follow(Self.bounded(tilt), elapsed: frames / 60) }
    }

    /// A finger on the certificate holds the light. `unit` is −1…1 from the centre, y up; nil lets go.
    func hold(_ unit: CGPoint?) {
        touch = unit
        isSettled = false
        calmFor = 0
        position = Self.bounded(unit.map { CGPoint(x: $0.x * Self.travel, y: $0.y * Self.travel) } ?? tilt)
    }

    nonisolated static func bounded(_ offset: CGPoint) -> CGPoint {
        let length = max(hypot(offset.x, offset.y), 0.0001), scale = min(1, travel / length)
        return CGPoint(x: rest.x + offset.x * scale, y: rest.y + offset.y * scale)
    }

    private func follow(_ target: CGPoint, elapsed: TimeInterval) {
        func far(_ a: CGPoint, _ b: CGPoint) -> CGFloat { hypot(a.x - b.x, a.y - b.y) }
        if isSettled, far(target, position) < Self.wake { return }
        if isSettled || far(target, anchor) > Self.calm {
            anchor = target
            calmFor = 0
        } else {
            calmFor += elapsed
        }
        isSettled = false
        let ease = 1 - pow(0.7, elapsed * 60)
        position = CGPoint(x: position.x + (target.x - position.x) * ease, y: position.y + (target.y - position.y) * ease)
        if calmFor > 0.5, far(target, position) < 0.001 { isSettled = true }
    }
}

/// The device's attitude, or a stand-in for it in tests.
@MainActor
protocol TiltSensor: AnyObject {
    var isAvailable: Bool { get }
    /// Starts, or changes the rate when already running.
    func start(every interval: TimeInterval, _ receive: @escaping @MainActor (_ roll: Double, _ pitch: Double, _ time: TimeInterval) -> Void)
    func stop()
}

/// The app's one Core Motion manager (Apple asks for a single one per app). It runs while a live
/// certificate follows it, and reads slowly while the phone and every light are still.
@MainActor
final class TiltSource {
    static let shared = TiltSource(sensor: DeviceTilt())

    /// As often as the phone has a new pose (about 100 times a second), so a 120 Hz screen isn't held to 60.
    static let fast: TimeInterval = 1 / 120
    /// Often enough that the first movement is picked up within a few frames.
    static let slow: TimeInterval = 1 / 15
    /// Radians. Less than this around one pose is a hand, not a tilt.
    static let stillness = 0.012

    private struct Follower { weak var light: PrismLight? }

    private let sensor: TiltSensor
    private var followers: [ObjectIdentifier: Follower] = [:]
    private var pose: (roll: Double, pitch: Double)?
    private var stillFrom: TimeInterval = 0
    private var last: TimeInterval?
    /// The rate the sensor runs at; nil when it is off.
    private(set) var interval: TimeInterval?
    private let log = Logger(subsystem: "CertSigner", category: "motion")

    init(sensor: TiltSensor) { self.sensor = sensor }

    /// True when this light was not following yet.
    @discardableResult
    func add(_ light: PrismLight) -> Bool {
        guard sensor.isAvailable, followers[ObjectIdentifier(light)]?.light !== light else { return false }
        followers[ObjectIdentifier(light)] = Follower(light: light)
        pose = nil
        if interval == nil { last = nil }
        run(every: Self.fast)
        return true
    }

    func remove(_ light: PrismLight) {
        followers[ObjectIdentifier(light)] = nil
        stopIfAlone()
    }

    private func stopIfAlone() {
        followers = followers.filter { $0.value.light != nil }
        guard followers.isEmpty, interval != nil else { return }
        sensor.stop()
        interval = nil
        log.debug("sensor off")
    }

    private func run(every interval: TimeInterval) {
        guard self.interval != interval else { return }
        self.interval = interval
        log.debug("sensor at \(Int((1 / interval).rounded())) Hz for \(self.followers.count)")
        sensor.start(every: interval) { [weak self] roll, pitch, time in self?.receive(roll: roll, pitch: pitch, time: time) }
    }

    private func receive(roll: Double, pitch: Double, time: TimeInterval) {
        // A light whose screen is gone without saying so.
        stopIfAlone()
        guard let interval, roll.isFinite, pitch.isFinite else { return }
        let elapsed = last.map { max(0, time - $0) } ?? interval
        last = time
        let lights = followers.values.compactMap(\.light)
        lights.forEach { $0.receive(roll: roll, pitch: pitch, elapsed: elapsed) }

        if let pose, max(abs(roll - pose.roll), abs(pitch - pose.pitch)) <= Self.stillness {
            if time - stillFrom > 1.5, lights.allSatisfy(\.isSettled) { run(every: Self.slow) }
        } else {
            pose = (roll, pitch)
            stillFrom = time
            run(every: Self.fast)
        }
    }
}

@MainActor
private final class DeviceTilt: TiltSensor {
    private let manager = CMMotionManager()

    var isAvailable: Bool { manager.isDeviceMotionAvailable }

    func start(every interval: TimeInterval, _ receive: @escaping @MainActor (Double, Double, TimeInterval) -> Void) {
        manager.deviceMotionUpdateInterval = interval
        guard !manager.isDeviceMotionActive else { return }
        manager.startDeviceMotionUpdates(to: .main) { sample, _ in
            guard let sample else { return }
            let roll = sample.attitude.roll, pitch = sample.attitude.pitch, time = sample.timestamp
            MainActor.assumeIsolated { receive(roll, pitch, time) }
        }
    }

    func stop() { manager.stopDeviceMotionUpdates() }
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

import SwiftUI
import UIKit
import XCTest
@testable import CertSigner

/// The certificate and signing instrument: rules of the light, the dial and the arc, plus renders
/// of every state for comparison with the approved round 8 images.
@MainActor
final class PrismOpticsTests: XCTestCase {
    // MARK: Light

    func testLightNeverLeavesItsTravel() {
        for angle in stride(from: 0.0, to: 2 * Double.pi, by: 0.3) {
            let p = PrismLight.bounded(CGPoint(x: cos(angle) * 9, y: sin(angle) * 9))
            XCTAssertEqual(hypot(p.x - PrismLight.rest.x, p.y - PrismLight.rest.y), PrismLight.travel, accuracy: 0.0001)
        }
        XCTAssertEqual(PrismLight.bounded(.zero), PrismLight.rest)
    }

    func testLightIgnoresTremorFollowsTiltAndReturns() {
        let light = PrismLight()
        light.receive(roll: 1, pitch: 0.5) // neutral pose
        light.receive(roll: 1.001, pitch: 0.5)
        XCTAssertEqual(light.position, PrismLight.rest, "hand tremor must not redraw the certificate")
        for _ in 0..<60 { light.receive(roll: 1.4, pitch: 0.5) }
        XCTAssertLessThan(light.position.x, PrismLight.rest.x - 0.05)
        for _ in 0..<2000 { light.receive(roll: 1.4, pitch: 0.5) }
        XCTAssertEqual(light.position.x, PrismLight.rest.x, accuracy: 0.02, "a held pose becomes the new neutral")
        light.receive(roll: .nan, pitch: .infinity)
        XCTAssertTrue(light.position.x.isFinite)
        light.stop()
        XCTAssertEqual(light.position, PrismLight.rest)
    }

    func testRollAcrossHalfTurnDoesNotJump() {
        let light = PrismLight()
        light.receive(roll: .pi - 0.01, pitch: 0)
        light.receive(roll: -.pi + 0.01, pitch: 0)
        XCTAssertLessThan(hypot(light.position.x - PrismLight.rest.x, light.position.y - PrismLight.rest.y), 0.02)
    }

    func testFingerHoldsTheLightOverTilt() {
        let light = PrismLight()
        light.hold(CGPoint(x: 1, y: 0))
        let held = light.position
        XCTAssertEqual(held.x, PrismLight.rest.x + PrismLight.travel, accuracy: 0.0001)
        light.receive(roll: 0, pitch: 0); light.receive(roll: 1, pitch: 0)
        XCTAssertEqual(light.position, held)
        light.hold(nil)
        XCTAssertNotEqual(light.position, held)
    }

    // MARK: Sensor

    private final class FakeTilt: TiltSensor {
        var isAvailable = true
        private(set) var starts = 0, stops = 0, interval: TimeInterval?
        private var receive: ((Double, Double, TimeInterval) -> Void)?
        private var time: TimeInterval = 0

        func start(every interval: TimeInterval, _ receive: @escaping @MainActor (Double, Double, TimeInterval) -> Void) {
            if self.interval == nil { starts += 1 }
            (self.interval, self.receive) = (interval, receive)
        }

        func stop() { stops += 1; interval = nil }

        /// Holds one pose for a while at whatever rate it was asked for.
        func hold(_ roll: Double, for seconds: TimeInterval) {
            let end = time + seconds
            while time < end, let interval { time += interval; receive?(roll, 0, time) }
        }
    }

    func testEveryCertificateSharesOneSensorAndTheLastOneTurnsItOff() {
        let sensor = FakeTilt(), source = TiltSource(sensor: sensor), a = PrismLight(), b = PrismLight()
        XCTAssertEqual(sensor.starts, 0, "a certificate that isn't live costs nothing")
        a.start(source); a.start(source); b.start(source)
        XCTAssertEqual(sensor.starts, 1)
        a.stop(source)
        XCTAssertNotNil(sensor.interval)
        b.stop(source); b.stop(source)
        XCTAssertEqual(sensor.stops, 1)
        var gone: PrismLight? = PrismLight()
        gone?.start(source)
        gone = nil
        sensor.hold(0, for: 0.1)
        XCTAssertNil(sensor.interval, "a light that went away without saying so doesn't keep the sensor on")
    }

    func testTheSensorRestsWhileThePhoneIsHeldAndWakesAtOnce() {
        let sensor = FakeTilt(), source = TiltSource(sensor: sensor), light = PrismLight()
        light.start(source)
        sensor.hold(0, for: 3)
        XCTAssertEqual(sensor.interval, TiltSource.slow)
        XCTAssertEqual(light.position, PrismLight.rest, "held still, nothing is drawn again")
        sensor.hold(0.3, for: TiltSource.slow)
        XCTAssertEqual(sensor.interval, TiltSource.fast, "the first sample of a tilt is enough")
        sensor.hold(0.3, for: 1)
        XCTAssertEqual(sensor.interval, TiltSource.fast, "full rate for as long as the light moves")
        XCTAssertNotEqual(light.position, PrismLight.rest)
        sensor.hold(0.3, for: 30)
        XCTAssertEqual(sensor.interval, TiltSource.slow)
        XCTAssertTrue(light.isSettled)
        light.stop(source)
    }

    func testTheLightMovesAtTheSameSpeedAtAnyRate() {
        func position(rate: Double) -> CGFloat {
            let light = PrismLight()
            light.receive(roll: 0, pitch: 0)
            for _ in 0..<Int(0.4 * rate) { light.receive(roll: 0.2, pitch: 0, elapsed: 1 / rate) }
            return light.position.x
        }
        XCTAssertEqual(position(rate: 60), position(rate: 30), accuracy: 0.01)
    }

    func testAnyReductionStopsMotion() {
        let alive = PrismLiveliness(onscreen: true, sceneActive: true, covered: false, reduceMotion: false, lowPower: false, hot: false)
        XCTAssertTrue(alive.allowsMotion)
        let changes: [WritableKeyPath<PrismLiveliness, Bool>] = [\.covered, \.reduceMotion, \.lowPower, \.hot]
        for key in changes { var s = alive; s[keyPath: key] = true; XCTAssertFalse(s.allowsMotion) }
        for key in [\PrismLiveliness.onscreen, \.sceneActive] { var s = alive; s[keyPath: key] = false; XCTAssertFalse(s.allowsMotion) }
    }

    // MARK: Arc

    func testArcPartsCoverTheWholeChannelInOrder() {
        XCTAssertEqual(SigningArcState.parts.first?.lowerBound, 0)
        XCTAssertEqual(SigningArcState.parts.last?.upperBound, 1)
        for (a, b) in zip(SigningArcState.parts, SigningArcState.parts.dropFirst()) { XCTAssertEqual(a.upperBound, b.lowerBound) }
    }

    /// Steps that were over before the screen was up light one after the other, not all at once; what is
    /// already lit never waits.
    func testStepsFoundDoneLightInOrder() {
        let dark = SigningArcState(), gap = SigningArcState.stagger
        XCTAssertEqual(SigningArcState.delays(from: dark, to: .finished), [0, gap, 2 * gap, 3 * gap])
        let third = SigningArcState(lights: [.done, .done, .measured(0.4), .waiting])
        XCTAssertEqual(SigningArcState.delays(from: third, to: .finished), [0, 0, 0, 0])
        XCTAssertEqual(SigningArcState.delays(from: .finished, to: dark), [0, 0, 0, 0])
    }

    func testUnmeasuredWorkIsNeverDrawnAsFilled() {
        let state = SigningArcState(lights: [.done, .done, .travelling, .waiting])
        XCTAssertNil(state.lit(2))
        XCTAssertNil(state.lit(3))
        XCTAssertTrue(state.isTravelling)
        for index in SigningArcState.parts.indices {
            let part = SigningArcState.parts[index], tail = SigningArcState.tail(index)
            XCTAssertGreaterThan(tail, 0)
            XCTAssertLessThan(tail, part.upperBound - part.lowerBound)
            // Out of sight at both ends of the loop, so it has no jump.
            XCTAssertEqual(SigningArcState.head(index, phase: 0), part.lowerBound + SigningArcState.gap, accuracy: 0.0001)
            XCTAssertEqual(SigningArcState.head(index, phase: 1) - tail, part.upperBound - SigningArcState.gap, accuracy: 0.0001)
        }
    }

    func testOnlyACommittedResultClosesTheRing() {
        var state = SigningArcState(lights: [.done, .done, .done, .measured(1)])
        XCTAssertLessThan(state.lit(3)?.upperBound ?? 1, 1)
        state.committed = true
        XCTAssertEqual(state.lit(0)?.lowerBound, 0)
        XCTAssertEqual(state.lit(3)?.upperBound, 1)
    }

    func testMeasuredShareIsBounded() {
        for f in [-1, 0, 0.5, 2, .nan, .infinity] as [Double] {
            let r = SigningArcState(lights: [.measured(f), .waiting, .waiting, .waiting]).lit(0)
            XCTAssertNotNil(r)
            XCTAssertLessThanOrEqual(r?.upperBound ?? 1, 0.30)
        }
    }

    // MARK: Dial

    /// The two things the shader reads from the share, in its own arithmetic.
    private func drawn(_ share: Double) -> [Float] {
        let t = Float(share) * 60
        let lead: Float = share >= 0.001 ? floor(t + 0.001) - 1 : -1
        return [Float((0..<60).filter { t >= Float($0) + 0.5 }.count), lead]
    }

    func testRoundingTheShareNeverChangesTheDial() {
        for step in 0...14_400 {
            let share = Double(step) / 14_400
            XCTAssertEqual(drawn(PrismOptics.ticks(share)), drawn(share), "share \(share)")
        }
        XCTAssertEqual(Set((0...14_400).map { PrismOptics.ticks(Double($0) / 14_400) }).count, 121, "the empty dial and two pictures per tick")
        for odd in [-1, 2, .nan, .infinity] as [Double] { XCTAssertTrue((0...1.01).contains(PrismOptics.ticks(odd))) }
    }

    /// The same, on the pixels: the shader with the exact share against the view that rounds it.
    func testRoundedSharesAreDrawnIdentically() async throws {
        let shares = [1.0, 17, 30, 59.5].flatMap { tick in [-0.02, 0.02, 0.3].map { (tick + $0) / 60 } }
        func optics(_ share: Double) -> PrismOptics {
            PrismOptics(darkness: 1, fraction: share, accent: PrismOptics.valid, shape: .lens, lensRadius: 116, lensCenter: .zero, unit: 0.5)
        }
        func sheet<V: View>(_ dial: @escaping (Double) -> V) -> some View {
            LazyVGrid(columns: Array(repeating: GridItem(.fixed(132), spacing: 0), count: 3), spacing: 0) {
                ForEach(shares, id: \.self) { dial($0).frame(width: 132, height: 132) }
            }
        }
        let size = CGSize(width: 396, height: 528), dial = CGSize(width: 132, height: 132)
        let exact = try await snapshot(sheet { Rectangle().colorEffect(optics($0).shader(size: dial, scale: 3)) }, size: size, style: .dark)
        let rounded = try await snapshot(sheet { optics($0) }, size: size, style: .dark)
        let a = try pixels(exact), b = try pixels(rounded)
        XCTAssertGreaterThan(Set(a).count, 64, "the shader drew the dials")
        XCTAssertEqual(a.count, b.count)
        XCTAssertLessThanOrEqual(zip(a, b).map { abs(Int($0) - Int($1)) }.max() ?? 255, 1)
    }

    private func pixels(_ image: UIImage) throws -> [UInt8] {
        let image = try XCTUnwrap(image.cgImage), space = try XCTUnwrap(CGColorSpace(name: CGColorSpace.sRGB))
        var bytes = [UInt8](repeating: 0, count: image.width * image.height * 4)
        bytes.withUnsafeMutableBytes { buffer in
            CGContext(data: buffer.baseAddress, width: image.width, height: image.height, bitsPerComponent: 8, bytesPerRow: image.width * 4,
                      space: space, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)?
                .draw(image, in: CGRect(x: 0, y: 0, width: image.width, height: image.height))
        }
        return bytes
    }

    // MARK: Shader

    func testShaderCompiles() async throws {
        let function = ShaderLibrary.prismOptics
        let shader = function(.float2(CGSize(width: 358, height: 226)), .float(3), .float(1), .float2(PrismLight.rest), .float(0), .float(0),
                              .float(0.5), .float3(0.16, 0.8, 0.46), .float(74), .float2(CGPoint(x: 86, y: 0)), .float(0),
                              .float(28), .float(1), .float(0))
        try await shader.compile(as: .colorEffect)
    }

    // MARK: Renders

    func testRenders() async throws {
        guard let path = ProcessInfo.processInfo.environment["CS_SCREENSHOTS"], !path.isEmpty else { throw XCTSkip("CS_SCREENSHOTS not set") }
        let output = URL(fileURLWithPath: path, isDirectory: true)
        try FileManager.default.createDirectory(at: output, withIntermediateDirectories: true)
        let states: [(String, CertificateFace)] = [
            ("ob-valid", face(.obsidian, .valid, 212, 0.58)), ("ob-expiring", face(.obsidian, .expiring, 6, 0.034)),
            ("ti-valid", face(.titanium, .valid, 286, 0.78)), ("ti-expiring", face(.titanium, .expiring, 12, 0.034)),
            ("cx-expired", face(.crystal, .expired, 0, 0))
        ]
        for style in [UIUserInterfaceStyle.light, .dark] {
            let mode = style == .dark ? "dark" : "light", room = style == .dark ? 1.0 : 0
            for (name, face) in states {
                // The bare slab, at the reference's exact size, for a pixel comparison.
                let slab = PrismOptics(material: face.material, darkness: room, fraction: face.remaining, accent: face.accent)
                    .frame(width: 358, height: 226)
                try await shoot(slab, size: CGSize(width: 358, height: 226), name: "Optics-\(name)-\(mode)", style: style, to: output)
            }
            let ground = style == .dark ? Color(red: 0.07, green: 0.07, blue: 0.075) : Color(red: 0.92, green: 0.905, blue: 0.885)
            let cards = VStack(spacing: 24) { ForEach(states.indices, id: \.self) { PrismCertificateCard(face: states[$0].1) } }.padding(16)
            try await shoot(cards.background(ground), size: CGSize(width: 440, height: 1440), name: "Optics-cards-\(mode)", style: style, to: output)
            let large = PrismCertificateCard(face: face(.obsidian, .valid, 212, 0.58)).padding(16).background(ground)
                .environment(\.dynamicTypeSize, .accessibility3)
            try await shoot(large, size: CGSize(width: 440, height: 760), name: "Optics-card-accessibility-\(mode)", style: style, to: output)
            let arcs = VStack(spacing: 20) {
                HStack(spacing: 20) {
                    signing([.measured(0.62), .waiting, .waiting, .waiting], 0.19)
                    signing([.done, .done, .travelling, .waiting], 0.37)
                }
                HStack(spacing: 20) {
                    signing([.done, .done, .done, .done], 1, committed: true)
                    signing([.done, .done, .done, .failed(0.55)], 0.93)
                }
            }
            .padding(16).background(ground)
            try await shoot(arcs, size: CGSize(width: 800, height: 800), name: "Optics-arcs-\(mode)", style: style, to: output)
        }
    }

    private func signing(_ lights: [SigningArcState.Light], _ share: Double, committed: Bool = false) -> some View {
        let accent = committed ? PrismOptics.valid : lights.contains { if case .failed = $0 { return true } else { return false } } ? PrismOptics.failed : PrismOptics.working
        return ZStack {
            PrismSigningArc(state: SigningArcState(lights: lights, committed: committed), animates: false)
            SigningDial(share: share, accent: accent) {
                AppIconView(image: PrismScreenshotTests.icon(symbol: "water.waves", colors: [0x5CCBF6, 0x1E4FD8]), name: "Tidepool", size: 106)
            }
            .frame(width: 302, height: 302)
        }
        .frame(width: 358, height: 358)
    }

    private func face(_ material: PrismMaterial, _ state: CertificateFace.State, _ days: Int, _ remaining: Double) -> CertificateFace {
        CertificateFace(name: material == .obsidian ? "Personal Development" : material == .titanium ? "Studio Distribution" : "Archive Team",
                        kind: material == .obsidian ? "Development" : "Distribution", material: material, state: state, days: days,
                        remaining: remaining, expires: Date(timeIntervalSince1970: 1_815_600_000))
    }

    private func shoot<V: View>(_ view: V, size: CGSize, name: String, style: UIUserInterfaceStyle, to folder: URL) async throws {
        let image = try await snapshot(view, size: size, style: style)
        try XCTUnwrap(image.pngData()).write(to: folder.appendingPathComponent("Prism-\(name).png"))
    }

    private func snapshot<V: View>(_ view: V, size: CGSize, style: UIUserInterfaceStyle) async throws -> UIImage {
        let scene = try XCTUnwrap(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first)
        let window = UIWindow(windowScene: scene)
        window.frame = CGRect(origin: .zero, size: size)
        window.windowLevel = .alert + 1
        window.overrideUserInterfaceStyle = style
        let host = UIHostingController(rootView: view.frame(width: size.width, height: size.height).ignoresSafeArea())
        host.view.backgroundColor = .clear
        host.safeAreaRegions = []
        window.backgroundColor = .clear
        window.rootViewController = host
        window.isHidden = false
        defer { window.isHidden = true }
        host.view.layoutIfNeeded()
        try await Task.sleep(nanoseconds: 700_000_000)
        let format = UIGraphicsImageRendererFormat()
        format.scale = 3; format.opaque = false; format.preferredRange = .standard
        return UIGraphicsImageRenderer(size: size, format: format).image { _ in
            _ = window.drawHierarchy(in: CGRect(origin: .zero, size: size), afterScreenUpdates: true)
        }
    }
}

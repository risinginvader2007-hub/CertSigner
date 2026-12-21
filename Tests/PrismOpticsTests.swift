import SwiftUI
import UIKit
import XCTest
@testable import CertSigner

/// The certificate and signing instrument: rules of the light, the marks and the numerals, plus renders
/// of every state for comparison with the approved design.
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
        XCTAssertEqual(position(rate: 120), position(rate: 60), accuracy: 0.01)
    }

    func testAnyReductionStopsMotion() {
        let alive = PrismLiveliness(onscreen: true, sceneActive: true, covered: false, reduceMotion: false, lowPower: false, hot: false)
        XCTAssertTrue(alive.allowsMotion)
        let changes: [WritableKeyPath<PrismLiveliness, Bool>] = [\.covered, \.reduceMotion, \.lowPower, \.hot]
        for key in changes { var s = alive; s[keyPath: key] = true; XCTAssertFalse(s.allowsMotion) }
        for key in [\PrismLiveliness.onscreen, \.sceneActive] { var s = alive; s[keyPath: key] = false; XCTAssertFalse(s.allowsMotion) }
    }

    // MARK: Instrument

    /// The light passes from mark to mark in a few steps; nothing is drawn again between two of them.
    func testTheInstrumentIsDrawnAFewTimesPerMark() {
        XCTAssertEqual(Set((0...7200).map { InstrumentOptics.ticks(Double($0) / 7200) }).count, 60 * 12 + 1)
        XCTAssertEqual(InstrumentOptics.ticks(0), 0)
        XCTAssertEqual(InstrumentOptics.ticks(1), 1)
        for odd in [-1, 2, .nan, .infinity] as [Double] { XCTAssertTrue((0...1).contains(InstrumentOptics.ticks(odd))) }
    }

    /// Regression, from an iPhone: in a light room the same run had dark engraved marks on a pale dial and a dull
    /// green light. It is one instrument: only its rim and its glass know which room it stands in.
    func testTheInstrumentIsTheSameObjectInBothRooms() async throws {
        let side = 316, shows: [(String, InstrumentOptics)] = [0.0, 1].flatMap { room in
            [("running-\(Int(room))", InstrumentOptics(state: InstrumentState(phase: .running, share: 0.62), darkness: room, accent: Accent(.aurora))),
             ("sweep-\(Int(room))", InstrumentOptics(state: .finished, join: 1, sweep: 0.5, darkness: room, accent: Accent(.aurora))),
             // A small app is signed before its marks could follow: they still light one after the other.
             ("quick-\(Int(room))", InstrumentOptics(state: .finished, share: 0.3, sweep: 0, darkness: room, accent: Accent(.aurora))),
             ("done-\(Int(room))", InstrumentOptics(state: .finished, join: 1, jewel: 1, darkness: room, accent: Accent(.aurora)))]
        }
        var seen: [String: [UInt8]] = [:]
        for (name, optics) in shows {
            // On the same page, so only the instrument can differ.
            var glass = optics
            glass.isReflection = true
            let view = ZStack { optics; glass }.frame(width: CGFloat(side), height: CGFloat(side)).background(Color.black)
            seen[name] = try pixels(try await snapshot(view, size: CGSize(width: side, height: side), style: .dark))
        }
        let wide = side * 3
        /// Brightness (or how much greener than red) between two shares of the ring, on the marks' own radius.
        func ring(_ name: String, _ from: Double, _ to: Double, green: Bool = false) throws -> [Double] {
            let bytes = try XCTUnwrap(seen[name])
            XCTAssertEqual(bytes.count, wide * wide * 4)
            var found: [Double] = []
            for step in 0..<4000 {
                let angle = (from + (to - from) * Double(step % 400) / 400) * 2 * .pi, radius = Double(wide) * 0.44 * (0.73 + 0.011 * Double(step / 400))
                let at = (Int(Double(wide) / 2 - cos(angle) * radius) * wide + Int(Double(wide) / 2 + sin(angle) * radius)) * 4
                let r = Double(bytes[at]), g = Double(bytes[at + 1]), b = Double(bytes[at + 2])
                found.append(green ? g - r : 0.3 * r + 0.59 * g + 0.11 * b)
            }
            return found.sorted()
        }
        for room in [0, 1] {
            let lit = try ring("running-\(room)", 0.03, 0.27), waiting = try ring("running-\(room)", 0.72, 0.82)
            print("INSTRUMENT room \(room): marks \(Int(lit[3800])) dial \(Int(lit[1600])), waiting \(Int(waiting[3800])) on \(Int(waiting[1600]))")
            XCTAssertGreaterThan(lit[3800], 200, "room \(room): lit marks are bright")
            XCTAssertLessThan(lit[1600], 120, "room \(room): on a dark dial")
            XCTAssertLessThan(waiting[3800], lit[3800] - 60, "room \(room): marks that wait are plainly different")
            XCTAssertGreaterThan(waiting[3800], waiting[1600] + 10, "room \(room): and can be seen")
            XCTAssertLessThan(try ring("quick-\(room)", 0.72, 0.82)[3800], lit[3800] - 60, "room \(room): the end doesn't light every mark at once")
            XCTAssertGreaterThan(try ring("sweep-\(room)", 0.50, 0.57, green: true)[3600], 60, "room \(room): the last light is a strong green")
        }
        for show in ["running", "sweep", "done"] {
            let light = try XCTUnwrap(seen["\(show)-0"]), dark = try XCTUnwrap(seen["\(show)-1"])
            var sum = 0, count = 0
            for y in stride(from: 0, to: wide, by: 3) {
                for x in stride(from: 0, to: wide, by: 3) where hypot(Double(x - wide / 2), Double(y - wide / 2)) < Double(wide) * 0.42 {
                    let at = (y * wide + x) * 4
                    sum += abs(Int(light[at + 1]) - Int(dark[at + 1])); count += 1
                }
            }
            print("INSTRUMENT \(show): \(Double(sum) / Double(count)) of 255 between the rooms")
            XCTAssertLessThan(Double(sum) / Double(count), 12, "\(show): the dial and the marks are the same in both rooms")
            XCTAssertGreaterThan(Double(sum) / Double(count), 0.5, "\(show): and the glass still shows which room it is in")
        }
    }

    private final class Feed: ObservableObject { @Published var state = InstrumentState() }

    private struct Fed: View {
        @ObservedObject var feed: Feed
        var body: some View { SigningInstrument(state: feed.state, icon: nil, name: "Tidepool", size: 316).background(Color.black) }
    }

    /// Regression: a small app is signed in a moment and its news come several to a frame. The last of them, that the
    /// app is saved, was the one that got lost: four open parts, a dark last mark, no light and no sign.
    func testNewsFasterThanTheScreenStillEndsInTheClosedRing() async throws {
        let size = CGSize(width: 316, height: 316)
        for end in [InstrumentState.finished, .stopped(at: .packaging, share: 0.5)] {
            let feed = Feed(), scene = try XCTUnwrap(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first)
            let window = UIWindow(windowScene: scene)
            window.frame = CGRect(origin: .zero, size: size)
            window.windowLevel = .alert + 1
            window.overrideUserInterfaceStyle = .dark
            let host = UIHostingController(rootView: Fed(feed: feed).ignoresSafeArea())
            host.safeAreaRegions = []
            window.rootViewController = host
            window.isHidden = false
            defer { window.isHidden = true }
            window.layoutIfNeeded()
            try await Task.sleep(for: .milliseconds(300))
            for step in 0..<400 {
                feed.state = InstrumentState(phase: .running, share: min(0.99, Double(step) / 400), activity: step)
                if step % 7 == 0 { await Task.yield() }
                if step % 50 == 0 { window.layoutIfNeeded() }
            }
            feed.state = end
            try await Task.sleep(for: .milliseconds(2200))
            let format = UIGraphicsImageRendererFormat()
            format.scale = 3; format.opaque = false; format.preferredRange = .standard
            let seen = try pixels(UIGraphicsImageRenderer(size: size, format: format).image { _ in
                _ = window.drawHierarchy(in: CGRect(origin: .zero, size: size), afterScreenUpdates: true)
            })
            // Opened on a run that is over, it stands finished.
            let expected = try pixels(try await snapshot(Fed(feed: feed), size: size, style: .dark))
            let far = zip(seen, expected).filter { abs(Int($0) - Int($1)) > 40 }.count
            print("INSTRUMENT after a rush, \(end.phase): \(far) of \(seen.count) values are elsewhere")
            XCTAssertLessThan(far, 300, "\(end.phase): it ends as if it had been watched all along")
        }
    }

    func testTheReflectionIsTheSameThroughoutARun() {
        let light = Accent(.aurora)
        let a = InstrumentOptics(state: InstrumentState(phase: .running, share: 0.2), darkness: 1, accent: light, isReflection: true)
        let b = InstrumentOptics(state: InstrumentState(phase: .running, share: 0.8, activity: 9), darkness: 1, accent: light, isReflection: true)
        XCTAssertNotEqual(a, b)
        XCTAssertEqual(a.drawn, b.drawn, "its glass isn't drawn again for a run")
    }

    // MARK: Numerals

    /// The days never touch the marks around them, whatever they are.
    func testTheDaysStayInsideTheCrystal() {
        for days in [0, 1, 7, 9, 10, 11, 12, 28, 30, 88, 99, 100, 111, 188, 212, 288, 365, 999, 1000, 1095] {
            let text = String(days), height = CrystalFigures.height(digits: text.count)
            XCTAssertTrue(CrystalFigures.fits(width: CrystalFigures.width(text) * height, height: height), "\(days)")
            XCTAssertGreaterThan(height, 0.2, "\(days) is readable")
            XCTAssertFalse(LineGlyphs.columns(text, pitch: CrystalFigures.pitch).allSatisfy(\.isEmpty), "\(days) is drawn")
        }
        XCTAssertEqual(CrystalFigures.height(digits: 1), CrystalFigures.height(digits: 2), "nine and ten are the same size")
    }

    func testADigitThatStaysDoesntMove() {
        let wide = LineGlyphs.figure("60", pitch: 1 / 9.5), cell = LineGlyphs.cells("60", pitch: 1 / 9.5)[0].count
        XCTAssertEqual(wide.count, cell * 2 + 1)
        XCTAssertTrue(wide[cell].isEmpty, "two wide digits have room between them")
        let twice = LineGlyphs.columns("212", pitch: CrystalFigures.pitch), two = LineGlyphs.columns("2", pitch: CrystalFigures.pitch)
        XCTAssertEqual(Array(twice.prefix(two.count)), two, "the same digit is the same lines")
        XCTAssertEqual(Array(twice.suffix(two.count)), two)
        for pitch in [0.1, 0.11, 0.12, 0.13] {
            let zero = LineGlyphs.columns("0", pitch: pitch)
            for (left, right) in zip(zero, zero.reversed()) {
                XCTAssertEqual(left.count, right.count, "a zero is the same left and right")
                for (one, other) in zip(left, right) { XCTAssertEqual(one.bottom - one.top, other.bottom - other.top, accuracy: 0.06) }
            }
        }
        let a = LineGlyphs.cells("212", pitch: 0.12), b = LineGlyphs.cells("211", pitch: 0.12)
        XCTAssertEqual(a.map(\.count), b.map(\.count))
        XCTAssertEqual(a[0], b[0])
        XCTAssertEqual(a[1], b[1])
        XCTAssertNotEqual(a[2], b[2])
    }

    func testANumberBecomesTheNextFromWhereverItIs() {
        let a = LineGlyphs.columns("99", pitch: 0.12), b = LineGlyphs.columns("212", pitch: 0.12), c = LineGlyphs.columns("7", pitch: 0.12)
        let first = LineMorph(from: a, origin: 0, to: b, start: 10)
        let end = first.columns(at: first.end).suffix(b.count).map { $0.filter { $0.bottom - $0.top > 0.001 } }
        XCTAssertEqual(end.map(\.count), b.map(\.count), "it ends as the new number")
        for (p, q) in zip(end.joined(), b.joined()) { XCTAssertEqual(p.top, q.top, accuracy: 1e-9); XCTAssertEqual(p.bottom, q.bottom, accuracy: 1e-9) }
        XCTAssertEqual(first.origin(at: 10), CGFloat(a.count - max(a.count, b.count)), accuracy: 0.001)
        let middle = 10.2, second = LineMorph(from: first.columns(at: middle), origin: first.origin(at: middle), to: c, start: middle)
        for (x, y) in zip(first.columns(at: middle), second.columns(at: middle).suffix(first.columns(at: middle).count)) {
            for (p, q) in zip(x, y) { XCTAssertEqual(p.top, q.top, accuracy: 0.001); XCTAssertEqual(p.bottom, q.bottom, accuracy: 0.001) }
        }
    }

    // MARK: Dial

    /// The two things the shader reads from the share, in its own arithmetic.
    private func drawn(_ share: Double) -> [Float] {
        let t = Float(share) * 52
        let lead: Float = share >= 0.001 ? floor(t + 0.001) - 1 : -1
        return [Float((0..<52).filter { t >= Float($0) + 0.5 }.count), lead]
    }

    func testRoundingTheShareNeverChangesTheDial() {
        for step in 0...12_480 {
            let share = Double(step) / 12_480
            XCTAssertEqual(drawn(PrismOptics.ticks(share)), drawn(share), "share \(share)")
        }
        XCTAssertEqual(Set((0...12_480).map { PrismOptics.ticks(Double($0) / 12_480) }).count, 105, "the empty dial and two pictures per tick")
        for odd in [-1, 2, .nan, .infinity] as [Double] { XCTAssertTrue((0...1.01).contains(PrismOptics.ticks(odd))) }
    }

    /// The same, on the pixels: the shader with the exact share against the view that rounds it.
    func testRoundedSharesAreDrawnIdentically() async throws {
        let shares = [1.0, 17, 30, 51.5].flatMap { tick in [-0.02, 0.02, 0.3].map { (tick + $0) / 52 } }
        func optics(_ share: Double) -> PrismOptics {
            PrismOptics(darkness: 1, fraction: share, accent: Accent(.aurora).emitted(dark: true), lensRadius: 60, lensCenter: .zero)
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

    func testShadersCompile() async throws {
        try await PrismOptics(darkness: 1, fraction: 0.5, accent: PrismOptics.expiring, days: 12)
            .shader(size: CGSize(width: 358, height: 226), scale: 3).compile(as: .colorEffect)
        for isReflection in [false, true] {
            try await InstrumentOptics(state: .init(), darkness: 1, accent: Accent(.aurora), isReflection: isReflection)
                .shader(size: CGSize(width: 316, height: 316), scale: 3).compile(as: .colorEffect)
        }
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
                let slab = PrismOptics(material: face.material, darkness: room, fraction: face.remaining, accent: face.accent(Accent(.aurora), dark: style == .dark), days: face.days)
                    .frame(width: 358, height: 226)
                try await shoot(slab, size: CGSize(width: 358, height: 226), name: "Optics-\(name)-\(mode)", style: style, to: output)
            }
            let ground = style == .dark ? Color(red: 0.07, green: 0.07, blue: 0.075) : Color(red: 0.92, green: 0.905, blue: 0.885)
            let cards = VStack(spacing: 24) { ForEach(states.indices, id: \.self) { PrismCertificateCard(face: states[$0].1) } }.padding(16)
            try await shoot(cards.background(ground), size: CGSize(width: 440, height: 1440), name: "Optics-cards-\(mode)", style: style, to: output)
            let large = PrismCertificateCard(face: face(.obsidian, .valid, 212, 0.58)).padding(16).background(ground)
                .environment(\.dynamicTypeSize, .accessibility3)
            try await shoot(large, size: CGSize(width: 440, height: 760), name: "Optics-card-accessibility-\(mode)", style: style, to: output)
            let states: [InstrumentState] = [InstrumentState(phase: .running, share: 0.19), InstrumentState(phase: .running, share: 0.4, isEstimated: true, activity: 4),
                                            .finished, .stopped(at: .packaging, share: 0.5)]
            let runs = LazyVGrid(columns: [GridItem(.fixed(380)), GridItem(.fixed(380))], spacing: 20) {
                ForEach(states.indices, id: \.self) {
                    SigningInstrument(state: states[$0], icon: DemoWorld.icon(symbol: "water.waves", colors: [0x5CCBF6, 0x1E4FD8]), name: "Tidepool", size: 316)
                }
            }
            .padding(16).background(ground)
            try await shoot(runs, size: CGSize(width: 800, height: 760), name: "Optics-instrument-\(mode)", style: style, to: output)
        }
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

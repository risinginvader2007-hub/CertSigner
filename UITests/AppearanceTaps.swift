import notify
import XCTest

/// Changing between Light, Dark and System, looked at while it happens. The simulator's animations are ten
/// times slower meanwhile, and what is judged are the pixels of the screen itself: on a phone the tracks of the
/// controls kept the old look until the page had long changed, then jumped, and the thumb was there twice.
extension CertSignerUITests {
    func testChangingTheLookIsOneMovement() {
        followTheLook([("Light", "Dark"), ("Dark", "System"), ("System", "Dark"), ("Dark", "Light")])
    }

    /// The same with the blended accents open: another thumb, another track, a taller page.
    func testChangingTheLookIsOneMovementWithBlendedAccents() {
        followTheLook([("Light", "Dark"), ("Dark", "Light")], blended: true)
    }

    /// Turned round half way: it goes back from where it is.
    func testTheLookCanChangeItsMind() {
        launch()
        openAppearance()
        slowly {
            let tracks = Tracks(self)
            tracks.places["Dark"]?.tap()
            settle(0.8)
            tracks.places["Light"]?.tap()
            let seen = watch(4)
            XCTAssertGreaterThan(seen.count, 6, "it was seen on its way, or this proves nothing")
            for (n, picture) in seen.enumerated() {
                picture.save("Look-mind-\(String(format: "%02d", n))")
                let thumbs = picture.runs(tracks)
                XCTAssertLessThan(thumbs.count, 2, "picture \(n): there is one choice, not two")
                XCTAssertTrue(thumbs.allSatisfy { $0.isEven && $0.width < tracks.segment * 1.1 }, "picture \(n): it isn't drawn twice")
            }
            // One picture may catch it when it can't be told from its track (see `followTheLook`).
            XCTAssertLessThan(seen.filter { $0.runs(tracks).isEmpty }.count, 2, "there is a choice")
            for (one, next) in zip(seen, seen.dropFirst()) {
                XCTAssertLessThan(abs(next.gray(tracks.ground) - one.gray(tracks.ground)), 110, "the page jumps")
            }
            guard let last = seen.last else { return }
            XCTAssertGreaterThan(last.gray(tracks.ground), 200)
            XCTAssertGreaterThan(last.gray(tracks.edge("Light", "Dark")), 200)
        }
    }

    func openAppearance() {
        app.tabBars.buttons["Settings"].tap()
        scrollTo("Appearance").tap()
        _ = button("Dark")
        settle(1.5)
    }

    func followTheLook(_ ways: [(String, String)], blended: Bool = false) {
        let name = blended ? "blended" : "solid"
        continueAfterFailure = true
        launch()
        openAppearance()
        if blended {
            button("Blended", beginning: true).tap()
            settle(1.5)
        }
        slowly {
            let tracks = Tracks(self)
            for (from, to) in ways {
                // A busy simulator can be too slow to be caught on the way: then it is done again, and every time is judged.
                var between = 0, attempt = 0
                while between < 3, attempt < 5 {
                    if attempt > 0 {
                        tracks.places[from]?.tap()
                        settle(5)
                    }
                    guard let start = Pixels(XCUIScreen.main.screenshot()) else { return XCTFail("no picture") }
                    tracks.places[to]?.tap()
                    let seen = watch(5), way = "\(from) to \(to)", track = tracks.edge(from, to)
                    guard let end = seen.last else { return XCTFail("no pictures") }
                    for (n, picture) in seen.enumerated() { picture.save("Look-\(name)-\(from)-\(to)-\(attempt)\(String(format: "%02d", n))") }
                    // How far a place has come from the old look to the new one.
                    func come(_ place: CGPoint, _ picture: Pixels) -> Double {
                        let a = start.gray(place), b = end.gray(place)
                        return abs(b - a) < 1 ? -9 : (picture.gray(place) - a) / (b - a)
                    }
                    // The simulator on CI draws a few frames a second, and what Metal draws can be one behind: a track may
                    // stand where the page stood in the picture before, never further back.
                    var before = 0.0
                    between = 0
                    for (n, picture) in seen.enumerated() {
                        let page = come(tracks.ground, picture), one = come(track, picture), two = come(tracks.other, picture)
                        let thumbs = picture.runs(tracks)
                        print("LOOK \(name) \(way) \(n): page \(String(format: "%.2f", page)) theme \(String(format: "%.2f", one)) accent \(String(format: "%.2f", two)) thumbs \(thumbs.map { "\(Int($0.width))@\(Int($0.x))\($0.isEven ? "" : "!")" })")
                        if page > 0.08, page < 0.92 { between += 1 }
                        for (name, track) in [("theme", one), ("accent", two)] {
                            XCTAssertGreaterThan(track, min(before, page) - 0.12, "\(way), picture \(n): the \(name)'s track keeps up with the page")
                            XCTAssertLessThan(track, page + 0.15, "\(way), picture \(n): the \(name)'s track isn't ahead of the page")
                        }
                        // Half way the thumb is hardly brighter than its track. In a picture where the track is that one frame
                        // behind there can be nothing between them to see: then none may be found, but never two.
                        if thumbs.isEmpty { XCTAssertGreaterThan(page - one, 0.08, "\(way), picture \(n): there is one choice") }
                        XCTAssertLessThan(thumbs.count, 2, "\(way), picture \(n): there is one choice, not two")
                        XCTAssertTrue(thumbs.allSatisfy { $0.isEven && $0.width < tracks.segment * 1.1 }, "\(way), picture \(n): it isn't drawn twice")
                        XCTAssertGreaterThan(page, before - 0.04, "\(way), picture \(n): no flash back")
                        before = page
                    }
                    let rest = end.gray(tracks.ground)
                    XCTAssertTrue(to == "Dark" ? rest < 30 : rest > 200, "\(way): it ends in the new look")
                    attempt += 1
                }
                XCTAssertGreaterThan(between, 2, "\(from) to \(to): it was seen on its way, or this proves nothing")
            }
        }
    }

    /// The simulator's own Slow Animations, for as long as `work` lasts.
    func slowly(_ work: () -> Void) {
        let name = "com.apple.UIKit.SimulatorSlowMotionAnimationState"
        var token: Int32 = 0
        XCTAssertEqual(notify_register_check(name, &token), 0)
        func set(_ on: Bool) {
            notify_set_state(token, on ? 1 : 0)
            notify_post(name)
            settle(0.5)
        }
        set(true)
        work()
        set(false)
        notify_cancel(token)
    }

    func watch(_ seconds: Double) -> [Pixels] {
        let end = Date().addingTimeInterval(seconds)
        var shots: [XCUIScreenshot] = []
        while Date() < end { shots.append(XCUIScreen.main.screenshot()) }
        return shots.compactMap { Pixels($0) }
    }

    /// Where to look, found while the page rests.
    struct Tracks {
        let places: [String: XCUICoordinate]
        let first: CGRect
        let last: CGRect
        /// In the track of the control below, where its thumb isn't.
        let other: CGPoint
        var ground: CGPoint { CGPoint(x: 6, y: first.midY) }
        var segment: CGFloat { first.width }

        init(_ taps: AppTaps) {
            var places: [String: XCUICoordinate] = [:], frames: [String: CGRect] = [:]
            for name in ["System", "Light", "Dark"] {
                let frame = taps.button(name).frame
                frames[name] = frame
                places[name] = taps.spot(frame.midX, frame.midY)
            }
            let free = ["Solid", "Blended"].map { taps.button($0, beginning: true) }.first { !$0.isSelected }?.frame ?? .zero
            self.places = places
            first = frames["System"] ?? .zero
            last = frames["Dark"] ?? .zero
            other = CGPoint(x: free.minX + 14, y: free.midY)
        }

        /// The edge of the theme's track, on the side the choice isn't.
        func edge(_ one: String, _ two: String) -> CGPoint {
            one == "System" || two == "System" ? CGPoint(x: last.maxX + 2, y: last.midY) : CGPoint(x: first.minX - 2, y: first.midY)
        }
    }

    struct Pixels {
        struct Run { let x: CGFloat, width: CGFloat, isEven: Bool }
        private let width: Int, height: Int, bytes: [UInt8], image: UIImage

        /// One pixel a point.
        init?(_ shot: XCUIScreenshot) {
            image = shot.image
            guard let picture = image.cgImage else { return nil }
            width = Int(image.size.width); height = Int(image.size.height)
            var bytes = [UInt8](repeating: 0, count: width * height)
            let (w, h) = (width, height)
            let drawn = bytes.withUnsafeMutableBytes { buffer -> Bool in
                guard let context = CGContext(data: buffer.baseAddress, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w,
                                              space: CGColorSpaceCreateDeviceGray(), bitmapInfo: CGImageAlphaInfo.none.rawValue) else { return false }
                context.interpolationQuality = .low
                context.draw(picture, in: CGRect(x: 0, y: 0, width: w, height: h))
                return true
            }
            guard drawn else { return nil }
            self.bytes = bytes
        }

        func gray(_ place: CGPoint) -> Double {
            let x = min(width - 1, max(0, Int(place.x))), y = min(height - 1, max(0, Int(place.y)))
            return Double(bytes[y * width + x])
        }

        /// What is brighter than the theme's track over the pictures and words in it: the thumb, once.
        func runs(_ tracks: Tracks) -> [Run] {
            let y = tracks.first.minY + 6, from = Int(tracks.first.minX) - 2, to = Int(tracks.last.maxX) + 2
            let values = (from...to).map { gray(CGPoint(x: CGFloat($0), y: y)) }
            // The track's own colour: what most of the line is.
            let track = values.sorted()[values.count / 3]
            var runs: [Run] = [], start: Int?
            for (n, value) in (values + [track]).enumerated() {
                if value > track + 9 { start = start ?? n; continue }
                if let begin = start, n - begin > 12 {
                    let inside = values[(begin + 5)..<(n - 5)]
                    runs.append(Run(x: CGFloat(from + begin), width: CGFloat(n - begin), isEven: (inside.max() ?? 0) - (inside.min() ?? 0) < 12))
                }
                start = nil
            }
            return runs
        }

        func save(_ name: String) {
            guard let folder = ProcessInfo.processInfo.environment["CS_SCREENSHOTS"], !folder.isEmpty else { return }
            let size = CGSize(width: 330, height: 330 * image.size.height / image.size.width)
            let small = UIGraphicsImageRenderer(size: size).image { _ in image.draw(in: CGRect(origin: .zero, size: size)) }
            try? small.jpegData(compressionQuality: 0.85)?.write(to: URL(fileURLWithPath: folder).appendingPathComponent("\(name).jpg"))
        }
    }
}

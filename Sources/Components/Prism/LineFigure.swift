import CoreText
import SwiftUI
import UIKit

/// Numerals made of lines. A digit is drawn once in the system's wide face and read back as vertical
/// strokes: one every `pitch`, broken where the glyph is. Everything here is in shares of the digits' height.
@MainActor
enum LineGlyphs {
    struct Run: Equatable {
        var top: CGFloat
        var bottom: CGFloat
    }

    /// The strokes of one column, top to bottom.
    typealias Column = [Run]

    private struct Key: Hashable { let text: String; let pitch: CGFloat }
    private static var cache: [Key: [Column]] = [:]
    /// The height digits are read at.
    private static let sample = 240

    /// `text` as one word, trimmed to its ink. Each character is read by itself and stands one line's width
    /// from the next, so the same digit is always the same lines.
    static func columns(_ text: String, pitch: CGFloat) -> [Column] {
        guard text.count > 1 else { return character(text, pitch: pitch) }
        return Array(text.map { character(String($0), pitch: pitch) }.joined(separator: [[]]))
    }

    private static func character(_ text: String, pitch: CGFloat) -> [Column] {
        let key = Key(text: text, pitch: pitch)
        if let known = cache[key] { return known }
        if cache.count > 400 { cache.removeAll() }
        let made = read(text, pitch: pitch)
        cache[key] = made
        return made
    }

    /// Every character in a cell of the same width, so a digit that stays the same never moves.
    static func cells(_ text: String, pitch: CGFloat) -> [[Column]] {
        let width = digitColumns(pitch)
        return text.map { character in
            let own = columns(String(character), pitch: pitch)
            let count = character.isNumber ? max(width, own.count) : max(own.count + 1, 2), before = (count - own.count) / 2
            return (0..<count).map { own.indices.contains($0 - before) ? own[$0 - before] : [] }
        }
    }

    /// The cells side by side with one line's room between them: two wide digits never read as one shape.
    static func figure(_ text: String, pitch: CGFloat) -> [Column] { Array(cells(text, pitch: pitch).joined(separator: [[]])) }

    private static func digitColumns(_ pitch: CGFloat) -> Int { "0123456789".map { columns(String($0), pitch: pitch).count }.max() ?? 1 }

    private static let font: UIFont = {
        let wide = UIFont.systemFont(ofSize: CGFloat(sample) * 1.4, weight: .bold, width: .expanded)
        let even = [[UIFontDescriptor.FeatureKey.type: kNumberSpacingType, .selector: kMonospacedNumbersSelector]]
        return UIFont(descriptor: wide.fontDescriptor.addingAttributes([.featureSettings: even]), size: 0)
    }()

    private static func line(_ text: String) -> CTLine {
        CTLineCreateWithAttributedString(NSAttributedString(string: text, attributes: [
            // Without it the text is drawn black, whatever colour the context has: nothing to read back.
            .font: font, NSAttributedString.Key(kCTForegroundColorFromContextAttributeName as String): true
        ]))
    }

    /// Where a "1" stands in its cell, its stem's middle.
    private static let stem: CGFloat = CTLineGetBoundsWithOptions(line("1"), .useGlyphPathBounds).maxX - font.capHeight * 0.11

    /// The approved 1 has a foot and the system's wide face has none: cut into lines it would be a post
    /// with a gap on either side.
    private static func feet(_ text: String, in line: CTLine) -> [CGRect] {
        text.enumerated().filter { $0.element == "1" }.map { index, _ in
            let start = CTLineGetOffsetForStringIndex(line, index, nil), cell = CTLineGetOffsetForStringIndex(line, index + 1, nil) - start
            return CGRect(x: start + stem - cell * 0.36, y: 0, width: cell * 0.72, height: font.capHeight * 0.155)
        }
    }

    private struct Bitmap {
        var width = 0
        var height = 0
        var ink: [UInt8] = []
        func isInk(_ x: Int, _ y: Int) -> Bool { ink[y * width + x] > 127 }
    }

    private static func draw(_ text: String) -> Bitmap {
        let line = Self.line(text), glyphs = CTLineGetBoundsWithOptions(line, .useGlyphPathBounds)
        guard glyphs.width.isFinite, glyphs.width > 0 else { return Bitmap() }
        let feet = Self.feet(text, in: line), bounds = feet.reduce(glyphs) { $0.union($1) }
        var map = Bitmap(width: Int(bounds.width.rounded(.up)) + 4, height: Int(font.capHeight * 1.5))
        map.ink = [UInt8](repeating: 0, count: map.width * map.height)
        let base = font.capHeight * 0.25
        map.ink.withUnsafeMutableBytes { buffer in
            guard let context = CGContext(data: buffer.baseAddress, width: map.width, height: map.height, bitsPerComponent: 8, bytesPerRow: map.width,
                                          space: CGColorSpaceCreateDeviceGray(), bitmapInfo: CGImageAlphaInfo.none.rawValue) else { return }
            context.setFillColor(gray: 1, alpha: 1)
            context.textPosition = CGPoint(x: 2 - bounds.minX, y: base)
            CTLineDraw(line, context)
            for foot in feet { context.fill(foot.offsetBy(dx: 2 - bounds.minX, dy: base)) }
        }
        return map
    }

    /// The rows a zero fills, so every character is measured by the same height.
    private static let rows: ClosedRange<Int> = {
        let zero = draw("0")
        let inked = (0..<zero.height).filter { y in (0..<zero.width).contains { zero.isInk($0, y) } }
        return (inked.first ?? 0)...(inked.last ?? 1)
    }()

    private static func read(_ text: String, pitch: CGFloat) -> [Column] {
        let map = draw(text), rows = rows, height = CGFloat(rows.count)
        let inked = (0..<map.width).filter { x in rows.contains { map.isInk(x, $0) } }
        guard let first = inked.first, let last = inked.last else { return [] }
        let width = CGFloat(last - first + 1), step = pitch * height, count = max(1, Int((width / step).rounded()))
        // Centred, so what doesn't divide evenly is shared by both sides: an 8 stays the same left and right.
        let edge = CGFloat(first) + (width - CGFloat(count) * step) / 2
        return (0..<count).map { index in
            let x = min(last, max(first, Int(edge + (CGFloat(index) + 0.5) * step)))
            var runs: Column = [], start: Int?
            for y in rows.lowerBound...(rows.upperBound + 1) {
                let on = y <= rows.upperBound && map.isInk(x, y)
                if on, start == nil { start = y }
                if !on, let from = start {
                    if CGFloat(y - from) / height > pitch * 0.45 {
                        runs.append(Run(top: CGFloat(from - rows.lowerBound) / height, bottom: CGFloat(y - rows.lowerBound) / height))
                    }
                    start = nil
                }
            }
            return Array(runs.prefix(3))
        }
    }

    /// The strokes of `columns` at a size, the first one starting at `origin`.
    static func path(_ columns: [Column], origin: CGPoint = .zero, height: CGFloat, pitch: CGFloat) -> Path {
        let step = pitch * height, width = step * 0.5
        return Path { path in
            for (index, column) in columns.enumerated() {
                for run in column where (run.bottom - run.top) * height >= 0.6 {
                    path.addRoundedRect(in: CGRect(x: origin.x + CGFloat(index) * step + (step - width) / 2, y: origin.y + run.top * height,
                                                   width: width, height: (run.bottom - run.top) * height),
                                        cornerSize: CGSize(width: width / 2, height: width / 2))
                }
            }
        }
    }
}

/// How one number becomes the next: every line grows or shrinks to its new length, left to right. It can
/// be sent somewhere else at any moment and goes on from what is on screen.
struct LineMorph: Equatable {
    static let duration: TimeInterval = 0.46

    /// Right-aligned pairs of columns with the same number of strokes in each.
    private(set) var from: [LineGlyphs.Column]
    private(set) var to: [LineGlyphs.Column]
    private(set) var start: TimeInterval
    private let stagger: TimeInterval
    /// Where the first column stands, in columns from the edge of the new number.
    private let origins: (from: CGFloat, to: CGFloat)

    static func == (a: LineMorph, b: LineMorph) -> Bool { a.start == b.start && a.to == b.to }

    /// `origin`: where the first of `old` stands now.
    init(from old: [LineGlyphs.Column], origin: CGFloat, to new: [LineGlyphs.Column], start: TimeInterval) {
        let count = max(old.count, new.count)
        origins = (origin - CGFloat(count - old.count), -CGFloat(count - new.count))
        func padded(_ c: [LineGlyphs.Column]) -> [LineGlyphs.Column] { Array(repeating: [], count: count - c.count) + c }
        let pairs = zip(padded(old), padded(new)).map { (Self.matched($0, like: $1), Self.matched($1, like: $0)) }
        from = pairs.map(\.0)
        to = pairs.map(\.1)
        self.start = start
        stagger = min(0.022, 0.24 / Double(max(1, count)))
    }

    var end: TimeInterval { start + Self.duration + Double(to.count) * stagger }

    func origin(at time: TimeInterval) -> CGFloat {
        let t = min(1, max(0, (time - start) / (end - start))), k = CGFloat(t < 0.5 ? 4 * t * t * t : 1 - pow(-2 * t + 2, 3) / 2)
        return origins.from + (origins.to - origins.from) * k
    }

    func columns(at time: TimeInterval) -> [LineGlyphs.Column] {
        zip(from, to).enumerated().map { index, pair in
            let t = min(1, max(0, (time - start - Double(index) * stagger) / Self.duration)), k = CGFloat(1 - pow(1 - t, 4))
            return zip(pair.0, pair.1).map { a, b in .init(top: a.top + (b.top - a.top) * k, bottom: a.bottom + (b.bottom - a.bottom) * k) }
        }
    }

    /// `column` with as many strokes as `other`; those it doesn't have are points where they will grow from.
    private static func matched(_ column: LineGlyphs.Column, like other: LineGlyphs.Column) -> LineGlyphs.Column {
        var result = column
        let middle = other.isEmpty ? 0.5 : (other[0].top + other[other.count - 1].bottom) / 2
        while result.count < other.count {
            let point = result.last?.bottom ?? middle
            result.append(.init(top: point, bottom: point))
        }
        return result
    }
}

/// A live number in lines. Spoken as the number and its unit.
struct LineFigure: View {
    let value: String
    /// "days" after the number, for VoiceOver.
    var unit: String?
    var height: CGFloat = 46
    var color: Color = Prism.ink
    var alignment: HorizontalAlignment = .leading
    var pitch: CGFloat = 1 / 9.5
    /// A number that never changes while it is shown needs no equal cells: its digits stand evenly.
    var isFixed = false

    init(_ value: String, unit: String? = nil, height: CGFloat = 46, color: Color = Prism.ink, alignment: HorizontalAlignment = .leading, isFixed: Bool = false) {
        self.isFixed = isFixed
        self.value = value
        self.unit = unit
        self.height = height
        self.color = color
        self.alignment = alignment
    }

    init(_ value: Int, unit: String? = nil, height: CGFloat = 46, color: Color = Prism.ink, alignment: HorizontalAlignment = .leading) {
        self.init("\(value)", unit: unit, height: height, color: color, alignment: alignment)
    }

    @State private var morph: LineMorph?
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @ScaledMetric(relativeTo: .largeTitle) private var textScale: CGFloat = 1

    private static var now: TimeInterval { ProcessInfo.processInfo.systemUptime }
    private func columns(_ text: String) -> [LineGlyphs.Column] { isFixed ? LineGlyphs.columns(text, pitch: pitch) : LineGlyphs.figure(text, pitch: pitch) }

    var body: some View {
        let settled = columns(value), height = height * min(1.35, max(0.9, textScale)), step = height * pitch
        // Frames are asked for only while a line is moving.
        TimelineView(.animation(paused: morph == nil)) { _ in
            let time = Self.now
            LineGlyphs.path(morph?.columns(at: time) ?? settled, origin: CGPoint(x: (morph?.origin(at: time) ?? 0) * step, y: 0), height: height, pitch: pitch)
                .fill(color)
        }
        .frame(width: CGFloat(settled.count) * step, height: height, alignment: .topLeading)
        .onChange(of: value) { old, new in
            guard !reduceMotion else { morph = nil; return }
            let time = Self.now, next = columns(new), before = columns(old), room = CGFloat(next.count - before.count)
            let resting = alignment == .trailing ? room : alignment == .center ? room / 2 : 0
            // The number on screen is where it is, measured from the new number's edge.
            let origin = morph.map { $0.origin(at: time) + (alignment == .leading ? 0 : alignment == .center ? room / 2 : room) } ?? resting
            morph = LineMorph(from: morph?.columns(at: time) ?? before, origin: origin, to: next, start: time)
        }
        .task(id: morph) {
            guard let morph else { return }
            try? await Task.sleep(for: .seconds(max(0, morph.end - Self.now)))
            if !Task.isCancelled { self.morph = nil }
        }
        // Digits read the same in every language.
        .environment(\.layoutDirection, .leftToRight)
        .accessibilityElement()
        .accessibilityLabel(unit.map { "\(value) \($0)" } ?? value)
        .accessibilityAddTraits(.isStaticText)
    }
}

/// The days that are left, as they are printed under a certificate's crystal. One size for each number
/// of digits, solved so the corners of the widest one stay clear of the marks around it.
@MainActor
enum CrystalFigures {
    /// Shares of the crystal's radius (Line v10.3, `CRYSTAL.cert`).
    static let info: CGFloat = 0.70, largest: CGFloat = 0.385, gap: CGFloat = 0.075, label: CGFloat = 0.118, lift: CGFloat = 0.012
    static let pitch: CGFloat = 1 / 8.2
    static let side: CGFloat = 512

    private static var sizes: [Int: CGFloat] = [:]
    private static var images: [Int: Image] = [:]

    /// How tall digits are when there are this many of them.
    static func height(digits: Int) -> CGFloat {
        let digits = max(2, digits) // 9 and 10 look the same size
        if let known = sizes[digits] { return known }
        var samples = (0...9).map { String(repeating: "\($0)", count: digits) }
        if digits == 2 { samples += (0...9).map(String.init) }
        if digits == 3 { samples += ["212", "365", "188", "288", "100", "111"] }
        if digits == 4 { samples += ["1095", "1000"] }
        let widest = samples.map { width($0) }.max() ?? 1
        var height = largest
        while height > 0.12, !fits(width: widest * height, height: height) { height -= 0.0025 }
        sizes[digits] = height
        return height
    }

    /// Shares of the digits' height.
    static func width(_ text: String) -> CGFloat { CGFloat(LineGlyphs.columns(text, pitch: pitch).count) * pitch }

    static func fits(width: CGFloat, height: CGFloat) -> Bool {
        let total = height + gap + label * 0.72
        return width / 2 <= 0.56 && hypot(width / 2, total / 2 + lift) <= info - 0.012
    }

    /// The picture the shader lays on the dial; it spans the crystal's diameter.
    static func image(days: Int) -> Image {
        if let known = images[days] { return known }
        if images.count > 24 { images.removeAll() }
        let text = String(days), radius = side / 2, height = height(digits: text.count) * radius
        let columns = LineGlyphs.columns(text, pitch: pitch), total = height + (gap + label * 0.72) * radius
        let top = radius - total / 2 - lift * radius, left = radius - CGFloat(columns.count) * pitch * height / 2
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        format.opaque = false
        let picture = UIGraphicsImageRenderer(size: CGSize(width: side, height: side), format: format).image { context in
            UIColor.white.setFill()
            context.cgContext.addPath(LineGlyphs.path(columns, origin: CGPoint(x: left, y: top), height: height, pitch: pitch).cgPath)
            context.cgContext.fillPath()
            let font = UIFont.monospacedSystemFont(ofSize: label * radius, weight: .semibold), tracking = 0.026 * radius
            let word = NSAttributedString(string: days == 1 ? "DAY" : "DAYS", attributes: [.font: font, .kern: tracking, .foregroundColor: UIColor.white])
            let width = word.size().width - tracking
            word.draw(at: CGPoint(x: radius - width / 2, y: top + total - font.ascender))
        }
        let image = Image(uiImage: picture)
        images[days] = image
        return image
    }

    /// A picture with nothing on it, for a crystal that shows no number.
    static let none = Image(uiImage: UIGraphicsImageRenderer(size: CGSize(width: 1, height: 1), format: {
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        format.opaque = false
        return format
    }()).image { _ in })
}

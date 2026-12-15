import CoreGraphics
import Foundation
import SwiftUI
import simd

/// Turns any app icon into a cover: the icon fills the band, its shapes are redrawn crisply when the
/// bitmap is small, everything is held to one tonal range with fine relief lines, and it fades into a
/// deep version of the icon's own main colour until the words on it read. Made on the iPhone, the same
/// every time, with nothing set by hand per icon.
enum CoverArt {
    /// Where the words are. The cover is darkened until white text passes there.
    struct Layout: Hashable, Sendable {
        var width = 390
        var height = 324
        /// Text starts at this share of the height.
        var text: Float = 0.65
        static let source = Layout()
        static let app = Layout(height: 270, text: 0.50)
        static let page = Layout(height: 290, text: 0.55)
    }

    /// What body text (4.5:1) and the 33 pt title (3:1) need, with a little room.
    static let textContrast: Float = 4.6
    static let titleContrast: Float = 3.1
    /// Part of every cache name: raise it when the recipe changes.
    static let recipe = 1

    struct Result {
        let image: CGImage
        /// Measured against the lightest half per cent under the words.
        let textContrast: Float
        let titleContrast: Float
    }

    // MARK: Recipe

    static func render(icon: CGImage?, name: String, layout: Layout, scale: Int = 2) -> Result? {
        guard let icon, let bitmap = CoverBitmap(icon: icon) else { return plate(name: name, layout: layout, scale: scale) }
        let regions = CoverRegions(bitmap.scaled(to: 96))
        let deep = regions.deep
        let w = layout.width * scale, h = layout.height * scale
        let side = max(Int(Float(w) * 1.16), h)

        // Keep the subject a little right of centre and above the words.
        let centre = bitmap.scaled(to: 64).centreOfInterest
        let x = min(max(Int(centre.x * Float(side) - Float(w) * 0.54), 0), side - w)
        let y = min(max(Int(centre.y * Float(side) - Float(h) * 0.40), 0), side - h)
        var picture = rebuild(bitmap, regions, side: side, x: x, y: y, w: w, h: h)

        let lines = relief(picture, w: w, h: h, scale: scale)
        let hue: SIMD3<Float> = deep / max(deep.max(), 0.05) * 0.62 + SIMD3(repeating: 0.30)
        for i in picture.indices {
            var c = picture[i]
            let g = luma(c), grey = SIMD3<Float>(repeating: g)
            c = simd_clamp(grey + (c - grey) * 1.14, .zero, .one)
            // Pale areas borrow the icon's own hue, so a white icon is not a white page.
            let pale = clamp((g - 0.55) / 0.4) * clamp(1 - (c.max() - c.min()) * 1.8)
            c = simd_mix(c, hue, SIMD3(repeating: 0.40 * pale))
            c = c * (1 - 0.34 * g) + SIMD3(repeating: 0.02)
            picture[i] = c * (1 - 0.20 * lines[i])
        }
        return finish(picture, deep: deep, layout: layout, scale: scale)
    }

    /// No icon: the same print with nothing on it, in a hue taken from the app's name.
    private static func plate(name: String, layout: Layout, scale: Int) -> Result? {
        let hue = hue(for: name)
        let top = rgb(h: hue, s: 0.56, v: 0.52), deep = rgb(h: hue, s: 0.62, v: 0.22)
        let w = layout.width * scale, h = layout.height * scale
        let lamp = SIMD2<Float>(Float(layout.width) * 0.70, Float(layout.height) * 0.34)
        var picture = [SIMD3<Float>](repeating: .zero, count: w * h)
        var light = picture
        for y in 0..<h {
            for x in 0..<w {
                let p = SIMD2<Float>(Float(x), Float(y)) / Float(scale) - lamp
                let b = clamp(1.15 - simd_length(p) / 230)
                light[y * w + x] = SIMD3(repeating: b)
                picture[y * w + x] = deep + (top - deep) * b
            }
        }
        let lines = relief(light, w: w, h: h, scale: scale)
        for i in picture.indices { picture[i] *= 1 - 0.21 * lines[i] }
        return finish(picture, deep: deep, layout: layout, scale: scale)
    }

    private static func hue(for name: String) -> Float {
        Float(name.unicodeScalars.reduce(0) { $0 + Int($1.value) } * 47 % 360) / 360
    }

    /// The same hue for the small tile that stands in for a missing icon.
    static func tile(for name: String) -> [Color] {
        [rgb(h: hue(for: name), s: 0.56, v: 0.58), rgb(h: hue(for: name), s: 0.62, v: 0.38)]
            .map { Color(red: Double($0.x), green: Double($0.y), blue: Double($0.z)) }
    }

    /// Fades into the deep colour, only as far as the words need.
    private static func finish(_ picture: [SIMD3<Float>], deep: SIMD3<Float>, layout: Layout, scale: Int) -> Result? {
        let w = layout.width * scale, h = layout.height * scale
        // One sample per point is what the eye reads as "behind the text".
        var points = [SIMD3<Float>](repeating: .zero, count: layout.width * layout.height)
        for y in 0..<h {
            for x in 0..<w { points[(y / scale) * layout.width + x / scale] += picture[y * w + x] }
        }
        let area = Float(scale * scale)
        for i in points.indices { points[i] /= area }

        let words = Int(Float(layout.height) * layout.text)..<layout.height
        var boost: Float = 0, text: Float = 0, title: Float = 0
        for step in 0...10 {
            boost = Float(step) / 10
            text = contrast(points, rows: words, columns: 0..<layout.width, deep: deep, boost: boost, layout: layout)
            title = contrast(points, rows: 60..<98, columns: 18..<160, deep: deep, boost: boost, layout: layout)
            if text >= textContrast, title >= titleContrast { break }
        }

        var bytes = [UInt8](repeating: 255, count: w * h * 4)
        for y in 0..<h {
            let fade = fades(y: Float(y) / Float(h), boost: boost, layout: layout)
            for x in 0..<w {
                let c = simd_clamp(shade(picture[y * w + x], fade, deep), .zero, .one) * 255 + SIMD3(repeating: 0.5)
                let i = (y * w + x) * 4
                bytes[i] = UInt8(min(c.x, 255))
                bytes[i + 1] = UInt8(min(c.y, 255))
                bytes[i + 2] = UInt8(min(c.z, 255))
            }
        }
        guard let provider = CGDataProvider(data: Data(bytes) as CFData), let space = CGColorSpace(name: CGColorSpace.sRGB),
              let image = CGImage(width: w, height: h, bitsPerComponent: 8, bitsPerPixel: 32, bytesPerRow: w * 4, space: space,
                                  bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.noneSkipLast.rawValue),
                                  provider: provider, decode: nil, shouldInterpolate: true, intent: .defaultIntent)
        else { return nil }
        return Result(image: image, textContrast: text, titleContrast: title)
    }

    /// How much of the deep colour covers a row: from below, and from above behind the title.
    private static func fades(y: Float, boost: Float, layout: Layout) -> SIMD2<Float> {
        var q = clamp((y - (0.36 - 0.18 * boost)) / (0.64 + 0.02 * boost))
        q = q * q * (3 - 2 * q) * (0.93 + 0.06 * boost)
        let t = pow(clamp(1 - y * Float(layout.height) / 150), 0.8) * (0.44 + 0.40 * boost)
        return SIMD2(q, t)
    }

    private static func shade(_ c: SIMD3<Float>, _ fade: SIMD2<Float>, _ deep: SIMD3<Float>) -> SIMD3<Float> {
        let low = c * (1 - fade.x) + deep * fade.x
        return low * (1 - fade.y) + deep * fade.y
    }

    private static func contrast(_ points: [SIMD3<Float>], rows: Range<Int>, columns: Range<Int>, deep: SIMD3<Float>,
                                 boost: Float, layout: Layout) -> Float {
        var values: [Float] = []
        values.reserveCapacity(rows.count * columns.count)
        for y in rows where y < layout.height {
            let fade = fades(y: Float(y) / Float(layout.height), boost: boost, layout: layout)
            for x in columns { values.append(luminance(simd_clamp(shade(points[y * layout.width + x], fade, deep), .zero, .one))) }
        }
        guard !values.isEmpty else { return 21 }
        values.sort()
        return 1.05 / (values[min(values.count - 1, Int(Float(values.count) * 0.995))] + 0.05)
    }

    // MARK: Shapes

    /// Big icons keep their own pixels. Small ones are redrawn from their colour regions: the edge
    /// between two regions is smoothed and scaled instead of the pixels, so it comes out clean.
    private static func rebuild(_ bitmap: CoverBitmap, _ regions: CoverRegions, side: Int, x: Int, y: Int, w: Int, h: Int) -> [SIMD3<Float>] {
        let own = clamp((Float(bitmap.side) - 200) / 160)
        let pixels = own > 0 ? bitmap.crop(side: side, x: x, y: y, w: w, h: h) : []
        if own >= 1 { return pixels }

        let n = bitmap.side
        let smallest: Float = n < 150 ? 0.022 : 0.008
        let colors = zip(regions.colors, regions.shares).filter { $0.1 > smallest }.map { $0.0 }
        var members = [SIMD8<Float>](repeating: .zero, count: n * n)
        for i in 0..<(n * n) { members[i][CoverRegions.nearest(bitmap.pixels[i], colors)] = 1 }

        // Each target pixel gathers its neighbourhood through a small bell curve, one axis at a time.
        let columns = (0..<w).map { Tap(target: $0 + x, side: side, n: n) }
        let rows = (0..<h).map { Tap(target: $0 + y, side: side, n: n) }
        var wide = [SIMD8<Float>](repeating: .zero, count: w * n)
        for j in 0..<n {
            for i in 0..<w {
                var sum = SIMD8<Float>.zero
                let tap = columns[i]
                for k in 0..<6 { sum += members[j * n + tap.index(k, n)] * tap.weights[k] }
                wide[j * w + i] = sum
            }
        }
        var out = [SIMD3<Float>](repeating: .zero, count: w * h)
        for j in 0..<h {
            let tap = rows[j]
            for i in 0..<w {
                var m = SIMD8<Float>.zero
                for k in 0..<6 { m += wide[tap.index(k, n) * w + i] * tap.weights[k] }
                // Raised to a high power the strongest region wins, with a one-pixel soft edge.
                let m2 = m * m, m4 = m2 * m2, sharp = m4 * m4 * m
                var color = SIMD3<Float>.zero, total: Float = 1e-9
                for q in colors.indices { color += colors[q] * sharp[q]; total += sharp[q] }
                color /= total
                out[j * w + i] = own > 0 ? color * (1 - own) + pixels[j * w + i] * own : color
            }
        }
        return out
    }

    private struct Tap {
        let first: Int
        var weights = SIMD8<Float>.zero

        init(target: Int, side: Int, n: Int) {
            let centre = (Float(target) + 0.5) / Float(side) * Float(n) - 0.5
            first = Int(centre.rounded(.down)) - 2
            var sum: Float = 0
            for k in 0..<6 {
                let d = Float(first + k) - centre
                weights[k] = exp(-d * d / (2 * 0.9 * 0.9))
                sum += weights[k]
            }
            weights /= sum
        }

        func index(_ k: Int, _ n: Int) -> Int { min(max(first + k, 0), n - 1) }
    }

    /// Coverage of the relief line at every pixel. Lines are straight and lift where the form is light.
    private static func relief(_ picture: [SIMD3<Float>], w: Int, h: Int, scale: Int) -> [Float] {
        let pitch: Float = 4.2, lift: Float = 14, width: Float = 0.95, s = Float(scale)
        // The lift follows soft forms only, so it is worked out on a small, blurred copy.
        let form = SoftForm(picture, w: w, h: h, cell: 3 * scale)
        var out = [Float](repeating: 0, count: w * h)
        for x in 0..<w {
            let column = form.column(x)
            var before = form.value(column, 0), here = before
            for y in 0..<h {
                let after = form.value(column, min(y + 1, h - 1))
                let phase = (Float(y) / s + here * lift) / pitch
                let slope = max(abs(1 + (after - before) / 2 * s * lift), 0.35)
                let d = abs(phase - phase.rounded(.down) - 0.5) * pitch / slope
                let edge: Float = width / 2 - (pitch / 2 / slope - d)
                out[y * w + x] = clamp(edge * s / 1.4 + 0.5)
                before = here
                here = after
            }
        }
        return out
    }

    /// The picture's light and shade without its detail.
    private struct SoftForm {
        let cell: Int, gw: Int, gh: Int
        var grid: [Float]

        init(_ picture: [SIMD3<Float>], w: Int, h: Int, cell: Int) {
            self.cell = cell
            gw = (w + cell - 1) / cell
            gh = (h + cell - 1) / cell
            var sums = [Float](repeating: 0, count: gw * gh), count = sums
            for y in 0..<h {
                for x in 0..<w {
                    let i = (y / cell) * gw + x / cell
                    sums[i] += CoverArt.luma(picture[y * w + x])
                    count[i] += 1
                }
            }
            grid = zip(sums, count).map { $0 / max($1, 1) }
            blur(dx: 1, dy: 0)
            blur(dx: 0, dy: 1)
        }

        private mutating func blur(dx: Int, dy: Int) {
            let kernel: [Float] = (-4...4).map { exp(-Float($0 * $0) / (2 * 1.67 * 1.67)) }
            let total = kernel.reduce(0, +), source = grid
            for y in 0..<gh {
                for x in 0..<gw {
                    var v: Float = 0
                    for k in -4...4 {
                        v += source[min(max(y + k * dy, 0), gh - 1) * gw + min(max(x + k * dx, 0), gw - 1)] * kernel[k + 4]
                    }
                    grid[y * gw + x] = v / total
                }
            }
        }

        func column(_ x: Int) -> [Float] {
            let gx = min(max((Float(x) + 0.5) / Float(cell) - 0.5, 0), Float(gw - 1))
            let x0 = Int(gx), x1 = min(x0 + 1, gw - 1), f = gx - Float(x0)
            return (0..<gh).map { grid[$0 * gw + x0] * (1 - f) + grid[$0 * gw + x1] * f }
        }

        /// Smooth between cells, or the lines get a visible kink at each one.
        func value(_ column: [Float], _ y: Int) -> Float {
            let gy = min(max((Float(y) + 0.5) / Float(cell) - 0.5, 0), Float(gh - 1))
            let y0 = Int(gy), f = gy - Float(y0), e = f * f * (3 - 2 * f)
            return column[y0] * (1 - e) + column[min(y0 + 1, gh - 1)] * e
        }
    }

    // MARK: Colour

    static func clamp(_ v: Float) -> Float { min(1, max(0, v)) }
    static func luma(_ c: SIMD3<Float>) -> Float { c.x * 0.2126 + c.y * 0.7152 + c.z * 0.0722 }

    private static func luminance(_ c: SIMD3<Float>) -> Float {
        func linear(_ v: Float) -> Float { v <= 0.04045 ? v / 12.92 : pow((v + 0.055) / 1.055, 2.4) }
        return luma(SIMD3(linear(c.x), linear(c.y), linear(c.z)))
    }

    static func hsv(_ c: SIMD3<Float>) -> SIMD3<Float> {
        let high = c.max(), d = high - c.min()
        guard d > 0 else { return SIMD3(0, 0, high) }
        var h: Float
        if high == c.x { h = (c.y - c.z) / d } else if high == c.y { h = 2 + (c.z - c.x) / d } else { h = 4 + (c.x - c.y) / d }
        h /= 6
        return SIMD3(h < 0 ? h + 1 : h, d / high, high)
    }

    static func rgb(h: Float, s: Float, v: Float) -> SIMD3<Float> {
        func f(_ n: Float) -> Float {
            let k = (n + h * 6).truncatingRemainder(dividingBy: 6)
            return v - v * s * max(0, min(k, 4 - k, 1))
        }
        return SIMD3(f(5), f(3), f(1))
    }
}

/// The icon's colours as eight regions. Starts from fixed points, so the result never varies.
struct CoverRegions {
    let colors: [SIMD3<Float>]
    let shares: [Float]

    init(_ bitmap: CoverBitmap) {
        let pixels = bitmap.pixels
        var centres = [pixels[pixels.count / 2 + bitmap.side / 2]]
        while centres.count < 8 {
            var far: Float = -1, pick = pixels[0]
            for p in pixels {
                var d = Float.greatestFiniteMagnitude
                for c in centres { d = min(d, simd_distance_squared(c, p)) }
                if d > far { far = d; pick = p }
            }
            centres.append(pick)
        }
        var sizes = [Float](repeating: 0, count: 8)
        for _ in 0..<14 {
            var sums = [SIMD3<Float>](repeating: .zero, count: 8)
            sizes = [Float](repeating: 0, count: 8)
            for p in pixels {
                let i = Self.nearest(p, centres)
                sums[i] += p
                sizes[i] += 1
            }
            for i in 0..<8 where sizes[i] > 0 { centres[i] = sums[i] / sizes[i] }
        }
        colors = centres
        shares = sizes.map { $0 / Float(pixels.count) }
    }

    static func nearest(_ p: SIMD3<Float>, _ colors: [SIMD3<Float>]) -> Int {
        var best = 0, distance = Float.greatestFiniteMagnitude
        for i in colors.indices {
            let d = simd_distance_squared(p, colors[i])
            if d < distance { distance = d; best = i }
        }
        return best
    }

    /// The main colour is the hue family that covers most of the icon, not its loudest spot, turned
    /// down until it can carry text.
    var deep: SIMD3<Float> {
        let hsv = colors.map(CoverArt.hsv)
        let weights: [Float] = hsv.indices.map { pow(hsv[$0].y * hsv[$0].z.squareRoot(), 0.8) * shares[$0] }
        var best = 0, strongest: Float = -1
        for i in hsv.indices {
            var family = 0.3 * weights[i]
            for j in hsv.indices {
                let d = abs(hsv[j].x - hsv[i].x)
                if min(d, 1 - d) < 22.0 / 360 { family += weights[j] }
            }
            if family > strongest { strongest = family; best = i }
        }
        let colourful = weights.reduce(0, +) > 0.07
        let saturation = colourful ? min(max(hsv[best].y, 0.45), 0.78) : min(hsv[best].y, 0.12)
        return CoverArt.rgb(h: hsv[best].x, s: saturation, v: 0.25)
    }
}

/// A square, opaque copy of the icon. A see-through icon gets a dark version of its own colour behind it.
struct CoverBitmap {
    let side: Int
    let pixels: [SIMD3<Float>]
    private let image: CGImage
    private let fill: SIMD3<Float>?

    init?(icon: CGImage) {
        let side = min(max(icon.width, icon.height, 16), 360)
        guard let clear = Self.draw(icon, side: side, w: side, h: side, x: 0, y: 0, fill: nil) else { return nil }
        var sum = SIMD3<Float>.zero, solid: Float = 0, opaque = true
        for p in clear {
            if p.w < 0.98 { opaque = false }
            if p.w > 0.78 { sum += SIMD3(p.x, p.y, p.z) / p.w; solid += 1 }
        }
        var ground: SIMD3<Float>?
        if !opaque { ground = (solid > 0 ? sum / solid : SIMD3(repeating: 0.35)) * 0.35 }
        guard let flat = opaque ? clear : Self.draw(icon, side: side, w: side, h: side, x: 0, y: 0, fill: ground) else { return nil }
        self.init(side: side, pixels: flat.map { SIMD3($0.x, $0.y, $0.z) }, image: icon, fill: ground)
    }

    private init(side: Int, pixels: [SIMD3<Float>], image: CGImage, fill: SIMD3<Float>?) {
        self.side = side
        self.pixels = pixels
        self.image = image
        self.fill = fill
    }

    func scaled(to n: Int) -> CoverBitmap {
        CoverBitmap(side: n, pixels: crop(side: n, x: 0, y: 0, w: n, h: n), image: image, fill: fill)
    }

    /// The part of the icon, drawn `side` wide, that fills a `w` × `h` window at `x`, `y`.
    func crop(side: Int, x: Int, y: Int, w: Int, h: Int) -> [SIMD3<Float>] {
        guard let drawn = Self.draw(image, side: side, w: w, h: h, x: x, y: y, fill: fill) else {
            return [SIMD3<Float>](repeating: SIMD3(repeating: 0.3), count: w * h)
        }
        return drawn.map { SIMD3($0.x, $0.y, $0.z) }
    }

    /// Where the picture differs most from its own edge, 0…1.
    var centreOfInterest: SIMD2<Float> {
        var edge: [SIMD3<Float>] = []
        for i in 0..<side {
            edge.append(pixels[i])
            edge.append(pixels[(side - 1) * side + i])
            edge.append(pixels[i * side])
            edge.append(pixels[i * side + side - 1])
        }
        func median(_ values: [Float]) -> Float { values.sorted()[values.count / 2] }
        let ground = SIMD3<Float>(median(edge.map { $0.x }), median(edge.map { $0.y }), median(edge.map { $0.z }))
        var total: Float = 0, sum = SIMD2<Float>.zero
        for y in 0..<side {
            for x in 0..<side {
                let d = simd_abs(pixels[y * side + x] - ground)
                let weight = pow(d.x + d.y + d.z, 1.5) + 1e-4
                total += weight
                sum += SIMD2(Float(x), Float(y)) * weight
            }
        }
        return sum / (total * Float(side))
    }

    /// sRGB pixels, premultiplied, top row first.
    private static func draw(_ image: CGImage, side: Int, w: Int, h: Int, x: Int, y: Int, fill: SIMD3<Float>?) -> [SIMD4<Float>]? {
        guard let space = CGColorSpace(name: CGColorSpace.sRGB) else { return nil }
        var bytes = [UInt8](repeating: 0, count: w * h * 4)
        let drawn = bytes.withUnsafeMutableBytes { buffer -> Bool in
            guard let context = CGContext(data: buffer.baseAddress, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w * 4,
                                          space: space, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return false }
            if let fill {
                context.setFillColor(red: CGFloat(fill.x), green: CGFloat(fill.y), blue: CGFloat(fill.z), alpha: 1)
                context.fill(CGRect(x: 0, y: 0, width: w, height: h))
            }
            context.interpolationQuality = .high
            // Core Graphics counts up from the bottom.
            context.draw(image, in: CGRect(x: -x, y: h - side + y, width: side, height: side))
            return true
        }
        guard drawn else { return nil }
        return (0..<(w * h)).map { i in
            SIMD4<Float>(Float(bytes[i * 4]), Float(bytes[i * 4 + 1]), Float(bytes[i * 4 + 2]), Float(bytes[i * 4 + 3])) / 255
        }
    }
}

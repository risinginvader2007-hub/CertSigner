import SwiftUI
import UIKit

/// The user's accent: the one light that points. It marks words that can be tapped, what is selected,
/// today, and where work is. Each job has its own contrast floor, checked against the least favourable
/// surface it can stand on, so every accent works everywhere.
///
/// - `colors`: the raw stops, shown on the swatch.
/// - `text`: 4.5:1. `fill`: 3:1.
struct Accent: Identifiable, Equatable {
    enum Group: String, CaseIterable, Identifiable {
        case solid, blended
        var id: String { rawValue }
        var title: String { self == .solid ? "Solid" : "Blended" }
    }

    let id: String
    let name: String
    let colors: [Color]
    let text: Color
    let fill: Color
    /// Words on `fill`.
    let onFill: Color
    let group: Group
    let isCustom: Bool
    /// The resolved colours, for the contrast tests.
    let resolved: Resolved

    /// The same accent with the same values. The colours follow from `resolved`; comparing them would
    /// not work, because a light-and-dark `UIColor` only equals itself.
    static func == (a: Accent, b: Accent) -> Bool {
        a.id == b.id && a.name == b.name && a.group == b.group && a.isCustom == b.isCustom && a.resolved == b.resolved
    }

    struct Resolved: Equatable {
        var textLight, textDark, fillLight, fillDark: RGBA
        var stops: [RGBA]
    }

    static let defaultID = AccentOption.aurora.rawValue
    static let textContrast = 4.5
    static let fillContrast = 3.0
    /// The least favourable surface in each appearance: the ground in light, a raised tile in dark.
    static let groundLight = RGBA(r: 0xED / 255, g: 0xED / 255, b: 0xEA / 255, a: 1)
    static let groundDark = RGBA(r: 0x19 / 255, g: 0x1A / 255, b: 0x1D / 255, a: 1)

    init(_ option: AccentOption) {
        self.init(id: option.rawValue, name: option.title, stops: [option.base], group: .solid, isCustom: false, approved: option.approved)
    }

    /// A blend from 1 to 3 hex colours.
    init(id: String, name: String, hex: [String], isCustom: Bool = false) {
        let stops = Array(hex.compactMap(RGBA.init(hex:)).prefix(3))
        self.init(id: id, name: name, stops: stops.isEmpty ? [AccentOption.aurora.base] : stops, group: .blended, isCustom: isCustom, approved: nil)
    }

    private init(id: String, name: String, stops: [RGBA], group: Group, isCustom: Bool, approved: Resolved?) {
        let mid = Accent.midpoint(stops)
        // In the dark a colour is light coming off the surface, so it starts brighter than its swatch.
        func lit(_ c: Double) -> Double { min(1, c * 1.45 + 30 / 255) }
        let bright = RGBA(r: lit(mid.r), g: lit(mid.g), b: lit(mid.b), a: 1)
        let fillLight = Accent.readable(mid, on: Accent.groundLight, minimum: Accent.fillContrast)
        let fillDark = Accent.readable(bright, on: Accent.groundDark, minimum: Accent.fillContrast)
        let resolved = approved ?? Resolved(
            textLight: Accent.readable(fillLight, on: Accent.groundLight, minimum: Accent.textContrast),
            textDark: Accent.readable(fillDark, on: Accent.groundDark, minimum: Accent.textContrast),
            fillLight: fillLight, fillDark: fillDark, stops: stops)
        self.id = id
        self.name = name
        self.group = group
        self.isCustom = isCustom
        self.resolved = resolved
        colors = stops.count == 1 ? [stops[0].color, stops[0].color] : stops.map(\.color)
        text = Accent.dynamic(resolved.textLight, resolved.textDark)
        fill = Accent.dynamic(resolved.fillLight, resolved.fillDark)
        onFill = Accent.dynamic(Accent.label(on: resolved.fillLight, first: Accent.paper), Accent.label(on: resolved.fillDark, first: Accent.night))
    }

    static func midpoint(_ stops: [RGBA]) -> RGBA {
        switch stops.count {
        case 0: return .clear
        case 1: return stops[0]
        case 2: return stops[0].mixed(with: stops[1], 0.5)
        default: return stops[stops.count / 2]
        }
    }

    static let paper = RGBA(r: 1, g: 1, b: 1, a: 1)
    static let night = RGBA(r: 0x0B / 255, g: 0x0C / 255, b: 0x0D / 255, a: 1)

    /// Small words on the accent: white in light and near black in dark, unless the other reads better there.
    static func label(on fill: RGBA, first: RGBA) -> RGBA {
        let other = first == paper ? night : paper
        let contrast = fill.contrast(with: first)
        return contrast >= textContrast || contrast >= fill.contrast(with: other) ? first : other
    }

    /// `color`, moved away from the ground only as far as the contrast needs.
    static func readable(_ color: RGBA, on ground: RGBA, minimum: Double) -> RGBA {
        let away = ground.luminance > 0.4 ? RGBA(r: 0, g: 0, b: 0, a: 1) : RGBA(r: 1, g: 1, b: 1, a: 1)
        var c = color
        var steps = 0
        while steps < 80, c.contrast(with: ground) < minimum || (c.luminance > ground.luminance) == (away.luminance < 0.5) {
            c = c.mixed(with: away, away.luminance > 0.5 ? 0.08 : 0.06)
            steps += 1
        }
        return c
    }

    private static func dynamic(_ light: RGBA, _ dark: RGBA) -> Color {
        Color(uiColor: UIColor { traits in
            let c = traits.userInterfaceStyle == .dark ? dark : light
            return UIColor(red: c.r, green: c.g, blue: c.b, alpha: 1)
        })
    }

    // MARK: Catalogue

    static let solids: [Accent] = AccentOption.allCases.map { Accent($0) }

    static let blends: [Accent] = [
        Accent(id: "blend.aurora", name: "Aurora", hex: ["#00F5A0", "#7C3AED"]),
        Accent(id: "blend.sunsetBlaze", name: "Sunset Blaze", hex: ["#FF512F", "#F09819"]),
        Accent(id: "blend.cottonCandy", name: "Cotton Candy", hex: ["#FF9A9E", "#A18CD1"]),
        Accent(id: "blend.deepOcean", name: "Deep Ocean", hex: ["#2193B0", "#6DD5ED"]),
        Accent(id: "blend.cherryBlossom", name: "Cherry Blossom", hex: ["#FF6B9D", "#C44CFF"]),
        Accent(id: "blend.mojito", name: "Mojito", hex: ["#1D976C", "#93F9B9"]),
        Accent(id: "blend.ember", name: "Ember", hex: ["#F12711", "#F5AF19"]),
        Accent(id: "blend.twilight", name: "Twilight", hex: ["#4776E6", "#8E54E9"]),
        Accent(id: "blend.peachFizz", name: "Peach Fizz", hex: ["#FF7E5F", "#FEB47B"]),
        Accent(id: "blend.neonLime", name: "Neon Lime", hex: ["#A8FF78", "#00C9FF"]),
        Accent(id: "blend.royalGold", name: "Royal Gold", hex: ["#B79891", "#F7D794"]),
        Accent(id: "blend.roseQuartz", name: "Rose Quartz", hex: ["#F857A6", "#FF5858"]),
        Accent(id: "blend.arctic", name: "Arctic", hex: ["#74EBD5", "#9FACE6"]),
        Accent(id: "blend.galaxy", name: "Galaxy", hex: ["#0F2027", "#7B2FF7", "#F107A3"]),
        Accent(id: "blend.lagoon", name: "Lagoon", hex: ["#00B4DB", "#0083B0"]),
        Accent(id: "blend.berryCrush", name: "Berry Crush", hex: ["#8E2DE2", "#FF0080"])
    ]

    // MARK: Stored selection and custom blends

    struct Stored: Codable, Equatable {
        var id: String
        var name: String
        var hex: [String]
    }

    static let customKey = "ui.customAccents"

    static func storedCustoms(_ defaults: UserDefaults = .standard) -> [Stored] {
        guard let data = defaults.data(forKey: customKey) else { return [] }
        return (try? JSONDecoder().decode([Stored].self, from: data)) ?? []
    }

    /// The accent for a stored id. Old installs stored the `AccentOption` raw value, which is
    /// the same id the original accents still use, so the previous selection carries over.
    /// Unknown or deleted ids fall back to the default.
    static func resolve(id: String?, defaults: UserDefaults = .standard) -> Accent {
        guard let id else { return solids[0] }
        if let match = (solids + blends).first(where: { $0.id == id }) { return match }
        if let custom = storedCustoms(defaults).first(where: { $0.id == id }) {
            return Accent(id: custom.id, name: custom.name, hex: custom.hex, isCustom: true)
        }
        return solids[0]
    }
}

/// The user's saved custom blends.
@MainActor
final class AccentLibrary: ObservableObject {
    static let shared = AccentLibrary(defaults: .standard)

    @Published private(set) var customs: [Accent] = []
    private let defaults: UserDefaults

    init(defaults: UserDefaults) {
        self.defaults = defaults
        customs = Accent.storedCustoms(defaults).map { Accent(id: $0.id, name: $0.name, hex: $0.hex, isCustom: true) }
    }

    @discardableResult
    func add(name: String, hex: [String]) -> Accent {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        let stored = Accent.Stored(id: "custom.\(UUID().uuidString.lowercased())",
                                   name: trimmed.isEmpty ? "My Blend" : trimmed, hex: hex)
        save(Accent.storedCustoms(defaults) + [stored])
        return Accent(id: stored.id, name: stored.name, hex: stored.hex, isCustom: true)
    }

    func delete(_ id: String) {
        save(Accent.storedCustoms(defaults).filter { $0.id != id })
    }

    private func save(_ list: [Accent.Stored]) {
        if let data = try? JSONEncoder().encode(list) { defaults.set(data, forKey: Accent.customKey) }
        customs = list.map { Accent(id: $0.id, name: $0.name, hex: $0.hex, isCustom: true) }
    }
}

extension RGBA {
    init?(hex: String) {
        let text = hex.trimmingCharacters(in: CharacterSet(charactersIn: "# ").union(.whitespacesAndNewlines))
        guard text.count == 6, let value = UInt32(text, radix: 16) else { return nil }
        self.init(r: Double((value >> 16) & 0xFF) / 255, g: Double((value >> 8) & 0xFF) / 255,
                  b: Double(value & 0xFF) / 255, a: 1)
    }

    var hex: String {
        func part(_ x: Double) -> Int { Int((min(1, max(0, x)) * 255).rounded()) }
        return String(format: "#%02X%02X%02X", part(r), part(g), part(b))
    }

    /// WCAG relative luminance.
    var luminance: Double {
        func linear(_ c: Double) -> Double { c <= 0.03928 ? c / 12.92 : pow((c + 0.055) / 1.055, 2.4) }
        return 0.2126 * linear(r) + 0.7152 * linear(g) + 0.0722 * linear(b)
    }

    /// WCAG contrast ratio (1 to 21).
    func contrast(with other: RGBA) -> Double {
        let a = luminance, b = other.luminance
        return (max(a, b) + 0.05) / (min(a, b) + 0.05)
    }
}

private struct PrismAccentKey: EnvironmentKey {
    static let defaultValue = Accent(AccentOption.aurora)
}

extension EnvironmentValues {
    /// The user's accent.
    var prismAccent: Accent {
        get { self[PrismAccentKey.self] }
        set { self[PrismAccentKey.self] = newValue }
    }
}

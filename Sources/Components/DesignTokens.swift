import SwiftUI
import UIKit

// CertSigner's visual language is called Line. Its grammar:
//   lines carry information (the fingerprint, large numerals, the timeline, the instrument's marks);
//   solids act (keys, knobs, thumbs); recesses hold (tracks, wells, fields);
//   crystal sees (the certificate's lens, the instrument); one light points (the accent).
// Screens and components use these tokens, never raw numbers. Motion lives in `PrismMotion`.
// Documented in DESIGN.md.

// MARK: - Spacing

/// 4 pt spacing grid.
enum Space {
    /// Tight line gaps inside one text block.
    static let hair: CGFloat = 2
    static let x1: CGFloat = 4
    static let x2: CGFloat = 8
    static let x3: CGFloat = 12
    static let x4: CGFloat = 16
    static let x5: CGFloat = 20
    static let x6: CGFloat = 24
    static let x7: CGFloat = 28
    static let x8: CGFloat = 32
}

// MARK: - Colour and shape

enum Prism {
    // Ink
    static let ink = dynamic(light: 0x0F1012, dark: 0xEDEDEA)
    static let ink2 = dynamic(light: 0x55575C, dark: 0xA2A3A7, strongLight: 0x2E3034, strongDark: 0xD4D5D8)
    static let ink3 = dynamic(light: 0x626469, dark: 0x8E9095, strongLight: 0x3A3C40, strongDark: 0xC2C3C7)
    static let inkDisabled = ink3

    // Layers: the ground, a tile on it, what is raised on a tile, and a recess in any of them.
    static let ground = layered(light: 0xEDEDEA, dark: 0x050506, sheetDark: 0x0C0D0E)
    static let tile = layered(light: 0xF9F9F7, dark: 0x111214, sheetDark: 0x151618)
    static let raised = dynamic(light: 0xFFFFFF, dark: 0x191A1D)
    static let recess = dynamic(light: 0xE3E3DF, dark: 0x08090A)
    /// The face of a key.
    static let keyFace = dynamic(light: 0xFFFFFF, dark: 0x222327)
    /// What slides in a segmented control.
    static let thumb = dynamic(light: 0xFFFFFF, dark: 0x2A2B2F)
    /// Solid ink, and what is written on it.
    static let solid = ink
    static let onSolid = dynamic(light: 0xF9F9F7, dark: 0x0B0C0D)
    static let sheet = ground

    // Lines
    static let line = alpha(light: 0.09, dark: 0.08, strongLight: 0.22, strongDark: 0.24)
    static let outline = alpha(light: 0.16, dark: 0.15, strongLight: 0.34, strongDark: 0.36)
    /// A mark that isn't lit: the rest of a line that measures something.
    static let unlit = alpha(light: 0.16, dark: 0.18, strongLight: 0.34, strongDark: 0.36)
    /// The edge of a switch that is off: 3:1 against a tile.
    static let switchEdge = alpha(light: 0.46, dark: 0.36, strongLight: 0.66, strongDark: 0.6)
    static let pressed = alpha(light: 0.06, dark: 0.07, strongLight: 0.12, strongDark: 0.14)

    // Status. Always paired with a word. One signal says that something needs doing.
    static let signal = dynamic(light: 0xBE3812, dark: 0xFF6A3D, strongLight: 0x9A2606, strongDark: 0xFF9270)
    static let ok = dynamic(light: 0x1E7A4C, dark: 0x3FCB84, strongLight: 0x0F5C35, strongDark: 0x7FE3AF)
    static let signalWash = dynamic(light: 0xBE3812, dark: 0xFF6A3D, lightAlpha: 0.08, darkAlpha: 0.10)

    /// Ink on a picture.
    static let coverInk = rgb(0xF2F1EC)

    enum Radius {
        static let tile: CGFloat = 24
        static let slot: CGFloat = 28
        static let field: CGFloat = 16
        static let well: CGFloat = 18
        static let small: CGFloat = 12
    }

    enum Metrics {
        /// Tiles, keys and the certificate.
        static let margin: CGFloat = 20
        /// Text that stands on the ground.
        static let text: CGFloat = 24
        /// Content inside a tile.
        static let inset: CGFloat = 16
        static let minTarget: CGFloat = 44
        static let key: CGFloat = 56
        static let icon: CGFloat = 48
    }

    /// Names and titles stand wide.
    enum Typeface {
        static let title = Font.Width(0.15)
        static let heading = Font.Width(0.1)
    }

    static func rgb(_ hex: Int) -> Color {
        Color(red: Double((hex >> 16) & 0xFF) / 255, green: Double((hex >> 8) & 0xFF) / 255, blue: Double(hex & 0xFF) / 255)
    }

    /// `strong` values are used with Increase Contrast.
    static func dynamic(light: Int, dark: Int, lightAlpha: CGFloat = 1, darkAlpha: CGFloat = 1,
                        strongLight: Int? = nil, strongDark: Int? = nil) -> Color {
        Color(uiColor: UIColor { traits in
            let strong = traits.accessibilityContrast == .high
            return traits.userInterfaceStyle == .dark ? ui(strong ? strongDark ?? dark : dark, darkAlpha)
                                                      : ui(strong ? strongLight ?? light : light, lightAlpha)
        })
    }

    private static func ui(_ hex: Int, _ alpha: CGFloat) -> UIColor {
        UIColor(red: CGFloat((hex >> 16) & 0xFF) / 255, green: CGFloat((hex >> 8) & 0xFF) / 255, blue: CGFloat(hex & 0xFF) / 255, alpha: alpha)
    }

    /// In the dark a sheet stands a little closer to the light than the page under it.
    private static func layered(light: Int, dark: Int, sheetDark: Int) -> Color {
        Color(uiColor: UIColor { traits in
            traits.userInterfaceStyle == .dark ? ui(traits.userInterfaceLevel == .elevated ? sheetDark : dark, 1) : ui(light, 1)
        })
    }

    /// Ink at a share of its strength.
    private static func alpha(light: CGFloat, dark: CGFloat, strongLight: CGFloat, strongDark: CGFloat) -> Color {
        Color(uiColor: UIColor { traits in
            let strong = traits.accessibilityContrast == .high
            return traits.userInterfaceStyle == .dark ? ui(0xEDEDEA, strong ? strongDark : dark) : ui(0x0F1012, strong ? strongLight : light)
        })
    }
}

// MARK: - Type

/// Every text role in the app. Sizes are the approved drawing's and scale with Dynamic Type.
enum PrismText {
    /// A screen's own title.
    case title
    /// The name of what a page is about.
    case name
    /// What a block is about, or a section.
    case heading
    /// A sentence that says what is going on.
    case say
    /// A group's title, a row's title.
    case row
    case body
    case button
    case detail
    case rowDetail
    case caption
    case keyMedium
    case keySmall
    case identifier

    fileprivate var spec: (size: CGFloat, weight: Font.Weight, tracking: CGFloat, style: Font.TextStyle) {
        switch self {
        case .title: return (34, .semibold, -0.8, .largeTitle)
        case .name: return (26, .semibold, -0.5, .title)
        case .heading: return (22, .semibold, -0.35, .title2)
        case .say: return (21, .semibold, -0.2, .title3)
        case .row: return (17, .semibold, -0.3, .body)
        case .body: return (17, .regular, -0.3, .body)
        case .button: return (17, .semibold, -0.3, .body)
        case .detail: return (15, .regular, -0.15, .subheadline)
        case .rowDetail: return (14, .regular, -0.1, .subheadline)
        case .caption: return (13, .medium, 0, .footnote)
        case .keyMedium: return (16, .semibold, -0.25, .callout)
        case .keySmall: return (15, .semibold, -0.2, .subheadline)
        case .identifier: return (13.5, .medium, -0.2, .footnote)
        }
    }

    fileprivate var width: Font.Width {
        switch self {
        case .title: return Prism.Typeface.title
        case .name, .heading: return Prism.Typeface.heading
        default: return .standard
        }
    }

    fileprivate var lineSpacing: CGFloat { self == .detail || self == .body ? 2 : 0 }
}

private struct PrismTextStyle: ViewModifier {
    let role: PrismText
    @ScaledMetric private var size: CGFloat

    init(role: PrismText) {
        self.role = role
        _size = ScaledMetric(wrappedValue: role.spec.size, relativeTo: role.spec.style)
    }

    func body(content: Content) -> some View {
        let spec = role.spec
        content
            .font(.system(size: size, weight: spec.weight, design: role == .identifier ? .monospaced : .default).width(role.width))
            .tracking(spec.tracking * size / spec.size)
            .lineSpacing(role.lineSpacing)
    }
}

extension View {
    func prismText(_ role: PrismText) -> some View { modifier(PrismTextStyle(role: role)) }

    /// Rolling digits.
    func numericTransition() -> some View { contentTransition(.numericText()) }
}

// MARK: - Surfaces

private struct PrismTile<S: InsettableShape>: ViewModifier {
    let shape: S
    let fill: Color
    @Environment(\.colorScheme) private var scheme

    func body(content: Content) -> some View {
        let dark = scheme == .dark
        content.background {
            shape.fill(fill)
                .overlay { shape.strokeBorder(dark ? Color.white.opacity(0.055) : Color.black.opacity(0.07), lineWidth: 0.5) }
                .overlay(alignment: .top) {
                    // The lit upper edge.
                    shape.strokeBorder(LinearGradient(stops: [.init(color: .white.opacity(dark ? 0.06 : 1), location: 0), .init(color: .white.opacity(0), location: 0.12)],
                                                      startPoint: .top, endPoint: .bottom), lineWidth: 0.5)
                }
                .compositingGroup()
                .shadow(color: .black.opacity(dark ? 0 : 0.05), radius: 1, y: 1)
                .shadow(color: .black.opacity(dark ? 0 : 0.07), radius: 7, y: 7)
        }
    }
}

private struct PrismRecess<S: InsettableShape>: ViewModifier {
    let shape: S
    @Environment(\.colorScheme) private var scheme

    func body(content: Content) -> some View {
        let dark = scheme == .dark
        content.background {
            shape.fill(Prism.recess.shadow(.inner(color: .black.opacity(dark ? 0.7 : 0.12), radius: 1, y: 1)))
                .overlay { shape.strokeBorder(dark ? Color.white.opacity(0.06) : Color.black.opacity(0.06), lineWidth: 0.5) }
        }
    }
}

extension View {
    /// Something lying on the ground.
    func prismTile(radius: CGFloat = Prism.Radius.tile, fill: Color = Prism.tile) -> some View {
        modifier(PrismTile(shape: RoundedRectangle(cornerRadius: radius, style: .continuous), fill: fill))
    }

    /// A key: what is raised on a tile or on the ground.
    func prismRaised<S: InsettableShape>(_ shape: S) -> some View { modifier(PrismTile(shape: shape, fill: Prism.keyFace)) }

    /// Something let into the surface: a track, a well, a field.
    func prismRecess<S: InsettableShape>(_ shape: S) -> some View { modifier(PrismRecess(shape: shape)) }
    func prismRecess(radius: CGFloat = Prism.Radius.well) -> some View {
        prismRecess(RoundedRectangle(cornerRadius: radius, style: .continuous))
    }
}

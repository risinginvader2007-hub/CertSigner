import SwiftUI
import UIKit

// CertSigner design tokens: spacing, type, colour. Screens and components use these, never raw
// numbers. Motion lives in `PrismMotion`. Documented in DESIGN.md.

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

// MARK: - Prism

/// Quiet lit ground, solid keys, flat rows, and one precious object: the certificate. Colour has a
/// job. The user's accent marks what can be tapped, is on, is selected or is working; amber, red and
/// green are status; everything else comes from the apps' own icons.
enum Prism {
    static let ink = dynamic(light: 0x1A1918, dark: 0xF2F0EC)
    static let ink2 = dynamic(light: 0x595551, dark: 0xA9A6A1, strongLight: 0x33302D, strongDark: 0xD8D5D0)

    /// Status. Always paired with a word.
    static let ok = dynamic(light: 0x1B5E3C, dark: 0x7FD6A4)
    static let warn = dynamic(light: 0x8F3D05, dark: 0xFFB25E)
    static let bad = dynamic(light: 0xA01C1C, dark: 0xFF9089)
    /// Status as light rather than text: the signing arc and progress.
    static let done = dynamic(light: 0x2E8B5B, dark: 0x7FD6A4)
    static let stopped = dynamic(light: 0xC23A32, dark: 0xFF8077)

    /// Hairline between rows.
    static let line = Color(uiColor: UIColor { traits in
        let dark = traits.userInterfaceStyle == .dark, strong = traits.accessibilityContrast == .high
        return dark ? UIColor(red: 1, green: 252 / 255, blue: 246 / 255, alpha: strong ? 0.42 : 0.13)
                    : UIColor(red: 34 / 255, green: 30 / 255, blue: 26 / 255, alpha: strong ? 0.5 : 0.15)
    })
    /// Second actions, quiet controls and wells.
    static let fill = dynamic(light: 0x2A241E, dark: 0xFFFCF6, lightAlpha: 0.085, darkAlpha: 0.115)
    static let fillPressed = dynamic(light: 0x1A1918, dark: 0xF2F0EC, lightAlpha: 0.17, darkAlpha: 0.17)
    static let fillDisabled = dynamic(light: 0x1A1918, dark: 0xF2F0EC, lightAlpha: 0.06, darkAlpha: 0.06)
    static let inkDisabled = dynamic(light: 0x1A1918, dark: 0xF2F0EC, lightAlpha: 0.42, darkAlpha: 0.42)
    /// Empty part of a progress bar.
    static let track = dynamic(light: 0x1A1918, dark: 0xF2F0EC, lightAlpha: 0.14, darkAlpha: 0.14)

    /// The one solid key.
    static let keyTop = dynamic(light: 0x2A2928, dark: 0xF5F3EF)
    static let keyBottom = dynamic(light: 0x1A1919, dark: 0xE2DFD9)
    static let onKey = dynamic(light: 0xFAF8F5, dark: 0x171616)

    /// Ink on a cover. The cover itself guarantees the contrast.
    static let coverInk = rgb(0xFFFAF2)
    static let coverInk2 = rgb(0xF0ECE6)
    static let coverKey = rgb(0xFAF7F2)

    static let field = dynamic(light: 0xFDFCFA, dark: 0x161617)
    static let fieldLine = dynamic(light: 0x362E26, dark: 0xFFFFFF, lightAlpha: 0.34, darkAlpha: 0.16)
    static let sheet = dynamic(light: 0xF5F3F0, dark: 0x2A2A2C)
    /// The ground as one colour: Reduce Transparency, and behind a sticky action.
    static let groundSolid = dynamic(light: 0xECE8E5, dark: 0x242424)
    /// The ground at the foot of the screen, behind keys pinned there.
    static let groundFoot = dynamic(light: 0xE1DDDB, dark: 0x1D1D1D)

    enum Radius {
        static let key: CGFloat = 14
        static let field: CGFloat = 14
        static let keyMedium: CGFloat = 12
        static let keySmall: CGFloat = 10
    }

    enum Metrics {
        /// Text sits 20 pt in; keys, fields and the certificate 16 pt.
        static let margin: CGFloat = 20
        static let edge: CGFloat = 16
        static let rowHeight: CGFloat = 50
        static let minTarget: CGFloat = 44
    }

    /// Names and titles are a little wider than SF Pro, figures a lot narrower.
    enum Typeface {
        static let wide = Font.Width(0.1)
        static let figure = Font.Width.compressed
    }

    static func rgb(_ hex: Int) -> Color {
        Color(red: Double((hex >> 16) & 0xFF) / 255, green: Double((hex >> 8) & 0xFF) / 255, blue: Double(hex & 0xFF) / 255)
    }

    /// `strong` values are used with Increase Contrast.
    static func dynamic(light: Int, dark: Int, lightAlpha: CGFloat = 1, darkAlpha: CGFloat = 1,
                        strongLight: Int? = nil, strongDark: Int? = nil) -> Color {
        func ui(_ hex: Int, _ alpha: CGFloat) -> UIColor {
            UIColor(red: CGFloat((hex >> 16) & 0xFF) / 255, green: CGFloat((hex >> 8) & 0xFF) / 255,
                    blue: CGFloat(hex & 0xFF) / 255, alpha: alpha)
        }
        return Color(uiColor: UIColor { traits in
            let strong = traits.accessibilityContrast == .high
            return traits.userInterfaceStyle == .dark ? ui(strong ? strongDark ?? dark : dark, darkAlpha)
                                                      : ui(strong ? strongLight ?? light : light, lightAlpha)
        })
    }
}

// MARK: - Type

/// Every text role in the app. Sizes are the approved drawing's and scale with Dynamic Type.
enum PrismText {
    /// A screen's own title.
    case title
    /// A name on a cover or in a sheet.
    case name
    /// The name of the one app a block is about.
    case appName
    case heading
    /// A sentence that says what is going on.
    case say
    case section
    case group
    case body
    case row
    case detail
    case rowDetail
    case caption
    case button
    case keySmall
    case identifier

    fileprivate var spec: (size: CGFloat, weight: Font.Weight, tracking: CGFloat, style: Font.TextStyle) {
        switch self {
        case .title: return (33, .semibold, -1.0, .largeTitle)
        case .name: return (27, .semibold, -0.8, .title)
        case .appName: return (23, .semibold, -0.6, .title2)
        case .heading: return (20, .semibold, -0.4, .title3)
        case .say: return (21, .medium, -0.5, .title3)
        case .section: return (17, .semibold, -0.35, .headline)
        case .group: return (14, .semibold, -0.1, .subheadline)
        case .body: return (17, .regular, -0.28, .body)
        case .row: return (17, .medium, -0.35, .body)
        case .detail: return (15, .regular, -0.12, .subheadline)
        case .rowDetail: return (14.5, .regular, -0.12, .subheadline)
        case .caption: return (13, .regular, 0, .footnote)
        case .button: return (17, .semibold, -0.3, .body)
        case .keySmall: return (15, .semibold, -0.2, .subheadline)
        case .identifier: return (14.5, .medium, -0.4, .subheadline)
        }
    }

    fileprivate var width: Font.Width {
        switch self {
        case .title, .name, .appName, .heading: return Prism.Typeface.wide
        default: return .standard
        }
    }

    fileprivate var lineSpacing: CGFloat { self == .detail || self == .body ? 2.5 : 0 }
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

/// A readout: narrow, tabular, as tall as it is asked to be. Large figures grow less than text with
/// Dynamic Type, because they are already the biggest thing on screen.
private struct PrismFigureStyle: ViewModifier {
    @ScaledMetric private var size: CGFloat
    private let limit: CGFloat

    init(size: CGFloat) {
        _size = ScaledMetric(wrappedValue: size, relativeTo: size > 60 ? .largeTitle : .title3)
        limit = size > 60 ? size * 1.25 : size * 2
    }

    func body(content: Content) -> some View {
        content
            .font(.system(size: min(size, limit), weight: .regular).width(Prism.Typeface.figure).monospacedDigit())
            .lineLimit(1)
    }
}

extension View {
    func prismText(_ role: PrismText) -> some View { modifier(PrismTextStyle(role: role)) }
    func prismFigure(_ size: CGFloat) -> some View { modifier(PrismFigureStyle(size: size)) }

    /// Rolling digits.
    func numericTransition() -> some View { contentTransition(.numericText()) }
}

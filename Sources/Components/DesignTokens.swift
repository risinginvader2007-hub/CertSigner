import SwiftUI

// CertSigner design tokens: the one place for spacing, radii, type, elevation, borders,
// semantic colours and motion. Screens and components use these, never raw numbers.
// Documented in DESIGN.md.

// MARK: - Motion

/// Shared motion spec. Springs for interactions; ease-in-out for colour and opacity; 0.2 – 0.45 s.
enum Motion {
    /// Taps, toggles, selection pills: quick and crisp.
    static let snappy = Animation.spring(response: 0.28, dampingFraction: 0.82)
    /// Layout changes, cards appearing, sheets' inner content.
    static let smooth = Animation.spring(response: 0.45, dampingFraction: 0.86)
    /// Playful confirmations: checkmarks, badges, icons popping in.
    static let bouncy = Animation.spring(response: 0.42, dampingFraction: 0.68)
    /// Sliding selection highlights (segmented controls, swatch rings, tab bar).
    static let selection = Animation.spring(response: 0.35, dampingFraction: 0.82)
    /// Opacity changes.
    static let fade = Animation.easeInOut(duration: 0.25)
    /// Colour changes (theme / accent cross-fade).
    static let color = Animation.easeInOut(duration: 0.35)
    /// Ambient loops only (glows, breathing). Not for interactions.
    static let gentle = Animation.easeInOut(duration: 0.6)

    /// Durations (seconds) for non-spring timing.
    static let quick: Double = 0.2
    static let standard: Double = 0.3
    static let slow: Double = 0.45
    /// Theme / accent / appearance cross-fade.
    static let themeCrossfade: Double = 0.35
    /// Delay between items in staggered entrances (capped so a whole list is in by 0.3 s).
    static let stagger: Double = 0.04
    static let maxStaggerDelay: Double = 0.16

    /// With Reduce Motion on, movement becomes a short cross-fade.
    static func adaptive(_ animation: Animation, reduceMotion: Bool) -> Animation {
        reduceMotion ? .easeInOut(duration: 0.2) : animation
    }
}

// MARK: - Spacing

/// 4/8 pt spacing grid. Named scale: xs 4 · s 8 · m 12 · l 16 · xl 24 · xxl 32.
enum Space {
    /// 2 pt: only for tight line gaps inside one text block (title / subtitle).
    static let hair: CGFloat = 2
    static let x1: CGFloat = 4
    static let x2: CGFloat = 8
    static let x3: CGFloat = 12
    static let x4: CGFloat = 16
    /// 20 pt: gap between top-level sections on a screen.
    static let x5: CGFloat = 20
    static let x6: CGFloat = 24
    static let x8: CGFloat = 32

    static let xs = x1
    static let s = x2
    static let m = x3
    static let l = x4
    static let xl = x6
    static let xxl = x8
}

// MARK: - Corner radii

/// One corner-radius scale; always used with `style: .continuous`.
enum Radius {
    static let xs: CGFloat = 8
    static let sm: CGFloat = 12
    static let md: CGFloat = 16
    static let lg: CGFloat = 22
    static let xl: CGFloat = 28
    /// Fully rounded ends (use `Capsule()` where possible).
    static let pill: CGFloat = 999
    /// Icon tiles: the same squircle proportion as an app icon (radius = 28% of the side).
    static func tile(_ side: CGFloat) -> CGFloat { (side * 0.28).rounded() }

    static let small = sm
    static let medium = md
    static let large = lg

    /// Nested shapes: inner radius = outer radius − padding (never below 4).
    static func inner(_ outer: CGFloat, padding: CGFloat) -> CGFloat {
        max(4, outer - padding)
    }
}

// MARK: - Type scale

/// Fixed type scale (SF Pro, the system design). All sizes scale with
/// Dynamic Type.
enum TypeScale {
    static let largeTitle = Font.largeTitle.weight(.bold)
    static let title = Font.title2.weight(.semibold)
    static let headline = Font.headline
    static let body = Font.body
    static let callout = Font.callout
    static let subheadline = Font.subheadline
    static let caption = Font.caption.weight(.medium)
    static let captionStrong = Font.caption.weight(.semibold)
    /// Section titles above cards / list sections.
    static let sectionTitle = Font.caption.weight(.semibold)
    /// Big numbers (stats, storage totals): Prism readout, SF Pro light, tabular.
    static let number = Font.system(.title, design: .default).weight(.light)
}

// MARK: - Semantic colours

/// Semantic colours. All are dynamic (light / dark); the accent follows the active theme via
/// `@Environment(\.themeAccent)`.
enum SemanticColor {
    static let surface = Theme.surface
    static let elevatedSurface = Theme.surfaceRaised
    static let background = Theme.background
    static let textPrimary = Prism.ink
    static let textSecondary = Prism.ink2
    static let success = Theme.success
    static let warning = Theme.warning
    static let danger = Theme.danger
    static let hairline = Theme.hairline
}

// MARK: - Borders & elevation

enum Border {
    static let width: CGFloat = 1
    static let hairlineWidth: CGFloat = 0.75
}

enum Elevation {
    /// Flat rows inside a card.
    case flat
    /// Cards on the screen background.
    case raised
    /// Things floating above content (toasts, tab bar, sheets' hero).
    case floating
}

extension View {
    /// Shared shadow styles.
    func elevation(_ level: Elevation) -> some View {
        modifier(ElevationShadow(level: level))
    }
}

private struct ElevationShadow: ViewModifier {
    let level: Elevation
    @Environment(\.colorScheme) private var scheme

    func body(content: Content) -> some View {
        let dark = scheme == .dark
        switch level {
        case .flat:
            content
        case .raised:
            content.shadow(color: .black.opacity(dark ? 0.35 : 0.07), radius: 14, x: 0, y: 6)
        case .floating:
            content.shadow(color: .black.opacity(dark ? 0.4 : 0.12), radius: 18, x: 0, y: 8)
        }
    }
}

// MARK: - Prism

/// Prism design tokens (DESIGN.md, design-lab/PRISM-SPEC.md). Optical glass lit by one key light
/// from the top-left: pearl ground in light mode, obsidian in dark. Spectral colour is reserved for
/// signature objects (certificate slab, signing instrument, progress, the primary button's and the
/// selected lens's lower-right rim). Every value here is a token; components never use raw ones.
enum Prism {
    // Ink: ink2 ≥ 7:1 and ink3 ≥ 4.5:1 on the ground.
    static let ink = dynamic(light: 0x0B1020, dark: 0xF4F6FB)
    static let ink2 = dynamic(light: 0x4A5163, dark: 0xA8AFC0)
    static let ink3 = dynamic(light: 0x6B7285, dark: 0x878EA1)
    static let ink4 = dynamic(light: 0x9AA0B0, dark: 0x5E6476)

    /// Status colours are always paired with a glyph and a word (`PrismStatusLabel`).
    static let ok = dynamic(light: 0x0E8A5F, dark: 0x4CD6A0)
    static let warn = dynamic(light: 0xA35F00, dark: 0xFFBE5C)
    static let bad = dynamic(light: 0xD12F45, dark: 0xFF6B7A)

    /// The soft spectrum, in order (rose → amber → citrine → mint → sky → periwinkle → lilac).
    static let spectrum: [Color] = [0xFF7C98, 0xFFC071, 0xF6DE6A, 0x6FDCA6, 0x5CCBF6, 0x7887FF, 0xB497FF].map(Prism.rgb)
    /// Closed loop for angular gradients (first stop repeated).
    static let spectrumLoop: [Color] = spectrum + [spectrum[0]]

    /// Switch track when on (dark: slate, so the system's white knob reads).
    static let toggleOn = dynamic(light: 0x1B2134, dark: 0x7D88C9)

    /// Label on the primary crystal (white on smoked, ink on pearl).
    static let onPrimary = dynamic(light: 0xFFFFFF, dark: 0x0B1020)

    /// Hairlines between rows inside one surface.
    static let line = dynamic(light: 0x0B1020, dark: 0xFFFFFF, lightAlpha: 0.075, darkAlpha: 0.075)
    static let line2 = dynamic(light: 0x0B1020, dark: 0xFFFFFF, lightAlpha: 0.13, darkAlpha: 0.15)
    /// Recessed wells: fields, segment tracks, progress tracks.
    static let well = dynamic(light: 0x0B1020, dark: 0xFFFFFF, lightAlpha: 0.05, darkAlpha: 0.06)
    /// Opaque grounds for Reduce Transparency.
    static let groundSolid = dynamic(light: 0xF2F3F8, dark: 0x0A0B10)
    static let surfaceSolid = dynamic(light: 0xFFFFFF, dark: 0x15171F)

    enum Radius {
        static let tile: CGFloat = 8
        static let field: CGFloat = 16
        static let row: CGFloat = 20
        static let smallCard: CGFloat = 22
        static let card: CGFloat = 24
        static let slab: CGFloat = 30
    }

    enum Metrics {
        static let margin: CGFloat = 16
        static let rowHeight: CGFloat = 52
        static let appRowHeight: CGFloat = 64
        static let minTarget: CGFloat = 44
    }

    /// Capsule button heights (the hit area is never below 44 pt).
    enum ButtonHeight {
        static let large: CGFloat = 54
        static let medium: CGFloat = 44
        static let small: CGFloat = 34
    }

    /// SF Pro through Dynamic Type text styles. Readouts scale with `@ScaledMetric` in their views.
    enum Typeface {
        /// Names and titles: a little wider than SF Pro, well short of Expanded, so long names still fit.
        static let wide = Font.Width(0.1)
        static let largeTitle = Font.largeTitle.weight(.bold)
        static let title2 = Font.title2.weight(.semibold)
        static let title3 = Font.title3.weight(.semibold)
        static let headline = Font.headline
        static let body = Font.body
        static let footnote = Font.footnote
        static let section = Font.footnote.weight(.semibold)
        static let caption = Font.caption.weight(.medium)
        static let identifier = Font.system(.footnote, design: .monospaced)
    }

    /// Colour with a job (PRISM2-SPEC §14): what can be tapped, is on, is selected or is working.
    enum Accent {
        static let text = dynamic(light: 0x1F57B8, dark: 0x9CC0FF)
        static let fill = dynamic(light: 0x2F6FDB, dark: 0x8FB8FF)
        static let done = dynamic(light: 0x2E8B5B, dark: 0x7FD6A4)
        static let stopped = dynamic(light: 0xC23A32, dark: 0xFF8077)
    }

    static func rgb(_ hex: Int) -> Color {
        Color(red: Double((hex >> 16) & 0xFF) / 255, green: Double((hex >> 8) & 0xFF) / 255, blue: Double(hex & 0xFF) / 255)
    }

    static func dynamic(light: Int, dark: Int, lightAlpha: CGFloat = 1, darkAlpha: CGFloat = 1) -> Color {
        func ui(_ hex: Int, _ alpha: CGFloat) -> UIColor {
            UIColor(red: CGFloat((hex >> 16) & 0xFF) / 255, green: CGFloat((hex >> 8) & 0xFF) / 255,
                    blue: CGFloat(hex & 0xFF) / 255, alpha: alpha)
        }
        return Color(uiColor: UIColor { $0.userInterfaceStyle == .dark ? ui(dark, darkAlpha) : ui(light, lightAlpha) })
    }
}

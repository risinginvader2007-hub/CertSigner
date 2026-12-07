import SwiftUI

/// Central design tokens. Keep every screen pulling from here.
enum Theme {
    static let corner: CGFloat = Radius.lg
    static let smallCorner: CGFloat = Radius.sm
    static let spacing: CGFloat = Space.x4
    static let padding: CGFloat = Space.x4

    // Signature palette: deep indigo → electric violet → cyan.
    static let indigo = Color(red: 0.31, green: 0.27, blue: 0.98)
    static let violet = Color(red: 0.58, green: 0.34, blue: 1.0)
    static let cyan = Color(red: 0.16, green: 0.80, blue: 0.98)
    static let signature: [Color] = [indigo, violet, cyan]

    // Semantic colours: Prism status inks (always shown with a glyph and a word).
    static let success = Prism.ok
    static let warning = Prism.warn
    static let danger = Prism.bad

    /// Prism grounds and surfaces (opaque forms, for Reduce Transparency and solid fills).
    static let background = Prism.groundSolid
    static let surface = Prism.surfaceSolid
    static let surfaceRaised = Prism.surfaceSolid
    static let hairline = Prism.line

    static let spring = Motion.smooth
    static let bouncy = Motion.bouncy

    private static func dynamic(dark: UIColor, light: UIColor) -> Color {
        Color(uiColor: UIColor { $0.userInterfaceStyle == .dark ? dark : light })
    }

    /// Deterministic two-colour palette for a string (String.hashValue is randomised per launch).
    static func palette(for seed: String) -> [Color] {
        let palettes: [[Color]] = [
            [.blue, .purple], [.pink, .orange], [.teal, .blue], [.green, .teal],
            [.indigo, .pink], [.orange, .red], [.purple, .indigo], [.mint, .green]
        ]
        var hash: UInt64 = 5381
        for scalar in seed.unicodeScalars {
            hash = (hash &* 33) &+ UInt64(scalar.value)
        }
        return palettes[Int(hash % UInt64(palettes.count))]
    }
}

enum SettingsKeys {
    static let appearance = "settings.appearance"
    static let accent = "settings.accent"
    static let deviceUDID = "settings.deviceUDID"
    static let libraryLayout = "library.layout"
    static let librarySort = "library.sort"
    static let installMethod = "install.method"
    static let autoInstall = "signing.autoInstall"
    static let deleteOriginal = "signing.deleteOriginal"
    static let defaultRemoveExtensions = "signing.defaultRemoveExtensions"
    static let defaultKeepBundleID = "signing.defaultKeepBundleID"
    static let autoCloseInstall = "install.autoCloseSheet"
    static let signingMode = "signing.mode"
    static let backgroundAnimation = "ui.backgroundAnimation"
    /// Glow intensity (`GlowLevel` raw value), one per appearance.
    static let glowIntensityLight = "ui.glowIntensity.light"
    static let glowIntensityDark = "ui.glowIntensity.dark"
    /// Semi-Local: use Fully Local instead when api.palera.in is unreachable and a server certificate exists.
    static let installPaleraFallback = "install.paleraFallback"

    static func bool(_ key: String, default value: Bool) -> Bool {
        UserDefaults.standard.object(forKey: key) as? Bool ?? value
    }
}

enum AppearanceOption: String, CaseIterable, Identifiable {
    case system, light, dark

    var id: String { rawValue }

    var title: String {
        switch self {
        case .system: return "System"
        case .light: return "Light"
        case .dark: return "Dark"
        }
    }

    var systemImage: String {
        switch self {
        case .system: return "circle.lefthalf.filled"
        case .light: return "sun.max.fill"
        case .dark: return "moon.fill"
        }
    }

    var colorScheme: ColorScheme? {
        switch self {
        case .system: return nil
        case .light: return .light
        case .dark: return .dark
        }
    }
}

enum AccentOption: String, CaseIterable, Identifiable {
    /// Signature indigo → violet → cyan.
    case aurora
    case blue, indigo, purple, pink, red, orange, green, teal

    var id: String { rawValue }
    var title: String { rawValue.capitalized }

    /// Gradient for filled buttons, rings and glows: the accent plus a companion hue.
    var gradient: [Color] {
        switch self {
        case .aurora: return Theme.signature
        case .blue: return [.blue, Theme.cyan]
        case .indigo: return [.indigo, Theme.violet]
        case .purple: return [.purple, .pink]
        case .pink: return [.pink, .orange]
        case .red: return [.red, .pink]
        case .orange: return [.orange, .yellow]
        case .green: return [.green, .mint]
        case .teal: return [.teal, Theme.cyan]
        }
    }

    var color: Color {
        switch self {
        case .aurora: return Theme.violet
        case .blue: return .blue
        case .indigo: return .indigo
        case .purple: return .purple
        case .pink: return .pink
        case .red: return .red
        case .orange: return .orange
        case .green: return .green
        case .teal: return .teal
        }
    }
}

private struct ThemeAccentKey: EnvironmentKey {
    static let defaultValue: Color = Theme.violet
}

private struct ThemeGradientKey: EnvironmentKey {
    static let defaultValue: [Color] = Theme.signature
}

extension EnvironmentValues {
    /// The accent's gradient (see `AccentOption.gradient`).
    var themeGradient: [Color] {
        get { self[ThemeGradientKey.self] }
        set { self[ThemeGradientKey.self] = newValue }
    }

    /// The user-chosen accent colour. Use this instead of `Color.accentColor`.
    var themeAccent: Color {
        get { self[ThemeAccentKey.self] }
        set { self[ThemeAccentKey.self] = newValue }
    }
}

/// Scales down slightly on press, with a spring (a fade only, with Reduce Motion).
struct PressableButtonStyle: ButtonStyle {
    var scale: CGFloat = 0.96

    /// Codex's PrismPressStyle: one PressPose (enabled, scene active, Reduce Motion) drives the
    /// compression, so a cancelled or interrupted touch always releases with the shared spring.
    func makeBody(configuration: Configuration) -> some View {
        PrismPressStyle(scale: scale) { configuration, pose in
            configuration.label.opacity(pose.isEngaged ? 0.86 : 1)
        }
        .makeBody(configuration: configuration)
    }
}

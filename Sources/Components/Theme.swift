import SwiftUI
import UIKit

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
    /// The certificate's light follows the iPhone's tilt.
    static let backgroundAnimation = "ui.backgroundAnimation"
    /// `GlowLevel` raw value, one per appearance.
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

    var interfaceStyle: UIUserInterfaceStyle {
        switch self {
        case .system: return .unspecified
        case .light: return .light
        case .dark: return .dark
        }
    }
}

/// The solid accents. Raw values are what builds before 2.0 stored, so a saved choice carries over.
enum AccentOption: String, CaseIterable, Identifiable {
    case aurora, blue, indigo, purple, pink, red, orange, green, teal, graphite

    var id: String { rawValue }

    var title: String {
        switch self {
        case .aurora: return "Cobalt"
        case .blue: return "Sky"
        case .indigo: return "Indigo"
        case .purple: return "Violet"
        case .pink: return "Berry"
        case .red: return "Vermilion"
        case .orange: return "Ochre"
        case .green: return "Green"
        case .teal: return "Teal"
        case .graphite: return "Graphite"
        }
    }

    var base: RGBA {
        switch self {
        case .aurora: return Self.rgba(0x2F6FDB)
        case .blue: return Self.rgba(0x2E86C4)
        case .indigo: return Self.rgba(0x4450B8)
        case .purple: return Self.rgba(0x6A50C4)
        case .pink: return Self.rgba(0xA33A6E)
        case .red: return Self.rgba(0xB8432A)
        case .orange: return Self.rgba(0xB5791E)
        case .green: return Self.rgba(0x2C7F4E)
        case .teal: return Self.rgba(0x1F7F8C)
        case .graphite: return Self.rgba(0x75706A)
        }
    }

    /// Cobalt's approved values. The others are derived from their base.
    var approved: Accent.Resolved? {
        guard self == .aurora else { return nil }
        return .init(textLight: Self.rgba(0x2F63D6), textDark: Self.rgba(0x6B93FF),
                     fillLight: Self.rgba(0x2F63D6), fillDark: Self.rgba(0x6B93FF), stops: [base])
    }

    private static func rgba(_ hex: Int) -> RGBA {
        RGBA(r: Double((hex >> 16) & 0xFF) / 255, g: Double((hex >> 8) & 0xFF) / 255, b: Double(hex & 0xFF) / 255, a: 1)
    }
}

/// How strongly the certificate's light is (Settings, Appearance, Lighting), stored per appearance.
enum GlowLevel: String, CaseIterable, Identifiable {
    case low, normal, high

    var id: String { rawValue }
    var title: String { rawValue.capitalized }

    /// How far the light stands from its place over the card.
    var multiplier: Double {
        switch self {
        case .low: return 0.5
        case .normal: return 1
        case .high: return 1.35
        }
    }

    static func storageKey(dark: Bool) -> String {
        dark ? SettingsKeys.glowIntensityDark : SettingsKeys.glowIntensityLight
    }

    static func stored(dark: Bool, defaults: UserDefaults = .standard) -> GlowLevel {
        defaults.string(forKey: storageKey(dark: dark)).flatMap(GlowLevel.init(rawValue:)) ?? .normal
    }
}

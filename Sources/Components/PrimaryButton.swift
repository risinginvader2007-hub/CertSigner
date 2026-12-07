import SwiftUI

/// The one action-button look in the app (Prism capsule family): a 54 pt capsule. Every primary, secondary and
/// destructive action (including `ShareLink`s and buttons inside sheets) uses this style, so
/// shapes, heights and press effects are identical everywhere. Navigation and information are
/// rows inside a card instead (see `Card`, `ListRow`).
struct AppButtonStyle: ButtonStyle {
    enum Kind {
        /// Smoked crystal (light) / pearl crystal (dark). One per screen.
        case primary
        /// Liquid Glass (iOS 26) / material glass; red label and rim in a red-tinted context.
        case secondary
        /// Destructive confirm: filled red, white label.
        case destructive
        /// Quiet action inside a row or card: a faint ink wash, no glass (Re-sign, Get, Retry).
        case tinted
        /// Text-only action under a primary (Share IPA, Not Now): ink label, a wash only when pressed.
        case plain
    }

    enum Size {
        /// Full-width, 52 pt.
        case regular
        /// Hugs its label, 34 pt (44 pt hit area): for a single action inside a row or card.
        case compact
        /// 44 pt: paired actions side by side.
        case medium

        var height: CGFloat {
            switch self {
            case .regular: return AppButtonStyle.height
            case .medium: return Prism.ButtonHeight.medium
            case .compact: return Prism.ButtonHeight.small
            }
        }
    }

    static let height: CGFloat = Prism.ButtonHeight.large

    var kind: Kind = .primary
    var size: Size = .regular
    /// Brief success / error tint used by `PrimaryButton`'s feedback morph.
    var feedback: PrimaryButton.Feedback? = nil
    var isLoading = false

    func makeBody(configuration: Configuration) -> some View {
        AppButtonBody(configuration: configuration, kind: kind, size: size, feedback: feedback, isLoading: isLoading)
    }
}

private struct AppButtonBody: View {
    let configuration: ButtonStyleConfiguration
    let kind: AppButtonStyle.Kind
    let size: AppButtonStyle.Size
    let feedback: PrimaryButton.Feedback?
    let isLoading: Bool

    @Environment(\.isEnabled) private var isEnabled
    @Environment(\.themeAccent) private var accent
    @Environment(\.colorScheme) private var scheme
    @Environment(\.colorSchemeContrast) private var contrast
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    @Environment(\.scenePhase) private var scenePhase

    /// Secondary actions inside a red-tinted context (destructive glass: red label and rim).
    private var isDestructiveGlass: Bool { (kind == .secondary || kind == .tinted || kind == .plain) && accent == Theme.danger }

    private var foreground: Color {
        if !isEnabled && !isLoading { return Prism.ink4 }
        if feedback != nil || kind == .destructive { return .white }
        switch kind {
        case .primary: return Prism.onPrimary
        case .secondary: return isDestructiveGlass ? Prism.bad : Prism.ink
        case .destructive: return .white
        case .tinted, .plain: return isDestructiveGlass ? Prism.bad : Prism.ink
        }
    }

    private var usesNativePress: Bool {
        #if compiler(>=6.2)
        if #available(iOS 26.0, *) {
            return kind == .secondary && feedback == nil && !reduceTransparency
        }
        #endif
        return false
    }

    var body: some View {
        // Codex's press contract: engagement and compression resolve from the native isPressed,
        // so a quick tap or a cancelled touch retargets from the current pose (never jumps).
        let context = MotionContext(isVisible: true, isSceneActive: scenePhase == .active, reduceMotion: reduceMotion)
        let pose = PressPose(isPressed: configuration.isPressed && !usesNativePress, isEnabled: isEnabled,
                             isLoading: isLoading, context: context)
        configuration.label
            .font(size == .compact ? .subheadline.weight(.semibold) : .body.weight(.semibold))
            .tracking(-0.25)
            .lineLimit(1)
            .minimumScaleFactor(0.75)
            .foregroundStyle(foreground)
            .padding(.horizontal, size == .regular ? Space.x6 : (size == .medium ? 18 : 14))
            .frame(maxWidth: size == .regular ? .infinity : nil)
            .frame(height: size.height)
            .background { surface(pressed: pose.isEngaged) }
            .contentShape(Capsule())
            .scaleEffect(pose.allowsCompression ? 0.97 : 1)
            .animation(PrismMotion.animation(pose.isEngaged ? .press : .release, reduceMotion: reduceMotion), value: pose)
            .frame(minHeight: Prism.Metrics.minTarget)
            .contentShape(Rectangle())
    }

    @ViewBuilder
    private func surface(pressed: Bool) -> some View {
        let dark = scheme == .dark
        if !isEnabled && !isLoading && kind == .plain {
            Color.clear
        } else if !isEnabled && !isLoading {
            Capsule().fill(Prism.well)
                .overlay(Capsule().strokeBorder(Prism.line, lineWidth: 0.75))
        } else if let feedback {
            filled(feedback == .success ? Prism.ok : Prism.bad, pressed: pressed)
        } else {
            switch kind {
            case .destructive:
                filled(Prism.bad, pressed: pressed, gradient: [Prism.rgb(0xEE5566), Prism.rgb(0xC8243A)])
            case .secondary:
                Capsule().fill(Color.clear)
                    .prismGlass(in: Capsule(), interactive: true)
                    .overlay {
                        if isDestructiveGlass { Capsule().strokeBorder(Prism.bad.opacity(0.45), lineWidth: 1) }
                    }
                    .overlay(Capsule().fill(Color.black.opacity(pressed ? (dark ? 0.12 : 0.04) : 0)))
            case .plain:
                Capsule().fill(Prism.ink.opacity(pressed ? 0.07 : 0))
            case .tinted:
                Capsule().fill(isDestructiveGlass ? Prism.bad.opacity(0.10) : Prism.ink.opacity(dark ? 0.10 : 0.065))
                    .overlay(Capsule().strokeBorder(isDestructiveGlass ? Prism.bad.opacity(0.3) : Prism.line, lineWidth: 0.5))
                    .overlay(Capsule().fill(Prism.ink.opacity(pressed ? 0.06 : 0)))
            case .primary:
                primaryCrystal(dark: dark, pressed: pressed)
            }
        }
    }

    /// Primary: smoked crystal (light) / pearl crystal (dark) — PRISM-SPEC `.bt.pri`. A quiet body
    /// with a top inner highlight, a spectral tint only inside the lower-right rim (light leaving
    /// the crystal) and a soft projected caustic beneath. Pressed: shadow contracts, caustic dims.
    @ViewBuilder
    private func primaryCrystal(dark: Bool, pressed: Bool) -> some View {
        let showsSpectrum = !reduceTransparency && contrast != .increased
        ZStack {
            if showsSpectrum {
                // Projected caustic under the lower edge (screen in dark, multiply in light).
                Capsule()
                    .fill(LinearGradient(colors: Prism.spectrum, startPoint: .leading, endPoint: .trailing))
                    .frame(height: size == .regular ? 18 : 14)
                    .padding(.horizontal, 24)
                    .blur(radius: size == .regular ? 13 : 8)
                    .opacity((dark ? 0.42 : 0.26) * (pressed ? 0.45 : 1))
                    .blendMode(dark ? .screen : .multiply)
                    .frame(maxHeight: .infinity, alignment: .bottom)
                    .offset(y: size == .regular ? 12 : 8)
            }
            Capsule().fill(LinearGradient(
                colors: dark ? [.white, Prism.rgb(0xEEF1F8), Prism.rgb(0xDCE1EC)]
                             : [Prism.rgb(0x2A3350), Prism.rgb(0x141A2E), Prism.rgb(0x0A0E1B)],
                startPoint: .top, endPoint: .bottom))
                .shadow(color: dark ? .black.opacity(0.5) : Prism.rgb(0x0A0E1B).opacity(0.28), radius: 1, x: 0, y: 1)
                .shadow(color: dark ? .black.opacity(pressed ? 0.6 : 0.75) : Prism.rgb(0x0A0E1B).opacity(pressed ? 0.35 : 0.5),
                        radius: pressed ? 5 : 11, x: 0, y: pressed ? 3 : 9)
            if !dark {
                // Light catches the upper half of the smoked crystal.
                Capsule().fill(LinearGradient(stops: [
                    .init(color: .white.opacity(0.14), location: 0),
                    .init(color: .white.opacity(0.02), location: 0.46),
                    .init(color: .clear, location: 0.5)
                ], startPoint: .top, endPoint: .bottom))
            }
            // Top inner highlight and lower inner edge (thickness).
            Capsule().strokeBorder(LinearGradient(stops: [
                .init(color: .white.opacity(dark ? 1 : (pressed ? 0.16 : 0.30)), location: 0),
                .init(color: .white.opacity(0), location: 0.18),
                .init(color: .clear, location: 0.85),
                .init(color: (dark ? Prism.rgb(0x0C1222).opacity(0.16) : Color.black.opacity(0.4)), location: 1)
            ], startPoint: .top, endPoint: .bottom), lineWidth: 1)
            if showsSpectrum {
                Capsule().strokeBorder(AngularGradient(stops: [
                    .init(color: .clear, location: 0),
                    .init(color: Prism.spectrum[6], location: 0.045),
                    .init(color: Prism.spectrum[4], location: 0.095),
                    .init(color: Prism.spectrum[3], location: 0.14),
                    .init(color: Prism.spectrum[1], location: 0.185),
                    .init(color: Prism.spectrum[0], location: 0.22),
                    .init(color: .clear, location: 0.285),
                    .init(color: .clear, location: 1)
                ], center: .center, angle: .degrees(-20)), lineWidth: 1)
                .opacity(0.42)
            }
            if pressed {
                Capsule().fill(Color.black.opacity(dark ? 0.06 : 0.18)).blendMode(.multiply)
            }
        }
    }

    private func filled(_ tone: Color, pressed: Bool, gradient: [Color]? = nil) -> some View {
        ZStack {
            Capsule().fill(LinearGradient(colors: gradient ?? [tone, tone], startPoint: .top, endPoint: .bottom))
            Capsule().fill(LinearGradient(colors: [.white.opacity(0.22), .clear], startPoint: .top, endPoint: .center))
                .opacity(pressed ? 0.5 : 1)
            PrismRim(shape: Capsule()).opacity(0.5)
        }
        .shadow(color: tone.opacity(0.35), radius: pressed ? 4 : 10, x: 0, y: pressed ? 2 : 6)
    }
}

/// Press feedback for a tap row inside a card: a faint highlight, no scale (so the card's
/// clipped edge never shifts and no corner peeks out).
struct RowPressStyle: ButtonStyle {
    /// Rows highlight instead of compressing (scale 1); the pose still gates on enabled/scene state.
    func makeBody(configuration: Configuration) -> some View {
        PrismPressStyle(scale: 1) { configuration, pose in
            configuration.label
                .overlay(Prism.ink.opacity(pose.isEngaged ? 0.06 : 0).allowsHitTesting(false))
        }
        .makeBody(configuration: configuration)
    }
}

extension View {
    /// A button placed directly in a List/Form section: no row card behind it (so the card above
    /// keeps its rounded corners), no insets, a little vertical breathing room.
    func buttonRow() -> some View {
        listRowBackground(Color.clear)
            .listRowInsets(EdgeInsets(top: Space.x1, leading: 0, bottom: Space.x1, trailing: 0))
            .listRowSeparator(.hidden)
    }
}

extension ButtonStyle where Self == AppButtonStyle {
    static func app(_ kind: AppButtonStyle.Kind = .primary, size: AppButtonStyle.Size = .regular) -> AppButtonStyle {
        AppButtonStyle(kind: kind, size: size)
    }
}

/// A full-width action button in `AppButtonStyle`, with an optional icon, loading spinner and a
/// brief success / error morph.
struct PrimaryButton: View {
    /// `filled` = primary, `tinted` = secondary, `destructive` = red fill.
    enum Style { case filled, tinted, destructive }
    /// Brief morph after an action: green check or red cross.
    enum Feedback: Equatable { case success, error }

    let title: String
    var systemImage: String? = nil
    var style: Style = .filled
    var isLoading: Bool = false
    var feedback: Feedback? = nil
    var playsActivationHaptic = true
    let action: () -> Void
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private var kind: AppButtonStyle.Kind {
        switch style {
        case .filled: return .primary
        case .tinted: return .secondary
        case .destructive: return .destructive
        }
    }

    var body: some View {
        Button {
            guard !isLoading else { return }
            if playsActivationHaptic { Haptics.impact(.medium) }
            action()
        } label: {
            HStack(spacing: Space.x2) {
                if isLoading {
                    ProgressView().tint(kind == .secondary ? nil : (kind == .primary ? Prism.onPrimary : .white))
                } else if let feedback {
                    Image(systemName: feedback == .success ? "checkmark" : "xmark")
                        .fontWeight(.bold)
                        .symbolBounce(value: feedback)
                        .transition(reduceMotion ? .opacity : .scale.combined(with: .opacity))
                } else if let systemImage {
                    Image(systemName: systemImage)
                        .transition(reduceMotion ? .opacity : .scale.combined(with: .opacity))
                }
                Text(title)
            }
        }
        .buttonStyle(AppButtonStyle(kind: kind, feedback: feedback, isLoading: isLoading))
        .disabled(isLoading)
        .animation(PrismMotion.animation(.sheetContent, reduceMotion: reduceMotion), value: isLoading)
        .animation(PrismMotion.animation(.success, reduceMotion: reduceMotion), value: feedback)
        .accessibilityLabel(title)
    }
}

import SwiftUI
import QuartzCore

// Design system: typography, glass, glow, symbol effects, aurora background and shared controls.
// Tokens (colours, spacing, radii, motion) live in Theme.swift.

// MARK: - Typography

extension Font {
    /// Big hero numbers and titles.
    static let csDisplay = Prism.Typeface.largeTitle
    static let csTitle = Prism.Typeface.title2
    static let csHeadline = Prism.Typeface.headline
    static let csBody = Prism.Typeface.body
    static let csCaption = Prism.Typeface.caption
    /// Small labels above values (sentence case in Prism).
    static let csOverline = Prism.Typeface.section
}

extension View {
    /// Tight tracking for large titles.
    func displayTracking() -> some View { tracking(-0.4) }

    /// Tabular digits so counters don't jiggle.
    func tabularDigits() -> some View { monospacedDigit() }
}

// MARK: - Gradients

extension LinearGradient {
    static func accent(_ colors: [Color], angle: UnitPoint = .topLeading, to end: UnitPoint = .bottomTrailing) -> LinearGradient {
        LinearGradient(colors: colors, startPoint: angle, endPoint: end)
    }
}

extension View {
    /// Fills text / symbols with the accent gradient.
    func accentGradientForeground(_ colors: [Color]) -> some View {
        foregroundStyle(LinearGradient(colors: colors, startPoint: .topLeading, endPoint: .bottomTrailing))
    }

    /// Soft coloured glow behind a key element (shadow-based, cheap; off with Reduce Transparency).
    func ambientGlow(_ color: Color, radius: CGFloat = 18, opacity: Double = 0.45) -> some View {
        modifier(AmbientGlow(color: color, radius: radius, opacity: opacity))
    }
}

private struct AmbientGlow: ViewModifier {
    let color: Color
    let radius: CGFloat
    let opacity: Double
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency

    func body(content: Content) -> some View {
        content.shadow(color: color.opacity(reduceTransparency ? 0 : opacity), radius: radius, x: 0, y: radius / 3)
    }
}

// MARK: - Glass surfaces

extension View {
    /// Liquid Glass on iOS 26+, layered material with highlight + hairline before.
    /// With Reduce Transparency the fallback becomes an opaque surface.
    @ViewBuilder
    func glassSurface(cornerRadius: CGFloat = Theme.corner, interactive: Bool = false) -> some View {
        #if compiler(>=6.2)
        if #available(iOS 26.0, *) {
            // Concentric with the container (the screen / sheet), so a panel near the device's
            // edge follows its corner curve instead of using a fixed radius.
            if interactive {
                self.glassEffect(.regular.interactive(), in: ConcentricRectangle())
            } else {
                self.glassEffect(.regular, in: ConcentricRectangle())
            }
        } else {
            self.modifier(MaterialGlass(cornerRadius: cornerRadius))
        }
        #else
        self.modifier(MaterialGlass(cornerRadius: cornerRadius))
        #endif
    }
}

private struct MaterialGlass: ViewModifier {
    let cornerRadius: CGFloat
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency

    func body(content: Content) -> some View {
        let shape = RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
        content
            .background {
                if reduceTransparency {
                    shape.fill(Theme.surfaceRaised)
                } else {
                    shape.fill(.ultraThinMaterial)
                }
            }
            .overlay(
                shape.fill(LinearGradient(colors: [Color.white.opacity(0.12), .clear], startPoint: .top, endPoint: .center))
                    .allowsHitTesting(false)
            )
            .overlay(shape.strokeBorder(Color.white.opacity(0.14), lineWidth: 1).allowsHitTesting(false))
    }
}

// MARK: - Symbol effects (iOS 17+, no-ops before; respect Reduce Motion)

extension View {
    /// Bounces an SF Symbol whenever `value` changes.
    func symbolBounce<V: Equatable>(value: V) -> some View {
        modifier(SymbolBounce(value: value))
    }

    /// Gentle repeating pulse while `active`.
    func symbolPulse(_ active: Bool = true) -> some View {
        modifier(SymbolPulse(active: active))
    }

    /// Iterative variable-colour animation while `active` (e.g. "working" symbols).
    func symbolVariableColor(_ active: Bool = true) -> some View {
        modifier(SymbolVariableColor(active: active))
    }

    /// Animated symbol swap when the image name changes.
    @ViewBuilder
    func symbolReplace() -> some View {
        if #available(iOS 17.0, *) {
            self.contentTransition(.symbolEffect(.replace))
        } else {
            self
        }
    }
}

private struct SymbolBounce<V: Equatable>: ViewModifier {
    let value: V
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    func body(content: Content) -> some View {
        if #available(iOS 17.0, *) {
            if reduceMotion {
                content
            } else {
                content.symbolEffect(.bounce, value: value)
            }
        } else {
            content
        }
    }
}

private struct SymbolPulse: ViewModifier {
    let active: Bool
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    func body(content: Content) -> some View {
        if #available(iOS 17.0, *) {
            content.symbolEffect(.pulse, isActive: active && !reduceMotion)
        } else {
            content
        }
    }
}

private struct SymbolVariableColor: ViewModifier {
    let active: Bool
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    func body(content: Content) -> some View {
        if #available(iOS 17.0, *) {
            content.symbolEffect(.variableColor.iterative, isActive: active && !reduceMotion)
        } else {
            content
        }
    }
}

// MARK: - Ground

/// Every screen's background is the Prism ground (M0): pearl in light, obsidian in dark, static.
/// The old animated aurora is gone; the name stays for PerformanceTests (intensity is ignored).
struct AuroraBackground: View {
    var intensity: Double = 1

    var body: some View { PrismGround() }
}

private struct AuroraActiveKey: EnvironmentKey {
    static let defaultValue = true
}

extension EnvironmentValues {
    /// False for screens that are alive but hidden (inactive tabs): the aurora stops animating.
    var auroraActive: Bool {
        get { self[AuroraActiveKey.self] }
        set { self[AuroraActiveKey.self] = newValue }
    }
}

// MARK: - Focus glow for text fields

extension View {
    /// Prism field: ink ring + periwinkle halo while focused, a red ring and wash when `invalid`
    /// (wrap the field's container).
    func focusGlow(_ focused: Bool, cornerRadius: CGFloat = Radius.sm, invalid: Bool = false) -> some View {
        modifier(FocusGlow(focused: focused, cornerRadius: cornerRadius, invalid: invalid))
    }
}

/// Prism field (52 pt, radius 16): a recessed well with an inner hairline; focus draws an ink ring
/// and a faint periwinkle halo (PRISM-SPEC fields). No accent colour.
private struct FocusGlow: ViewModifier {
    let focused: Bool
    let cornerRadius: CGFloat
    var invalid = false
    @Environment(\.colorScheme) private var scheme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private var ring: Color {
        if invalid { return Prism.bad }
        return focused ? Prism.ink.opacity(scheme == .dark ? 0.88 : 1) : Prism.line2
    }

    func body(content: Content) -> some View {
        let shape = RoundedRectangle(cornerRadius: max(cornerRadius, Prism.Radius.field), style: .continuous)
        let dark = scheme == .dark
        content
            .font(Prism.Typeface.body)
            .foregroundStyle(Prism.ink)
            .padding(.horizontal, Space.x4)
            .frame(minHeight: Prism.Metrics.rowHeight)
            .background(shape.fill(dark ? Color.black.opacity(0.30) : Color.white.opacity(0.66)))
            .overlay(shape.fill(Prism.bad.opacity(invalid ? 0.06 : 0)))
            .overlay(shape.strokeBorder(ring, lineWidth: focused || invalid ? 1.5 : 0.75))
            .background(shape.fill((invalid ? Prism.bad : Prism.rgb(0x7888FF)).opacity(focused || invalid ? (dark ? 0.18 : 0.14) : 0)).padding(-4))
            .shadow(color: Prism.rgb(0x7888FF).opacity(focused && !invalid ? 0.35 : 0), radius: 10, x: 0, y: 5)
            .animation(PrismMotion.animation(.selection, reduceMotion: reduceMotion), value: focused)
            .animation(PrismMotion.animation(.selection, reduceMotion: reduceMotion), value: invalid)
    }
}

/// Plain text field with the focus glow (no autocapitalisation / autocorrect, for IDs and versions).
struct GlowTextField: View {
    let placeholder: String
    @Binding var text: String
    @FocusState private var focused: Bool

    var body: some View {
        TextField(placeholder, text: $text)
            .textInputAutocapitalization(.never)
            .autocorrectionDisabled()
            .focused($focused)
            .frame(minHeight: 24)
            .focusGlow(focused)
    }
}

// MARK: - Segmented control with a sliding glass indicator

// MARK: - Scroll-driven tilt (hero cards)

extension View {
    /// Subtle 3D tilt + parallax as the view scrolls (iOS 17+, GPU-only via `visualEffect`; none with Reduce Motion).
    func scrollTilt(maxDegrees: Double = 5) -> some View {
        modifier(ScrollTilt(maxDegrees: maxDegrees))
    }
}

private struct ScrollTilt: ViewModifier {
    let maxDegrees: Double
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    func body(content: Content) -> some View {
        if #available(iOS 17.0, *) {
            if reduceMotion {
                content
            } else {
                let screen = max(UIScreen.main.bounds.height, 1)
                content.visualEffect { effect, proxy in
                    let frame = proxy.frame(in: .global)
                    let t = max(-1, min(1, (frame.midY - screen * 0.55) / (screen * 0.5)))
                    return effect
                        .rotation3DEffect(.degrees(-t * maxDegrees), axis: (x: 1, y: 0, z: 0), perspective: 0.6)
                        .offset(x: 0, y: t * -6)
                }
            }
        } else {
            content
        }
    }
}

// MARK: - List rows and rings

/// Background for List / Form rows: Prism content glass (M1) as a flat fill (no blur, no per-row
/// shadow); the system draws the group's continuous corners.
struct RowSurface: View {
    @Environment(\.colorScheme) private var scheme
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency

    var body: some View {
        if reduceTransparency {
            Prism.surfaceSolid
        } else if scheme == .dark {
            ZStack {
                Prism.rgb(0x0E0F16).opacity(0.62)
                Color.white.opacity(0.05)
            }
        } else {
            Color.white.opacity(0.66)
        }
    }
}

/// Days-left readout for rows: neutral when healthy, glyph + colour only when it needs attention
/// (Prism "validity": no rings in rows, they read as spinners).
struct ExpiryRing: View {
    /// 0…1 lifetime remaining, nil when unknown (kept for call-site compatibility).
    let remaining: Double?
    let days: Int?
    let color: Color
    var size: CGFloat = 34

    var body: some View {
        PrismValidity(days: days)
    }
}

/// "212 days" · "⏱ 6 days" · "✕ Expired".
struct PrismValidity: View {
    let days: Int?
    var warnBelow = 30

    var body: some View {
        let tone: PrismTone = days.map { $0 < 0 ? .bad : ($0 < warnBelow ? .warn : .neutral) } ?? .neutral
        HStack(spacing: 5) {
            switch tone {
            case .bad: Image(systemName: "xmark").font(.caption2.weight(.heavy))
            case .warn: Image(systemName: "clock").font(.caption.weight(.semibold))
            default: EmptyView()
            }
            Text(label)
        }
        .font(Prism.Typeface.footnote.weight(tone == .neutral ? .medium : .semibold))
        .monospacedDigit()
        .foregroundStyle(tone == .neutral ? Prism.ink2 : tone.color)
        .lineLimit(1)
        .fixedSize()
        .accessibilityElement(children: .combine)
        .accessibilityLabel(days.map { $0 < 0 ? "Expired" : "\($0) days left" } ?? "Expiry unknown")
    }

    private var label: String {
        guard let days else { return "–" }
        if days < 0 { return "Expired" }
        return days == 1 ? "1 day" : "\(days) days"
    }
}

// MARK: - Sheet chrome

extension View {
    /// Consistent sheet look: SF Rounded and a visible grabber.
    /// iOS 26+: the sheet container is left completely to the system (no corner radius, background
    /// or clip override), so it gets native Liquid Glass whose corners follow the screen's curve.
    /// iOS 16.4–25: large continuous corners as before.
    func sheetChrome() -> some View {
        sheetChromeStyle()
            // The background behind a sheet holds still while it's up.
            .onAppear { BackgroundActivity.shared.sheetAppeared() }
            .onDisappear { BackgroundActivity.shared.sheetDisappeared() }
    }

    @ViewBuilder
    private func sheetChromeStyle() -> some View {
        if #available(iOS 26.0, *) {
            self
                .presentationDragIndicator(.visible)
        } else if #available(iOS 16.4, *) {
            self
                .presentationDragIndicator(.visible)
                .presentationCornerRadius(38)
        } else {
            self
                .presentationDragIndicator(.visible)
        }
    }
}

// MARK: - Separators

/// Very faint separator for rows inside cards (replaces bright system `Divider()`s).
struct SoftDivider: View {
    @Environment(\.colorSchemeContrast) private var contrast

    var body: some View {
        Rectangle()
            .fill(contrast == .increased ? Prism.line2 : Prism.line)
            .frame(height: 0.5)
            .padding(.vertical, 1)
            .accessibilityHidden(true)
    }
}

extension View {
    /// Faint list-row separators (Settings, Library, Sources, Search lists).
    func softRowSeparators() -> some View {
        listRowSeparatorTint(Prism.line)
    }
}

// MARK: - Delete motion (shared by every delete in the app)

/// Where a row is in the delete sequence. `nil` = resting.
enum DeletePhase: Equatable {
    /// Quick confirmation: scaled down to 0.96.
    case pressed
    /// Sliding out toward the swipe direction while fading (opacity only, no blur).
    case leaving
}

enum DeleteMotion {
    static let press = Animation.spring(response: 0.18, dampingFraction: 0.8)
    static let leave = Animation.easeIn(duration: 0.22)
    /// The removed row's height collapses and the rows below move up.
    static let collapse = Animation.spring(response: 0.4, dampingFraction: 0.85)
    static let pressNanoseconds: UInt64 = 110_000_000
    static let leaveNanoseconds: UInt64 = 220_000_000
    /// How long a pushed detail screen takes to pop before its row is removed in the list.
    static let popNanoseconds: UInt64 = 420_000_000
    /// How far the row slides while fading.
    static let slideDistance: CGFloat = 140

    /// Press → slide/fade → remove (with the collapse spring) ≈ 0.45 s in total, then reset.
    /// `setPhase` drives `.deleteExit(_:)`; `remove` must take the item out of the data source.
    /// Reduce Motion: fades only.
    @MainActor
    static func run(reduceMotion: Bool, setPhase: @escaping (DeletePhase?) -> Void, remove: @escaping () -> Void) {
        Haptics.impact(.light)
        if !reduceMotion {
            withAnimation(press) { setPhase(.pressed) }
        }
        Task { @MainActor in
            if !reduceMotion { try? await Task.sleep(nanoseconds: pressNanoseconds) }
            withAnimation(reduceMotion ? .easeOut(duration: 0.2) : leave) { setPhase(.leaving) }
            try? await Task.sleep(nanoseconds: leaveNanoseconds)
            withAnimation(reduceMotion ? .easeOut(duration: 0.2) : collapse) { remove() }
            // Keep the removed row invisible until its collapse has finished (a List keeps drawing
            // the old cell during its delete animation), then forget the phase.
            try? await Task.sleep(nanoseconds: 650_000_000)
            var reset = Transaction()
            reset.disablesAnimations = true
            withTransaction(reset) { setPhase(nil) }
        }
    }
}

extension View {
    /// The shared delete look: keeps its rounded corners the whole way, scales to 0.96, then slides
    /// toward `edge` while fading. Apply the same phase to a List row's content AND its row background.
    func deleteExit(_ phase: DeletePhase?, edge: HorizontalEdge = .leading,
                    cornerRadius: CGFloat = Radius.md, clip: Bool = true) -> some View {
        modifier(DeleteExit(phase: phase, edge: edge, cornerRadius: cornerRadius, clip: clip))
    }
}

private struct DeleteExit: ViewModifier {
    let phase: DeletePhase?
    let edge: HorizontalEdge
    let cornerRadius: CGFloat
    let clip: Bool
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    func body(content: Content) -> some View {
        let moving = phase != nil && !reduceMotion
        let direction: CGFloat = edge == .leading ? -1 : 1
        content
            .clipShape(DeleteClipShape(active: clip && phase != nil, cornerRadius: cornerRadius))
            .scaleEffect(moving ? 0.96 : 1)
            .offset(x: moving && phase == .leaving ? direction * DeleteMotion.slideDistance : 0)
            .opacity(phase == .leaving ? 0 : 1)
            .allowsHitTesting(phase == nil)
    }
}

extension View {
    /// Empty states appear after a deleted last item is gone: fade in and scale 0.96 → 1 after 0.15 s,
    /// so the two never overlap. Fade only with Reduce Motion.
    func emptyStateEntrance() -> some View {
        modifier(EmptyStateEntrance())
    }
}

private struct EmptyStateEntrance: ViewModifier {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var shown = false

    func body(content: Content) -> some View {
        content
            .opacity(shown ? 1 : 0)
            .scaleEffect(shown || reduceMotion ? 1 : 0.96)
            .onAppear {
                withAnimation(.easeOut(duration: 0.3).delay(0.15)) { shown = true }
            }
    }
}

/// Rounded clip while a delete plays; effectively no clip at rest (shadows and glows stay intact).
private struct DeleteClipShape: Shape {
    let active: Bool
    let cornerRadius: CGFloat

    func path(in rect: CGRect) -> Path {
        active
            ? RoundedRectangle(cornerRadius: cornerRadius, style: .continuous).path(in: rect)
            : Rectangle().path(in: rect.insetBy(dx: -2000, dy: -2000))
    }
}

/// Lets a detail screen pop back first and then have its row removed, with the row animation,
/// by whichever list shows that item. Falls back to a plain removal if no list claims it.
@MainActor
final class RowDeleteRequests: ObservableObject {
    static let shared = RowDeleteRequests()
    @Published private(set) var requested: Set<UUID> = []

    func request(_ id: UUID, fallback: @escaping () -> Void) {
        requested.insert(id)
        Task { @MainActor in
            try? await Task.sleep(nanoseconds: DeleteMotion.popNanoseconds + 600_000_000)
            if self.requested.remove(id) != nil { fallback() }
        }
    }

    /// The list showing the item takes the request (returns false if someone else already did).
    func claim(_ id: UUID) -> Bool {
        requested.remove(id) != nil
    }
}

// MARK: - Staggered entrance

extension View {
    /// Fades/rises in with a per-index delay on first appearance (fade only with Reduce Motion).
    func staggeredEntrance(_ index: Int, active: Bool) -> some View {
        modifier(StaggeredEntrance(index: index, active: active))
    }
}

private struct StaggeredEntrance: ViewModifier {
    let index: Int
    let active: Bool
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    func body(content: Content) -> some View {
        content
            .opacity(active ? 1 : 0)
            .offset(y: active || reduceMotion ? 0 : 16)
            .scaleEffect(active || reduceMotion ? 1 : 0.98)
            .animation(Motion.adaptive(Motion.smooth, reduceMotion: reduceMotion)
                           .delay(min(Double(index) * Motion.stagger, Motion.maxStaggerDelay)),
                       value: active)
    }
}

// MARK: - Sticky bottom bar

extension View {
    /// Sticky bottom actions (Import, Sign, Update): page margins plus a fade into the ground, so
    /// scrolled content never shows through the buttons.
    func prismBottomBar() -> some View {
        padding(.horizontal, Prism.Metrics.margin)
            .padding(.top, Space.x3)
            .padding(.bottom, Space.x3)
            .frame(maxWidth: .infinity)
            .background {
                LinearGradient(stops: [.init(color: Prism.groundSolid.opacity(0), location: 0),
                                       .init(color: Prism.groundSolid.opacity(0.94), location: 0.3),
                                       .init(color: Prism.groundSolid, location: 1)],
                               startPoint: .top, endPoint: .bottom)
                    .ignoresSafeArea(edges: .bottom)
                    .allowsHitTesting(false)
            }
    }
}

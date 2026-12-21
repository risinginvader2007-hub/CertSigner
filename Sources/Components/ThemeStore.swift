import SwiftUI
import UIKit

/// The chosen accent. A change publishes once, inside one animation: SwiftUI interpolates the
/// colours while rendering, so nothing re-renders per frame.
@MainActor
final class ThemeStore: ObservableObject {
    @Published private(set) var accent: Accent

    init(accent: Accent) { self.accent = accent }

    func apply(_ new: Accent, animated: Bool = true) {
        guard new != accent else { return }
        withAnimation(animated ? PrismMotion.animation(.appearance) : nil) { accent = new }
    }
}

struct RGBA: Equatable {
    var r: Double, g: Double, b: Double, a: Double
    static let clear = RGBA(r: 0, g: 0, b: 0, a: 0)

    init(r: Double, g: Double, b: Double, a: Double) {
        self.r = r; self.g = g; self.b = b; self.a = a
    }

    init(_ color: Color, traits: UITraitCollection) {
        var r: CGFloat = 0, g: CGFloat = 0, b: CGFloat = 0, a: CGFloat = 0
        UIColor(color).resolvedColor(with: traits).getRed(&r, green: &g, blue: &b, alpha: &a)
        self.init(r: Double(r), g: Double(g), b: Double(b), a: Double(a))
    }

    func mixed(with other: RGBA, _ t: Double) -> RGBA {
        RGBA(r: r + (other.r - r) * t, g: g + (other.g - g) * t, b: b + (other.b - b) * t, a: a + (other.a - a) * t)
    }

    var color: Color { Color(.sRGB, red: r, green: g, blue: b, opacity: a) }
}

/// System, Light and Dark.
///
/// Nothing is laid over the screen. The window takes the new look at once, and every colour on the page goes
/// over to it where it is, in one SwiftUI animation (`relit`): there is one thumb, one line of words, one track,
/// and a new choice carries on from the colours that are there. A cross dissolve of the window, as before, showed
/// the moving selection twice, and what Metal draws (recesses, crystal) kept the old look until it had ended.
/// Only the system's own bars, which don't belong to the page, dissolve by themselves.
@MainActor
@Observable
final class AppearanceSwitch {
    static let shared = AppearanceSwitch()
    static let duration: TimeInterval = 0.30

    /// The look is changing because someone chose it. When iOS changes it (its own switch, or the pictures it takes
    /// of an app in the background) the colours are simply the new ones.
    private(set) var isChanging = false
    @ObservationIgnored private var rest: Task<Void, Never>?

    static func apply(_ option: AppearanceOption, animated: Bool = true) {
        let windows = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.flatMap(\.windows)
        for window in windows { set(option.interfaceStyle, on: window, animated: animated) }
    }

    /// The latest choice wins: the style is the window's real state at once.
    static func set(_ style: UIUserInterfaceStyle, on window: UIWindow, animated: Bool) {
        guard window.overrideUserInterfaceStyle != style else { return }
        if animated, !window.isHidden, let scene = window.windowScene, scene.activationState == .foregroundActive {
            shared.begin()
            let next = style == .unspecified ? scene.traitCollection.userInterfaceStyle : style
            if next != window.traitCollection.userInterfaceStyle { for bar in bars(in: window) { dissolve(bar, to: next) } }
        }
        window.overrideUserInterfaceStyle = style
    }

    private func begin() {
        isChanging = true
        rest?.cancel()
        rest = Task {
            try? await Task.sleep(for: .seconds(Self.duration * 1.5))
            if !Task.isCancelled { isChanging = false }
        }
    }

    private static func dissolve(_ bar: UIView, to style: UIUserInterfaceStyle) {
        #if DEBUG
        guard ProcessInfo.processInfo.environment["CS_LOOK"] != "3" else { return }
        #endif
        UIView.transition(with: bar, duration: duration, options: [.transitionCrossDissolve, .allowUserInteraction, .curveEaseInOut]) {
            bar.overrideUserInterfaceStyle = style
            bar.layoutIfNeeded()
        } completion: { _ in
            // From here on it follows its window again, which has had this look since the start.
            bar.overrideUserInterfaceStyle = .unspecified
        }
    }

    private static func bars(in view: UIView) -> [UIView] {
        if view is UINavigationBar || view is UITabBar { return view.isHidden || view.alpha == 0 ? [] : [view] }
        return view.subviews.flatMap { bars(in: $0) }
    }
}

/// On every page and sheet, whose environments change on their own: colours go over to a look that was chosen.
private struct Relit: ViewModifier {
    @Environment(\.colorScheme) private var scheme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    func body(content: Content) -> some View {
        let changing = AppearanceSwitch.shared.isChanging
        content
            // Left alone, iOS fades changed words over the old ones whenever something near them moves. Only while the
            // look changes do words go from one colour to the other.
            .contentTransition(changing ? .interpolate : .identity)
            .animation(changing ? PrismMotion.animation(.appearance, reduceMotion: reduceMotion) : nil, value: scheme)
    }
}

extension View {
    func relit() -> some View { modifier(Relit()) }
}

/// Gives a window its stored appearance before its first frame, so a forced Light or Dark never starts
/// with a flash of the other one.
struct AppearanceAnchor: UIViewRepresentable {
    let option: AppearanceOption

    func makeUIView(context: Context) -> Anchor { Anchor(style: option.interfaceStyle) }
    func updateUIView(_ view: Anchor, context: Context) { view.style = option.interfaceStyle }

    final class Anchor: UIView {
        var style: UIUserInterfaceStyle

        init(style: UIUserInterfaceStyle) {
            self.style = style
            super.init(frame: .zero)
            isUserInteractionEnabled = false
            isAccessibilityElement = false
        }

        @available(*, unavailable)
        required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

        override func willMove(toWindow newWindow: UIWindow?) {
            super.willMove(toWindow: newWindow)
            newWindow?.overrideUserInterfaceStyle = style
        }
    }
}

/// Low Power Mode, observed once for the whole app.
@MainActor
final class PowerMonitor: ObservableObject {
    static let shared = PowerMonitor()
    @Published private(set) var lowPower = ProcessInfo.processInfo.isLowPowerModeEnabled
    private var observer: NSObjectProtocol?

    private init() {
        observer = NotificationCenter.default.addObserver(
            forName: .NSProcessInfoPowerStateDidChange, object: nil, queue: .main
        ) { [weak self] _ in
            Task { @MainActor in self?.lowPower = ProcessInfo.processInfo.isLowPowerModeEnabled }
        }
    }
}

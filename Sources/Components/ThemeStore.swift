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
/// Every window switches inside one UIKit cross dissolve. Before 2.0 a snapshot of the old screen was
/// laid over SwiftUI's own change: the picture held the selection mid-move, and `preferredColorScheme(nil)`
/// did not always return to the system's appearance, so the screen flashed grey and stayed washed out.
@MainActor
enum AppearanceSwitch {
    static let duration: TimeInterval = 0.30

    static func apply(_ option: AppearanceOption, animated: Bool = true) {
        let windows = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.flatMap(\.windows)
        for window in windows { set(option.interfaceStyle, on: window, animated: animated) }
    }

    /// The latest choice wins: the style is the window's real state at once, only its picture dissolves.
    static func set(_ style: UIUserInterfaceStyle, on window: UIWindow, animated: Bool) {
        guard window.overrideUserInterfaceStyle != style else { return }
        guard animated, !window.isHidden, window.windowScene?.activationState == .foregroundActive else {
            window.overrideUserInterfaceStyle = style
            return
        }
        #if DEBUG
        switch trial {
        case 1:
            return UIView.animate(withDuration: duration, delay: 0, options: [.curveEaseInOut, .allowUserInteraction, .beginFromCurrentState]) {
                window.overrideUserInterfaceStyle = style
                window.layoutIfNeeded()
            }
        case 2:
            return UIView.animate(PrismMotion.animation(.appearance)) {
                window.overrideUserInterfaceStyle = style
                window.layoutIfNeeded()
            }
        case 3:
            window.overrideUserInterfaceStyle = style
            return
        default: break
        }
        #endif
        UIView.transition(with: window, duration: duration,
                          options: [.transitionCrossDissolve, .allowUserInteraction, .curveEaseInOut]) {
            window.overrideUserInterfaceStyle = style
            window.layoutIfNeeded()
        }
    }
}

#if DEBUG
/// Which way of changing the look is tried out.
let trial = ProcessInfo.processInfo.environment["CS_LOOK"].flatMap(Int.init) ?? 0
#endif

/// The colours go over from one look to the other on what is there, all in one movement.
private struct Relit: ViewModifier {
    @Environment(\.colorScheme) private var scheme

    func body(content: Content) -> some View {
        #if DEBUG
        content.animation(trial == 3 ? PrismMotion.animation(.appearance) : nil, value: trial == 3 ? scheme : .light)
        #else
        content
        #endif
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

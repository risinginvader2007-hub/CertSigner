import SwiftUI

enum AppTab: String, CaseIterable, Identifiable, Hashable {
    case home, library, sources, settings
    /// iOS 26+ only: the native Liquid Glass search tab.
    case search

    var id: String { rawValue }

    /// Tabs shown in the custom bar on iOS 16–25 (no search tab there).
    static let barTabs: [AppTab] = [.home, .library, .sources, .settings]

    var title: String {
        switch self {
        case .home: return "Home"
        case .library: return "Library"
        case .sources: return "Sources"
        case .settings: return "Settings"
        case .search: return "Search"
        }
    }

    var systemImage: String {
        switch self {
        case .home: return "house.fill"
        case .library: return "square.stack.3d.up.fill"
        case .sources: return "shippingbox.fill"
        case .settings: return "gearshape.fill"
        case .search: return "magnifyingglass"
        }
    }
}

/// Custom floating bar for iOS 16–25 (iOS 26+ uses the native Liquid Glass TabView).
/// Place it with `.safeAreaInset(edge: .bottom)` so content always sits above it.
struct FloatingTabBar: View {
    @Binding var selection: AppTab
    var badges: [AppTab: Int] = [:]
    /// Tabs that show a red dot without a number (when they have no count badge).
    var dots: Set<AppTab> = []

    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        // Codex's PrismSelection: tap or drag across the bar; the single lens follows the finger,
        // lifts while dragging and settles with the release velocity. Cancellation (scroll,
        // backgrounding, Reduce Motion change) snaps back to the committed tab.
        PrismSelection(
            selection: $selection,
            options: AppTab.barTabs,
            accessibilityTitle: "Tabs",
            title: { accessibilityTitle(for: $0) },
            onCommit: { _ in PrismFeedback.selection.play(enabled: true) },
            label: { tab, selected in item(tab, selected: selected) },
            lens: { lifted in PrismLens(lifted: lifted) }
        )
        .padding(Space.x2)
        .glassCapsule()
        .padding(.horizontal, Space.x8)
        .padding(.bottom, Space.x1)
        .animation(PrismMotion.animation(.success, reduceMotion: reduceMotion), value: badges)
        .animation(PrismMotion.animation(.success, reduceMotion: reduceMotion), value: dots)
    }

    private func accessibilityTitle(for tab: AppTab) -> String {
        let badge = badges[tab] ?? 0
        if badge > 0 { return "\(tab.title), \(badge) need attention" }
        if dots.contains(tab) { return "\(tab.title), update available" }
        return tab.title
    }

    private func item(_ tab: AppTab, selected: Bool) -> some View {
        let badge = badges[tab] ?? 0
        let dot = dots.contains(tab)
        return VStack(spacing: Space.x1) {
            ZStack(alignment: .topTrailing) {
                Image(systemName: tab.systemImage)
                    .font(.system(size: 19, weight: .semibold))
                    .symbolBounce(value: selected)
                    .scaleEffect(selected && !reduceMotion ? 1.08 : 1)
                    .frame(width: 30, height: 24)
                if badge > 0 {
                    Text("\(badge)")
                        .font(.system(size: 11, weight: .bold))
                        .foregroundColor(.white)
                        .padding(.horizontal, Space.x1)
                        .frame(minWidth: 17, minHeight: 17)
                        .background(Capsule().fill(Prism.bad))
                        .offset(x: 10, y: -6)
                        .transition(.scale.combined(with: .opacity))
                }
                NotificationDot(visible: badge == 0 && dot)
                    .offset(x: 3, y: -1)
            }
            Text(tab.title)
                .font(.system(size: 11, weight: .semibold))
                .lineLimit(1)
                .minimumScaleFactor(0.8)
        }
        .foregroundStyle(selected ? Prism.ink : Prism.ink3)
        .padding(.vertical, Space.hair)
        .contentShape(Capsule())
    }
}

// MARK: - Glass styling

/// Pre-iOS 26 stand-in for Liquid Glass: Prism's functional-glass fallback (material, rim, glow).
private struct LegacyGlass<S: InsettableShape>: ViewModifier {
    let shape: S

    func body(content: Content) -> some View {
        content.modifier(PrismGlass(shape: shape))
    }
}

extension View {
    /// Liquid Glass capsule on iOS 26+, material capsule before.
    @ViewBuilder
    func glassCapsule() -> some View {
        #if compiler(>=6.2)
        if #available(iOS 26.0, *) {
            self.glassEffect(.regular.interactive(), in: Capsule())
        } else {
            self.modifier(LegacyGlass(shape: Capsule()))
        }
        #else
        self.modifier(LegacyGlass(shape: Capsule()))
        #endif
    }

    /// Round glass background for small floating icon buttons (toolbar items get native glass on iOS 26).
    @ViewBuilder
    func glassIconButton() -> some View {
        #if compiler(>=6.2)
        if #available(iOS 26.0, *) {
            self
        } else {
            self.frame(width: 34, height: 34).modifier(LegacyGlass(shape: Circle()))
        }
        #else
        self.frame(width: 34, height: 34).modifier(LegacyGlass(shape: Circle()))
        #endif
    }

    /// Library search: inline on iOS 16–25; on iOS 26+ the native Search tab handles it.
    @ViewBuilder
    func librarySearchable(text: Binding<String>) -> some View {
        #if compiler(>=6.2)
        if #available(iOS 26.0, *) {
            self
        } else {
            self.searchable(text: text, prompt: "Search signed apps")
        }
        #else
        self.searchable(text: text, prompt: "Search signed apps")
        #endif
    }
}

import SwiftUI

enum PrismTransitionID: Hashable {
    case appIcon(UUID)
}

extension View {
    /// The icon that opens an app's page. Put it on the icon itself, inside the link's label: any
    /// scale or press effect outside it would make the icon jump when the page closes.
    @ViewBuilder
    func prismZoomSource(_ id: PrismTransitionID, side: CGFloat = 44, namespace: Namespace.ID, enabled: Bool) -> some View {
        if enabled {
            matchedTransitionSource(id: id, in: namespace) { source in
                source.clipShape(RoundedRectangle(cornerRadius: side * 0.2237, style: .continuous))
            }
        } else {
            self
        }
    }

    /// The page the icon opens. Call on the destination's root.
    @ViewBuilder
    func prismZoomDestination(_ id: PrismTransitionID, namespace: Namespace.ID, enabled: Bool) -> some View {
        if enabled {
            navigationTransition(.zoom(sourceID: id, in: namespace))
        } else {
            self
        }
    }
}

/// A screen's full size, bars included, and how much of it the bars at the top take.
struct PrismPageArea: Equatable {
    var top: CGFloat = 0
    var size = CGSize.zero

    /// A certificate's distance from the bars on its own page.
    static let certificateTop: CGFloat = 8

    init() {}

    init(_ proxy: GeometryProxy) {
        let insets = proxy.safeAreaInsets
        top = insets.top
        size = CGSize(width: proxy.size.width + insets.leading + insets.trailing, height: proxy.size.height + insets.top + insets.bottom)
    }
}

extension EnvironmentValues {
    /// The screen this view scrolls in.
    @Entry var prismPageArea = PrismPageArea()
}

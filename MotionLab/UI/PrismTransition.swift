import SwiftUI

enum PrismTransitionID: Hashable {
    case certificate(UUID)
    case appIcon(UUID)
}

extension View {
    /// Apply to the source label inside a native navigation link.
    @ViewBuilder
    func prismZoomSource(_ id: PrismTransitionID, namespace: Namespace.ID, enabled: Bool) -> some View {
        if #available(iOS 18.0, *), enabled {
            matchedTransitionSource(id: id, in: namespace)
        } else {
            self
        }
    }

    /// Call on the destination root. Legacy routes keep system navigation and fade the destination content.
    @ViewBuilder
    func prismZoomDestination(_ id: PrismTransitionID, namespace: Namespace.ID, enabled: Bool) -> some View {
        if #available(iOS 18.0, *) {
            if enabled {
                navigationTransition(.zoom(sourceID: id, in: namespace))
            } else {
                modifier(PrismDestinationFade())
            }
        } else {
            modifier(PrismDestinationFade())
        }
    }

    /// For an alternate element inside the same hierarchy. Keep one source at a time.
    @ViewBuilder
    func prismMatchedElement(_ id: PrismTransitionID, namespace: Namespace.ID, enabled: Bool) -> some View {
        if enabled {
            matchedGeometryEffect(id: id, in: namespace)
        } else {
            self
        }
    }
}

/// Presentation-only fallback. No overlay copy, shared source or back-gesture override.
private struct PrismDestinationFade: ViewModifier {
    @State private var visible = false

    func body(content: Content) -> some View {
        content.opacity(visible ? 1 : 0)
            .task {
                await Task.yield()
                guard !Task.isCancelled else { return }
                withAnimation(PrismMotion.animation(.navigation, reduceMotion: true)) { visible = true }
            }
    }
}

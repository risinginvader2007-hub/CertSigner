import SwiftUI

enum PrismTransitionID: Hashable {
    case certificate(UUID)
    case appIcon(UUID)
}

extension View {
    /// Apply to the source label inside a native navigation link.
    @ViewBuilder
    func prismZoomSource(_ id: PrismTransitionID, namespace: Namespace.ID, enabled: Bool) -> some View {
        if enabled {
            matchedTransitionSource(id: id, in: namespace)
        } else {
            self
        }
    }

    /// Call on the destination root.
    @ViewBuilder
    func prismZoomDestination(_ id: PrismTransitionID, namespace: Namespace.ID, enabled: Bool) -> some View {
        if enabled {
            navigationTransition(.zoom(sourceID: id, in: namespace))
        } else {
            self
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

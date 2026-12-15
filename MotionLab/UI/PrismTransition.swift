import SwiftUI

enum PrismTransitionID: Hashable {
    case certificate(UUID)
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

    /// A certificate's page, opened from Home. The certificate stands in the same place on both
    /// pages, so on iOS 27 only what surrounds it changes. A zoom scaled the whole page into the card
    /// and showed the certificate twice.
    @ViewBuilder
    func prismCertificatePage() -> some View {
        #if compiler(>=6.4)
        if #available(iOS 27, *) {
            navigationTransition(.crossFade)
        } else {
            self
        }
        #else
        self
        #endif
    }
}

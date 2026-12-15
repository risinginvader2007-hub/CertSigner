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

    /// A certificate that opens its own page. The certificate is one object on both: the page fades in
    /// around it while the certificate glides the last points to its new place, and back again.
    ///
    /// The system's zoom grows a page out of its source. Grown out of the card, the page arrived
    /// squeezed, with a second, smaller certificate in it. So the source is as large as the page, with
    /// this certificate in it exactly where the page has its own: nothing is scaled, and wherever the
    /// two fade into each other they cover each other. Put it outside the link and its press effect.
    func prismCertificateSource(_ id: UUID, namespace: Namespace.ID) -> some View {
        modifier(PrismCertificateSource(id: id, namespace: namespace))
    }

    /// The page it opens. Call on the destination's root.
    func prismCertificatePage(_ id: UUID, namespace: Namespace.ID) -> some View {
        navigationTransition(.zoom(sourceID: PrismTransitionID.certificate(id), in: namespace))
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

    /// The room between a certificate and this page's edges, when it stands where its own page has it.
    func room(around certificate: CGSize) -> EdgeInsets {
        let side = max(0, (size.width - certificate.width) / 2), above = top + Self.certificateTop
        return EdgeInsets(top: above, leading: side, bottom: max(0, size.height - above - certificate.height), trailing: side)
    }
}

extension EnvironmentValues {
    /// The screen this view scrolls in.
    @Entry var prismPageArea = PrismPageArea()
}

private struct PrismCertificateSource: ViewModifier {
    let id: UUID
    let namespace: Namespace.ID
    @Environment(\.prismPageArea) private var page
    @State private var size = CGSize.zero

    func body(content: Content) -> some View {
        // Taken back outside the source: what is around the certificate in the list doesn't move.
        let room = page.room(around: size)
        content
            .onGeometryChange(for: CGSize.self) { $0.size } action: { size = $0 }
            .padding(room)
            // A trace of the page's own colour: the system passes over a source that draws nothing at
            // its edges and zooms out of the middle of the screen instead.
            .background { Prism.groundSolid.opacity(0.004).allowsHitTesting(false).accessibilityHidden(true) }
            .matchedTransitionSource(id: PrismTransitionID.certificate(id), in: namespace)
            .padding(EdgeInsets(top: -room.top, leading: -room.leading, bottom: -room.bottom, trailing: -room.trailing))
    }
}

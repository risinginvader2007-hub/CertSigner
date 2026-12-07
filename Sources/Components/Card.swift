import SwiftUI

struct Card<Content: View>: View {
    var padding: CGFloat
    private let content: Content

    init(padding: CGFloat = Theme.padding, @ViewBuilder content: () -> Content) {
        self.padding = padding
        self.content = content()
    }

    var body: some View {
        content
            .padding(padding)
            .frame(maxWidth: .infinity, alignment: .leading)
            .cardBackground()
    }
}

extension View {
    /// Prism content glass (M1).
    func cardBackground(cornerRadius: CGFloat = Theme.corner) -> some View {
        modifier(CardSurface(cornerRadius: cornerRadius))
    }
}

/// Every card is Prism content glass (M1): a fill with a neutral rim and one shadow, no blur.
/// `glow` is kept for source compatibility; Prism has no coloured glows on content.
struct CardSurface: ViewModifier {
    var cornerRadius: CGFloat
    var glow: Color? = nil

    func body(content: Content) -> some View {
        content.modifier(PrismContentSurface(shape: RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)))
    }
}

/// A titled group: Prism section label above a Card.
struct CardSection<Content: View>: View {
    let title: String
    var systemImage: String? = nil
    private let content: Content

    init(_ title: String, systemImage: String? = nil, @ViewBuilder content: () -> Content) {
        self.title = title
        self.systemImage = systemImage
        self.content = content()
    }

    var body: some View {
        VStack(alignment: .leading, spacing: Space.x2) {
            SectionHeader(title, systemImage: systemImage)

            Card { VStack(alignment: .leading, spacing: Space.x3) { content } }
        }
    }
}

/// A label / value row used inside cards: ink label, ink2 value (SF Mono for identifiers).
struct InfoRow: View {
    let label: String
    let value: String
    var systemImage: String? = nil
    var monospaced: Bool = false
    var copyable: Bool = false

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: Space.x3) {
            if let systemImage {
                Image(systemName: systemImage)
                    .font(.subheadline.weight(.medium))
                    .foregroundStyle(Prism.ink3)
                    .frame(width: 20)
            }
            Text(label)
                .font(.body.weight(.medium))
                .foregroundStyle(Prism.ink)
            Spacer(minLength: 12)
            Text(value)
                .font(monospaced ? Prism.Typeface.identifier.weight(.medium) : .body)
                .foregroundStyle(Prism.ink2)
                .monospacedDigit()
                .multilineTextAlignment(.trailing)
                // Values here are names / IDs: one line, shrink a little, truncate in the middle.
                .identifierText(minimumScale: 0.7)
                .textSelection(.enabled)
        }
        .frame(minHeight: 30)
        .contextMenu {
            if copyable {
                Button {
                    UIPasteboard.general.string = value
                } label: {
                    Label("Copy", systemImage: "doc.on.doc")
                }
            }
        }
        .accessibilityElement(children: .combine)
    }
}

/// Hairline between rows inside one Prism surface, inset from the leading edge.
struct PrismHairline: View {
    var inset: CGFloat = Space.x4

    var body: some View {
        Rectangle()
            .fill(Prism.line)
            .frame(height: 1)
            .padding(.leading, inset)
            .accessibilityHidden(true)
    }
}

/// A Prism group: rows on one content-glass surface (radius 24), separated by inset hairlines.
/// Rows supply their own horizontal padding of 16.
struct PrismGroup<Content: View>: View {
    var cornerRadius: CGFloat = Prism.Radius.card
    private let content: Content

    init(cornerRadius: CGFloat = Prism.Radius.card, @ViewBuilder content: () -> Content) {
        self.cornerRadius = cornerRadius
        self.content = content()
    }

    var body: some View {
        VStack(spacing: 0) { content }
            .frame(maxWidth: .infinity, alignment: .leading)
            .prismContent(cornerRadius: cornerRadius)
    }
}

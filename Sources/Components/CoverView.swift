import SwiftUI

/// The top of a page that is about an app: its own icon as a cover, with words and one key on it.
/// It runs up behind the status bar and stretches a little when the page is pulled.
struct CoverView<Content: View>: View {
    let name: String
    let icon: UIImage?
    var layout: CoverArt.Layout
    /// The page's own title, when the cover belongs to a tab.
    let heading: String?
    /// Grey: what is shown is a saved copy.
    var faded: Bool
    private let key: String
    private let content: Content

    @State private var picture: UIImage?
    @State private var shownKey: String?
    @Environment(\.dynamicTypeSize) private var typeSize
    @Environment(\.prismPageArea) private var page
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    init(name: String, icon: UIImage?, layout: CoverArt.Layout = .source, heading: String? = nil, faded: Bool = false, @ViewBuilder content: () -> Content) {
        self.name = name
        self.heading = heading
        self.icon = icon
        self.layout = layout
        self.faded = faded
        self.content = content()
        key = CoverStore.key(icon: icon, name: name, layout: layout)
        _picture = State(initialValue: CoverStore.ready(key))
    }

    var body: some View {
        VStack(alignment: .leading, spacing: Space.x4) {
            // At accessibility sizes the words reach up to the title, so it stands above them.
            if let heading, typeSize.isAccessibilitySize { PrismCoverTitle(title: heading) }
            content
        }
        .padding(.horizontal, Prism.Metrics.margin)
        .padding(.bottom, Space.x5)
        .padding(.top, 116)
        .frame(maxWidth: .infinity, minHeight: CGFloat(layout.height), alignment: .bottomLeading)
        .overlay(alignment: .topLeading) {
            if let heading, !typeSize.isAccessibilitySize {
                PrismCoverTitle(title: heading).padding(.horizontal, Prism.Metrics.margin).padding(.top, page.top)
            }
        }
        .background { art }
        .task(id: key) {
            guard shownKey != key else { return }
            let made = await CoverStore.shared.cover(icon: icon, name: name, layout: layout)
            guard !Task.isCancelled, let made else { return }
            shownKey = key
            guard made !== picture else { return }
            withAnimation(PrismMotion.animation(.appearance, reduceMotion: reduceMotion)) { picture = made }
        }
    }

    private var art: some View {
        ZStack {
            // Until the first picture is made, the ink already has something dark to stand on.
            LinearGradient(colors: [Prism.rgb(0x4A4744), Prism.rgb(0x211F1E)], startPoint: .top, endPoint: .bottom)
            if let picture {
                Color.clear
                    .overlay { Image(uiImage: picture).resizable().aspectRatio(contentMode: .fill) }
                    .id(ObjectIdentifier(picture))
                    .transition(.opacity)
            }
            // The status bar and the bar's buttons are white too.
            LinearGradient(colors: [.black.opacity(0.30), .clear], startPoint: .top, endPoint: UnitPoint(x: 0.5, y: 0.45))
            // At accessibility sizes the words can reach above the part the cover was darkened for.
            if typeSize.isAccessibilitySize { Color.black.opacity(0.35) }
        }
        .clipped()
        .saturation(faded ? 0 : 1)
        .brightness(faded ? -0.08 : 0)
        .visualEffect { content, geometry in
            let pull = max(0, geometry.frame(in: .scrollView).minY)
            return content.scaleEffect(1 + pull / max(geometry.size.height, 1), anchor: .bottom)
        }
        .accessibilityHidden(true)
        .allowsHitTesting(false)
    }
}

/// Words on a cover: an optional line, the name, a sentence.
struct CoverText: View {
    var eyebrow: String?
    let title: String
    var detail: String?
    var role: PrismText = .title
    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            if let eyebrow { small(eyebrow) }
            Text(title)
                .prismText(role)
                .foregroundStyle(Prism.coverInk)
                .lineLimit(typeSize.isAccessibilitySize ? 4 : 2)
                .minimumScaleFactor(0.75)
                .accessibilityAddTraits(.isHeader)
            if let detail { small(detail).padding(.top, 3) }
        }
        .shadow(color: .black.opacity(0.28), radius: 1.5, y: 1)
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func small(_ text: String) -> some View {
        Text(text)
            .prismText(.detail)
            .fontWeight(.medium)
            .monospacedDigit()
            .foregroundStyle(Prism.coverInk2)
            .lineLimit(typeSize.isAccessibilitySize ? 5 : 2)
    }
}

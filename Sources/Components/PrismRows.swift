import SwiftUI

// Content: flat rows on the ground, separated by hairlines. No cards.

// MARK: - Groups and rows

struct PrismHairline: View {
    var body: some View {
        Rectangle()
            .fill(Prism.line)
            .frame(height: 0.5)
            .accessibilityHidden(true)
    }
}

/// Rows with a hairline between each two, an optional label above and a sentence below.
struct PrismGroup<Content: View>: View {
    var title: String?
    var footer: String?
    @ViewBuilder var content: Content

    init(_ title: String? = nil, footer: String? = nil, @ViewBuilder content: () -> Content) {
        self.title = title
        self.footer = footer
        self.content = content()
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            if let title {
                Text(title)
                    .prismText(.group)
                    .foregroundStyle(Prism.ink2)
                    .padding(.bottom, 3)
                    .accessibilityAddTraits(.isHeader)
            }
            Group(subviews: content) { rows in
                ForEach(rows) { row in
                    row
                    if row.id != rows.last?.id { PrismHairline() }
                }
            }
            if let footer {
                Text(footer)
                    .prismText(.detail)
                    .foregroundStyle(Prism.ink2)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.top, 6)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

/// "Signed recently        All 6 ›"
struct PrismSectionHeader<Trailing: View>: View {
    let title: String
    @ViewBuilder var trailing: Trailing

    init(_ title: String, @ViewBuilder trailing: () -> Trailing) {
        self.title = title
        self.trailing = trailing()
    }

    var body: some View {
        HStack(alignment: .firstTextBaseline) {
            Text(title)
                .prismText(.section)
                .foregroundStyle(Prism.ink)
                .accessibilityAddTraits(.isHeader)
            Spacer(minLength: Space.x3)
            trailing
        }
        .frame(minHeight: 32)
    }
}

extension PrismSectionHeader where Trailing == EmptyView {
    init(_ title: String) { self.init(title) { EmptyView() } }
}

/// A link to the whole of what is shown in part.
struct PrismMoreLabel: View {
    let title: String
    @Environment(\.prismAccent) private var accent

    var body: some View {
        HStack(spacing: 3) {
            Text(title)
            Image(systemName: "chevron.right").font(.caption.weight(.semibold))
        }
        .prismText(.detail)
        .fontWeight(.medium)
        .foregroundStyle(accent.text)
        .frame(minHeight: Prism.Metrics.minTarget)
        .contentShape(Rectangle())
    }
}

struct PrismChevron: View {
    var body: some View {
        Image(systemName: "chevron.right")
            .font(.footnote.weight(.semibold))
            .foregroundStyle(Prism.ink2.opacity(0.75))
            .accessibilityHidden(true)
    }
}

/// A title, an optional sentence under it, and something on the right. Long values drop under the
/// title instead of being cut.
struct PrismRow<Trailing: View>: View {
    let title: String
    var detail: String?
    var tint: Color
    private let trailing: Trailing
    @Environment(\.dynamicTypeSize) private var typeSize

    init(_ title: String, detail: String? = nil, tint: Color = Prism.ink, @ViewBuilder trailing: () -> Trailing) {
        self.title = title
        self.detail = detail
        self.tint = tint
        self.trailing = trailing()
    }

    var body: some View {
        Group {
            if typeSize.isAccessibilitySize {
                // A value needs its own line; a chevron alone doesn't.
                let layout = Trailing.self == PrismChevron.self ? AnyLayout(HStackLayout(spacing: Space.x4))
                                                                : AnyLayout(VStackLayout(alignment: .leading, spacing: Space.x2))
                layout {
                    label
                    trailing
                }
                .padding(.vertical, Space.x3)
                .frame(maxWidth: .infinity, alignment: .leading)
            } else {
                HStack(spacing: Space.x4) {
                    label
                    Spacer(minLength: 0)
                    trailing
                }
            }
        }
        .frame(minHeight: detail == nil ? Prism.Metrics.rowHeight : 58)
        .contentShape(Rectangle())
    }

    private var label: some View {
        VStack(alignment: .leading, spacing: Space.hair) {
            Text(title)
                .prismText(.body)
                .foregroundStyle(tint)
            if let detail {
                Text(detail)
                    .prismText(.rowDetail)
                    .foregroundStyle(Prism.ink2)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .layoutPriority(1)
    }
}

extension PrismRow where Trailing == EmptyView {
    init(_ title: String, detail: String? = nil, tint: Color = Prism.ink) {
        self.init(title, detail: detail, tint: tint) { EmptyView() }
    }
}

extension PrismRow where Trailing == PrismValue {
    /// A value, with a chevron when the row opens something.
    init(_ title: String, detail: String? = nil, value: String, opens: Bool = false, identifier: Bool = false) {
        self.init(title, detail: detail) { PrismValue(text: value, opens: opens, identifier: identifier) }
    }
}

struct PrismValue: View {
    let text: String
    var opens = false
    var identifier = false

    var body: some View {
        HStack(spacing: Space.x2) {
            Text(text)
                .prismText(identifier ? .identifier : .body)
                .monospacedDigit()
                .foregroundStyle(Prism.ink2)
                .lineLimit(1)
                .truncationMode(.middle)
                .minimumScaleFactor(identifier ? 0.75 : 0.85)
                // A figure or a date is never cut; the name beside it wraps instead.
                .fixedSize(horizontal: !identifier && text.count <= 14, vertical: false)
            if opens { PrismChevron() }
        }
    }
}

// MARK: - App rows

/// One row for every app, everywhere: icon, name, one line about it, one action or value.
struct AppRow<Trailing: View>: View {
    enum Size { case regular, dense, lead }

    let name: String
    let detail: Text
    let icon: AnyView
    var size: Size
    var faded: Bool
    /// Searched text: underlined in the name where it matches.
    var highlight: String
    /// The detail said ever shorter, longest first: the longest that fits is shown whole, instead of
    /// one line cut somewhere in its figures. Only the last may be cut.
    var details: [String]
    var detailInk: Color
    private let trailing: Trailing
    @Environment(\.dynamicTypeSize) private var typeSize
    @Environment(\.prismAccent) private var accent

    /// Icon side for a size.
    static func side(_ size: Size) -> CGFloat {
        switch size {
        case .regular: return 44
        case .dense: return 34
        case .lead: return 56
        }
    }

    init<Icon: View>(_ name: String, detail: Text, shorter details: [String] = [], detailInk: Color = Prism.ink2, size: Size = .regular, faded: Bool = false, highlight: String = "",
                     @ViewBuilder icon: (CGFloat) -> Icon, @ViewBuilder trailing: () -> Trailing) {
        self.name = name
        self.detail = detail
        self.size = size
        self.faded = faded
        self.highlight = highlight
        self.details = details
        self.detailInk = detailInk
        self.icon = AnyView(icon(Self.side(size)))
        self.trailing = trailing()
    }

    var body: some View {
        Group {
            if typeSize.isAccessibilitySize {
                // What is short enough (a time, a spinner) stays beside the name.
                ViewThatFits(in: .horizontal) {
                    HStack(spacing: 14) { art; text; Spacer(minLength: 0); trailing }
                    VStack(alignment: .leading, spacing: Space.x3) {
                        HStack(spacing: 14) { art; text }
                        trailing
                    }
                }
                .padding(.vertical, Space.x2)
                .frame(maxWidth: .infinity, alignment: .leading)
            } else {
                HStack(spacing: size == .dense ? 11 : 13) {
                    art
                    text
                    Spacer(minLength: 0)
                    trailing
                }
            }
        }
        .frame(minHeight: size == .dense ? 46 : (size == .lead ? 64 : 58))
        .contentShape(Rectangle())
    }

    private var art: some View { icon.saturation(faded ? 0.25 : 1).opacity(faded ? 0.7 : 1) }

    @ViewBuilder
    private var text: some View {
        if size == .dense {
            HStack(alignment: .firstTextBaseline, spacing: 10) {
                title.layoutPriority(1)
                subtitle
            }
        } else {
            VStack(alignment: .leading, spacing: 1) { title; subtitle }
        }
    }

    private var title: some View {
        Text(markedName)
            .prismText(size == .lead ? .appName : .row)
            .foregroundStyle(Prism.ink)
            .lineLimit(typeSize.isAccessibilitySize || size == .lead ? 2 : 1)
            .minimumScaleFactor(size == .lead ? 0.8 : 1)
    }

    private var markedName: AttributedString {
        var text = AttributedString(name)
        if !highlight.isEmpty, let range = text.range(of: highlight, options: [.caseInsensitive, .diacriticInsensitive]) {
            text[range].underlineStyle = .single
            text[range].underlineColor = UIColor(accent.fill)
        }
        return text
    }

    @ViewBuilder
    private var subtitle: some View {
        if details.isEmpty || typeSize.isAccessibilitySize {
            line(detail)
        } else {
            ViewThatFits(in: .horizontal) {
                line(detail)
                ForEach(details, id: \.self) { line(Text($0)) }
            }
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(detail)
        }
    }

    private func line(_ text: Text) -> some View {
        text
            .prismText(.rowDetail)
            .monospacedDigit()
            .foregroundStyle(detailInk)
            .lineLimit(typeSize.isAccessibilitySize ? 3 : 1)
    }
}

extension AppRow where Trailing == EmptyView {
    init<Icon: View>(_ name: String, detail: Text, shorter details: [String] = [], detailInk: Color = Prism.ink2, size: Size = .regular, faded: Bool = false, highlight: String = "",
                     @ViewBuilder icon: (CGFloat) -> Icon) {
        self.init(name, detail: detail, shorter: details, detailInk: detailInk, size: size, faded: faded, highlight: highlight, icon: icon) { EmptyView() }
    }
}

// MARK: - Facts

/// One fact in a `PrismFacts` grid.
struct PrismFact: Identifiable {
    let label: String
    let value: String
    var good = false
    var tone: PrismTone? = nil
    var id: String { label }
}

/// Facts in two columns: a quiet label over its value. One column at accessibility sizes.
struct PrismFacts: View {
    let facts: [PrismFact]
    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        let columns = Array(repeating: GridItem(.flexible(), spacing: Space.x5, alignment: .topLeading), count: typeSize.isAccessibilitySize ? 1 : 2)
        LazyVGrid(columns: columns, alignment: .leading, spacing: 15) {
            ForEach(facts) { fact in
                VStack(alignment: .leading, spacing: 3) {
                    Text(fact.label)
                        .prismText(.rowDetail)
                        .foregroundStyle(Prism.ink2)
                    HStack(spacing: 5) {
                        if fact.good { Image(systemName: "checkmark").font(.footnote.weight(.bold)) }
                        Text(fact.value)
                            .prismText(.row)
                            .monospacedDigit()
                            .lineLimit(typeSize.isAccessibilitySize ? 3 : 1)
                            .minimumScaleFactor(0.8)
                            .truncationMode(.middle)
                    }
                    .foregroundStyle(fact.good ? Prism.ok : fact.tone?.color ?? Prism.ink)
                }
                .accessibilityElement(children: .combine)
            }
        }
    }
}

/// A tall narrow figure beside what it means: days left, the signing step, megabytes used.
struct PrismReadout: View {
    let figure: String
    var eyebrow: String?
    let title: String
    var detail: String?
    var tone: PrismTone = .neutral
    var size: CGFloat = 124
    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        let color = tone == .warn || tone == .bad ? tone.color : Prism.ink
        let layout = typeSize.isAccessibilitySize ? AnyLayout(VStackLayout(alignment: .leading, spacing: Space.x3))
                                                  : AnyLayout(HStackLayout(alignment: .lastTextBaseline, spacing: Space.x4))
        layout {
            Text(figure)
                .prismFigure(size)
                .tracking(-size * 0.03)
                .foregroundStyle(color)
                .numericTransition()
                .fixedSize()
                // The font's own line box is far taller than its digits.
                .padding(.vertical, -size * 0.13)
                .layoutPriority(1)
            VStack(alignment: .leading, spacing: Space.hair) {
                if let eyebrow { Text(eyebrow).prismText(.detail).fontWeight(.medium).foregroundStyle(Prism.ink2) }
                Text(title).prismText(.say).foregroundStyle(color)
                if let detail {
                    Text(detail).prismText(.detail).monospacedDigit().foregroundStyle(Prism.ink2)
                }
            }
            .fixedSize(horizontal: false, vertical: true)
        }
        .accessibilityElement(children: .combine)
    }
}

// MARK: - Statements

/// A statement and the sentence that explains it. Empty, missing and failed content all use this.
struct PrismStatement<Actions: View>: View {
    let title: String
    var message: String?
    var large: Bool
    private let actions: Actions

    init(_ title: String, message: String? = nil, large: Bool = false, @ViewBuilder actions: () -> Actions) {
        self.title = title
        self.message = message
        self.large = large
        self.actions = actions()
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Text(title)
                .prismText(large ? .name : .say)
                .foregroundStyle(Prism.ink)
                .accessibilityAddTraits(.isHeader)
            if let message {
                Text(message)
                    .prismText(.detail)
                    .foregroundStyle(Prism.ink2)
                    .padding(.top, large ? 10 : 6)
            }
            actions.padding(.top, Space.x5)
        }
        .fixedSize(horizontal: false, vertical: true)
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

extension PrismStatement where Actions == EmptyView {
    init(_ title: String, message: String? = nil, large: Bool = false) {
        self.init(title, message: message, large: large) { EmptyView() }
    }
}

/// A red or amber line under something that needs fixing.
struct PrismNote: View {
    let text: String
    var tone: PrismTone = .bad

    var body: some View {
        Label {
            Text(text).fixedSize(horizontal: false, vertical: true)
        } icon: {
            Image(systemName: tone == .ok ? "checkmark.circle" : "exclamationmark.circle")
        }
        .prismText(.detail)
        .foregroundStyle(tone.color)
        .accessibilityElement(children: .combine)
    }
}

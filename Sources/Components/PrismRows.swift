import SwiftUI

// Content: rows on tiles, tiles on the ground.

// MARK: - Groups and rows

struct PrismHairline: View {
    var body: some View {
        Rectangle()
            .fill(Prism.line)
            .frame(height: 0.5)
            .accessibilityHidden(true)
    }
}

/// A tile of rows with a hairline between each two. What a row washes when it is pressed ends at the
/// tile's corners.
struct PrismRows<Content: View>: View {
    @ViewBuilder var content: Content

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Group(subviews: content) { rows in
                ForEach(rows) { row in
                    row.padding(.horizontal, Prism.Metrics.inset)
                        .overlay(alignment: .top) { if row.id != rows.first?.id { PrismHairline() } }
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .clipShape(RoundedRectangle(cornerRadius: Prism.Radius.tile, style: .continuous))
        .prismTile()
    }
}

/// Rows with an optional label above and a sentence below.
struct PrismGroup<Content: View>: View {
    var title: String?
    var note: String?
    var tone: PrismTone
    var footer: String?
    @ViewBuilder var content: Content

    init(_ title: String? = nil, note: String? = nil, tone: PrismTone = .neutral, footer: String? = nil, @ViewBuilder content: () -> Content) {
        self.title = title
        self.note = note
        self.tone = tone
        self.footer = footer
        self.content = content()
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            if let title { PrismGroupTitle(title, note: note, tone: tone) }
            PrismRows { content }
            if let footer { PrismFootnote(footer) }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

/// The label over a tile.
struct PrismGroupTitle: View {
    let title: String
    /// How things stand with the whole group, at the other end.
    var note: String?
    var tone: PrismTone

    init(_ title: String, note: String? = nil, tone: PrismTone = .neutral) {
        self.title = title
        self.note = note
        self.tone = tone
    }

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: Space.x3) {
            Text(title)
                .prismText(.row)
                .foregroundStyle(Prism.ink)
                .fixedSize(horizontal: false, vertical: true)
            if let note {
                Spacer(minLength: 0)
                Text(note)
                    .prismText(.detail)
                    .monospacedDigit()
                    .foregroundStyle(tone == .neutral ? Prism.ink2 : tone.color)
                    .multilineTextAlignment(.trailing)
            }
        }
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(.isHeader)
        .onGround()
        .padding(.bottom, 10)
    }
}

/// The sentence under a tile.
struct PrismFootnote: View {
    let text: String

    init(_ text: String) { self.text = text }

    var body: some View {
        Text(text)
            .prismText(.caption)
            .lineSpacing(1.5)
            .foregroundStyle(Prism.ink2)
            .fixedSize(horizontal: false, vertical: true)
            .onGround()
            .padding(.top, 10)
    }
}

extension View {
    /// Words that stand on the ground rather than on a tile: 4 pt further in than the tiles.
    func onGround() -> some View { padding(.horizontal, Prism.Metrics.text - Prism.Metrics.margin) }
}

/// "Signed recently        All 6"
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
                .prismText(.heading)
                .foregroundStyle(Prism.ink)
                .fixedSize(horizontal: false, vertical: true)
                .accessibilityAddTraits(.isHeader)
            Spacer(minLength: Space.x3)
            trailing
        }
        .onGround()
        .padding(.bottom, Space.x3)
    }
}

extension PrismSectionHeader where Trailing == EmptyView {
    init(_ title: String) { self.init(title) { EmptyView() } }
}

/// A link to the whole of what is shown in part. 44 pt to touch, without pushing the line apart.
struct PrismMoreLabel: View {
    let title: String
    var showsChevron = false
    @Environment(\.prismAccent) private var accent

    var body: some View {
        HStack(spacing: Space.x1) {
            Text(title)
            if showsChevron { Image(systemName: "chevron.forward").font(.caption.weight(.semibold)) }
        }
        .prismText(.detail)
        .fontWeight(.medium)
        .monospacedDigit()
        .foregroundStyle(accent.text)
        .contentShape(Rectangle().inset(by: -13))
    }
}

struct PrismChevron: View {
    var body: some View {
        Image(systemName: "chevron.forward")
            .font(.footnote.weight(.semibold))
            .foregroundStyle(Prism.ink3)
            .accessibilityHidden(true)
    }
}

/// A symbol in a small well, at the start of a row.
struct PrismWell: View {
    let systemImage: String
    var tint: Color = Prism.ink
    @ScaledMetric(relativeTo: .body) private var side: CGFloat = 32

    var body: some View {
        Image(systemName: systemImage)
            .font(.system(size: side * 0.47, weight: .semibold))
            .foregroundStyle(tint)
            .frame(width: side, height: side)
            .prismRecess(radius: side * 0.28)
            .accessibilityHidden(true)
    }
}

/// A title, an optional sentence under it, and something on the right. Long values drop under the
/// title instead of being cut.
struct PrismRow<Trailing: View>: View {
    let title: String
    var detail: String?
    var tint: Color
    var systemImage: String?
    private let trailing: Trailing
    @Environment(\.dynamicTypeSize) private var typeSize

    init(_ title: String, detail: String? = nil, tint: Color = Prism.ink, systemImage: String? = nil, @ViewBuilder trailing: () -> Trailing) {
        self.title = title
        self.detail = detail
        self.tint = tint
        self.systemImage = systemImage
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
                .padding(.vertical, Space.x1)
                .frame(maxWidth: .infinity, alignment: .leading)
            } else {
                HStack(spacing: 14) {
                    if let systemImage { PrismWell(systemImage: systemImage, tint: tint) }
                    label
                    Spacer(minLength: 0)
                    trailing
                }
            }
        }
        .padding(.vertical, 10)
        .frame(minHeight: detail == nil ? 56 : 66)
        .contentShape(Rectangle())
    }

    private var label: some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(title)
                .prismText(.row)
                .foregroundStyle(tint)
                .fixedSize(horizontal: false, vertical: true)
            if let detail {
                Text(detail)
                    .prismText(.rowDetail)
                    .lineSpacing(1)
                    .foregroundStyle(Prism.ink2)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .layoutPriority(1)
    }
}

extension PrismRow where Trailing == EmptyView {
    init(_ title: String, detail: String? = nil, tint: Color = Prism.ink, systemImage: String? = nil) {
        self.init(title, detail: detail, tint: tint, systemImage: systemImage) { EmptyView() }
    }
}

extension PrismRow where Trailing == PrismValue {
    /// A value, with a chevron when the row opens something.
    init(_ title: String, detail: String? = nil, systemImage: String? = nil, value: String, opens: Bool = false, identifier: Bool = false) {
        self.init(title, detail: detail, systemImage: systemImage) { PrismValue(text: value, opens: opens, identifier: identifier) }
    }
}

struct PrismValue: View {
    let text: String
    var opens = false
    var identifier = false

    var body: some View {
        HStack(spacing: 6) {
            Text(text)
                .prismText(identifier ? .identifier : .detail)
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

/// A fact: its name, quietly, and what it is.
struct PrismFactRow: View {
    let name: String
    let value: String
    var tone: PrismTone? = nil
    var isIdentifier = false
    @Environment(\.dynamicTypeSize) private var typeSize

    init(_ name: String, _ value: String, tone: PrismTone? = nil, isIdentifier: Bool = false) {
        self.name = name
        self.value = value
        self.tone = tone
        self.isIdentifier = isIdentifier
    }

    var body: some View {
        let layout = typeSize.isAccessibilitySize ? AnyLayout(VStackLayout(alignment: .leading, spacing: Space.x1)) : AnyLayout(HStackLayout(spacing: Space.x4))
        layout {
            Text(name).prismText(.detail).foregroundStyle(Prism.ink2).fixedSize(horizontal: false, vertical: true)
            if !typeSize.isAccessibilitySize { Spacer(minLength: 0) }
            Text(value)
                .prismText(isIdentifier ? .identifier : .detail)
                .fontWeight(.medium)
                .monospacedDigit()
                .foregroundStyle(tone?.color ?? Prism.ink)
                .multilineTextAlignment(typeSize.isAccessibilitySize ? .leading : .trailing)
                .lineLimit(isIdentifier ? 1 : 3)
                .truncationMode(.middle)
                .minimumScaleFactor(0.8)
                .layoutPriority(1)
        }
        .padding(.vertical, 10)
        .frame(maxWidth: .infinity, minHeight: 50, alignment: .leading)
        .accessibilityElement(children: .combine)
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
    /// Searched text: marked in the name where it matches.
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
        case .regular: return Prism.Metrics.icon
        case .dense: return 36
        case .lead: return 72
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
                .frame(maxWidth: .infinity, alignment: .leading)
            } else {
                HStack(spacing: size == .lead ? Space.x4 : 14) {
                    art
                    text
                    Spacer(minLength: 0)
                    trailing
                }
            }
        }
        .padding(.vertical, size == .dense ? 8 : 10)
        .frame(minHeight: size == .dense ? 56 : 66)
        .contentShape(Rectangle())
    }

    private var art: some View { icon.saturation(faded ? 0.25 : 1).opacity(faded ? 0.7 : 1) }

    private var text: some View { VStack(alignment: .leading, spacing: 3) { title; subtitle } }

    private var title: some View {
        Text(markedName)
            .prismText(size == .lead ? .heading : .row)
            .foregroundStyle(Prism.ink)
            .lineLimit(typeSize.isAccessibilitySize || size == .lead ? 2 : 1)
            .minimumScaleFactor(size == .lead ? 0.8 : 1)
    }

    private var markedName: AttributedString {
        var text = AttributedString(name)
        if !highlight.isEmpty, let range = text.range(of: highlight, options: [.caseInsensitive, .diacriticInsensitive]) {
            text[range].backgroundColor = accent.fill.opacity(0.2)
        }
        return text
    }

    @ViewBuilder
    private var subtitle: some View {
        Group {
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
        .transition(.handover)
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

/// One fact in a `PrismFacts` strip.
struct PrismFact: Identifiable {
    let label: String
    let value: String
    var tone: PrismTone? = nil
    var id: String { label }
}

/// Up to three facts side by side, let into the surface. Under each other at accessibility sizes.
struct PrismFacts: View {
    let facts: [PrismFact]
    /// Part of a tile: no recess of its own.
    var isPlain = false
    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        let layout = typeSize.isAccessibilitySize ? AnyLayout(VStackLayout(alignment: .leading, spacing: 0)) : AnyLayout(HStackLayout(spacing: 0))
        let strip = layout {
            ForEach(facts) { fact in
                VStack(alignment: .leading, spacing: Space.x1) {
                    Text(fact.label).prismText(.caption).foregroundStyle(Prism.ink2)
                    Text(fact.value)
                        .prismText(isPlain ? .keySmall : .row)
                        .monospacedDigit()
                        .foregroundStyle(fact.tone?.color ?? Prism.ink)
                        .lineLimit(typeSize.isAccessibilitySize ? 3 : 1)
                        .minimumScaleFactor(0.7)
                }
                .padding(.horizontal, 14)
                .padding(.vertical, Space.x3)
                .frame(maxWidth: .infinity, alignment: .leading)
                .overlay(alignment: .leading) {
                    if fact.id != facts.first?.id, !typeSize.isAccessibilitySize { Rectangle().fill(Prism.line).frame(width: 0.5) }
                }
                .accessibilityElement(children: .combine)
            }
        }
        if isPlain { strip } else { strip.prismRecess() }
    }
}

/// A number in lines, what it counts at its foot, and what it is part of at the far end. With a detail
/// the words stand beside it instead, two lines of them, and the number is a name (a build), not a count.
struct PrismReadout: View {
    let figure: String
    var unit: String?
    let title: String
    var note: String?
    var detail: String?
    var tone: PrismTone = .neutral
    var height: CGFloat = 46
    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        let color = tone == .signal ? Prism.signal : Prism.ink
        let layout = typeSize.isAccessibilitySize ? AnyLayout(VStackLayout(alignment: .leading, spacing: Space.x3))
                                                  : AnyLayout(HStackLayout(alignment: detail == nil ? .bottom : .center, spacing: detail == nil ? Space.x2 : 14))
        layout {
            LineFigure(figure, unit: unit, height: height, color: color, isFixed: detail != nil).layoutPriority(1)
            if let detail {
                VStack(alignment: .leading, spacing: Space.hair) {
                    Text(title).prismText(.row).foregroundStyle(color)
                    Text(detail).prismText(.detail).monospacedDigit().foregroundStyle(Prism.ink2)
                }
                .fixedSize(horizontal: false, vertical: true)
            } else {
                Text(title).prismText(.detail).fontWeight(.medium).foregroundStyle(Prism.ink2).onFoot()
                if let note {
                    Spacer(minLength: Space.x2)
                    Text(note).prismText(.detail).monospacedDigit().foregroundStyle(Prism.ink2).onFoot()
                }
            }
        }
        .accessibilityElement(children: .combine)
    }
}

extension View {
    /// Beside a figure in lines: the words stand on the line the figure stands on.
    func onFoot() -> some View { alignmentGuide(.bottom) { $0[.lastTextBaseline] } }
}

// MARK: - Statements

/// A statement and the sentence that explains it. Empty, missing and failed content all use this.
struct PrismStatement<Actions: View>: View {
    let title: String
    var message: String?
    /// A page that has nothing else on it.
    var large: Bool
    /// Today's line over it: where the page's dates and apps will stand.
    var marked: Bool
    private let actions: Actions

    init(_ title: String, message: String? = nil, large: Bool = false, marked: Bool = false, @ViewBuilder actions: () -> Actions) {
        self.title = title
        self.message = message
        self.large = large
        self.marked = marked
        self.actions = actions()
    }

    var body: some View {
        VStack(spacing: 0) {
            if marked { TodayMark().padding(.bottom, Space.x5) }
            Text(title)
                .prismText(.heading)
                .foregroundStyle(Prism.ink)
                .accessibilityAddTraits(.isHeader)
            if let message {
                Text(message)
                    .prismText(.detail)
                    .foregroundStyle(Prism.ink2)
                    .frame(maxWidth: message.count > 90 ? 310 : 264)
                    .padding(.top, 10)
            }
            actions.padding(.top, Space.x5)
        }
        .multilineTextAlignment(.center)
        .fixedSize(horizontal: false, vertical: true)
        .frame(maxWidth: .infinity)
        .padding(.horizontal, Space.x5)
        .padding(.vertical, large ? 64 : Space.x6)
    }
}

extension PrismStatement where Actions == EmptyView {
    init(_ title: String, message: String? = nil, large: Bool = false) {
        self.init(title, message: message, large: large) { EmptyView() }
    }
}

/// An empty line with today on it.
private struct TodayMark: View {
    @Environment(\.prismAccent) private var accent

    var body: some View {
        ZStack(alignment: .leading) {
            Rectangle().fill(Prism.unlit).frame(height: 1.25)
            Rectangle().fill(accent.fill).frame(width: 1.5, height: 36)
                .overlay(alignment: .top) {
                    Text("Today").font(.system(size: 11, weight: .semibold)).foregroundStyle(accent.text).fixedSize().offset(y: -16)
                }
                .padding(.leading, 60)
        }
        .frame(width: 300, height: 36)
        .padding(.top, 16)
        .accessibilityHidden(true)
    }
}

/// A sentence under something that needs fixing.
struct PrismNote: View {
    let text: String
    var tone: PrismTone = .signal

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

/// Something to know, with at most one thing to do about it: a tile of its own.
struct PrismNotice<Actions: View>: View {
    let title: String
    var message: String?
    var tone: PrismTone = .signal
    private let actions: Actions

    init(_ title: String, message: String? = nil, tone: PrismTone = .signal, @ViewBuilder actions: () -> Actions) {
        self.title = title
        self.message = message
        self.tone = tone
        self.actions = actions()
    }

    var body: some View {
        VStack(alignment: .leading, spacing: Space.x1) {
            HStack(alignment: .firstTextBaseline, spacing: 10) {
                if tone != .neutral { PrismDot(color: tone.color).alignmentGuide(.firstTextBaseline) { $0[.bottom] + 2 } }
                Text(title).prismText(.row).foregroundStyle(Prism.ink)
            }
            if let message { Text(message).prismText(.detail).foregroundStyle(Prism.ink2) }
            actions.padding(.top, Space.x3)
        }
        .fixedSize(horizontal: false, vertical: true)
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(Prism.Metrics.inset)
        .prismTile()
    }
}

extension PrismNotice where Actions == EmptyView {
    init(_ title: String, message: String? = nil, tone: PrismTone = .signal) { self.init(title, message: message, tone: tone) { EmptyView() } }
}

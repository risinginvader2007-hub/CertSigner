import SwiftUI

// Shared behaviour: the screen frame, fields, the delete sequence, sticky keys.

// MARK: - Screen

/// The frame of every scrolling screen.
///
/// The title is content: it sits level with the system's glass buttons, wraps at large text sizes
/// and scrolls away. The navigation bar then shows it small.
struct PrismScreen<Content: View>: View {
    enum TitleStyle {
        /// Root screens: the title is the page's own heading.
        case large
        /// Pushed pages: centred in the bar from the start.
        case inline
        /// The page names itself in its content; the bar says it once that has gone.
        case named
        /// The system places the title, because it also places a search field around it.
        case system
    }

    let title: String
    var style: TitleStyle
    /// What the bar says while something opened in place has the screen. The page's own heading is away.
    var standIn: String?
    private let position: Binding<ScrollPosition>?
    /// The heading has given way to the stand-in, and the bar says it once that is done.
    @State private var headingIsAway = false
    @State private var inBar: String?
    private let content: Content

    init(_ title: String, style: TitleStyle = .large, standIn: String? = nil,
         position: Binding<ScrollPosition>? = nil, @ViewBuilder content: () -> Content) {
        self.standIn = standIn
        self.position = position
        self.title = title
        self.style = style
        self.content = content()
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                if style == .large {
                    PrismScreenTitle(title: title)
                        .opacity(headingIsAway ? 0 : 1)
                        .accessibilityHidden(standIn != nil)
                        .padding(.bottom, Space.x4)
                }
                content
            }
            .padding(.horizontal, Prism.Metrics.margin)
            .frame(maxWidth: 640)
            .frame(maxWidth: .infinity)
        }
        .modifier(Positioned(position: position))
        .onChange(of: standIn, initial: true) { _, new in swapTitles(new) }
        .modifier(PrismChrome(title: title, standIn: inBar, shown: style == .inline || style == .system ? nil : (style == .large ? 34 : 96),
                              systemTitle: style == .system))
    }
}

private extension PrismScreen {
    /// One has gone before the other comes, so they never lie on each other. In steps rather than with
    /// delays: the bar is the system's and doesn't keep to this page's timing.
    func swapTitles(_ new: String?) {
        guard let new else {
            inBar = nil
            withAnimation(.easeOut(duration: 0.16).delay(0.1)) { headingIsAway = false }
            return
        }
        withAnimation(.easeOut(duration: 0.12)) {
            headingIsAway = true
        } completion: {
            if headingIsAway { inBar = new }
        }
    }
}

private struct Positioned: ViewModifier {
    let position: Binding<ScrollPosition>?

    func body(content: Content) -> some View {
        if let position { content.scrollPosition(position) } else { content }
    }
}

/// Bar, ground and edges shared by scrolling screens and lists.
struct PrismChrome: ViewModifier {
    let title: String
    var standIn: String?
    /// The bar shows the title after scrolling this far. `nil`: always.
    var shown: CGFloat?
    var systemTitle = false
    /// A list cuts off what stands over its first row, so there the heading is laid on it and goes along.
    var overList = false
    @Environment(\.prismAccent) private var accent
    @State private var scrolled = ListScroll()
    @State private var passed = false
    /// The last stand-in, so it can leave as what it was.
    @State private var lastStandIn = ""
    @State private var page = PrismPageArea()
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    func body(content: Content) -> some View {
        let visible = shown == nil || passed
        return content
            .environment(\.prismPageArea, page)
            // The bars are ink (`prismBars`); what the system tints inside the page has the accent.
            .tint(accent.text)
            .onGeometryChange(for: PrismPageArea.self) { PrismPageArea($0) } action: { page = $0 }
            // Room under the last row, beyond the tab bar the system already accounts for.
            .contentMargins(.bottom, Space.x6, for: .scrollContent)
            .scrollEdgeEffectStyle(.soft, for: .top)
            .onScrollGeometryChange(for: Bool.self) { geometry in
                geometry.contentOffset.y + geometry.contentInsets.top > (shown ?? 0)
            } action: { _, new in
                passed = new
            }
            .modifier(ListHeading(title: overList ? title : nil, scrolled: scrolled))
            .overlay(alignment: .top) { if !systemTitle { veil } }
            .background(PrismGround())
            .relit()
            .navigationTitle(standIn ?? title)
            .onChange(of: standIn, initial: true) { _, new in if let new { lastStandIn = new } }
            .toolbarTitleDisplayMode(systemTitle ? .inlineLarge : .inline)
            .toolbar {
                if systemTitle {
                    ToolbarItem(placement: .largeTitle) {
                        Text(title).prismText(.title).foregroundStyle(Prism.ink).accessibilityAddTraits(.isHeader)
                            .frame(maxWidth: .infinity, alignment: .leading)
                    }
                } else {
                    ToolbarItem(placement: .principal) {
                        ZStack {
                            Text(title)
                                .opacity(visible ? 1 : 0)
                                .animation(PrismMotion.animation(.appearance, reduceMotion: reduceMotion), value: visible)
                                .opacity(standIn == nil ? 1 : 0)
                                .accessibilityHidden(!visible || standIn != nil)
                            Text(standIn ?? lastStandIn)
                                .opacity(standIn == nil ? 0 : 1)
                                .animation(standIn == nil ? nil : .easeOut(duration: 0.14), value: standIn)
                                .accessibilityHidden(standIn == nil)
                        }
                        .font(.headline)
                        .foregroundStyle(Prism.ink)
                        .lineLimit(1)
                    }
                }
            }
    }
}

private extension PrismChrome {
    /// A dark card that goes under the bar would take the title and the buttons with it: the page's own ground lies between them.
    var veil: some View {
        LinearGradient(stops: [.init(color: Prism.ground.opacity(0.92), location: 0), .init(color: Prism.ground.opacity(0.86), location: 0.7),
                               .init(color: Prism.ground.opacity(0), location: 1)], startPoint: .top, endPoint: .bottom)
            .frame(height: page.top + 20)
            .opacity(passed ? 1 : 0)
            .animation(PrismMotion.animation(.appearance, reduceMotion: reduceMotion), value: passed)
            .ignoresSafeArea(edges: .top)
            .allowsHitTesting(false)
            .accessibilityHidden(true)
    }
}

/// How far a list is scrolled. Only its heading reads it, so nothing else is drawn again.
@Observable
private final class ListScroll { var offset: CGFloat = 0 }

private struct ListHeading: ViewModifier {
    let title: String?
    let scrolled: ListScroll
    @Environment(\.dynamicTypeSize) private var typeSize

    func body(content: Content) -> some View {
        if let title, !typeSize.isAccessibilitySize {
            content
                .onScrollGeometryChange(for: CGFloat.self) { min(120, $0.contentOffset.y + $0.contentInsets.top) } action: { _, new in scrolled.offset = new }
                .overlay(alignment: .topLeading) { Moving(title: title, scrolled: scrolled) }
        } else {
            content
        }
    }

    private struct Moving: View {
        let title: String
        let scrolled: ListScroll

        var body: some View {
            PrismScreenTitle(title: title)
                .padding(.horizontal, Prism.Metrics.margin)
                .offset(y: -scrolled.offset)
                .opacity(scrolled.offset < 90 ? 1 : 0)
                .allowsHitTesting(false)
                .accessibilitySortPriority(1)
        }
    }
}

/// The top of a list's first row: the heading where large text gives it a line of its own, and the room under it.
struct PrismListTop: View {
    let title: String
    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            if typeSize.isAccessibilitySize { PrismScreenTitle(title: title) }
            Color.clear.frame(height: Space.x4)
        }
    }
}

/// A root screen's heading, level with the toolbar's buttons.
struct PrismScreenTitle: View {
    let title: String
    /// Room kept free for the toolbar's buttons.
    var trailing: CGFloat = 120
    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        if typeSize.isAccessibilitySize {
            heading.lineLimit(3)
        } else {
            // It stands in the bar and takes no room of its own. Pulled up with negative padding instead,
            // a list on iOS 27 measured its row too tall and set the title lower than on the other tabs.
            Color.clear
                .frame(maxWidth: .infinity)
                .frame(height: 0)
                .overlay(alignment: .topLeading) {
                    heading.lineLimit(1).padding(.trailing, trailing).offset(y: -50)
                }
        }
    }

    private var heading: some View {
        Text(title)
            .prismText(.title)
            .foregroundStyle(Prism.ink)
            .minimumScaleFactor(0.7)
            .handsOver(title)
            .frame(minHeight: Prism.Metrics.minTarget, alignment: .leading)
            .fixedSize(horizontal: false, vertical: true)
            .accessibilityAddTraits(.isHeader)
            .onGround()
    }
}

extension View {
    /// On every NavigationStack: the buttons in its bars are ink. Pages and sheets have the accent again.
    func prismBars() -> some View { tint(Prism.ink) }
}

// MARK: - Fields

/// Something to fill in stands on a tile; a search lies in a recess, the way the system's own does.
private struct FieldGround: ViewModifier {
    let isSearch: Bool

    func body(content: Content) -> some View {
        if isSearch { content.prismRecess(radius: Prism.Radius.field) } else { content.prismTile(radius: Prism.Radius.field) }
    }
}

private struct PrismField: ViewModifier {
    let focused: Bool
    let invalid: Bool
    let isSearch: Bool
    @Environment(\.prismAccent) private var accent
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    func body(content: Content) -> some View {
        let shape = RoundedRectangle(cornerRadius: Prism.Radius.field, style: .continuous)
        content
            .prismText(.body)
            .foregroundStyle(Prism.ink)
            .tint(accent.fill)
            .padding(.horizontal, Space.x4)
            .frame(minHeight: isSearch ? 48 : 54)
            .modifier(FieldGround(isSearch: isSearch))
            .overlay(shape.strokeBorder(invalid ? Prism.signal : Prism.ink, lineWidth: 1.5).opacity(invalid || focused ? 1 : 0))
            .animation(PrismMotion.animation(.press, reduceMotion: reduceMotion), value: focused)
            .animation(PrismMotion.animation(.press, reduceMotion: reduceMotion), value: invalid)
    }
}

extension Text {
    /// What a field says while it is empty: readable, the system's own is too faint on these grounds.
    static func prismPrompt(_ words: String) -> Text { Text(words).foregroundStyle(Prism.ink3) }
}

extension View {
    /// Where something is typed. Wrap the field and whatever sits beside it.
    func prismField(focused: Bool, invalid: Bool = false, isSearch: Bool = false) -> some View {
        modifier(PrismField(focused: focused, invalid: invalid, isSearch: isSearch))
    }
}

/// A field with its name over it and, when there is one, a sentence about what was typed under it.
struct PrismFieldBlock<Field: View>: View {
    let label: String
    var message: String?
    var isError = false
    @ViewBuilder var field: Field

    init(_ label: String, message: String? = nil, isError: Bool = false, @ViewBuilder field: () -> Field) {
        self.label = label
        self.message = message
        self.isError = isError
        self.field = field()
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Text(label).prismText(.detail).fontWeight(.medium).foregroundStyle(Prism.ink2).onGround().padding(.bottom, Space.x2)
                .accessibilityHidden(true)
            field
            if let message {
                Group {
                    if isError { PrismNote(text: message) } else { Text(message).prismText(.detail).foregroundStyle(Prism.ink2).fixedSize(horizontal: false, vertical: true) }
                }
                .onGround()
                .padding(.top, 10)
                .transition(.opacity)
            }
        }
    }
}

/// A plain field for IDs, versions and addresses.
struct PrismTextField: View {
    let placeholder: String
    @Binding var text: String
    var keyboard: UIKeyboardType = .default
    @FocusState private var focused: Bool

    var body: some View {
        TextField(placeholder, text: $text, prompt: .prismPrompt(placeholder))
            .textInputAutocapitalization(.never)
            .autocorrectionDisabled()
            .keyboardType(keyboard)
            .focused($focused)
            .prismField(focused: focused)
    }
}

// MARK: - Delete motion (shared by every delete in the app)

/// Where a row is in the delete sequence. `nil` = resting.
enum DeletePhase: Equatable {
    /// Quick confirmation: scaled down to 0.96.
    case pressed
    /// Sliding out toward the swipe direction while fading (opacity only, no blur).
    case leaving
}

enum DeleteMotion {
    static let press = Animation.spring(response: 0.18, dampingFraction: 0.8)
    static let leave = Animation.easeIn(duration: 0.22)
    /// The removed row's height collapses and the rows below move up.
    static let collapse = Animation.spring(response: 0.4, dampingFraction: 0.85)
    static let pressNanoseconds: UInt64 = 110_000_000
    static let leaveNanoseconds: UInt64 = 220_000_000
    /// How long a pushed detail screen takes to pop before its row is removed in the list.
    static let popNanoseconds: UInt64 = 420_000_000
    /// How far the row slides while fading.
    static let slideDistance: CGFloat = 140

    /// Press → slide/fade → remove (with the collapse spring) ≈ 0.45 s in total, then reset.
    /// `setPhase` drives `.deleteExit(_:)`; `remove` must take the item out of the data source.
    /// Reduce Motion: fades only.
    @MainActor
    static func run(reduceMotion: Bool, setPhase: @escaping (DeletePhase?) -> Void, remove: @escaping () -> Void) {
        Haptics.impact(.light)
        if !reduceMotion {
            withAnimation(press) { setPhase(.pressed) }
        }
        Task { @MainActor in
            if !reduceMotion { try? await Task.sleep(nanoseconds: pressNanoseconds) }
            withAnimation(reduceMotion ? .easeOut(duration: 0.2) : leave) { setPhase(.leaving) }
            try? await Task.sleep(nanoseconds: leaveNanoseconds)
            withAnimation(reduceMotion ? .easeOut(duration: 0.2) : collapse) { remove() }
            // Keep the removed row invisible until its collapse has finished (a List keeps drawing
            // the old cell during its delete animation), then forget the phase.
            try? await Task.sleep(nanoseconds: 650_000_000)
            var reset = Transaction()
            reset.disablesAnimations = true
            withTransaction(reset) { setPhase(nil) }
        }
    }
}

extension View {
    /// The shared delete look: keeps its rounded corners the whole way, scales to 0.96, then slides
    /// toward `edge` while fading. Apply the same phase to a List row's content AND its row background.
    func deleteExit(_ phase: DeletePhase?, edge: HorizontalEdge = .leading,
                    cornerRadius: CGFloat = 16, clip: Bool = true) -> some View {
        modifier(DeleteExit(phase: phase, edge: edge, cornerRadius: cornerRadius, clip: clip))
    }
}

private struct DeleteExit: ViewModifier {
    let phase: DeletePhase?
    let edge: HorizontalEdge
    let cornerRadius: CGFloat
    let clip: Bool
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    func body(content: Content) -> some View {
        let moving = phase != nil && !reduceMotion
        let direction: CGFloat = edge == .leading ? -1 : 1
        content
            .clipShape(DeleteClipShape(active: clip && phase != nil, cornerRadius: cornerRadius))
            .scaleEffect(moving ? 0.96 : 1)
            .offset(x: moving && phase == .leaving ? direction * DeleteMotion.slideDistance : 0)
            .opacity(phase == .leaving ? 0 : 1)
            .allowsHitTesting(phase == nil)
    }
}

extension View {
    /// Empty states appear after a deleted last item is gone: fade in and scale 0.96 → 1 after 0.15 s,
    /// so the two never overlap. Fade only with Reduce Motion.
    func emptyStateEntrance() -> some View {
        modifier(EmptyStateEntrance())
    }
}

private struct EmptyStateEntrance: ViewModifier {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var shown = false

    func body(content: Content) -> some View {
        content
            .opacity(shown ? 1 : 0)
            .scaleEffect(shown || reduceMotion ? 1 : 0.96)
            .onAppear {
                withAnimation(.easeOut(duration: 0.3).delay(0.15)) { shown = true }
            }
    }
}

/// Rounded clip while a delete plays; effectively no clip at rest (shadows stay intact).
private struct DeleteClipShape: Shape {
    let active: Bool
    let cornerRadius: CGFloat

    func path(in rect: CGRect) -> Path {
        active
            ? RoundedRectangle(cornerRadius: cornerRadius, style: .continuous).path(in: rect)
            : Rectangle().path(in: rect.insetBy(dx: -2000, dy: -2000))
    }
}

/// Lets a detail screen pop back first and then have its row removed, with the row animation,
/// by whichever list shows that item. Falls back to a plain removal if no list claims it.
@MainActor
final class RowDeleteRequests: ObservableObject {
    static let shared = RowDeleteRequests()
    @Published private(set) var requested: Set<UUID> = []

    func request(_ id: UUID, fallback: @escaping () -> Void) {
        requested.insert(id)
        Task { @MainActor in
            try? await Task.sleep(nanoseconds: DeleteMotion.popNanoseconds + 600_000_000)
            if self.requested.remove(id) != nil { fallback() }
        }
    }

    /// The list showing the item takes the request (returns false if someone else already did).
    func claim(_ id: UUID) -> Bool {
        requested.remove(id) != nil
    }
}

// MARK: - Sticky keys

extension EnvironmentValues {
    /// What an outlined key stands on when the page scrolls under it, so no text shows through.
    @Entry var prismKeyBacking: Color?
}

extension View {
    /// Keys pinned under a scrolling sheet. The system keeps content clear of them.
    func prismBottomBar<Keys: View>(on surface: Color = Prism.sheet, @ViewBuilder keys: () -> Keys) -> some View {
        // On the page's own surface, which fades in over what scrolls under it. The system's edge effect
        // is brighter than a sheet and would draw a band there.
        safeAreaInset(edge: .bottom, spacing: 0) {
            VStack(spacing: Space.x3) { keys() }
                .environment(\.prismKeyBacking, surface)
                .padding(.horizontal, Prism.Metrics.margin)
                .padding(.top, Space.x5)
                .padding(.bottom, Space.x3)
                .frame(maxWidth: .infinity)
                .background {
                    VStack(spacing: 0) {
                        LinearGradient(colors: [surface.opacity(0), surface], startPoint: .top, endPoint: .bottom).frame(height: Space.x6)
                        surface
                    }
                    .ignoresSafeArea()
                    .allowsHitTesting(false)
                }
        }
    }

    /// A sheet's own surface.
    func prismSheetSurface() -> some View { presentationBackground(Prism.sheet) }
}

// MARK: - Rows of a list

extension View {
    /// A row of an inset grouped list, in its tile.
    func prismTileRow() -> some View {
        listRowBackground(Prism.tile)
            .listRowSeparatorTint(Prism.line)
            .listRowInsets(EdgeInsets(top: 0, leading: Prism.Metrics.inset, bottom: 0, trailing: Prism.Metrics.inset))
            .alignmentGuide(.listRowSeparatorLeading) { _ in 0 }
    }

    /// A row that stands on the page itself.
    func prismClearRow() -> some View {
        listRowBackground(Color.clear).listRowSeparator(.hidden).listRowInsets(EdgeInsets())
    }

    /// What stands at the top of a list, as wide as the list: a narrower row would cut its shadow off.
    func prismListLead() -> some View {
        listSectionMargins(.horizontal, 0).listSectionSpacing(Space.x3)
    }

    /// A list whose groups are tiles at the page's margin. Rows that are swiped need a list.
    func prismList() -> some View {
        listStyle(.insetGrouped)
            .listSectionMargins(.horizontal, Prism.Metrics.margin)
            .listSectionSpacing(26)
            .contentMargins(.top, 0, for: .scrollContent)
            .environment(\.defaultMinListRowHeight, 0)
            .environment(\.defaultMinListHeaderHeight, 0)
            .scrollContentBackground(.hidden)
    }
}

import SwiftUI

/// The header, the chart and the filter, in one tile. The chart stays where it is under the finger: its
/// header keeps its height, whatever is said in it.
struct LibraryTimelineTile: View {
    let timeline: LibraryTimeline
    let icons: [UUID: UIImage]
    @Binding var filter: StatusFilter
    let counts: [StatusFilter: Int]
    /// Opens the list of dates, at one of them.
    let onDates: (LibraryTimeline.Group.ID?) -> Void

    @State private var selection: LibraryTimeline.Selection?
    /// VoiceOver's place among the dates.
    @State private var step: Int?
    @State private var width: CGFloat = 0
    @ScaledMetric(relativeTo: .title2) private var headHeight: CGFloat = 106
    @Environment(\.dynamicTypeSize) private var typeSize

    private var gutter: CGFloat { TimelineChart.gutter(timeline) }
    private var inner: CGFloat { max(1, width - TimelineChart.trailing - gutter) }

    var body: some View {
        let stops = timeline.stops(width: inner, filter: filter)
        VStack(alignment: .leading, spacing: 0) {
            if !timeline.isEmpty {
                header
                chart(stops).padding(.top, Space.x2)
                if stops.contains(where: { $0.groups.count > 1 }) { showAll }
            }
            SlidingSegmentedControl(selection: $filter, options: StatusFilter.allCases.map { .init(value: $0, title: $0.title, count: counts[$0] ?? 0) },
                                    accessibilityTitle: "Show")
                .padding(.horizontal, -6)
                .padding(.top, timeline.isEmpty ? 0 : 14)
        }
        .padding(.horizontal, 18)
        .padding(.top, timeline.isEmpty ? Space.x3 : 18)
        .padding(.bottom, Space.x3)
        .prismTile()
        .onChange(of: filter) { (selection, step) = (nil, nil) }
    }

    private var header: some View {
        let words = timeline.words(selection, filter: filter), large = typeSize.isAccessibilitySize
        return HStack(alignment: .top, spacing: Space.x3) {
            VStack(alignment: .leading, spacing: 5) {
                Text(words.key).prismText(.caption).foregroundStyle(Prism.ink2).lineLimit(1)
                Text(words.name).prismText(.heading).foregroundStyle(Prism.ink).lineLimit(2).minimumScaleFactor(0.75)
                Text(words.date).prismText(.detail).foregroundStyle(words.isSoon ? Prism.signal : Prism.ink2).lineLimit(1).minimumScaleFactor(0.8)
            }
            .monospacedDigit()
            Spacer(minLength: 0)
            if let figure = words.figure {
                HStack(alignment: .bottom, spacing: 7) {
                    LineFigure(figure, height: large ? 40 : 58, alignment: .trailing)
                    Text(figure == 1 ? "day" : "days").prismText(.caption).foregroundStyle(Prism.ink2)
                }
                .padding(.top, 9)
                .fixedSize()
            }
        }
        .frame(minHeight: headHeight, maxHeight: large ? nil : headHeight, alignment: .top)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(words.spoken)
    }

    private func chart(_ stops: [LibraryTimeline.Stop]) -> some View {
        TimelineChart(timeline: timeline, icons: icons, filter: filter, selection: selection, width: width)
            .frame(maxWidth: .infinity)
            .frame(height: TimelineChart.height(timeline))
            .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { width = $0 }
            .contentShape(Rectangle())
            .gesture(ScrubPan { x in scrub(x.map { $0 - gutter }, stops) })
            .onTapGesture(coordinateSpace: .local) { point in
                // A place with several dates can't be told apart by a finger: the list of them can.
                if let stop = LibraryTimeline.pick(stops, at: point.x - gutter), stop.groups.count > 1 { onDates(stop.groups[0].id) }
            }
            .accessibilityElement(children: .ignore)
            .accessibilityLabel("Stop dates")
            .accessibilityValue(step == nil ? timeline.summary(filter) : timeline.words(selection, filter: filter).spoken)
            .accessibilityHint("Swipe up or down to step through the dates")
            .accessibilityAdjustableAction { direction in
                let groups = timeline.shown(filter)
                guard !groups.isEmpty else { return }
                let next = direction == .increment ? (step ?? -1) + 1 : (step ?? groups.count) - 1
                let index = min(groups.count - 1, max(0, next)), x = timeline.x(groups[index].day, width: inner)
                step = index
                selection = .stop(.init(x0: x, x1: x, groups: [groups[index]]))
            }
            .accessibilityIdentifier("library-timeline")
    }

    private var showAll: some View {
        Button { onDates(nil) } label: {
            HStack(spacing: 6) {
                Text("\(timeline.shown(filter).count) stop dates").prismText(.detail).monospacedDigit().foregroundStyle(Prism.ink2)
                Spacer(minLength: Space.x3)
                Text("Show all").prismText(.detail).fontWeight(.semibold).foregroundStyle(Prism.ink)
                PrismChevron()
            }
            .frame(minHeight: Prism.Metrics.minTarget)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .padding(.top, Space.x1)
    }

    /// Chosen from where the finger is every time, never from a place it was drawn to before.
    private func scrub(_ x: CGFloat?, _ stops: [LibraryTimeline.Stop]) {
        step = nil
        guard let x else {
            selection = nil
            return
        }
        let next: LibraryTimeline.Selection
        if let stop = LibraryTimeline.pick(stops, at: x) { next = .stop(stop) } else { next = .day(Int(timeline.scale.day(at: Double(x / inner)).rounded())) }
        guard next != selection else { return }
        // Once for each stop that is reached, not while it is held.
        if case .stop = next { Haptics.selection() }
        selection = next
    }
}

/// The chart: a lane for each stop date, today's light, the next 30 days let into the tile.
private struct TimelineChart: View {
    let timeline: LibraryTimeline
    let icons: [UUID: UIImage]
    let filter: StatusFilter
    let selection: LibraryTimeline.Selection?
    let width: CGFloat
    @Environment(\.prismAccent) private var accent
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    static let top: CGFloat = 30, lane: CGFloat = 30, foot: CGFloat = 24, trailing: CGFloat = 4

    static func height(_ timeline: LibraryTimeline) -> CGFloat { top + CGFloat(timeline.lanes.count) * lane + foot }

    /// Room for the apps' icons, and for how many more there are.
    static func gutter(_ timeline: LibraryTimeline) -> CGFloat { timeline.lanes.contains { $0.kind != .more && $0.apps.count > 2 } ? 64 : 46 }

    private var gutter: CGFloat { Self.gutter(timeline) }
    private var inner: CGFloat { max(1, width - Self.trailing - gutter) }
    private var rows: CGFloat { CGFloat(timeline.lanes.count) * Self.lane }
    private func x(_ day: Int) -> CGFloat { gutter + timeline.x(day, width: inner) }

    var body: some View {
        ZStack(alignment: .topLeading) {
            if width > 80 {
                near
                ForEach(Array(timeline.lanes.enumerated()), id: \.element.id) { index, lane in
                    TimelineLane(lane: lane, timeline: timeline, icons: icons, filter: filter, gutter: gutter, inner: inner, width: width,
                                 accent: accent.fill, picked: picked(lane))
                        .equatable()
                        .opacity(strength(lane))
                        .offset(y: Self.top + CGFloat(index) * Self.lane)
                }
                today
                TimelineAxis(timeline: timeline, gutter: gutter, inner: inner, width: width).equatable().offset(y: Self.top + rows)
                pointer
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .animation(.easeOut(duration: reduceMotion ? 0 : 0.2), value: filter)
    }

    private var near: some View {
        let from = x(0), to = x(30)
        return ZStack(alignment: .topLeading) {
            Color.clear
                .frame(width: to - from, height: rows + 8)
                .prismRecess(radius: 10)
                .offset(x: from, y: Self.top - 10)
            Text(to - from < 115 ? "30 days" : "Next 30 days")
                .font(.system(size: 12, weight: .medium))
                .foregroundStyle(Prism.ink2)
                .frame(width: 106, height: 16, alignment: .trailing)
                .offset(x: to - 110, y: Self.top - 29)
        }
    }

    private var today: some View {
        ZStack(alignment: .topLeading) {
            Rectangle().fill(accent.fill).frame(width: 1.5, height: rows + 10).offset(x: x(0) - 0.75, y: Self.top - 12)
            Text("Today")
                .font(.system(size: 11.5, weight: .semibold))
                .foregroundStyle(accent.onFill)
                .padding(.horizontal, Space.x2)
                .frame(height: 20)
                .background(accent.fill, in: Capsule())
                .fixedSize()
                .frame(width: 1)
                .offset(x: x(0) - 0.5, y: Self.top - 30)
        }
    }

    private func picked(_ lane: LibraryTimeline.Lane) -> [LibraryTimeline.Group.ID] {
        guard case .stop(let stop) = selection else { return [] }
        return lane.groups.map(\.id).filter { id in stop.groups.contains { $0.id == id } }
    }

    /// Lanes away from the selection, or not in the filter, step back.
    private func strength(_ lane: LibraryTimeline.Lane) -> Double {
        if selection != nil { return picked(lane).isEmpty ? 0.32 : 1 }
        return filter == .all || lane.apps.contains { filter.matches($0.status(now: timeline.now)) } ? 1 : 0.24
    }

    @ViewBuilder
    private var pointer: some View {
        switch selection {
        case nil: EmptyView()
        case .day(let day): line(at: x(day))
        case .stop(let stop):
            if stop.groups.count > 1 {
                RoundedRectangle(cornerRadius: 3).fill(Prism.ink.opacity(0.18))
                    .frame(width: stop.x1 - stop.x0 + 6, height: rows + 10)
                    .offset(x: gutter + stop.x0 - 3, y: Self.top - 12)
            }
            line(at: gutter + stop.x)
        }
    }

    private func line(at x: CGFloat) -> some View {
        ZStack(alignment: .top) {
            Rectangle().frame(width: 1, height: rows + 10)
            Circle().frame(width: 8, height: 8).offset(y: rows + 10)
        }
        .frame(width: 8)
        .foregroundStyle(Prism.ink)
        .offset(x: x - 4, y: Self.top - 12)
    }
}

/// Weeks inside the magnified 30 days, months after it. A label that would touch the last is left out.
private struct TimelineAxis: View, Equatable {
    let timeline: LibraryTimeline
    let gutter: CGFloat
    let inner: CGFloat
    let width: CGFloat

    static func == (a: Self, b: Self) -> Bool { a.width == b.width && a.gutter == b.gutter && a.timeline == b.timeline }

    var body: some View {
        Canvas { context, _ in
            func x(_ day: Int) -> CGFloat { gutter + timeline.x(day, width: inner) }
            for day in stride(from: 7, to: 30, by: 7) { context.fill(Path(CGRect(x: x(day) - 0.5, y: 0, width: 1, height: 3)), with: .color(Prism.ink3)) }
            var last = -CGFloat.infinity
            for month in timeline.months {
                let at = x(month.day)
                context.fill(Path(CGRect(x: at - 0.5, y: 0, width: 1, height: 4)), with: .color(Prism.ink3))
                guard at - last > 30, at > gutter + 8, at < width - 12 else { continue }
                context.draw(Text(month.title).font(.system(size: 11, weight: .semibold)).foregroundStyle(Prism.ink3), at: CGPoint(x: at, y: 12))
                last = at
            }
        }
        .frame(width: width, height: TimelineChart.foot)
    }
}

/// One lane. Drawn again only when what is in it changes, not while a finger moves.
private struct TimelineLane: View, Equatable {
    let lane: LibraryTimeline.Lane
    let timeline: LibraryTimeline
    let icons: [UUID: UIImage]
    let filter: StatusFilter
    let gutter: CGFloat
    let inner: CGFloat
    let width: CGFloat
    let accent: Color
    let picked: [LibraryTimeline.Group.ID]

    static func == (a: Self, b: Self) -> Bool {
        a.lane == b.lane && a.filter == b.filter && a.width == b.width && a.gutter == b.gutter && a.accent == b.accent && a.picked == b.picked
            && a.timeline.scale == b.timeline.scale && a.lane.apps.prefix(2).allSatisfy { a.icons[$0.id] === b.icons[$0.id] }
    }

    private static let middle: CGFloat = 11, over: CGFloat = 12
    private static let label = Font.system(size: 12, weight: .medium), count = Font.system(size: 11, weight: .semibold)

    private func x(_ day: Int) -> CGFloat { gutter + timeline.x(day, width: inner) }

    var body: some View {
        ZStack(alignment: .topLeading) {
            marker.frame(height: 22)
            // Taller than the lane: a date can stand over a line that leaves it no room beside it.
            Canvas { context, _ in
                var context = context
                context.translateBy(x: 0, y: Self.over)
                draw(in: context)
            }
            .frame(width: width, height: TimelineChart.lane + Self.over)
            .offset(y: -Self.over)
        }
        .frame(width: width, height: TimelineChart.lane, alignment: .topLeading)
    }

    @ViewBuilder
    private var marker: some View {
        let apps = lane.apps
        if lane.kind == .more {
            Text("+\(apps.count)").font(Self.count).monospacedDigit().foregroundStyle(Prism.ink2)
                .padding(.horizontal, 5)
                .frame(minWidth: 26, minHeight: 22)
                .prismRecess(radius: 6)
                .fixedSize()
        } else {
            HStack(spacing: 4) {
                HStack(spacing: -9) {
                    ForEach(apps.prefix(2)) { app in
                        AppIconView(image: icons[app.id], name: app.name, size: 22)
                            .saturation(lane.kind == .ended ? 0 : 1)
                            .opacity(lane.kind == .ended ? 0.6 : 1)
                            .background { RoundedRectangle(cornerRadius: 6.5, style: .continuous).fill(Prism.tile).padding(-1.5) }
                    }
                }
                if apps.count > 2 { Text("+\(apps.count - 2)").font(Self.count).monospacedDigit().foregroundStyle(Prism.ink2).fixedSize() }
            }
        }
    }

    private func draw(in context: GraphicsContext) {
        let y = Self.middle, now = x(0), unlit = GraphicsContext.Shading.color(Prism.unlit)
        func bar(_ from: CGFloat, _ to: CGFloat, _ height: CGFloat, _ shading: GraphicsContext.Shading) {
            context.fill(Path(CGRect(x: from, y: y - height / 2, width: max(0, to - from), height: height)), with: shading)
        }
        func label(_ text: String, _ color: Color, at point: CGPoint, anchor: UnitPoint) {
            context.draw(Text(text).font(Self.label).foregroundStyle(color), at: point, anchor: anchor)
        }
        guard let first = lane.groups.first, let last = lane.groups.last else { return }
        switch lane.kind {
        case .more:
            bar(x(first.day), x(last.day), 1.25, unlit)
            for group in lane.groups {
                var tick = context
                tick.opacity = filter == .all || group.apps.contains { filter.matches($0.status(now: timeline.now)) } ? 1 : 0.22
                let height = min(12, 4 + CGFloat(group.apps.count) * 2), at = x(group.day)
                tick.fill(Path(CGRect(x: at - 0.75, y: y - height / 2, width: 1.5, height: height)), with: .color(picked.contains(group.id) ? accent : Prism.ink))
            }
            label("\(lane.groups.count) more dates", Prism.ink2, at: CGPoint(x: width, y: y - 5), anchor: .bottomTrailing)
        case .ended:
            let end = x(max(last.day, LibraryTimeline.Scale.past)), start = x(first.firstSigned)
            var dashes = Path(), cross = Path()
            dashes.move(to: CGPoint(x: start, y: y))
            dashes.addLine(to: CGPoint(x: end, y: y))
            cross.move(to: CGPoint(x: end - 3.5, y: y - 3.5))
            cross.addLine(to: CGPoint(x: end + 3.5, y: y + 3.5))
            cross.move(to: CGPoint(x: end + 3.5, y: y - 3.5))
            cross.addLine(to: CGPoint(x: end - 3.5, y: y + 3.5))
            context.stroke(dashes, with: .color(Prism.ink3), style: StrokeStyle(lineWidth: 1.25, dash: [3, 3]))
            context.stroke(cross, with: .color(Prism.ink3), lineWidth: 1.6)
            let stopped = timeline.short(last.date)
            label(last.apps.count > 1 ? "\(last.apps.count) stopped by \(stopped)" : "Stopped \(stopped)", Prism.ink3, at: CGPoint(x: now + 8, y: y), anchor: .leading)
        case .day:
            let soon = first.isSoon(now: timeline.now), ink = GraphicsContext.Shading.color(soon ? Prism.signal : Prism.ink)
            let start = x(first.firstSigned), end = x(first.day)
            bar(start, now, 1.25, unlit)
            context.fill(Path(CGRect(x: start, y: y - 3.5, width: 1.25, height: 7)), with: unlit)
            bar(now, max(now + 2, end), 3, ink)
            context.fill(Path(CGRect(x: max(now, end - 2), y: y - 6, width: 2, height: 12)), with: ink)
            let title = timeline.short(first.date), color = soon ? Prism.signal : Prism.ink2
            let size = context.resolve(Text(title).font(Self.label)).measure(in: CGSize(width: 200, height: 30)).width
            if end + 8 + size < width {
                label(title, color, at: CGPoint(x: end + 8, y: y), anchor: .leading)
            } else {
                label(title, color, at: CGPoint(x: end - 8, y: y - 2), anchor: .bottomTrailing)
            }
        }
    }
}

/// A finger drawn sideways over the chart. Up and down stays the page's.
private struct ScrubPan: UIGestureRecognizerRepresentable {
    /// Where the finger is, or `nil` once it has left.
    let onMove: (CGFloat?) -> Void

    func makeCoordinator(converter: CoordinateSpaceConverter) -> Coordinator { Coordinator() }

    func makeUIGestureRecognizer(context: Context) -> UIPanGestureRecognizer {
        let pan = UIPanGestureRecognizer()
        pan.maximumNumberOfTouches = 1
        pan.delegate = context.coordinator
        return pan
    }

    func handleUIGestureRecognizerAction(_ pan: UIPanGestureRecognizer, context: Context) {
        switch pan.state {
        case .began, .changed: onMove(context.converter.localLocation.x)
        case .ended, .cancelled, .failed: onMove(nil)
        default: break
        }
    }

    final class Coordinator: NSObject, UIGestureRecognizerDelegate {
        func gestureRecognizerShouldBegin(_ recognizer: UIGestureRecognizer) -> Bool {
            guard let pan = recognizer as? UIPanGestureRecognizer else { return false }
            let velocity = pan.velocity(in: pan.view)
            return abs(velocity.x) > abs(velocity.y)
        }
    }
}

/// Every stop date by month, for what the filter shows. One leads to its apps in Library.
struct StopDatesSheet: View {
    let timeline: LibraryTimeline
    let filter: StatusFilter
    /// Where the list opens.
    var start: LibraryTimeline.Group.ID?
    let onPick: (LibraryTimeline.Group.ID) -> Void
    @Environment(\.dismiss) private var dismiss

    private struct Month: Identifiable {
        let id: String
        var groups: [LibraryTimeline.Group]
    }

    private var months: [Month] {
        timeline.shown(filter).reduce(into: []) { months, group in
            let title = group.isEnded ? "Ended" : group.date.formatted(.dateTime.month(.wide).year())
            if months.last?.id == title { months[months.count - 1].groups.append(group) } else { months.append(Month(id: title, groups: [group])) }
        }
    }

    var body: some View {
        let shown = timeline.shown(filter), count = shown.reduce(0) { $0 + $1.apps.count }
        NavigationStack {
            ScrollViewReader { reader in
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 26) {
                        Text("\(filter == .all ? "" : "\(filter.title) apps only \u{00B7} ")\(shown.count) \(shown.count == 1 ? "date" : "dates"), \(LibraryTimeline.apps(count)). Choose one to see its apps.")
                            .prismText(.detail).foregroundStyle(Prism.ink2).onGround()
                        ForEach(months) { month in
                            PrismGroup(month.id) { ForEach(month.groups) { row($0) } }
                        }
                    }
                    .padding(.horizontal, Prism.Metrics.margin)
                    .padding(.vertical, Space.x2)
                }
                .onAppear { if let start { reader.scrollTo(start, anchor: .center) } }
            }
            .navigationTitle("Stop Dates")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Close", systemImage: "xmark") { dismiss() } } }
        }
        .prismBars()
        .prismSheetSurface()
        .presentationDetents([.medium, .large])
    }

    private func row(_ group: LibraryTimeline.Group) -> some View {
        Button {
            onPick(group.id)
            dismiss()
        } label: {
            PrismRow(group.isEnded ? "No longer opens" : timeline.weekday(group.date), detail: LibraryTimeline.name(group.apps)) {
                Text(group.isEnded ? LibraryTimeline.apps(group.apps.count) : LibraryTimeline.days(group.day))
                    .prismText(.rowDetail)
                    .monospacedDigit()
                    .foregroundStyle(group.isSoon(now: timeline.now) ? Prism.signal : Prism.ink2)
            }
        }
        .buttonStyle(RowPressStyle())
        .id(group.id)
    }
}

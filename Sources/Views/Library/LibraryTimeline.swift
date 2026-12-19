import Foundation

/// When the signed apps stop opening, ready to be drawn and spoken: the same groups, dates and words for
/// the chart, the header over it, the rows under it, the list of dates and VoiceOver.
///
/// The scale is magnified near today and says so. The past six weeks take 14 % of the width, the next 30
/// days 42 %, and everything after that the rest, up to the last date there is.
struct LibraryTimeline: Equatable {
    /// The apps that stop on one day, or all of those that already did.
    struct Group: Identifiable, Equatable {
        enum ID: Hashable { case day(Date), ended }

        let id: ID
        /// Calendar days from today. For what has ended: the last one.
        let day: Int
        /// By the moment they stop.
        let apps: [SignedApp]
        /// The earliest signing, in days from today.
        let firstSigned: Int

        var isEnded: Bool { id == .ended }
        var date: Date { apps.last?.expiresAt ?? .distantPast }
        func isSoon(now: Date) -> Bool { !isEnded && apps.contains { $0.needsAttention(now: now) } }
    }

    struct Lane: Identifiable, Equatable {
        enum Kind: Equatable { case day, more, ended }
        let kind: Kind
        /// One, except where later dates share a lane.
        let groups: [Group]
        var id: Group.ID { groups.first?.id ?? .ended }
        var apps: [SignedApp] { groups.flatMap(\.apps) }
    }

    let now: Date
    let calendar: Calendar
    /// Soonest first; what has ended comes last.
    let groups: [Group]
    let lanes: [Lane]
    let scale: Scale

    /// The next five stop dates have a lane each. Later ones fold into one, which is still read date by date.
    static let laneLimit = 5

    init(_ apps: [SignedApp], now: Date = Date(), calendar: Calendar = .current) {
        self.now = now
        self.calendar = calendar
        let today = calendar.startOfDay(for: now)
        func days(to date: Date) -> Int { calendar.dateComponents([.day], from: today, to: calendar.startOfDay(for: date)).day ?? 0 }
        func signed(_ apps: [SignedApp]) -> Int { min(0, apps.map { days(to: $0.signedAt) }.min() ?? 0) }
        typealias Dated = (app: SignedApp, end: Date)
        let dated: [Dated] = apps.compactMap { app -> Dated? in app.expiresAt.map { (app: app, end: $0) } }
            .sorted { (a: Dated, b: Dated) -> Bool in
                a.end == b.end ? a.app.name.localizedCaseInsensitiveCompare(b.app.name) == .orderedAscending : a.end < b.end
            }
        let byDay: [Date: [Dated]] = Dictionary(grouping: dated.filter { $0.end > now }) { calendar.startOfDay(for: $0.end) }
        let live: [Group] = byDay.keys.sorted().map { day -> Group in
            let apps = (byDay[day] ?? []).map { $0.app }
            return Group(id: .day(day), day: days(to: day), apps: apps, firstSigned: signed(apps))
        }
        let gone: [SignedApp] = dated.filter { $0.end <= now }.map { $0.app }
        let ended = gone.last?.expiresAt.map { [Group(id: .ended, day: days(to: $0), apps: gone, firstSigned: signed(gone))] } ?? []
        groups = live + ended
        var lanes = live.map { Lane(kind: .day, groups: [$0]) }
        if live.count > Self.laneLimit + 1 {
            lanes = Array(lanes.prefix(Self.laneLimit)) + [Lane(kind: .more, groups: Array(live.dropFirst(Self.laneLimit)))]
        }
        self.lanes = lanes + ended.map { Lane(kind: .ended, groups: [$0]) }
        scale = Scale(last: live.last?.day ?? 0, today: today, calendar: calendar)
    }

    static func == (a: LibraryTimeline, b: LibraryTimeline) -> Bool {
        a.groups == b.groups && a.scale == b.scale && a.calendar.isDate(a.now, inSameDayAs: b.now)
    }

    var isEmpty: Bool { groups.isEmpty }

    /// The groups a filter shows, with only the apps it shows.
    func shown(_ filter: StatusFilter) -> [Group] {
        guard filter != .all else { return groups }
        return groups.compactMap { group in
            let apps = group.apps.filter { filter.matches($0.status(now: now)) }
            return apps.isEmpty ? nil : Group(id: group.id, day: group.day, apps: apps, firstSigned: group.firstSigned)
        }
    }

    // MARK: Scale

    struct Scale: Equatable {
        static let past = -42
        /// The end of the month the last app stops in.
        let end: Int
        private var stops: [(day: Double, share: Double)] { [(Double(Self.past), 0), (0, 0.14), (30, 0.56), (Double(end), 1)] }

        init(last: Int, today: Date, calendar: Calendar) {
            let far = calendar.date(byAdding: .day, value: max(60, last), to: today) ?? today
            let close = calendar.dateInterval(of: .month, for: far)?.end ?? far
            end = max(61, (calendar.dateComponents([.day], from: today, to: close).day ?? 61) - 1)
        }

        /// 0 … 1 of the width.
        func share(of day: Double) -> Double {
            let stops = stops, day = min(max(day, stops[0].day), stops[3].day)
            for (a, b) in zip(stops, stops.dropFirst()) where day <= b.day {
                return a.share + (b.share - a.share) * (day - a.day) / (b.day - a.day)
            }
            return 1
        }

        func day(at share: Double) -> Double {
            let stops = stops, share = min(max(share, 0), 1)
            for (a, b) in zip(stops, stops.dropFirst()) where share <= b.share {
                return a.day + (b.day - a.day) * (share - a.share) / (b.share - a.share)
            }
            return stops[3].day
        }
    }

    func x(_ day: Int, width: CGFloat) -> CGFloat { width * scale.share(of: Double(day)) }

    // MARK: Stops under a finger

    /// One place that can be pointed at. Dates closer than a finger can tell apart become one, which says
    /// so and never shows one of them as its date.
    struct Stop: Equatable {
        var x0: CGFloat
        var x1: CGFloat
        var groups: [Group]
        var x: CGFloat { (x0 + x1) / 2 }
    }

    static let closest: CGFloat = 7, widest: CGFloat = 24, reach: CGFloat = 14

    /// Left to right. What ended is one stop of its own and stands before today.
    func stops(width: CGFloat, filter: StatusFilter) -> [Stop] {
        var stops: [Stop] = []
        for group in shown(filter).sorted(by: { ($0.isEnded ? -1 : 0, $0.day) < ($1.isEnded ? -1 : 0, $1.day) }) {
            let x = x(group.day, width: width)
            if let last = stops.last, last.groups[0].isEnded == group.isEnded, x - last.x1 < Self.closest, x - last.x0 <= Self.widest {
                stops[stops.count - 1].x1 = x
                stops[stops.count - 1].groups.append(group)
            } else {
                stops.append(Stop(x0: x, x1: x, groups: [group]))
            }
        }
        return stops
    }

    /// The stop nearest the finger itself, the earlier of two that are as near. `nil` when none is close.
    static func pick(_ stops: [Stop], at x: CGFloat) -> Stop? {
        var best: Stop?, distance = CGFloat.infinity
        for stop in stops {
            let away = max(0, stop.x0 - x, x - stop.x1)
            if away < distance { (best, distance) = (stop, away) }
        }
        return distance <= reach ? best : nil
    }

    // MARK: Words

    enum Selection: Equatable { case stop(Stop), day(Int) }

    /// What the header says about a selection. At rest it speaks of what the filter shows, as the rows do.
    struct Words: Equatable {
        var key: String
        var name: String
        var date = ""
        var figure: Int?
        var isSoon = false

        var spoken: String {
            [key, name, date, figure.map { $0 > 0 ? "in \(LibraryTimeline.days($0))" : "" } ?? ""].filter { !$0.isEmpty }.joined(separator: ", ")
        }
    }

    static func days(_ count: Int) -> String { count <= 0 ? "Today" : count == 1 ? "1 day" : "\(count) days" }
    static func apps(_ count: Int) -> String { count == 1 ? "1 app" : "\(count) apps" }

    /// "Ember", "Ember and Tidepool", "Ember and 4 others"
    static func name(_ apps: [SignedApp]) -> String {
        func short(_ app: SignedApp) -> String { app.name.components(separatedBy: ":")[0] }
        switch apps.count {
        case 0: return ""
        case 1: return apps[0].name
        case 2: return "\(short(apps[0])) and \(short(apps[1]))"
        default: return "\(short(apps[0])) and \(apps.count - 1) others"
        }
    }

    private func isThisYear(_ date: Date) -> Bool { calendar.isDate(date, equalTo: now, toGranularity: .year) }

    /// "Dec 24", with its year when that isn't this one.
    func short(_ date: Date) -> String {
        let style = Date.FormatStyle().month(.abbreviated).day()
        return date.formatted(isThisYear(date) ? style : style.year())
    }

    /// "Thursday, Dec 24"
    func weekday(_ date: Date) -> String {
        let style = Date.FormatStyle().weekday(.wide).month(.abbreviated).day()
        return date.formatted(isThisYear(date) ? style : style.year())
    }

    func words(_ selection: Selection?, filter: StatusFilter) -> Words {
        switch selection {
        case nil: return resting(filter)
        case .day(let day):
            let date = weekday(calendar.date(byAdding: .day, value: day, to: now) ?? now)
            if day < 0 { return Words(key: "Before today", name: "\(Self.days(-day)) ago", date: date) }
            let isHidden = filter != .all && groups.contains { $0.day == day && !$0.isEnded }
            return Words(key: isHidden ? "Not in \(filter.title)" : "No app stops", name: day == 0 ? "Today" : "In \(Self.days(day))", date: date, figure: day)
        case .stop(let stop):
            let apps = stop.groups.flatMap(\.apps)
            guard let first = stop.groups.first, let last = stop.groups.last else { return resting(filter) }
            if first.isEnded { return ended(first) }
            if stop.groups.count > 1 {
                return Words(key: "\(Self.apps(apps.count)) stop on \(stop.groups.count) dates", name: Self.name(apps),
                             date: "\(short(first.date)) \u{2013} \(short(last.date))", isSoon: stop.groups.allSatisfy { $0.isSoon(now: now) })
            }
            return Words(key: apps.count > 1 ? "\(apps.count) apps stop" : "Stops", name: Self.name(apps), date: weekday(first.date),
                         figure: first.day, isSoon: first.isSoon(now: now))
        }
    }

    private func ended(_ group: Group) -> Words {
        Words(key: "Stopped opening", name: Self.name(group.apps),
              date: group.apps.count > 1 ? "\(Self.apps(group.apps.count)), the last on \(short(group.date))" : short(group.date))
    }

    private func resting(_ filter: StatusFilter) -> Words {
        guard let next = shown(filter).first else {
            return filter == .all ? Words(key: "Library", name: "No stop dates") : Words(key: filter.title, name: "No apps")
        }
        if next.isEnded {
            guard filter == .all else { return ended(next) }
            return Words(key: "Nothing stops soon", name: next.apps.count == 1 ? "\(next.apps[0].name) stopped opening" : "All \(Self.apps(next.apps.count)) stopped opening",
                         date: "The last on \(short(next.date))")
        }
        let detail = next.apps.count > 1 ? Self.apps(next.apps.count) : filter == .all ? nil : filter.title
        return Words(key: ["Next to stop", detail].compactMap { $0 }.joined(separator: " \u{00B7} "), name: Self.name(next.apps),
                     date: weekday(next.date), figure: next.day, isSoon: next.isSoon(now: now))
    }

    /// The chart in a sentence for each lane.
    func summary(_ filter: StatusFilter) -> String {
        let shown = shown(filter)
        let lines = lanes.compactMap { lane -> String? in
            let ids = Set(lane.groups.map(\.id)), groups = shown.filter { ids.contains($0.id) }
            guard let first = groups.first, let last = groups.last else { return nil }
            let apps = groups.flatMap(\.apps)
            switch lane.kind {
            case .ended: return "\(Self.name(apps)) stopped opening, the last on \(last.date.longDate)"
            case .more: return "then \(groups.count) more \(groups.count == 1 ? "date" : "dates") from \(first.date.longDate) to \(last.date.longDate), \(Self.apps(apps.count))"
            case .day: return "\(Self.name(apps)) \(apps.count > 1 ? "stop" : "stops") \(first.date.longDate)"
            }
        }
        if lines.isEmpty { return filter.nothing }
        return (filter == .all ? "" : "\(filter.title) apps only. ") + lines.joined(separator: "; ")
    }

    /// Days from today at which a month begins, with what to call it.
    var months: [(day: Int, title: String)] {
        let today = calendar.startOfDay(for: now)
        guard let past = calendar.date(byAdding: .day, value: Scale.past, to: today), let first = calendar.dateInterval(of: .month, for: past)?.start else { return [] }
        var months: [(day: Int, title: String)] = []
        for offset in 0..<600 {
            guard let date = calendar.date(byAdding: .month, value: offset, to: first), let day = calendar.dateComponents([.day], from: today, to: date).day else { break }
            if day > scale.end { break }
            if day < Scale.past { continue }
            months.append((day, calendar.component(.month, from: date) == 1 ? date.formatted(.dateTime.year()) : date.formatted(.dateTime.month(.abbreviated))))
        }
        return months
    }
}

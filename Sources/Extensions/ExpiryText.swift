import Foundation

/// How the app talks about the day an app stops opening. One place, so every screen says it the same way.
extension SignedApp {
    /// Whole days left, 0 on the last day. `nil` without a date.
    func daysLeft(now: Date = Date()) -> Int? {
        guard let expiresAt else { return nil }
        return max(0, Calendar.current.dateComponents([.day], from: now, to: expiresAt).day ?? 0)
    }

    func isExpired(now: Date = Date()) -> Bool { status(now: now) == .expired }

    /// "Sunday", "tomorrow", "today", or "July 15" further away.
    func stopDay(now: Date = Date()) -> String {
        guard let expiresAt else { return "" }
        let calendar = Calendar.current
        if calendar.isDate(expiresAt, inSameDayAs: now) { return "today" }
        if let next = calendar.date(byAdding: .day, value: 1, to: now), calendar.isDate(expiresAt, inSameDayAs: next) { return "tomorrow" }
        let days = calendar.dateComponents([.day], from: calendar.startOfDay(for: now), to: calendar.startOfDay(for: expiresAt)).day ?? 0
        if (2...6).contains(days) { return expiresAt.formatted(.dateTime.weekday(.wide)) }
        return expiresAt.formatted(.dateTime.month(.wide).day())
    }

    /// "5 days left", "Expired 15 days ago", "No expiry date".
    func lifeLine(now: Date = Date()) -> String {
        guard let expiresAt else { return "No expiry date" }
        if expiresAt <= now {
            let days = Calendar.current.dateComponents([.day], from: expiresAt, to: now).day ?? 0
            return days == 0 ? "Expired today" : "Expired \(days) \(days == 1 ? "day" : "days") ago"
        }
        let days = daysLeft(now: now) ?? 0
        return days == 0 ? "Last day" : "\(days) \(days == 1 ? "day" : "days") left"
    }
}

extension Date {
    /// "July 15, 2027"
    var longDate: String { formatted(.dateTime.month(.wide).day().year()) }

    /// When something happened, as short as it can be: "9:12", "Saturday", "Dec 2".
    func recentText(now: Date = Date()) -> String {
        let calendar = Calendar.current
        if calendar.isDate(self, inSameDayAs: now) { return formatted(date: .omitted, time: .shortened) }
        let days = calendar.dateComponents([.day], from: calendar.startOfDay(for: self), to: calendar.startOfDay(for: now)).day ?? 0
        if days == 1 { return "Yesterday" }
        if (2...6).contains(days) { return formatted(.dateTime.weekday(.wide)) }
        return formatted(.dateTime.month(.abbreviated).day())
    }
}

import Foundation

/// A day section of the history list.
public enum HistorySection: Equatable, Sendable {
    case today
    case yesterday
    /// Any older day, as the local start of that day.
    case day(Date)
}

public enum HistoryGrouping {
    /// The section a capture falls in, by local calendar day. The day boundary and the time zone
    /// both come from `calendar`.
    public static func section(for date: Date, now: Date, calendar: Calendar) -> HistorySection {
        let day = calendar.startOfDay(for: date)
        let today = calendar.startOfDay(for: now)
        if day == today { return .today }
        if let yesterday = calendar.date(byAdding: .day, value: -1, to: today), day == yesterday { return .yesterday }
        return .day(day)
    }

    /// The captions of a newest-first list: each item's section where it differs from the previous
    /// item's, nil elsewhere.
    public static func headers(for dates: [Date], now: Date, calendar: Calendar) -> [HistorySection?] {
        var last: HistorySection?
        return dates.map { date in
            let s = section(for: date, now: now, calendar: calendar)
            defer { last = s }
            return s == last ? nil : s
        }
    }
}

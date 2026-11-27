import Foundation
import Testing
@testable import KlippCore

struct HistoryGroupingTests {
    private func calendar(_ zone: String) -> Calendar {
        var c = Calendar(identifier: .gregorian)
        c.timeZone = TimeZone(identifier: zone)!
        return c
    }

    private func date(_ s: String) -> Date { ISO8601DateFormatter().date(from: s)! }

    @Test func midnightSplitsTodayFromYesterday() {
        let c = calendar("UTC")
        let now = date("2026-11-27T12:00:00Z")
        #expect(HistoryGrouping.section(for: date("2026-11-27T00:00:00Z"), now: now, calendar: c) == .today)
        #expect(HistoryGrouping.section(for: date("2026-11-26T23:59:59Z"), now: now, calendar: c) == .yesterday)
        #expect(HistoryGrouping.section(for: date("2026-11-25T23:59:59Z"), now: now, calendar: c) == .day(date("2026-11-25T00:00:00Z")))
    }

    @Test func timeZoneComesFromTheCalendar() {
        let now = date("2026-11-27T23:45:00Z")
        // 14:30 UTC on the 27th is 23:30 on the 27th in Tokyo, where `now` is already the 28th.
        let earlier = date("2026-11-27T14:30:00Z")
        #expect(HistoryGrouping.section(for: earlier, now: now, calendar: calendar("UTC")) == .today)
        #expect(HistoryGrouping.section(for: earlier, now: now, calendar: calendar("Asia/Tokyo")) == .yesterday)
    }

    @Test func headersAppearOncePerDay() {
        let c = calendar("UTC")
        let now = date("2026-11-27T12:00:00Z")
        let dates = ["2026-11-27T11:00:00Z", "2026-11-27T09:00:00Z", "2026-11-26T20:00:00Z",
                     "2026-11-20T10:00:00Z", "2026-11-20T08:00:00Z"].map(date)
        let h = HistoryGrouping.headers(for: dates, now: now, calendar: c)
        #expect(h == [.today, nil, .yesterday, .day(date("2026-11-20T00:00:00Z")), nil])
    }
}

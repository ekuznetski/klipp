import Foundation

public enum HistoryRetention {
    /// The captures to move to the Trash: those taken more than `days` days before `now`. Nothing
    /// for `days` of 0 or less (keep forever), for captures without a known date, and never the
    /// capture named in `open`.
    public static func expired(_ records: [CaptureRecord], days: Int, now: Date, open: String? = nil) -> [CaptureRecord] {
        guard days > 0 else { return [] }
        let cutoff = now.addingTimeInterval(-Double(days) * 86_400)
        return records.filter { $0.date < cutoff && $0.date != .distantPast && $0.name != open }
    }
}

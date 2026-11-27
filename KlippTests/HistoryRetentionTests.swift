import Foundation
import Testing
@testable import KlippCore

struct HistoryRetentionTests {
    private let now = Date(timeIntervalSince1970: 1_800_000_000)

    private func store() -> CaptureStore {
        CaptureStore(folder: FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString))
    }

    private func record(_ store: CaptureStore, _ name: String, daysAgo: Double) -> CaptureRecord {
        store.record(named: name, date: now.addingTimeInterval(-daysAgo * 86_400))
    }

    @Test func selectsOnlyCapturesOlderThanTheLimit() {
        let s = store()
        let all = [record(s, "new", daysAgo: 1), record(s, "edge", daysAgo: 7), record(s, "old", daysAgo: 8)]
        #expect(HistoryRetention.expired(all, days: 7, now: now).map(\.name) == ["old"])
    }

    @Test func zeroKeepsEverything() {
        let s = store()
        #expect(HistoryRetention.expired([record(s, "ancient", daysAgo: 4000)], days: 0, now: now).isEmpty)
    }

    @Test func neverSelectsTheOpenCaptureOrOneWithoutADate() {
        let s = store()
        let all = [record(s, "open", daysAgo: 100), record(s, "other", daysAgo: 100),
                   s.record(named: "nodate", date: .distantPast)]
        #expect(HistoryRetention.expired(all, days: 30, now: now, open: "open").map(\.name) == ["other"])
    }
}

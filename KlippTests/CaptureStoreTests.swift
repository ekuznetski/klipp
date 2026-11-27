import Foundation
import Testing
@testable import KlippCore

struct CaptureStoreTests {
    private let utc = TimeZone(identifier: "UTC")!
    private var date: Date {
        var c = DateComponents(year: 2026, month: 11, day: 18, hour: 5, minute: 46, second: 40)
        c.timeZone = TimeZone(identifier: "UTC")
        return Calendar(identifier: .gregorian).date(from: c)!
    }

    @Test func nameMatchesThePRDFormat() {
        #expect(CaptureStore.name(for: date, timeZone: utc) { _ in false } == "Klipp 2026-11-18 05.46.40")
    }

    @Test func takenNamesGetANumber() {
        let taken: Set = ["Klipp 2026-11-18 05.46.40", "Klipp 2026-11-18 05.46.40 2"]
        #expect(CaptureStore.name(for: date, timeZone: utc) { taken.contains($0) } == "Klipp 2026-11-18 05.46.40 3")
    }

    @Test func saveWritesVisiblePNGOriginalAndAnnotationsAndListsNewestFirst() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: folder) }
        let store = CaptureStore(folder: folder)
        let png = Data([0x89, 0x50, 0x4E, 0x47])
        let original = Data([0x89, 0x50, 0x4E, 0x48])

        let first = try store.save(png: png, original: original, date: date)
        let second = try store.save(png: png, original: original, date: date)

        #expect(first.name != second.name)
        for r in [first, second] {
            #expect(try Data(contentsOf: r.pngURL) == png)
            #expect(try Data(contentsOf: r.originalURL) == original)
            #expect(try Data(contentsOf: r.annotationsURL) == CaptureStore.emptyAnnotations)
        }
        #expect(store.list().map(\.name) == [second.name, first.name])

        try store.delete(first)
        #expect(!FileManager.default.fileExists(atPath: first.pngURL.path))
        #expect(store.list().map(\.name) == [second.name])
    }

    @Test func saveKeepsGivenAnnotationsInTheSameWrite() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: folder) }
        let store = CaptureStore(folder: folder)
        let annotations = Data(#"{"version":1,"shapes":[{"edited":true}]}"#.utf8)

        let record = try store.save(png: Data([1]), original: Data([2]), annotations: annotations, date: date)

        #expect(try Data(contentsOf: record.annotationsURL) == annotations)
        #expect(try Data(contentsOf: record.pngURL) == Data([1]))
        #expect(try Data(contentsOf: record.originalURL) == Data([2]))
    }

    @Test func concurrentSavesNeverShareAName() async throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: folder) }
        let store = CaptureStore(folder: folder)
        let date = self.date
        let records = try await withThrowingTaskGroup(of: (CaptureRecord, Data).self) { group in
            for i in 0..<8 {
                group.addTask {
                    let png = Data([UInt8(i)])
                    return (try store.save(png: png, original: png, date: date), png)
                }
            }
            return try await group.reduce(into: []) { $0.append($1) }
        }
        #expect(Set(records.map(\.0.name)).count == 8)
        for (r, png) in records {
            #expect(try Data(contentsOf: r.pngURL) == png)
            #expect(try Data(contentsOf: r.originalURL) == png)
        }
    }

    @Test func listOrdersByCaptureTimeAndNumericSuffixAndSkipsJunk() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: folder) }
        let store = CaptureStore(folder: folder)
        let saved = try (0..<11).map { _ in try store.save(png: Data([1]), original: Data([1]), date: date) }
        let later = try store.save(png: Data([2]), original: Data([2]), date: date.addingTimeInterval(60))
        try Data().write(to: folder.appendingPathComponent(".klipp/.DS_Store"))
        let listed = store.list().map(\.name)
        #expect(listed.first == later.name)
        #expect(listed[1] == saved.last!.name)  // " 11" sorts above " 2"
        #expect(listed.count == 12)
    }

    @Test func parseReadsDateAndCounter() {
        #expect(CaptureStore.parse("Klipp 2026-11-18 05.46.40 12", timeZone: utc)?.index == 12)
        #expect(CaptureStore.parse("Klipp 2026-11-18 05.46.40", timeZone: utc)?.date == date)
        #expect(CaptureStore.parse("Holiday photo") == nil)
    }

    @Test func sourceIsSavedBesideTheOriginalAndOptional() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: folder) }
        let store = CaptureStore(folder: folder)
        let source = CaptureSource(app: "Safari", bundleID: "com.apple.Safari", window: "Klipp issues",
                                   area: CGRect(x: -1440, y: 25, width: 300.5, height: 200))
        let with = try store.save(png: Data([1]), original: Data([2]), date: Date(timeIntervalSince1970: 1_000), source: source)
        let without = try store.save(png: Data([1]), original: Data([2]), date: Date(timeIntervalSince1970: 2_000))
        #expect(CaptureStore.source(of: with) == source)
        #expect(CaptureStore.source(of: without) == nil)
        #expect(source.summary == "Safari - Klipp issues")
        #expect(CaptureSource(app: "Finder", window: "").summary == "Finder")
        #expect(CaptureSource(app: "Notes", window: "Notes").summary == "Notes")
    }
}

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

        let first = try store.save(png: png, date: date)
        let second = try store.save(png: png, date: date)

        #expect(first.name != second.name)
        for r in [first, second] {
            #expect(try Data(contentsOf: r.pngURL) == png)
            #expect(try Data(contentsOf: r.originalURL) == png)
            #expect(try Data(contentsOf: r.annotationsURL) == CaptureStore.emptyAnnotations)
        }
        #expect(store.list().map(\.name) == [second.name, first.name])

        try store.delete(first)
        #expect(!FileManager.default.fileExists(atPath: first.pngURL.path))
        #expect(store.list().map(\.name) == [second.name])
    }
}

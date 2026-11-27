import CoreGraphics
import Foundation
import Testing
@testable import KlippCore

struct StabilityCaptureGeometryTests {
    @Test func zeroAndNegativeSizedScreensGiveNullNotACrashOrNaN() {
        let sel = CGRect(x: 10, y: 10, width: 50, height: 50)
        #expect(CaptureGeometry.pixelRect(forSelection: sel, screenSize: .zero, imageSize: CGSize(width: 200, height: 200)).isNull)
        #expect(CaptureGeometry.pixelRect(forSelection: sel, screenSize: CGSize(width: -5, height: 100), imageSize: CGSize(width: 200, height: 200)).isNull)
        #expect(CaptureGeometry.pixelRect(forSelection: sel, screenSize: CGSize(width: 100, height: 0), imageSize: CGSize(width: 200, height: 200)).isNull)
    }

    @Test func zeroAndNegativeSelectionsStayInsideTheImage() {
        let image = CGSize(width: 400, height: 300), screen = CGSize(width: 200, height: 150)
        let bounds = CGRect(origin: .zero, size: image)
        for sel in [CGRect.zero, CGRect(x: 50, y: 50, width: -30, height: -20), CGRect(x: -100, y: -100, width: 10, height: 10),
                    CGRect(x: 1e6, y: 1e6, width: 5, height: 5), CGRect(x: 10, y: 10, width: 0, height: 80),
                    CGRect(x: -1e6, y: -1e6, width: 2e6, height: 2e6)] {
            let r = CaptureGeometry.pixelRect(forSelection: sel, screenSize: screen, imageSize: image)
            #expect(r.isNull || (r.allFinite && bounds.contains(r)), "selection \(sel)")
        }
        let full = CaptureGeometry.pixelRect(forSelection: CGRect(x: -1e6, y: -1e6, width: 2e6, height: 2e6), screenSize: screen, imageSize: image)
        #expect(full == bounds)
    }

    @Test func zeroImageSizeGivesAnEmptyOrNullRect() {
        let r = CaptureGeometry.pixelRect(forSelection: CGRect(x: 1, y: 1, width: 5, height: 5), screenSize: CGSize(width: 100, height: 100), imageSize: .zero)
        #expect(r.isNull || (r.width == 0 && r.height == 0))
    }

    @Test func localRectIsFiniteForMultiScreenLayouts() {
        let primary: CGFloat = 900
        let screens = [CGRect(x: 0, y: 0, width: 1440, height: 900), CGRect(x: 1440, y: 0, width: 2560, height: 1440),
                       CGRect(x: -1920, y: -180, width: 1920, height: 1080), CGRect(x: 0, y: 900, width: 1440, height: 900),
                       CGRect(x: 0, y: -1440, width: 2560, height: 1440)]
        let windows = [CGRect.zero, CGRect(x: -3000, y: -500, width: 100, height: 100), CGRect(x: 5000, y: 5000, width: 0, height: 0),
                       CGRect(x: 10, y: 10, width: -50, height: -50)]
        for s in screens {
            for w in windows {
                let r = CaptureGeometry.localRect(fromGlobalTopLeft: w, screenFrame: s, primaryScreenHeight: primary)
                #expect(r.allFinite)
                #expect(r.width == w.width && r.height == w.height)
            }
        }
    }

    @Test func dragRectIsClampedAndNonNegativeForAnyInput() {
        let bounds = CGRect(x: 0, y: 0, width: 800, height: 600)
        let pts: [CGPoint] = [.zero, CGPoint(x: -1e9, y: 1e9), CGPoint(x: 1e9, y: -1e9), CGPoint(x: 400, y: 300),
                              CGPoint(x: CGFloat.infinity, y: -CGFloat.infinity)]
        for a in pts {
            for b in pts {
                let r = CaptureGeometry.dragRect(from: a, to: b, bounds: bounds)
                #expect(r.allFinite && r.width >= 0 && r.height >= 0)
                #expect(bounds.contains(r))
            }
        }
        let zero = CaptureGeometry.dragRect(from: CGPoint(x: 5, y: 5), to: CGPoint(x: 5, y: 5), bounds: .zero)
        #expect(zero.allFinite)
    }
}

struct StabilityCaptureStoreTests {
    private func date(_ offset: TimeInterval = 0) -> Date { Date(timeIntervalSince1970: 1_800_000_000 + offset) }

    @Test func manySavesInOneSecondGetDistinctNamesAndListNewestFirstThenDeleteCleanly() throws {
        let folder = stabilityTempFolder()
        defer { try? FileManager.default.removeItem(at: folder) }
        let store = CaptureStore(folder: folder)
        var records: [CaptureRecord] = []
        for _ in 0..<60 { records.append(try store.save(png: Data([1]), original: Data([2]), date: date())) }
        #expect(Set(records.map(\.name)).count == 60)
        let listed = store.list()
        #expect(listed.count == 60)
        #expect(listed.first?.name == records.last?.name, "highest same-second counter is newest")
        for r in records { try store.delete(r) }
        #expect(store.list().isEmpty)
        let leftovers = try FileManager.default.contentsOfDirectory(atPath: folder.path).filter { !$0.hasPrefix(".") }
        #expect(leftovers.isEmpty)
    }

    @Test func savingEmptyDataWorks() throws {
        let folder = stabilityTempFolder()
        defer { try? FileManager.default.removeItem(at: folder) }
        let store = CaptureStore(folder: folder)
        let r = try store.save(png: Data(), original: Data(), date: date())
        #expect(store.list().map(\.name) == [r.name])
    }

    @Test func deletingAMissingItemThrowsButDoesNotCrash() throws {
        let folder = stabilityTempFolder()
        defer { try? FileManager.default.removeItem(at: folder) }
        let store = CaptureStore(folder: folder)
        let ghost = store.record(named: "Klipp 2026-01-01 00.00.00", date: date())
        #expect(throws: (any Error).self) { try store.delete(ghost) }
        let r = try store.save(png: Data([1]), original: Data([2]), date: date())
        try store.delete(r)
        #expect(throws: (any Error).self) { try store.delete(r) }
        #expect(store.list().isEmpty)
    }

    @Test func listOnAMissingFolderIsEmpty() {
        #expect(CaptureStore(folder: stabilityTempFolder()).list().isEmpty)
    }

    @Test func listSurvivesJunkInTheMetaFolder() throws {
        let folder = stabilityTempFolder()
        defer { try? FileManager.default.removeItem(at: folder) }
        let store = CaptureStore(folder: folder)
        let good = try store.save(png: Data([1]), original: Data([2]), date: date())
        let meta = folder.appendingPathComponent(".klipp")
        let junk = ["Klipp", "Klipp ", "Klipp 2026-13-45 99.99.99", "Klipp 2026-11-18 05.46.40 x", "Klipp 2026-11-18 05.46.40 99999999999999999999",
                    "Klipp 2026-11-18 05.46.40 -3", "\u{1F600}\u{1F600}", String(repeating: "Klipp ", count: 40), "Klipp \u{0663}\u{0663}\u{0663}\u{0663}-11-18 05.46.40"]
        for name in junk {
            let dir = meta.appendingPathComponent(name)
            try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
            try Data([0]).write(to: dir.appendingPathComponent("original.png"))
        }
        try Data([9]).write(to: meta.appendingPathComponent("stray-file"))
        let listed = store.list()
        #expect(listed.contains { $0.name == good.name })
        #expect(listed.count >= 1)
    }

    @Test func parseNeverTrapsOnOddNames() {
        let names = ["", " ", "Klipp", "Klipp 2026-11-18 05.46.40", "Klipp 2026-11-18 05.46.40 ", "Klipp 2026-11-18 05.46.40 0",
                     "Klipp 2026-11-18 05.46.40 9223372036854775807", "Klipp 2026-11-18 05.46.40 9223372036854775808",
                     "Klipp \u{FF12}\u{FF10}\u{FF12}\u{FF16}-11-18 05.46.40", "Klipp 2026-02-30 05.46.40", "klipp 2026-11-18 05.46.40"]
        for n in names { _ = CaptureStore.parse(n) }
        #expect(CaptureStore.parse("Klipp 2026-11-18 05.46.40")?.index == 1)
        #expect(CaptureStore.parse("") == nil)
    }

    @Test func corruptAnnotationsFileFailsToDecodeButTheStoreStillListsTheCapture() throws {
        let folder = stabilityTempFolder()
        defer { try? FileManager.default.removeItem(at: folder) }
        let store = CaptureStore(folder: folder)
        let r = try store.save(png: Data([1]), original: Data([2]), date: date())
        for garbage in [Data(), Data("{".utf8), Data("not json".utf8), Data([0xFF, 0xFE, 0x00]), Data(repeating: 0x7B, count: 100_000),
                        Data(#"{"version":1,"shapes":[{"kind":"nope"}]}"#.utf8)] {
            try garbage.write(to: r.annotationsURL)
            #expect(store.list().count == 1)
            let data = try Data(contentsOf: r.annotationsURL)
            #expect(throws: (any Error).self) { try AnnotationDocument.decode(data, fallbackScale: 2) }
        }
        try store.delete(r)
        #expect(store.list().isEmpty)
    }

    @Test func nameForTerribleDatesDoesNotCrash() {
        for d in [Date.distantPast, Date.distantFuture, Date(timeIntervalSince1970: 0), Date(timeIntervalSince1970: -1e12)] {
            let n = CaptureStore.name(for: d) { _ in false }
            #expect(n.hasPrefix("Klipp "))
        }
        var calls = 0
        let n = CaptureStore.name(for: date()) { _ in calls += 1; return calls <= 1000 }
        #expect(n.hasSuffix(" 1001"))
    }
}

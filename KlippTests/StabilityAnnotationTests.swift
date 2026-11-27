import CoreGraphics
import Foundation
import Testing
@testable import KlippCore

struct StabilityAnnotationModelTests {
    private func every(_ kinds: [Annotation.Kind]) -> [Annotation] {
        kinds.map { Annotation(kind: $0, color: RGBA(0.2, 0.4, 0.6, 0.8), size: .large) }
    }

    static let kinds: [Annotation.Kind] = [
        .arrow(from: CGPoint(x: 1, y: 2), to: CGPoint(x: 30, y: 40)),
        .pen(points: [CGPoint(x: 1, y: 1), CGPoint(x: 5, y: 9)], style: .smooth, strength: 0.3, penVersion: 1),
        .pen(points: [], style: .ink, strength: 0, penVersion: 1),
        .pen(points: [CGPoint(x: 3, y: 3)], style: .even, strength: 1, penVersion: 1),
        .rectangle(CGRect(x: 1, y: 2, width: 3, height: 4)),
        .ellipse(CGRect(x: -1, y: -2, width: 0, height: 0)),
        .text(origin: CGPoint(x: 5, y: 5), string: ""),
        .text(origin: CGPoint(x: 5, y: 5), string: "line1\nline2 \u{1F600} \u{202E}"),
        .pixelate(CGRect(x: 0, y: 0, width: 10, height: 10)),
        .solid(CGRect(x: 0, y: 0, width: 10, height: 10)),
        .counter(center: CGPoint(x: 9, y: 9), number: Int.max),
        .counter(center: CGPoint(x: 9, y: 9), number: Int.min),
        .marker(points: []),
        .marker(points: [CGPoint(x: 1, y: 1)]),
        .spotlight(CGRect(x: 1, y: 1, width: 50, height: 50)),
    ]

    @Test func everyKindSurvivesACodableRoundTrip() throws {
        var shapes = every(Self.kinds)
        shapes[6].tail = CGPoint(x: 100, y: 100)
        shapes[6].tailBase = CGPoint(x: 1, y: 1)
        let doc = AnnotationDocument(scale: 2, shapes: shapes, crop: CGRect(x: 1, y: 1, width: 5, height: 5))
        let back = try AnnotationDocument.decode(doc.encoded(), fallbackScale: 1)
        #expect(back == doc)
        for s in shapes { // each kind alone as well
            let one = AnnotationDocument(scale: 1, shapes: [s])
            #expect(try AnnotationDocument.decode(one.encoded(), fallbackScale: 1) == one)
        }
    }

    @Test func malformedJSONThrowsInsteadOfCrashing() {
        let bad: [String] = [
            "", "{", "}", "[]", "null", "42", "\"x\"", "{\"shapes\":1}", "{\"shapes\":[1]}", "{\"shapes\":[{}]}",
            "{\"shapes\":[{\"id\":\"nope\"}]}", "{\"scale\":\"two\"}", "{\"version\":\"1\"}", "{\"crop\":[1,2]}",
            "{\"shapes\":[{\"id\":\"00000000-0000-0000-0000-000000000000\",\"kind\":{\"arrow\":{}},\"color\":{},\"size\":\"huge\"}]}",
            "{\"shapes\":[{\"id\":\"00000000-0000-0000-0000-000000000000\",\"kind\":{\"counter\":{\"center\":[1,2],\"number\":1e999}},\"color\":{\"r\":0,\"g\":0,\"b\":0,\"a\":1},\"size\":\"small\"}]}",
            String(repeating: "[", count: 100_000), String(repeating: "{\"a\":", count: 5000),
        ]
        for s in bad {
            #expect(throws: (any Error).self, "input \(s.prefix(40))") { try AnnotationDocument.decode(Data(s.utf8), fallbackScale: 2) }
        }
        #expect(throws: (any Error).self) { try AnnotationDocument.decode(Data([0xFF, 0x00, 0xD8]), fallbackScale: 2) }
    }

    @Test func aMinimalOrOldDocumentFallsBackToTheSuppliedScale() throws {
        let d = try AnnotationDocument.decode(Data("{}".utf8), fallbackScale: 3)
        #expect(d.scale == 3 && d.shapes.isEmpty && d.crop == nil)
        let e = try AnnotationDocument.decode(CaptureStore.emptyAnnotations, fallbackScale: 2)
        #expect(e.scale == 2)
    }

    @Test func hexParsingRejectsGarbageWithoutTrapping() {
        let garbage = ["", "#", "##FFFFFF", "#FFF", "FFFFFF0", "#GGGGGG", "#12345", "#1234567", " #FFFFFF", "#FFFFFF ", "#-FFFFF",
                       "#\u{1F600}\u{1F600}\u{1F600}", "#\u{FF26}\u{FF26}\u{FF26}\u{FF26}\u{FF26}\u{FF26}", "\0\0\0\0\0\0", String(repeating: "F", count: 100_000),
                       "#0x1234", "#FF\nFFF", "#e\u{301}e\u{301}e\u{301}"]
        for s in garbage { #expect(RGBA(hex: s) == nil, "hex \(s.prefix(12))") }
        #expect(RGBA(hex: "#ff00aa") != nil && RGBA(hex: "FF00AA") != nil)
        #expect(RGBA(hex: "#000000") == RGBA(0, 0, 0))
    }

    @Test func hexOutputIsAlwaysSevenCharactersEvenForOutOfRangeComponents() {
        for v in [-1e300, -1, 0, 0.5, 1, 2, 1e300, Double.infinity, -Double.infinity] {
            let h = RGBA(v, v, v, v).hex
            #expect(h.count == 7 && RGBA(hex: h) != nil)
        }
        _ = RGBA(.nan, .nan, .nan, .nan).isLight
    }

    @Test func pixelOutOfBoundsIsNilAndInBoundsIsRead() {
        let img = stabilityImage(4, 3, gray: 1)
        let outside: [CGPoint] = [CGPoint(x: -0.1, y: 0), CGPoint(x: 0, y: -1), CGPoint(x: 4, y: 0), CGPoint(x: 0, y: 3), CGPoint(x: 1e15, y: 0),
                                  CGPoint(x: -1e15, y: -1e15), CGPoint(x: 1e15, y: 1e15)]
        for p in outside { #expect(RGBA.pixel(img, at: p) == nil, "point \(p)") }
        #expect(RGBA.pixel(img, at: CGPoint(x: 3.99, y: 2.99)) != nil)
        #expect(RGBA.pixel(img, at: .zero) == RGBA(1, 1, 1))
        let one = stabilityImage(1, 1)
        #expect(RGBA.pixel(one, at: CGPoint(x: 0.5, y: 0.5)) != nil)
        #expect(RGBA.pixel(one, at: CGPoint(x: 1, y: 0)) == nil)
    }

    /// Int(p.x.rounded(.down)) traps for |x| >= 2^63, inf and NaN, so the point is checked first.
    @Test
    func pixelWithAstronomicalOrNonFinitePointsReturnsNil() {
        let img = stabilityImage(4, 3)
        for p in [CGPoint(x: 1e300, y: 0), CGPoint(x: 0, y: -1e300), CGPoint(x: CGFloat.infinity, y: 0), CGPoint(x: CGFloat.nan, y: CGFloat.nan)] {
            #expect(RGBA.pixel(img, at: p) == nil)
        }
    }

    /// UInt32(_, radix:) accepts a leading "+", so "#+FFFFF" would parse.
    @Test
    func hexWithAPlusSignIsRejected() {
        #expect(RGBA(hex: "#+FFFFF") == nil)
    }

    @Test func movedByAnyOffsetKeepsEveryKindAndNeverTraps() {
        for s in every(Self.kinds) {
            for d in [CGVector.zero, CGVector(dx: 1e300, dy: -1e300), CGVector(dx: -5, dy: 7)] {
                _ = s.moved(by: d)
            }
        }
        let a = every([Self.kinds[0]])[0].moved(by: CGVector(dx: 10, dy: -5))
        #expect(a.kind == .arrow(from: CGPoint(x: 11, y: -3), to: CGPoint(x: 40, y: 35)))
    }
}

struct StabilityEditorModelTests {
    private func shape(_ g: inout SeededGenerator) -> Annotation {
        let p = { (g2: inout SeededGenerator) in CGPoint(x: CGFloat.random(in: -500...500, using: &g2), y: CGFloat.random(in: -500...500, using: &g2)) }
        let kind: Annotation.Kind
        switch Int.random(in: 0..<5, using: &g) {
        case 0: kind = .arrow(from: p(&g), to: p(&g))
        case 1: kind = .rectangle(CGRect(origin: p(&g), size: CGSize(width: 20, height: 20)))
        case 2: kind = .counter(center: p(&g), number: Int.random(in: 0...99, using: &g))
        case 3: kind = .marker(points: [p(&g), p(&g)])
        default: kind = .text(origin: p(&g), string: "t")
        }
        return Annotation(kind: kind, color: RGBA(1, 0, 0), size: .medium)
    }

    @Test func longRandomSequencesKeepTheModelConsistent() {
        for seed in 1...8 as ClosedRange<UInt64> {
            var g = SeededGenerator(seed: seed)
            var m = EditorModel()
            for step in 0..<1500 {
                switch Int.random(in: 0..<12, using: &g) {
                case 0, 1: m.insert([shape(&g)])
                case 2: m.commit { $0.append(shape(&g)) }
                case 3: if let s = m.shapes.randomElement(using: &g) { m.delete(s.id) }
                case 4: m.delete(Set(m.shapes.prefix(2).map(\.id)))
                case 5: m.undo()
                case 6: m.redo()
                case 7: m.selection = Set(m.shapes.filter { _ in Bool.random(using: &g) }.map(\.id)); m.nudgeSelection(by: CGVector(dx: 3, dy: -2))
                case 8:
                    m.preview { shapes in if !shapes.isEmpty { shapes[0] = shapes[0].moved(by: CGVector(dx: 1, dy: 1)) } }
                    if Bool.random(using: &g) { m.endLive() } else { m.cancelLive() }
                case 9: if m.shapes.count < 100 { m.duplicateSelection(offset: CGVector(dx: 10, dy: 10)) }
                case 10: m.setCrop(Bool.random(using: &g) ? CGRect(x: 0, y: 0, width: 50, height: 50) : nil)
                default: if Int.random(in: 0..<20, using: &g) == 0 { m.clearAll() } else { m.updateSelection { $0.size = .large } }
                }
                let ids = m.shapes.map(\.id)
                #expect(Set(ids).count == ids.count, "unique ids, seed \(seed) step \(step)")
                #expect(m.selection.isSubset(of: Set(ids)), "selection pruned, seed \(seed) step \(step)")
                if ids.isEmpty { #expect(m.selected == nil) }
            }
            // Fully undo and redo: both must terminate and leave a consistent state.
            var undone = 0
            while m.canUndo { m.undo(); undone += 1; if undone > 100_000 { Issue.record("undo does not terminate"); break } }
            #expect(!m.canUndo)
            var redone = 0
            while m.canRedo { m.redo(); redone += 1; if redone > 100_000 { Issue.record("redo does not terminate"); break } }
            #expect(!m.canRedo)
            #expect(redone >= undone)
        }
    }

    @Test func undoPastTheBeginningAndRedoPastTheEndAreNoOps() {
        var m = EditorModel()
        for _ in 0..<5 { m.undo(); m.redo() }
        #expect(m.shapes.isEmpty && !m.canUndo && !m.canRedo)
        let a = Annotation(kind: .rectangle(CGRect(x: 0, y: 0, width: 5, height: 5)), color: RGBA(0, 0, 0), size: .small)
        m.commit { $0.append(a) }
        m.undo()
        for _ in 0..<5 { m.undo() }
        #expect(m.shapes.isEmpty && m.canRedo)
        m.redo()
        for _ in 0..<5 { m.redo() }
        #expect(m.shapes == [a] && !m.canRedo && m.canUndo)
    }

    @Test func aNewEditAfterUndoDropsTheRedoHistory() {
        var m = EditorModel()
        let a = Annotation(kind: .rectangle(CGRect(x: 0, y: 0, width: 5, height: 5)), color: RGBA(0, 0, 0), size: .small)
        m.commit { $0.append(a) }
        m.undo()
        m.commit { $0.append(a) }
        #expect(!m.canRedo)
    }

    @Test func operationsOnMissingIdsAndEmptyInputAreHarmless() {
        var m = EditorModel()
        m.delete(UUID()); m.delete([])
        m.update(UUID()) { $0.size = .large }
        m.insert([])
        m.nudgeSelection(by: CGVector(dx: 1, dy: 1))
        m.duplicateSelection(offset: .zero)
        m.updateSelection { $0.size = .large }
        m.cancelLive(); m.endLive()
        m.clearAll()
        #expect(m.shapes.isEmpty && !m.canUndo, "no-ops leave no undo steps")
        m.selection = [UUID()]
        #expect(m.selected == nil && m.selectedShapes.isEmpty)
    }

    @Test func nonFiniteNudgesAndPointsNeverTrapTheModelOrHitTests() {
        var m = EditorModel()
        let r = AnnotationRenderer(scale: 2)
        m.insert([Annotation(kind: .arrow(from: .zero, to: CGPoint(x: 10, y: 10)), color: RGBA(0, 0, 0), size: .small)])
        m.nudgeSelection(by: CGVector(dx: CGFloat.infinity, dy: CGFloat.nan))
        _ = m.shape(at: CGPoint(x: CGFloat.nan, y: CGFloat.infinity), renderer: r)
        _ = m.shapes(in: CGRect(x: CGFloat.nan, y: 0, width: 1, height: 1), renderer: r)
        #expect(m.shapes.first?.kind == .arrow(from: .zero, to: CGPoint(x: 10, y: 10)), "a non-finite nudge is ignored")
    }

    @Test func hugeNumbersOfShapesStayFast() {
        var m = EditorModel()
        m.commit { shapes in for i in 0..<20_000 { shapes.append(Annotation(kind: .counter(center: CGPoint(x: i, y: i), number: i), color: RGBA(0, 0, 0), size: .small)) } }
        m.undo(); m.redo()
        #expect(m.shapes.count == 20_000)
    }
}

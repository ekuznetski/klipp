import CoreGraphics
import Foundation
import Testing
@testable import KlippCore

struct ArrowStyleTests {
    private let renderer = AnnotationRenderer(scale: 2)
    private func arrow(_ style: ArrowStyle?, from: CGPoint = CGPoint(x: 20, y: 200), to: CGPoint = CGPoint(x: 300, y: 40)) -> Annotation {
        var a = Annotation(kind: .arrow(from: from, to: to), color: RGBA(1, 0, 0), size: .medium)
        a.arrowStyle = style
        return a
    }

    @Test func olderDocumentsWithoutAStyleReadAsClassic() throws {
        // Documents written before arrow styles carry no such key; they read back as classic.
        let old = try AnnotationDocument(scale: 2, shapes: [arrow(nil)]).encoded()
        #expect(!String(decoding: old, as: UTF8.self).contains("arrowStyle"))
        let doc = try AnnotationDocument.decode(old, fallbackScale: 2)
        #expect(doc.shapes.first?.arrowStyle == nil)
        let a = arrow(.ink)
        let back = try JSONDecoder().decode(Annotation.self, from: JSONEncoder().encode(a))
        #expect(back.arrowStyle == .ink)
    }

    @Test func everyStyleCoversItsEndsAndIsPickedOnItsShaft() {
        for style in [nil, ArrowStyle.classic, .ink, .open] {
            let a = arrow(style)
            let b = renderer.bounds(a)
            #expect(b.contains(CGPoint(x: 20, y: 200)) && b.contains(CGPoint(x: 300, y: 40)), "\(String(describing: style))")
            #expect(renderer.hitTest(a, at: CGPoint(x: 160, y: 120)))
            #expect(!renderer.hitTest(a, at: CGPoint(x: 300, y: 200)))
        }
    }

    @Test func degenerateInkArrowsStayFinite() {
        for (f, t) in [(CGPoint(x: 5, y: 5), CGPoint(x: 5, y: 5)), (CGPoint(x: 0, y: 0), CGPoint(x: 0.5, y: 0))] {
            let b = renderer.bounds(arrow(.ink, from: f, to: t))
            #expect(b.minX.isFinite && b.maxY.isFinite)
        }
    }
}

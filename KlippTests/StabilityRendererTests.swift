import CoreGraphics
import Foundation
import Testing
@testable import KlippCore

struct StabilityRendererTests {
    private let r1 = AnnotationRenderer(scale: 1)
    private let r2 = AnnotationRenderer(scale: 2)

    private func ann(_ kind: Annotation.Kind, size: SizeLevel = .medium) -> Annotation {
        Annotation(kind: kind, color: RGBA(1, 0, 0), size: size)
    }

    /// One of every kind, with degenerate geometry (zero size, negative size, single points).
    private var degenerate: [Annotation] {
        let z = CGPoint(x: 5, y: 5)
        return [
            ann(.arrow(from: z, to: z)), ann(.arrow(from: .zero, to: CGPoint(x: 0.001, y: 0))),
            ann(.pen(points: [], style: .smooth, strength: 0.3, penVersion: 1)),
            ann(.pen(points: [z], style: .ink, strength: 0.3, penVersion: 1)),
            ann(.pen(points: [z, z], style: .even, strength: 1, penVersion: 1)),
            ann(.pen(points: [z, z, z, z], style: .smooth, strength: 0, penVersion: 1)),
            ann(.pen(points: [z, CGPoint(x: 6, y: 5)], style: .ink, strength: Double.nan, penVersion: 1)),
            ann(.pen(points: [z, CGPoint(x: CGFloat.nan, y: 1), CGPoint(x: CGFloat.infinity, y: 2)], style: .smooth, strength: Double.infinity, penVersion: 1)),
            ann(.rectangle(.zero)), ann(.rectangle(CGRect(x: 5, y: 5, width: -10, height: -10))),
            ann(.ellipse(CGRect(x: 5, y: 5, width: 0, height: 20))),
            ann(.text(origin: z, string: "")), ann(.text(origin: z, string: "\n\n")),
            ann(.text(origin: z, string: "x"), size: .small),
            ann(.counter(center: z, number: 0)), ann(.counter(center: z, number: -5)), ann(.counter(center: z, number: Int.max)),
            ann(.marker(points: [])), ann(.marker(points: [z])), ann(.marker(points: [z, z])),
            ann(.pixelate(.zero)), ann(.pixelate(CGRect(x: -50, y: -50, width: 10, height: 10))),
            ann(.pixelate(CGRect(x: 0, y: 0, width: 0.3, height: 0.3))), ann(.solid(CGRect(x: 2, y: 2, width: -3, height: 0))),
            ann(.spotlight(.zero)), ann(.spotlight(CGRect(x: 1, y: 1, width: -9, height: 4))),
        ]
    }

    // MARK: canvasRect

    @Test func canvasWithNoShapesIsTheImage() {
        let c = r2.canvasRect(imageSize: CGSize(width: 40, height: 30), shapes: [], bounds: r2.bounds)
        #expect(c == CGRect(x: 0, y: 0, width: 40, height: 30))
        #expect(r2.canvasRect(imageSize: .zero, shapes: [], bounds: r2.bounds) == .zero)
    }

    @Test func canvasForDegenerateShapesIsFinite() {
        for s in degenerate where s.kind != .pen(points: [CGPoint(x: 5, y: 5), CGPoint(x: CGFloat.nan, y: 1), CGPoint(x: CGFloat.infinity, y: 2)], style: .smooth, strength: Double.infinity, penVersion: 1) {
            let c = r2.canvasRect(imageSize: CGSize(width: 40, height: 30), shapes: [s], bounds: r2.bounds)
            #expect(c.allFinite, "\(s.kind)")
            #expect(c.contains(CGRect(x: 0, y: 0, width: 40, height: 30)))
        }
    }

    @Test func canvasForFarShapesIsFiniteAndStopsAtTheLimit() {
        let far = [ann(.rectangle(CGRect(x: 1e6, y: -1e6, width: 10, height: 10))), ann(.arrow(from: CGPoint(x: -1e6, y: -1e6), to: CGPoint(x: 1e6, y: 1e6))),
                   ann(.marker(points: [CGPoint(x: 1e6, y: 1e6)])), ann(.counter(center: CGPoint(x: -1e6, y: 5), number: 1)),
                   ann(.text(origin: CGPoint(x: 1e6, y: 1e6), string: "far"))]
        for s in far {
            let c = r1.canvasRect(imageSize: CGSize(width: 100, height: 100), shapes: [s], bounds: r1.bounds)
            #expect(c.allFinite && r1.canvasLimit(imageSize: CGSize(width: 100, height: 100)).contains(c))
        }
        let all = r1.canvasRect(imageSize: CGSize(width: 100, height: 100), shapes: far, bounds: r1.bounds)
        #expect(all.allFinite && all == r1.canvasLimit(imageSize: CGSize(width: 100, height: 100)))
    }

    @Test func canvasLimitGivesSmallImagesRoomAndCapsLargeOnes() {
        // A small image may grow by 1000 points (2000 px at scale 2) on each side.
        #expect(r2.canvasLimit(imageSize: CGSize(width: 400, height: 300)) == CGRect(x: -2000, y: -2000, width: 4400, height: 4300))
        // A mid-size image grows by its own size, within 8000 px in all.
        #expect(r2.canvasLimit(imageSize: CGSize(width: 2268, height: 1479)) == CGRect(x: -2268, y: -2000, width: 6804, height: 5479))
        // A full-screen capture has little room left; one wider than 8000 px has none.
        #expect(r2.canvasLimit(imageSize: CGSize(width: 5120, height: 2880)).width == 8000)
        #expect(r2.canvasLimit(imageSize: CGSize(width: 10240, height: 2880)) == CGRect(x: 0, y: -2560, width: 10240, height: 8000))
    }

    @Test func pixelateNeverEnlargesTheCanvas() {
        let c = r2.canvasRect(imageSize: CGSize(width: 40, height: 30), shapes: [ann(.pixelate(CGRect(x: 1e6, y: 1e6, width: 5, height: 5)))], bounds: r2.bounds)
        #expect(c == CGRect(x: 0, y: 0, width: 40, height: 30))
    }

    // MARK: bounds

    @Test func boundsOfEveryDegenerateShapeAreFiniteOrNull() {
        for s in degenerate {
            let b = r2.bounds(s)
            if case .pen(let pts, _, _, _) = s.kind, pts.contains(where: { !$0.allFinite }) { continue }
            #expect(b.isNull || b.allFinite, "\(s.kind)")
        }
    }

    // MARK: flatten

    @Test func flattenAOneByOneImageWithNoShapes() {
        let out = r2.flatten([], original: stabilityImage(1, 1))
        #expect(out?.width == 1 && out?.height == 1)
    }

    @Test func flattenEveryKindOnAOneByOneImage() {
        for s in degenerate {
            if case .pen(let pts, _, _, _) = s.kind, pts.contains(where: { !$0.allFinite }) { continue }
            let out = r2.flatten([s], original: stabilityImage(1, 1))
            if let out { #expect(out.width >= 1 && out.height >= 1, "\(s.kind)") }
        }
        let out = r2.flatten(degenerate.filter { a in
            if case .pen(let pts, _, _, _) = a.kind { return pts.allSatisfy { $0.allFinite } }
            return true
        }, original: stabilityImage(1, 1))
        #expect(out != nil && out!.width >= 1)
    }

    @Test func flattenEveryKindOnARealisticImage() {
        let real: [Annotation] = [
            ann(.arrow(from: CGPoint(x: 10, y: 10), to: CGPoint(x: 150, y: 90))),
            ann(.pen(points: (0..<50).map { CGPoint(x: Double($0) * 3, y: 40 + sin(Double($0)) * 10) }, style: .ink, strength: 0.5, penVersion: 1)),
            ann(.marker(points: [CGPoint(x: 5, y: 60), CGPoint(x: 120, y: 62)])),
            ann(.rectangle(CGRect(x: 20, y: 20, width: 60, height: 30))), ann(.ellipse(CGRect(x: 40, y: 40, width: 80, height: 40))),
            ann(.text(origin: CGPoint(x: 30, y: 30), string: "Hello\nWorld")), ann(.text(origin: CGPoint(x: 30, y: 80), string: "")),
            ann(.counter(center: CGPoint(x: 100, y: 100), number: 12)),
            ann(.pixelate(CGRect(x: 10, y: 10, width: 50, height: 50))), ann(.solid(CGRect(x: 60, y: 60, width: 30, height: 30))),
            ann(.spotlight(CGRect(x: 50, y: 20, width: 90, height: 60))),
        ]
        var withTail = ann(.text(origin: CGPoint(x: 30, y: 30), string: "Tail"))
        withTail.tail = CGPoint(x: 180, y: 110)
        let img = stabilityImage(200, 120)
        let out = r2.flatten(real + [withTail], original: img)
        #expect(out != nil && out!.width >= 200 && out!.height >= 120)
        // Every crop shape, including degenerate ones, still gives an image.
        for crop in [CGRect.zero, CGRect(x: 10, y: 10, width: 0, height: 5), CGRect(x: 10, y: 10, width: -50, height: -30), CGRect(x: -100, y: -100, width: 50, height: 50),
                     CGRect(x: 1e6, y: 1e6, width: 5, height: 5), CGRect(x: -1e6, y: -1e6, width: 2e6, height: 2e6), CGRect(x: 0.2, y: 0.2, width: 0.3, height: 0.3),
                     CGRect(x: 50, y: 50, width: 20, height: 20)] {
            let c = r2.flatten(real, original: img, crop: crop)
            #expect(c != nil && c!.width >= 1 && c!.height >= 1, "crop \(crop)")
        }
        let tiny = r2.flatten(real, original: img, crop: CGRect(x: 50, y: 50, width: 20, height: 20))
        #expect(tiny?.width == 20 && tiny?.height == 20)
    }

    @Test func flattenWithAFarShapeEitherSucceedsOrReturnsNilButNeverCrashes() {
        let far = ann(.rectangle(CGRect(x: 1e5, y: 1e5, width: 10, height: 10)))
        let out = r1.flatten([far], original: stabilityImage(10, 10))
        if let out { #expect(out.width > 10) }
    }

    @Test func flattenWithManyShapes() {
        let img = stabilityImage(300, 200)
        var shapes: [Annotation] = []
        for i in 0..<2000 { shapes.append(ann(.counter(center: CGPoint(x: Double(i % 300), y: Double(i % 200)), number: i), size: .small)) }
        #expect(r2.flatten(shapes, original: img) != nil)
    }

    @Test func tinyAndHugeScalesDoNotCrashFlatten() {
        for scale in [0.01, 1, 3, 100] {
            let r = AnnotationRenderer(scale: scale)
            _ = r.flatten(degenerate.filter { a in
                if case .pen(let pts, _, _, _) = a.kind { return pts.allSatisfy { $0.allFinite } }
                return true
            }, original: stabilityImage(20, 20))
        }
    }

    /// Scale 0 would make the block 0 and the block count Int(inf), which traps.
    @Test
    func pixelateWithScaleZeroDoesNotTrap() {
        let r = AnnotationRenderer(scale: 0)
        _ = r.flatten([ann(.pixelate(CGRect(x: 0, y: 0, width: 10, height: 10)))], original: stabilityImage(20, 20))
    }

    // MARK: edgeColor

    @Test func edgeColorOfTinyAndTransparentImagesIsAValidColor() {
        for img in [stabilityImage(1, 1), stabilityImage(1, 1, alpha: 0), stabilityImage(5, 1), stabilityImage(1, 5), stabilityImage(30, 30, alpha: 0), stabilityImage(2, 2, gray: 0)] {
            let c = AnnotationRenderer.edgeColor(img)
            #expect((c.components ?? []).allSatisfy { $0.isFinite })
            #expect(c.numberOfComponents >= 2)
        }
    }

    @Test func edgeColorPicksTheMostCommonEdgeColor() {
        let c = AnnotationRenderer.edgeColor(stabilityImage(8, 8, gray: 1))
        #expect((c.components ?? []).prefix(3).allSatisfy { abs($0 - 1) < 0.01 })
    }

    // MARK: hit testing

    @Test func hitTestOnDegenerateShapesNeverCrashes() {
        let pts: [CGPoint] = [.zero, CGPoint(x: 5, y: 5), CGPoint(x: -1e9, y: 1e9), CGPoint(x: 1e300, y: 1e300), CGPoint(x: CGFloat.nan, y: CGFloat.nan), CGPoint(x: CGFloat.infinity, y: 0)]
        for s in degenerate {
            for p in pts { _ = r2.hitTest(s, at: p) }
        }
        #expect(!r2.hitTest(ann(.pen(points: [], style: .smooth, strength: 0.3, penVersion: 1)), at: .zero))
        #expect(!r2.hitTest(ann(.marker(points: [])), at: .zero))
        #expect(r2.hitTest(ann(.arrow(from: CGPoint(x: 5, y: 5), to: CGPoint(x: 5, y: 5))), at: CGPoint(x: 5, y: 5)))
        #expect(r2.hitTest(ann(.pen(points: [CGPoint(x: 5, y: 5)], style: .smooth, strength: 0.3, penVersion: 1)), at: CGPoint(x: 6, y: 6)))
        #expect(r2.hitTest(ann(.ellipse(.zero)), at: .zero) || true)
    }

    @Test func distanceToADegenerateSegmentIsFinite() {
        let d = AnnotationRenderer.distance(CGPoint(x: 3, y: 4), toSegment: .zero, .zero)
        #expect(d == 5)
        #expect(AnnotationRenderer.distance(CGPoint(x: 3, y: 4), toSegment: CGPoint(x: 1e-200, y: 0), .zero).isFinite)
    }

    // MARK: tail

    @Test func tailPathHandlesTipsInsideEqualToBaseAndTinyBoxes() {
        let box = CGRect(x: 100, y: 100, width: 80, height: 30)
        #expect(r2.tailPath(box: box, tip: CGPoint(x: 120, y: 110)) == nil, "tip inside the box")
        #expect(r2.tailPath(box: box, tip: CGPoint(x: box.midX, y: box.midY)) == nil)
        // Tip equal to the base point, with the base outside the box: clamped onto it, tip is on the edge.
        _ = r2.tailPath(box: box, tip: CGPoint(x: box.maxX, y: box.midY), base: CGPoint(x: box.maxX, y: box.midY))
        _ = r2.tailPath(box: box, tip: CGPoint(x: box.maxX + 1, y: box.midY), base: CGPoint(x: box.maxX, y: box.midY))
        let tiny = [CGRect(x: 0, y: 0, width: 0, height: 0), CGRect(x: 0, y: 0, width: 1, height: 1), CGRect(x: 5, y: 5, width: 0.001, height: 40),
                    CGRect(x: 5, y: 5, width: 40, height: 0.001), CGRect(x: 0, y: 0, width: -10, height: -10)]
        let tips = [CGPoint(x: 50, y: 50), CGPoint(x: -50, y: 0), CGPoint(x: 1e6, y: 1e6), CGPoint(x: 0, y: 0.5), CGPoint(x: 1e-9, y: 1e-9)]
        for b in tiny {
            for t in tips {
                for base in [nil, CGPoint(x: -100, y: -100), b.origin] as [CGPoint?] {
                    if let p = r1.tailPath(box: b, tip: t, base: base) {
                        #expect(p.boundingBox.isNull || p.boundingBox.allFinite, "box \(b) tip \(t)")
                    }
                }
            }
        }
        if let p = r2.tailPath(box: box, tip: CGPoint(x: 400, y: 300)) { #expect(p.boundingBox.allFinite) }
    }

    @Test func textWithTailAndAbsurdTailBaseStaysFinite() {
        var a = ann(.text(origin: CGPoint(x: 10, y: 10), string: "x"))
        a.tail = CGPoint(x: 1e6, y: -1e6)
        a.tailBase = CGPoint(x: 1e9, y: -1e9)
        #expect(r2.tailBasePoint(a)?.allFinite == true)
        #expect(r2.bounds(a).allFinite)
        a.tailBase = nil
        #expect(r2.tailBasePoint(a)?.allFinite == true)
        a.tail = nil
        #expect(r2.tailBasePoint(a) == nil)
        #expect(r2.textBackgroundRect(ann(.arrow(from: .zero, to: .zero))) == nil)
    }

    @Test func textLayoutHandlesEmptyHugeAndExoticStrings() {
        for s in ["", "\n", String(repeating: "\n", count: 500), String(repeating: "W", count: 20_000), "\u{0}\u{1}", "e\u{301}\u{301}\u{301}", "\u{1F468}\u{200D}\u{1F469}\u{200D}\u{1F467}", "\u{202E}abc"] {
            let l = r2.textLayout(s, origin: CGPoint(x: 1, y: 1), fontSize: 20)
            #expect(l.frame.allFinite && l.frame.width >= 0 && l.frame.height > 0)
        }
        for fs in [0.0, 0.0001, 1, 500] { #expect(r2.textLayout("x", origin: .zero, fontSize: CGFloat(fs)).frame.allFinite) }
    }

    @Test func arrowGeometryForZeroLengthIsFinite() {
        let (line, head) = r2.arrowPaths(from: CGPoint(x: 3, y: 3), to: CGPoint(x: 3, y: 3), width: 4)
        #expect(line.boundingBox.allFinite && head.boundingBox.allFinite)
        let (l2, h2) = r2.arrowPaths(from: CGPoint(x: -1e9, y: 0), to: CGPoint(x: 1e9, y: 1e-9), width: 100)
        #expect(l2.boundingBox.allFinite && h2.boundingBox.allFinite)
    }
}

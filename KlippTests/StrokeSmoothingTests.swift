import CoreGraphics
import Testing
@testable import Klipp

struct StrokeSmoothingTests {
    @Test func exponentialAveragesTowardEachPoint() {
        let out = StrokeSmoothing.exponential([CGPoint(x: 0, y: 0), CGPoint(x: 10, y: 0), CGPoint(x: 10, y: 0)], alpha: 0.5)
        #expect(out == [CGPoint(x: 0, y: 0), CGPoint(x: 5, y: 0), CGPoint(x: 7.5, y: 0), CGPoint(x: 10, y: 0)])
    }

    @Test func exponentialWithAlphaOneIsIdentity() {
        let pts = [CGPoint(x: 0, y: 0), CGPoint(x: 5, y: 7), CGPoint(x: 9, y: 2)]
        #expect(StrokeSmoothing.exponential(pts, alpha: 1) == pts)
    }

    @Test func catmullRomIsACurveThroughEveryPoint() {
        let pts = [CGPoint(x: 0, y: 0), CGPoint(x: 10, y: 10), CGPoint(x: 20, y: 0), CGPoint(x: 30, y: 10)]
        let elements = pathElements(StrokeSmoothing.catmullRomPath(pts))
        #expect(elements.count == 4)
        #expect(elements.dropFirst().allSatisfy { $0.type == .addCurveToPoint })
        #expect(elements.map { $0.end } == pts)
        // The curve bends: the first control point leaves the straight line between the points.
        #expect(elements[2].controls[0] != elements[1].end)
    }

    @Test func catmullRomDoesNotOvershootUnevenSpacing() {
        // Strong exponential smoothing of a short stroke gives very uneven spacing: [0, 8, 100].
        let pts = StrokeSmoothing.exponential([CGPoint(x: 0, y: 0), CGPoint(x: 100, y: 0)], alpha: 0.08)
        let box = StrokeSmoothing.catmullRomPath(pts).boundingBoxOfPath
        #expect(box.minX >= 0 && box.maxX <= 100)
    }

    @Test func catmullRomIgnoresDuplicatePoints() {
        let pts = [CGPoint(x: 0, y: 0), CGPoint(x: 0, y: 0), CGPoint(x: 10, y: 0), CGPoint(x: 10, y: 0), CGPoint(x: 20, y: 5)]
        let box = StrokeSmoothing.catmullRomPath(pts).boundingBoxOfPath
        #expect(box.minX.isFinite && box.maxY.isFinite)
        #expect(box.minX >= 0 && box.maxX <= 20)
    }

    @Test func clickWithoutMovementDrawsADot() {
        let (path, paint) = PenRenderer.path([CGPoint(x: 50, y: 50)], style: .smooth, strength: 0.3, width: 6, isComplete: true)
        #expect(path.boundingBox == CGRect(x: 47, y: 47, width: 6, height: 6))
        if case .stroke = paint { Issue.record("a dot must be filled") }
    }

    @Test func nonFinitePointsAreDropped() {
        let pts = [CGPoint(x: 0, y: 0), CGPoint(x: CGFloat.nan, y: 1), CGPoint(x: 10, y: 0), CGPoint(x: 20, y: 5)]
        for style in PenStyle.allCases {
            let box = PenRenderer.path(pts, style: style, strength: 0.3, width: 4, isComplete: true).0.boundingBox
            #expect(box.minX.isFinite && box.maxX.isFinite && !box.isEmpty, "style \(style)")
        }
    }

    @Test func freehandStylesFollowTheStrokeAndDifferInWidth() {
        let pts = (0...40).map { CGPoint(x: CGFloat($0) * 5, y: 100 + 20 * sin(CGFloat($0) / 4)) }
        let even = PenRenderer.path(pts, style: .even, strength: 0.3, width: 4, isComplete: true)
        let ink = PenRenderer.path(pts, style: .ink, strength: 0.3, width: 4, isComplete: true)
        for (path, _) in [even, ink] {
            let box = path.boundingBox
            #expect(box.minX < 10 && box.maxX > 190, "outline spans the stroke")
            #expect(box.minY > 70 && box.maxY < 130, "outline stays near the stroke")
        }
        if case .stroke = even.1 { Issue.record("freehand must fill") }
        #expect(even.0.boundingBox != ink.0.boundingBox)
    }

    @Test func smoothStyleStrokesWithTheGivenWidth() {
        let pts = [CGPoint(x: 0, y: 0), CGPoint(x: 10, y: 10), CGPoint(x: 20, y: 0)]
        guard case .stroke(let w) = PenRenderer.path(pts, style: .smooth, strength: 0.3, width: 4, isComplete: true).1
        else { Issue.record("smooth must stroke"); return }
        #expect(w == 4)
    }
}

private struct Element { let type: CGPathElementType; let end: CGPoint; let controls: [CGPoint] }

private func pathElements(_ path: CGPath) -> [Element] {
    var out: [Element] = []
    path.applyWithBlock { el in
        let e = el.pointee
        switch e.type {
        case .moveToPoint, .addLineToPoint: out.append(Element(type: e.type, end: e.points[0], controls: []))
        case .addCurveToPoint: out.append(Element(type: e.type, end: e.points[2], controls: [e.points[0], e.points[1]]))
        default: break
        }
    }
    return out
}

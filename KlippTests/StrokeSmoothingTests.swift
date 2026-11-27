import CoreGraphics
import Testing
@testable import Klipp

struct StrokeSmoothingTests {
    @Test func lazyBrushIgnoresJitterInsideRadius() {
        let jitter = [CGPoint(x: 0, y: 0), CGPoint(x: 3, y: 1), CGPoint(x: -2, y: 2), CGPoint(x: 1, y: -3)]
        let out = StrokeSmoothing.lazyBrush(jitter, radius: 10)
        #expect(out == [CGPoint(x: 0, y: 0), CGPoint(x: 1, y: -3)])
    }

    @Test func lazyBrushTrailsByRadius() {
        let out = StrokeSmoothing.lazyBrush([CGPoint(x: 0, y: 0), CGPoint(x: 30, y: 0)], radius: 10)
        #expect(out == [CGPoint(x: 0, y: 0), CGPoint(x: 20, y: 0), CGPoint(x: 30, y: 0)])
    }

    @Test func exponentialWithAlphaOneIsIdentity() {
        let pts = [CGPoint(x: 0, y: 0), CGPoint(x: 5, y: 7), CGPoint(x: 9, y: 2)]
        #expect(StrokeSmoothing.exponential(pts, alpha: 1) == pts)
    }

    @Test func simplifyDropsCollinearPoints() {
        let line = (0...10).map { CGPoint(x: CGFloat($0), y: 0) }
        #expect(StrokeSmoothing.simplify(line, epsilon: 0.5) == [line.first!, line.last!])
    }

    @Test func simplifyKeepsRealCorner() {
        let corner = [CGPoint(x: 0, y: 0), CGPoint(x: 10, y: 0), CGPoint(x: 10, y: 10)]
        #expect(StrokeSmoothing.simplify(corner, epsilon: 1) == corner)
    }

    @Test func catmullRomPassesThroughEndpoints() {
        let pts = [CGPoint(x: 0, y: 0), CGPoint(x: 10, y: 5), CGPoint(x: 20, y: 0), CGPoint(x: 30, y: 5)]
        let path = StrokeSmoothing.catmullRomPath(pts)
        #expect(path.currentPoint == pts.last!)
        #expect(path.boundingBox.minX == 0 && path.boundingBox.maxX == 30)
    }
}

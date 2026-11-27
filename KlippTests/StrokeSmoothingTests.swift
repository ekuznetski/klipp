import CoreGraphics
import Testing
@testable import Klipp

struct StrokeSmoothingTests {
    @Test func exponentialWithAlphaOneIsIdentity() {
        let pts = [CGPoint(x: 0, y: 0), CGPoint(x: 5, y: 7), CGPoint(x: 9, y: 2)]
        #expect(StrokeSmoothing.exponential(pts, alpha: 1) == pts)
    }

    @Test func catmullRomPassesThroughEndpoints() {
        let pts = [CGPoint(x: 0, y: 0), CGPoint(x: 10, y: 5), CGPoint(x: 20, y: 0), CGPoint(x: 30, y: 5)]
        let path = StrokeSmoothing.catmullRomPath(pts)
        #expect(path.currentPoint == pts.last!)
        #expect(path.boundingBox.minX == 0 && path.boundingBox.maxX == 30)
    }

    @Test func everyPenStyleDrawsInsideTheStrokeArea() {
        let pts = (0...20).map { CGPoint(x: CGFloat($0) * 5, y: CGFloat($0 % 3) * 4) }
        for style in PenStyle.allCases {
            let (path, _) = PenRenderer.path(pts, style: style, strength: PenStyle.defaultStrength,
                                             width: 4, isComplete: true)
            let box = path.boundingBox
            #expect(!box.isEmpty)
            #expect(box.minX >= -8 && box.maxX <= 108, "style \(style)")
        }
    }

    @Test func smoothStyleStrokesAndFreehandStylesFill() {
        let pts = [CGPoint(x: 0, y: 0), CGPoint(x: 10, y: 10), CGPoint(x: 20, y: 0)]
        if case .stroke(let w) = PenRenderer.path(pts, style: .smooth, strength: 0.3, width: 4, isComplete: true).1 {
            #expect(w == 4)
        } else { Issue.record("smooth must stroke") }
        if case .stroke = PenRenderer.path(pts, style: .ink, strength: 0.3, width: 4, isComplete: true).1 {
            Issue.record("ink must fill")
        }
    }
}

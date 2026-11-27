import CoreGraphics
import Foundation
import Testing
@testable import KlippCore

struct ShapeRecognizerTests {
    private func wobble(_ i: Int) -> CGFloat { CGFloat((i * 7) % 5) - 2 }

    @Test func aHandDrawnSquareBecomesARectangle() {
        var pts: [CGPoint] = []
        for i in 0..<20 { pts.append(CGPoint(x: CGFloat(i) * 10, y: wobble(i))) }
        for i in 0..<20 { pts.append(CGPoint(x: 200 + wobble(i), y: CGFloat(i) * 10)) }
        for i in 0..<20 { pts.append(CGPoint(x: 200 - CGFloat(i) * 10, y: 200 + wobble(i))) }
        for i in 0...20 { pts.append(CGPoint(x: wobble(i), y: 200 - CGFloat(i) * 10)) }
        guard case .rectangle(let r)? = ShapeRecognizer.recognize(pts) else { Issue.record("not a rectangle"); return }
        #expect(abs(r.width - 200) < 8 && abs(r.height - 200) < 8)
    }

    @Test func aHandDrawnOvalBecomesAnEllipse() {
        let pts = (0...64).map { i -> CGPoint in
            let a = Double(i) / 64 * 2 * .pi
            return CGPoint(x: 150 * cos(a) + wobble(i), y: 80 * sin(a) + wobble(i + 2))
        }
        guard case .ellipse(let r)? = ShapeRecognizer.recognize(pts) else { Issue.record("not an ellipse"); return }
        #expect(abs(r.width - 300) < 10 && abs(r.height - 160) < 10)
    }

    @Test func anOpenOrSquiggleStrokeIsNotAShape() {
        let zigzag = (0..<40).map { CGPoint(x: CGFloat($0) * 10, y: $0 % 2 == 0 ? 0 : 60) }
        #expect(ShapeRecognizer.recognize(zigzag) == nil)
        let corner = (0..<20).map { CGPoint(x: CGFloat($0) * 10, y: 0) } + (0..<20).map { CGPoint(x: 200, y: CGFloat($0) * 10) }
        #expect(ShapeRecognizer.recognize(corner) == nil)
    }
}

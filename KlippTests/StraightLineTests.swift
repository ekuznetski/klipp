import CoreGraphics
import Foundation
import Testing
@testable import KlippCore

struct StraightLineTests {
    @Test func pointsAreEvenAndIncludeBothEnds() {
        let pts = StraightLine.points(from: .zero, to: CGPoint(x: 100, y: 0), spacing: 10)
        #expect(pts.first == .zero && pts.last == CGPoint(x: 100, y: 0))
        #expect(pts.count == 11)
        #expect(pts.allSatisfy { $0.y == 0 })
    }

    @Test func aZeroLengthLineIsTwoPoints() {
        #expect(StraightLine.points(from: CGPoint(x: 5, y: 5), to: CGPoint(x: 5, y: 5), spacing: 4).count == 2)
    }

    @Test func snapRoundsTheAngleToFifteenDegreesAndKeepsLength() {
        let e = StraightLine.end(from: .zero, to: CGPoint(x: 100, y: 7), snap: true)
        #expect(abs(e.y) < 0.0001 && abs(e.x - hypot(100, 7)) < 0.0001, "4 degrees snaps to horizontal")
        let d = StraightLine.end(from: .zero, to: CGPoint(x: 100, y: 95), snap: true)
        #expect(abs(d.x - d.y) < 0.0001, "about 44 degrees snaps to the diagonal")
    }

    @Test func withoutSnapTheEndIsTheCursor() {
        #expect(StraightLine.end(from: .zero, to: CGPoint(x: 13, y: 7), snap: false) == CGPoint(x: 13, y: 7))
    }

    private let tol: (CGFloat) -> CGFloat = { max(6, $0 * 0.08) }

    @Test func aRoughlyStraightStrokeIsStraightFromItsStart() {
        let pts = (0...50).map { CGPoint(x: CGFloat($0) * 6, y: CGFloat($0 % 3)) }
        #expect(StraightLine.straightTailStart(pts, tolerance: tol) == 0)
    }

    @Test func aComplexStrokeStraightensOnlyAfterItsLastTurn() {
        // Right 200, then down 150: the last stretch starts at the corner.
        let right = (0...20).map { CGPoint(x: CGFloat($0) * 10, y: 0) }
        let down = (1...15).map { CGPoint(x: 200, y: CGFloat($0) * 10) }
        let pts = right + down
        let k = StraightLine.straightTailStart(pts, tolerance: tol)
        #expect(k >= 18 && k <= 21, "starts near the corner, got \(k)")
    }

    @Test func aLoopIsNotStraight() {
        let loop = (0...60).map { i -> CGPoint in let a = Double(i) / 60 * 2 * .pi; return CGPoint(x: 100 * cos(a), y: 100 * sin(a)) }
        #expect(StraightLine.straightTailStart(loop, tolerance: tol) > 40)
    }
}

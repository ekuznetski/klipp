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
}

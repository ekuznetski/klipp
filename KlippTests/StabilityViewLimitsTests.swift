import CoreGraphics
import Foundation
import Testing
@testable import KlippCore

struct StabilityViewLimitsTests {
    private let doc = CGRect(x: 0, y: 0, width: 1000, height: 800)
    private let specials: [CGFloat] = [.infinity, -.infinity, .nan, .greatestFiniteMagnitude, -.greatestFiniteMagnitude, 0, -1, 1e12]

    @Test func nonFiniteOriginsGiveAFiniteRectOnTheDocument() {
        for x in specials {
            for y in specials {
                let r = ViewLimits.constrain(CGRect(x: x, y: y, width: 400, height: 300), document: doc)
                #expect(r.allFinite, "origin (\(x), \(y))")
                #expect(r.minX >= doc.minX && r.maxX <= doc.maxX && r.minY >= doc.minY && r.maxY <= doc.maxY)
                #expect(r.width == 400 && r.height == 300)
            }
        }
    }

    @Test func aRectAlreadyWithinLimitsIsReturnedUnchanged() {
        for r in [CGRect(x: 0, y: 0, width: 400, height: 300), CGRect(x: 600, y: 500, width: 400, height: 300),
                  CGRect(x: 123.5, y: 77.25, width: 10, height: 10)] {
            #expect(ViewLimits.constrain(r, document: doc) == r)
        }
    }

    @Test func aViewLargerThanTheDocumentMayPutTheDocumentAnywhereInside() {
        let big = CGSize(width: 1600, height: 1200)
        // Document inside the view: origin from (maxX - width) to minX.
        for ox in stride(from: CGFloat(-600), through: 0, by: 100) {
            let oy = ox / 3 * 2 // within -400...0
            let r = ViewLimits.constrain(CGRect(origin: CGPoint(x: ox, y: oy), size: big), document: doc)
            #expect(r == CGRect(origin: CGPoint(x: ox, y: oy), size: big))
        }
        let far = ViewLimits.constrain(CGRect(x: 5000, y: -5000, width: big.width, height: big.height), document: doc)
        #expect(far.allFinite && far.minX == 0 && far.minY == -400)
        for x in specials {
            #expect(ViewLimits.constrain(CGRect(x: x, y: x, width: big.width, height: big.height), document: doc).allFinite)
        }
    }

    @Test func anExactFitHasOnePossibleOrigin() {
        for x in [-500, 0, 500, CGFloat.infinity, -CGFloat.infinity, CGFloat.nan] as [CGFloat] {
            let r = ViewLimits.constrain(CGRect(x: x, y: x, width: doc.width, height: doc.height), document: doc)
            #expect(r == doc)
        }
    }

    @Test func aZeroSizeDocumentStaysFinite() {
        let empty = CGRect(x: 10, y: 20, width: 0, height: 0)
        for x in specials {
            let r = ViewLimits.constrain(CGRect(x: x, y: x, width: 100, height: 50), document: empty)
            #expect(r.allFinite)
        }
        let zeroView = ViewLimits.constrain(CGRect(x: CGFloat.nan, y: CGFloat.infinity, width: 0, height: 0), document: empty)
        #expect(zeroView.allFinite && zeroView.origin == CGPoint(x: 10, y: 20))
        #expect(ViewLimits.constrain(.zero, document: .zero) == .zero)
    }

    @Test func documentsAwayFromTheOriginAndNegativeOnesStayFinite() {
        for d in [CGRect(x: -5000, y: -5000, width: 300, height: 200), CGRect(x: 1e9, y: -1e9, width: 50, height: 50),
                  CGRect(x: 0, y: 0, width: 1e7, height: 1e7)] {
            for x in specials {
                let r = ViewLimits.constrain(CGRect(x: x, y: -x, width: 640, height: 480), document: d)
                #expect(r.allFinite, "document \(d), origin \(x)")
            }
        }
    }

    @Test func randomRectsAlwaysEndFiniteAndIdempotent() {
        var g = SeededGenerator(seed: 42)
        for _ in 0..<2000 {
            let d = CGRect(x: CGFloat.random(in: -1000...1000, using: &g), y: CGFloat.random(in: -1000...1000, using: &g),
                           width: CGFloat.random(in: 0...3000, using: &g), height: CGFloat.random(in: 0...3000, using: &g))
            let p = CGRect(x: CGFloat.random(in: -1e5...1e5, using: &g), y: CGFloat.random(in: -1e5...1e5, using: &g),
                           width: CGFloat.random(in: 0...3000, using: &g), height: CGFloat.random(in: 0...3000, using: &g))
            let once = ViewLimits.constrain(p, document: d)
            #expect(once.allFinite)
            #expect(ViewLimits.constrain(once, document: d) == once)
        }
    }
}

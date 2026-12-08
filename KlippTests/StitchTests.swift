import CoreGraphics
import Foundation
import Testing
@testable import KlippCore

struct StitchTests {
    private func solid(_ w: Int, _ h: Int, _ r: CGFloat) -> CGImage {
        let ctx = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: 0,
                            space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        ctx.setFillColor(CGColor(srgbRed: r, green: 0, blue: 0, alpha: 1))
        ctx.fill(CGRect(x: 0, y: 0, width: w, height: h))
        return ctx.makeImage()!
    }
    private let white = CGColor(srgbRed: 1, green: 1, blue: 1, alpha: 1)

    @Test func verticalStacksFirstOnTopWithGapsAndCentresNarrowOnes() {
        let out = Stitch.join([solid(100, 40, 1), solid(60, 20, 0)], direction: .vertical, gap: 10, background: white)!
        #expect(out.width == 100 && out.height == 70)
        #expect(RGBA.pixel(out, at: CGPoint(x: 50, y: 5)) == RGBA(1, 0, 0))   // first image on top
        #expect(RGBA.pixel(out, at: CGPoint(x: 50, y: 45)) == RGBA(1, 1, 1))  // the gap
        #expect(RGBA.pixel(out, at: CGPoint(x: 50, y: 60)) == RGBA(0, 0, 0))  // second, centred
        #expect(RGBA.pixel(out, at: CGPoint(x: 5, y: 60)) == RGBA(1, 1, 1))   // beside the narrower one
    }

    @Test func horizontalPlacesLeftToRight() {
        let out = Stitch.join([solid(30, 50, 1), solid(20, 10, 0)], direction: .horizontal, gap: 4, background: white)!
        #expect(out.width == 54 && out.height == 50)
        #expect(RGBA.pixel(out, at: CGPoint(x: 10, y: 25)) == RGBA(1, 0, 0))
        #expect(RGBA.pixel(out, at: CGPoint(x: 44, y: 25)) == RGBA(0, 0, 0))
        #expect(RGBA.pixel(out, at: CGPoint(x: 44, y: 5)) == RGBA(1, 1, 1))
    }

    @Test func nothingToJoinOrTooLargeGivesNil() {
        #expect(Stitch.join([], direction: .vertical, gap: 0, background: white) == nil)
        #expect(Stitch.join([solid(10, 10, 1), solid(10, 10, 1)], direction: .vertical, gap: 0, background: white, maxSide: 15) == nil)
    }

    @Test func gapsOfferedIncludeNoneAndTheDefault() {
        #expect(Stitch.gaps.first == 0)
        #expect(Stitch.gaps.contains(Stitch.defaultGap))
        #expect(Stitch.gaps == Stitch.gaps.sorted())
    }

    @Test func noGapPutsTheImagesEdgeToEdge() {
        let out = Stitch.join([solid(30, 50, 1), solid(20, 50, 0)], direction: .horizontal, gap: 0, background: white)!
        #expect(out.width == 50)
    }

    // Three parts 100, 50 and 80 px tall, 24 px apart: they start at 0, 124 and 198.
    private let info = Stitch.Info(direction: .vertical, gap: 24, lengths: [100, 50, 80])
    private func box(_ y: CGFloat) -> Annotation {
        Annotation(kind: .rectangle(CGRect(x: 10, y: y, width: 20, height: 10)), color: RGBA(1, 0, 0), size: .medium)
    }
    private func y(_ a: Annotation) -> CGFloat? {
        if case .rectangle(let r) = a.kind { r.minY } else { nil }
    }

    @Test func partsStartAfterTheLengthsAndGaps() {
        #expect(info.starts(gap: 24) == [0, 124, 198])
        #expect(info.starts(gap: 0) == [0, 100, 150])
    }

    @Test func shapesMoveWithThePartTheirCentreIsOn() {
        let doc = AnnotationDocument(scale: 2, shapes: [box(40), box(130), box(110), box(210)])
        let out = Stitch.regap(doc, info: info, to: 48, bounds: { a in
            if case .rectangle(let r) = a.kind { r } else { .zero }
        })
        // First part stays; a box in the gap under the first part stays with it; the second
        // part moves by one gap step, the third by two.
        #expect(out.shapes.map(y) == [40, 154, 110, 258])
    }

    @Test func horizontalMovesAlongX() {
        let side = Stitch.Info(direction: .horizontal, gap: 12, lengths: [100, 100])
        let doc = AnnotationDocument(scale: 2, shapes: [Annotation(kind: .counter(center: CGPoint(x: 150, y: 5), number: 1),
                                                                   color: RGBA(1, 0, 0), size: .medium)])
        let out = Stitch.regap(doc, info: side, to: 0, bounds: { _ in CGRect(x: 145, y: 0, width: 10, height: 10) })
        #expect(out.shapes.first?.kind == .counter(center: CGPoint(x: 138, y: 5), number: 1))
    }

    @Test func cropEdgesFollowTheirParts() {
        // From inside the first part to the bottom of the third.
        let doc = AnnotationDocument(scale: 2, crop: CGRect(x: 0, y: 20, width: 100, height: 258))
        let out = Stitch.regap(doc, info: info, to: 0, bounds: { _ in .zero })
        #expect(out.crop == CGRect(x: 0, y: 20, width: 100, height: 210))
    }

    @Test func infoRoundTripsAsJSON() throws {
        let data = try JSONEncoder().encode(info)
        #expect(try JSONDecoder().decode(Stitch.Info.self, from: data) == info)
    }
}

import CoreGraphics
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
}

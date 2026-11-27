import CoreGraphics
import Foundation
import Testing
@testable import KlippCore

struct CropGeometryTests {
    private let canvas = CGRect(x: 0, y: 0, width: 200, height: 120)

    @Test func clampingKeepsTheCropInsideTheCanvas() {
        let r = CropGeometry.clamped(CGRect(x: -30, y: 10, width: 100, height: 500), to: canvas, scale: 2)
        #expect(r == CGRect(x: 0, y: 10, width: 70, height: 110))
    }

    @Test func clampingStandardizesAFlippedRect() {
        let r = CropGeometry.clamped(CGRect(x: 60, y: 50, width: -40, height: -30), to: canvas, scale: 2)
        #expect(r == CGRect(x: 20, y: 20, width: 40, height: 30))
    }

    @Test func tooSmallOrOutsideCropsAreRejected() {
        #expect(CropGeometry.clamped(CGRect(x: 10, y: 10, width: 7, height: 50), to: canvas, scale: 2) == nil)
        #expect(CropGeometry.clamped(CGRect(x: 10, y: 10, width: 8, height: 8), to: canvas, scale: 2) != nil)
        #expect(CropGeometry.clamped(CGRect(x: 300, y: 300, width: 50, height: 50), to: canvas, scale: 2) == nil)
        // The minimum is in points, so it grows with the scale.
        #expect(CropGeometry.clamped(CGRect(x: 10, y: 10, width: 8, height: 8), to: canvas, scale: 3) == nil)
    }

    @Test func outputSizeFollowsTheCropOrTheWholeCanvas() {
        #expect(CropGeometry.outputSize(nil, in: canvas) == CGSize(width: 200, height: 120))
        #expect(CropGeometry.outputSize(CGRect(x: 10, y: 20, width: 50, height: 30), in: canvas) == CGSize(width: 50, height: 30))
        #expect(CropGeometry.outputSize(CGRect(x: 150, y: 0, width: 100, height: 50), in: canvas) == CGSize(width: 50, height: 50))
        #expect(CropGeometry.outputSize(CGRect(x: 500, y: 500, width: 10, height: 10), in: canvas) == canvas.size)
        #expect(CropGeometry.outputSize(.zero, in: canvas) == canvas.size)
    }

    @Test func renderedImageHasTheComputedSize() {
        let ctx = CGContext(data: nil, width: 200, height: 120, bitsPerComponent: 8, bytesPerRow: 0,
                            space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue)!
        let image = ctx.makeImage()!
        let crop = CGRect(x: 10, y: 20, width: 50, height: 30)
        let out = AnnotationRenderer(scale: 2).flatten([], original: image, crop: crop)!
        #expect(CGSize(width: out.width, height: out.height) == CropGeometry.outputSize(crop, in: canvas))
    }

    @Test func documentRoundTripsTheCropAndOldDocumentsHaveNone() throws {
        let doc = AnnotationDocument(scale: 2, shapes: [], crop: CGRect(x: 1, y: 2, width: 30, height: 40))
        let back = try AnnotationDocument.decode(doc.encoded(), fallbackScale: 1)
        #expect(back == doc && back.version == AnnotationDocument.currentVersion)
        let old = try AnnotationDocument.decode(Data(#"{"version":1,"scale":2,"shapes":[]}"#.utf8), fallbackScale: 1)
        #expect(old.crop == nil && old.scale == 2)
        let cleared = try AnnotationDocument.decode(AnnotationDocument(scale: 2).encoded(), fallbackScale: 1)
        #expect(cleared.crop == nil)
    }
}

import CoreGraphics
import Foundation
import Testing
@testable import KlippCore

struct RedactModeTests {
    private let rect = CGRect(x: 8, y: 8, width: 16, height: 16)

    @Test func hideShapesRoundTripAndOlderDocumentsReadAsPixelate() throws {
        // A document written before the solid mode holds only pixelate shapes; they stay pixelate.
        let old = Annotation(kind: .pixelate(rect), color: RGBA(1, 0, 0), size: .medium)
        let data = try AnnotationDocument(scale: 2, shapes: [old]).encoded()
        let doc = try AnnotationDocument.decode(data, fallbackScale: 2)
        #expect(doc.shapes.first?.redactMode == .pixelate)
        let solid = Annotation(kind: .solid(rect), color: RGBA(1, 0, 0), size: .medium)
        let back = try JSONDecoder().decode(Annotation.self, from: JSONEncoder().encode(solid))
        #expect(back.redactMode == .solid)
        #expect(Annotation(kind: .rectangle(rect), color: RGBA(1, 0, 0), size: .medium).redactMode == nil)
    }

    @Test func switchingModeKeepsTheRectAndLeavesOtherShapesAlone() {
        let px = Annotation(kind: .pixelate(rect), color: RGBA(0, 0, 1), size: .large)
        let solid = px.with(redactMode: .solid)
        #expect(solid.kind == .solid(rect) && solid.id == px.id && solid.color == px.color)
        #expect(solid.with(redactMode: .pixelate).kind == .pixelate(rect))
        let box = Annotation(kind: .rectangle(rect), color: RGBA(0, 0, 1), size: .large)
        #expect(box.with(redactMode: .solid) == box)
    }

    @Test func solidRenderCoversTheRectWithOpaquePixels() throws {
        let ctx = CGContext(data: nil, width: 64, height: 64, bitsPerComponent: 8, bytesPerRow: 0,
                            space: CGColorSpace(name: CGColorSpace.sRGB)!,
                            bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue)!
        ctx.setFillColor(CGColor(gray: 1, alpha: 1)); ctx.fill(CGRect(x: 0, y: 0, width: 64, height: 64))
        let white = ctx.makeImage()!
        let a = Annotation(kind: .solid(rect), color: RGBA(0, 0, 0), size: .medium)
        let out = try #require(AnnotationRenderer(scale: 2).flatten([a], original: white))
        let data = try #require(out.dataProvider?.data as Data?)
        func px(_ x: Int, _ y: Int) -> [UInt8] { let i = y * out.bytesPerRow + x * 4; return Array(data[i..<i + 4]) }
        // Shapes are in image pixels: the rect covers 8..<24. Every pixel inside is opaque black, outside stays white.
        for (x, y) in [(8, 8), (23, 23), (16, 16), (8, 23), (23, 8)] { #expect(px(x, y) == [0, 0, 0, 255], "\(x),\(y)") }
        #expect(px(40, 40) == [255, 255, 255, 255])
        #expect(px(30, 16) == [255, 255, 255, 255])
    }
}

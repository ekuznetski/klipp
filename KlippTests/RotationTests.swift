import CoreGraphics
import Foundation
import Testing
@testable import KlippCore

struct RotationTests {
    private let renderer = AnnotationRenderer(scale: 2)
    private let red = RGBA(1, 0, 0)

    private func close(_ a: CGPoint, _ b: CGPoint) -> Bool { hypot(a.x - b.x, a.y - b.y) < 1e-6 }

    /// Left half black, right half white.
    private func split(_ w: Int = 200, _ h: Int = 120) -> CGImage {
        let ctx = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: 0,
                            space: CGColorSpace(name: CGColorSpace.sRGB)!,
                            bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue)!
        ctx.setFillColor(CGColor(gray: 0, alpha: 1))
        ctx.fill(CGRect(x: 0, y: 0, width: w / 2, height: h))
        ctx.setFillColor(CGColor(gray: 1, alpha: 1))
        ctx.fill(CGRect(x: w / 2, y: 0, width: w / 2, height: h))
        return ctx.makeImage()!
    }

    /// RGB of a pixel, (x, y) with y measured from the top.
    private func pixel(_ image: CGImage, _ x: Int, _ y: Int) -> (r: Int, g: Int, b: Int) {
        let ctx = CGContext(data: nil, width: 1, height: 1, bitsPerComponent: 8, bytesPerRow: 4,
                            space: CGColorSpace(name: CGColorSpace.sRGB)!,
                            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        ctx.draw(image, in: CGRect(x: -x, y: -(image.height - 1 - y), width: image.width, height: image.height))
        let p = ctx.data!.assumingMemoryBound(to: UInt8.self)
        return (Int(p[0]), Int(p[1]), Int(p[2]))
    }

    @Test func arrowTurnsAboutItsMiddleKeepingLengthAndBend() {
        var a = Annotation(kind: .arrow(from: CGPoint(x: 0, y: 0), to: CGPoint(x: 100, y: 0)), color: red, size: .medium)
        a.bend = 0.3
        let turned = a.rotated(by: .pi / 2, about: CGPoint(x: 50, y: 0))
        guard case .arrow(let f, let t) = turned.kind else { Issue.record("not an arrow"); return }
        // Clockwise on screen (y down): the start goes up, the end goes down.
        #expect(close(f, CGPoint(x: 50, y: -50)))
        #expect(close(t, CGPoint(x: 50, y: 50)))
        #expect(turned.bend == 0.3)
        #expect(turned.rotation == nil)
    }

    @Test func rectangleKeepsItsRectAndStoresTheTurn() {
        let r = CGRect(x: 10, y: 20, width: 80, height: 40)
        let a = Annotation(kind: .rectangle(r), color: red, size: .medium)
        let turned = a.rotated(by: 0.4, about: CGPoint(x: r.midX, y: r.midY))
        #expect(turned.kind == .rectangle(r))
        #expect(abs((turned.rotation ?? 0) - 0.4) < 1e-9)
        // Turning back to upright stores nothing, so the document reads as before.
        #expect(turned.rotated(by: -0.4, about: CGPoint(x: r.midX, y: r.midY)).rotation == nil)
        // A full turn wraps instead of growing.
        let many = (0..<20).reduce(a) { s, _ in s.rotated(by: .pi / 4, about: CGPoint(x: r.midX, y: r.midY)) }
        #expect(abs(many.rotation ?? 0) <= .pi + 1e-9)
    }

    @Test func oldDocumentsWithoutRotationDecodeUpright() throws {
        let a = Annotation(kind: .solid(CGRect(x: 0, y: 0, width: 10, height: 10)), color: red, size: .medium)
        let json = String(data: try JSONEncoder().encode(a), encoding: .utf8)!
        #expect(!json.contains("rotation"))
        #expect(try JSONDecoder().decode(Annotation.self, from: Data(json.utf8)).rotation == nil)
        let turned = a.rotated(by: 1, about: CGPoint(x: 5, y: 5))
        #expect(try JSONDecoder().decode(Annotation.self, from: JSONEncoder().encode(turned)) == turned)
    }

    @Test func textTurnsItsOriginAndTailAboutTheCentreGiven() {
        var a = Annotation(kind: .text(origin: CGPoint(x: 10, y: 0), string: "hi"), color: red, size: .medium)
        a.tail = CGPoint(x: 0, y: 20)
        let turned = a.rotated(by: .pi, about: .zero)
        guard case .text(let o, _) = turned.kind else { Issue.record("not a text"); return }
        #expect(close(o, CGPoint(x: -10, y: 0)))
        #expect(close(turned.tail!, CGPoint(x: 0, y: -20)))
        #expect(abs(abs(turned.rotation ?? 0) - .pi) < 1e-9)
    }

    @Test func turnedFillIsDrawnAlongItsTurnedSides() {
        // A bar 100 wide and 10 high round (100, 60), turned a quarter: it stands upright.
        var a = Annotation(kind: .solid(CGRect(x: 50, y: 55, width: 100, height: 10)), color: red, size: .medium)
        a.rotation = .pi / 2
        let out = renderer.flatten([a], original: split())!
        #expect(pixel(out, 100, 20) == (255, 0, 0))
        #expect(pixel(out, 60, 60) == (0, 0, 0))
        #expect(pixel(out, 140, 60) == (255, 255, 255))
    }

    @Test func turnedShapesAreHitAndBoundedWhereTheyAreDrawn() {
        var a = Annotation(kind: .rectangle(CGRect(x: 50, y: 55, width: 100, height: 10)), color: red, size: .medium)
        a.rotation = .pi / 2
        // The outline's far end is now above the centre, not to its right.
        #expect(renderer.hitTest(a, at: CGPoint(x: 100, y: 10)))
        #expect(!renderer.hitTest(a, at: CGPoint(x: 150, y: 60)))
        let b = renderer.bounds(a)
        #expect(b.width < 30 && b.height > 100)
        #expect(renderer.localBounds(a).width > 100)
    }

    @Test func turnedTextTailStaysWhereItWasDragged() {
        var a = Annotation(kind: .text(origin: CGPoint(x: 40, y: 40), string: "label"), color: red, size: .medium)
        a.rotation = .pi / 3
        a.tail = CGPoint(x: 10, y: 150)
        // The tail tip is in image space, so the bounds reach it whatever the turn.
        #expect(renderer.bounds(a).insetBy(dx: -2, dy: -2).contains(a.tail!))
        let base = renderer.tailBasePoint(a)!
        // The base stays on the background, which is turned about the origin.
        let local = base.applying(renderer.transform(a).inverted())
        #expect(renderer.textBackgroundRect(a)!.insetBy(dx: -0.01, dy: -0.01).contains(local))
    }

    @Test func turnedPixelationLeavesTheImageOutsideItUntouched() {
        // A 40 px square round (100, 60) turned 45 degrees: a diamond. (82, 42) is inside the
        // upright square but outside the diamond, on the black half.
        var a = Annotation(kind: .pixelate(CGRect(x: 80, y: 40, width: 40, height: 40)), color: red, size: .medium)
        a.rotation = .pi / 4
        let out = renderer.flatten([a], original: split())!
        #expect(pixel(out, 82, 42) == (0, 0, 0))
        #expect(pixel(out, 160, 60) == (255, 255, 255))
        // Inside, the edge between black and white is averaged into blocks.
        let mid = pixel(out, 100, 60)
        #expect(mid.r > 0 || pixel(out, 99, 60).r > 0)
    }
}

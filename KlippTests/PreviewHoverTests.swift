import CoreGraphics
import QuartzCore
import Testing
@testable import KlippCore

struct PreviewHoverTests {
    @Test func hoverGrowsSlightlyAndExitRestores() {
        #expect(PreviewHover.factor(hovered: true, reduceMotion: false) == PreviewHover.scale)
        #expect(PreviewHover.factor(hovered: false, reduceMotion: false) == 1)
        #expect(PreviewHover.scale > 1 && PreviewHover.scale <= 1.06)
    }

    @Test func reduceMotionKeepsItStill() {
        #expect(PreviewHover.factor(hovered: true, reduceMotion: true) == 1)
    }

    @Test func zoomKeepsTheCentreAndCoversTheCard() {
        let size = CGSize(width: 240, height: 160)
        let t = PreviewHover.transform(factor: PreviewHover.scale)
        let grown = CGRect(x: -size.width / 2, y: -size.height / 2, width: size.width, height: size.height).applying(CGAffineTransform(a: t.m11, b: t.m12, c: t.m21, d: t.m22, tx: t.m41, ty: t.m42))
        #expect(grown.minX < -size.width / 2 && grown.minY < -size.height / 2 && grown.maxX > size.width / 2 && grown.maxY > size.height / 2)
        #expect(abs(grown.midX) < 0.001 && abs(grown.midY) < 0.001)
    }
}

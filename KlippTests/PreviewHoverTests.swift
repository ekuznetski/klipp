import CoreGraphics
import QuartzCore
import Testing
@testable import KlippCore

struct PreviewHoverTests {
    @Test func hoverGrowsSlightlyAndExitRestores() {
        #expect(PreviewHover.factor(hovered: true, reduceMotion: false) == PreviewHover.scale)
        #expect(PreviewHover.factor(hovered: false, reduceMotion: false) == 1)
        #expect(PreviewHover.scale > 1 && PreviewHover.scale <= 1.04)
    }

    @Test func reduceMotionKeepsItStill() {
        #expect(PreviewHover.factor(hovered: true, reduceMotion: true) == 1)
    }

    @Test func growthStaysInsideTheMargin() {
        let size = CGSize(width: 240, height: 160)
        let t = PreviewHover.transform(factor: PreviewHover.scale, size: size)
        let grown = CGRect(origin: .zero, size: size).applying(CGAffineTransform(a: t.m11, b: t.m12, c: t.m21, d: t.m22, tx: t.m41, ty: t.m42))
        #expect(grown.minX >= -PreviewHover.margin && grown.minY >= -PreviewHover.margin)
        #expect(grown.maxX <= size.width + PreviewHover.margin && grown.maxY <= size.height + PreviewHover.margin)
        #expect(abs(grown.midX - size.width / 2) < 0.001 && abs(grown.midY - size.height / 2) < 0.001)
    }
}

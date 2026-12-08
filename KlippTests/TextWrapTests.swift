import AppKit
import CoreGraphics
import Testing
@testable import KlippCore

/// Texts wrap at the screenshot's right edge, the same way in the finished image and in the field
/// the editor types into.
struct TextWrapTests {
    private let image = CGSize(width: 800, height: 600)
    private var renderer: AnnotationRenderer { AnnotationRenderer(scale: 2, imageSize: image) }

    private func text(_ s: String, at origin: CGPoint) -> Annotation {
        Annotation(kind: .text(origin: origin, string: s), color: RGBA(1, 0, 0), size: .medium)
    }

    private func layout(_ a: Annotation) -> AnnotationRenderer.TextLayout {
        guard case .text(let origin, let string) = a.kind else { fatalError() }
        return renderer.textLayout(string, origin: origin, fontSize: renderer.fontSize(a), maxWidth: renderer.textWrapWidth(a))
    }

    @Test func textStartedOnTheImageRunsPastItsEdge() {
        let a = text("a caption near the right edge of the screenshot", at: CGPoint(x: image.width - 150, y: 40))
        let box = renderer.textBackgroundRect(a)!
        #expect(layout(a).lines.count == 1)
        #expect(box.maxX > image.width)
    }

    @Test func longTextWrapsAtTheCanvasLimit() {
        let a = text(String(repeating: "wrap me please ", count: 60), at: CGPoint(x: 300, y: 40))
        let box = renderer.textBackgroundRect(a)!
        #expect(layout(a).lines.count > 1)
        #expect(box.maxX <= renderer.canvasLimit(imageSize: image).maxX + 0.5)
    }

    @Test func wordWiderThanTheLineIsCutBetweenLetters() {
        let a = text(String(repeating: "W", count: 200), at: CGPoint(x: 100, y: 40))
        let l = layout(a)
        let limit = renderer.textWrapWidth(a)!
        #expect(l.lines.count > 1)
        for line in l.lines { #expect(CGFloat(CTLineGetTypographicBounds(line, nil, nil, nil)) <= limit + 0.5) }
    }

    @Test func typedLineBreaksStay() {
        #expect(layout(text("one\ntwo\n\nfour", at: CGPoint(x: 10, y: 10))).lines.count == 4)
    }

    @Test func shortTextIsNotWrapped() {
        let a = text("Hello", at: CGPoint(x: 10, y: 10))
        let unwrapped = renderer.textLayout("Hello", origin: CGPoint(x: 10, y: 10), fontSize: renderer.fontSize(a))
        #expect(layout(a).frame == unwrapped.frame)
    }

    @Test func textAtTheVeryEdgeKeepsRoomForFourLetters() {
        let a = text("caption", at: CGPoint(x: image.width - 2, y: 10))
        #expect(renderer.textWrapWidth(a)! >= 4 * renderer.fontSize(a))
    }

    @Test func captionBesideTheImageWrapsAtTheCanvasEdge() {
        let a = text("x", at: CGPoint(x: image.width + 50, y: 10))
        let right = renderer.canvasLimit(imageSize: image).maxX
        #expect(abs(renderer.textWrapWidth(a)! - (right - 0.6 * renderer.fontSize(a) - (image.width + 50))) < 0.5)
    }

    @Test func paddingGrowsWithTheLetters() {
        for size in [SizeLevel.small, .medium, .large] {
            let a = Annotation(kind: .text(origin: CGPoint(x: 10, y: 10), string: "Hi"), color: RGBA(1, 0, 0), size: size)
            let inner = layout(a).frame, box = renderer.textBackgroundRect(a)!
            let f = renderer.fontSize(a)
            #expect(abs(inner.minX - box.minX - 0.6 * f) < 0.01)
            #expect(abs(inner.minY - box.minY - 0.35 * f) < 0.01)
        }
        // Medium at scale 1: 12 points at the sides, 7 above and below.
        let medium = AnnotationRenderer(scale: 1).textPaddingX(fontSize: SizeLevel.medium.fontSize)
        #expect(medium == 12)
    }

    @Test func withoutTheImageSizeNothingWraps() {
        let r = AnnotationRenderer(scale: 2)
        #expect(r.textWrapWidth(text("x", at: .zero)) == nil)
    }

    /// The editor's field (NSTextView, set up as CanvasView sets it up) breaks lines where the
    /// renderer does, so the text does not jump when editing ends.
    @MainActor @Test(arguments: [
        "The quick brown fox jumps over the lazy dog and keeps running past the edge of the screenshot",
        "Short words a b c d e f g h i j k l m n o p q r s t u v w x y z a b c d e f g h i j k l m n o p",
        "Supercalifragilisticexpialidocious-and-then-some-more-hyphenated-words-to-push-it-further",
        "Gr\u{00FC}\u{00DF}e aus M\u{00FC}nchen, eine lange Zeile mit Umlauten, die am Rand umbrechen muss, \u{00E4}\u{00F6}\u{00FC}",
        String(repeating: "W", count: 120),
    ])
    func fieldWrapsLikeTheRenderer(_ string: String) {
        let a = text(string, at: CGPoint(x: 500, y: 40))
        let fontSize = renderer.fontSize(a)
        let wrap = renderer.textWrapWidth(a)!
        let tv = NSTextView(frame: CGRect(x: 0, y: 0, width: wrap, height: 100))
        let font = NSFont.systemFont(ofSize: fontSize, weight: .bold)
        let lineHeight = renderer.textLayout(" ", origin: .zero, fontSize: fontSize).frame.height
        let paragraph = NSMutableParagraphStyle()
        paragraph.minimumLineHeight = lineHeight
        paragraph.maximumLineHeight = lineHeight
        tv.isRichText = false
        tv.textContainerInset = .zero
        tv.textContainer?.lineFragmentPadding = 0
        tv.textContainer?.widthTracksTextView = false
        tv.textContainer?.containerSize = CGSize(width: wrap, height: CGFloat.greatestFiniteMagnitude)
        tv.textStorage?.setAttributedString(NSAttributedString(string: string, attributes: [.font: font, .paragraphStyle: paragraph]))
        let manager = tv.layoutManager!
        manager.ensureLayout(for: tv.textContainer!)
        var fieldLines = 0
        var index = 0
        while index < manager.numberOfGlyphs {
            var range = NSRange()
            manager.lineFragmentRect(forGlyphAt: index, effectiveRange: &range)
            fieldLines += 1
            index = NSMaxRange(range)
        }
        #expect(fieldLines == layout(a).lines.count)
    }
}

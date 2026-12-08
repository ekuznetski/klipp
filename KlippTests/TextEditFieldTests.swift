import AppKit
import Testing
@testable import KlippCore

/// The field a text is typed in must always hold the lines the renderer draws the background for.
@MainActor
struct TextEditFieldTests {
    private let renderer = AnnotationRenderer(scale: 2, imageSize: CGSize(width: 1600, height: 1000))

    private func text(_ s: String, x: CGFloat = 900, size: SizeLevel = .medium) -> Annotation {
        Annotation(kind: .text(origin: CGPoint(x: x, y: 100), string: s), color: RGBA(1, 0, 0), size: size)
    }

    private func lines(_ tv: NSTextView, _ a: Annotation) -> Int {
        renderer.textLayout(tv.string, origin: .zero, fontSize: renderer.fontSize(a), maxWidth: renderer.textWrapWidth(a)).lines.count
    }

    private func lineHeight(_ a: Annotation) -> CGFloat {
        renderer.textLayout(" ", origin: .zero, fontSize: renderer.fontSize(a)).frame.height
    }

    private func type(_ s: String, into tv: NSTextView) {
        tv.setSelectedRange(NSRange(location: (tv.string as NSString).length, length: 0))
        tv.insertText(s, replacementRange: tv.selectedRange())
        tv.sizeToFit()
    }

    @Test func fieldGrowsToEveryWrappedLine() throws {
        let a = text("Тут")
        let tv = try #require(TextEditField.make(for: a, renderer: renderer))
        let pieces = [" в оригинале", " есть еще", " Баланс и", " непонятно что это", " и ещё строка текста"]
        for piece in Array(repeating: pieces, count: 6).joined() {
            type(piece, into: tv)
            let n = lines(tv, a)
            #expect(tv.frame.height >= CGFloat(n) * lineHeight(a) - 0.5, "\(n) lines cut off after '\(piece)'")
            #expect(tv.frame.width <= renderer.textWrapWidth(a)! + 0.5)
        }
        #expect(lines(tv, a) > 1)
    }

    @Test func fieldWrapsWhereTheRendererWraps() throws {
        for x: CGFloat in [200, 900, 1300] {
            for size in SizeLevel.allCases {
                let a = text("Тут в оригинале есть еще Баланс и непонятно что это", x: x, size: size)
                let tv = try #require(TextEditField.make(for: a, renderer: renderer))
                let layout = try #require(tv.layoutManager)
                layout.ensureLayout(for: try #require(tv.textContainer))
                var fieldLines = 0
                layout.enumerateLineFragments(forGlyphRange: layout.glyphRange(for: tv.textContainer!)) { _, _, _, _, _ in fieldLines += 1 }
                #expect(fieldLines == lines(tv, a), "x=\(x) size=\(size)")
            }
        }
    }

    @Test func newSizeRestylesTheWholeTextAndRefitsTheField() throws {
        var a = text("Тут в оригинале есть еще Баланс")
        let tv = try #require(TextEditField.make(for: a, renderer: renderer))
        tv.selectAll(nil)
        a.size = .large
        TextEditField.style(tv, as: a, renderer: renderer)
        let font = try #require(tv.textStorage?.attribute(.font, at: 0, effectiveRange: nil) as? NSFont)
        #expect(font.pointSize == renderer.fontSize(a))
        #expect(tv.frame.height >= CGFloat(lines(tv, a)) * lineHeight(a) - 0.5)
        a.size = .small
        TextEditField.style(tv, as: a, renderer: renderer)
        #expect(tv.frame.height <= CGFloat(lines(tv, a)) * lineHeight(a) + 0.5)
    }

    @Test func fieldUsesTextKit1() throws {
        let tv = try #require(TextEditField.make(for: text("x"), renderer: renderer))
        #expect(tv.textLayoutManager == nil)
    }
}

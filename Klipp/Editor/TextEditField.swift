import AppKit
import KlippCore

/// The field a text annotation is typed in: transparent over the background the renderer draws,
/// with the renderer's font, line height and wrap width, so the lines do not move when typing ends.
/// Also compiled into the tests.
@MainActor
enum TextEditField {
    /// A field for `a`, sized to its text. TextKit 1: with TextKit 2 (the default) `sizeToFit` does
    /// not grow the field, so a wrapped second line was cut off below the first.
    static func make(for a: Annotation, renderer: AnnotationRenderer) -> NSTextView? {
        guard case .text(let origin, let string) = a.kind else { return nil }
        let tv = NSTextView(usingTextLayoutManager: false)
        tv.frame = CGRect(origin: origin, size: CGSize(width: max(200, renderer.bounds(a).width + 40),
                                                       height: renderer.bounds(a).height))
        tv.drawsBackground = false
        tv.isRichText = false
        tv.string = string
        tv.textContainerInset = .zero
        tv.textContainer?.lineFragmentPadding = 0
        tv.isHorizontallyResizable = true
        tv.isVerticallyResizable = true
        tv.textContainer?.widthTracksTextView = false
        style(tv, as: a, renderer: renderer)
        // The field grows with the text up to the wrap width, so a click beside a short text still
        // lands on the canvas and ends editing.
        tv.sizeToFit()
        return tv
    }

    /// Font, colour, line height and wrap width of the field, from the text annotation `a`. Applies to
    /// all the text already typed, so a size or colour picked while typing shows at once.
    static func style(_ tv: NSTextView, as a: Annotation, renderer: AnnotationRenderer) {
        let font = NSFont.systemFont(ofSize: renderer.fontSize(a), weight: .bold)
        let ink = NSColor(cgColor: renderer.textInk(a).cgColor) ?? .white
        // Same line height as the renderer, so lines do not shift when editing ends.
        let line = renderer.textLayout(" ", origin: .zero, fontSize: renderer.fontSize(a)).frame.height
        let paragraph = NSMutableParagraphStyle()
        paragraph.minimumLineHeight = line
        paragraph.maximumLineHeight = line
        let attributes: [NSAttributedString.Key: Any] = [.font: font, .foregroundColor: ink, .paragraphStyle: paragraph]
        tv.textStorage?.setAttributes(attributes, range: NSRange(location: 0, length: tv.textStorage?.length ?? 0))
        tv.font = font
        tv.textColor = ink
        tv.insertionPointColor = ink
        tv.defaultParagraphStyle = paragraph
        tv.typingAttributes = attributes
        // Lines wrap where the renderer wraps them; the wrap width depends on the font size.
        let wrap = renderer.textWrapWidth(a) ?? CGFloat.greatestFiniteMagnitude
        // At least one letter wide, so the caret of an empty field shows.
        tv.minSize = CGSize(width: renderer.fontSize(a), height: line)
        tv.maxSize = CGSize(width: wrap, height: CGFloat.greatestFiniteMagnitude)
        tv.textContainer?.containerSize = CGSize(width: wrap, height: CGFloat.greatestFiniteMagnitude)
        tv.sizeToFit()
    }
}

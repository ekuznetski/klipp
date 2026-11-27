import CoreGraphics
import CoreText
import Foundation
import Testing
@testable import KlippCore

struct TextRecognizerTests {
    private func image(lines: [String]) -> CGImage {
        let w = 900, h = 120 * lines.count + 40
        let ctx = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: 0,
                            space: CGColorSpace(name: CGColorSpace.sRGB)!,
                            bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue)!
        ctx.setFillColor(CGColor(gray: 1, alpha: 1))
        ctx.fill(CGRect(x: 0, y: 0, width: w, height: h))
        let font = CTFontCreateWithName("Helvetica" as CFString, 64, nil)
        for (i, text) in lines.enumerated() {
            let line = CTLineCreateWithAttributedString(NSAttributedString(string: text, attributes: [
                NSAttributedString.Key(kCTFontAttributeName as String): font,
                NSAttributedString.Key(kCTForegroundColorAttributeName as String): CGColor(gray: 0, alpha: 1)]))
            ctx.textPosition = CGPoint(x: 30, y: CGFloat(h - 100 - 120 * i))
            CTLineDraw(line, ctx)
        }
        return ctx.makeImage()!
    }

    @Test func recognisesLinesTopToBottom() throws {
        let text = try TextRecognizer.recognize(image(lines: ["Hello Klipp", "Second line 42"]))
        let lines = text.components(separatedBy: "\n")
        #expect(lines.count == 2)
        #expect(lines.first?.contains("Hello") == true)
        #expect(lines.last?.contains("42") == true)
    }

    @Test func regionLimitsTheText() throws {
        let img = image(lines: ["Top words", "Bottom words"])
        let text = try TextRecognizer.recognize(img, region: CGRect(x: 0, y: 0, width: img.width, height: 140))
        #expect(text.contains("Top") && !text.contains("Bottom"))
    }
}

import CoreGraphics
import CoreText
import Foundation

/// Draws annotations and answers geometry questions about them. Contexts are in image pixels with
/// the origin at the top-left (y down): the canvas view is flipped and `flatten` sets this up.
public struct AnnotationRenderer: Sendable {
    public let scale: CGFloat

    public init(scale: Double) { self.scale = CGFloat(scale) }

    // MARK: Metrics (pixels)

    public func lineWidth(_ a: Annotation) -> CGFloat { a.size.lineWidth * scale }
    public func fontSize(_ a: Annotation) -> CGFloat { a.size.fontSize * scale }
    var cornerRadius: CGFloat { 4 * scale }
    /// Space around a text inside its background: more at the sides than above and below.
    var textPaddingX: CGFloat { 7 * scale }
    var textPaddingY: CGFloat { 3 * scale }
    var pixelBlock: CGFloat { max(8 * scale, 1) }

    // MARK: Drawing

    public func draw(_ shapes: [Annotation], original: CGImage, in ctx: CGContext) {
        drawSpotlights(shapes, in: ctx)
        for a in shapes { draw(a, original: original, in: ctx) }
    }

    /// Dims everything outside the spotlights (one pass for all of them, under the other shapes).
    public func drawSpotlights(_ shapes: [Annotation], in ctx: CGContext) {
        let holes = shapes.compactMap { a -> CGRect? in if case .spotlight(let r) = a.kind { return r.standardized } else { return nil } }
        guard !holes.isEmpty else { return }
        let path = CGMutablePath()
        path.addRect(CGRect(x: -1e6, y: -1e6, width: 2e6, height: 2e6))
        for r in holes { path.addPath(CGPath(roundedRect: r, cornerWidth: min(cornerRadius * 2, r.width / 2, r.height / 2),
                                             cornerHeight: min(cornerRadius * 2, r.width / 2, r.height / 2), transform: nil)) }
        ctx.saveGState()
        ctx.addPath(path)
        ctx.setFillColor(CGColor(gray: 0, alpha: 0.55))
        ctx.fillPath(using: .evenOdd)
        ctx.restoreGState()
    }

    /// Diameter of a step marker.
    public func counterDiameter(_ a: Annotation) -> CGFloat {
        switch a.size { case .small: 22 * scale; case .medium: 30 * scale; case .large: 42 * scale }
    }

    /// Width of a highlighter stroke.
    public func markerWidth(_ a: Annotation) -> CGFloat { a.size.lineWidth * 4 * scale }

    public func draw(_ a: Annotation, original: CGImage, in ctx: CGContext, isComplete: Bool = true) {
        ctx.saveGState()
        defer { ctx.restoreGState() }
        let w = lineWidth(a)
        switch a.kind {
        case .arrow(let from, let to):
            let (line, head) = arrowPaths(from: from, to: to, width: w)
            ctx.setStrokeColor(a.color.cgColor)
            ctx.setLineWidth(w)
            ctx.setLineCap(.round)
            ctx.addPath(line)
            ctx.strokePath()
            ctx.setFillColor(a.color.cgColor)
            ctx.addPath(head)
            ctx.fillPath()
        case .pen(let points, let style, let strength, _):
            PenRenderer.draw(points, style: style, strength: strength, width: w, color: a.color.cgColor,
                             isComplete: isComplete, in: ctx)
        case .rectangle(let r):
            let rect = r.standardized
            ctx.setStrokeColor(a.color.cgColor)
            ctx.setLineWidth(w)
            ctx.setLineJoin(.round)
            let radius = min(cornerRadius + w / 2, rect.width / 2, rect.height / 2)
            ctx.addPath(CGPath(roundedRect: rect, cornerWidth: radius, cornerHeight: radius, transform: nil))
            ctx.strokePath()
        case .ellipse(let r):
            ctx.setStrokeColor(a.color.cgColor)
            ctx.setLineWidth(w)
            ctx.strokeEllipse(in: r.standardized)
        case .text:
            guard let layout = drawTextBackground(a, in: ctx) else { return }
            drawLines(layout, color: textInk(a).cgColor, in: ctx)
        case .pixelate(let r):
            drawPixelated(original, rect: r.standardized.integral, in: ctx)
        case .solid(let r):
            ctx.setFillColor(a.color.cgColor)
            ctx.fill(r.standardized)
        case .counter(let c, let n):
            let d = counterDiameter(a)
            let circle = CGRect(x: c.x - d / 2, y: c.y - d / 2, width: d, height: d)
            ctx.setFillColor(a.color.cgColor)
            ctx.fillEllipse(in: circle)
            // A thin light ring keeps it readable on a background of the same colour.
            ctx.setStrokeColor(CGColor(gray: 1, alpha: 0.9))
            ctx.setLineWidth(1.5 * scale)
            ctx.strokeEllipse(in: circle.insetBy(dx: 0.75 * scale, dy: 0.75 * scale))
            let layout = textLayout(String(n), origin: .zero, fontSize: d * 0.55)
            let origin = CGPoint(x: c.x - layout.frame.width / 2, y: c.y - layout.frame.height / 2)
            drawLines(textLayout(String(n), origin: origin, fontSize: d * 0.55), color: textInk(a).cgColor, in: ctx)
        case .marker(let points):
            guard let first = points.first else { return }
            let path = CGMutablePath()
            path.move(to: first)
            if points.count == 1 { path.addLine(to: first) }
            for p in points.dropFirst() { path.addLine(to: p) }
            ctx.setStrokeColor(a.color.cgColor.copy(alpha: 0.4) ?? a.color.cgColor)
            ctx.setLineWidth(markerWidth(a))
            ctx.setLineCap(.round)
            ctx.setLineJoin(.round)
            ctx.addPath(path)
            ctx.strokePath()
        case .spotlight:
            break  // drawn for all spotlights at once, see drawSpotlights
        }
    }

    /// The rounded background of a text annotation, without the letters. The editor draws this
    /// under its text field so typing looks the same as the finished text.
    @discardableResult
    public func drawTextBackground(_ a: Annotation, in ctx: CGContext) -> TextLayout? {
        guard case .text(let origin, let string) = a.kind else { return nil }
        let layout = textLayout(string, origin: origin, fontSize: fontSize(a))
        let box = textBackground(layout)
        ctx.saveGState()
        ctx.setFillColor(a.color.cgColor)
        ctx.addPath(CGPath(roundedRect: box, cornerWidth: cornerRadius, cornerHeight: cornerRadius, transform: nil))
        ctx.fillPath()
        // Filled on its own: in one path the overlap with the background would cancel out.
        if let tip = a.tail, let tail = tailPath(box: box, tip: tip, base: tailBasePoint(a)) {
            ctx.addPath(tail)
            ctx.fillPath()
        }
        ctx.restoreGState()
        return layout
    }

    /// Colour of the letters on a text annotation's background.
    public func textInk(_ a: Annotation) -> RGBA { a.color.isLight ? RGBA(0, 0, 0) : RGBA(1, 1, 1) }

    func textBackground(_ layout: TextLayout) -> CGRect { layout.frame.insetBy(dx: -textPaddingX, dy: -textPaddingY) }

    /// The rounded background of a text annotation (without its tail), or nil for other shapes.
    public func textBackgroundRect(_ a: Annotation) -> CGRect? {
        guard case .text(let origin, let string) = a.kind else { return nil }
        return textBackground(textLayout(string, origin: origin, fontSize: fontSize(a)))
    }

    /// A comic-style tail from `box` to `tip`: a wedge whose base lies inside the background,
    /// across the line from the box centre to the tip, so it grows out of the background without a
    /// seam on any side, ending in a rounded tip. Nil when the tip is inside.
    public func tailPath(box: CGRect, tip: CGPoint, base: CGPoint? = nil) -> CGPath? {
        guard !box.contains(tip) else { return nil }
        let c = base.map { CGPoint(x: min(max($0.x, box.minX), box.maxX), y: min(max($0.y, box.minY), box.maxY)) }
            ?? CGPoint(x: box.midX, y: box.midY)
        let dx = tip.x - c.x, dy = tip.y - c.y
        let length = hypot(dx, dy)
        guard length > 0 else { return nil }
        // Unit vectors along the tail and across it.
        let ux = dx / length, uy = dy / length
        let nx = -uy, ny = ux
        // Base half-width: a good part of the background's height, and both base corners stay inside
        // the background so nothing sticks out next to the tail.
        var half = min(box.height * 0.5, box.width * 0.35, 22 * scale)
        // Along each axis, the base may reach at most the nearer edge on either side of the centre.
        for (p, q, lo, hi) in [(c.x, nx, box.minX, box.maxX), (c.y, ny, box.minY, box.maxY)] where abs(q) > 0.001 {
            half = min(half, min(hi - p, p - lo) / abs(q))
        }
        half = max(half, 2 * scale)
        let b1 = CGPoint(x: c.x + nx * half, y: c.y + ny * half)
        let b2 = CGPoint(x: c.x - nx * half, y: c.y - ny * half)
        // Straight sides meeting in a rounded tip (an arc tangent to both sides). The corner is moved
        // out so that the rounded end, not the hidden corner, lands on the tip the user dragged to;
        // the corner's angle depends on how far it moves, so a few steps settle it.
        // The radius stays under half the base width, so the corner's distance converges.
        let radius = min(4 * scale, half / 2)
        var extend: CGFloat = 0
        for _ in 0..<12 {
            let halfAngle = atan2(half, length + extend)
            extend = radius / sin(halfAngle) - radius
        }
        let corner = CGPoint(x: tip.x + ux * extend, y: tip.y + uy * extend)
        let path = CGMutablePath()
        path.move(to: b1)
        path.addArc(tangent1End: corner, tangent2End: b2, radius: radius)
        path.addLine(to: b2)
        path.closeSubpath()
        return path
    }

    /// The point a text's tail leaves from, in pixels, or nil without a tail.
    public func tailBasePoint(_ a: Annotation) -> CGPoint? {
        guard a.tail != nil, case .text(let origin, _) = a.kind, let box = textBackgroundRect(a) else { return nil }
        guard let rel = a.tailBase else { return CGPoint(x: box.midX, y: box.midY) }
        return CGPoint(x: min(max(origin.x + rel.x, box.minX), box.maxX), y: min(max(origin.y + rel.y, box.minY), box.maxY))
    }

    /// The finished image: annotations burned in, on the canvas enlarged for shapes past the
    /// original (see `canvasRect`), cut to `crop` when given, with rounded corners (transparent
    /// outside them). Crop and shapes are in the original's pixel space.
    public func flatten(_ shapes: [Annotation], original: CGImage, crop: CGRect? = nil) -> CGImage? {
        let canvas = canvasRect(imageSize: CGSize(width: original.width, height: original.height),
                                shapes: shapes, bounds: bounds)
        var area = canvas
        if let crop {
            let r = crop.standardized.integral.intersection(canvas)
            if r.width >= 1, r.height >= 1 { area = r }
        }
        guard let ctx = CGContext(data: nil, width: Int(area.width), height: Int(area.height), bitsPerComponent: 8,
                                  bytesPerRow: 0, space: original.colorSpace ?? CGColorSpace(name: CGColorSpace.sRGB)!,
                                  bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue)
        else { return nil }
        let w = CGFloat(original.width), h = CGFloat(original.height)
        // y-down, origin at the original's top-left, like the editor.
        ctx.translateBy(x: 0, y: area.height)
        ctx.scaleBy(x: 1, y: -1)
        ctx.translateBy(x: -area.minX, y: -area.minY)
        ctx.addPath(roundedOutline(area))
        ctx.clip()
        let image = CGRect(x: 0, y: 0, width: w, height: h)
        if !image.contains(area) {
            ctx.setFillColor(Self.edgeColor(original))
            ctx.fill(area)
        }
        ctx.saveGState()
        ctx.translateBy(x: 0, y: h)
        ctx.scaleBy(x: 1, y: -1)
        ctx.draw(original, in: image)
        ctx.restoreGState()
        draw(shapes, original: original, in: ctx)
        return ctx.makeImage()
    }

    /// Corner radius of finished images.
    public var imageCornerRadius: CGFloat { 8 * scale }

    /// Outline of a finished image covering `rect`.
    public func roundedOutline(_ rect: CGRect) -> CGPath {
        let r = min(imageCornerRadius, rect.width / 2, rect.height / 2)
        return CGPath(roundedRect: rect, cornerWidth: r, cornerHeight: r, transform: nil)
    }

    // MARK: Canvas

    /// Gap kept between a shape that reaches past the original and the edge of the enlarged canvas.
    var canvasMargin: CGFloat { 12 * scale }

    /// Area of the finished image in the original's pixel space: the original, enlarged to hold
    /// every shape that reaches past it. Pixelation only shows the original, so it never enlarges.
    /// `bounds` lets the editor pass its cached shape bounds.
    public func canvasRect(imageSize: CGSize, shapes: [Annotation], bounds: (Annotation) -> CGRect) -> CGRect {
        let image = CGRect(origin: .zero, size: imageSize)
        var canvas = image
        for a in shapes {
            if case .pixelate = a.kind { continue }
            let b = bounds(a)
            guard !image.contains(b) else { continue }
            canvas = canvas.union(b.insetBy(dx: -canvasMargin, dy: -canvasMargin))
        }
        return canvas.intersection(canvasLimit(imageSize: imageSize)).integral
    }

    /// The largest the canvas may grow: by the image's own size on each side, at least 1000 points
    /// so a small screenshot has room for a caption, and never past `maxCanvasSide` pixels in all.
    /// Shapes beyond it stay whole and editable; only the finished image is cut there.
    public func canvasLimit(imageSize: CGSize) -> CGRect {
        let minExtra = 1000 * scale
        let dx = min(max(imageSize.width, minExtra), max(0, (Self.maxCanvasSide - imageSize.width) / 2))
        let dy = min(max(imageSize.height, minExtra), max(0, (Self.maxCanvasSide - imageSize.height) / 2))
        return CGRect(origin: .zero, size: imageSize).insetBy(dx: -dx, dy: -dy)
    }

    /// 8000 x 8000 pixels is about 256 MB per bitmap while the image is flattened.
    public static let maxCanvasSide: CGFloat = 8000

    /// The most common colour of the original's outermost pixels (its background, not an average
    /// tinted by text or lines touching the edge), in the original's own colour space so the
    /// enlarged canvas continues it without a seam.
    public static func edgeColor(_ image: CGImage) -> CGColor {
        let space = image.colorSpace.flatMap { $0.model == .rgb ? $0 : nil } ?? CGColorSpace(name: CGColorSpace.sRGB)!
        let w = image.width, h = image.height
        let strips = [CGRect(x: 0, y: 0, width: w, height: 1), CGRect(x: 0, y: h - 1, width: w, height: 1),
                      CGRect(x: 0, y: 0, width: 1, height: h), CGRect(x: w - 1, y: 0, width: 1, height: h)]
        var counts: [UInt32: Int] = [:]
        for strip in strips {
            guard let part = image.cropping(to: strip) else { continue }
            let pw = part.width, ph = part.height
            guard let ctx = CGContext(data: nil, width: pw, height: ph, bitsPerComponent: 8, bytesPerRow: pw * 4,
                                      space: space, bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue),
                  let data = ctx.data else { continue }
            ctx.draw(part, in: CGRect(x: 0, y: 0, width: pw, height: ph))
            let px = data.bindMemory(to: UInt8.self, capacity: pw * ph * 4)
            for i in 0..<(pw * ph) {
                let key = UInt32(px[i * 4]) << 16 | UInt32(px[i * 4 + 1]) << 8 | UInt32(px[i * 4 + 2])
                counts[key, default: 0] += 1
            }
        }
        let key = counts.max { $0.value < $1.value }?.key ?? 0xFFFFFF
        let components: [CGFloat] = [CGFloat(key >> 16 & 0xFF) / 255, CGFloat(key >> 8 & 0xFF) / 255, CGFloat(key & 0xFF) / 255, 1]
        return CGColor(colorSpace: space, components: components) ?? CGColor(gray: 1, alpha: 1)
    }

    // MARK: Geometry

    func arrowPaths(from: CGPoint, to: CGPoint, width: CGFloat) -> (line: CGPath, head: CGPath) {
        let length = hypot(to.x - from.x, to.y - from.y)
        let headLength = min(max(14 * scale, width * 5), max(4 * scale, length * 0.45))
        let angle = atan2(to.y - from.y, to.x - from.x)
        let spread: CGFloat = .pi / 6
        let p1 = CGPoint(x: to.x - headLength * cos(angle - spread), y: to.y - headLength * sin(angle - spread))
        let p2 = CGPoint(x: to.x - headLength * cos(angle + spread), y: to.y - headLength * sin(angle + spread))
        let base = CGPoint(x: (p1.x + p2.x) / 2, y: (p1.y + p2.y) / 2)
        let line = CGMutablePath()
        line.move(to: from)
        line.addLine(to: base)
        let head = CGMutablePath()
        head.addLines(between: [to, p1, p2])
        head.closeSubpath()
        return (line, head)
    }

    /// Area the annotation covers, used for selection outlines and redraw.
    public func bounds(_ a: Annotation) -> CGRect {
        let w = lineWidth(a)
        switch a.kind {
        case .arrow(let from, let to):
            let (line, head) = arrowPaths(from: from, to: to, width: w)
            return line.boundingBox.union(head.boundingBox).insetBy(dx: -w, dy: -w)
        case .pen(let points, let style, let strength, _):
            return PenRenderer.path(points, style: style, strength: strength, width: w, isComplete: true).0
                .boundingBox.insetBy(dx: -w, dy: -w)
        case .rectangle(let r), .ellipse(let r): return r.standardized.insetBy(dx: -w / 2, dy: -w / 2)
        case .text(let origin, let string):
            let box = textBackground(textLayout(string, origin: origin, fontSize: fontSize(a)))
            guard let tip = a.tail, !box.contains(tip) else { return box }
            return box.union(CGRect(origin: tip, size: .zero)).insetBy(dx: -1, dy: -1)
        case .pixelate(let r), .solid(let r), .spotlight(let r): return r.standardized
        case .counter(let c, _):
            let d = counterDiameter(a)
            return CGRect(x: c.x - d / 2, y: c.y - d / 2, width: d, height: d)
        case .marker(let points):
            let m = markerWidth(a)
            guard let first = points.first else { return .null }
            return points.reduce(CGRect(origin: first, size: .zero)) { $0.union(CGRect(origin: $1, size: .zero)) }
                .insetBy(dx: -m / 2 - 1, dy: -m / 2 - 1)
        }
    }

    /// Whether a click at `p` (pixels) picks this annotation. Hollow shapes are picked on their
    /// outline, so a new rectangle can be drawn inside an existing one.
    public func hitTest(_ a: Annotation, at p: CGPoint) -> Bool {
        let tolerance = max(6 * scale, lineWidth(a))
        switch a.kind {
        case .arrow(let from, let to):
            return Self.distance(p, toSegment: from, to) <= tolerance
        case .pen(let points, _, _, _):
            if points.count == 1 { return hypot(p.x - points[0].x, p.y - points[0].y) <= tolerance }
            return zip(points, points.dropFirst()).contains { Self.distance(p, toSegment: $0, $1) <= tolerance }
        case .rectangle(let r):
            let rect = r.standardized
            return rect.insetBy(dx: -tolerance, dy: -tolerance).contains(p)
                && !rect.insetBy(dx: tolerance, dy: tolerance).contains(p)
        case .ellipse(let r):
            // On its outline: the distance from the ellipse, approximated along the radius.
            let rect = r.standardized
            let ra = max(rect.width / 2, 1), rb = max(rect.height / 2, 1)
            let n = (pow((p.x - rect.midX) / ra, 2) + pow((p.y - rect.midY) / rb, 2)).squareRoot()
            return abs(n - 1) * min(ra, rb) <= tolerance
        case .text, .pixelate, .solid, .counter:
            return bounds(a).contains(p)
        case .marker(let points):
            let t = markerWidth(a) / 2
            if points.count == 1 { return hypot(p.x - points[0].x, p.y - points[0].y) <= t }
            return zip(points, points.dropFirst()).contains { Self.distance(p, toSegment: $0, $1) <= t }
        case .spotlight(let r):
            // On its edge, so shapes inside it stay clickable.
            let rect = r.standardized
            return rect.insetBy(dx: -tolerance, dy: -tolerance).contains(p)
                && !rect.insetBy(dx: tolerance, dy: tolerance).contains(p)
        }
    }

    // MARK: Text

    public struct TextLayout {
        public let lines: [CTLine]
        public let frame: CGRect
        let ascent: CGFloat
        let lineHeight: CGFloat
    }

    public func textLayout(_ string: String, origin: CGPoint, fontSize: CGFloat) -> TextLayout {
        let font = CTFontCreateUIFontForLanguage(.emphasizedSystem, fontSize, nil)
            ?? CTFontCreateWithName("Helvetica-Bold" as CFString, fontSize, nil)
        let ascent = CTFontGetAscent(font), descent = CTFontGetDescent(font), leading = CTFontGetLeading(font)
        let lineHeight = (ascent + descent + leading).rounded(.up)
        let text = string.isEmpty ? " " : string
        let lines = text.components(separatedBy: "\n").map { line -> CTLine in
            let attributed = NSAttributedString(string: line.isEmpty ? " " : line, attributes: [
                NSAttributedString.Key(kCTFontAttributeName as String): font,
                NSAttributedString.Key(kCTForegroundColorFromContextAttributeName as String): true,
            ])
            return CTLineCreateWithAttributedString(attributed)
        }
        let width = lines.map { CTLineGetTypographicBounds($0, nil, nil, nil) }.max() ?? 0
        let frame = CGRect(x: origin.x, y: origin.y, width: CGFloat(width).rounded(.up),
                           height: lineHeight * CGFloat(lines.count))
        return TextLayout(lines: lines, frame: frame, ascent: ascent, lineHeight: lineHeight)
    }

    private func drawLines(_ layout: TextLayout, color: CGColor, in ctx: CGContext) {
        ctx.saveGState()
        ctx.setFillColor(color)
        // The context is y-down; CoreText draws y-up glyphs, so flip each line around its baseline.
        ctx.textMatrix = CGAffineTransform(scaleX: 1, y: -1)
        for (i, line) in layout.lines.enumerated() {
            ctx.textPosition = CGPoint(x: layout.frame.minX,
                                       y: layout.frame.minY + layout.ascent + layout.lineHeight * CGFloat(i))
            CTLineDraw(line, ctx)
        }
        ctx.restoreGState()
    }

    // MARK: Pixelate

    /// Block-averaged copy of the original under `rect`: the area is shrunk so each block becomes one
    /// pixel, then drawn back without interpolation. Always read from the original, never from other
    /// annotations, so the result is the same however often it is redrawn.
    private func drawPixelated(_ original: CGImage, rect: CGRect, in ctx: CGContext) {
        let bounds = CGRect(x: 0, y: 0, width: original.width, height: original.height)
        let r = rect.intersection(bounds)
        guard r.width >= 1, r.height >= 1, let crop = original.cropping(to: r) else { return }
        let w = max(1, Int((r.width / pixelBlock).rounded(.up))), h = max(1, Int((r.height / pixelBlock).rounded(.up)))
        guard let small = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: 0,
                                    space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                    bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue)
        else { return }
        small.interpolationQuality = .medium
        small.draw(crop, in: CGRect(x: 0, y: 0, width: w, height: h))
        guard let tiny = small.makeImage() else { return }
        ctx.saveGState()
        ctx.interpolationQuality = .none
        // Exactly over r: each tiny pixel becomes one block (the last row/column may be narrower).
        // y-down context: flip locally so the image is not drawn upside down.
        ctx.translateBy(x: 0, y: r.maxY)
        ctx.scaleBy(x: 1, y: -1)
        ctx.draw(tiny, in: CGRect(x: r.minX, y: 0, width: r.width, height: r.height))
        ctx.restoreGState()
    }

    static func distance(_ p: CGPoint, toSegment a: CGPoint, _ b: CGPoint) -> CGFloat {
        let dx = b.x - a.x, dy = b.y - a.y
        let len2 = dx * dx + dy * dy
        guard len2 > 0 else { return hypot(p.x - a.x, p.y - a.y) }
        let t = max(0, min(1, ((p.x - a.x) * dx + (p.y - a.y) * dy) / len2))
        return hypot(p.x - (a.x + t * dx), p.y - (a.y + t * dy))
    }
}

import CoreGraphics
import CoreText
import Foundation

/// Draws annotations and answers geometry questions about them. Contexts are in image pixels with
/// the origin at the top-left (y down): the canvas view is flipped and `flatten` sets this up.
public struct AnnotationRenderer: Sendable {
    public let scale: CGFloat
    /// Size of the screenshot in pixels, so texts wrap at its right edge; nil leaves lines unwrapped.
    public let imageSize: CGSize?

    public init(scale: Double, imageSize: CGSize? = nil) {
        self.scale = CGFloat(scale)
        self.imageSize = imageSize
    }

    // MARK: Metrics (pixels)

    public func lineWidth(_ a: Annotation) -> CGFloat { a.size.lineWidth * scale }
    public func fontSize(_ a: Annotation) -> CGFloat { a.size.fontSize * scale }
    var cornerRadius: CGFloat { 4 * scale }
    /// Space around a text inside its background, in proportion to the letters so every size looks
    /// alike: more at the sides than above and below (12 and 7 points for the medium size).
    func textPaddingX(fontSize: CGFloat) -> CGFloat { 0.6 * fontSize }
    func textPaddingY(fontSize: CGFloat) -> CGFloat { 0.35 * fontSize }
    var pixelBlock: CGFloat { max(8 * scale, 1) }

    // MARK: Drawing

    public func draw(_ shapes: [Annotation], original: CGImage, in ctx: CGContext) {
        drawSpotlights(shapes, in: ctx)
        drawMarkers(shapes, in: ctx)
        for a in shapes where !a.isMarker { draw(a, original: original, in: ctx) }
    }

    /// Highlighter strokes, all of them under the other shapes. The strokes of one colour are drawn
    /// opaque into one layer laid down translucent, so where they cross is no darker than a single
    /// stroke; strokes of different colours still mix. Other shapes in `shapes` are skipped.
    public func drawMarkers(_ shapes: [Annotation], in ctx: CGContext) {
        var colours: [RGBA] = []
        var strokes: [RGBA: [Annotation]] = [:]
        for a in shapes where a.isMarker {
            let colour = RGBA(a.color.r, a.color.g, a.color.b)
            if strokes[colour] == nil { colours.append(colour) }
            strokes[colour, default: []].append(a)
        }
        for colour in colours {
            let group = strokes[colour]!
            let area = group.reduce(CGRect.null) { $0.union(bounds($1)) }
            guard !area.isNull, !area.isEmpty else { continue }
            ctx.saveGState()
            ctx.setAlpha(0.4)
            ctx.beginTransparencyLayer(in: area, auxiliaryInfo: nil)
            ctx.setStrokeColor(colour.cgColor)
            ctx.setLineCap(.round)
            ctx.setLineJoin(.round)
            for a in group {
                guard case .marker(let points) = a.kind, let first = points.first else { continue }
                let path = CGMutablePath()
                path.move(to: first)
                if points.count == 1 { path.addLine(to: first) }
                for p in points.dropFirst() { path.addLine(to: p) }
                ctx.setLineWidth(markerWidth(a))
                ctx.addPath(path)
                ctx.strokePath()
            }
            ctx.endTransparencyLayer()
            ctx.restoreGState()
        }
    }

    /// Dims everything outside the spotlights (one pass for all of them, under the other shapes).
    public func drawSpotlights(_ shapes: [Annotation], in ctx: CGContext) {
        let holes = shapes.compactMap { a -> (CGRect, CGAffineTransform)? in
            if case .spotlight(let r) = a.kind { return (r.standardized, transform(a)) } else { return nil }
        }
        guard !holes.isEmpty else { return }
        let path = CGMutablePath()
        path.addRect(CGRect(x: -1e6, y: -1e6, width: 2e6, height: 2e6))
        for (r, t) in holes {
            path.addPath(CGPath(roundedRect: r, cornerWidth: min(cornerRadius * 2, r.width / 2, r.height / 2),
                                cornerHeight: min(cornerRadius * 2, r.width / 2, r.height / 2), transform: nil), transform: t)
        }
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
    /// A line with a chevron head, stroked.
    func openArrowPath(_ shaft: [CGPoint], width: CGFloat) -> CGPath {
        let from = shaft[0], to = shaft[shaft.count - 1]
        let length = hypot(to.x - from.x, to.y - from.y)
        let headLength = min(max(14 * scale, width * 5), max(4 * scale, length * 0.45))
        let angle = Self.tipAngle(shaft)
        let spread: CGFloat = .pi / 5
        let path = CGMutablePath()
        path.addLines(between: shaft)
        path.move(to: CGPoint(x: to.x - headLength * cos(angle - spread), y: to.y - headLength * sin(angle - spread)))
        path.addLine(to: to)
        path.addLine(to: CGPoint(x: to.x - headLength * cos(angle + spread), y: to.y - headLength * sin(angle + spread)))
        return path
    }

    /// The arrow's centre line from tail to tip: its two ends when straight, otherwise a curve
    /// bowed by `bend`. Ink always bows a little, as a hand pulls a pen; the bow is a fixed share of
    /// the length, so redrawing never changes it.
    public func arrowShaft(_ a: Annotation) -> [CGPoint] {
        guard case .arrow(let from, let to) = a.kind else { return [] }
        let bow = Self.bow(a)
        return bow == 0 && a.arrowStyle != .ink ? [from, to] : Self.bowed(from, to, bow: bow, count: 32)
    }

    private static func bow(_ a: Annotation) -> CGFloat { CGFloat(a.bend ?? (a.arrowStyle == .ink ? 0.05 : 0)) }

    /// Where an arrow's bend handle sits: the middle of its curve.
    public static func bendHandle(_ a: Annotation) -> CGPoint {
        guard case .arrow(let from, let to) = a.kind else { return .zero }
        let length = hypot(to.x - from.x, to.y - from.y), bow = Self.bow(a)
        guard length > 0 else { return from }
        let (dx, dy) = ((to.x - from.x) / length, (to.y - from.y) / length)
        return CGPoint(x: (from.x + to.x) / 2 - dy * length * bow / 2, y: (from.y + to.y) / 2 + dx * length * bow / 2)
    }

    /// The bend that puts the middle of the curve at `p`'s sideways distance from the straight line;
    /// 0 (straight, ink included) within `straightWithin` of it.
    public static func bend(from: CGPoint, to: CGPoint, through p: CGPoint, straightWithin: CGFloat) -> Double {
        let length = hypot(to.x - from.x, to.y - from.y)
        guard length > 0 else { return 0 }
        let (dx, dy) = ((to.x - from.x) / length, (to.y - from.y) / length)
        let side = (p.x - (from.x + to.x) / 2) * -dy + (p.y - (from.y + to.y) / 2) * dx
        return abs(side) <= straightWithin ? 0 : Double(2 * side / length)
    }

    /// Direction of the shaft at the tip.
    static func tipAngle(_ shaft: [CGPoint]) -> CGFloat {
        let end = shaft[shaft.count - 1], before = shaft[max(0, shaft.count - 2)]
        return atan2(end.y - before.y, end.x - before.x)
    }

    /// The ink arrow as filled outlines: a shaft that starts thin and swells like a pen stroke, and
    /// two straight barbs that leave the tip at full width and taper to a point.
    func inkArrowParts(_ shaft: [CGPoint], width: CGFloat) -> [CGPath] {
        let from = shaft[0], to = shaft[shaft.count - 1]
        let full = width * 0.7  // half-width at its widest; ink reads heavier than a plain line
        let length = hypot(to.x - from.x, to.y - from.y)
        guard length > 1 else { return [CGPath(ellipseIn: CGRect(x: to.x - full, y: to.y - full, width: 2 * full, height: 2 * full), transform: nil)] }
        // Thin at the start, full width after the first fifth, and full at the tip where the barbs join.
        let body = Self.taperedOutline(shaft) { t in full * (0.3 + 0.7 * min(1, t * 5)) }
        let end = shaft[shaft.count - 1], before = shaft[shaft.count - 3]
        let angle = atan2(end.y - before.y, end.x - before.x)
        let headLength = min(max(18 * scale, width * 6), max(5 * scale, length * 0.45))
        var parts = [body]
        // Slightly different angles and lengths, as a hand draws them; the barbs bow a little outward.
        for (spread, scaleLength, bow) in [(CGFloat.pi / 5.5, CGFloat(1), CGFloat(-0.05)), (-CGFloat.pi / 5, CGFloat(0.92), CGFloat(0.05))] {
            let tip = CGPoint(x: end.x - headLength * scaleLength * cos(angle - spread),
                              y: end.y - headLength * scaleLength * sin(angle - spread))
            parts.append(Self.taperedOutline(Self.bowed(end, tip, bow: bow, count: 12)) { t in full * (1 - 0.88 * t) })
        }
        // The joint: a round blob at the tip so shaft and barbs meet without a notch.
        parts.append(CGPath(ellipseIn: CGRect(x: end.x - full, y: end.y - full, width: 2 * full, height: 2 * full), transform: nil))
        return parts
    }

    /// Points along a quadratic curve from `a` to `b` bulging sideways by `bow` of the length.
    static func bowed(_ a: CGPoint, _ b: CGPoint, bow: CGFloat, count: Int) -> [CGPoint] {
        let length = hypot(b.x - a.x, b.y - a.y)
        guard length > 0 else { return [a, b] }
        let (dx, dy) = ((b.x - a.x) / length, (b.y - a.y) / length)
        let c = CGPoint(x: (a.x + b.x) / 2 - dy * length * bow, y: (a.y + b.y) / 2 + dx * length * bow)
        return (0...count).map { i in
            let t = CGFloat(i) / CGFloat(count), u = 1 - t
            return CGPoint(x: u * u * a.x + 2 * u * t * c.x + t * t * b.x, y: u * u * a.y + 2 * u * t * c.y + t * t * b.y)
        }
    }

    /// A closed outline around `points` whose half-width at fraction `t` of the way is `radius(t)`,
    /// with round ends.
    static func taperedOutline(_ points: [CGPoint], radius: (CGFloat) -> CGFloat) -> CGPath {
        var left: [CGPoint] = [], right: [CGPoint] = []
        let n = points.count
        for i in 0..<n {
            let a = points[max(0, i - 1)], b = points[min(n - 1, i + 1)]
            let l = max(hypot(b.x - a.x, b.y - a.y), 0.0001)
            let (nx, ny) = (-(b.y - a.y) / l, (b.x - a.x) / l)
            let r = radius(CGFloat(i) / CGFloat(max(n - 1, 1)))
            left.append(CGPoint(x: points[i].x + nx * r, y: points[i].y + ny * r))
            right.append(CGPoint(x: points[i].x - nx * r, y: points[i].y - ny * r))
        }
        let path = CGMutablePath()
        path.move(to: left[0])
        path.addLines(between: left)
        let endR = radius(1), startR = radius(0)
        let endAngle = atan2(left[n - 1].y - points[n - 1].y, left[n - 1].x - points[n - 1].x)
        path.addArc(center: points[n - 1], radius: endR, startAngle: endAngle, endAngle: endAngle - .pi, clockwise: true)
        for p in right.reversed() { path.addLine(to: p) }
        let startAngle = atan2(right[0].y - points[0].y, right[0].x - points[0].x)
        path.addArc(center: points[0], radius: startR, startAngle: startAngle, endAngle: startAngle - .pi, clockwise: true)
        path.closeSubpath()
        return path
    }

    public func markerWidth(_ a: Annotation) -> CGFloat { a.size.lineWidth * 4 * scale }

    // MARK: Rotation

    /// Maps a shape's own upright geometry into the image: a turn about the centre of a
    /// rectangle-like shape or about a text's origin; identity for anything upright.
    public func transform(_ a: Annotation) -> CGAffineTransform {
        guard let angle = a.rotation, angle != 0 else { return .identity }
        let c: CGPoint
        switch a.kind {
        case .rectangle(let r), .ellipse(let r), .pixelate(let r), .solid(let r), .spotlight(let r):
            c = CGPoint(x: r.standardized.midX, y: r.standardized.midY)
        case .text(let o, _): c = o
        case .arrow, .pen, .marker, .counter: return .identity
        }
        return CGAffineTransform(translationX: c.x, y: c.y).rotated(by: angle).translatedBy(x: -c.x, y: -c.y)
    }

    /// The tail's tip in the text's own upright frame.
    private func localTail(_ a: Annotation) -> CGPoint? { a.tail?.applying(transform(a).inverted()) }

    public func draw(_ a: Annotation, original: CGImage, in ctx: CGContext, isComplete: Bool = true) {
        ctx.saveGState()
        defer { ctx.restoreGState() }
        if castsShadow(a) {
            beginShadow(around: bounds(a), in: ctx)
            // Runs before the restore above: the shape's parts are laid down with one shared shadow.
            defer { ctx.endTransparencyLayer() }
            drawShape(a, original: original, in: ctx, isComplete: isComplete)
        } else {
            drawShape(a, original: original, in: ctx, isComplete: isComplete)
        }
    }

    // MARK: Shadow

    /// A light shadow, in points, so it shows which shape lies on top and lifts the shape off a busy
    /// screenshot: 1 down, blurred by 3, black at 30%.
    static let shadowOffset: CGFloat = 1
    static let shadowBlur: CGFloat = 3

    /// How far a shadow reaches past its shape's bounds, in pixels (what a repaint must cover).
    public var shadowReach: CGFloat { (Self.shadowOffset + Self.shadowBlur) * scale }

    /// Highlights, hide shapes and spotlights lie flat on the screenshot; pen strokes stay as drawn.
    func castsShadow(_ a: Annotation) -> Bool {
        switch a.kind {
        case .arrow, .rectangle, .ellipse, .text, .solid, .counter: true
        case .pen, .marker, .pixelate, .spotlight: false
        }
    }

    /// Starts a layer whose content casts the shadow once, as a whole. Shadow sizes ignore the current
    /// transform, so they are mapped through it: the shadow then keeps its size in the image at any
    /// zoom, and falls down the image whichever way the context is flipped.
    private func beginShadow(around box: CGRect, in ctx: CGContext) {
        let m = ctx.ctm
        let d = Self.shadowOffset * scale, b = Self.shadowBlur * scale
        let down = CGSize(width: m.c * d, height: m.d * d)
        ctx.setShadow(offset: down, blur: hypot(m.a * b, m.b * b), color: CGColor(gray: 0, alpha: 0.3))
        ctx.beginTransparencyLayer(in: box.insetBy(dx: -shadowReach, dy: -shadowReach), auxiliaryInfo: nil)
    }

    private func drawShape(_ a: Annotation, original: CGImage, in ctx: CGContext, isComplete: Bool) {
        // Outlines are turned as paths, never by turning the context: on screen (a layer-backed
        // view) a stroke drawn under a turned context loses the tips of its corners, cut flat where
        // the stroke reaches past the path. Fills, letters and images are drawn turned as they are.
        var t = transform(a)
        let w = lineWidth(a)
        switch a.kind {
        case .arrow:
            let shaft = arrowShaft(a)
            switch a.arrowStyle ?? .classic {
            case .classic:
                let (line, head) = arrowPaths(shaft, width: w)
                ctx.setStrokeColor(a.color.cgColor)
                ctx.setLineWidth(w)
                ctx.setLineCap(.round)
                ctx.addPath(line)
                ctx.strokePath()
                ctx.setFillColor(a.color.cgColor)
                ctx.addPath(head)
                ctx.fillPath()
            case .open:
                ctx.setStrokeColor(a.color.cgColor)
                ctx.setLineWidth(w)
                ctx.setLineCap(.round)
                ctx.setLineJoin(.round)
                ctx.addPath(openArrowPath(shaft, width: w))
                ctx.strokePath()
            case .ink:
                // Each part on its own: overlapping outlines filled together could cancel out.
                ctx.setFillColor(a.color.cgColor)
                for part in inkArrowParts(shaft, width: w) {
                    ctx.addPath(part)
                    ctx.fillPath()
                }
            }
        case .pen(let points, let style, let strength, _):
            PenRenderer.draw(points, style: style, strength: strength, width: w, color: a.color.cgColor,
                             isComplete: isComplete, in: ctx)
        case .rectangle(let r):
            let rect = r.standardized
            ctx.setStrokeColor(a.color.cgColor)
            ctx.setLineWidth(w)
            ctx.setLineJoin(.round)
            let radius = min(cornerRadius + w / 2, rect.width / 2, rect.height / 2)
            ctx.addPath(CGPath(roundedRect: rect, cornerWidth: radius, cornerHeight: radius, transform: &t))
            ctx.strokePath()
        case .ellipse(let r):
            ctx.setStrokeColor(a.color.cgColor)
            ctx.setLineWidth(w)
            ctx.addPath(CGPath(ellipseIn: r.standardized, transform: &t))
            ctx.strokePath()
        case .text:
            ctx.concatenate(t)
            guard let layout = fillTextBackground(a, in: ctx) else { return }
            drawLines(layout, color: textInk(a).cgColor, in: ctx)
        case .pixelate(let r):
            if a.rotation ?? 0 == 0 {
                drawPixelated(original, rect: r.standardized.integral, in: ctx)
            } else {
                ctx.concatenate(t)
                drawPixelated(original, rect: r.standardized, turn: t, in: ctx)
            }
        case .solid(let r):
            ctx.setFillColor(a.color.cgColor)
            ctx.addPath(CGPath(rect: r.standardized, transform: &t))
            ctx.fillPath()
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
        case .marker:
            drawMarkers([a], in: ctx)
        case .spotlight:
            break  // drawn for all spotlights at once, see drawSpotlights
        }
    }

    /// The rounded background of a text annotation, without the letters. The editor draws this
    /// under its text field so typing looks the same as the finished text.
    @discardableResult
    public func drawTextBackground(_ a: Annotation, in ctx: CGContext) -> TextLayout? {
        ctx.saveGState()
        defer { ctx.restoreGState() }
        ctx.concatenate(transform(a))
        return fillTextBackground(a, in: ctx)
    }

    /// The background in the text's own upright frame (the context is already turned).
    private func fillTextBackground(_ a: Annotation, in ctx: CGContext) -> TextLayout? {
        guard case .text(let origin, let string) = a.kind else { return nil }
        let layout = textLayout(string, origin: origin, fontSize: fontSize(a), maxWidth: textWrapWidth(a))
        let box = textBackground(layout)
        ctx.saveGState()
        ctx.setFillColor(a.color.cgColor)
        ctx.addPath(CGPath(roundedRect: box, cornerWidth: cornerRadius, cornerHeight: cornerRadius, transform: nil))
        ctx.fillPath()
        // Filled on its own: in one path the overlap with the background would cancel out.
        if let tip = localTail(a), let tail = tailPath(box: box, tip: tip, base: localTailBase(a)) {
            ctx.addPath(tail)
            ctx.fillPath()
        }
        ctx.restoreGState()
        return layout
    }

    /// Colour of the letters on a text annotation's background.
    public func textInk(_ a: Annotation) -> RGBA { a.color.isLight ? RGBA(0, 0, 0) : RGBA(1, 1, 1) }

    func textBackground(_ layout: TextLayout) -> CGRect {
        layout.frame.insetBy(dx: -textPaddingX(fontSize: layout.fontSize), dy: -textPaddingY(fontSize: layout.fontSize))
    }

    /// The rounded background of a text annotation (without its tail) in its own upright frame
    /// (see `transform`), or nil for other shapes.
    public func textBackgroundRect(_ a: Annotation) -> CGRect? {
        guard case .text(let origin, let string) = a.kind else { return nil }
        return textBackground(textLayout(string, origin: origin, fontSize: fontSize(a), maxWidth: textWrapWidth(a)))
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
        // The radius stays under half the base width, so the corner's distance converges. 2.7 points
        // keeps the tip sharp (the owner asked for 1.5 times sharper than the first 4 points).
        let radius = min(4 / 1.5 * scale, half / 2)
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

    /// The point a text's tail leaves from, in image pixels, or nil without a tail.
    public func tailBasePoint(_ a: Annotation) -> CGPoint? { localTailBase(a)?.applying(transform(a)) }

    private func localTailBase(_ a: Annotation) -> CGPoint? {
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
        let area = CropGeometry.visibleArea(crop, in: canvas) ?? canvas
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
        arrowPaths([from, to], width: width)
    }

    /// A stroked shaft and a filled triangular head; the shaft stops at the head's base.
    func arrowPaths(_ shaft: [CGPoint], width: CGFloat) -> (line: CGPath, head: CGPath) {
        let from = shaft[0], to = shaft[shaft.count - 1]
        let length = hypot(to.x - from.x, to.y - from.y)
        let headLength = min(max(14 * scale, width * 5), max(4 * scale, length * 0.45))
        let angle = Self.tipAngle(shaft)
        let spread: CGFloat = .pi / 6
        let p1 = CGPoint(x: to.x - headLength * cos(angle - spread), y: to.y - headLength * sin(angle - spread))
        let p2 = CGPoint(x: to.x - headLength * cos(angle + spread), y: to.y - headLength * sin(angle + spread))
        let base = CGPoint(x: (p1.x + p2.x) / 2, y: (p1.y + p2.y) / 2)
        let back = headLength * cos(spread)
        let line = CGMutablePath()
        line.move(to: from)
        for p in shaft.dropFirst().dropLast() where hypot(to.x - p.x, to.y - p.y) > back { line.addLine(to: p) }
        line.addLine(to: base)
        let head = CGMutablePath()
        head.addLines(between: [to, p1, p2])
        head.closeSubpath()
        return (line, head)
    }

    /// Area the annotation covers in the image, used for redraw, the canvas size and marquee selection.
    public func bounds(_ a: Annotation) -> CGRect {
        let t = transform(a)
        return t.isIdentity ? localBounds(a) : localBounds(a).applying(t)
    }

    /// Area the annotation covers in its own upright frame (see `transform`): the selection outline.
    public func localBounds(_ a: Annotation) -> CGRect {
        let w = lineWidth(a)
        switch a.kind {
        case .arrow:
            let shaft = arrowShaft(a)
            switch a.arrowStyle ?? .classic {
            case .classic:
                let (line, head) = arrowPaths(shaft, width: w)
                return line.boundingBox.union(head.boundingBox).insetBy(dx: -w, dy: -w)
            case .open:
                return openArrowPath(shaft, width: w).boundingBox.insetBy(dx: -w, dy: -w)
            case .ink:
                return inkArrowParts(shaft, width: w).reduce(CGRect.null) { $0.union($1.boundingBox) }
                    .insetBy(dx: -w / 2, dy: -w / 2)
            }
        case .pen(let points, let style, let strength, _):
            return PenRenderer.path(points, style: style, strength: strength, width: w, isComplete: true).0
                .boundingBox.insetBy(dx: -w, dy: -w)
        case .rectangle(let r), .ellipse(let r): return r.standardized.insetBy(dx: -w / 2, dy: -w / 2)
        case .text(let origin, let string):
            let box = textBackground(textLayout(string, origin: origin, fontSize: fontSize(a), maxWidth: textWrapWidth(a)))
            guard let tip = localTail(a), !box.contains(tip) else { return box }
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
    public func hitTest(_ a: Annotation, at point: CGPoint) -> Bool {
        let tolerance = max(6 * scale, lineWidth(a))
        let p = point.applying(transform(a).inverted())
        switch a.kind {
        case .arrow:
            let shaft = arrowShaft(a)
            return zip(shaft, shaft.dropFirst()).contains { Self.distance(p, toSegment: $0, $1) <= tolerance }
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
            return localBounds(a).contains(p)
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
        let fontSize: CGFloat
    }

    /// Widest a text's lines may be before they wrap: up to the edge the canvas may grow to, less
    /// the background's padding, so a text started on the screenshot runs past its edge and the
    /// finished image grows to hold it. Never narrower than four letters, so a text placed at the
    /// very edge stays readable. Nil (no wrapping) when the image size is unknown.
    public func textWrapWidth(_ a: Annotation) -> CGFloat? {
        guard let imageSize, case .text(let origin, _) = a.kind else { return nil }
        let right = canvasLimit(imageSize: imageSize).maxX
        return max(right - textPaddingX(fontSize: fontSize(a)) - origin.x, 4 * fontSize(a))
    }

    /// Lines of `string` at `origin`: one per line break typed, and with `maxWidth` also wrapped
    /// there, between words, or inside a word that is wider than the whole line.
    public func textLayout(_ string: String, origin: CGPoint, fontSize: CGFloat, maxWidth: CGFloat? = nil) -> TextLayout {
        let font = CTFontCreateUIFontForLanguage(.emphasizedSystem, fontSize, nil)
            ?? CTFontCreateWithName("Helvetica-Bold" as CFString, fontSize, nil)
        let ascent = CTFontGetAscent(font), descent = CTFontGetDescent(font), leading = CTFontGetLeading(font)
        let lineHeight = (ascent + descent + leading).rounded(.up)
        let text = string.isEmpty ? " " : string
        var lines: [CTLine] = []
        var width: CGFloat = 0
        for paragraph in text.components(separatedBy: "\n") {
            let attributed = NSAttributedString(string: paragraph.isEmpty ? " " : paragraph, attributes: [
                NSAttributedString.Key(kCTFontAttributeName as String): font,
                NSAttributedString.Key(kCTForegroundColorFromContextAttributeName as String): true,
            ])
            guard let maxWidth else {
                let line = CTLineCreateWithAttributedString(attributed)
                lines.append(line)
                width = max(width, CGFloat(CTLineGetTypographicBounds(line, nil, nil, nil)))
                continue
            }
            let typesetter = CTTypesetterCreateWithAttributedString(attributed)
            let length = attributed.length
            var start = 0
            while start < length {
                // At least one letter per line, even when that letter alone is wider than the line.
                var count = max(CTTypesetterSuggestLineBreak(typesetter, start, Double(maxWidth)), 1)
                var line = CTTypesetterCreateLine(typesetter, CFRange(location: start, length: count))
                // A word wider than the line is cut between letters.
                if Self.visibleWidth(line) > maxWidth {
                    count = max(CTTypesetterSuggestClusterBreak(typesetter, start, Double(maxWidth)), 1)
                    line = CTTypesetterCreateLine(typesetter, CFRange(location: start, length: count))
                }
                let isLast = start + count >= length
                lines.append(line)
                // Spaces where a line wraps hang past the edge, as in the text field; the last line
                // keeps them, so the background does not change size while typing.
                width = max(width, isLast ? CGFloat(CTLineGetTypographicBounds(line, nil, nil, nil)) : Self.visibleWidth(line))
                start += count
            }
        }
        let frame = CGRect(x: origin.x, y: origin.y, width: width.rounded(.up),
                           height: lineHeight * CGFloat(lines.count))
        return TextLayout(lines: lines, frame: frame, ascent: ascent, lineHeight: lineHeight, fontSize: fontSize)
    }

    private static func visibleWidth(_ line: CTLine) -> CGFloat {
        CGFloat(CTLineGetTypographicBounds(line, nil, nil, nil) - CTLineGetTrailingWhitespaceWidth(line))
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

    /// Pixelation of a turned area: `rect` is upright in the context, which is already turned by
    /// `turn`, so the blocks follow the shape. The original under the turned area is sampled into
    /// one pixel per block, then drawn back without interpolation.
    private func drawPixelated(_ original: CGImage, rect r: CGRect, turn: CGAffineTransform, in ctx: CGContext) {
        guard r.width >= 1, r.height >= 1, r.width.isFinite, r.height.isFinite else { return }
        let w = max(1, Int((r.width / pixelBlock).rounded(.up))), h = max(1, Int((r.height / pixelBlock).rounded(.up)))
        guard let small = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: 0,
                                    space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                    bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue)
        else { return }
        small.interpolationQuality = .medium
        // From the bitmap (y-up) to the shape's upright frame (y-down), then into the image.
        small.translateBy(x: 0, y: CGFloat(h))
        small.scaleBy(x: CGFloat(w) / r.width, y: -CGFloat(h) / r.height)
        small.translateBy(x: -r.minX, y: -r.minY)
        small.concatenate(turn.inverted())
        let H = CGFloat(original.height)
        small.translateBy(x: 0, y: H)
        small.scaleBy(x: 1, y: -1)
        small.draw(original, in: CGRect(x: 0, y: 0, width: CGFloat(original.width), height: H))
        guard let tiny = small.makeImage() else { return }
        ctx.saveGState()
        ctx.interpolationQuality = .none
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

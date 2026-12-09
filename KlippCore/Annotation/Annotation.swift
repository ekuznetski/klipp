import CoreGraphics
import Foundation

/// Colour stored as plain components so documents stay readable and stable across macOS versions.
public struct RGBA: Codable, Equatable, Hashable, Sendable {
    public var r, g, b, a: Double
    public init(_ r: Double, _ g: Double, _ b: Double, _ a: Double = 1) { (self.r, self.g, self.b, self.a) = (r, g, b, a) }
    public var cgColor: CGColor { CGColor(srgbRed: r, green: g, blue: b, alpha: a) }
    /// Perceived brightness; light colours get dark text on a text background.
    public var isLight: Bool { 0.299 * r + 0.587 * g + 0.114 * b > 0.6 }

    public static let palette: [RGBA] = [
        RGBA(1, 0.231, 0.188), RGBA(1, 0.584, 0), RGBA(1, 0.8, 0), RGBA(0.204, 0.78, 0.349),
        RGBA(0, 0.478, 1), RGBA(0, 0, 0), RGBA(1, 1, 1),
    ]

    /// The "more colours" grid: 3 rows of 8 (vivid, deep, light and greys).
    public static let extendedPalette: [RGBA] = [
        "#FF3B30", "#FF9500", "#FFCC00", "#34C759", "#00C7BE", "#007AFF", "#AF52DE", "#FF2D55",
        "#B3261E", "#A2845E", "#8E8E00", "#1E7B34", "#00727A", "#1C3FAA", "#5E2B97", "#C2185B",
        "#FFF59D", "#C8E6C9", "#BBDEFB", "#F8BBD0", "#FFFFFF", "#C7C7CC", "#8E8E93", "#3A3A3C",
    ].compactMap(RGBA.init(hex:))

    /// "#RRGGBB" in sRGB, as designers and CSS write it.
    public var hex: String {
        func c(_ v: Double) -> Int { Int((min(max(v, 0), 1) * 255).rounded()) }
        return String(format: "#%02X%02X%02X", c(r), c(g), c(b))
    }

    public init?(hex: String) {
        let s = hex.hasPrefix("#") ? String(hex.dropFirst()) : hex
        guard s.count == 6, s.allSatisfy(\.isHexDigit), let v = UInt32(s, radix: 16) else { return nil }
        self.init(Double(v >> 16 & 0xFF) / 255, Double(v >> 8 & 0xFF) / 255, Double(v & 0xFF) / 255)
    }

    /// The sRGB colour of one pixel of `image` (top-left origin), or nil outside it.
    public static func pixel(_ image: CGImage, at p: CGPoint) -> RGBA? {
        // Compare before converting: Int() traps on NaN, infinity and huge values.
        guard p.x >= 0, p.y >= 0, p.x < CGFloat(image.width), p.y < CGFloat(image.height) else { return nil }
        let x = Int(p.x.rounded(.down)), y = Int(p.y.rounded(.down))
        guard let one = image.cropping(to: CGRect(x: x, y: y, width: 1, height: 1)),
              let ctx = CGContext(data: nil, width: 1, height: 1, bitsPerComponent: 8, bytesPerRow: 4,
                                  space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                  bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue),
              let data = ctx.data else { return nil }
        ctx.draw(one, in: CGRect(x: 0, y: 0, width: 1, height: 1))
        let px = data.assumingMemoryBound(to: UInt8.self)
        return RGBA(Double(px[0]) / 255, Double(px[1]) / 255, Double(px[2]) / 255)
    }
}

/// Line width and text size step. Values are in points; the document scale turns them into pixels.
public enum SizeLevel: String, Codable, CaseIterable, Sendable {
    case small, medium, large
    public var lineWidth: CGFloat { switch self { case .small: 2; case .medium: 4; case .large: 7 } }
    public var fontSize: CGFloat { switch self { case .small: 14; case .medium: 20; case .large: 30 } }
}

public enum Tool: String, Codable, CaseIterable, Sendable {
    case select, arrow, pen, marker, rectangle, text, counter, pixelate, spotlight, eyedropper, crop
}

/// How an arrow looks: a filled head (classic), drawn by hand with a pen (ink), or a chevron (open).
public enum ArrowStyle: String, Codable, CaseIterable, Sendable { case classic, ink, open }

/// What the hide tool (B) draws.
public enum RedactMode: String, Codable, CaseIterable, Sendable { case pixelate, solid }

public struct Annotation: Codable, Equatable, Identifiable, Sendable {
    public enum Kind: Codable, Equatable, Sendable {
        case arrow(from: CGPoint, to: CGPoint)
        /// `penVersion` pins how the stroke is drawn, so retuning the pen never changes saved strokes.
        case pen(points: [CGPoint], style: PenStyle, strength: Double, penVersion: Int)
        case rectangle(CGRect)
        case ellipse(CGRect)
        case text(origin: CGPoint, string: String)
        case pixelate(CGRect)
        /// Solid fill in the annotation colour: hides text completely, unlike pixelation.
        case solid(CGRect)
        /// Numbered step marker: a filled circle with its number.
        case counter(center: CGPoint, number: Int)
        /// Highlighter: a wide translucent stroke.
        case marker(points: [CGPoint])
        /// Spotlight: everything outside the spotlights is dimmed.
        case spotlight(CGRect)
    }

    public var id: UUID
    public var kind: Kind
    public var color: RGBA
    public var size: SizeLevel
    /// Tip of a comic-style tail pulled out of a text's background; nil for no tail.
    public var tail: CGPoint?
    /// Where the tail leaves the background, relative to the text's origin; nil for its centre.
    public var tailBase: CGPoint?
    /// Arrows only; nil is the classic style, so older documents read unchanged.
    public var arrowStyle: ArrowStyle?
    /// Arrows only: how far the curve bulges sideways, as a share of the arrow's length (the
    /// quadratic control point's offset; the curve's middle sits at half of it). nil is straight,
    /// or the ink style's own slight bow. Relative, so moving an end keeps the shape of the bend.
    public var bend: Double?
    /// Turn in radians, clockwise on screen, of a rectangle-like shape (about its centre) or a text
    /// (about its origin); nil is upright. Arrows, strokes and markers store turned points instead.
    public var rotation: Double?

    public init(id: UUID = UUID(), kind: Kind, color: RGBA, size: SizeLevel) {
        (self.id, self.kind, self.color, self.size) = (id, kind, color, size)
    }

    /// A highlighter stroke: drawn with the other strokes of its colour, under every other shape.
    public var isMarker: Bool {
        if case .marker = kind { true } else { false }
    }

    /// The mode of a hide shape (pixelate or solid fill); nil for any other shape.
    public var redactMode: RedactMode? {
        switch kind {
        case .pixelate: .pixelate
        case .solid: .solid
        default: nil
        }
    }

    /// The same hide shape in another mode, over the same rect; other shapes come back unchanged.
    public func with(redactMode mode: RedactMode) -> Annotation {
        var copy = self
        switch kind {
        case .pixelate(let r), .solid(let r): copy.kind = mode == .solid ? .solid(r) : .pixelate(r)
        default: break
        }
        return copy
    }

    public func moved(by d: CGVector) -> Annotation {
        var copy = self
        func m(_ p: CGPoint) -> CGPoint { CGPoint(x: p.x + d.dx, y: p.y + d.dy) }
        switch kind {
        case .arrow(let a, let b): copy.kind = .arrow(from: m(a), to: m(b))
        case .pen(let pts, let s, let k, let v): copy.kind = .pen(points: pts.map(m), style: s, strength: k, penVersion: v)
        case .rectangle(let r): copy.kind = .rectangle(r.offsetBy(dx: d.dx, dy: d.dy))
        case .ellipse(let r): copy.kind = .ellipse(r.offsetBy(dx: d.dx, dy: d.dy))
        case .text(let o, let s): copy.kind = .text(origin: m(o), string: s)
        case .pixelate(let r): copy.kind = .pixelate(r.offsetBy(dx: d.dx, dy: d.dy))
        case .solid(let r): copy.kind = .solid(r.offsetBy(dx: d.dx, dy: d.dy))
        case .counter(let c, let n): copy.kind = .counter(center: m(c), number: n)
        case .marker(let pts): copy.kind = .marker(points: pts.map(m))
        case .spotlight(let r): copy.kind = .spotlight(r.offsetBy(dx: d.dx, dy: d.dy))
        }
        copy.tail = tail.map(m)
        return copy
    }

    /// The shape turned by `angle` radians (clockwise on screen) about `c`. Points are turned;
    /// rectangle-like shapes and texts keep their own geometry and add to `rotation`.
    public func rotated(by angle: Double, about c: CGPoint) -> Annotation {
        var copy = self
        let t = CGAffineTransform(translationX: c.x, y: c.y).rotated(by: angle).translatedBy(x: -c.x, y: -c.y)
        func r(_ p: CGPoint) -> CGPoint { p.applying(t) }
        func turned(_ rect: CGRect) -> CGRect {
            let s = rect.standardized, m = r(CGPoint(x: s.midX, y: s.midY))
            return s.offsetBy(dx: m.x - s.midX, dy: m.y - s.midY)
        }
        func spin() {
            let total = remainder((rotation ?? 0) + angle, 2 * .pi)
            copy.rotation = abs(total) < 1e-9 ? nil : total
        }
        switch kind {
        case .arrow(let a, let b): copy.kind = .arrow(from: r(a), to: r(b))
        case .pen(let pts, let s, let k, let v): copy.kind = .pen(points: pts.map(r), style: s, strength: k, penVersion: v)
        case .marker(let pts): copy.kind = .marker(points: pts.map(r))
        case .counter(let p, let n): copy.kind = .counter(center: r(p), number: n)
        case .rectangle(let x): copy.kind = .rectangle(turned(x)); spin()
        case .ellipse(let x): copy.kind = .ellipse(turned(x)); spin()
        case .pixelate(let x): copy.kind = .pixelate(turned(x)); spin()
        case .solid(let x): copy.kind = .solid(turned(x)); spin()
        case .spotlight(let x): copy.kind = .spotlight(turned(x)); spin()
        case .text(let o, let s): copy.kind = .text(origin: r(o), string: s); spin()
        }
        copy.tail = tail.map(r)
        return copy
    }
}

/// Everything the editor saves next to a screenshot. Coordinates are image pixels, origin top-left.
public struct AnnotationDocument: Codable, Equatable, Sendable {
    public static let currentVersion = 1
    public static let currentPenVersion = 1

    public var version: Int
    /// Pixels per point of the screenshot (2 on Retina); sizes are given in points.
    public var scale: Double
    public var shapes: [Annotation]
    /// Visible part of the screenshot in pixels; nil shows all. The original is never cut.
    public var crop: CGRect?

    public init(scale: Double, shapes: [Annotation] = [], crop: CGRect? = nil) {
        (version, self.scale, self.shapes, self.crop) = (Self.currentVersion, scale, shapes, crop)
    }

    enum CodingKeys: String, CodingKey { case version, scale, shapes, crop }

    /// Files written before the editor existed have no scale; the caller supplies it from the image.
    public static func decode(_ data: Data, fallbackScale: Double) throws -> AnnotationDocument {
        struct Loose: Decodable { var version: Int?; var scale: Double?; var shapes: [Annotation]?; var crop: CGRect? }
        let loose = try JSONDecoder().decode(Loose.self, from: data)
        var doc = AnnotationDocument(scale: loose.scale ?? fallbackScale, shapes: loose.shapes ?? [], crop: loose.crop)
        doc.version = loose.version ?? Self.currentVersion
        return doc
    }

    public func encoded() throws -> Data {
        let e = JSONEncoder()
        e.outputFormatting = [.sortedKeys]
        return try e.encode(self)
    }
}

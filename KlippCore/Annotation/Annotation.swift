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
}

/// Line width and text size step. Values are in points; the document scale turns them into pixels.
public enum SizeLevel: String, Codable, CaseIterable, Sendable {
    case small, medium, large
    public var lineWidth: CGFloat { switch self { case .small: 2; case .medium: 4; case .large: 7 } }
    public var fontSize: CGFloat { switch self { case .small: 14; case .medium: 20; case .large: 30 } }
}

public enum Tool: String, Codable, CaseIterable, Sendable { case select, arrow, pen, rectangle, text, pixelate, crop }

/// What the hide tool (B) draws.
public enum RedactMode: String, Codable, CaseIterable, Sendable { case pixelate, solid }

public struct Annotation: Codable, Equatable, Identifiable, Sendable {
    public enum Kind: Codable, Equatable, Sendable {
        case arrow(from: CGPoint, to: CGPoint)
        /// `penVersion` pins how the stroke is drawn, so retuning the pen never changes saved strokes.
        case pen(points: [CGPoint], style: PenStyle, strength: Double, penVersion: Int)
        case rectangle(CGRect)
        case text(origin: CGPoint, string: String)
        case pixelate(CGRect)
        /// Solid fill in the annotation colour: hides text completely, unlike pixelation.
        case solid(CGRect)
    }

    public var id: UUID
    public var kind: Kind
    public var color: RGBA
    public var size: SizeLevel
    /// Tip of a comic-style tail pulled out of a text's background; nil for no tail.
    public var tail: CGPoint?

    public init(id: UUID = UUID(), kind: Kind, color: RGBA, size: SizeLevel) {
        (self.id, self.kind, self.color, self.size) = (id, kind, color, size)
    }

    public func moved(by d: CGVector) -> Annotation {
        var copy = self
        func m(_ p: CGPoint) -> CGPoint { CGPoint(x: p.x + d.dx, y: p.y + d.dy) }
        switch kind {
        case .arrow(let a, let b): copy.kind = .arrow(from: m(a), to: m(b))
        case .pen(let pts, let s, let k, let v): copy.kind = .pen(points: pts.map(m), style: s, strength: k, penVersion: v)
        case .rectangle(let r): copy.kind = .rectangle(r.offsetBy(dx: d.dx, dy: d.dy))
        case .text(let o, let s): copy.kind = .text(origin: m(o), string: s)
        case .pixelate(let r): copy.kind = .pixelate(r.offsetBy(dx: d.dx, dy: d.dy))
        case .solid(let r): copy.kind = .solid(r.offsetBy(dx: d.dx, dy: d.dy))
        }
        copy.tail = tail.map(m)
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

import CoreGraphics

/// The three pen variants the owner picked on the bench, in order of preference.
/// Each stroke stores its own style and strength, so switching the pen never changes old strokes.
public enum PenStyle: String, Codable, CaseIterable, Sendable {
    case smooth        // exponential smoothing + Catmull-Rom curve (default)
    case ink           // perfect-freehand, width follows speed
    case even          // perfect-freehand, constant width

    public static let defaultStrength = 0.3
}

public enum PenRenderer {
    /// How to paint the path returned by `path`.
    public enum Paint { case stroke(width: CGFloat), fill }

    /// Path for a stroke through raw `points`. `strength` is 0...1; `isComplete` is false while the
    /// mouse is still down (perfect-freehand closes the end cap differently for a finished stroke).
    public static func path(_ points: [CGPoint], style: PenStyle, strength: Double, width: CGFloat,
                     isComplete: Bool) -> (CGPath, Paint) {
        let points = points.filter { $0.x.isFinite && $0.y.isFinite }
        let strength = strength.isFinite ? min(max(strength, 0), 1) : PenStyle.defaultStrength
        if style == .smooth, let p = points.first, points.allSatisfy({ $0 == p }) {
            // A click with no movement: a round dot as wide as the line.
            return (CGPath(ellipseIn: CGRect(x: p.x - width / 2, y: p.y - width / 2, width: width, height: width),
                           transform: nil), .fill)
        }
        switch style {
        case .smooth:
            let smoothed = StrokeSmoothing.exponential(points, alpha: 1 - 0.92 * strength)
            return (StrokeSmoothing.catmullRomPath(smoothed), .stroke(width: width))
        case .ink, .even:
            var o = PerfectFreehand.Options()
            o.size = style == .even ? width : 1 + width * 1.5
            o.thinning = style == .even ? 0 : 0.65
            o.simulatePressure = style == .ink
            o.smoothing = 0.5
            o.streamline = strength * 0.95
            o.last = isComplete
            return (PerfectFreehand.path(points, o), .fill)
        }
    }

    public static func draw(_ points: [CGPoint], style: PenStyle, strength: Double, width: CGFloat,
                     color: CGColor, isComplete: Bool, in ctx: CGContext) {
        let (path, paint) = self.path(points, style: style, strength: strength, width: width, isComplete: isComplete)
        ctx.saveGState()
        ctx.addPath(path)
        switch paint {
        case .stroke(let w):
            ctx.setStrokeColor(color)
            ctx.setLineWidth(w)
            ctx.setLineCap(.round)
            ctx.setLineJoin(.round)
            ctx.strokePath()
        case .fill:
            ctx.setFillColor(color)
            ctx.fillPath()
        }
        ctx.restoreGState()
    }
}

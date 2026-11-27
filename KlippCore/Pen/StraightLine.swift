import CoreGraphics
import Foundation

/// A pen stroke turned into a straight line: the stroke held still for a moment becomes a line from
/// its start to the cursor (like Apple Markup and Procreate QuickShape). Points are spread evenly
/// along it so every pen style renders it as a stroke of that style, not as two dots.
public enum StraightLine {
    /// Angle step when snapping, in degrees (horizontal, vertical, diagonals and between).
    public static let snapStep: Double = 15

    /// The line's end point, its angle rounded to `snapStep` when `snap` is set; length is kept.
    public static func end(from start: CGPoint, to p: CGPoint, snap: Bool) -> CGPoint {
        guard snap else { return p }
        let dx = p.x - start.x, dy = p.y - start.y
        let length = hypot(dx, dy)
        guard length > 0 else { return p }
        let step = snapStep * .pi / 180
        let angle = (atan2(dy, dx) / step).rounded() * step
        return CGPoint(x: start.x + length * cos(angle), y: start.y + length * sin(angle))
    }

    /// Evenly spaced points from `start` to `end`, at most `spacing` apart, both ends included.
    public static func points(from start: CGPoint, to end: CGPoint, spacing: CGFloat) -> [CGPoint] {
        let length = hypot(end.x - start.x, end.y - start.y)
        let n = max(1, Int((length / max(spacing, 0.5)).rounded(.up)))
        return (0...n).map { i in
            let t = CGFloat(i) / CGFloat(n)
            return CGPoint(x: start.x + (end.x - start.x) * t, y: start.y + (end.y - start.y) * t)
        }
    }

    /// Index where the last straight stretch of a stroke starts: the stroke from there to its end
    /// stays within `tolerance` of a straight line. 0 means the whole stroke is about straight; for
    /// a complex stroke only the part after its last turn is.
    /// `tolerance` maps the stretch's length to the allowed sideways deviation.
    public static func straightTailStart(_ points: [CGPoint], tolerance: (CGFloat) -> CGFloat) -> Int {
        guard points.count > 2, let end = points.last else { return 0 }
        var start = points.count - 2
        // Grow the stretch backwards until it stops being straight.
        while start > 0 {
            let candidate = start - 1
            if isStraight(points[candidate...], end: end, tolerance: tolerance) { start = candidate } else { break }
        }
        return start
    }

    private static func isStraight(_ pts: ArraySlice<CGPoint>, end: CGPoint, tolerance: (CGFloat) -> CGFloat) -> Bool {
        guard let a = pts.first else { return true }
        let dx = end.x - a.x, dy = end.y - a.y
        let length = hypot(dx, dy)
        guard length > 0 else { return true }
        let limit = tolerance(length)
        // Sideways distance of every point from the chord, and nothing far behind its start.
        return pts.allSatisfy { p in
            abs((p.x - a.x) * dy - (p.y - a.y) * dx) / length <= limit
                && ((p.x - a.x) * dx + (p.y - a.y) * dy) / length >= -limit
        }
    }
}

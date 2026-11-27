import CoreGraphics

/// Pen smoothing building blocks. Every function is pure: the same raw points always
/// give the same output, so a stroke can be re-rendered from its raw points at any time.
enum StrokeSmoothing {
    /// Exponential moving average with factor `alpha` in (0, 1]; 1 means no smoothing.
    static func exponential(_ points: [CGPoint], alpha: CGFloat) -> [CGPoint] {
        guard var s = points.first else { return [] }
        var out = [s]
        for p in points.dropFirst() {
            s = CGPoint(x: s.x + alpha * (p.x - s.x), y: s.y + alpha * (p.y - s.y))
            out.append(s)
        }
        if let last = points.last, last != out.last { out.append(last) }
        return out
    }

    /// Smooth open path through every point (uniform Catmull-Rom converted to cubic Beziers).
    static func catmullRomPath(_ points: [CGPoint]) -> CGPath {
        let path = CGMutablePath()
        guard let first = points.first else { return path }
        path.move(to: first)
        guard points.count > 2 else {
            points.dropFirst().forEach { path.addLine(to: $0) }
            return path
        }
        for i in 0..<(points.count - 1) {
            let p0 = points[max(i - 1, 0)]
            let p1 = points[i]
            let p2 = points[i + 1]
            let p3 = points[min(i + 2, points.count - 1)]
            let c1 = CGPoint(x: p1.x + (p2.x - p0.x) / 6, y: p1.y + (p2.y - p0.y) / 6)
            let c2 = CGPoint(x: p2.x - (p3.x - p1.x) / 6, y: p2.y - (p3.y - p1.y) / 6)
            path.addCurve(to: p2, control1: c1, control2: c2)
        }
        return path
    }
}

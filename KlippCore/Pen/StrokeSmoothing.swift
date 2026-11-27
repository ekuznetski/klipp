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

    /// Smooth open path through every point: centripetal Catmull-Rom (alpha 0.5) converted to
    /// cubic Beziers. Unlike the uniform variant it does not overshoot or loop when neighbouring
    /// points are unevenly spaced, which happens at the start and end of a smoothed stroke.
    static func catmullRomPath(_ input: [CGPoint]) -> CGPath {
        var points: [CGPoint] = []
        for p in input where p != points.last { points.append(p) }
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
            let d1 = hypot(p1.x - p0.x, p1.y - p0.y)
            let d2 = hypot(p2.x - p1.x, p2.y - p1.y)
            let d3 = hypot(p3.x - p2.x, p3.y - p2.y)
            let (r1, r2, r3) = (d1.squareRoot(), d2.squareRoot(), d3.squareRoot())
            var c1 = p1, c2 = p2
            if d1 > 0 {
                let k = 2 * d1 + 3 * r1 * r2 + d2, m = 3 * r1 * (r1 + r2)
                c1 = CGPoint(x: (d1 * p2.x - d2 * p0.x + k * p1.x) / m, y: (d1 * p2.y - d2 * p0.y + k * p1.y) / m)
            }
            if d3 > 0 {
                let k = 2 * d3 + 3 * r3 * r2 + d2, m = 3 * r3 * (r3 + r2)
                c2 = CGPoint(x: (d3 * p1.x - d2 * p3.x + k * p2.x) / m, y: (d3 * p1.y - d2 * p3.y + k * p2.y) / m)
            }
            path.addCurve(to: p2, control1: c1, control2: c2)
        }
        return path
    }
}

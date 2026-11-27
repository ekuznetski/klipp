import CoreGraphics

/// Candidate pen smoothing algorithms. Every function is pure: the same raw points always
/// give the same output, so a stroke can be re-rendered from its raw points at any time.
enum StrokeSmoothing {
    /// Lazy brush: the brush trails the cursor on a string of `radius` points and only moves
    /// when the string is taut, which removes hand jitter without rounding real corners.
    static func lazyBrush(_ points: [CGPoint], radius: CGFloat) -> [CGPoint] {
        guard var brush = points.first else { return [] }
        var out = [brush]
        for p in points.dropFirst() {
            let dx = p.x - brush.x, dy = p.y - brush.y
            let d = (dx * dx + dy * dy).squareRoot()
            guard d > radius else { continue }
            let t = (d - radius) / d
            brush = CGPoint(x: brush.x + dx * t, y: brush.y + dy * t)
            out.append(brush)
        }
        if let last = points.last, last != out.last { out.append(last) }
        return out
    }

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

    /// Ramer-Douglas-Peucker simplification: drops points closer than `epsilon` to the line
    /// through their neighbours.
    static func simplify(_ points: [CGPoint], epsilon: CGFloat) -> [CGPoint] {
        guard points.count > 2, epsilon > 0 else { return points }
        var keep = [Bool](repeating: false, count: points.count)
        keep[0] = true
        keep[points.count - 1] = true
        var stack = [(0, points.count - 1)]
        while let (a, b) = stack.popLast() {
            var maxD: CGFloat = 0
            var index = a
            for i in (a + 1)..<b {
                let d = distance(points[i], toSegment: points[a], points[b])
                if d > maxD { maxD = d; index = i }
            }
            if maxD > epsilon {
                keep[index] = true
                stack.append((a, index))
                stack.append((index, b))
            }
        }
        return points.indices.filter { keep[$0] }.map { points[$0] }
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

    private static func distance(_ p: CGPoint, toSegment a: CGPoint, _ b: CGPoint) -> CGFloat {
        let dx = b.x - a.x, dy = b.y - a.y
        let len2 = dx * dx + dy * dy
        guard len2 > 0 else { return hypot(p.x - a.x, p.y - a.y) }
        let t = max(0, min(1, ((p.x - a.x) * dx + (p.y - a.y) * dy) / len2))
        return hypot(p.x - (a.x + t * dx), p.y - (a.y + t * dy))
    }
}

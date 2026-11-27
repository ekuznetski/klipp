import CoreGraphics
import Foundation

/// Recognises a closed hand-drawn rectangle or ellipse, so a pen stroke held still can snap to a
/// clean shape (as in Shottr and Apple Markup). Axis-aligned shapes only; nil when unsure.
public enum ShapeRecognizer {
    public enum Shape: Equatable, Sendable {
        case rectangle(CGRect)
        case ellipse(CGRect)
        /// A tilted ellipse: centre, radii along its own axes, and the angle of the first axis.
        case rotatedEllipse(center: CGPoint, radii: CGSize, angle: CGFloat)
    }

    /// The measurements behind a decision, for the log.
    public struct Analysis: CustomStringConvertible, Sendable {
        public var points = 0, closedGap: CGFloat = 0, closedLimit: CGFloat = 0
        public var ellipseError: CGFloat = 0, rectangleError: CGFloat = 0
        public var corners = 0, sectors = 0
        public var sweep: CGFloat = 0, tilt: CGFloat = 0
        public var result: Shape?
        public var description: String {
            String(format: "points=%d gap=%.0f/%.0f sweep=%.0f tilt=%.0f ellipse=%.3f rect=%.3f corners=%d/4 sectors=%d/8 -> %@",
                   points, closedGap, closedLimit, sweep * 180 / .pi, tilt * 180 / .pi, ellipseError, rectangleError, corners, sectors,
                   result.map { "\($0)" } ?? "none")
        }
    }

    public static func recognize(_ points: [CGPoint]) -> Shape? { analyze(points).result }

    public static func analyze(_ points: [CGPoint]) -> Analysis {
        var a = Analysis()
        a.points = points.count
        guard points.count >= 8, let first = points.first, let last = points.last else { return a }
        let box = points.reduce(CGRect(origin: first, size: .zero)) { $0.union(CGRect(origin: $1, size: .zero)) }
        guard box.width > 12, box.height > 12 else { return a }
        let length = zip(points, points.dropFirst()).reduce(0) { $0 + hypot($1.1.x - $1.0.x, $1.1.y - $1.0.y) }
        // Closed: the end comes back near the start.
        a.closedGap = hypot(last.x - first.x, last.y - first.y)
        a.closedLimit = max(0.25 * hypot(box.width, box.height), 0.12 * length)
        let fit = fitEllipse(points)
        a.tilt = fit.angle
        a.ellipseError = fit.error
        a.rectangleError = rectangleError(points, box)
        a.corners = cornersReached(points, box)
        a.sectors = fit.sectors
        a.sweep = sweep(points, around: fit.center)
        // Closed: the end comes back near the start, or the stroke went (nearly) all the way round,
        // even if it overshoots past its start.
        guard a.closedGap <= a.closedLimit || abs(a.sweep) >= 1.83 * .pi else { return a }
        let rectOK = a.rectangleError < 0.1 && (a.corners == 4 || (a.corners == 3 && a.rectangleError < 0.07))
        let ellipseOK = a.ellipseError < 0.16 && a.sectors >= 7
        let ellipse: Shape
        // Nearly upright: a plain ellipse with handles. Tilted: a clean tilted ellipse.
        if abs(sin(2 * fit.angle)) < sin(2 * 10 * CGFloat.pi / 180) {
            let swap = abs(cos(fit.angle)) < 0.5
            let rx = swap ? fit.radii.height : fit.radii.width, ry = swap ? fit.radii.width : fit.radii.height
            ellipse = .ellipse(CGRect(x: fit.center.x - rx, y: fit.center.y - ry, width: 2 * rx, height: 2 * ry))
        } else {
            ellipse = .rotatedEllipse(center: fit.center, radii: fit.radii, angle: fit.angle)
        }
        switch (rectOK, ellipseOK) {
        case (true, true): a.result = a.rectangleError * 1.5 < a.ellipseError ? .rectangle(box) : ellipse
        case (true, false): a.result = .rectangle(box)
        case (false, true): a.result = ellipse
        default: break
        }
        return a
    }

    /// Mean distance from the nearest side of the box, relative to its smaller side.
    static func rectangleError(_ pts: [CGPoint], _ box: CGRect) -> CGFloat {
        let s = min(box.width, box.height)
        return pts.reduce(0) { sum, p in
            sum + min(abs(p.x - box.minX), abs(p.x - box.maxX), abs(p.y - box.minY), abs(p.y - box.maxY)) / s
        } / CGFloat(pts.count)
    }

    /// How many corners of the box the stroke passes near: a drawn rectangle reaches all four.
    static func cornersReached(_ pts: [CGPoint], _ box: CGRect) -> Int {
        let reach = 0.22 * min(box.width, box.height)
        let corners = [CGPoint(x: box.minX, y: box.minY), CGPoint(x: box.maxX, y: box.minY),
                       CGPoint(x: box.maxX, y: box.maxY), CGPoint(x: box.minX, y: box.maxY)]
        return corners.filter { c in pts.contains { hypot($0.x - c.x, $0.y - c.y) <= reach } }.count
    }


    /// An ellipse fitted along the stroke's principal axes (so it may be tilted): its centre, radii,
    /// tilt, mean relative distance of the points from it, and the eighths of it the stroke covers.
    static func fitEllipse(_ pts: [CGPoint]) -> (center: CGPoint, radii: CGSize, angle: CGFloat, error: CGFloat, sectors: Int) {
        let n = CGFloat(pts.count)
        let mx = pts.reduce(0) { $0 + $1.x } / n, my = pts.reduce(0) { $0 + $1.y } / n
        var sxx: CGFloat = 0, syy: CGFloat = 0, sxy: CGFloat = 0
        for p in pts { sxx += (p.x - mx) * (p.x - mx); syy += (p.y - my) * (p.y - my); sxy += (p.x - mx) * (p.y - my) }
        let angle = 0.5 * atan2(2 * sxy, sxx - syy)
        let c = cos(angle), s = sin(angle)
        // Extents along the axes give the size and centre (the mean is biased by uneven drawing speed).
        let u = pts.map { ($0.x - mx) * c + ($0.y - my) * s }, v = pts.map { -($0.x - mx) * s + ($0.y - my) * c }
        let (u0, u1, v0, v1) = (u.min()!, u.max()!, v.min()!, v.max()!)
        let ra = max((u1 - u0) / 2, 1), rb = max((v1 - v0) / 2, 1)
        let cu = (u0 + u1) / 2, cv = (v0 + v1) / 2
        let center = CGPoint(x: mx + cu * c - cv * s, y: my + cu * s + cv * c)
        var error: CGFloat = 0
        var seen = Set<Int>()
        for (pu, pv) in zip(u, v) {
            let x = (pu - cu) / ra, y = (pv - cv) / rb
            error += abs((x * x + y * y).squareRoot() - 1)
            seen.insert(Int(((atan2(y, x) + .pi) / (2 * .pi) * 8).rounded(.down)) % 8)
        }
        return (center, CGSize(width: ra, height: rb), angle, error / n, seen.count)
    }

    /// Total angle the stroke turns around `c` (positive or negative), 2π for one full loop.
    static func sweep(_ pts: [CGPoint], around c: CGPoint) -> CGFloat {
        var total: CGFloat = 0
        var prev = atan2(pts[0].y - c.y, pts[0].x - c.x)
        for p in pts.dropFirst() {
            let a = atan2(p.y - c.y, p.x - c.x)
            var d = a - prev
            if d > .pi { d -= 2 * .pi } else if d < -.pi { d += 2 * .pi }
            total += d
            prev = a
        }
        return total
    }

    /// Points of a clean (possibly tilted) ellipse, closed, at most about `spacing` apart.
    public static func ellipsePoints(center: CGPoint, radii: CGSize, angle: CGFloat, spacing: CGFloat) -> [CGPoint] {
        let perimeter = 2 * .pi * ((radii.width * radii.width + radii.height * radii.height) / 2).squareRoot()
        let n = max(24, Int(perimeter / max(spacing, 1)))
        let c = cos(angle), s = sin(angle)
        return (0...n).map { i in
            let t = CGFloat(i) / CGFloat(n) * 2 * .pi
            let x = radii.width * cos(t), y = radii.height * sin(t)
            return CGPoint(x: center.x + x * c - y * s, y: center.y + x * s + y * c)
        }
    }
}

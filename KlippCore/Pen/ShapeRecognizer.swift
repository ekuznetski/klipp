import CoreGraphics
import Foundation

/// Recognises a closed hand-drawn rectangle or ellipse, so a pen stroke held still can snap to a
/// clean shape (as in Shottr and Apple Markup). Axis-aligned shapes only; nil when unsure.
public enum ShapeRecognizer {
    public enum Shape: Equatable, Sendable { case rectangle(CGRect), ellipse(CGRect) }

    /// The measurements behind a decision, for the log.
    public struct Analysis: CustomStringConvertible, Sendable {
        public var points = 0, closedGap: CGFloat = 0, closedLimit: CGFloat = 0
        public var ellipseError: CGFloat = 0, rectangleError: CGFloat = 0
        public var corners = 0, sectors = 0
        public var result: Shape?
        public var description: String {
            String(format: "points=%d gap=%.0f/%.0f ellipse=%.3f rect=%.3f corners=%d/4 sectors=%d/8 -> %@",
                   points, closedGap, closedLimit, ellipseError, rectangleError, corners, sectors,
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
        a.ellipseError = ellipseError(points, box)
        a.rectangleError = rectangleError(points, box)
        a.corners = cornersReached(points, box)
        a.sectors = sectorsCovered(points, box)
        guard a.closedGap <= a.closedLimit else { return a }
        let rectOK = a.rectangleError < 0.1 && a.corners == 4
        let ellipseOK = a.ellipseError < 0.16 && a.sectors >= 7
        switch (rectOK, ellipseOK) {
        case (true, true): a.result = a.rectangleError * 1.5 < a.ellipseError ? .rectangle(box) : .ellipse(box)
        case (true, false): a.result = .rectangle(box)
        case (false, true): a.result = .ellipse(box)
        default: break
        }
        return a
    }

    /// Mean distance from the ellipse inscribed in the box, relative to its radius.
    static func ellipseError(_ pts: [CGPoint], _ box: CGRect) -> CGFloat {
        let a = box.width / 2, b = box.height / 2, cx = box.midX, cy = box.midY
        return pts.reduce(0) { sum, p in
            let r = (pow((p.x - cx) / a, 2) + pow((p.y - cy) / b, 2)).squareRoot()
            return sum + abs(r - 1)
        } / CGFloat(pts.count)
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

    /// How many eighths of the circle around the centre the stroke passes through.
    static func sectorsCovered(_ pts: [CGPoint], _ box: CGRect) -> Int {
        var seen = Set<Int>()
        for p in pts {
            let angle = atan2((p.y - box.midY) / box.height, (p.x - box.midX) / box.width)
            seen.insert(Int(((angle + .pi) / (2 * .pi) * 8).rounded(.down)) % 8)
        }
        return seen.count
    }
}

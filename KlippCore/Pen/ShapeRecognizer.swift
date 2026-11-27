import CoreGraphics
import Foundation

/// Recognises a closed hand-drawn rectangle or ellipse, so a pen stroke held still can snap to a
/// clean shape (as in Shottr and Apple Markup). Axis-aligned shapes only; nil when unsure.
public enum ShapeRecognizer {
    public enum Shape: Equatable { case rectangle(CGRect), ellipse(CGRect) }

    public static func recognize(_ points: [CGPoint]) -> Shape? {
        guard points.count >= 8, let first = points.first, let last = points.last else { return nil }
        let box = points.reduce(CGRect(origin: first, size: .zero)) { $0.union(CGRect(origin: $1, size: .zero)) }
        guard box.width > 12, box.height > 12 else { return nil }
        let length = zip(points, points.dropFirst()).reduce(0) { $0 + hypot($1.1.x - $1.0.x, $1.1.y - $1.0.y) }
        // Closed: the end comes back near the start.
        guard hypot(last.x - first.x, last.y - first.y) <= max(0.2 * hypot(box.width, box.height), 0.1 * length) else { return nil }

        let ellipse = ellipseError(points, box), rectangle = rectangleError(points, box)
        let rectOK = rectangle < 0.08 && hasAllCorners(points, box)
        let ellipseOK = ellipse < 0.12 && coversAllAround(points, box)
        switch (rectOK, ellipseOK) {
        case (true, true): return rectangle * 1.5 < ellipse ? .rectangle(box) : .ellipse(box)
        case (true, false): return .rectangle(box)
        case (false, true): return .ellipse(box)
        default: return nil
        }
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

    /// A drawn rectangle passes near all four corners; an ellipse does not.
    static func hasAllCorners(_ pts: [CGPoint], _ box: CGRect) -> Bool {
        let reach = 0.18 * min(box.width, box.height)
        let corners = [CGPoint(x: box.minX, y: box.minY), CGPoint(x: box.maxX, y: box.minY),
                       CGPoint(x: box.maxX, y: box.maxY), CGPoint(x: box.minX, y: box.maxY)]
        return corners.allSatisfy { c in pts.contains { hypot($0.x - c.x, $0.y - c.y) <= reach } }
    }

    /// The stroke goes all the way round: every eighth of the circle around the centre has points.
    static func coversAllAround(_ pts: [CGPoint], _ box: CGRect) -> Bool {
        var seen = Set<Int>()
        for p in pts {
            let angle = atan2((p.y - box.midY) / box.height, (p.x - box.midX) / box.width)
            seen.insert(Int(((angle + .pi) / (2 * .pi) * 8).rounded(.down)) % 8)
        }
        return seen.count == 8
    }
}

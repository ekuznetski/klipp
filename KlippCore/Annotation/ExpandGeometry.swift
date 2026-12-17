import CoreGraphics

/// The frame of Expand: any part of the screen the screenshot was cut from, larger or smaller than
/// it. Everything is in the screenshot's own pixels, the screen frame lying around it.
public enum ExpandGeometry {
    /// `from` resized by dragging the sides in `edges` (minX, minY, maxX, maxY) to `point`. The sides
    /// stay on the screen and on whole pixels; dragging past the opposite side flips the frame, as
    /// in crop mode, and it never gets narrower than a pixel.
    public static func resized(_ from: CGRect, edges: (Bool, Bool, Bool, Bool), to point: CGPoint,
                               screen: CGRect) -> CGRect {
        let x = min(max(point.x.rounded(), screen.minX), screen.maxX)
        let y = min(max(point.y.rounded(), screen.minY), screen.maxY)
        let x0 = edges.0 ? x : from.minX, x1 = edges.2 ? x : from.maxX
        let y0 = edges.1 ? y : from.minY, y1 = edges.3 ? y : from.maxY
        var r = CGRect(x: min(x0, x1), y: min(y0, y1), width: abs(x1 - x0), height: abs(y1 - y0))
        r.size.width = max(r.width, 1)
        r.size.height = max(r.height, 1)
        return r
    }

    /// `from` moved by `d` on whole pixels, stopping at the screen's edges.
    public static func moved(_ from: CGRect, by d: CGVector, screen: CGRect) -> CGRect {
        let dx = min(max(d.dx.rounded(), screen.minX - from.minX), screen.maxX - from.maxX)
        let dy = min(max(d.dy.rounded(), screen.minY - from.minY), screen.maxY - from.maxY)
        return from.offsetBy(dx: dx, dy: dy)
    }
}

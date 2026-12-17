import CoreGraphics

/// The frame of an expansion: how far a screenshot may grow into the screen it was cut from.
/// Everything is in the screenshot's own pixels, the screen frame lying around it.
public enum ExpandGeometry {
    /// `from` resized by dragging the sides in `edges` (minX, minY, maxX, maxY) to `point`. Every side
    /// stays between the screenshot (an expansion never cuts it) and the screen's edge, on whole pixels.
    public static func resized(_ from: CGRect, edges: (Bool, Bool, Bool, Bool), to point: CGPoint,
                               image: CGRect, screen: CGRect) -> CGRect {
        func clamp(_ v: CGFloat, _ lo: CGFloat, _ hi: CGFloat) -> CGFloat { min(max(v.rounded(), lo), hi) }
        let minX = edges.0 ? clamp(point.x, screen.minX, image.minX) : from.minX
        let minY = edges.1 ? clamp(point.y, screen.minY, image.minY) : from.minY
        let maxX = edges.2 ? clamp(point.x, image.maxX, screen.maxX) : from.maxX
        let maxY = edges.3 ? clamp(point.y, image.maxY, screen.maxY) : from.maxY
        return CGRect(x: minX, y: minY, width: maxX - minX, height: maxY - minY)
    }
}

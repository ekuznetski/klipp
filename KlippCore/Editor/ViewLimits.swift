import CoreGraphics

/// Where the editor's view onto the canvas may go. The view moves freely, but stays on the document;
/// a view larger than the document may put the document anywhere inside it.
public enum ViewLimits {
    /// AppKit asks with an infinite origin to learn how far the view can scroll, so the answer is
    /// always a finite rectangle on the document.
    public static func constrain(_ proposed: CGRect, document: CGRect) -> CGRect {
        var r = proposed
        r.origin.x = clamp(r.origin.x, document.minX, document.maxX - r.width)
        r.origin.y = clamp(r.origin.y, document.minY, document.maxY - r.height)
        return r
    }

    private static func clamp(_ v: CGFloat, _ a: CGFloat, _ b: CGFloat) -> CGFloat {
        let lo = min(a, b), hi = max(a, b)
        guard !v.isNaN else { return lo }
        return min(max(v, lo), hi)
    }
}

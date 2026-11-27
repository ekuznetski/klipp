import CoreGraphics

/// Coordinate conversions for capture. Screen-local rects are in points with the origin at the
/// top-left of that screen (the overlay views are flipped).
public enum CaptureGeometry {
    /// Converts a window frame from CoreGraphics global coordinates (origin at the top-left of the
    /// primary display, y down) to screen-local flipped points for the screen at `screenFrame`
    /// (AppKit global coordinates: origin at the bottom-left of the primary display, y up).
    public static func localRect(fromGlobalTopLeft rect: CGRect, screenFrame: CGRect,
                                 primaryScreenHeight: CGFloat) -> CGRect {
        let screenTopInCG = primaryScreenHeight - screenFrame.maxY
        return CGRect(x: rect.minX - screenFrame.minX, y: rect.minY - screenTopInCG,
                      width: rect.width, height: rect.height)
    }

    /// Pixel rect inside the frozen image for a selection in screen-local points. Rounds outward
    /// to whole pixels and clamps to the image, so the crop never loses an edge row.
    public static func pixelRect(forSelection selection: CGRect, screenSize: CGSize,
                                 imageSize: CGSize) -> CGRect {
        guard screenSize.width > 0, screenSize.height > 0 else { return .null }
        let sx = imageSize.width / screenSize.width
        let sy = imageSize.height / screenSize.height
        let raw = CGRect(x: selection.minX * sx, y: selection.minY * sy,
                         width: selection.width * sx, height: selection.height * sy).standardized
        let outward = CGRect(x: raw.minX.rounded(.down), y: raw.minY.rounded(.down),
                             width: 0, height: 0)
        let rounded = CGRect(x: outward.minX, y: outward.minY,
                             width: raw.maxX.rounded(.up) - outward.minX,
                             height: raw.maxY.rounded(.up) - outward.minY)
        return rounded.intersection(CGRect(origin: .zero, size: imageSize))
    }

    /// Rectangle spanned by a drag, clamped to the screen bounds.
    public static func dragRect(from a: CGPoint, to b: CGPoint, bounds: CGRect) -> CGRect {
        let clamp = { (p: CGPoint) in
            CGPoint(x: min(max(p.x, bounds.minX), bounds.maxX), y: min(max(p.y, bounds.minY), bounds.maxY))
        }
        let p = clamp(a), q = clamp(b)
        return CGRect(x: min(p.x, q.x), y: min(p.y, q.y), width: abs(p.x - q.x), height: abs(p.y - q.y))
    }
}

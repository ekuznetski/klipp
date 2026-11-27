import CoreGraphics

/// The maths of the crop frame, in image pixels with the origin top-left. The crop is data in the
/// document; the original image is never cut.
public enum CropGeometry {
    /// Shortest side a crop may have, in points; smaller frames are discarded.
    public static let minSidePoints: CGFloat = 4

    /// The pixel rectangle the crop really covers on `canvas` (the image, enlarged for shapes past
    /// it): whole pixels, inside the canvas. Nil when it is empty or below one pixel, in which
    /// case the whole canvas is shown.
    public static func visibleArea(_ crop: CGRect?, in canvas: CGRect) -> CGRect? {
        guard let crop else { return nil }
        let r = crop.standardized.integral.intersection(canvas)
        return !r.isNull && r.width >= 1 && r.height >= 1 ? r : nil
    }

    /// Size in pixels of the image that rendering `crop` produces on `canvas`.
    public static func outputSize(_ crop: CGRect?, in canvas: CGRect) -> CGSize {
        (visibleArea(crop, in: canvas) ?? canvas).size
    }

    /// `crop` made a proper rectangle inside `bounds`, or nil when a side is shorter than the
    /// minimum for `scale` (pixels per point).
    public static func clamped(_ crop: CGRect, to bounds: CGRect, scale: CGFloat) -> CGRect? {
        let r = crop.standardized.intersection(bounds)
        let minSide = minSidePoints * scale
        return !r.isNull && r.width >= minSide && r.height >= minSide ? r : nil
    }
}

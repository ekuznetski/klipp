import CoreGraphics
import Foundation
import QuartzCore

/// The slight zoom of the screenshot inside the floating preview while the mouse is over it.
public enum PreviewHover {
    public static let scale: CGFloat = 1.05
    public static let duration: TimeInterval = 0.18
    /// The preview card is always this size (16:10), whatever the capture's proportions.
    public static let cardSize = CGSize(width: 240, height: 150)

    /// The part of the image that aspect-fill shows in a card, as a unit rect for `contentsRect`
    /// (centred; the excess on the long side is cropped).
    public static func fillCrop(imageSize: CGSize, cardSize: CGSize) -> CGRect {
        guard imageSize.width > 0, imageSize.height > 0 else { return CGRect(x: 0, y: 0, width: 1, height: 1) }
        let imageRatio = imageSize.width / imageSize.height
        let cardRatio = cardSize.width / cardSize.height
        if imageRatio > cardRatio {
            let w = cardRatio / imageRatio
            return CGRect(x: (1 - w) / 2, y: 0, width: w, height: 1)
        }
        let h = imageRatio / cardRatio
        return CGRect(x: 0, y: (1 - h) / 2, width: 1, height: h)
    }

    /// 1 when the preview must stay still (Reduce Motion, or not hovered).
    public static func factor(hovered: Bool, reduceMotion: Bool) -> CGFloat {
        hovered && !reduceMotion ? scale : 1
    }

    /// Scales a layer around its centre (a sublayer's default anchor point is its centre).
    public static func transform(factor s: CGFloat) -> CATransform3D {
        CATransform3DMakeScale(s, s, 1)
    }
}

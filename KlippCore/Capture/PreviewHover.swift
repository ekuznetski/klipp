import CoreGraphics
import Foundation
import QuartzCore

/// The slight grow of the floating preview while the mouse is over it.
public enum PreviewHover {
    public static let scale: CGFloat = 1.035
    public static let duration: TimeInterval = 0.18
    /// Transparent room around the card inside the panel, so the grown card is not clipped. Covers the
    /// growth of the largest card (240 pt wide: 4.2 pt per side).
    public static let margin: CGFloat = 6

    /// 1 when the preview must stay still (Reduce Motion, or not hovered).
    public static func factor(hovered: Bool, reduceMotion: Bool) -> CGFloat {
        hovered && !reduceMotion ? scale : 1
    }

    /// Scales a card of `size` around its centre. A view's layer is anchored at its corner, so the
    /// translation moves the centre back.
    public static func transform(factor s: CGFloat, size: CGSize) -> CATransform3D {
        CATransform3DConcat(CATransform3DMakeScale(s, s, 1),
                            CATransform3DMakeTranslation(size.width * (1 - s) / 2, size.height * (1 - s) / 2, 0))
    }
}

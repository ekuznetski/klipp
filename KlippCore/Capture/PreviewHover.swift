import CoreGraphics
import Foundation
import QuartzCore

/// The slight zoom of the screenshot inside the floating preview while the mouse is over it.
public enum PreviewHover {
    public static let scale: CGFloat = 1.05
    public static let duration: TimeInterval = 0.18

    /// 1 when the preview must stay still (Reduce Motion, or not hovered).
    public static func factor(hovered: Bool, reduceMotion: Bool) -> CGFloat {
        hovered && !reduceMotion ? scale : 1
    }

    /// Scales a layer around its centre (a sublayer's default anchor point is its centre).
    public static func transform(factor s: CGFloat) -> CATransform3D {
        CATransform3DMakeScale(s, s, 1)
    }
}

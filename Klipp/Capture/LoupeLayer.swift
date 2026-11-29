import AppKit

/// The capture loupe: a glass lens over the frozen frame, drawn entirely by one Metal render (one
/// rendering path, so the centre can never show a seam) with the crosshair on top.
///
/// Layer tree: host (soft shadow, unclipped) > clip (circle) > glass, crosshair.
@MainActor
final class LoupeLayer {
    static let size: CGFloat = 120
    static let zoom: CGFloat = 8
    private static let offset: CGFloat = 24

    /// Add this to the overlay's root layer.
    let host = CALayer()
    private let clip = CALayer()
    private let cross = CAShapeLayer()
    private let renderer: LoupeGlassRenderer?
    private var frame: CGImage?
    /// The glass lens, or a flat loupe with a thin border.
    private let glass: Bool

    init(glass: Bool) {
        self.glass = glass
        let s = Self.size
        let bounds = CGRect(x: 0, y: 0, width: s, height: s)
        renderer = LoupeGlassRenderer(side: s)

        host.frame = bounds
        host.isHidden = true
        host.shadowColor = NSColor.black.cgColor
        host.shadowOpacity = 0.18
        host.shadowRadius = 14
        host.shadowOffset = CGSize(width: 0, height: 4)
        host.shadowPath = CGPath(ellipseIn: bounds, transform: nil)

        clip.frame = bounds
        clip.cornerRadius = s / 2
        clip.masksToBounds = true
        host.addSublayer(clip)

        if let renderer {
            renderer.layer.frame = bounds
            clip.addSublayer(renderer.layer)
        }

        let path = CGMutablePath()
        path.move(to: CGPoint(x: s / 2, y: 0)); path.addLine(to: CGPoint(x: s / 2, y: s))
        path.move(to: CGPoint(x: 0, y: s / 2)); path.addLine(to: CGPoint(x: s, y: s / 2))
        cross.path = path
        cross.strokeColor = NSColor.systemRed.withAlphaComponent(0.8).cgColor
        cross.lineWidth = 1
        cross.frame = bounds
        clip.addSublayer(cross)
    }

    func setFrozen(_ frozen: CGImage, viewWidth: CGFloat) {
        frame = frozen
        renderer?.setImage(frozen, scale: CGFloat(frozen.width) / viewWidth)
    }

    /// Places the loupe next to `p` (view points) and shows the pixels around it. Call inside a
    /// CATransaction with actions disabled: the frame move and the rim redraw land together.
    func move(to p: CGPoint, in bounds: CGSize) {
        guard let frame else { host.isHidden = true; return }
        let s = Self.size
        var origin = CGPoint(x: p.x + Self.offset, y: p.y + Self.offset)
        if origin.x + s > bounds.width { origin.x = p.x - Self.offset - s }
        if origin.y + s > bounds.height { origin.y = p.y - Self.offset - s }
        host.frame.origin = origin
        if host.isHidden {
            let fade = CABasicAnimation(keyPath: "opacity")
            fade.fromValue = 0
            fade.duration = 0.15
            host.add(fade, forKey: "fade")
        }
        host.isHidden = false
        let imageScale = CGFloat(frame.width) / bounds.width
        renderer?.draw(cursorPx: CGPoint(x: p.x * imageScale, y: p.y * imageScale), pxPerViewPoint: imageScale, zoom: Self.zoom,
                        glass: glass)
    }

    func releaseFrame() {
        frame = nil
        renderer?.releaseImage()
    }

    func hide() { host.isHidden = true }
}

import AppKit

/// The capture loupe: a glass lens over the frozen frame, drawn entirely by one Metal render (one
/// rendering path, so the centre can never show a seam) with the crosshair on top.
///
/// Layer tree: host (soft shadow, unclipped) > clip (circle) > glass, crosshair.
@MainActor
final class LoupeLayer: NSObject {
    static let size: CGFloat = 120
    static let zoom: CGFloat = 8
    private static let offset: CGFloat = 24
    /// The glass grows in over this long when the loupe appears (Liquid Glass materializes instead
    /// of fading); the loupe itself reaches full opacity in the first 30% of it.
    private static let materializeSeconds: CFTimeInterval = 0.2

    /// Add this to the overlay's root layer.
    let host = CALayer()
    private let clip = CALayer()
    private let cross = CAShapeLayer()
    private let renderer: LoupeGlassRenderer?
    private var frame: CGImage?
    /// The glass lens, or a flat loupe with a thin border.
    private let glass: Bool
    /// The view whose display link drives the materialize animation.
    weak var view: NSView?
    private var appearedAt: CFTimeInterval?
    private var link: CADisplayLink?
    private var last: (point: CGPoint, bounds: CGSize, undimmed: CGRect?)?

    init(glass: Bool) {
        self.glass = glass
        let s = Self.size
        let bounds = CGRect(x: 0, y: 0, width: s, height: s)
        renderer = LoupeGlassRenderer(side: s)
        super.init()

        host.frame = bounds
        host.isHidden = true
        host.shadowColor = NSColor.black.cgColor
        host.shadowOpacity = Self.shadowOpacity(luma: 0.5, spread: 0)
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
    /// `undimmed` is the area the overlay's dim leaves clear, nil when nothing is dimmed.
    func move(to p: CGPoint, in bounds: CGSize, undimmed: CGRect?) {
        guard frame != nil else { host.isHidden = true; return }
        let s = Self.size
        var origin = CGPoint(x: p.x + Self.offset, y: p.y + Self.offset)
        if origin.x + s > bounds.width { origin.x = p.x - Self.offset - s }
        if origin.y + s > bounds.height { origin.y = p.y - Self.offset - s }
        host.frame.origin = origin
        if host.isHidden { appear() }
        host.isHidden = false
        last = (p, bounds, undimmed)
        render()
    }

    /// The glass materializes, driven by the display link, unless Reduce Motion is on or the loupe
    /// is plain; then it fades in. The first frame is drawn at once by the caller either way.
    private func appear() {
        if glass, !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion, let view {
            appearedAt = CACurrentMediaTime()
            let link = view.displayLink(target: self, selector: #selector(tick))
            link.add(to: .main, forMode: .common)
            self.link = link
        } else {
            let fade = CABasicAnimation(keyPath: "opacity")
            fade.fromValue = 0
            fade.duration = 0.15
            host.add(fade, forKey: "fade")
        }
    }

    @objc private func tick(_ link: CADisplayLink) {
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        render()
        CATransaction.commit()
    }

    /// 0 when the loupe has just appeared, 1 once the glass is fully there (ease-out cubic).
    private var material: CGFloat {
        guard let appearedAt else { return 1 }
        let t = min(1, (CACurrentMediaTime() - appearedAt) / Self.materializeSeconds)
        return 1 - pow(1 - t, 3)
    }

    private func render() {
        guard let frame, let (p, bounds, undimmed) = last else { return }
        let m = material
        if m >= 1 { stopMaterializing() }
        if appearedAt != nil { host.opacity = Float(min(1, m / 0.3)) }
        let imageScale = CGFloat(frame.width) / bounds.width
        // What the shadow and the rim sit on: a ring just outside the loupe, under its shadow.
        let centre = CGPoint(x: host.frame.midX, y: host.frame.midY + 4)
        let backdrop = renderer?.backdrop(center: CGPoint(x: centre.x * imageScale, y: centre.y * imageScale),
                                          radius: (Self.size / 2 + 8) * imageScale) { px in
            guard let undimmed else { return false }
            return !undimmed.contains(CGPoint(x: px.x / imageScale, y: px.y / imageScale))
        } ?? (luma: 0.5, spread: 0)
        host.shadowOpacity = Self.shadowOpacity(luma: backdrop.luma, spread: backdrop.spread)
        renderer?.draw(cursorPx: CGPoint(x: p.x * imageScale, y: p.y * imageScale), pxPerViewPoint: imageScale,
                       zoom: Self.zoom, glass: glass, material: m,
                       lightness: Self.smoothstep(0.35, 0.65, backdrop.luma))
    }

    /// Liquid Glass casts a stronger shadow over busy content such as text and a lighter one over a
    /// solid light background (WWDC25 "Meet Liquid Glass").
    private static func shadowOpacity(luma: CGFloat, spread: CGFloat) -> Float {
        let busy = smoothstep(0.04, 0.2, spread)
        let solidLight = smoothstep(0.7, 0.9, luma) * (1 - smoothstep(0.02, 0.06, spread))
        return Float(0.12 + 0.2 * busy - 0.04 * solidLight)
    }

    private static func smoothstep(_ a: CGFloat, _ b: CGFloat, _ x: CGFloat) -> CGFloat {
        let t = min(1, max(0, (x - a) / (b - a)))
        return t * t * (3 - 2 * t)
    }

    private func stopMaterializing() {
        link?.invalidate()
        link = nil
        appearedAt = nil
        host.opacity = 1
    }

    func releaseFrame() {
        stopMaterializing()
        last = nil
        frame = nil
        renderer?.releaseImage()
    }

    func hide() {
        stopMaterializing()
        host.isHidden = true
    }
}

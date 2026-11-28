import AppKit
import KlippCore

/// Two screenshots, before and after: a slider to wipe between them over the same spot, or side
/// by side. Copy puts a side-by-side image on the clipboard.
@MainActor
final class CompareWindowController: NSObject, NSWindowDelegate {
    static let shared = CompareWindowController()
    private var window: NSWindow?

    func show(before: CGImage, after: CGImage, scale: CGFloat) {
        window?.close()
        let view = CompareView(before: before, after: after)
        let mode = NSSegmentedControl(labels: ["Slider", "Side by Side"], trackingMode: .selectOne,
                                      target: view, action: #selector(CompareView.modeChanged(_:)))
        mode.selectedSegment = 0
        let copy = NSButton(title: "Copy", target: nil, action: nil)
        copy.bezelColor = .controlAccentColor
        let bar = NSStackView(views: [mode, NSView(), copy])
        bar.edgeInsets = NSEdgeInsets(top: 10, left: 12, bottom: 10, right: 12)
        let line = NSBox()
        line.boxType = .separator
        let stack = NSStackView(views: [bar, line, view])
        stack.orientation = .vertical
        stack.spacing = 0
        for v in [bar, line, view] { v.widthAnchor.constraint(equalTo: stack.widthAnchor).isActive = true }
        line.heightAnchor.constraint(equalToConstant: 1).isActive = true

        let screen = NSScreen.main?.visibleFrame ?? CGRect(x: 0, y: 0, width: 1400, height: 900)
        let w = NSWindow(contentRect: screen.insetBy(dx: screen.width * 0.15, dy: screen.height * 0.12),
                         styleMask: [.titled, .closable, .resizable, .miniaturizable], backing: .buffered, defer: false)
        w.title = "Compare"
        w.isReleasedWhenClosed = false
        // No zoom-in on open: the window appears at its final size.
        w.animationBehavior = .none
        w.delegate = self
        w.contentView = stack
        copy.target = self
        copy.action = #selector(copyClicked)
        pair = (before, after, scale)
        window = w
        AppActivation.bringToFront()
        w.makeKeyAndOrderFront(nil)
    }

    private var pair: (CGImage, CGImage, CGFloat)?

    @objc private func copyClicked() {
        guard let (before, after, scale) = pair,
              let joined = Stitch.join([before, after], direction: .horizontal, gap: 24,
                                       background: CGColor(srgbRed: 1, green: 1, blue: 1, alpha: 1)) else { return }
        Clipboard.write(png: PNGJob.encode(joined, scale: scale), automatic: false)
        Log.editor.notice("compare: copied \(joined.width, privacy: .public)x\(joined.height, privacy: .public)")
    }

    func windowWillClose(_ notification: Notification) {
        window = nil
        pair = nil  // release both images
    }
}

/// Draws both images at one scale from the same top-left corner, so identical framing lines up.
private final class CompareView: NSView {
    private let before: CGImage, after: CGImage
    private var sideBySide = false
    /// Where the wipe is, 0...1 across the image: left of it shows before, right shows after.
    private var split: CGFloat = 0.5

    init(before: CGImage, after: CGImage) {
        (self.before, self.after) = (before, after)
        super.init(frame: .zero)
    }

    required init?(coder: NSCoder) { nil }

    override var isFlipped: Bool { true }

    @objc func modeChanged(_ sender: NSSegmentedControl) {
        sideBySide = sender.selectedSegment == 1
        needsDisplay = true
    }

    /// The area one image takes at the shared scale, centred in `box`.
    private func layout(in box: CGRect) -> (scale: CGFloat, rect: CGRect) {
        let w = CGFloat(max(before.width, after.width)), h = CGFloat(max(before.height, after.height))
        // Never above actual size: one image pixel per screen pixel.
        let s = min(box.width / w, box.height / h, 1 / (window?.backingScaleFactor ?? 2))
        let size = CGSize(width: w * s, height: h * s)
        return (s, CGRect(x: box.midX - size.width / 2, y: box.midY - size.height / 2, width: size.width, height: size.height))
    }

    private func draw(_ image: CGImage, at origin: CGPoint, scale: CGFloat, in ctx: CGContext) {
        let r = CGRect(x: origin.x, y: origin.y, width: CGFloat(image.width) * scale, height: CGFloat(image.height) * scale)
        ctx.saveGState()
        // The view is flipped; images draw upright in a flipped context only when flipped back.
        ctx.translateBy(x: 0, y: r.maxY + r.minY)
        ctx.scaleBy(x: 1, y: -1)
        ctx.draw(image, in: r)
        ctx.restoreGState()
    }

    override func draw(_ dirtyRect: NSRect) {
        guard let ctx = NSGraphicsContext.current?.cgContext else { return }
        NSColor(white: 0.12, alpha: 1).setFill()
        bounds.fill()
        let box = bounds.insetBy(dx: 24, dy: 24)
        if sideBySide {
            let half = CGRect(x: box.minX, y: box.minY, width: (box.width - 24) / 2, height: box.height)
            let (s, r) = layout(in: half)
            draw(before, at: r.origin, scale: s, in: ctx)
            draw(after, at: r.offsetBy(dx: half.width + 24, dy: 0).origin, scale: s, in: ctx)
            return
        }
        let (s, r) = layout(in: box)
        let x = r.minX + r.width * split
        ctx.saveGState()
        ctx.clip(to: CGRect(x: r.minX, y: r.minY, width: x - r.minX, height: r.height))
        draw(before, at: r.origin, scale: s, in: ctx)
        ctx.restoreGState()
        ctx.saveGState()
        ctx.clip(to: CGRect(x: x, y: r.minY, width: r.maxX - x, height: r.height))
        draw(after, at: r.origin, scale: s, in: ctx)
        ctx.restoreGState()
        // The handle: a white line with a round grip in the middle.
        NSColor.white.setFill()
        CGRect(x: x - 1, y: r.minY, width: 2, height: r.height).fill()
        let grip = NSBezierPath(ovalIn: CGRect(x: x - 12, y: r.midY - 12, width: 24, height: 24))
        grip.fill()
        NSColor(white: 0.2, alpha: 1).setStroke()
        grip.stroke()
        for (text, at) in [("Before", CGPoint(x: r.minX + 8, y: r.minY + 8)), ("After", CGPoint(x: r.maxX - 48, y: r.minY + 8))] {
            (text as NSString).draw(at: at, withAttributes: [.font: NSFont.systemFont(ofSize: 11, weight: .semibold),
                                                             .foregroundColor: NSColor.white,
                                                             .backgroundColor: NSColor.black.withAlphaComponent(0.5)])
        }
    }

    override func mouseDown(with event: NSEvent) { moveSplit(event) }
    override func mouseDragged(with event: NSEvent) { moveSplit(event) }

    private func moveSplit(_ event: NSEvent) {
        guard !sideBySide else { return }
        let r = layout(in: bounds.insetBy(dx: 24, dy: 24)).rect
        let p = convert(event.locationInWindow, from: nil)
        split = min(max((p.x - r.minX) / max(r.width, 1), 0), 1)
        needsDisplay = true
    }

    override func resetCursorRects() { addCursorRect(bounds, cursor: .resizeLeftRight) }
}

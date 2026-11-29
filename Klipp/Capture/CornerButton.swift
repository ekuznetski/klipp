import AppKit

/// A small round button in a top corner of a screenshot card (preview, pin) with a hit area around
/// it: the glyph plus its gap to the card's edges on every side. Hovering that area darkens the corner with a soft radial shade, so the bigger target is
/// visible; a click anywhere in it presses the button.
@MainActor
final class CornerButton: NSView {
    enum Corner { case topLeft, topRight }

    private let size: CGFloat
    private let corner: Corner
    private let action: () -> Void
    private let shade = CAGradientLayer()
    private var pressedInside = false

    /// `inset` is the gap between the 20 pt icon and the card's edges.
    init(symbol: String, label: String, tooltip: String, corner: Corner, inset: CGFloat, action: @escaping () -> Void) {
        self.corner = corner
        self.action = action
        size = 20 + 2 * inset
        super.init(frame: CGRect(x: 0, y: 0, width: size, height: size))
        wantsLayer = true
        // From the very corner outward: dark at the corner, gone by the far edges of the area.
        shade.type = .radial
        shade.colors = [NSColor.black.withAlphaComponent(0.5).cgColor, NSColor.black.withAlphaComponent(0).cgColor]
        let x: CGFloat = corner == .topLeft ? 0 : 1
        shade.startPoint = CGPoint(x: x, y: 1)  // the layer is not flipped: y = 1 is the top
        shade.endPoint = CGPoint(x: 1 - x, y: 0)
        shade.opacity = 0
        layer?.addSublayer(shade)

        // White glyph on a half-dark disc: lighter than a solid white button.
        let icon = NSImageView(image: NSImage(systemSymbolName: symbol, accessibilityDescription: nil)!
            .withSymbolConfiguration(NSImage.SymbolConfiguration(pointSize: 18, weight: .regular)
                .applying(.init(paletteColors: [.white, NSColor.black.withAlphaComponent(0.5)])))!)
        icon.imageScaling = .scaleProportionallyDown
        icon.translatesAutoresizingMaskIntoConstraints = false
        addSubview(icon)
        NSLayoutConstraint.activate([
            icon.widthAnchor.constraint(equalToConstant: 20),
            icon.heightAnchor.constraint(equalToConstant: 20),
            icon.topAnchor.constraint(equalTo: topAnchor, constant: inset),
            corner == .topLeft ? icon.leadingAnchor.constraint(equalTo: leadingAnchor, constant: inset)
                : icon.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -inset),
        ])
        toolTip = tooltip
        setAccessibilityElement(true)
        setAccessibilityRole(.button)
        setAccessibilityLabel(label)
        addTrackingArea(NSTrackingArea(rect: .zero, options: [.mouseEnteredAndExited, .activeAlways, .inVisibleRect], owner: self))
        isHidden = true
    }

    required init?(coder: NSCoder) { nil }

    /// Pins the hit area into its corner of `host`.
    func place(in host: NSView) {
        translatesAutoresizingMaskIntoConstraints = false
        host.addSubview(self)
        NSLayoutConstraint.activate([
            widthAnchor.constraint(equalToConstant: size),
            heightAnchor.constraint(equalToConstant: size),
            topAnchor.constraint(equalTo: host.topAnchor),
            corner == .topLeft ? leadingAnchor.constraint(equalTo: host.leadingAnchor)
                : trailingAnchor.constraint(equalTo: host.trailingAnchor),
        ])
    }

    override func layout() {
        super.layout()
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        shade.frame = bounds
        CATransaction.commit()
    }

    /// Shown under the pointer already (the card appeared there): no mouseEntered comes, so check.
    override func viewDidUnhide() {
        super.viewDidUnhide()
        guard let window else { return }
        let p = convert(window.convertPoint(fromScreen: NSEvent.mouseLocation), from: nil)
        setShaded(bounds.contains(p), animated: false)
    }

    override func viewDidHide() {
        super.viewDidHide()
        setShaded(false, animated: false)
    }

    private func setShaded(_ on: Bool, animated: Bool) {
        CATransaction.begin()
        CATransaction.setAnimationDuration(animated ? 0.15 : 0)
        CATransaction.setDisableActions(!animated)
        shade.opacity = on ? 1 : 0
        CATransaction.commit()
    }

    override func mouseEntered(with event: NSEvent) { setShaded(true, animated: true) }
    override func mouseExited(with event: NSEvent) { setShaded(false, animated: true) }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    override func mouseDown(with event: NSEvent) { pressedInside = true }

    override func mouseUp(with event: NSEvent) {
        defer { pressedInside = false }
        if pressedInside, bounds.contains(convert(event.locationInWindow, from: nil)) { action() }
    }

    override func accessibilityPerformPress() -> Bool {
        action()
        return true
    }
}

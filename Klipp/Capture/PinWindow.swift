import AppKit
import KlippCore

/// A screenshot floating above every window and Space. Drag moves it; pinch or scroll resizes it
/// around the pointer; Cmd+C copies it; Esc, Cmd+W or the close button on hover closes it.
@MainActor
final class PinWindow: NSPanel {
    /// Open pins; a closed pin removes itself.
    private static var open: [PinWindow] = []

    private let image: CGImage
    private let scale: CGFloat
    private let closeButton = NSButton()

    /// Pins `image` (pixels at `scale` per point) at its actual size, shrunk to fit 60% of the
    /// screen, centred on `center` (screen coordinates).
    static func show(_ image: CGImage, scale: CGFloat, center: CGPoint) {
        let pin = PinWindow(image: image, scale: scale)
        let screen = NSScreen.screens.first { NSMouseInRect(center, $0.frame, false) } ?? NSScreen.main
        let area = screen?.visibleFrame ?? CGRect(x: 0, y: 0, width: 1440, height: 900)
        var size = CGSize(width: CGFloat(image.width) / scale, height: CGFloat(image.height) / scale)
        let fit = min(1, area.width * 0.6 / size.width, area.height * 0.6 / size.height)
        size = CGSize(width: (size.width * fit).rounded(), height: (size.height * fit).rounded())
        var origin = CGPoint(x: center.x - size.width / 2, y: center.y - size.height / 2)
        origin.x = min(max(origin.x, area.minX), area.maxX - size.width)
        origin.y = min(max(origin.y, area.minY), area.maxY - size.height)
        pin.setFrame(CGRect(origin: origin, size: size), display: true)
        open.append(pin)
        // In front, but not key: the pin may land while the user types elsewhere. A click on it makes
        // it key (it never activates Klipp), and then Esc, Cmd+C and Cmd+W reach it.
        pin.orderFrontRegardless()
        // It appears under the pointer, which sends no mouseEntered: show the close button now.
        pin.closeButton.isHidden = !pin.frame.contains(NSEvent.mouseLocation)
        Log.preview.notice("pin \(image.width, privacy: .public)x\(image.height, privacy: .public)")
    }

    private init(image: CGImage, scale: CGFloat) {
        self.image = image
        self.scale = scale
        super.init(contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel, .resizable], backing: .buffered, defer: false)
        level = .floating
        collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary, .ignoresCycle]
        isMovableByWindowBackground = true
        isOpaque = false
        backgroundColor = .clear
        hasShadow = true
        isReleasedWhenClosed = false
        hidesOnDeactivate = false
        animationBehavior = .none
        contentAspectRatio = CGSize(width: image.width, height: image.height)

        let view = PinView()
        view.wantsLayer = true
        view.layer?.contents = image
        view.layer?.contentsGravity = .resize
        view.layer?.minificationFilter = .trilinear
        view.layer?.cornerRadius = 6
        view.layer?.cornerCurve = .continuous
        view.layer?.masksToBounds = true
        view.layer?.borderWidth = 1
        view.layer?.borderColor = NSColor.white.withAlphaComponent(0.2).cgColor
        view.onHover = { [weak self] inside in self?.closeButton.isHidden = !inside }
        view.onResize = { [weak self] factor, anchor in self?.resize(by: factor, around: anchor) }
        contentView = view

        closeButton.image = NSImage(systemSymbolName: "xmark.circle.fill", accessibilityDescription: "Close")?
            .withSymbolConfiguration(NSImage.SymbolConfiguration(pointSize: 18, weight: .regular)
                .applying(.init(paletteColors: [.white, NSColor.black.withAlphaComponent(0.5)])))
        closeButton.imagePosition = .imageOnly
        closeButton.imageScaling = .scaleProportionallyDown
        closeButton.isBordered = false
        closeButton.toolTip = "Close (Esc)"
        closeButton.target = self
        closeButton.action = #selector(close)
        closeButton.isHidden = true
        closeButton.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(closeButton)
        NSLayoutConstraint.activate([
            closeButton.widthAnchor.constraint(equalToConstant: 20),
            closeButton.heightAnchor.constraint(equalToConstant: 20),
            closeButton.topAnchor.constraint(equalTo: view.topAnchor, constant: 6),
            closeButton.trailingAnchor.constraint(equalTo: view.trailingAnchor, constant: -6),
        ])
    }

    override var canBecomeKey: Bool { true }

    override func close() {
        super.close()
        Self.open.removeAll { $0 === self }
    }

    override func keyDown(with event: NSEvent) {
        if event.keyCode == 53 { close() } else { super.keyDown(with: event) }  // Esc
    }

    /// Cmd+C and Cmd+W are answered here, before the main menu could send them to the editor.
    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        guard event.modifierFlags.intersection([.command, .shift, .option, .control]) == .command else {
            return super.performKeyEquivalent(with: event)
        }
        switch event.charactersIgnoringModifiers {
        case "c": copyImage(); return true
        case "w": close(); return true
        default: return super.performKeyEquivalent(with: event)
        }
    }

    private func copyImage() {
        let image = image, scale = scale
        // PNG encoding of a big Retina shot takes a while: off the main thread.
        DispatchQueue.global(qos: .userInitiated).async {
            guard let png = autoreleasepool(invoking: { EditorWindowController.png(image, scale: scale) }) else { return }
            DispatchQueue.main.async { MainActor.assumeIsolated { Clipboard.write(png: png, automatic: false) } }
        }
    }

    /// Keeps the point under `anchor` (window coordinates) in place. Never smaller than 64 pt on the
    /// short side (or its current size if already smaller), never larger than the screen, and kept
    /// on the screen so the close button stays reachable.
    private func resize(by factor: CGFloat, around anchor: CGPoint) {
        let old = frame
        let area = screen?.visibleFrame ?? CGRect(x: 0, y: 0, width: 4000, height: 4000)
        let short = min(old.width, old.height)
        let f = min(max(factor, min(1, 64 / short)), area.width / old.width, area.height / old.height)
        // The height follows from the width and the image's own proportions, so rounding never
        // accumulates into a stretched image.
        let width = (old.width * f).rounded()
        let size = CGSize(width: width, height: (width * CGFloat(image.height) / CGFloat(image.width)).rounded())
        var origin = CGPoint(x: old.minX + anchor.x * (1 - size.width / old.width),
                             y: old.minY + anchor.y * (1 - size.height / old.height))
        origin.x = min(max(origin.x, area.minX), area.maxX - size.width)
        origin.y = min(max(origin.y, area.minY), area.maxY - size.height)
        setFrame(CGRect(origin: origin, size: size), display: true)
    }
}

/// Reports hover and pinch or scroll resizing to the pin.
private final class PinView: NSView {
    var onHover: ((Bool) -> Void)?
    var onResize: ((CGFloat, CGPoint) -> Void)?

    override init(frame: CGRect) {
        super.init(frame: frame)
        addTrackingArea(NSTrackingArea(rect: .zero, options: [.mouseEnteredAndExited, .activeAlways, .inVisibleRect], owner: self))
    }

    required init?(coder: NSCoder) { nil }

    override func mouseEntered(with event: NSEvent) { onHover?(true) }
    override func mouseExited(with event: NSEvent) { onHover?(false) }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    override func magnify(with event: NSEvent) {
        onResize?(1 + event.magnification, convert(event.locationInWindow, from: nil))
    }

    override func scrollWheel(with event: NSEvent) {
        // Trackpad inertia would keep resizing after the fingers lift.
        guard event.momentumPhase.isEmpty else { return }
        let dy = event.hasPreciseScrollingDeltas ? event.scrollingDeltaY : event.scrollingDeltaY * 8
        onResize?(1 + dy / 200, convert(event.locationInWindow, from: nil))
    }
}

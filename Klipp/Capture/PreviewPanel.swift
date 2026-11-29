import AppKit
import KlippCore

/// Thumbnail shown next to the cursor after a capture. Stays ~5 s, longer while hovered.
/// Click opens the editor, drag drops the PNG file, the close button dismisses it, the pin button
/// (top left, opposite the close button) floats it above all windows.
@MainActor
final class PreviewPanel: NSPanel {
    static let shared = PreviewPanel()

    private let preview = PreviewView()
    private var hideTimer: Timer?
    /// Esc closes the preview while it is up; the app in front never gets that Esc.
    private lazy var escape = CarbonHotkey(id: 2) { PreviewPanel.shared.dismiss(animated: true) }
    private var escapeRegistered = false
    /// A capture overlay handles Esc itself, so the preview gives the key up meanwhile.
    var captureActive = false { didSet { updateEscape() } }

    private init() {
        // Non-activating, so dragging the preview into another app does not take focus from it.
        super.init(contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: true)
        level = .statusBar
        collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .transient]
        isOpaque = false
        backgroundColor = .clear
        hasShadow = true
        animationBehavior = .none
        isReleasedWhenClosed = false
        contentView = preview
        preview.onHover = { [weak self] inside in
            if inside { self?.hideTimer?.invalidate(); self?.cancelFadeOut() } else { self?.scheduleHide() }
        }
        preview.onClose = { [weak self] in self?.dismiss(animated: true) }
        preview.onPin = { [weak self] image in
            guard let self else { return }
            let center = CGPoint(x: frame.midX, y: frame.midY)
            dismiss()
            PinWindow.show(image, scale: pinScale, center: center)
        }
    }

    private var pinScale: CGFloat = 2

    /// `fileURL` provides the file for dragging; it may be filled in later, once saving finishes.
    func show(image: CGImage, scale: CGFloat, near point: CGPoint, onOpen: @escaping () -> Void,
              fileURL: @escaping () -> URL?) {
        let size = PreviewHover.cardSize
        pinScale = scale
        Log.preview.info("show \(Int(size.width), privacy: .public)x\(Int(size.height), privacy: .public)")
        preview.configure(image: image, onOpen: { [weak self] in self?.dismiss(); onOpen() }, fileURL: fileURL)

        let screen = NSScreen.screens.first { NSMouseInRect(point, $0.frame, false) } ?? NSScreen.main
        let area = screen?.visibleFrame ?? CGRect(origin: .zero, size: size)
        var origin = CGPoint(x: point.x + 16, y: point.y - 16 - size.height)
        if origin.x + size.width > area.maxX { origin.x = point.x - 16 - size.width }
        if origin.y < area.minY { origin.y = point.y + 16 }
        origin.x = min(max(origin.x, area.minX), area.maxX - size.width)
        origin.y = min(max(origin.y, area.minY), area.maxY - size.height)
        setFrame(CGRect(origin: origin, size: size), display: true)
        // Fade and grow in slightly; the clipboard is already filled, this is only the visual.
        fadeGeneration += 1
        dismissing = false
        alphaValue = 0
        orderFrontRegardless()
        updateEscape()
        NSAnimationContext.runAnimationGroup { ctx in
            ctx.duration = 0.15
            ctx.timingFunction = CAMediaTimingFunction(name: .easeOut)
            animator().alphaValue = 1
        }
        if let layer = preview.layer {
            // Scale around the centre (a view's layer is anchored at its corner).
            let s: CGFloat = 0.94
            let grow = CABasicAnimation(keyPath: "transform")
            grow.fromValue = CATransform3DConcat(CATransform3DMakeScale(s, s, 1),
                                                 CATransform3DMakeTranslation(size.width * (1 - s) / 2, size.height * (1 - s) / 2, 0))
            grow.duration = 0.15
            grow.timingFunction = CAMediaTimingFunction(name: .easeOut)
            layer.add(grow, forKey: "grow")
        }
        // A preview that appears under a resting cursor gets no mouseEntered: treat it as hovered.
        if frame.contains(NSEvent.mouseLocation) { hideTimer?.invalidate() } else { scheduleHide() }
    }

    /// Hides the preview; `animated` fades it out (timeout, close button), otherwise it goes at once
    /// (click to open the editor).
    func dismiss(animated: Bool = false) {
        Log.preview.info("dismiss animated=\(animated, privacy: .public)")
        hideTimer?.invalidate()
        fadeGeneration += 1
        dismissing = true
        updateEscape()
        guard animated, isVisible else {
            orderOut(nil)
            preview.clear()
            return
        }
        let generation = fadeGeneration
        NSAnimationContext.runAnimationGroup({ ctx in
            ctx.duration = 0.3
            animator().alphaValue = 0
        }, completionHandler: {
            MainActor.assumeIsolated {
                // A new capture shown meanwhile keeps its preview.
                guard PreviewPanel.shared.fadeGeneration == generation else { return }
                PreviewPanel.shared.orderOut(nil)
                PreviewPanel.shared.preview.clear()
            }
        })
    }

    private var fadeGeneration = 0
    /// Set from dismiss until the next show; the fade-out still has the panel on screen.
    private var dismissing = true

    private func updateEscape() {
        let wanted = !dismissing && !captureActive
        guard wanted != escapeRegistered else { return }
        escapeRegistered = wanted
        if wanted { escape.register(Hotkey(modifiers: [], keyCode: 53)) } else { escape.unregister() }
        Log.preview.info("escape \(wanted ? "grabbed" : "released", privacy: .public)")
    }

    /// The mouse came back while the preview was fading out: keep it.
    private func cancelFadeOut() {
        guard isVisible, alphaValue < 1 else { return }
        fadeGeneration += 1
        dismissing = false
        updateEscape()
        NSAnimationContext.runAnimationGroup { ctx in
            ctx.duration = 0.1
            animator().alphaValue = 1
        }
    }

    private func scheduleHide() {
        hideTimer?.invalidate()
        // The cursor leaving a preview that is already going away must not start a timer.
        guard !dismissing else { return }
        let seconds = CaptureSettings.previewSeconds
        guard seconds > 0 else { return }
        hideTimer = Timer.scheduledTimer(withTimeInterval: TimeInterval(seconds), repeats: false) { _ in
            MainActor.assumeIsolated { PreviewPanel.shared.dismiss(animated: true) }
        }
    }
}

private final class PreviewView: NSView, NSDraggingSource {
    var onHover: ((Bool) -> Void)?
    var onClose: (() -> Void)?
    var onPin: ((CGImage) -> Void)?
    private var onOpen: (() -> Void)?
    private var fileURL: (() -> URL?)?
    private var image: CGImage?
    private let imageLayer = CALayer()
    /// On hover: the image dims and "Edit" says what a click does.
    private let hoverLayer = CALayer()
    private let editPill = CALayer()
    private let editLabel = CATextLayer()
    private let closeButton = NSButton()
    private let pinButton = NSButton()
    private var mouseDownPoint: CGPoint?

    override init(frame: CGRect) {
        super.init(frame: frame)
        wantsLayer = true
        layer?.cornerRadius = 10
        layer?.cornerCurve = .continuous
        layer?.masksToBounds = true
        layer?.borderWidth = 1
        layer?.borderColor = NSColor.white.withAlphaComponent(0.25).cgColor
        imageLayer.contentsGravity = .resize
        imageLayer.minificationFilter = .trilinear
        layer?.addSublayer(imageLayer)

        hoverLayer.backgroundColor = NSColor.black.withAlphaComponent(0.28).cgColor
        hoverLayer.opacity = 0
        editLabel.string = "Edit"
        editLabel.font = NSFont.systemFont(ofSize: 13, weight: .semibold)
        editLabel.fontSize = 13
        editLabel.foregroundColor = NSColor.white.cgColor
        editLabel.alignmentMode = .center
        editPill.backgroundColor = NSColor.white.withAlphaComponent(0.18).cgColor
        editPill.borderColor = NSColor.white.withAlphaComponent(0.3).cgColor
        editPill.borderWidth = 0.5
        editPill.cornerRadius = 13
        editPill.addSublayer(editLabel)
        hoverLayer.addSublayer(editPill)
        layer?.addSublayer(hoverLayer)

        // White cross on a half-dark disc: lighter than a solid white button.
        closeButton.image = NSImage(systemSymbolName: "xmark.circle.fill", accessibilityDescription: "Close")?
            .withSymbolConfiguration(NSImage.SymbolConfiguration(pointSize: 18, weight: .regular)
                .applying(.init(paletteColors: [.white, NSColor.black.withAlphaComponent(0.5)])))
        closeButton.imagePosition = .imageOnly
        closeButton.imageScaling = .scaleProportionallyDown
        closeButton.isBordered = false
        closeButton.target = self
        closeButton.action = #selector(closeClicked)
        closeButton.isHidden = true
        closeButton.translatesAutoresizingMaskIntoConstraints = false
        addSubview(closeButton)
        NSLayoutConstraint.activate([
            // Square, with the same gap above and to the right, so the cross sits centred in its corner.
            closeButton.widthAnchor.constraint(equalToConstant: 20),
            closeButton.heightAnchor.constraint(equalToConstant: 20),
            closeButton.topAnchor.constraint(equalTo: topAnchor, constant: 8),
            closeButton.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -8),
        ])

        // The same disc as the close button, in the opposite corner, so neither is hit by mistake.
        pinButton.image = NSImage(systemSymbolName: "pin.circle.fill", accessibilityDescription: "Pin on Top")?
            .withSymbolConfiguration(NSImage.SymbolConfiguration(pointSize: 18, weight: .regular)
                .applying(.init(paletteColors: [.white, NSColor.black.withAlphaComponent(0.5)])))
        pinButton.imagePosition = .imageOnly
        pinButton.imageScaling = .scaleProportionallyDown
        pinButton.isBordered = false
        pinButton.toolTip = "Pin on top of all windows"
        pinButton.target = self
        pinButton.action = #selector(pinClicked)
        pinButton.isHidden = true
        pinButton.translatesAutoresizingMaskIntoConstraints = false
        addSubview(pinButton)
        NSLayoutConstraint.activate([
            pinButton.widthAnchor.constraint(equalToConstant: 20),
            pinButton.heightAnchor.constraint(equalToConstant: 20),
            pinButton.topAnchor.constraint(equalTo: topAnchor, constant: 8),
            pinButton.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 8),
        ])
    }

    required init?(coder: NSCoder) { nil }

    func configure(image: CGImage, onOpen: @escaping () -> Void, fileURL: @escaping () -> URL?) {
        self.image = image
        self.onOpen = onOpen
        self.fileURL = fileURL
        imageLayer.contents = image
        imageLayer.contentsRect = PreviewHover.fillCrop(imageSize: CGSize(width: image.width, height: image.height),
                                                        cardSize: PreviewHover.cardSize)
    }

    func clear() {
        image = nil
        imageLayer.contents = nil
        setHovered(false, animated: false)
        onOpen = nil
        fileURL = nil
    }

    override func layout() {
        super.layout()
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        // bounds and position, not frame: the frame is meaningless while the layer is zoomed.
        imageLayer.bounds = bounds
        imageLayer.position = CGPoint(x: bounds.midX, y: bounds.midY)
        hoverLayer.frame = bounds
        let size = CGSize(width: 64, height: 26)
        editPill.frame = CGRect(x: ((bounds.width - size.width) / 2).rounded(), y: ((bounds.height - size.height) / 2).rounded(),
                                width: size.width, height: size.height)
        // CATextLayer draws its line from the top of its frame: a 17 pt frame 4 pt below the pill's
        // top centres one 13 pt line.
        editLabel.frame = CGRect(x: 0, y: 5, width: size.width, height: 17)
        editLabel.contentsScale = window?.backingScaleFactor ?? 2
        CATransaction.commit()
    }

    func setHovered(_ hovered: Bool, animated: Bool = true) {
        closeButton.isHidden = !hovered
        pinButton.isHidden = !hovered
        CATransaction.begin()
        CATransaction.setAnimationDuration(animated ? 0.15 : 0)
        CATransaction.setDisableActions(!animated)
        hoverLayer.opacity = hovered ? 1 : 0
        CATransaction.commit()
        // Only the screenshot zooms; the card, border, corners, pill and close button keep their size
        // (the card layer clips the zoomed image to its rounded corners).
        let factor = PreviewHover.factor(hovered: hovered, reduceMotion: NSWorkspace.shared.accessibilityDisplayShouldReduceMotion)
        if imageLayer.transform.m11 != factor {
            let to = PreviewHover.transform(factor: factor)
            if animated {
                let zoom = CABasicAnimation(keyPath: "transform")
                zoom.fromValue = imageLayer.presentation()?.transform ?? imageLayer.transform
                zoom.toValue = to
                zoom.duration = PreviewHover.duration
                zoom.timingFunction = CAMediaTimingFunction(name: .easeOut)
                imageLayer.add(zoom, forKey: "hoverZoom")
            } else {
                imageLayer.removeAnimation(forKey: "hoverZoom")
            }
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            imageLayer.transform = to
            CATransaction.commit()
        }
    }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        trackingAreas.forEach(removeTrackingArea)
        addTrackingArea(NSTrackingArea(rect: bounds, options: [.mouseEnteredAndExited, .mouseMoved, .activeAlways, .inVisibleRect],
                                       owner: self, userInfo: nil))
    }

    override func mouseEntered(with event: NSEvent) { setHovered(true); onHover?(true) }
    override func mouseExited(with event: NSEvent) { setHovered(false); onHover?(false) }
    // A preview that appears under the cursor gets no mouseEntered; the first move over it counts.
    override func mouseMoved(with event: NSEvent) { if closeButton.isHidden { setHovered(true) } }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    @objc private func closeClicked() { onClose?() }
    @objc private func pinClicked() { if let image { onPin?(image) } }

    override func mouseDown(with event: NSEvent) { mouseDownPoint = event.locationInWindow }

    override func mouseDragged(with event: NSEvent) {
        guard let start = mouseDownPoint, let image,
              hypot(event.locationInWindow.x - start.x, event.locationInWindow.y - start.y) > 4 else { return }
        mouseDownPoint = nil
        guard let url = fileURL?() else { return }
        let item = NSDraggingItem(pasteboardWriter: url as NSURL)
        let crop = PreviewHover.fillCrop(imageSize: CGSize(width: image.width, height: image.height), cardSize: bounds.size)
        let shown = image.cropping(to: CGRect(x: crop.minX * CGFloat(image.width), y: crop.minY * CGFloat(image.height),
                                              width: crop.width * CGFloat(image.width), height: crop.height * CGFloat(image.height)).integral) ?? image
        item.setDraggingFrame(bounds, contents: NSImage(cgImage: shown, size: bounds.size))
        beginDraggingSession(with: [item], event: event, source: self)
    }

    override func mouseUp(with event: NSEvent) {
        if mouseDownPoint != nil { onOpen?() }
        mouseDownPoint = nil
    }

    func draggingSession(_ session: NSDraggingSession, sourceOperationMaskFor context: NSDraggingContext) -> NSDragOperation {
        .copy
    }

    func draggingSession(_ session: NSDraggingSession, endedAt screenPoint: NSPoint, operation: NSDragOperation) {
        if operation != [] { onClose?() }
    }
}

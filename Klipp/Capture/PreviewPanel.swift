import AppKit
import KlippCore

/// Thumbnail shown next to the cursor after a capture. Stays ~5 s, longer while hovered.
/// Click opens the editor, drag drops the PNG file, the close button dismisses it.
@MainActor
final class PreviewPanel: NSPanel {
    static let shared = PreviewPanel()

    private let preview = PreviewView()
    private var hideTimer: Timer?
    private static let maxSize = CGSize(width: 240, height: 160)
    private static let visibleSeconds: TimeInterval = 5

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
    }

    /// `fileURL` provides the file for dragging; it may be filled in later, once saving finishes.
    func show(image: CGImage, scale: CGFloat, near point: CGPoint, onOpen: @escaping () -> Void,
              fileURL: @escaping () -> URL?) {
        let pointSize = CGSize(width: CGFloat(image.width) / scale, height: CGFloat(image.height) / scale)
        let fit = min(1, Self.maxSize.width / pointSize.width, Self.maxSize.height / pointSize.height)
        let size = CGSize(width: max(48, (pointSize.width * fit).rounded()), height: max(32, (pointSize.height * fit).rounded()))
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
        alphaValue = 0
        orderFrontRegardless()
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

    /// The mouse came back while the preview was fading out: keep it.
    private func cancelFadeOut() {
        guard isVisible, alphaValue < 1 else { return }
        fadeGeneration += 1
        NSAnimationContext.runAnimationGroup { ctx in
            ctx.duration = 0.1
            animator().alphaValue = 1
        }
    }

    private func scheduleHide() {
        hideTimer?.invalidate()
        hideTimer = Timer.scheduledTimer(withTimeInterval: Self.visibleSeconds, repeats: false) { _ in
            MainActor.assumeIsolated { PreviewPanel.shared.dismiss(animated: true) }
        }
    }
}

private final class PreviewView: NSView, NSDraggingSource {
    var onHover: ((Bool) -> Void)?
    var onClose: (() -> Void)?
    private var onOpen: (() -> Void)?
    private var fileURL: (() -> URL?)?
    private var image: CGImage?
    private let imageLayer = CALayer()
    private let closeButton = NSButton()
    private var mouseDownPoint: CGPoint?

    override init(frame: CGRect) {
        super.init(frame: frame)
        wantsLayer = true
        layer?.cornerRadius = 8
        layer?.masksToBounds = true
        layer?.borderWidth = 1
        layer?.borderColor = NSColor.white.withAlphaComponent(0.6).cgColor
        imageLayer.contentsGravity = .resizeAspectFill
        imageLayer.minificationFilter = .trilinear
        layer?.addSublayer(imageLayer)

        closeButton.image = NSImage(systemSymbolName: "xmark.circle.fill", accessibilityDescription: "Close")?
            .withSymbolConfiguration(.init(pointSize: 16, weight: .regular))
        closeButton.imagePosition = .imageOnly
        closeButton.imageScaling = .scaleProportionallyDown
        closeButton.isBordered = false
        closeButton.contentTintColor = .white
        closeButton.target = self
        closeButton.action = #selector(closeClicked)
        closeButton.isHidden = true
        closeButton.translatesAutoresizingMaskIntoConstraints = false
        addSubview(closeButton)
        NSLayoutConstraint.activate([
            // Square, with the same gap above and to the right, so the cross sits centred in its corner.
            closeButton.widthAnchor.constraint(equalToConstant: 20),
            closeButton.heightAnchor.constraint(equalToConstant: 20),
            closeButton.topAnchor.constraint(equalTo: topAnchor, constant: 6),
            closeButton.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -6),
        ])
    }

    required init?(coder: NSCoder) { nil }

    func configure(image: CGImage, onOpen: @escaping () -> Void, fileURL: @escaping () -> URL?) {
        self.image = image
        self.onOpen = onOpen
        self.fileURL = fileURL
        imageLayer.contents = image
    }

    func clear() {
        image = nil
        imageLayer.contents = nil
        closeButton.isHidden = true
        onOpen = nil
        fileURL = nil
    }

    override func layout() {
        super.layout()
        imageLayer.frame = bounds
    }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        trackingAreas.forEach(removeTrackingArea)
        addTrackingArea(NSTrackingArea(rect: bounds, options: [.mouseEnteredAndExited, .activeAlways, .inVisibleRect],
                                       owner: self, userInfo: nil))
    }

    override func mouseEntered(with event: NSEvent) { closeButton.isHidden = false; onHover?(true) }
    override func mouseExited(with event: NSEvent) { closeButton.isHidden = true; onHover?(false) }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    @objc private func closeClicked() { onClose?() }

    override func mouseDown(with event: NSEvent) { mouseDownPoint = event.locationInWindow }

    override func mouseDragged(with event: NSEvent) {
        guard let start = mouseDownPoint, let image,
              hypot(event.locationInWindow.x - start.x, event.locationInWindow.y - start.y) > 4 else { return }
        mouseDownPoint = nil
        guard let url = fileURL?() else { return }
        let item = NSDraggingItem(pasteboardWriter: url as NSURL)
        item.setDraggingFrame(bounds, contents: NSImage(cgImage: image, size: bounds.size))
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

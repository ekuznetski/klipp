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
            if inside { self?.hideTimer?.invalidate() } else { self?.scheduleHide() }
        }
        preview.onClose = { [weak self] in self?.dismiss() }
    }

    /// `fileURL` provides the file for dragging; it may be filled in later, once saving finishes.
    func show(image: CGImage, scale: CGFloat, near point: CGPoint, onOpen: @escaping () -> Void,
              fileURL: @escaping () -> URL?) {
        let pointSize = CGSize(width: CGFloat(image.width) / scale, height: CGFloat(image.height) / scale)
        let fit = min(1, Self.maxSize.width / pointSize.width, Self.maxSize.height / pointSize.height)
        let size = CGSize(width: max(48, (pointSize.width * fit).rounded()), height: max(32, (pointSize.height * fit).rounded()))
        preview.configure(image: image, onOpen: { [weak self] in self?.dismiss(); onOpen() }, fileURL: fileURL)

        let screen = NSScreen.screens.first { NSMouseInRect(point, $0.frame, false) } ?? NSScreen.main
        let area = screen?.visibleFrame ?? CGRect(origin: .zero, size: size)
        var origin = CGPoint(x: point.x + 16, y: point.y - 16 - size.height)
        if origin.x + size.width > area.maxX { origin.x = point.x - 16 - size.width }
        if origin.y < area.minY { origin.y = point.y + 16 }
        origin.x = min(max(origin.x, area.minX), area.maxX - size.width)
        origin.y = min(max(origin.y, area.minY), area.maxY - size.height)
        setFrame(CGRect(origin: origin, size: size), display: true)
        orderFrontRegardless()
        scheduleHide()
    }

    func dismiss() {
        hideTimer?.invalidate()
        orderOut(nil)
        preview.clear()
    }

    private func scheduleHide() {
        hideTimer?.invalidate()
        hideTimer = Timer.scheduledTimer(withTimeInterval: Self.visibleSeconds, repeats: false) { _ in
            MainActor.assumeIsolated { PreviewPanel.shared.dismiss() }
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

        closeButton.image = NSImage(systemSymbolName: "xmark.circle.fill", accessibilityDescription: "Close")
        closeButton.isBordered = false
        closeButton.contentTintColor = .white
        closeButton.target = self
        closeButton.action = #selector(closeClicked)
        closeButton.isHidden = true
        closeButton.translatesAutoresizingMaskIntoConstraints = false
        addSubview(closeButton)
        NSLayoutConstraint.activate([
            closeButton.topAnchor.constraint(equalTo: topAnchor, constant: 4),
            closeButton.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -4),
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
        guard let url = fileURL?() ?? Self.writeTemporary(image) else { return }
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

    /// When autosave is off (or saving has not finished yet), dragging still needs a real file.
    private static func writeTemporary(_ image: CGImage) -> URL? {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("Klipp", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let url = dir.appendingPathComponent("\(CaptureStore.name(for: Date()) { _ in false }).png")
        guard let png = NSBitmapImageRep(cgImage: image).representation(using: .png, properties: [:]),
              (try? png.write(to: url)) != nil else { return nil }
        return url
    }
}

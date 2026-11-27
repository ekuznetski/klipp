import AppKit
import KlippCore

/// Borderless panel covering one screen. Non-activating so it takes keys (Esc) without bringing
/// Klipp to the front and without a focus change animation.
final class CaptureOverlayWindow: NSPanel {
    let overlay: CaptureOverlayView

    init(screen: NSScreen, windows: [CGRect], onFinish: @escaping (CGRect?) -> Void) {
        overlay = CaptureOverlayView(frame: CGRect(origin: .zero, size: screen.frame.size),
                                     windows: windows, onFinish: onFinish)
        super.init(contentRect: screen.frame, styleMask: [.borderless, .nonactivatingPanel],
                   backing: .buffered, defer: false)
        level = .screenSaver
        collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary]
        isOpaque = false
        backgroundColor = .clear
        hasShadow = false
        isReleasedWhenClosed = false
        animationBehavior = .none
        contentView = overlay
        acceptsMouseMovedEvents = true
        setFrame(screen.frame, display: false)
    }

    override var canBecomeKey: Bool { true }

    /// The window server resets the cursor to the arrow when the overlay first appears under it, so
    /// a crosshair set before that is lost and shows as a blink. Set it once the overlay is on screen.
    override func orderFrontRegardless() {
        super.orderFrontRegardless()
        occlusionObserver = NotificationCenter.default.addObserver(
            forName: NSWindow.didChangeOcclusionStateNotification, object: self, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self, self.occlusionState.contains(.visible), !self.overlay.isOnScreen else { return }
                self.overlay.isOnScreen = true
                if NSMouseInRect(NSEvent.mouseLocation, self.frame, false) { NSCursor.crosshair.set() }
            }
        }
    }

    private var occlusionObserver: NSObjectProtocol?

    override func close() {
        if let occlusionObserver { NotificationCenter.default.removeObserver(occlusionObserver) }
        occlusionObserver = nil
        super.close()
    }
}

/// Draws the frozen frame, the dim with a hole for the selection, the selection border, its size
/// in pixels, the hovered window and the loupe. Everything is CALayer based so a mouse move only
/// updates a few layer properties.
final class CaptureOverlayView: NSView {
    private let windows: [CGRect]
    private let onFinish: (CGRect?) -> Void
    private(set) var image: CGImage?

    private let frozenLayer = CALayer()
    private let dimLayer = CAShapeLayer()
    private let borderLayer = CAShapeLayer()
    private let borderShade = CAShapeLayer()
    private let sizeLabel = CATextLayer()
    private let guideShade = CAShapeLayer()
    private let guideLine = CAShapeLayer()
    private let loupe = CALayer()
    private let loupeImage = CALayer()
    private let loupeCross = CAShapeLayer()

    private var dragStart: CGPoint?
    private var selection: CGRect = .null
    private var hoveredWindow: CGRect?
    private var trackingArea: NSTrackingArea?

    private static let loupeSize: CGFloat = 120
    private static let loupeZoom: CGFloat = 8
    private static let clickSlop: CGFloat = 3

    init(frame: CGRect, windows: [CGRect], onFinish: @escaping (CGRect?) -> Void) {
        self.windows = windows
        self.onFinish = onFinish
        super.init(frame: frame)
        wantsLayer = true
        guard let root = layer else { return }
        CATransaction.begin()
        CATransaction.setDisableActions(true)

        frozenLayer.frame = bounds
        frozenLayer.contentsGravity = .resize
        root.addSublayer(frozenLayer)

        dimLayer.frame = bounds
        dimLayer.fillColor = NSColor.black.withAlphaComponent(0.35).cgColor
        dimLayer.fillRule = .evenOdd
        dimLayer.isHidden = !CaptureSettings.dimWhileSelecting
        root.addSublayer(dimLayer)

        // Selection and window border: black and white dashes alternate, so it shows on any
        // background, with or without the dim.
        for (layer, color, phase) in [(borderShade, NSColor.black, 4.0), (borderLayer, NSColor.white, 0.0)] {
            layer.fillColor = nil
            layer.strokeColor = color.cgColor
            layer.lineWidth = 1
            layer.lineDashPattern = [4, 4]
            layer.lineDashPhase = phase
            root.addSublayer(layer)
        }

        // Dashed guide lines through the cursor across the whole screen: white and black dashes
        // alternate, so they show on any background.
        for (layer, color, phase) in [(guideShade, NSColor.black.withAlphaComponent(0.6), 4.0),
                                      (guideLine, NSColor.white.withAlphaComponent(0.9), 0.0)] {
            layer.frame = bounds
            layer.fillColor = nil
            layer.strokeColor = color.cgColor
            layer.lineWidth = 1
            layer.lineDashPattern = [4, 4]
            layer.lineDashPhase = phase
            layer.isHidden = true
            root.addSublayer(layer)
        }

        sizeLabel.fontSize = 11
        sizeLabel.font = NSFont.monospacedDigitSystemFont(ofSize: 11, weight: .medium)
        sizeLabel.foregroundColor = NSColor.white.cgColor
        sizeLabel.backgroundColor = NSColor.black.withAlphaComponent(0.7).cgColor
        sizeLabel.cornerRadius = 4
        sizeLabel.alignmentMode = .center
        sizeLabel.isHidden = true
        root.addSublayer(sizeLabel)

        let s = Self.loupeSize
        loupe.frame = CGRect(x: 0, y: 0, width: s, height: s)
        loupe.cornerRadius = s / 2
        loupe.masksToBounds = true
        loupe.borderColor = NSColor.white.cgColor
        loupe.borderWidth = 2
        loupe.isHidden = true
        loupeImage.frame = loupe.bounds
        loupeImage.magnificationFilter = .nearest
        loupeImage.contentsGravity = .resize
        loupe.addSublayer(loupeImage)
        let cross = CGMutablePath()
        cross.move(to: CGPoint(x: s / 2, y: 0)); cross.addLine(to: CGPoint(x: s / 2, y: s))
        cross.move(to: CGPoint(x: 0, y: s / 2)); cross.addLine(to: CGPoint(x: s, y: s / 2))
        loupeCross.path = cross
        loupeCross.strokeColor = NSColor.systemRed.withAlphaComponent(0.8).cgColor
        loupeCross.lineWidth = 1
        loupeCross.frame = loupe.bounds
        loupe.addSublayer(loupeCross)
        root.addSublayer(loupe)

        updateDim()
        CATransaction.commit()
    }

    required init?(coder: NSCoder) { nil }

    override var isFlipped: Bool { true }
    override var acceptsFirstResponder: Bool { true }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        sizeLabel.contentsScale = window?.backingScaleFactor ?? 2
    }

    func releaseFrame() {
        image = nil
        frozenLayer.contents = nil
        loupeImage.contents = nil
    }

    func setFrozen(_ image: CGImage) {
        self.image = image
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        frozenLayer.contents = image
        loupeImage.contents = image
        CATransaction.commit()
        // The loupe and the window under the cursor show at once, not on the first mouse move.
        guard let window, dragStart == nil else { return }
        let mouse = NSEvent.mouseLocation
        guard NSMouseInRect(mouse, window.frame, false) else { return }
        let p = convert(window.convertPoint(fromScreen: mouse), from: nil)
        hoveredWindow = windows.first { $0.contains(p) }
        refresh(cursor: p)
    }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let trackingArea { removeTrackingArea(trackingArea) }
        let area = NSTrackingArea(rect: bounds, options: [.mouseMoved, .activeAlways, .cursorUpdate, .inVisibleRect],
                                  owner: self, userInfo: nil)
        addTrackingArea(area)
        trackingArea = area
    }

    // The window server resets the cursor to the arrow when the overlay appears under it and then
    // sends this event; AppKit's default would keep the arrow.
    override func cursorUpdate(with event: NSEvent) { if isOnScreen { NSCursor.crosshair.set() } }

    /// Set by the window once the window server shows it; see `CaptureOverlayWindow`.
    var isOnScreen = false
    override func resetCursorRects() { addCursorRect(bounds, cursor: .crosshair) }

    override func mouseMoved(with event: NSEvent) {
        let p = point(event)
        hoveredWindow = dragStart == nil ? windows.first { $0.contains(p) } : nil
        NSCursor.crosshair.set()
        refresh(cursor: p)
    }

    override func mouseDown(with event: NSEvent) {
        dragStart = point(event)
        selection = .null
        NSCursor.crosshair.set()
    }

    override func mouseDragged(with event: NSEvent) {
        guard let start = dragStart else { return }
        let p = point(event)
        NSCursor.crosshair.set()
        if hypot(p.x - start.x, p.y - start.y) > Self.clickSlop {
            selection = CaptureGeometry.dragRect(from: start, to: p, bounds: bounds)
            hoveredWindow = nil
        }
        refresh(cursor: p)
    }

    override func mouseUp(with event: NSEvent) {
        defer { dragStart = nil }
        // The release point can differ from the last drag event: rebuild the rect from it.
        if let start = dragStart, !selection.isNull {
            selection = CaptureGeometry.dragRect(from: start, to: point(event), bounds: bounds)
        }
        if !selection.isNull, selection.width >= 1, selection.height >= 1 {
            onFinish(selection)
        } else if let window = windows.first(where: { $0.contains(point(event)) }) {
            onFinish(window.intersection(bounds))
        }
    }

    override func keyDown(with event: NSEvent) {
        if event.keyCode == 53 { onFinish(nil) } else { super.keyDown(with: event) }
    }

    override func rightMouseDown(with event: NSEvent) { onFinish(nil) }

    private func point(_ event: NSEvent) -> CGPoint { convert(event.locationInWindow, from: nil) }

    private func refresh(cursor: CGPoint) {
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        updateDim()
        updateGuides(at: cursor)
        updateLoupe(at: cursor)
        CATransaction.commit()
    }

    private func updateDim() {
        let highlight = selection.isNull ? hoveredWindow : selection
        let path = CGMutablePath()
        path.addRect(bounds)
        if let highlight { path.addRect(highlight) }
        dimLayer.path = path
        let border = highlight.map { CGPath(rect: $0.insetBy(dx: -0.5, dy: -0.5), transform: nil) }
        borderLayer.path = border
        borderShade.path = border

        guard let highlight, let window = self.window else { sizeLabel.isHidden = true; return }
        let scale = image.map { CGFloat($0.width) / bounds.width } ?? window.backingScaleFactor
        sizeLabel.string = "\(Int((highlight.width * scale).rounded())) x \(Int((highlight.height * scale).rounded()))"
        let w: CGFloat = 96, h: CGFloat = 18
        var origin = CGPoint(x: highlight.minX, y: highlight.minY - h - 4)
        if origin.y < 0 { origin.y = highlight.minY + 4 }
        origin.x = min(max(origin.x, 0), bounds.width - w)
        sizeLabel.frame = CGRect(x: origin.x, y: origin.y, width: w, height: h)
        sizeLabel.isHidden = false
    }

    private func updateGuides(at p: CGPoint) {
        // On whole points, so the lines stay sharp instead of blurring across two pixels.
        let x = p.x.rounded(), y = p.y.rounded()
        let path = CGMutablePath()
        path.move(to: CGPoint(x: x, y: 0)); path.addLine(to: CGPoint(x: x, y: bounds.height))
        path.move(to: CGPoint(x: 0, y: y)); path.addLine(to: CGPoint(x: bounds.width, y: y))
        for layer in [guideShade, guideLine] {
            layer.path = path
            layer.isHidden = false
        }
    }

    private func updateLoupe(at p: CGPoint) {
        guard image != nil else { loupe.isHidden = true; return }
        let s = Self.loupeSize
        let span = s / Self.loupeZoom
        loupeImage.contentsRect = CGRect(x: (p.x - span / 2) / bounds.width, y: (p.y - span / 2) / bounds.height,
                                         width: span / bounds.width, height: span / bounds.height)
        var origin = CGPoint(x: p.x + 24, y: p.y + 24)
        if origin.x + s > bounds.width { origin.x = p.x - 24 - s }
        if origin.y + s > bounds.height { origin.y = p.y - 24 - s }
        loupe.frame.origin = origin
        loupe.isHidden = false
    }
}

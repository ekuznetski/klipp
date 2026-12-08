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
        // No acceptsMouseMovedEvents: the overlay's tracking area already delivers mouseMoved, and
        // the window would send each move a second time to the overlay as first responder.
        setFrame(screen.frame, display: false)
    }

    override var canBecomeKey: Bool { true }

    /// Called once, when the window server first shows the overlay.
    var onVisible: (() -> Void)?

    override func orderFrontRegardless() {
        super.orderFrontRegardless()
        occlusionObserver = NotificationCenter.default.addObserver(
            forName: NSWindow.didChangeOcclusionStateNotification, object: self, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self, self.occlusionState.contains(.visible), let onVisible = self.onVisible else { return }
                self.onVisible = nil
                onVisible()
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
    /// Read once per capture.
    private let dimMode = CaptureSettings.dimMode
    private let onFinish: (CGRect?) -> Void
    private(set) var image: CGImage?
    /// The capture's timing, shared by the overlays of all screens.
    var trace: CaptureTrace?

    private let frozenLayer = CALayer()
    private let dimLayer = CAShapeLayer()
    private let borderLayer = CAShapeLayer()
    private let borderShade = CAShapeLayer()
    private let sizeLabel = CATextLayer()
    private let guideShade = CAShapeLayer()
    private let guideLine = CAShapeLayer()
    private let pointerShade = CAShapeLayer()
    private let pointer = CAShapeLayer()
    private static let pointerArm: CGFloat = 10
    /// Nil when the loupe is off in the settings: no Metal layer and no GPU copy of the frame.
    private let loupe: LoupeLayer? = {
        let style = CaptureSettings.loupeStyle
        return style == .off ? nil : LoupeLayer(glass: style == .glass)
    }()

    private var dragStart: CGPoint?
    private var selection: CGRect = .null
    private var hoveredWindow: CGRect?
    private var lastHighlight: CGRect?
    private var trackingArea: NSTrackingArea?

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
        dimLayer.fillColor = NSColor.black.withAlphaComponent(0.5).cgColor  // Shottr's, measured
        dimLayer.fillRule = .evenOdd
        dimLayer.isHidden = true
        root.addSublayer(dimLayer)

        // Selection and window border as in Shottr: two solid 1 pt lines, a faint dark one outside
        // and a light one inside, so it shows on any background without glaring.
        for (layer, color) in [(borderShade, NSColor.black.withAlphaComponent(0.25)),
                               (borderLayer, NSColor.white.withAlphaComponent(0.4))] {
            layer.fillColor = nil
            layer.strokeColor = color.cgColor
            layer.lineWidth = 1
            root.addSublayer(layer)
        }

        // Dashed guide lines through the cursor across the whole screen: white and black dashes
        // alternate, so they show on any background.
        // 50% opacity, so they guide without drawing the eye away from the content.
        for (layer, color, phase) in [(guideShade, NSColor.black.withAlphaComponent(0.3), 4.0),
                                      (guideLine, NSColor.white.withAlphaComponent(0.5), 0.0)] {
            layer.frame = bounds
            layer.fillColor = nil
            layer.strokeColor = color.cgColor
            layer.lineWidth = 1
            layer.lineDashPattern = [4, 4]
            layer.lineDashPhase = phase
            layer.isHidden = true
            root.addSublayer(layer)
        }

        // The pointer: the system cursor is hidden during a capture, so the crosshair is drawn here,
        // white on a black outline.
        for (layer, color, width) in [(pointerShade, NSColor.black.withAlphaComponent(0.7), 3.0),
                                      (pointer, NSColor.white, 1.0)] {
            layer.frame = bounds
            layer.fillColor = nil
            layer.strokeColor = color.cgColor
            layer.lineWidth = width
            layer.lineCap = .square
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

        if let loupe {
            loupe.view = self
            root.addSublayer(loupe.host)
        }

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
        loupe?.releaseFrame()
    }

    /// Returns the ms spent on each part, for the frame log line.
    @discardableResult
    func setFrozen(_ image: CGImage) -> String {
        var t = DispatchTime.now().uptimeNanoseconds
        let lap = { () -> Int in
            defer { t = DispatchTime.now().uptimeNanoseconds }
            return elapsedMs(since: t)
        }
        self.image = image
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        frozenLayer.contents = image
        let contents = lap()
        loupe?.setFrozen(image, viewWidth: bounds.width)
        let loupeMs = lap()
        CATransaction.commit()
        let commit = lap()
        // The loupe and the window under the cursor show at once, not on the first mouse move.
        refreshAtMouse()
        return "contents=\(contents) loupe=\(loupeMs) commit=\(commit) refresh=\(lap())"
    }

    /// Draws the pointer, guides, highlight and loupe at the mouse, without waiting for it to move.
    func refreshAtMouse() {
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

    // The system cursor is hidden during a capture and the pointer is drawn instead (see
    // `CaptureController.start`); AppKit's default cursorUpdate would only fight over its shape.
    override func cursorUpdate(with event: NSEvent) {}

    override func mouseMoved(with event: NSEvent) {
        let p = point(event)
        hoveredWindow = dragStart == nil ? windows.first { $0.contains(p) } : nil
        trace?.record(event, steps: refresh(cursor: p))
    }

    override func mouseDown(with event: NSEvent) {
        trace?.mouseDown()
        dragStart = point(event)
        selection = .null
    }

    override func mouseDragged(with event: NSEvent) {
        guard let start = dragStart else { return }
        let p = point(event)
        if hypot(p.x - start.x, p.y - start.y) > Self.clickSlop {
            selection = CaptureGeometry.dragRect(from: start, to: p, bounds: bounds)
            hoveredWindow = nil
        }
        trace?.record(event, steps: refresh(cursor: p))
    }

    override func mouseUp(with event: NSEvent) {
        trace?.mouseUp()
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

    @discardableResult
    private func refresh(cursor: CGPoint) -> CaptureTrace.Steps {
        var steps = CaptureTrace.Steps()
        var t = DispatchTime.now().uptimeNanoseconds
        let lap = { () -> Double in
            let now = DispatchTime.now().uptimeNanoseconds
            defer { t = now }
            return Double(now - t) / 1_000_000
        }
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        updateDim()
        steps.dimMs = lap()
        updateGuides(at: cursor)
        steps.guidesMs = lap()
        updateLoupe(at: cursor)
        steps.loupeMs = lap()
        CATransaction.commit()
        steps.commitMs = lap()
        return steps
    }

    private func updateDim() {
        let highlight = selection.isNull ? hoveredWindow : selection
        // While hovering, the highlight glides from window to window; a dragged selection follows
        // the mouse at once.
        let glide = selection.isNull && highlight != nil && lastHighlight != nil && highlight != lastHighlight
        defer { lastHighlight = highlight }
        if glide {
            for layer in [dimLayer, borderLayer, borderShade] {
                let move = CABasicAnimation(keyPath: "path")
                move.fromValue = layer.path
                move.duration = 0.1
                move.timingFunction = CAMediaTimingFunction(name: .easeOut)
                layer.add(move, forKey: "glide")
            }
        } else if !selection.isNull {
            for layer in [dimLayer, borderLayer, borderShade] { layer.removeAnimation(forKey: "glide") }
        }
        // The dim follows the setting: never, only around a selection being dragged (as in Shottr;
        // hovering shows only the window's border), or always, around the window or the selection.
        let path = CGMutablePath()
        path.addRect(bounds)
        if let highlight { path.addRect(highlight) }
        dimLayer.path = path
        let hidden: Bool
        switch dimMode {
        case .never: hidden = true
        case .whileDragging: hidden = selection.isNull
        case .always: hidden = false
        }
        if dimLayer.isHidden, !hidden, dimMode == .whileDragging {
            // Fade in when a drag starts instead of switching on at once.
            let fade = CABasicAnimation(keyPath: "opacity")
            fade.fromValue = 0
            fade.toValue = 1
            fade.duration = 0.2
            fade.timingFunction = CAMediaTimingFunction(name: .easeOut)
            dimLayer.add(fade, forKey: "fade")
        }
        dimLayer.isHidden = hidden
        borderShade.path = highlight.map { CGPath(rect: $0.insetBy(dx: -0.5, dy: -0.5), transform: nil) }
        borderLayer.path = highlight.map { CGPath(rect: $0.insetBy(dx: 0.5, dy: 0.5), transform: nil) }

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
        // Guides help to aim the first corner; once a selection is being dragged they only clutter.
        for layer in [guideShade, guideLine] {
            layer.path = path
            layer.isHidden = !selection.isNull
        }
        let a = Self.pointerArm
        let cross = CGMutablePath()
        cross.move(to: CGPoint(x: x - a, y: y)); cross.addLine(to: CGPoint(x: x + a, y: y))
        cross.move(to: CGPoint(x: x, y: y - a)); cross.addLine(to: CGPoint(x: x, y: y + a))
        for layer in [pointerShade, pointer] {
            layer.path = cross
            layer.isHidden = false
        }
    }

    private func updateLoupe(at p: CGPoint) {
        guard let loupe else { return }
        guard image != nil else { loupe.hide(); return }
        let undimmed: CGRect? = dimLayer.isHidden ? nil : (selection.isNull ? hoveredWindow : selection) ?? .null
        loupe.move(to: p, in: bounds.size, undimmed: undimmed)
    }
}

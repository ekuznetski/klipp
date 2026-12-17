import AppKit
import KlippCore

/// Editing surface in image pixel coordinates (origin top-left). The screenshot itself is the
/// layer contents of the scroll view's background, drawn by the GPU; this view draws only the
/// annotations and redraws only what changed, so a 5K screenshot stays smooth while dragging.
@MainActor
final class CanvasView: NSView, NSTextViewDelegate, NSMenuItemValidation {
    var original: CGImage
    var renderer: AnnotationRenderer
    var model: EditorModel

    var tool: Tool = .arrow {
        didSet {
            if tool != oldValue { endExpand(apply: false) }
            if tool == .eyedropper, oldValue != .eyedropper { toolBeforeEyedropper = oldValue }
            if tool == .crop, oldValue != .crop { toolBeforeCrop = oldValue; cropOnEntry = model.crop }
            if (tool == .crop) != (oldValue == .crop) {
                // Entering crop mode shows the whole image with the frame; leaving it applies the crop.
                needsDisplay = true
                onCropModeChange?(tool == .crop)
            }
            if oldValue == .eyedropper || tool == .eyedropper { setNeedsDisplay(sampleRect); sampleRect = .null }
        }
    }
    /// Enter, a double-click or Esc in crop mode returns to the tool used before it.
    private(set) var toolBeforeCrop: Tool = .arrow
    /// The crop when crop mode was entered; Esc returns to it.
    private var cropOnEntry: CGRect?
    /// Crop mode entered (true) or left, applying the crop (false); the window refits the view.
    var onCropModeChange: ((Bool) -> Void)?
    /// What the view shows: the crop once applied, otherwise the whole canvas.
    var visibleFrameInContainer: CGRect {
        if isExpanding, let screen = screenRect { return convert(screen, to: container) }
        if tool != .crop, let crop = model.crop { return convert(crop.standardized, to: container) }
        return canvasFrameInContainer
    }
    /// The eyedropper hands back to the tool used before it.
    private(set) var toolBeforeEyedropper: Tool = .arrow
    /// Picked colour, already the current colour; the window copies its HEX and restores the tool.
    var onPickColor: ((RGBA) -> Void)?
    /// A short message for the user, shown as a toast.
    var onNotice: ((String) -> Void)?
    private var hoverPoint: CGPoint?
    private var sampleRect = CGRect.null
    var color: RGBA = RGBA.palette[0]
    var size: SizeLevel = .medium
    var penStyle: PenStyle = .smooth
    var arrowStyle: ArrowStyle = .classic
    var penStrength: Double = PenStyle.defaultStrength
    var redactMode: RedactMode = .pixelate

    /// Called after every change to the shapes (for autosave) and to the selection (for the toolbar).
    var onChange: (() -> Void)?
    var onSelectionChange: ((Annotation?) -> Void)?
    var onClose: (() -> Void)?

    private enum Drag {
        case creating(UUID, start: CGPoint)
        case moving(last: CGPoint)
        case marquee(start: CGPoint, current: CGPoint, base: Set<UUID>)
        case cropping(start: CGPoint)
        case cropMove(last: CGPoint)
        /// `edges`: which sides follow the mouse (minX, minY, maxX, maxY), from the crop at mouse-down.
        case cropResize(from: CGRect, edges: (Bool, Bool, Bool, Bool))
        /// A side or corner of the Expand frame, with the sides it moves.
        case expandResize(from: CGRect, edges: (Bool, Bool, Bool, Bool))
        /// The Expand frame moved over the screen as a whole.
        case expandMove(last: CGPoint)
        case handle(UUID, Handle, anchor: CGPoint)
        /// Turning `base` about `center`; `start` is the mouse's angle around it at mouse-down.
        case rotating(UUID, base: Annotation, center: CGPoint, start: CGFloat)
    }
    private enum Handle { case arrowStart, arrowEnd, arrowBend, corner(Int), tail, tailBase }

    private var drag: Drag?
    /// Pen hold-to-straighten: the stroke becomes a straight line once the mouse rests this long.
    private static let holdToStraighten: TimeInterval = 0.5
    private var holdTimer: Timer?
    private var holdAnchor = CGPoint.zero
    private var penStraight = false
    /// The stroke snapped to a shape: further dragging leaves it alone until the mouse is released.
    private var shapeSnapped = false
    /// While straightened: the part of the stroke kept as drawn, and where the straight part starts.
    private var straightPrefix: [CGPoint] = []
    private var straightFrom = CGPoint.zero
    private var duplicateOnDrag = false
    private var textEditor: NSTextView?
    private var editingTextID: UUID?
    private var editingBackground = CGRect.null

    init(original: CGImage, document: AnnotationDocument) {
        self.original = original
        self.renderer = AnnotationRenderer(scale: document.scale, imageSize: CGSize(width: original.width, height: original.height))
        self.model = EditorModel(shapes: document.shapes, crop: document.crop)
        super.init(frame: .zero)
        wantsLayer = true
        // The paper is the finished image's shape: the canvas with rounded corners, filled past the
        // screenshot with its edge colour; the screenshot is a sublayer, drawn by the GPU.
        background.wantsLayer = true
        background.layer?.masksToBounds = true
        imageLayer.contents = original
        imageLayer.contentsGravity = .resize
        imageLayer.magnificationFilter = .nearest
        background.layer?.addSublayer(imageLayer)
        // The screen around the screenshot, under it, shown only while expanding.
        screenLayer.contentsGravity = .resize
        screenLayer.magnificationFilter = .nearest
        screenLayer.isHidden = true
        background.layer?.insertSublayer(screenLayer, below: imageLayer)
        openedOriginal = original
        container.addSubview(background)
        container.addSubview(self)
        layoutCanvas()
    }

    /// Area of the finished image in the original's pixel space; grows when shapes reach past the
    /// screenshot and shrinks back when they no longer do.
    private(set) var canvasRect = CGRect.null
    private var imageRect: CGRect { CGRect(x: 0, y: 0, width: original.width, height: original.height) }
    /// Fill of the canvas past the screenshot, computed once per screenshot when first needed.
    private var edgeColor: CGColor?
    /// Room around the canvas, in points at actual size, where a shape can be started and the view moved.
    private static let workMargin: CGFloat = 3000

    /// The canvas in the scroll view's document, for fitting and centring.
    var canvasFrameInContainer: CGRect { convert(canvasRect, to: container) }

    /// Frame in points (pixels / scale), bounds in pixels with the origin at the screenshot's
    /// top-left: drawing code works in image pixels while the backing store stays at native
    /// resolution. The view covers the canvas plus a working margin and everything visible in the
    /// window, so a shape can be started anywhere around the screenshot; AppKit backs only the
    /// visible part, so the size costs no memory. The screenshot stays where it is on screen
    /// while the canvas changes.
    /// The canvas view is the canvas plus a wide fixed margin, so a shape can start anywhere around
    /// the image and the view can be moved and zoomed freely (as in Figma) without the document
    /// changing under it; it changes only when shapes enlarge or shrink the canvas. AppKit backs
    /// only the visible part, so the size costs no memory.
    private func layoutCanvas() {
        // Moving the view below posts bounds changes; never nest.
        guard !isLayingOut else { return }
        isLayingOut = true
        defer { isLayingOut = false }
        // A text being typed counts with what is typed so far, so its background is inside the canvas
        // (and drawn) from the first letter, not only once typing ends.
        let editing = editingText
        let shapes = editing.map { e in model.shapes.map { $0.id == e.id ? e : $0 } } ?? model.shapes
        let canvas = renderer.canvasRect(imageSize: imageRect.size, shapes: shapes, bounds: cachedBounds)
        let clip = canvasRect.isNull ? nil : enclosingScrollView?.contentView
        let margin = Self.workMargin * renderer.scale
        var work = canvas.insetBy(dx: -margin, dy: -margin)
        work = work.integral
        // Rounding can move the area by a pixel back and forth; that is not a change.
        let same = abs(work.minX - bounds.minX) <= 1 && abs(work.minY - bounds.minY) <= 1
            && abs(work.width - bounds.width) <= 1 && abs(work.height - bounds.height) <= 1
        guard canvas != canvasRect || !same else { return }
        Log.editor.info("layout canvas=\(String(describing: canvas.integral), privacy: .public) work=\(String(describing: work), privacy: .public) zoom=\(self.enclosingScrollView?.magnification ?? 0, privacy: .public)")
        let before = clip.map { convert(CGPoint.zero, to: $0) }
        canvasRect = canvas
        let s = renderer.scale
        container.setFrameSize(CGSize(width: work.width / s, height: work.height / s))
        background.frame = CGRect(x: (canvas.minX - work.minX) / s, y: (canvas.minY - work.minY) / s,
                                  width: canvas.width / s, height: canvas.height / s)
        background.layer?.cornerRadius = min(renderer.imageCornerRadius, canvas.width / 2, canvas.height / 2) / s
        if canvas != imageRect {
            let fill = edgeColor ?? AnnotationRenderer.edgeColor(original)
            edgeColor = fill
            background.layer?.backgroundColor = fill
        } else {
            background.layer?.backgroundColor = nil
        }
        // The paper's layer is not flipped: y goes up from the canvas bottom.
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        imageLayer.frame = CGRect(x: -canvas.minX / s, y: (canvas.maxY - imageRect.height) / s,
                                  width: imageRect.width / s, height: imageRect.height / s)
        if let screen = screenRect {
            screenLayer.frame = CGRect(x: (screen.minX - canvas.minX) / s, y: (canvas.maxY - screen.maxY) / s,
                                       width: screen.width / s, height: screen.height / s)
        }
        CATransaction.commit()
        frame = container.bounds
        setBoundsSize(work.size)
        setBoundsOrigin(work.origin)
        if let clip, let before {
            // Keep the image where it was on screen.
            let after = convert(CGPoint.zero, to: clip)
            clip.scroll(to: CGPoint(x: clip.bounds.minX + after.x - before.x, y: clip.bounds.minY + after.y - before.y))
            enclosingScrollView?.reflectScrolledClipView(clip)
        }
        needsDisplay = true
    }



    /// After every change to the shapes: the canvas follows them, then autosave and the toolbar.
    private func changed() {
        // Edits never move the image on screen.
        layoutCanvas()
        onChange?()
    }

    /// bounds(_:) rebuilds a pen outline, which is costly for long strokes; cached per shape value.
    private var boundsCache: [UUID: (Annotation, CGRect)] = [:]
    private var isLayingOut = false

    private func cachedBounds(_ a: Annotation) -> CGRect {
        if let (cached, rect) = boundsCache[a.id], cached == a { return rect }
        let rect = renderer.bounds(a)
        boundsCache[a.id] = (a, rect)
        return rect
    }

    /// Scroll view document: the screenshot below (GPU-drawn layer contents) and this view on top.
    /// A view that implements draw(_:) owns its layer's contents, so the image needs its own view.
    let container = FlippedView()
    private let background = NSView()
    private let imageLayer = CALayer()

    required init?(coder: NSCoder) { nil }

    override var isFlipped: Bool { true }
    override var acceptsFirstResponder: Bool { true }
    override var isOpaque: Bool { false }

    /// Handles and outlines are sized in screen points, so they change with zoom.
    /// Zooming, in or out, stays around the cursor; only opening, Fit and resizing the window centre.
    func zoomChanged() {
        layoutCanvas()
        needsDisplay = true
    }

    func load(original: CGImage, document: AnnotationDocument) {
        commitText()
        self.original = original
        renderer = AnnotationRenderer(scale: document.scale, imageSize: CGSize(width: original.width, height: original.height))
        model = EditorModel(shapes: document.shapes, crop: document.crop)
        endExpand(apply: false)
        openedOriginal = original
        shownExpansion = nil
        screenFrame = nil
        screenLayer.contents = nil
        screenArea = nil
        boundsCache.removeAll()
        edgeColor = nil
        canvasRect = .null
        layoutCanvas()
        imageLayer.contents = original
        selectionChanged()
        needsDisplay = true
    }

    var document: AnnotationDocument { AnnotationDocument(scale: Double(renderer.scale), shapes: model.shapes, crop: model.crop) }

    // MARK: Drawing

    override func draw(_ dirtyRect: NSRect) {
        guard let ctx = NSGraphicsContext.current?.cgContext else { return }
        // Shapes are cut at the rounded corners, like the saved image; selection marks are not.
        ctx.saveGState()
        ctx.addPath(renderer.roundedOutline(canvasRect))
        ctx.clip()
        renderer.drawSpotlights(model.shapes, in: ctx)
        renderer.drawMarkers(model.shapes.filter { $0.isMarker && cachedBounds($0).intersects(dirtyRect) }, in: ctx)
        let reach = renderer.shadowReach
        for a in model.shapes where !a.isMarker && a.id != editingTextID
            && cachedBounds(a).insetBy(dx: -reach, dy: -reach).intersects(dirtyRect) {
            let live: Bool = if case .creating(let id, _) = drag { id == a.id } else { false }
            renderer.draw(a, original: original, in: ctx, isComplete: !live)
        }
        if let editing = editingText, renderer.bounds(editing).intersects(dirtyRect) {
            // The text field is transparent: the same background as the finished text goes under it.
            renderer.drawTextBackground(editing, in: ctx)
        }
        ctx.restoreGState()
        if let frame = expandRect, let screen = screenRect {
            // Expand mode: the screen around the screenshot, dimmed outside the frame, with handles.
            let path = CGMutablePath()
            path.addRect(screen)
            path.addRect(frame)
            ctx.addPath(path)
            ctx.setFillColor(NSColor.black.withAlphaComponent(0.6).cgColor)
            ctx.fillPath(using: .evenOdd)
            drawFrame(frame, in: ctx)
        } else if let crop = model.crop?.standardized {
            if tool == .crop {
                // Crop mode: the whole image, outside the frame dimmed, with handles to adjust it.
                let path = CGMutablePath()
                path.addRect(bounds)
                path.addRect(crop)
                ctx.addPath(path)
                ctx.setFillColor(NSColor.black.withAlphaComponent(0.6).cgColor)
                ctx.fillPath(using: .evenOdd)
                drawFrame(crop, in: ctx)
            } else {
                // Applied: only the cropped part shows, rounded like the finished image.
                let path = CGMutablePath()
                path.addRect(bounds)
                path.addPath(renderer.roundedOutline(crop))
                ctx.addPath(path)
                ctx.setFillColor(Self.surroundColor)
                ctx.fillPath(using: .evenOdd)
            }
        }
        for a in model.selectedShapes where a.id != editingTextID { drawSelection(a, withHandles: model.selection.count == 1, in: ctx) }
        drawSample(in: ctx)
        if case .marquee(let start, let current, _)? = drag {
            let lw = pixelsPerScreenPoint
            ctx.setStrokeColor(NSColor.controlAccentColor.cgColor)
            ctx.setFillColor(NSColor.controlAccentColor.withAlphaComponent(0.12).cgColor)
            ctx.setLineWidth(lw)
            let r = Self.rect(start, current)
            ctx.fill(r)
            ctx.stroke(r)
        }
    }

    /// The editor's background around the image (the scroll view's colour).
    static let surroundColor = NSColor(white: 0.12, alpha: 1).cgColor

    /// The outline and handles of the crop or Expand frame.
    private func drawFrame(_ frame: CGRect, in ctx: CGContext) {
        ctx.setStrokeColor(NSColor.white.withAlphaComponent(0.9).cgColor)
        ctx.setLineWidth(pixelsPerScreenPoint)
        ctx.stroke(frame)
        for (point, _) in cropHandles(frame) {
            let r = CGRect(x: point.x - handleSize / 2, y: point.y - handleSize / 2, width: handleSize, height: handleSize)
            ctx.setFillColor(NSColor.white.cgColor)
            ctx.fill(r)
            ctx.setStrokeColor(NSColor.black.withAlphaComponent(0.5).cgColor)
            ctx.stroke(r)
        }
    }

    /// Crop handles: corners, then the middle of each side, with the sides each one moves.
    private func cropHandles(_ r: CGRect) -> [(CGPoint, (Bool, Bool, Bool, Bool))] {
        [(CGPoint(x: r.minX, y: r.minY), (true, true, false, false)), (CGPoint(x: r.maxX, y: r.minY), (false, true, true, false)),
         (CGPoint(x: r.maxX, y: r.maxY), (false, false, true, true)), (CGPoint(x: r.minX, y: r.maxY), (true, false, false, true)),
         (CGPoint(x: r.midX, y: r.minY), (false, true, false, false)), (CGPoint(x: r.maxX, y: r.midY), (false, false, true, false)),
         (CGPoint(x: r.midX, y: r.maxY), (false, false, false, true)), (CGPoint(x: r.minX, y: r.midY), (true, false, false, false))]
    }

    private static func rect(_ a: CGPoint, _ b: CGPoint) -> CGRect {
        CGRect(x: min(a.x, b.x), y: min(a.y, b.y), width: abs(a.x - b.x), height: abs(a.y - b.y))
    }

    /// Image pixels per on-screen point at the current zoom.
    private var pixelsPerScreenPoint: CGFloat { renderer.scale / max(enclosingScrollView?.magnification ?? 1, 0.01) }
    private var handleSize: CGFloat { 9 * pixelsPerScreenPoint }

    private func drawSelection(_ a: Annotation, withHandles: Bool, in ctx: CGContext) {
        let lw = pixelsPerScreenPoint
        ctx.setStrokeColor(NSColor.controlAccentColor.cgColor)
        ctx.setLineWidth(lw)
        ctx.setLineDash(phase: 0, lengths: [4 * lw, 3 * lw])
        // A turned shape gets a turned outline, turned as a path (see AnnotationRenderer.draw).
        var t = renderer.transform(a)
        ctx.addPath(CGPath(rect: outline(a), transform: &t))
        ctx.strokePath()
        ctx.setLineDash(phase: 0, lengths: [])
        for p in (withHandles ? handles(a) : []).map(\.point) {
            let r = CGRect(x: p.x - handleSize / 2, y: p.y - handleSize / 2, width: handleSize, height: handleSize)
            ctx.setFillColor(NSColor.white.cgColor)
            ctx.fillEllipse(in: r)
            ctx.strokeEllipse(in: r)
        }
    }

    private func handles(_ a: Annotation) -> [(handle: Handle, point: CGPoint)] {
        switch a.kind {
        case .arrow(let from, let to):
            // The middle handle bends the arrow into a curve. A short arrow has none: it would leave
            // too little of the shaft to grab for moving.
            guard hypot(to.x - from.x, to.y - from.y) >= 60 * pixelsPerScreenPoint else { return [(.arrowStart, from), (.arrowEnd, to)] }
            return [(.arrowStart, from), (.arrowEnd, to), (.arrowBend, AnnotationRenderer.bendHandle(a))]
        case .rectangle(let r), .ellipse(let r), .pixelate(let r), .solid(let r), .spotlight(let r):
            return Self.corners(r.standardized, renderer.transform(a)).enumerated().map { (.corner($0.offset), $0.element) }
        case .text:
            // The tail handle: at the tail's tip, or just below the background to pull one out.
            guard let box = renderer.textBackgroundRect(a) else { return [] }
            let below = CGPoint(x: box.midX, y: box.maxY + 10 * renderer.scale).applying(renderer.transform(a))
            let tip: (handle: Handle, point: CGPoint) = (.tail, a.tail ?? below)
            // With a tail, a second handle moves where it leaves the background.
            guard let base = renderer.tailBasePoint(a) else { return [tip] }
            return [tip, (.tailBase, base)]
        case .pen, .marker, .counter: return []
        }
    }

    /// Corners of `r` turned by `t`, clockwise from the top-left: where the corner handles sit.
    private static func corners(_ r: CGRect, _ t: CGAffineTransform) -> [CGPoint] {
        [CGPoint(x: r.minX, y: r.minY), CGPoint(x: r.maxX, y: r.minY), CGPoint(x: r.maxX, y: r.maxY), CGPoint(x: r.minX, y: r.maxY)]
            .map { $0.applying(t) }
    }

    /// The dashed selection outline in the shape's own upright frame (see `AnnotationRenderer.transform`).
    private func outline(_ a: Annotation) -> CGRect {
        let lw = pixelsPerScreenPoint
        let r = a.rotation == nil ? cachedBounds(a) : renderer.localBounds(a)
        return r.insetBy(dx: -2 * lw, dy: -2 * lw)
    }

    /// Where a selected shape can be turned from: the zones just outside these points, and the point
    /// it turns about. Arrows turn from their ends and outline corners, other shapes from their corners (rectangle-like
    /// shapes from their corner handles, the rest from their outline); a counter does not turn.
    private func rotationGrips(_ a: Annotation) -> (points: [CGPoint], center: CGPoint)? {
        switch a.kind {
        case .counter: return nil
        case .arrow(let from, let to):
            // From its ends and from every corner of its outline.
            return ([from, to] + Self.corners(outline(a), .identity), CGPoint(x: (from.x + to.x) / 2, y: (from.y + to.y) / 2))
        case .rectangle(let r), .ellipse(let r), .pixelate(let r), .solid(let r), .spotlight(let r):
            let s = r.standardized, t = renderer.transform(a)
            return (Self.corners(s, t), CGPoint(x: s.midX, y: s.midY).applying(t))
        case .text, .pen, .marker:
            let o = outline(a), t = renderer.transform(a)
            return (Self.corners(o, t), CGPoint(x: o.midX, y: o.midY).applying(t))
        }
    }

    /// The turning zone under `p` for the single selected shape: a ring just outside a grip, off the
    /// shape itself, so the grip's own handle and dragging the shape keep working.
    private func rotationGrip(at p: CGPoint) -> (shape: Annotation, grip: CGPoint, center: CGPoint)? {
        guard model.selection.count == 1, let a = model.selected, let g = rotationGrips(a) else { return nil }
        let reach = handleSize + 14 * pixelsPerScreenPoint
        // Off the shape: an arrow's ends sit on its line, so only the line itself is excluded there.
        let inside: Bool = if case .arrow = a.kind {
            renderer.hitTest(a, at: p)
        } else {
            outline(a).contains(p.applying(renderer.transform(a).inverted()))
        }
        guard !inside, let q = g.points.first(where: { hypot($0.x - p.x, $0.y - p.y) <= reach }) else { return nil }
        return (a, q, g.center)
    }

    /// Marks the area a shape covers (before and after a change) for redraw.
    private func invalidate<S: Sequence>(_ ids: S, extra: [Annotation] = []) where S.Element == UUID? {
        let pad = max(handleSize * 2, renderer.shadowReach)
        for a in model.shapes.filter({ ids.contains($0.id) }) + extra {
            // A spotlight dims everything around it: any change to one repaints the whole view.
            if case .spotlight = a.kind { needsDisplay = true; return }
            setNeedsDisplay(cachedBounds(a).insetBy(dx: -pad, dy: -pad))
        }
    }

    private func change(_ id: UUID, live: Bool, _ edit: (inout Annotation) -> Void) {
        guard let old = model.shapes.first(where: { $0.id == id }) else { return }
        if live {
            model.preview { shapes in if let i = shapes.firstIndex(where: { $0.id == id }) { edit(&shapes[i]) } }
        } else {
            model.update(id, edit)
        }
        invalidate([id], extra: [old])
    }

    // MARK: Mouse

    private func point(_ event: NSEvent) -> CGPoint { convert(event.locationInWindow, from: nil) }

    override func mouseDown(with event: NSEvent) {
        window?.makeFirstResponder(self)
        let p = point(event)
        let hit = model.shape(at: p, renderer: renderer)
        Log.editor.info("mouseDown tool=\(self.tool.rawValue, privacy: .public) at=\(Int(p.x), privacy: .public),\(Int(p.y), privacy: .public) window=\(Int(event.locationInWindow.x), privacy: .public),\(Int(event.locationInWindow.y), privacy: .public) canvas=\(String(describing: self.canvasRect), privacy: .public) hit=\(hit.map { String(describing: $0.kind).prefix(40) } ?? "none", privacy: .public) selected=\(self.model.selection.count, privacy: .public)")
        if textEditor != nil { commitText(); return }
        if let frame = expandRect {
            if let h = cropHandles(frame).first(where: { hypot($0.0.x - p.x, $0.0.y - p.y) <= handleSize }) {
                drag = .expandResize(from: frame, edges: h.1)
            } else if frame.contains(p) {
                // A double-click inside applies, as in crop mode; a drag moves the frame.
                if event.clickCount == 2 { endExpand(apply: true) } else { drag = .expandMove(last: p) }
            }
            return
        }
        if tool == .eyedropper {
            if let c = RGBA.pixel(original, at: p) { onPickColor?(c) }
            return
        }

        if let selected = model.selected,
           let h = handles(selected).first(where: { hypot($0.point.x - p.x, $0.point.y - p.y) <= handleSize }) {
            drag = .handle(selected.id, h.handle, anchor: anchor(selected, for: h.handle))
            return
        }
        if let r = rotationGrip(at: p) {
            drag = .rotating(r.shape.id, base: r.shape, center: r.center, start: atan2(p.y - r.center.y, p.x - r.center.x))
            return
        }
        let shift = event.modifierFlags.contains(.shift)
        if let hit = model.shape(at: p, renderer: renderer) {
            if shift {
                setSelection(model.selection.symmetricDifference([hit.id]))
                return
            }
            if !model.selection.contains(hit.id) { setSelection([hit.id]) }
            // A clicked shape comes to the top; the drag that may follow joins this undo step.
            model.raiseSelection()
            invalidate(model.selection.map { Optional($0) })
            if event.clickCount == 2, case .text = hit.kind { beginTextEdit(hit); return }
            // Alt-drag moves a copy and leaves the original (as in Figma); a click alone copies nothing.
            duplicateOnDrag = event.modifierFlags.contains(.option)
            drag = .moving(last: p)
            return
        }
        if tool == .crop {
            setSelection([])
            if let crop = model.crop?.standardized {
                if let h = cropHandles(crop).first(where: { hypot($0.0.x - p.x, $0.0.y - p.y) <= handleSize }) {
                    drag = .cropResize(from: crop, edges: h.1)
                    return
                }
                if crop.contains(p) {
                    // A double-click inside the frame applies it.
                    if event.clickCount == 2 { onToolKey?(toolBeforeCrop); return }
                    drag = .cropMove(last: p)
                    return
                }
            }
            drag = .cropping(start: p)
            return
        }
        if tool == .select {
            let base = shift ? model.selection : []
            setSelection(base)
            drag = .marquee(start: p, current: p, base: base)
            return
        }
        setSelection([])
        let kind: Annotation.Kind
        switch tool {
        case .select, .crop, .eyedropper: return
        case _ where !renderer.canvasLimit(imageSize: imageRect.size).contains(p):
            // The finished image grows only this far: a shape started past it would be cut off.
            onNotice?("Too far from the screenshot: the image can only grow this far")
            return
        case .arrow: kind = .arrow(from: p, to: p)
        case .pen: kind = .pen(points: [p], style: penStyle, strength: penStrength,
                               penVersion: AnnotationDocument.currentPenVersion)
        case .rectangle: kind = .rectangle(CGRect(origin: p, size: .zero))
        case .pixelate: kind = redactMode == .solid ? .solid(CGRect(origin: p, size: .zero)) : .pixelate(CGRect(origin: p, size: .zero))
        case .text:
            let a = Annotation(kind: .text(origin: p, string: ""), color: color, size: size)
            model.preview { $0.append(a) }
            beginTextEdit(a)
            return
        case .counter:
            // One click, one marker, numbered after the highest one so far.
            let next = (model.shapes.compactMap { s -> Int? in if case .counter(_, let n) = s.kind { return n } else { return nil } }.max() ?? 0) + 1
            model.insert([Annotation(kind: .counter(center: p, number: next), color: color, size: size)])
            setSelection([])
            needsDisplay = true
            changed()
            return
        case .marker: kind = .marker(points: [p])
        case .spotlight: kind = .spotlight(CGRect(origin: p, size: .zero))
        }
        var a = Annotation(kind: kind, color: color, size: size)
        if case .arrow = kind { a.arrowStyle = arrowStyle }
        model.preview { $0.append(a) }
        drag = .creating(a.id, start: p)
        if tool == .pen || tool == .marker { penStraight = false; restartHoldTimer(at: p) }
        invalidate([a.id])
    }

    override func mouseDragged(with event: NSEvent) {
        let p = point(event)
        switch drag {
        case .creating(let id, let start)?:
            if shapeSnapped { return }
            if penStraight {
                straighten(id, to: p, snap: event.modifierFlags.contains(.shift))
                return
            }
            if case .pen(let pts, _, _, _)? = model.shapes.first(where: { $0.id == id })?.kind, let last = pts.last,
               let a = model.shapes.first(where: { $0.id == id }) {
                // Moving on restarts the wait; small jitter of a resting hand does not.
                if hypot(p.x - holdAnchor.x, p.y - holdAnchor.y) > 3 * renderer.scale { restartHoldTimer(at: p) }
                // A growing stroke repaints only around its newest segment, not its whole outline.
                model.preview { shapes in
                    if let i = shapes.firstIndex(where: { $0.id == id }),
                       case .pen(var p2, let s, let k, let v) = shapes[i].kind {
                        p2.append(p); shapes[i].kind = .pen(points: p2, style: s, strength: k, penVersion: v)
                    }
                }
                let pad = renderer.lineWidth(a) * 3 + 4
                setNeedsDisplay(CGRect(x: min(last.x, p.x), y: min(last.y, p.y), width: abs(p.x - last.x), height: abs(p.y - last.y))
                    .insetBy(dx: -pad, dy: -pad).insetBy(dx: -40 * renderer.scale, dy: -40 * renderer.scale))
                layoutCanvas()
                return
            }
            // The highlighter also straightens when held still; moving on restarts the wait.
            if case .marker? = model.shapes.first(where: { $0.id == id })?.kind,
               hypot(p.x - holdAnchor.x, p.y - holdAnchor.y) > 3 * renderer.scale { restartHoldTimer(at: p) }
            reshapeCreating(id, start: start, to: p, flags: event.modifierFlags)
        case .moving(let last)?:
            if duplicateOnDrag {
                duplicateOnDrag = false
                let copies = model.selectedShapes.map { s -> Annotation in var c = s; c.id = UUID(); return c }
                // Part of the same live change as the move: one undo step removes the copy.
                model.preview { $0 += copies }
                model.selection = Set(copies.map(\.id))
                selectionChanged()
            }
            let moved = model.selectedShapes
            let d = CGVector(dx: p.x - last.x, dy: p.y - last.y)
            let ids = model.selection
            model.preview { shapes in
                for i in shapes.indices where ids.contains(shapes[i].id) { shapes[i] = shapes[i].moved(by: d) }
            }
            invalidate(moved.map { Optional($0.id) }, extra: moved)
            drag = .moving(last: p)
        case .cropping(let start)?:
            let r = Self.rect(start, p).intersection(canvasRect)
            model.previewCrop(r.isNull ? nil : r)
            needsDisplay = true
        case .cropMove(let last)?:
            guard let crop = model.crop?.standardized else { break }
            // Moved as a whole, kept inside the canvas.
            var r = crop.offsetBy(dx: p.x - last.x, dy: p.y - last.y)
            r.origin.x = min(max(r.minX, canvasRect.minX), canvasRect.maxX - r.width)
            r.origin.y = min(max(r.minY, canvasRect.minY), canvasRect.maxY - r.height)
            model.previewCrop(r)
            needsDisplay = true
            drag = .cropMove(last: CGPoint(x: last.x + r.minX - crop.minX, y: last.y + r.minY - crop.minY))
        case .cropResize(let from, let edges)?:
            let q = CGPoint(x: min(max(p.x, canvasRect.minX), canvasRect.maxX), y: min(max(p.y, canvasRect.minY), canvasRect.maxY))
            var x0 = from.minX, y0 = from.minY, x1 = from.maxX, y1 = from.maxY
            if edges.0 { x0 = q.x }
            if edges.1 { y0 = q.y }
            if edges.2 { x1 = q.x }
            if edges.3 { y1 = q.y }
            // Dragging past the opposite side flips the frame instead of collapsing it.
            model.previewCrop(CGRect(x: min(x0, x1), y: min(y0, y1), width: abs(x1 - x0), height: abs(y1 - y0)))
            needsDisplay = true
        case .expandResize(let from, let edges)?:
            guard let screen = screenRect else { break }
            expandRect = ExpandGeometry.resized(from, edges: edges, to: p, screen: screen)
            needsDisplay = true
        case .expandMove(let last)?:
            guard let screen = screenRect, let frame = expandRect else { break }
            let moved = ExpandGeometry.moved(frame, by: CGVector(dx: p.x - last.x, dy: p.y - last.y), screen: screen)
            expandRect = moved
            // The mouse keeps its place on the frame when the frame stops at the screen's edge.
            drag = .expandMove(last: CGPoint(x: last.x + moved.minX - frame.minX, y: last.y + moved.minY - frame.minY))
            needsDisplay = true
        case .marquee(let start, let current, let base)?:
            setNeedsDisplay(Self.rect(start, current).insetBy(dx: -4 * pixelsPerScreenPoint, dy: -4 * pixelsPerScreenPoint))
            drag = .marquee(start: start, current: p, base: base)
            setSelection(base.union(model.shapes(in: Self.rect(start, p), renderer: renderer)))
            setNeedsDisplay(Self.rect(start, p).insetBy(dx: -4 * pixelsPerScreenPoint, dy: -4 * pixelsPerScreenPoint))
        case .handle(let id, let handle, let anchor)?:
            // The fixed point is taken at mouse-down, so dragging past the opposite corner flips the
            // shape instead of collapsing it. A turned shape resizes along its own sides: the size
            // is measured in its frame, the centre stays halfway between the corners.
            let angle = model.shapes.first(where: { $0.id == id })?.rotation ?? 0
            let v = CGPoint(x: p.x - anchor.x, y: p.y - anchor.y).applying(CGAffineTransform(rotationAngle: -angle))
            let size = CGSize(width: abs(v.x), height: abs(v.y))
            let rect = CGRect(x: (anchor.x + p.x - size.width) / 2, y: (anchor.y + p.y - size.height) / 2,
                              width: size.width, height: size.height)
            change(id, live: true) { a in
                switch (a.kind, handle) {
                case (.arrow, .arrowStart): a.kind = .arrow(from: p, to: anchor)
                case (.arrow, .arrowEnd): a.kind = .arrow(from: anchor, to: p)
                case (.arrow(let from, let to), .arrowBend):
                    // Close to the straight line it snaps straight again; the style's own bow is stored
                    // as nil, so a jiggle on the handle changes nothing.
                    let bend = AnnotationRenderer.bend(from: from, to: to, through: p, straightWithin: 4 * self.pixelsPerScreenPoint)
                    a.bend = bend == (a.arrowStyle == .ink ? 0.05 : 0) ? nil : bend
                case (.rectangle, .corner): a.kind = .rectangle(rect)
                case (.pixelate, .corner): a.kind = .pixelate(rect)
                case (.solid, .corner): a.kind = .solid(rect)
                case (.spotlight, .corner): a.kind = .spotlight(rect)
                case (.ellipse, .corner): a.kind = .ellipse(rect)
                case (.text(let origin, _), .tailBase):
                    let box = self.renderer.textBackgroundRect(a) ?? .null
                    let l = p.applying(self.renderer.transform(a).inverted())
                    let q = CGPoint(x: min(max(l.x, box.minX), box.maxX), y: min(max(l.y, box.minY), box.maxY))
                    a.tailBase = CGPoint(x: q.x - origin.x, y: q.y - origin.y)
                case (.text, .tail):
                    // Dragged back into the background, the tail goes away.
                    let box = self.renderer.textBackgroundRect(a) ?? .null
                    a.tail = box.contains(p.applying(self.renderer.transform(a).inverted())) ? nil : p
                default: break
                }
            }
        case .rotating(let id, let base, let center, let start)?:
            var turn = atan2(p.y - center.y, p.x - center.x) - start
            if event.modifierFlags.contains(.shift) {
                // Shift snaps the shape's own angle (an arrow's direction) to 15 degrees.
                let step = CGFloat.pi / 12
                let own: CGFloat = switch base.kind {
                case .arrow(let f, let t): atan2(t.y - f.y, t.x - f.x)
                default: base.rotation ?? 0
                }
                turn = ((own + turn) / step).rounded() * step - own
            }
            change(id, live: true) { $0 = base.rotated(by: turn, about: center) }
            setRotationCursor(grip: p, center: center)
        case nil: break
        }
        // A shape dragged past the canvas enlarges it while dragging.
        layoutCanvas()
    }

    override func mouseUp(with event: NSEvent) {
        // No drag: a selection click, or a text click whose edit owns its own undo step.
        guard drag != nil else { return }
        defer { drag = nil }
        if case .expandResize? = drag { return }
        if case .expandMove? = drag { return }
        holdTimer?.invalidate()
        holdTimer = nil
        penStraight = false
        shapeSnapped = false
        duplicateOnDrag = false
        if case .cropMove? = drag { model.endLive(); changed(); return }
        if case .cropResize? = drag {
            if let crop = model.crop, CropGeometry.clamped(crop, to: canvasRect, scale: renderer.scale) == nil {
                model.cancelLive()
            } else {
                model.endLive()
            }
            needsDisplay = true
            changed()
            return
        }
        if case .cropping? = drag {
            // A click without a drag removes the crop.
            if let crop = model.crop, CropGeometry.clamped(crop, to: canvasRect, scale: renderer.scale) != nil {
                model.endLive()
            } else {
                model.endLive()
                model.setCrop(nil)
            }
            needsDisplay = true
            changed()
            return
        }
        if case .marquee(let start, let current, _)? = drag {
            setNeedsDisplay(Self.rect(start, current).insetBy(dx: -4 * pixelsPerScreenPoint, dy: -4 * pixelsPerScreenPoint))
            return
        }
        if case .creating(let id, _)? = drag, let a = model.shapes.first(where: { $0.id == id }), isDegenerate(a) {
            model.cancelLive()
            invalidate([UUID?](), extra: [a])
        }
        model.endLive()
        if case .creating(let id, _)? = drag { invalidate([id]) }
        changed()
    }

    /// A click without a drag must not leave an invisible shape behind (a pen click is a dot, kept).
    private func isDegenerate(_ a: Annotation) -> Bool {
        let minSize = 3 * renderer.scale
        switch a.kind {
        case .arrow(let f, let t): return hypot(t.x - f.x, t.y - f.y) < minSize
        case .rectangle(let r), .ellipse(let r), .pixelate(let r), .solid(let r), .spotlight(let r):
            return abs(r.width) < minSize || abs(r.height) < minSize
        case .marker(let pts): return pts.count < 2
        case .pen, .text, .counter: return false
        }
    }

    /// The point that stays put while a handle is dragged: the other arrow end or the opposite corner.
    private func anchor(_ a: Annotation, for handle: Handle) -> CGPoint {
        switch (a.kind, handle) {
        case (.arrow(_, let to), .arrowStart): return to
        case (.arrow(let from, _), .arrowEnd): return from
        case (.rectangle(let r), .corner(let i)), (.pixelate(let r), .corner(let i)), (.solid(let r), .corner(let i)),
             (.spotlight(let r), .corner(let i)), (.ellipse(let r), .corner(let i)):
            return Self.corners(r.standardized, renderer.transform(a))[(i + 2) % 4]
        default: return .zero
        }
    }

    // MARK: Selection and style

    private func setSelection(_ ids: Set<UUID>) {
        guard model.selection != ids else { return }
        let changed = model.selection.symmetricDifference(ids)
        model.selection = ids
        invalidate(changed.map { Optional($0) })
        // Handles appear or disappear on the remaining shapes when the count crosses one.
        invalidate(ids.map { Optional($0) })
        selectionChanged()
    }

    private func select(_ id: UUID?) { setSelection(id.map { [$0] } ?? []) }

    private func selectionChanged() { onSelectionChange?(model.selected) }

    /// Toolbar colour/size: the selected shapes change too.
    func apply(color: RGBA? = nil, size: SizeLevel? = nil, arrowStyle: ArrowStyle? = nil, redactMode: RedactMode? = nil) {
        if let color { self.color = color }
        if let size { self.size = size }
        if let arrowStyle { self.arrowStyle = arrowStyle }
        if let redactMode { self.redactMode = redactMode }
        guard !model.selection.isEmpty else { return }
        let before = model.selectedShapes
        model.updateSelection { a in
            if let color { a.color = color }
            if let size { a.size = size }
            if let arrowStyle, case .arrow = a.kind { a.arrowStyle = arrowStyle }
            if let redactMode { a = a.with(redactMode: redactMode) }
        }
        invalidate(before.map { Optional($0.id) }, extra: before)
        if let id = editingTextID, model.selection.contains(id) { restyleEditingText() }
        changed()
    }

    func deleteSelection() {
        let gone = model.selectedShapes
        guard !gone.isEmpty else { return }
        model.delete(model.selection)
        invalidate([UUID?](), extra: gone)
        selectionChanged()
        changed()
    }

    @objc override func selectAll(_ sender: Any?) {
        setSelection(Set(model.shapes.map(\.id)))
    }

    // MARK: Keyboard and menu actions

    override func keyDown(with event: NSEvent) {
        if isExpanding {
            switch event.keyCode {
            case 36, 76: endExpand(apply: true); return  // Return applies
            case 53: endExpand(apply: false); return  // Esc cancels
            default: break
            }
        }
        switch event.keyCode {
        case 8 where event.modifierFlags.contains(.control): copy(nil)  // Ctrl+C, same as Cmd+C
        case 36 where tool == .crop, 76 where tool == .crop:
            onToolKey?(toolBeforeCrop)  // Enter applies the crop
        case 53 where tool == .crop:
            // Esc cancels: back to the crop as it was on entry, then leave crop mode.
            if model.crop != cropOnEntry { model.setCrop(cropOnEntry); changed() }
            onToolKey?(toolBeforeCrop)
        case 53: escape(event)
        case 51, 117: deleteSelection()
        // Up and down with nothing selected step through the history: the next older or newer screenshot.
        case 125 where model.selection.isEmpty && event.modifierFlags.intersection([.command, .control, .option]).isEmpty:
            onStepHistory?(1)
        case 126 where model.selection.isEmpty && event.modifierFlags.intersection([.command, .control, .option]).isEmpty:
            onStepHistory?(-1)
        case 123...126 where !model.selection.isEmpty:
            let step = renderer.scale * (event.modifierFlags.contains(.shift) ? 10 : 1)
            let d = [123: CGVector(dx: -step, dy: 0), 124: CGVector(dx: step, dy: 0),
                     125: CGVector(dx: 0, dy: step), 126: CGVector(dx: 0, dy: -step)][event.keyCode]!
            let before = model.selectedShapes
            model.nudgeSelection(by: d, within: renderer.canvasLimit(imageSize: imageRect.size), bounds: cachedBounds)
            invalidate(before.map { Optional($0.id) }, extra: before)
            changed()
        default:
            // Physical keys, so the shortcuts work in any keyboard layout (letters differ in Russian).
            let tools: [UInt16: Tool] = [9: .select, 0: .arrow, 35: .pen, 4: .marker, 15: .rectangle, 17: .text, 45: .counter,
                                         11: .pixelate, 1: .spotlight, 34: .eyedropper, 8: .crop]
            if event.modifierFlags.intersection([.command, .control, .option]).isEmpty, let t = tools[event.keyCode] {
                onToolKey?(t)
            } else {
                super.keyDown(with: event)
            }
        }
    }

    var onToolKey: ((Tool) -> Void)?
    var onStepHistory: ((Int) -> Void)?

    /// Esc with nothing selected closes the editor only on a quick second press.
    private var escapeToClose = DoublePress()

    /// Esc drops the selection. With nothing selected it closes the editor only when pressed twice
    /// within the double-click interval, so an Esc meant for a selection that is already gone does
    /// not close the window. The Esc that dropped the selection or ended typing is not the first press.
    private func escape(_ event: NSEvent) {
        if !model.selection.isEmpty { setSelection([]); escapeToClose.reset(); return }
        guard !event.isARepeat else { return }
        if escapeToClose.press(at: event.timestamp, interval: NSEvent.doubleClickInterval) { onClose?() }
    }

    @objc func undo(_ sender: Any?) { commitText(); endExpand(apply: false); model.undo(); showExpansion(); needsDisplay = true; selectionChanged(); changed() }
    @objc func redo(_ sender: Any?) { commitText(); endExpand(apply: false); model.redo(); showExpansion(); needsDisplay = true; selectionChanged(); changed() }

    // MARK: Expand

    /// Where the original as opened lies in the latest capture's screen frame; nil when that frame is
    /// not this capture's, and Expand is not offered.
    var screenArea: CGRect?
    /// The screen frame, decoded when Expand is first used on this capture.
    private var screenFrame: CGImage?
    var hasScreenFrame: Bool { screenFrame != nil }
    /// The original as opened, shown again when an expansion is undone.
    private var openedOriginal: CGImage?
    /// The expansion the canvas shows now (the model's, once `showExpansion` caught up).
    private var shownExpansion: CGRect?
    /// The frame being dragged in Expand mode, in the image's pixels; nil outside the mode.
    private(set) var expandRect: CGRect?
    var isExpanding: Bool { expandRect != nil }
    /// Expand mode entered (true) or left (false).
    var onExpandModeChange: ((Bool) -> Void)?
    /// The original was swapped for a larger or smaller cut of the screen (expanded, undone, redone).
    var onImageChange: (() -> Void)?
    private let screenLayer = CALayer()

    /// Where the original on the canvas lies in the screen frame now.
    var currentArea: CGRect? { model.expansion ?? screenArea }

    /// The whole screen frame around the image, in the image's pixels.
    private var screenRect: CGRect? {
        guard let frame = screenFrame, let area = currentArea else { return nil }
        return CGRect(x: -area.minX, y: -area.minY, width: CGFloat(frame.width), height: CGFloat(frame.height))
    }

    /// Shows the screen around the screenshot with a frame to pick any part of it. `frame`: the decoded
    /// screen frame, needed the first time on this capture.
    func beginExpand(frame: CGImage? = nil) {
        guard screenArea != nil, !isExpanding, let frame = frame ?? screenFrame else { return }
        commitText()
        if tool == .crop { onToolKey?(toolBeforeCrop) }
        screenFrame = frame
        screenLayer.contents = frame
        screenLayer.isHidden = false
        background.layer?.masksToBounds = false
        expandRect = imageRect
        setSelection([])
        canvasRect = .null
        layoutCanvas()
        onExpandModeChange?(true)
    }

    /// Leaves Expand mode; `apply` grows the screenshot to the frame as one undo step.
    func endExpand(apply: Bool) {
        guard let frame = expandRect else { return }
        expandRect = nil
        screenLayer.isHidden = true
        background.layer?.masksToBounds = true
        if apply, frame != imageRect, let area = currentArea {
            model.expand(to: frame.offsetBy(dx: area.minX, dy: area.minY),
                         shift: CGVector(dx: -frame.minX, dy: -frame.minY))
            showExpansion()
            selectionChanged()
            changed()
        }
        needsDisplay = true
        onExpandModeChange?(false)
    }

    /// Puts on the canvas the cut of the screen the model's expansion calls for, after an
    /// expansion, an undo or a redo.
    private func showExpansion() {
        let want = model.expansion
        guard want != shownExpansion else { return }
        let image: CGImage
        if let want {
            // Its own pixels, so the canvas does not keep the whole frame alive through the cut.
            guard let frame = screenFrame, let cut = frame.cropping(to: want), let own = PNGJob.copy(cut) else { return }
            image = own
        } else {
            guard let opened = openedOriginal else { return }
            image = opened
        }
        shownExpansion = want
        original = image
        renderer = AnnotationRenderer(scale: Double(renderer.scale), imageSize: CGSize(width: image.width, height: image.height))
        boundsCache.removeAll()
        edgeColor = nil
        canvasRect = .null
        imageLayer.contents = image
        layoutCanvas()
        needsDisplay = true
        onImageChange?()
    }
    @objc func delete(_ sender: Any?) { deleteSelection() }
    /// With shapes selected, Cmd+C copies the shapes (to paste into this or another screenshot);
    /// otherwise it copies the image with annotations.
    @objc func copy(_ sender: Any?) {
        let shapes = model.selectedShapes
        guard !shapes.isEmpty, let data = try? JSONEncoder().encode(shapes) else { onCopy?(); return }
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setData(data, forType: Self.shapesType)
    }

    @objc func paste(_ sender: Any?) {
        guard let data = NSPasteboard.general.data(forType: Self.shapesType),
              let shapes = try? JSONDecoder().decode([Annotation].self, from: data) else { return }
        let offset = CGVector(dx: 12 * renderer.scale, dy: 12 * renderer.scale)
        model.insert(shapes.map { $0.moved(by: offset) })
        needsDisplay = true
        selectionChanged()
        changed()
    }

    /// Duplicates the selection, or with nothing selected the last shape drawn; the copy is selected.
    @objc func duplicate(_ sender: Any?) {
        if model.selection.isEmpty, let last = model.shapes.last { model.selection = [last.id] }
        guard !model.selection.isEmpty else { return }
        model.duplicateSelection(offset: CGVector(dx: 12 * renderer.scale, dy: 12 * renderer.scale))
        needsDisplay = true
        selectionChanged()
        changed()
    }

    static let shapesType = NSPasteboard.PasteboardType("com.ekuznetski.klipp.shapes")
    var onCopy: (() -> Void)?

    func validateMenuItem(_ item: NSMenuItem) -> Bool {
        switch item.action {
        case #selector(undo(_:)): return model.canUndo
        case #selector(redo(_:)): return model.canRedo
        case #selector(delete(_:)): return !model.selection.isEmpty
        case #selector(duplicate(_:)): return !model.selection.isEmpty || !model.shapes.isEmpty
        case #selector(paste(_:)): return NSPasteboard.general.data(forType: Self.shapesType) != nil
        default: return true
        }
    }

    // MARK: Eyedropper

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        trackingAreas.forEach(removeTrackingArea)
        addTrackingArea(NSTrackingArea(rect: .zero, options: [.mouseMoved, .mouseEnteredAndExited, .activeInKeyWindow, .inVisibleRect],
                                       owner: self, userInfo: nil))
    }

    override func mouseMoved(with event: NSEvent) {
        guard tool == .eyedropper else {
            if let r = rotationGrip(at: point(event)) {
                setRotationCursor(grip: r.grip, center: r.center)
            } else if showsRotationCursor {
                showsRotationCursor = false
                NSCursor.arrow.set()
            }
            return
        }
        hoverPoint = point(event)
        setNeedsDisplay(sampleRect)
        sampleRect = sampleFrame(at: hoverPoint!)
        setNeedsDisplay(sampleRect)
    }

    private var showsRotationCursor = false
    /// Turning cursors by direction, in 10-degree steps, made on first use.
    private var rotationCursors: [Int: NSCursor] = [:]

    /// A curved two-headed arrow bowing away from `center` towards `grip`, as in Figma.
    private func setRotationCursor(grip: CGPoint, center: CGPoint) {
        let step = Int((atan2(grip.y - center.y, grip.x - center.x) * 180 / .pi / 10).rounded())
        let key = (step % 36 + 36) % 36
        let cursor = rotationCursors[key] ?? {
            let c = Self.rotationCursor(angle: CGFloat(key) * 10 * .pi / 180)
            rotationCursors[key] = c
            return c
        }()
        cursor.set()
        showsRotationCursor = true
    }

    private static func rotationCursor(angle: CGFloat) -> NSCursor {
        let side: CGFloat = 28
        let image = NSImage(size: NSSize(width: side, height: side), flipped: true) { _ in
            guard let ctx = NSGraphicsContext.current?.cgContext else { return false }
            ctx.translateBy(x: side / 2, y: side / 2)
            ctx.rotate(by: angle)
            // The usual rotate cursor: a quarter-circle arc bowing out along +x with a filled head at
            // each end, black on a white halo so it reads on any screenshot.
            let radius: CGFloat = 9, half = CGFloat.pi / 4
            let c = CGPoint(x: -radius * 0.85, y: 0)
            let arc = CGMutablePath()
            arc.addArc(center: c, radius: radius, startAngle: -half, endAngle: half, clockwise: false)
            let heads = CGMutablePath()
            for (a, dir) in [(-half, CGFloat(-1)), (half, CGFloat(1))] {
                let end = CGPoint(x: c.x + radius * cos(a), y: c.y + radius * sin(a))
                // Along the tangent, away from the arc, and across it.
                let tx = -sin(a) * dir, ty = cos(a) * dir, nx = cos(a), ny = sin(a)
                heads.move(to: CGPoint(x: end.x + tx * 4.5, y: end.y + ty * 4.5))
                heads.addLine(to: CGPoint(x: end.x + nx * 3.3 - tx * 0.3, y: end.y + ny * 3.3 - ty * 0.3))
                heads.addLine(to: CGPoint(x: end.x - nx * 3.3 - tx * 0.3, y: end.y - ny * 3.3 - ty * 0.3))
                heads.closeSubpath()
            }
            // One outline, so the halo leaves no seam where the heads meet the arc.
            let shape = arc.copy(strokingWithWidth: 1.7, lineCap: .butt, lineJoin: .miter, miterLimit: 4).union(heads)
            ctx.addPath(shape)
            ctx.setStrokeColor(NSColor.white.cgColor)
            ctx.setLineWidth(2.4)
            ctx.setLineJoin(.round)
            ctx.strokePath()
            ctx.addPath(shape)
            ctx.setFillColor(NSColor.black.cgColor)
            ctx.fillPath()
            return true
        }
        return NSCursor(image: image, hotSpot: NSPoint(x: side / 2, y: side / 2))
    }

    override func mouseExited(with event: NSEvent) {
        if showsRotationCursor, drag == nil { showsRotationCursor = false; NSCursor.arrow.set() }
        hoverPoint = nil
        setNeedsDisplay(sampleRect)
        sampleRect = .null
    }

    /// The colour sample next to the cursor: a swatch with its HEX, sized in screen points.
    private func sampleFrame(at p: CGPoint) -> CGRect {
        let u = pixelsPerScreenPoint
        return CGRect(x: p.x + 16 * u, y: p.y + 16 * u, width: 104 * u, height: 30 * u)
    }

    private func drawSample(in ctx: CGContext) {
        guard tool == .eyedropper, let p = hoverPoint, let c = RGBA.pixel(original, at: p) else { return }
        let u = pixelsPerScreenPoint
        let r = sampleFrame(at: p)
        ctx.saveGState()
        ctx.setFillColor(NSColor.black.withAlphaComponent(0.75).cgColor)
        ctx.addPath(CGPath(roundedRect: r, cornerWidth: 8 * u, cornerHeight: 8 * u, transform: nil))
        ctx.fillPath()
        let swatch = CGRect(x: r.minX + 6 * u, y: r.minY + 6 * u, width: 18 * u, height: 18 * u)
        ctx.setFillColor(c.cgColor)
        ctx.fillEllipse(in: swatch)
        ctx.setStrokeColor(NSColor.white.withAlphaComponent(0.8).cgColor)
        ctx.setLineWidth(u)
        ctx.strokeEllipse(in: swatch)
        let text = NSAttributedString(string: c.hex, attributes: [
            .font: NSFont.monospacedSystemFont(ofSize: 13 * u, weight: .medium), .foregroundColor: NSColor.white])
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(cgContext: ctx, flipped: true)
        text.draw(at: CGPoint(x: swatch.maxX + 8 * u, y: r.minY + 6 * u))
        NSGraphicsContext.restoreGraphicsState()
        ctx.restoreGState()
    }

    // MARK: Straight pen lines

    private func restartHoldTimer(at p: CGPoint) {
        holdAnchor = p
        holdTimer?.invalidate()
        holdTimer = Timer.scheduledTimer(withTimeInterval: Self.holdToStraighten, repeats: false) { [weak self] _ in
            MainActor.assumeIsolated { self?.holdElapsed() }
        }
    }

    /// The mouse rested on a pen stroke: from now on it is a straight line from its start.
    private func holdElapsed() {
        holdTimer = nil
        guard case .creating(let id, _)? = drag, !penStraight, let kind = model.shapes.first(where: { $0.id == id })?.kind else { return }
        let pts: [CGPoint]
        switch kind {
        case .pen(let p, _, _, _), .marker(let p): pts = p
        default: return
        }
        // A closed pen stroke that looks like a rectangle or an ellipse snaps to a clean one.
        let analysis: ShapeRecognizer.Analysis? = { if case .pen = kind { return ShapeRecognizer.analyze(pts) } else { return nil } }()
        if let analysis { Log.editor.notice("shape check \(analysis.description, privacy: .public)") }
        if let shape = analysis?.result {
            change(id, live: true) { a in
                switch shape {
                case .rectangle(let r): a.kind = .rectangle(r)
                case .ellipse(let r): a.kind = .ellipse(r)
                case .rotatedEllipse(let c, let radii, let angle):
                    // A tilted ellipse stays a pen stroke, redrawn as a clean ellipse in the same style.
                    if case .pen(_, let style, let strength, let version) = a.kind {
                        a.kind = .pen(points: ShapeRecognizer.ellipsePoints(center: c, radii: radii, angle: angle, spacing: 3 * self.renderer.scale),
                                      style: style, strength: strength, penVersion: version)
                    }
                }
            }
            shapeSnapped = true
            return
        }
        // A roughly straight stroke becomes a line from its start; a complex one keeps its shape and
        // only its last stretch, after the last turn, becomes straight.
        let k = StraightLine.straightTailStart(pts, tolerance: { [scale = renderer.scale] in max(6 * scale, $0 * 0.08) })
        guard let last = pts.last, hypot(last.x - pts[k].x, last.y - pts[k].y) > 10 * renderer.scale else { return }
        straightPrefix = Array(pts[..<k])
        straightFrom = pts[k]
        penStraight = true
        Log.editor.info("straighten from point \(k, privacy: .public) of \(pts.count, privacy: .public)")
        straighten(id, to: last, snap: NSEvent.modifierFlags.contains(.shift))
    }

    private func straighten(_ id: UUID, to p: CGPoint, snap: Bool) {
        change(id, live: true) { a in
            switch a.kind {
            case .pen(_, let s, let k, let v):
                let end = StraightLine.end(from: straightFrom, to: p, snap: snap)
                a.kind = .pen(points: straightPrefix + StraightLine.points(from: straightFrom, to: end, spacing: 2 * renderer.scale),
                              style: s, strength: k, penVersion: v)
            case .marker:
                a.kind = .marker(points: straightPrefix + [straightFrom, StraightLine.end(from: straightFrom, to: p, snap: snap)])
            default: break
            }
        }
        layoutCanvas()
    }

    /// Shift or Alt pressed or released while drawing: apply it at once, without a mouse move.
    override func flagsChanged(with event: NSEvent) {
        guard case .creating(let id, let start)? = drag, let window else { return super.flagsChanged(with: event) }
        if shapeSnapped { return }
        let p = convert(window.mouseLocationOutsideOfEventStream, from: nil)
        if penStraight {
            straighten(id, to: p, snap: event.modifierFlags.contains(.shift))
        } else if case .pen? = model.shapes.first(where: { $0.id == id })?.kind {
            return
        } else {
            reshapeCreating(id, start: start, to: p, flags: event.modifierFlags)
        }
    }

    /// The shape being drawn, from its start to `p`. Shift snaps an arrow to 15-degree steps and
    /// makes a rectangle (or hiding area) square; Alt draws a rectangle from its centre.
    private func reshapeCreating(_ id: UUID, start: CGPoint, to p: CGPoint, flags: NSEvent.ModifierFlags) {
        let shift = flags.contains(.shift), alt = flags.contains(.option)
        var dx = p.x - start.x, dy = p.y - start.y
        if shift {
            let side = max(abs(dx), abs(dy))
            dx = dx < 0 ? -side : side
            dy = dy < 0 ? -side : side
        }
        let rect = alt ? CGRect(x: start.x - dx, y: start.y - dy, width: 2 * dx, height: 2 * dy)
                       : CGRect(x: start.x, y: start.y, width: dx, height: dy)
        change(id, live: true) { a in
            switch a.kind {
            case .arrow: a.kind = .arrow(from: start, to: StraightLine.end(from: start, to: p, snap: shift))
            case .pen(var pts, let s, let k, let v): pts.append(p); a.kind = .pen(points: pts, style: s, strength: k, penVersion: v)
            case .rectangle: a.kind = .rectangle(rect)
            case .pixelate: a.kind = .pixelate(rect)
            case .solid: a.kind = .solid(rect)
            case .spotlight: a.kind = .spotlight(rect)
            case .ellipse: a.kind = .ellipse(rect)
            case .marker(var pts):
                // Shift: a straight highlight from the start, at 15-degree steps.
                if shift { a.kind = .marker(points: [start, StraightLine.end(from: start, to: p, snap: true)]) } else { pts.append(p); a.kind = .marker(points: pts) }
            case .text, .counter: break
            }
        }
        layoutCanvas()
    }

    // MARK: Text editing

    /// The text being edited, with the field's current string.
    private var editingText: Annotation? {
        guard let tv = textEditor, var a = model.shapes.first(where: { $0.id == editingTextID }),
              case .text(let origin, _) = a.kind else { return nil }
        a.kind = .text(origin: origin, string: tv.string)
        return a
    }

    private func beginTextEdit(_ a: Annotation) {
        guard let tv = TextEditField.make(for: a, renderer: renderer) else { return }
        commitText()
        editingTextID = a.id
        select(a.id)
        editingBackground = renderer.bounds(a)
        tv.delegate = self
        // A turned text is edited turned, about its origin like the finished text.
        tv.frameRotation = CGFloat((a.rotation ?? 0) * 180 / .pi)
        addSubview(tv)
        textEditor = tv
        layoutCanvas()
        window?.makeFirstResponder(tv)
        tv.selectAll(nil)
        invalidate([a.id])
    }

    /// The text being typed took a new size or colour: restyle the field and refit its background.
    private func restyleEditingText() {
        guard let tv = textEditor, let a = editingText else { return }
        TextEditField.style(tv, as: a, renderer: renderer)
        textDidChange(Notification(name: NSText.didChangeNotification, object: tv))
    }

    func textView(_ textView: NSTextView, doCommandBy selector: Selector) -> Bool {
        // Ctrl+A selects all the text, like Cmd+A (as Ctrl+C copies like Cmd+C); macOS would only
        // move the caret to the start of the paragraph.
        if let event = NSApp.currentEvent, event.type == .keyDown, event.keyCode == 0,
           event.modifierFlags.intersection(.deviceIndependentFlagsMask) == .control {
            textView.selectAll(nil)
            return true
        }
        switch selector {
        case #selector(NSResponder.insertNewline(_:)):
            if NSEvent.modifierFlags.contains(.shift) { return false }
            commitText(); return true
        case #selector(NSResponder.cancelOperation(_:)):
            // Esc ends typing and keeps the text, like Return.
            commitText(); return true
        default: return false
        }
    }

    func textDidChange(_ notification: Notification) {
        textEditor?.sizeToFit()
        layoutCanvas()
        // Redraw the background under the field: it follows the text as it grows or shrinks.
        guard let a = editingText else { return }
        let rect = renderer.bounds(a)
        setNeedsDisplay(editingBackground.union(rect).insetBy(dx: -2, dy: -2))
        editingBackground = rect
    }

    /// Ends text editing. A new text is one undo step, or nothing if it ends empty; an existing
    /// text that ends empty is deleted.
    func commitText() {
        guard let tv = textEditor, let id = editingTextID else { return }
        textEditor = nil
        editingTextID = nil
        tv.removeFromSuperview()
        // Kept exactly as typed, so the background does not change size when editing ends; only a
        // text with nothing but spaces and line breaks counts as empty.
        let text = tv.string
        let isEmpty = text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        let setText: (inout Annotation) -> Void = { a in
            if case .text(let o, _) = a.kind { a.kind = .text(origin: o, string: text) }
        }
        if model.isLive {
            if isEmpty {
                model.cancelLive()
            } else {
                model.preview { shapes in if let i = shapes.firstIndex(where: { $0.id == id }) { setText(&shapes[i]) } }
                model.endLive()
            }
        } else if isEmpty {
            model.delete(id)
        } else {
            model.update(id, setText)
        }
        needsDisplay = true
        window?.makeFirstResponder(self)
        selectionChanged()
        changed()
    }
}

final class FlippedView: NSView {
    override var isFlipped: Bool { true }
}

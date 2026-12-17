import AppKit
import ImageIO
import KlippCore

/// The editor window: history strip on the left, canvas with zoom on the right, toolbar on top.
/// Edits save themselves (annotations and the flattened PNG) shortly after each change. The window
/// and its images are released on close; only the small state needed to reopen is kept.
@MainActor
final class EditorWindowController: NSObject, NSWindowDelegate, NSMenuItemValidation {
    static let shared = EditorWindowController()

    private var window: NSWindow?
    private var openGeneration = 0
    /// The capture being decoded for `open`, until it lands or is superseded.
    private var pendingName: String?
    private var canvas: CanvasView?
    private var scrollView: NSScrollView?
    private var toolbar: EditorToolbar?
    private var zoomPill: ZoomPill?
    private var history: HistorySidebar?
    /// Notification observers of the open window; removed on close.
    private var observers: [NSObjectProtocol] = []

    /// What is open: a saved capture, or the in-memory latest capture when autosave is off.
    private var record: CaptureRecord?
    /// How the open screenshot was stitched; nil for one that is not a stitch.
    private var stitchInfo: Stitch.Info?
    /// Name of the capture open in the editor, so background cleanup never touches it.
    var openCaptureName: String? { record?.name }
    private var savedRevision = 0
    /// The original as last written (or as opened): an expanded one is written again on save.
    private var savedOriginal: CGImage?
    private var saveWork: DispatchWorkItem?
    /// All writes go through one serial queue, so an older save can never land after a newer one.
    private let saveQueue = DispatchQueue(label: "klipp.editor.save", qos: .utility)
    private var reportedSaveFailure = false
    /// Annotations of the unsaved capture (autosave off), kept while Klipp runs.
    /// Keyed by the capture's id, not its image: the image object is replaced after the capture is encoded.
    private var unsaved: (id: Int, document: AnnotationDocument)?
    /// The id of the unsaved capture on the canvas, if that is what is open.
    private var unsavedID: Int?

    private var store: CaptureStore { CaptureStore(folder: CaptureSettings.folder) }

    // MARK: Opening

    /// Opens the latest capture: the in-memory one if it has not been saved, else the newest in history.
    /// `screen`: the editor comes up on it (moving there if open elsewhere); nil leaves it where it is.
    func openLatest(on screen: NSScreen? = nil) {
        if let latest = CaptureOutput.shared.latest {
            if let record = latest.record, FileManager.default.fileExists(atPath: record.originalURL.path) {
                open(record, on: screen)
                return
            }
            if latest.record == nil {
                openUnsaved(latest.image, scale: latest.scale, id: latest.id, on: screen)
                return
            }
        }
        if let newest = store.list().first { open(newest, on: screen) } else { showWindow(on: screen) }
    }

    /// The screen under the pointer: where the preview was clicked or the capture was taken.
    static var screenUnderMouse: NSScreen? {
        let mouse = NSEvent.mouseLocation
        return NSScreen.screens.first { NSMouseInRect(mouse, $0.frame, false) }
    }

    /// `keepFocus`: opened from the navigator, which keeps the keyboard (arrows, Space, Delete, Cmd+C).
    func open(_ record: CaptureRecord, keepFocus: Bool = false, on screen: NSScreen? = nil) {
        Log.editor.notice("open \(record.name, privacy: .public), \(MemoryUsage.summary, privacy: .public)")
        leaveCurrent()
        // Quick clicks through the history decode in order; only the last one is shown.
        openGeneration += 1
        let generation = openGeneration
        pendingName = record.name
        let revisionAtOpen = canvas?.model.revision
        let url = record.originalURL, annotations = record.annotationsURL
        // A screen is not Sendable: carry its display id across the decode and look it up again.
        let display = screen?.displayID
        // Decoding a 5K PNG takes tens of milliseconds: off the main thread, after pending writes.
        saveQueue.async {
            guard let original = Self.loadImage(url) else {
                Log.editor.error("cannot load \(url.path, privacy: .public)")
                // Deleted outside Klipp (Finder, Trash): drop the row instead of leaving a dead one.
                DispatchQueue.main.async { MainActor.assumeIsolated {
                    let editor = EditorWindowController.shared
                    guard editor.openGeneration == generation else { return }
                    editor.pendingName = nil
                    editor.historyChanged()
                    editor.toast("This screenshot is no longer on disk")
                } }
                return
            }
            let scale = Self.scale(of: url)
            let data = (try? Data(contentsOf: annotations)) ?? CaptureStore.emptyAnnotations
            let document = (try? AnnotationDocument.decode(data, fallbackScale: scale)) ?? AnnotationDocument(scale: scale)
            let stitchInfo = (try? Data(contentsOf: record.stitchURL)).flatMap { try? JSONDecoder().decode(Stitch.Info.self, from: $0) }
            DispatchQueue.main.async { MainActor.assumeIsolated {
                let editor = EditorWindowController.shared
                guard editor.openGeneration == generation else { return }
                editor.pendingName = nil
                // The outgoing capture stayed editable while this one decoded: save those edits too.
                editor.leaveCurrent()
                // Reopening the capture that is already open: the decode predates the edits made
                // meanwhile, so the open canvas is the newer state; keep it.
                if editor.record?.name == record.name, let canvas = editor.canvas,
                   canvas.model.revision != revisionAtOpen {
                    return
                }
                editor.record = record
                editor.unsavedID = nil
                editor.stitchInfo = stitchInfo
                editor.toolbar?.show(stitchGap: stitchInfo?.gap)
                editor.show(original: original, document: document, keepFocus: keepFocus,
                            on: NSScreen.screens.first { $0.displayID != nil && $0.displayID == display })
                editor.history?.select(record)
            } }
        }
    }

    /// `background`: a new capture replaces what an editor left open shows, without bringing the editor
    /// forward or touching the clipboard, so switching to Klipp later shows the newest screenshot.
    func openUnsaved(_ image: CGImage, scale: CGFloat, id: Int, background: Bool = false, on screen: NSScreen? = nil) {
        Log.editor.notice("open unsaved capture \(image.width, privacy: .public)x\(image.height, privacy: .public) background=\(background, privacy: .public), \(MemoryUsage.summary, privacy: .public)")
        leaveCurrent()
        openGeneration += 1
        pendingName = nil
        record = nil
        unsavedID = id
        stitchInfo = nil
        toolbar?.show(stitchGap: nil)
        let document = unsaved.flatMap { $0.id == id ? $0.document : nil } ?? AnnotationDocument(scale: Double(scale))
        show(original: image, document: document, background: background, on: screen)
        history?.select(nil)
    }

    /// Whether an editor window is open (also when minimized), so a new capture should go into it.
    var isOpen: Bool { window != nil }

    /// Offers Expand when the open capture is the latest one, whose screen frame is kept. A capture
    /// already expanded keeps its place in the frame, so undoing still lines up.
    private func updateExpandable() {
        guard let canvas else { return }
        let area = LastScreen.area(record: record?.name, capture: unsavedID)
        if canvas.model.expansion == nil || area == nil { canvas.screenArea = area }
        if area == nil, canvas.isExpanding { canvas.endExpand(apply: false) }
        toolbar?.showExpand(available: area != nil, active: canvas.isExpanding)
    }

    /// The Expand button: enters Expand mode, decoding the screen frame the first time; pressed
    /// again while expanding, it applies.
    private func expand() {
        guard let canvas else { return }
        if canvas.isExpanding { canvas.endExpand(apply: true); return }
        guard canvas.screenArea != nil else { return }
        if canvas.hasScreenFrame { canvas.beginExpand(); return }
        let generation = openGeneration
        LastScreen.load { [weak self] frame in
            guard let self, self.openGeneration == generation, let frame else { return }
            self.canvas?.beginExpand(frame: frame)
        }
    }

    /// Finishes text editing and saves whatever is open before something else replaces it.
    private func leaveCurrent() {
        guard let canvas else { return }
        canvas.commitText()
        if record == nil, canvas.original.width > 1, let id = unsavedID {
            unsaved = (id, canvas.document)
            // An expanded unsaved capture reopens expanded, its shapes matching it.
            if canvas.original !== savedOriginal {
                CaptureOutput.shared.replaceLatest(canvas.original, id: id)
                savedOriginal = canvas.original
            }
        }
        flushSave()
    }

    private func show(original: CGImage, document: AnnotationDocument, keepFocus: Bool = false,
                      background: Bool = false, on screen: NSScreen? = nil) {
        let switching = window?.isVisible == true
        if !background { showWindow(on: screen) }
        guard let canvas else { return }
        if switching, !background, let layer = scrollView?.layer {
            // Another screenshot replaces the open one: a short cross-fade instead of a cut.
            let fade = CATransition()
            fade.type = .fade
            fade.duration = 0.15
            layer.add(fade, forKey: "switch")
        }
        // The new image starts centred: a fling or zoom glide still running from the last one must not
        // carry it off.
        (scrollView as? ZoomingScrollView)?.stopMotion()
        canvas.load(original: original, document: document)
        savedOriginal = original
        updateExpandable()
        savedRevision = canvas.model.revision
        toolbar?.setHistory(canUndo: false, canRedo: false)
        window?.contentView?.layoutSubtreeIfNeeded()
        fit()
        if !keepFocus { window?.makeFirstResponder(canvas) }
        // The capture itself already put the screenshot on the clipboard.
        if background { return }
        // A screenshot opened in the editor is about to be sent somewhere: it goes on the clipboard
        // now, and follows the edits from here on.
        scheduleClipboardUpdate(claim: true, delay: 0.05)
    }

    private func showWindow(on screen: NSScreen? = nil) {
        // While the editor is open Klipp is a regular app: Dock icon, Cmd+Tab, its own menu bar.
        if NSApp.activationPolicy() != .regular { NSApp.setActivationPolicy(.regular) }
        if window == nil {
            build(on: screen)
            history?.reload()
        } else if let screen, let w = window,
                  !screen.frame.contains(CGPoint(x: w.frame.midX, y: w.frame.midY)) {
            // On another screen: move over at the default size; on the right one it keeps its own frame.
            w.setFrame(Self.defaultFrame(on: screen), display: false)
        }
        AppActivation.bringToFront()
        window?.makeKeyAndOrderFront(nil)
    }

    /// A new capture or a deletion changed the history.
    func historyChanged() {
        history?.reload()
        history?.select(record)
    }

    /// The capture open as unsaved (opened before its files were written) now has files: attach
    /// them, so edits made meanwhile and from now on save themselves.
    func captureSaved(id: Int, as saved: CaptureRecord) {
        history?.reload()
        guard record == nil, canvas != nil, unsavedID == id else { return }
        record = saved
        unsavedID = nil
        unsaved = nil
        updateExpandable()
        savedRevision = -1
        flushSave()
        history?.select(saved)
    }

    // MARK: Building

    /// The editor's first frame on `screen`: most of its visible area, centred.
    private static func defaultFrame(on screen: NSScreen?) -> CGRect {
        let area = (screen ?? NSScreen.main)?.visibleFrame ?? CGRect(x: 0, y: 0, width: 1400, height: 900)
        return area.insetBy(dx: area.width * 0.1, dy: area.height * 0.08)
    }

    private func build(on screen: NSScreen?) {
        let frame = Self.defaultFrame(on: screen)
        let w = NSWindow(contentRect: frame, styleMask: [.titled, .closable, .resizable, .miniaturizable, .fullSizeContentView],
                         backing: .buffered, defer: false)
        w.title = "Klipp"
        // One dark surface: no separate title bar band; the traffic lights sit over the navigator.
        w.titlebarAppearsTransparent = true
        w.titleVisibility = .hidden
        w.isReleasedWhenClosed = false
        // No zoom-in on open: the window appears at its final size.
        w.animationBehavior = .none
        w.delegate = self
        w.setFrame(frame, display: false)
        // The navigator, the tools, the colours and Copy still fit; everything else folds away.
        w.contentMinSize = CGSize(width: 920, height: 480)

        let blank = CGContext(data: nil, width: 1, height: 1, bitsPerComponent: 8, bytesPerRow: 0,
                              space: CGColorSpace(name: CGColorSpace.sRGB)!,
                              bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue)!.makeImage()!
        let canvas = CanvasView(original: blank, document: AnnotationDocument(scale: 1))
        let scroll = ZoomingScrollView()
        scroll.onZoom = { [weak canvas, weak self] in
            canvas?.zoomChanged()
            if let m = self?.scrollView?.magnification { self?.zoomPill?.setZoom(m) }
        }
        // No scroll bars: a zoomed-in image moves with the trackpad or wheel. Scroll bars that come
        // and go also change the visible size, which made the canvas relayout back and forth.
        scroll.hasVerticalScroller = false
        scroll.hasHorizontalScroller = false
        scroll.allowsMagnification = true
        scroll.maxMagnification = 16
        scroll.backgroundColor = NSColor(white: 0.12, alpha: 1)
        scroll.contentView = FreeClipView()
        scroll.documentView = canvas.container
        // Screenshots deleted or added outside Klipp (Finder, Trash) show up when Klipp comes forward.
        let center = NotificationCenter.default
        observers = [center.addObserver(forName: NSApplication.didBecomeActiveNotification, object: nil,
                                        queue: .main) { _ in
            MainActor.assumeIsolated { EditorWindowController.shared.historyChanged() }
        }]
        // A resized window fits the image at another zoom, so the smallest zoom follows it.
        observers.append(center.addObserver(forName: NSView.frameDidChangeNotification, object: scroll,
                                            queue: .main) { _ in
            MainActor.assumeIsolated { EditorWindowController.shared.updateZoomLimits() }
        })
        observers.append(center.addObserver(forName: NSScrollView.didEndLiveMagnifyNotification, object: scroll,
                                            queue: .main) { [weak canvas, weak scroll] _ in
            MainActor.assumeIsolated {
                canvas?.zoomChanged()
                if let scroll { EditorWindowController.shared.zoomPill?.setZoom(scroll.magnification) }
            }
        })


        let toolbar = EditorToolbar()
        let history = HistorySidebar()
        history.onSelect = { [weak self] record in self?.open(record, keepFocus: true) }
        history.onDelete = { [weak self] records in self?.trash(records) }
        history.onCopy = { [weak self] records in self?.copy(records) }
        history.onStitch = { [weak self] records, direction, gap in self?.stitch(records, direction, gap: gap) }
        history.onCompare = { before, after in
            guard let a = Self.loadImage(before.pngURL), let b = Self.loadImage(after.pngURL) else { return }
            CompareWindowController.shared.show(before: a, after: b, scale: Self.scale(of: before.pngURL))
        }
        history.onCopyText = { [weak self] record in
            guard let image = Self.loadImage(record.pngURL) else { return }
            self?.copyRecognizedText(of: image, region: nil)
        }

        toolbar.onTool = { [weak canvas] t in canvas?.tool = t }
        toolbar.onColor = { [weak canvas] c in canvas?.apply(color: c) }
        // The eyedropper: the colour becomes current and goes into the custom swatch, its HEX to the
        // clipboard, and the tool used before comes back.
        // Entering crop mode shows the whole image; leaving it shows only the crop. Refit either way.
        canvas.onCropModeChange = { [weak self] _ in self?.fit(animated: true) }
        canvas.onNotice = { [weak self] message in self?.toast(message) }
        canvas.onPickColor = { [weak canvas, weak toolbar] c in
            guard let canvas else { return }
            toolbar?.setCustom(c)
            canvas.apply(color: c)
            NSPasteboard.general.clearContents()
            NSPasteboard.general.setString(c.hex, forType: .string)
            let back = canvas.toolBeforeEyedropper
            canvas.tool = back
            toolbar?.selectTool(back)
        }
        toolbar.onSize = { [weak canvas] s in canvas?.apply(size: s) }
        toolbar.onPenStyle = { [weak canvas] s in canvas?.penStyle = s }
        canvas.arrowStyle = EditorToolbar.savedArrowStyle
        canvas.penStyle = EditorToolbar.savedPenStyle
        canvas.penStrength = EditorToolbar.savedPenStrength
        canvas.redactMode = EditorToolbar.savedRedactMode
        toolbar.onArrowStyle = { [weak canvas] s in canvas?.apply(arrowStyle: s) }
        toolbar.onPenStrength = { [weak canvas] v in canvas?.penStrength = v }
        toolbar.onRedactMode = { [weak canvas] m in canvas?.apply(redactMode: m) }
        toolbar.onCopy = { [weak self] in self?.copyFlattened() }
        toolbar.onCopyText = { [weak self] in self?.copyText(nil) }
        toolbar.onPin = { [weak self] in self?.pinOnTop(nil) }
        toolbar.onExpand = { [weak self] in self?.expand() }
        canvas.onExpandModeChange = { [weak self] active in
            guard let self, let canvas = self.canvas else { return }
            self.toolbar?.showExpand(available: canvas.screenArea != nil, active: active)
            self.fit(animated: true)
        }
        canvas.onImageChange = { [weak self] in
            guard let self, let canvas = self.canvas else { return }
            if let area = canvas.currentArea { LastScreen.setArea(area, record: self.record?.name, capture: self.unsavedID) }
            self.fit(animated: true)
        }
        LastScreen.onChange = { [weak self] in self?.updateExpandable() }
        toolbar.onStitchGap = { [weak self] gap in self?.regap(gap) }
        toolbar.onUndo = { [weak canvas] in canvas?.undo(nil) }
        toolbar.onRedo = { [weak canvas] in canvas?.redo(nil) }
        let zoomPill = ZoomPill()
        zoomPill.onZoom = { [weak self] action in
            switch action {
            case .zoomIn: self?.zoomIn(nil)
            case .zoomOut: self?.zoomOut(nil)
            case .fit: self?.fit(animated: true)
            case .actual: self?.zoomToActualSize(nil)
            }
        }
        canvas.onToolKey = { [weak toolbar, weak canvas] t in toolbar?.selectTool(t); canvas?.tool = t }
        canvas.onStepHistory = { [weak self] step in
            guard let self, let next = self.history?.record(after: self.record, step: step) else { return }
            self.open(next)
        }
        canvas.onChange = { [weak self, weak toolbar, weak canvas] in
            if let model = canvas?.model { toolbar?.setHistory(canUndo: model.canUndo, canRedo: model.canRedo) }
            self?.scheduleSave()
        }
        canvas.onSelectionChange = { [weak toolbar] a in
            toolbar?.show(selection: a)
            guard let a else { return }
            toolbar?.show(color: a.color, size: a.size)
            if case .arrow = a.kind { toolbar?.show(arrowStyle: a.arrowStyle ?? .classic) }
            if let mode = a.redactMode { toolbar?.show(redactMode: mode) }
        }
        // Cmd+C (or Ctrl+C) with no shapes selected copies the image and closes the editor.
        canvas.onCopy = { [weak self] in
            self?.copyFlattened()
            self?.window?.performClose(nil)
        }
        canvas.onClose = { [weak w] in w?.performClose(nil) }

        let under = Self.separator()
        let right = NSStackView(views: [toolbar, under, scroll])
        right.orientation = .vertical
        right.spacing = 0
        right.setHuggingPriority(.defaultLow, for: .horizontal)
        zoomPill.translatesAutoresizingMaskIntoConstraints = false
        right.addSubview(zoomPill)
        NSLayoutConstraint.activate([
            zoomPill.trailingAnchor.constraint(equalTo: scroll.trailingAnchor, constant: -12),
            zoomPill.bottomAnchor.constraint(equalTo: scroll.bottomAnchor, constant: -12),
        ])
        let edge = Self.separator()
        let split = NSStackView(views: [history, edge, right])
        split.orientation = .horizontal
        split.spacing = 0
        split.alignment = .top
        history.widthAnchor.constraint(equalToConstant: 168).isActive = true
        history.heightAnchor.constraint(equalTo: split.heightAnchor).isActive = true
        right.heightAnchor.constraint(equalTo: split.heightAnchor).isActive = true
        edge.heightAnchor.constraint(equalTo: split.heightAnchor).isActive = true
        edge.widthAnchor.constraint(equalToConstant: 1).isActive = true
        under.widthAnchor.constraint(equalTo: right.widthAnchor).isActive = true
        under.heightAnchor.constraint(equalToConstant: 1).isActive = true
        toolbar.widthAnchor.constraint(equalTo: right.widthAnchor).isActive = true
        scroll.widthAnchor.constraint(equalTo: right.widthAnchor).isActive = true
        w.contentView = split
        w.initialFirstResponder = canvas

        window = w
        self.canvas = canvas
        scrollView = scroll
        self.toolbar = toolbar
        self.zoomPill = zoomPill
        self.history = history
    }

    /// A 1 pt line between the toolbar and the canvas, and between the navigator and the canvas.
    private static func separator() -> NSBox {
        let line = NSBox()
        line.boxType = .separator
        return line
    }

    // MARK: Zoom

    /// Fits the image (with any canvas added past it) in the window, never above actual size, and
    /// centres it. The padding leaves room around it to start a shape outside the image.
    func fit(animated: Bool = false) {
        guard let scrollView, let canvas else { return }
        updateZoomLimits()
        let available = scrollView.contentView.frame.size
        let target = canvas.visibleFrameInContainer
        guard target.width > 0, target.height > 0, available.width > 0 else { return }
        // The padding leaves room around the image to start a shape outside it; never above actual
        // size: the area to fit is at least what one window of the image shows at 100%.
        var area = target.insetBy(dx: -60, dy: -60)
        if area.width < available.width { area = area.insetBy(dx: -(available.width - area.width) / 2, dy: 0) }
        if area.height < available.height { area = area.insetBy(dx: 0, dy: -(available.height - area.height) / 2) }
        if animated {
            NSAnimationContext.runAnimationGroup({ ctx in
                ctx.duration = 0.2
                ctx.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
                scrollView.animator().magnify(toFit: area)
            }, completionHandler: { MainActor.assumeIsolated { EditorWindowController.shared.zoomSettled() } })
        } else {
            // Inside a zero-length animation, so it also replaces a zoom animation still running.
            NSAnimationContext.runAnimationGroup { ctx in
                ctx.duration = 0
                scrollView.animator().magnify(toFit: area)
            }
            zoomSettled()
        }
        zoomPill?.setZoom(min(available.width / area.width, available.height / area.height))
    }

    /// The image never shrinks to a dot: at the smallest zoom it is half its fitted size, or at
    /// least 120 points on its longer side, but never has to be larger than fitted.
    fileprivate func updateZoomLimits() {
        guard let scrollView, let canvas else { return }
        let available = scrollView.contentView.frame.size
        let target = canvas.visibleFrameInContainer
        guard target.width > 0, target.height > 0, available.width > 0, available.height > 0 else { return }
        let fitted = min(1, available.width / (target.width + 120), available.height / (target.height + 120))
        let readable = 120 / max(target.width, target.height)
        scrollView.minMagnification = min(fitted, max(fitted / 2, readable))
        Log.editor.info("zoom limits min=\(scrollView.minMagnification, privacy: .public) max=\(scrollView.maxMagnification, privacy: .public)")
    }

    /// Zoom around the visible centre, so the area being looked at stays in view; animated.
    private func setMagnification(_ m: CGFloat) {
        guard let scrollView else { return }
        let clamped = min(max(m, scrollView.minMagnification), scrollView.maxMagnification)
        let visible = scrollView.contentView.bounds
        zoomPill?.setZoom(clamped)
        NSAnimationContext.runAnimationGroup({ ctx in
            ctx.duration = 0.2
            ctx.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
            scrollView.animator().setMagnification(clamped, centeredAt: CGPoint(x: visible.midX, y: visible.midY))
        }, completionHandler: { MainActor.assumeIsolated { EditorWindowController.shared.zoomSettled() } })
    }

    /// After a zoom: the canvas covers the new visible area and redraws its handles at the new size.
    private func zoomSettled() {
        canvas?.zoomChanged()
        if let m = scrollView?.magnification { zoomPill?.setZoom(m) }
    }

    @objc func zoomIn(_ sender: Any?) { setMagnification((scrollView?.magnification ?? 1) * 1.25) }
    @objc func zoomOut(_ sender: Any?) { setMagnification((scrollView?.magnification ?? 1) * 0.8) }
    @objc func zoomToActualSize(_ sender: Any?) { setMagnification(1) }
    @objc func zoomToFit(_ sender: Any?) { fit(animated: true) }
    @objc func saveDocument(_ sender: Any?) { saveUnsaved() }

    func validateMenuItem(_ item: NSMenuItem) -> Bool {
        item.action == #selector(saveDocument(_:)) ? (record == nil && canvas != nil) : true
    }

    // MARK: Saving

    private func scheduleSave() {
        // Edits of a saved capture save themselves (and update the clipboard on the way); an unsaved
        // one waits for Cmd+S, but its clipboard image still follows the edits.
        guard record != nil else { scheduleClipboardUpdate(); return }
        guard let canvas, canvas.model.revision != savedRevision else { return }
        saveWork?.cancel()
        let work = DispatchWorkItem { [weak self] in MainActor.assumeIsolated { self?.flushSave() } }
        saveWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.4, execute: work)
    }

    private var clipboardWork: DispatchWorkItem?

    /// The edited image replaces Klipp's image on the clipboard once edits settle (unsaved captures;
    /// saved ones do it in `flushSave`). `claim` writes even if the clipboard holds something else.
    private func scheduleClipboardUpdate(claim: Bool = false, delay: TimeInterval = 0.4) {
        clipboardWork?.cancel()
        let work = DispatchWorkItem { [weak self] in
            MainActor.assumeIsolated {
                guard let canvas = self?.canvas else { return }
                let shapes = canvas.model.shapes, crop = canvas.model.crop, original = canvas.original, renderer = canvas.renderer
                DispatchQueue.global(qos: .userInitiated).async {
                    guard let flat = renderer.flatten(shapes, original: original, crop: crop),
                          let png = Self.png(flat, scale: renderer.scale) else { return }
                    DispatchQueue.main.async {
                        MainActor.assumeIsolated {
                            // Another screenshot opened meanwhile: this image is stale.
                            guard EditorWindowController.shared.canvas?.original === original else { return }
                            Clipboard.update(png: png, claim: claim)
                        }
                    }
                }
            }
        }
        clipboardWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + delay, execute: work)
    }

    /// Writes annotations and the flattened PNG of the open capture, in order, off the main thread.
    func flushSave() {
        saveWork?.cancel()
        saveWork = nil
        guard let record, let canvas, canvas.model.revision != savedRevision else { return }
        let revision = canvas.model.revision
        savedRevision = revision
        let document = canvas.document, original = canvas.original, renderer = canvas.renderer
        // Expanded (or the expansion undone): the original on disk must match the shapes again.
        let newOriginal = original !== savedOriginal ? original : nil
        saveQueue.async {
            let start = DispatchTime.now().uptimeNanoseconds
            do {
                if let newOriginal {
                    try PNGJob.encode(newOriginal, scale: CGFloat(document.scale)).write(to: record.originalURL, options: .atomic)
                    DispatchQueue.main.async { MainActor.assumeIsolated {
                        let editor = EditorWindowController.shared
                        if editor.record?.name == record.name { editor.savedOriginal = newOriginal }
                    } }
                }
                // Deleted outside Klipp (Finder, Trash) while still open here and edited since: the
                // edits are the user's work, so the screenshot comes back instead of losing them.
                // Klipp's own Delete closes the screenshot first, so it never reaches this.
                var restored = false
                if !FileManager.default.fileExists(atPath: record.originalURL.path) {
                    try FileManager.default.createDirectory(at: record.originalURL.deletingLastPathComponent(),
                                                            withIntermediateDirectories: true)
                    try PNGJob.encode(original, scale: CGFloat(document.scale)).write(to: record.originalURL, options: .atomic)
                    restored = true
                    Log.editor.notice("restored \(record.name, privacy: .public): deleted outside Klipp while being edited")
                }
                guard let flat = renderer.flatten(document.shapes, original: original, crop: document.crop),
                      let png = Self.png(flat, scale: CGFloat(document.scale)) else { throw CocoaError(.fileWriteUnknown) }
                try document.encoded().write(to: record.annotationsURL, options: .atomic)
                try png.write(to: record.pngURL, options: .atomic)
                DispatchQueue.main.async { MainActor.assumeIsolated { Clipboard.update(png: png) } }
                Log.editor.info("saved \(record.name, privacy: .public) rev=\(revision, privacy: .public) shapes=\(document.shapes.count, privacy: .public) \(png.count, privacy: .public) bytes in \(elapsedMs(since: start), privacy: .public) ms")
                DispatchQueue.main.async { MainActor.assumeIsolated {
                    let editor = EditorWindowController.shared
                    if restored { editor.historyChanged() } else { editor.history?.refreshThumbnail(record) }
                } }
            } catch {
                Log.editor.error("save failed \(record.name, privacy: .public): \(error.localizedDescription, privacy: .public)")
                DispatchQueue.main.async { MainActor.assumeIsolated { EditorWindowController.shared.saveFailed(error, revision: revision) } }
            }
        }
    }

    private func saveFailed(_ error: Error, revision: Int) {
        // Still dirty: the next change or close retries.
        if savedRevision == revision { savedRevision = -1 }
        guard !reportedSaveFailure else { return }
        reportedSaveFailure = true
        let alert = NSAlert()
        alert.messageText = "Klipp could not save the changes"
        alert.informativeText = error.localizedDescription
        alert.runModal()
    }

    /// Cmd+Q: finish the text being typed and wait for every pending write.
    func prepareForQuit() {
        canvas?.commitText()
        flushSave()
        saveQueue.sync {}
    }

    /// Cmd+S when autosave is off: puts the unsaved capture, with its annotations, into history.
    /// The document and the flattened image are snapshotted now and written by the queued operation,
    /// so the save does not depend on this window still being open (or the app still running:
    /// `prepareForQuit` waits for the queue).
    func saveUnsaved() {
        guard record == nil, let canvas, let id = unsavedID else { return }
        canvas.commitText()
        let original = canvas.original, document = canvas.document, renderer = canvas.renderer
        let revision = canvas.model.revision
        let scale = CGFloat(document.scale), store = self.store
        saveQueue.async {
            guard let originalPNG = Self.png(original, scale: scale),
                  let flat = renderer.flatten(document.shapes, original: original, crop: document.crop),
                  let png = Self.png(flat, scale: scale),
                  let annotations = try? document.encoded(),
                  let saved = try? store.save(png: png, original: originalPNG, annotations: annotations, date: Date()) else {
                Log.editor.error("save of the unsaved capture failed")
                return
            }
            DispatchQueue.main.async { MainActor.assumeIsolated {
                let editor = EditorWindowController.shared
                editor.history?.reload()
                LastScreen.attach(record: saved.name, to: id)
                guard editor.canvas != nil, editor.unsavedID == id else {
                    // Closed or replaced meanwhile: the capture is on disk, so it is no longer unsaved.
                    if editor.unsaved?.id == id { editor.unsaved = nil }
                    return
                }
                editor.record = saved
                editor.unsavedID = nil
                editor.unsaved = nil
                editor.savedRevision = revision
                editor.savedOriginal = original
                editor.updateExpandable()
                // Edits made while the write ran are saved on top of it.
                editor.flushSave()
                editor.history?.select(saved)
            } }
        }
    }

    /// Recognises the text in the screenshot (in the crop, once applied) and copies it.
    @objc func copyText(_ sender: Any?) {
        guard let canvas else { return }
        copyRecognizedText(of: canvas.original, region: canvas.model.crop)
    }

    /// Screenshots from the history: one goes on the clipboard as an image, several as files.
    private func copy(_ records: [CaptureRecord]) {
        if records.count == 1 {
            guard let png = try? Data(contentsOf: records[0].pngURL) else { return toast("This screenshot is no longer on disk") }
            Clipboard.write(png: png, automatic: false)
            toast("Copied")
        } else {
            Clipboard.write(files: records.map(\.pngURL))
            toast("Copied \(records.count) screenshots")
        }
    }

    /// Joins the screenshots into a new one in the history and opens it (which also copies it).
    private func stitch(_ records: [CaptureRecord], _ direction: Stitch.Direction, gap: Int) {
        let store = self.store
        saveQueue.async {
            let parts = records.compactMap { try? Data(contentsOf: $0.pngURL) }
            let images = parts.compactMap(Self.image)
            guard images.count == records.count,
                  let joined = Stitch.join(images, direction: direction, gap: gap, background: Self.stitchBackground) else {
                DispatchQueue.main.async { MainActor.assumeIsolated { EditorWindowController.shared.toast("Could not join these screenshots") } }
                return
            }
            let png = PNGJob.encode(joined, scale: Self.scale(of: records[0].pngURL))
            let info = Stitch.Info(direction: direction, gap: gap,
                                   lengths: images.map { direction == .vertical ? $0.height : $0.width })
            let saved = Result {
                let record = try store.save(png: png, original: png, date: Date())
                // The parts as they looked, so the gap can change later even if they are edited or deleted.
                do {
                    for (i, part) in parts.enumerated() { try part.write(to: record.partURL(i), options: .atomic) }
                    try JSONEncoder().encode(info).write(to: record.stitchURL, options: .atomic)
                } catch {
                    Log.editor.error("stitch parts not kept for \(record.name, privacy: .public): \(error.localizedDescription, privacy: .public); its gap cannot change")
                }
                return record
            }
            DispatchQueue.main.async { MainActor.assumeIsolated {
                let editor = EditorWindowController.shared
                switch saved {
                case .success(let record):
                    Log.editor.notice("stitched \(records.count, privacy: .public) into \(record.name, privacy: .public) \(joined.width, privacy: .public)x\(joined.height, privacy: .public)")
                    editor.historyChanged()
                    editor.open(record)
                case .failure(let error):
                    Log.editor.error("stitch save failed: \(error.localizedDescription, privacy: .public)")
                    editor.toast("Could not save the joined image")
                }
            } }
        }
    }

    nonisolated private static let stitchBackground = CGColor(srgbRed: 1, green: 1, blue: 1, alpha: 1)

    /// Joins the open stitched screenshot again with `gap` from its kept parts; the annotations move
    /// with their part. The gap is remembered for the next stitch.
    private func regap(_ gap: Int) {
        guard let record, let canvas, let info = stitchInfo, info.gap != gap else { return }
        CaptureSettings.stitchGap = gap
        leaveCurrent()
        let renderer = canvas.renderer
        let document = Stitch.regap(canvas.document, info: info, to: gap, bounds: renderer.bounds)
        var updated = info
        updated.gap = gap
        saveQueue.async {
            let start = DispatchTime.now().uptimeNanoseconds
            let images = info.lengths.indices.compactMap { Self.loadImage(record.partURL($0)) }
            do {
                guard images.count == info.lengths.count,
                      let joined = Stitch.join(images, direction: info.direction, gap: gap, background: Self.stitchBackground),
                      let flat = renderer.flatten(document.shapes, original: joined, crop: document.crop),
                      let png = Self.png(flat, scale: CGFloat(document.scale)) else { throw CocoaError(.fileReadCorruptFile) }
                try PNGJob.encode(joined, scale: CGFloat(document.scale)).write(to: record.originalURL, options: .atomic)
                try document.encoded().write(to: record.annotationsURL, options: .atomic)
                try png.write(to: record.pngURL, options: .atomic)
                try JSONEncoder().encode(updated).write(to: record.stitchURL, options: .atomic)
                Log.editor.notice("restitched \(record.name, privacy: .public) gap \(info.gap, privacy: .public) -> \(gap, privacy: .public) in \(elapsedMs(since: start), privacy: .public) ms")
                DispatchQueue.main.async { MainActor.assumeIsolated {
                    let editor = EditorWindowController.shared
                    editor.history?.refreshThumbnail(record)
                    if editor.record?.name == record.name { editor.open(record, keepFocus: true) }
                } }
            } catch {
                Log.editor.error("restitch failed \(record.name, privacy: .public): \(error.localizedDescription, privacy: .public)")
                DispatchQueue.main.async { MainActor.assumeIsolated {
                    let editor = EditorWindowController.shared
                    editor.toast("Could not change the gap")
                    editor.toolbar?.show(stitchGap: editor.stitchInfo?.gap)
                } }
            }
        }
    }

    /// Recognises the text on this Mac and puts it on the clipboard.
    private func copyRecognizedText(of original: CGImage, region: CGRect?) {
        let start = DispatchTime.now().uptimeNanoseconds
        DispatchQueue.global(qos: .userInitiated).async {
            let result = Result { try TextRecognizer.recognize(original, region: region) }
            DispatchQueue.main.async {
                MainActor.assumeIsolated {
                    let editor = EditorWindowController.shared
                    switch result {
                    case .success(let text) where !text.isEmpty:
                        NSPasteboard.general.clearContents()
                        NSPasteboard.general.setString(text, forType: .string)
                        let lines = text.components(separatedBy: "\n").count
                        Log.editor.notice("copy text: \(lines, privacy: .public) lines in \(elapsedMs(since: start), privacy: .public) ms")
                        editor.toast(lines == 1 ? "Copied 1 line of text" : "Copied \(lines) lines of text")
                    case .success:
                        Log.editor.notice("copy text: none found")
                        editor.toast("No text found")
                    case .failure(let error):
                        Log.editor.error("copy text failed: \(error.localizedDescription, privacy: .public)")
                        editor.toast("Could not read the text")
                    }
                }
            }
        }
    }

    /// A short message over the image that fades away.
    func toast(_ message: String) {
        guard let host = scrollView?.superview else { return }
        let label = NSTextField(labelWithString: message)
        label.font = .systemFont(ofSize: 13, weight: .medium)
        label.textColor = .white
        let box = NSView()
        box.wantsLayer = true
        box.layer?.backgroundColor = NSColor.black.withAlphaComponent(0.75).cgColor
        box.layer?.cornerRadius = 10
        box.translatesAutoresizingMaskIntoConstraints = false
        label.translatesAutoresizingMaskIntoConstraints = false
        box.addSubview(label)
        host.addSubview(box)
        NSLayoutConstraint.activate([
            label.leadingAnchor.constraint(equalTo: box.leadingAnchor, constant: 14),
            label.trailingAnchor.constraint(equalTo: box.trailingAnchor, constant: -14),
            label.topAnchor.constraint(equalTo: box.topAnchor, constant: 8),
            label.bottomAnchor.constraint(equalTo: box.bottomAnchor, constant: -8),
            box.centerXAnchor.constraint(equalTo: scrollView!.centerXAnchor),
            box.bottomAnchor.constraint(equalTo: scrollView!.bottomAnchor, constant: -24),
        ])
        NSAnimationContext.runAnimationGroup({ ctx in
            ctx.duration = 0.3
            ctx.allowsImplicitAnimation = true
            box.animator().alphaValue = 1
        })
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.8) {
            NSAnimationContext.runAnimationGroup({ ctx in
                ctx.duration = 0.4
                box.animator().alphaValue = 0
            }, completionHandler: { box.removeFromSuperview() })
        }
    }

    /// Floats the image with its annotations above all windows, centred on the editor.
    @objc func pinOnTop(_ sender: Any?) {
        guard let canvas, let window else { return }
        canvas.commitText()
        let shapes = canvas.model.shapes, crop = canvas.model.crop, original = canvas.original, renderer = canvas.renderer
        let center = CGPoint(x: window.frame.midX, y: window.frame.midY)
        DispatchQueue.global(qos: .userInitiated).async {
            guard let flat = renderer.flatten(shapes, original: original, crop: crop) else { return }
            DispatchQueue.main.async { MainActor.assumeIsolated { PinWindow.show(flat, scale: renderer.scale, center: center) } }
        }
    }

    private func copyFlattened() {
        guard let canvas else { return }
        Log.clipboard.notice("copy from editor shapes=\(canvas.model.shapes.count, privacy: .public) crop=\(canvas.model.crop != nil, privacy: .public)")
        canvas.commitText()
        let shapes = canvas.model.shapes, crop = canvas.model.crop, original = canvas.original, renderer = canvas.renderer
        DispatchQueue.global(qos: .userInitiated).async {
            guard let flat = renderer.flatten(shapes, original: original, crop: crop),
                  let png = Self.png(flat, scale: renderer.scale) else { return }
            DispatchQueue.main.async { MainActor.assumeIsolated { Clipboard.write(png: png, automatic: false) } }
        }
    }

    private func trash(_ deleted: [CaptureRecord]) {
        let names = Set(deleted.map(\.name))
        // Deleted while its decode is still running: cancel that open, or it would land after the
        // delete and the next edit would restore the trashed capture.
        if let pendingName, names.contains(pendingName) { openGeneration += 1; self.pendingName = nil }
        // The open capture hands over to the adjacent visible row, unless another open is under way.
        var next: CaptureRecord?
        if let open = record, names.contains(open.name) {
            if pendingName == nil { next = history?.replacement(for: open, removing: names) }
            saveWork?.cancel()
            record = nil
        }
        deleted.forEach { CaptureOutput.shared.forget($0) }
        let reopen = next
        saveQueue.async {
            let fm = FileManager.default
            for record in deleted {
                try? fm.trashItem(at: record.pngURL, resultingItemURL: nil)
                try? fm.trashItem(at: record.originalURL.deletingLastPathComponent(), resultingItemURL: nil)
            }
            DispatchQueue.main.async { MainActor.assumeIsolated {
                let editor = EditorWindowController.shared
                editor.history?.reload()
                // The navigator keeps the keyboard, so Delete can go on down the list.
                if let reopen { editor.open(reopen, keepFocus: true) }
            } }
        }
    }

    func windowWillClose(_ notification: Notification) {
        Log.editor.notice("close, \(MemoryUsage.summary, privacy: .public)")
        leaveCurrent()
        observers.forEach(NotificationCenter.default.removeObserver)
        observers = []
        // The canvas and its container own each other; cut it so the decoded image is freed.
        canvas?.container.subviews.forEach { $0.removeFromSuperview() }
        scrollView?.documentView = nil
        // Release the window, canvas and decoded image (tens of MB for a 5K screenshot).
        window?.contentView = nil
        window?.delegate = nil
        window = nil
        canvas = nil
        scrollView = nil
        toolbar = nil
        zoomPill = nil
        history = nil
        record = nil
        NSApp.setActivationPolicy(.accessory)
    }

    // MARK: Files

    nonisolated static func png(_ image: CGImage, scale: CGFloat) -> Data? {
        let rep = NSBitmapImageRep(cgImage: image)
        rep.size = CGSize(width: CGFloat(image.width) / scale, height: CGFloat(image.height) / scale)
        return rep.representation(using: .png, properties: [:])
    }

    nonisolated private static func image(_ data: Data) -> CGImage? {
        guard let src = CGImageSourceCreateWithData(data as CFData, nil) else { return nil }
        return CGImageSourceCreateImageAtIndex(src, 0, nil)
    }

    nonisolated private static func loadImage(_ url: URL) -> CGImage? {
        guard let src = CGImageSourceCreateWithURL(url as CFURL, nil) else { return nil }
        return CGImageSourceCreateImageAtIndex(src, 0, [kCGImageSourceShouldCacheImmediately: true] as CFDictionary)
    }

    /// Pixels per point from the PNG's resolution (144 dpi = 2x); 2 if the file does not say.
    nonisolated private static func scale(of url: URL) -> Double {
        guard let src = CGImageSourceCreateWithURL(url as CFURL, nil),
              let props = CGImageSourceCopyPropertiesAtIndex(src, 0, nil) as? [CFString: Any],
              let dpi = props[kCGImagePropertyDPIWidth] as? Double, dpi > 0 else { return 2 }
        return max(1, (dpi / 72).rounded())
    }
}

/// Pinch zooms (built in); Cmd+scroll zooms around the pointer, plain scroll scrolls.
private final class ZoomingScrollView: NSScrollView {
    var onZoom: (() -> Void)?

    /// Set when another image opens: the rest of a running fling is dropped until the next gesture.
    private var dropMomentum = false

    func stopMotion() {
        dropMomentum = true
        zoomTarget = nil
    }

    override func scrollWheel(with event: NSEvent) {
        if event.phase == .began || (event.phase.isEmpty && event.momentumPhase.isEmpty) { dropMomentum = false }
        if dropMomentum, !event.momentumPhase.isEmpty { return }
        guard event.modifierFlags.contains(.command), event.scrollingDeltaY != 0 else {
            super.scrollWheel(with: event)
            return
        }
        let point = contentView.convert(event.locationInWindow, from: nil)
        if event.hasPreciseScrollingDeltas {
            // A trackpad sends many small deltas: follow the fingers directly.
            let m = min(max(magnification * pow(1.01, event.scrollingDeltaY), minMagnification), maxMagnification)
            setMagnification(m, centeredAt: point)
            onZoom?()
            return
        }
        // A mouse wheel sends coarse notches: glide to the new zoom instead of jumping; notches in
        // quick succession add up to one movement.
        let base = zoomTarget ?? magnification
        let target = min(max(base * pow(1.01, event.scrollingDeltaY * 8), minMagnification), maxMagnification)
        zoomTarget = target
        NSAnimationContext.runAnimationGroup({ ctx in
            ctx.duration = 0.15
            ctx.timingFunction = CAMediaTimingFunction(name: .easeOut)
            animator().setMagnification(target, centeredAt: point)
        }, completionHandler: { [weak self] in
            MainActor.assumeIsolated {
                guard let self, self.zoomTarget == target else { return }
                self.zoomTarget = nil
                self.onZoom?()
            }
        })
    }

    private var zoomTarget: CGFloat?

    override func magnify(with event: NSEvent) {
        super.magnify(with: event)
        onZoom?()
    }
}

/// A free view onto the canvas, as in Figma: the image can be moved and zoomed anywhere within the
/// wide work area around it; nothing pulls it back to the centre mid-zoom. Opening and Fit centre it.
private final class FreeClipView: NSClipView {
    override func constrainBoundsRect(_ proposed: NSRect) -> NSRect {
        ViewLimits.constrain(proposed, document: documentRect)
    }
}

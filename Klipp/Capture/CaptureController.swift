import AppKit
import KlippCore

/// One capture session: overlays on every screen, frozen frames, selection, result to the clipboard.
@MainActor
final class CaptureController {
    private let grabber = ScreenGrabber()
    private var overlays: [CGDirectDisplayID: CaptureOverlayWindow] = [:]
    private var pendingFinish: (CGDirectDisplayID, CGRect)?
    /// Per display, the windows on screen at the start in overlay coordinates, with where they come from.
    private var windowSources: [CGDirectDisplayID: [(CGRect, CaptureSource)]] = [:]
    /// Incremented per capture so frames from a cancelled capture never reach a newer one.
    private var session = 0
    private var askingPermission = false
    /// A capture without the overlay (full screen, recapture) is being grabbed: further presses wait.
    private var grabbingDisplay = false
    /// The app that was active when the capture started; it gets the focus back afterwards.
    private var previousApp: NSRunningApplication?
    private var cursorHidden = false
    private var startedAt: UInt64 = 0
    private var lastStartAt: UInt64?
    private var trace: CaptureTrace?

    /// The app's one controller, for "Recapture Same Area" from the history.
    private(set) static weak var shared: CaptureController?

    init() {
        Self.shared = self
        BackgroundCursor.enable()
        // Enumerating screen content before permission is granted would trigger the system prompt
        // before Klipp has explained why it needs it.
        if CGPreflightScreenCaptureAccess() { grabber.refresh() }
        // A display added, removed or rescaled mid-capture would make the overlays and frames
        // disagree; cancel instead of producing a wrong crop.
        grabber.onScreensChanged = { [weak self] in self?.close() }
        // Switching apps (Cmd+Tab) takes the keyboard away from the overlay, so Esc would no longer
        // reach it: end the capture instead of leaving the screen dimmed.
        NSWorkspace.shared.notificationCenter.addObserver(forName: NSWorkspace.didActivateApplicationNotification,
                                                          object: nil, queue: .main) { [weak self] note in
            // Klipp itself becomes active for the capture; only another app ends it.
            let pid = (note.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication)?.processIdentifier
            MainActor.assumeIsolated {
                guard pid != ProcessInfo.processInfo.processIdentifier else { return }
                // The user chose that app: it keeps the focus, no restore over it.
                if self?.isCapturing == true { self?.close(restoreFocus: false) }
            }
        }
    }

    var isCapturing: Bool { !overlays.isEmpty }

    func start() {
        guard !isCapturing, !grabbingDisplay, !askingPermission else {
            Log.capture.notice("start ignored grabbing=\(self.grabbingDisplay, privacy: .public) capturing=\(self.isCapturing, privacy: .public) askingPermission=\(self.askingPermission, privacy: .public)")
            return
        }
        let t0 = DispatchTime.now().uptimeNanoseconds
        askingPermission = true
        let granted = CapturePermission.ensureGranted()
        askingPermission = false
        guard granted else { Log.capture.error("start: screen recording not granted"); return }
        startedAt = t0
        // Seconds since the previous capture started: a first capture after a pause is compared
        // with the quick ones right after it.
        let idle = lastStartAt.map { String((t0 - $0) / 1_000_000_000) } ?? "first"
        lastStartAt = t0
        let tPermission = elapsedMs(since: t0)
        PreviewPanel.shared.captureActive = true
        Log.capture.notice("start screens=\(NSScreen.screens.count, privacy: .public) front=\(NSWorkspace.shared.frontmostApplication?.localizedName ?? "?", privacy: .public) dim=\(CaptureSettings.dimMode.rawValue, privacy: .public) idle=\(idle, privacy: .public)s, \(MemoryUsage.summary, privacy: .public)")

        // Overlays go up first, over the live screen, so the dim appears at once; the frozen
        // frames replace the live view a moment later, before anything on screen can change.
        let onScreen = Self.onScreenWindows()
        let tWindowList = elapsedMs(since: t0)
        let primaryHeight = NSScreen.screens.first?.frame.height ?? 0
        windowSources = [:]
        let trace = CaptureTrace(startedAt: t0)
        self.trace = trace
        trace.startWatchdog()
        for screen in NSScreen.screens {
            guard let id = screen.displayID else { continue }
            let local = onScreen
                .map { (CaptureGeometry.localRect(fromGlobalTopLeft: $0.frame, screenFrame: screen.frame,
                                                  primaryScreenHeight: primaryHeight), $0.source) }
                .filter { $0.0.intersects(CGRect(origin: .zero, size: screen.frame.size)) }
            windowSources[id] = local
            let window = CaptureOverlayWindow(screen: screen, windows: local.map(\.0)) { [weak self] rect in
                self?.finish(display: id, selection: rect)
            }
            window.overlay.trace = trace
            overlays[id] = window
            window.orderFrontRegardless()
        }
        let tOverlays = elapsedMs(since: t0)
        let mouse = NSEvent.mouseLocation
        let active = NSScreen.screens.first { NSMouseInRect(mouse, $0.frame, false) }?.displayID
            ?? NSScreen.main?.displayID
        let keyWindow = active.flatMap({ overlays[$0] }) ?? overlays.values.first
        if let window = keyWindow {
            window.makeKey()
            window.makeFirstResponder(window.overlay)
            window.overlay.refreshAtMouse()
        }
        let tKey = elapsedMs(since: t0)
        // Other processes reset the system cursor to the arrow at any moment (measured: every
        // 20-30 ms while the mouse moves), so a crosshair cursor cannot be kept reliably. The
        // cursor is hidden for the capture and the overlay draws the pointer itself. Hiding
        // applies to the active app, so Klipp takes the focus for the capture; the overlay hides
        // the change.
        let front = NSWorkspace.shared.frontmostApplication
        if front?.processIdentifier != ProcessInfo.processInfo.processIdentifier {
            previousApp = front
            AppActivation.bringToFront()
        }
        NSCursor.hide()
        cursorHidden = true
        let tActivate = elapsedMs(since: t0)

        session += 1
        let current = session
        let grab = { [weak self] in
            guard let self, self.session == current else { return }
            self.grabber.grabAll(Set(self.overlays.keys)) { [weak self] id, result in
                guard let self, self.session == current, let window = self.overlays[id] else { return }
                let image: CGImage
                switch result {
                case .success(let frame): image = frame
                case .failure(let error):
                    Log.capture.error("grab failed display=\(id, privacy: .public): \(error.localizedDescription, privacy: .public)")
                    self.close()
                    Self.report(error)
                    return
                }
                let arrived = DispatchTime.now().uptimeNanoseconds
                let show = { window.overlay.setFrozen(image) }
                let steps = self.trace.map { $0.measure("frame\(id)", show) } ?? show()
                Log.capture.notice("frame display=\(id, privacy: .public) \(image.width, privacy: .public)x\(image.height, privacy: .public) after \(elapsedMs(since: self.startedAt), privacy: .public) ms, shown with loupe in \(elapsedMs(since: arrived), privacy: .public) ms (\(steps, privacy: .public))")
                if let (pid, rect) = self.pendingFinish, pid == id {
                    self.pendingFinish = nil
                    self.finish(display: id, selection: rect)
                }
            }
        }
        // Klipp's windows are excluded from the frame through the cached list of apps with windows
        // on screen. A list fetched while Klipp showed nothing lacks Klipp; then grab once the
        // overlay is on screen, so the fresh list contains it and the overlay stays out of the frame.
        // Cumulative ms since the press reached start(): permission check, window list, overlays
        // ordered front, key window with its first draw, app activation.
        Log.capture.notice("start steps permission=\(tPermission, privacy: .public) windowList=\(tWindowList, privacy: .public) overlays=\(tOverlays, privacy: .public) key=\(tKey, privacy: .public) activate=\(tActivate, privacy: .public) ms, grab \(self.grabber.listsKlipp ? "now" : "after overlay is visible", privacy: .public)")
        let grabNow = grabber.listsKlipp || keyWindow == nil
        if grabNow { grab() }
        keyWindow?.onVisible = { [weak self] in
            guard let self, self.session == current else { return }
            Log.capture.notice("overlay visible after \(elapsedMs(since: self.startedAt), privacy: .public) ms")
            if !grabNow { grab() }
        }
    }

    private func finish(display id: CGDirectDisplayID, selection: CGRect?) {
        guard let selection else { Log.capture.notice("cancelled"); close(); return }
        guard let window = overlays[id] else { return }
        guard let image = window.overlay.image else {
            // Mouse released before this screen's frame arrived: finish when it does.
            Log.capture.info("released before the frame arrived; finishing when it does")
            pendingFinish = (id, selection)
            return
        }
        let pixels = CaptureGeometry.pixelRect(forSelection: selection, screenSize: window.overlay.bounds.size,
                                               imageSize: CGSize(width: image.width, height: image.height))
        let scale = CGFloat(image.width) / window.overlay.bounds.width
        let area = Self.globalRect(selection, on: window.frame)
        let tClose = DispatchTime.now().uptimeNanoseconds
        close(captured: true)
        let closeMs = elapsedMs(since: tClose)
        let tCrop = DispatchTime.now().uptimeNanoseconds
        guard !pixels.isEmpty, let cropped = image.cropping(to: pixels) else {
            Log.capture.error("empty crop selection=\(String(describing: selection), privacy: .public) pixels=\(String(describing: pixels), privacy: .public)")
            return
        }
        // The frontmost window under the middle of the selection (the list runs front to back).
        let middle = CGPoint(x: selection.midX, y: selection.midY)
        var source = windowSources[id]?.first { $0.0.contains(middle) }?.1 ?? CaptureSource(app: "")
        source.area = area
        let cropMs = elapsedMs(since: tCrop)
        Log.capture.notice("captured \(cropped.width, privacy: .public)x\(cropped.height, privacy: .public) px scale=\(scale, privacy: .public) in \(elapsedMs(since: self.startedAt), privacy: .public) ms from \(source.app, privacy: .public); close=\(closeMs, privacy: .public) crop=\(cropMs, privacy: .public) ms")
        CaptureOutput.shared.deliver(cropped, scale: scale, source: source, screen: (image, pixels))
    }

    /// `captured`: a selection was taken (not cancelled), so the editor may open for it.
    /// `restoreFocus`: false when the close comes from another app being activated.
    private func close(captured: Bool = false, restoreFocus: Bool = true) {
        trace?.end(captured ? "captured" : "cancelled")
        trace = nil
        session += 1
        PreviewPanel.shared.captureActive = false
        // close(), not orderOut(): AppKit keeps ordered-out windows in its window list, and each
        // overlay holds a full display frame (about 60 MB on a 5K screen).
        overlays.values.forEach { $0.overlay.releaseFrame(); $0.close() }
        overlays.removeAll()
        pendingFinish = nil
        if cursorHidden {
            NSCursor.unhide()
            cursorHidden = false
        }
        // Hand the focus back, unless this capture opens the editor (the setting). An editor window
        // that was merely open in the background must not stay in front: Klipp took the focus only
        // for the capture.
        if let app = previousApp {
            previousApp = nil
            let opensEditor = captured && CaptureSettings.openEditorAfterCapture
            if restoreFocus && !opensEditor {
                Log.capture.info("focus back to \(app.localizedName ?? "?", privacy: .public)")
                // All its windows, not only the key one: Klipp's activation raised every Klipp window
                // (an editor open in the background), which must not stay above this app's windows.
                app.activate(options: [.activateAllWindows])
            }
        }
    }

    private static func report(_ error: Error) {
        let alert = NSAlert()
        alert.messageText = "Klipp could not capture the screen"
        alert.informativeText = error.localizedDescription
        AppActivation.bringToFront()
        alert.runModal()
    }

    /// Normal app windows on screen, front to back, in CoreGraphics global coordinates.
    /// A selection in overlay coordinates (top-left of `screenFrame`) in global top-left points.
    private static func globalRect(_ local: CGRect, on screenFrame: CGRect) -> CGRect {
        let primaryHeight = NSScreen.screens.first?.frame.height ?? 0
        return local.offsetBy(dx: screenFrame.minX, dy: primaryHeight - screenFrame.maxY)
    }

    /// The whole display under the pointer, without the overlay: to the clipboard, history and preview
    /// like any capture. Klipp's own windows (preview, editor) are left out by the grabber; pins show.
    func captureFullScreen() {
        guard !isCapturing, !grabbingDisplay, !askingPermission else {
            Log.capture.notice("full screen ignored grabbing=\(self.grabbingDisplay, privacy: .public) capturing=\(self.isCapturing, privacy: .public)")
            return
        }
        askingPermission = true
        let granted = CapturePermission.ensureGranted()
        askingPermission = false
        guard granted else { Log.capture.error("full screen: screen recording not granted"); return }
        let mouse = NSEvent.mouseLocation
        guard let screen = NSScreen.screens.first(where: { NSMouseInRect(mouse, $0.frame, false) }) ?? NSScreen.main,
              let id = screen.displayID else { return }
        let width = screen.frame.width
        let front = NSWorkspace.shared.frontmostApplication
        let source = CaptureSource(app: front?.localizedName ?? "", bundleID: front?.bundleIdentifier)
        grabbingDisplay = true
        Log.capture.notice("full screen display=\(id, privacy: .public)")
        grabber.grabAll([id]) { [weak self] _, result in
            self?.grabbingDisplay = false
            switch result {
            case .success(let image): CaptureOutput.shared.deliver(image, scale: CGFloat(image.width) / width, source: source)
            case .failure(let error): Self.report(error)
            }
        }
    }

    /// Takes the same area again, without the overlay: for before/after shots framed identically.
    func recapture(_ area: CGRect) {
        guard !isCapturing, !grabbingDisplay, CGPreflightScreenCaptureAccess() else { return }
        let primaryHeight = NSScreen.screens.first?.frame.height ?? 0
        let middle = CGPoint(x: area.midX, y: area.midY)
        guard let screen = NSScreen.screens.first(where: {
            $0.frame.offsetBy(dx: 0, dy: primaryHeight - $0.frame.maxY - $0.frame.minY).contains(middle)
        }), let id = screen.displayID else {
            Log.capture.error("recapture: no screen shows \(String(describing: area), privacy: .public)")
            return
        }
        let local = CaptureGeometry.localRect(fromGlobalTopLeft: area, screenFrame: screen.frame, primaryScreenHeight: primaryHeight)
        var source = Self.onScreenWindows().first { $0.frame.contains(middle) }?.source ?? CaptureSource(app: "")
        source.area = area
        Log.capture.notice("recapture \(String(describing: area), privacy: .public) display=\(id, privacy: .public)")
        grabbingDisplay = true
        grabber.grabAll([id]) { [weak self] _, result in
            self?.grabbingDisplay = false
            guard case .success(let image) = result else { return }
            let pixels = CaptureGeometry.pixelRect(forSelection: local, screenSize: screen.frame.size,
                                                   imageSize: CGSize(width: image.width, height: image.height))
            guard !pixels.isEmpty, let cropped = image.cropping(to: pixels) else { return }
            CaptureOutput.shared.deliver(cropped, scale: CGFloat(image.width) / screen.frame.width, source: source,
                                         screen: (image, pixels))
        }
    }

    /// Normal windows of other apps, front to back, with the app and title each belongs to (titles
    /// are readable with the Screen Recording permission Klipp already has).
    private static func onScreenWindows() -> [(frame: CGRect, source: CaptureSource)] {
        let me = ProcessInfo.processInfo.processIdentifier
        let info = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID)
            as? [[String: Any]] ?? []
        var apps: [pid_t: NSRunningApplication?] = [:]  // one lookup per app, not per window
        return info.compactMap { w in
            guard (w[kCGWindowLayer as String] as? Int) == 0,
                  let pid = w[kCGWindowOwnerPID as String] as? pid_t, pid != me,
                  let bounds = w[kCGWindowBounds as String] as? NSDictionary,
                  let rect = CGRect(dictionaryRepresentation: bounds),
                  rect.width > 40, rect.height > 40 else { return nil }
            let owner = w[kCGWindowOwnerName as String] as? String ?? "?"
            if apps[pid] == nil { apps[pid] = NSRunningApplication(processIdentifier: pid) }
            let app = apps[pid] ?? nil
            let source = CaptureSource(app: app?.localizedName ?? owner, bundleID: app?.bundleIdentifier,
                                       window: w[kCGWindowName as String] as? String)
            return (rect, source)
        }
    }
}

enum CapturePermission {
    /// Screen Recording: asks once with an explanation; afterwards explains how to grant it.
    @MainActor static func ensureGranted() -> Bool {
        if CGPreflightScreenCaptureAccess() { return true }
        let asked = UserDefaults.standard.bool(forKey: "screenRecordingAsked")
        let alert = NSAlert()
        alert.messageText = "Klipp needs Screen Recording permission"
        if asked {
            alert.informativeText = "Turn on Klipp in System Settings > Privacy & Security > Screen & System Audio Recording, then press the hotkey again."
            alert.addButton(withTitle: "Open System Settings")
            alert.addButton(withTitle: "Cancel")
        } else {
            alert.informativeText = "Klipp reads the screen only when you press the hotkey, to freeze it and let you select an area. Nothing leaves your Mac."
            alert.addButton(withTitle: "Continue")
            alert.addButton(withTitle: "Cancel")
        }
        AppActivation.bringToFront()
        let response = alert.runModal()
        guard response == .alertFirstButtonReturn else { return false }
        if asked {
            if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_ScreenCapture") {
                NSWorkspace.shared.open(url)
            }
        } else {
            UserDefaults.standard.set(true, forKey: "screenRecordingAsked")
            _ = CGRequestScreenCaptureAccess()
        }
        return false
    }
}

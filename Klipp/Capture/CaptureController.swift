import AppKit
import KlippCore

/// One capture session: overlays on every screen, frozen frames, selection, result to the clipboard.
@MainActor
final class CaptureController {
    private let grabber = ScreenGrabber()
    private var overlays: [CGDirectDisplayID: CaptureOverlayWindow] = [:]
    private var pendingFinish: (CGDirectDisplayID, CGRect)?
    private var previousApp: NSRunningApplication?

    init() { grabber.refresh() }

    var isCapturing: Bool { !overlays.isEmpty }

    func start() {
        guard !isCapturing else { return }
        guard CapturePermission.ensureGranted() else { return }

        // Overlays go up first, over the live screen, so the dim appears at once; the frozen
        // frames replace the live view a moment later, before anything on screen can change.
        let windowFrames = Self.onScreenWindowFrames()
        let primaryHeight = NSScreen.screens.first?.frame.height ?? 0
        for screen in NSScreen.screens {
            guard let id = screen.displayID else { continue }
            let local = windowFrames
                .map { CaptureGeometry.localRect(fromGlobalTopLeft: $0, screenFrame: screen.frame,
                                                 primaryScreenHeight: primaryHeight) }
                .filter { $0.intersects(CGRect(origin: .zero, size: screen.frame.size)) }
            let window = CaptureOverlayWindow(screen: screen, windows: local) { [weak self] rect in
                self?.finish(display: id, selection: rect)
            }
            overlays[id] = window
            window.orderFrontRegardless()
        }
        let mouse = NSEvent.mouseLocation
        let active = NSScreen.screens.first { $0.frame.contains(mouse) }?.displayID
        if let active, let window = overlays[active] {
            window.makeKey()
            window.makeFirstResponder(window.overlay)
        }
        // macOS only lets the active app change the cursor, so Klipp takes focus for the
        // duration of the capture and hands it back to the previous app when done.
        previousApp = NSWorkspace.shared.frontmostApplication
        NSApp.activate()
        NSCursor.crosshair.set()

        grabber.grabAll { [weak self] id, image in
            guard let self, let window = self.overlays[id] else { return }
            window.overlay.setFrozen(image)
            if let (pid, rect) = self.pendingFinish, pid == id {
                self.pendingFinish = nil
                self.finish(display: id, selection: rect)
            }
        }
    }

    private func finish(display id: CGDirectDisplayID, selection: CGRect?) {
        guard let selection else { close(); return }
        guard let window = overlays[id] else { return }
        guard let image = window.overlay.image else {
            // Mouse released before this screen's frame arrived: finish when it does.
            pendingFinish = (id, selection)
            return
        }
        let pixels = CaptureGeometry.pixelRect(forSelection: selection, screenSize: window.overlay.bounds.size,
                                               imageSize: CGSize(width: image.width, height: image.height))
        let scale = CGFloat(image.width) / window.overlay.bounds.width
        close()
        guard !pixels.isEmpty, let cropped = image.cropping(to: pixels) else { return }
        Clipboard.copy(cropped, scale: scale)
    }

    private func close() {
        overlays.values.forEach { $0.orderOut(nil) }
        overlays.removeAll()
        pendingFinish = nil
        if let app = previousApp, app != NSRunningApplication.current { app.activate() }
        previousApp = nil
    }

    /// Normal app windows on screen, front to back, in CoreGraphics global coordinates.
    private static func onScreenWindowFrames() -> [CGRect] {
        let me = ProcessInfo.processInfo.processIdentifier
        let info = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID)
            as? [[String: Any]] ?? []
        return info.compactMap { w in
            guard (w[kCGWindowLayer as String] as? Int) == 0,
                  (w[kCGWindowOwnerPID as String] as? pid_t) != me,
                  let bounds = w[kCGWindowBounds as String] as? NSDictionary,
                  let rect = CGRect(dictionaryRepresentation: bounds),
                  rect.width > 40, rect.height > 40 else { return nil }
            return rect
        }
    }
}

enum Clipboard {
    /// Puts the image on the clipboard as PNG and TIFF; the point size keeps Retina images at their
    /// on-screen size when pasted into apps that honour it.
    static func copy(_ image: CGImage, scale: CGFloat) {
        let rep = NSBitmapImageRep(cgImage: image)
        rep.size = CGSize(width: CGFloat(image.width) / scale, height: CGFloat(image.height) / scale)
        guard let png = rep.representation(using: .png, properties: [:]) else { return }
        let item = NSPasteboardItem()
        item.setData(png, forType: .png)
        if let tiff = rep.tiffRepresentation { item.setData(tiff, forType: .tiff) }
        NSPasteboard.general.clearContents()
        NSPasteboard.general.writeObjects([item])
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
        NSApp.activate()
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

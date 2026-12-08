import AppKit
import KlippCore
@preconcurrency import ScreenCaptureKit

/// Grabs full-resolution frames of every display, excluding Klipp's own windows so the overlay that
/// is already on screen never ends up in the picture; pins are the exception and show. Shareable
/// content is cached because fetching it costs ~30 ms; it is refreshed when the display setup changes.
@MainActor
final class ScreenGrabber {
    private var content: SCShareableContent?
    private var refreshTask: Task<Void, Never>?
    var onScreensChanged: (() -> Void)?

    init() {
        NotificationCenter.default.addObserver(forName: NSApplication.didChangeScreenParametersNotification,
                                               object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated {
                self?.refresh()
                self?.onScreensChanged?()
            }
        }
    }

    /// Whether the cached content lists Klipp, so its windows can be excluded without a new fetch.
    var listsKlipp: Bool {
        let pid = ProcessInfo.processInfo.processIdentifier
        return content?.applications.contains { $0.processID == pid } == true
    }

    func refresh() {
        content = nil
        refreshTask = Task { content = try? await Self.fetch() }
    }

    private static func fetch() async throws -> SCShareableContent {
        try await SCShareableContent.excludingDesktopWindows(false, onScreenWindowsOnly: true)
    }

    /// Starts one capture per display in `displays`, in parallel. Each result (image or error) is
    /// delivered as soon as it is ready. The cached content is refetched when it does not cover
    /// every requested display (a display was just connected).
    func grabAll(_ displays: Set<CGDirectDisplayID>,
                 _ deliver: @escaping @MainActor (CGDirectDisplayID, Result<CGImage, Error>) -> Void) {
        let asked = DispatchTime.now().uptimeNanoseconds
        Task {
            await refreshTask?.value
            if content.map({ !displays.isSubset(of: Set($0.displays.map(\.displayID))) }) ?? true {
                let fetchStart = DispatchTime.now().uptimeNanoseconds
                do {
                    content = try await Self.fetch()
                    Log.capture.notice("shareable content missing a display, fetched in \(elapsedMs(since: fetchStart), privacy: .public) ms")
                } catch {
                    Log.capture.error("shareable content fetch failed: \(error.localizedDescription, privacy: .public)")
                    displays.forEach { deliver($0, .failure(error)) }
                    return
                }
            }
            // Shareable content lists only apps that had a window on screen when it was fetched. The
            // caller grabs after the overlay is on screen when Klipp is not listed (`listsKlipp`), so
            // a fetch now contains Klipp and its windows are excluded.
            let pid = ProcessInfo.processInfo.processIdentifier
            if let cached = content, !cached.applications.contains(where: { $0.processID == pid }) {
                let fetchStart = DispatchTime.now().uptimeNanoseconds
                content = try? await Self.fetch()
                Log.capture.notice("cached content lacked Klipp, fetched with the overlay on screen in \(elapsedMs(since: fetchStart), privacy: .public) ms")
            }
            // Pins stay in the frame; a pin opened after the last fetch is not listed yet.
            let pins = PinWindow.onScreenIDs
            if let cached = content, !pins.isSubset(of: Set(cached.windows.map(\.windowID))) {
                let fetchStart = DispatchTime.now().uptimeNanoseconds
                content = try? await Self.fetch()
                Log.capture.notice("cached content lacked a pin, fetched in \(elapsedMs(since: fetchStart), privacy: .public) ms")
            }
            guard let content else {
                displays.forEach { deliver($0, .failure(CocoaError(.featureUnsupported))) }
                return
            }
            let keep = content.windows.filter { pins.contains($0.windowID) }
            let me = content.applications.filter { $0.processID == pid }
            if me.isEmpty { Log.capture.error("Klipp not in shareable content: the overlay may appear in the frame") }
            for display in content.displays where displays.contains(display.displayID) {
                let filter = SCContentFilter(display: display, excludingApplications: me, exceptingWindows: keep)
                let config = SCStreamConfiguration()
                let scale = CGFloat(filter.pointPixelScale)
                config.width = Int((filter.contentRect.width * scale).rounded())
                config.height = Int((filter.contentRect.height * scale).rounded())
                config.showsCursor = false
                config.captureResolution = .best
                let id = display.displayID
                // Off the main actor: whatever ScreenCaptureKit does when the frame comes back must not
                // hold up the overlay, which is already on screen and following the pointer.
                Task.detached(priority: .userInteractive) {
                    let result: Result<CGImage, Error>
                    // The wait inside ScreenCaptureKit, apart from Klipp's own work before and after it.
                    let call = DispatchTime.now().uptimeNanoseconds
                    do {
                        result = .success(try await SCScreenshotManager.captureImage(contentFilter: filter, configuration: config))
                        Log.capture.notice("screencapturekit display=\(id, privacy: .public) wait=\(elapsedMs(since: call), privacy: .public) ms, called \(elapsedMs(since: asked) - elapsedMs(since: call), privacy: .public) ms after the grab was asked")
                    } catch {
                        result = .failure(error)
                    }
                    await MainActor.run { deliver(id, result) }
                }
            }
        }
    }
}

extension NSScreen {
    var displayID: CGDirectDisplayID? {
        (deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber)?.uint32Value
    }
}

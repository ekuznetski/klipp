import AppKit
@preconcurrency import ScreenCaptureKit

/// Grabs full-resolution frames of every display, excluding Klipp's own windows so the overlay that
/// is already on screen never ends up in the picture. Shareable content is cached because fetching
/// it costs ~30 ms; it is refreshed when the display setup changes.
@MainActor
final class ScreenGrabber {
    private var content: SCShareableContent?
    private var refreshTask: Task<Void, Never>?

    init() {
        NotificationCenter.default.addObserver(forName: NSApplication.didChangeScreenParametersNotification,
                                               object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.refresh() }
        }
    }

    func refresh() {
        refreshTask = Task {
            content = try? await SCShareableContent.excludingDesktopWindows(false, onScreenWindowsOnly: true)
        }
    }

    /// Starts one capture per display, in parallel. Each result is delivered as soon as it is ready,
    /// keyed by display id.
    func grabAll(_ deliver: @escaping @MainActor (CGDirectDisplayID, CGImage) -> Void) {
        Task {
            if content == nil { await refreshTask?.value }
            if content == nil {
                content = try? await SCShareableContent.excludingDesktopWindows(false, onScreenWindowsOnly: true)
            }
            guard let content else { return }
            let me = content.applications.filter { $0.processID == ProcessInfo.processInfo.processIdentifier }
            for display in content.displays {
                let filter = SCContentFilter(display: display, excludingApplications: me, exceptingWindows: [])
                let config = SCStreamConfiguration()
                let scale = CGFloat(filter.pointPixelScale)
                config.width = Int((filter.contentRect.width * scale).rounded())
                config.height = Int((filter.contentRect.height * scale).rounded())
                config.showsCursor = false
                config.captureResolution = .best
                let id = display.displayID
                Task {
                    if let image = try? await SCScreenshotManager.captureImage(contentFilter: filter, configuration: config) {
                        deliver(id, image)
                    }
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

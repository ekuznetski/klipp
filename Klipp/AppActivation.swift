import AppKit

enum AppActivation {
    /// Brings Klipp to the front after an explicit user action (preview click, Open Klipp, Settings,
    /// a permission dialog). AppActivation.bringToFront() is only a request since macOS 14 and is refused while
    /// another app is active; the older activateIgnoringOtherApps: still activates (checked on
    /// macOS 27). It is called by selector because it is deprecated; this is the only call site.
    @MainActor static func bringToFront() {
        NSApp.perform(NSSelectorFromString("activateIgnoringOtherApps:"), with: NSNumber(value: true))
    }
}

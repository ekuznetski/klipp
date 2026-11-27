import AppKit

enum AppActivation {
    /// Brings Klipp to the front after an explicit user action (preview click, Open Klipp, Settings,
    /// a permission dialog). NSApp.activate() is only a request since macOS 14 and is refused while
    /// another app is active; the older activateIgnoringOtherApps: still activates (checked on
    /// macOS 27). Called through its implementation with a real BOOL argument because the Swift
    /// spelling is deprecated; this is the only call site.
    @MainActor static func bringToFront() {
        let selector = NSSelectorFromString("activateIgnoringOtherApps:")
        guard NSApp.responds(to: selector) else { NSApp.activate(); return }
        typealias Activate = @convention(c) (AnyObject, Selector, Bool) -> Void
        unsafeBitCast(NSApp.method(for: selector), to: Activate.self)(NSApp, selector, true)
    }
}

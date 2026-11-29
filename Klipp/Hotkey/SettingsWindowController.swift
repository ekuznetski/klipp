import AppKit
import SwiftUI

@MainActor
final class SettingsWindowController: NSObject, NSWindowDelegate {
    static let shared = SettingsWindowController()
    private var window: NSWindow?

    func show() {
        if window == nil {
            let w = NSWindow(contentRect: .zero, styleMask: [.titled, .closable], backing: .buffered, defer: false)
            w.title = "Klipp Settings"
            w.contentView = NSHostingView(rootView: SettingsView())
            w.isReleasedWhenClosed = false
            // No zoom-in on open: the window appears at its final size.
            w.animationBehavior = .none
            w.delegate = self
            w.center()
            window = w
        }
        // An LSUIElement app is never active on its own, so the window needs an explicit activation.
        AppActivation.bringToFront()
        window?.makeKeyAndOrderFront(nil)
    }

    func windowWillClose(_ notification: Notification) {
        HotkeyController.shared.cancelRecording()
    }

    // While recording, every key is intercepted system-wide: stop as soon as the window is not the
    // one the user is typing into, otherwise the keyboard would be dead in other apps.
    func windowDidResignKey(_ notification: Notification) {
        HotkeyController.shared.cancelRecording()
    }
}

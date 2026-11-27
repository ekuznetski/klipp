import AppKit

@main @MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    private var statusItem: NSStatusItem?
    private let capture = CaptureController()

    static func main() {
        let app = NSApplication.shared
        let delegate = AppDelegate()
        app.delegate = delegate
        // NSApplication.delegate is weak: keep the delegate alive for the whole run loop.
        withExtendedLifetime(delegate) { app.run() }
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        item.button?.image = NSImage(systemSymbolName: "scissors", accessibilityDescription: "Klipp")
        let menu = NSMenu()
        menu.addItem(withTitle: "Capture", action: #selector(startCapture), keyEquivalent: "")
        menu.addItem(withTitle: "Open Klipp", action: #selector(openKlipp), keyEquivalent: "")
        menu.addItem(withTitle: "Settings...", action: #selector(openSettings), keyEquivalent: ",")
        menu.addItem(.separator())
        menu.addItem(withTitle: "Quit Klipp", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
        item.menu = menu
        statusItem = item
        MainMenu.install()
        HotkeyController.shared.start(onCapture: { [weak self] in self?.capture.start() })
    }

    @objc private func startCapture() {
        // Let the menu close first, otherwise it would be in the frozen frame.
        DispatchQueue.main.async { self.capture.start() }
    }

    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        EditorWindowController.shared.prepareForQuit()
        return .terminateNow
    }

    @objc private func openKlipp() { EditorWindowController.shared.openLatest() }
    @objc func openSettings() { SettingsWindowController.shared.show() }
}

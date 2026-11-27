import AppKit

@main @MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    private var statusItem: NSStatusItem?
    private var penBench: PenBenchWindow?

    static func main() {
        let app = NSApplication.shared
        let delegate = AppDelegate()
        app.delegate = delegate
        app.run()
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        item.button?.image = NSImage(systemSymbolName: "scissors", accessibilityDescription: "Klipp")
        let menu = NSMenu()
        menu.addItem(withTitle: "Pen Bench", action: #selector(openPenBench), keyEquivalent: "")
        menu.addItem(.separator())
        menu.addItem(withTitle: "Quit Klipp", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
        item.menu = menu
        statusItem = item
    }

    @objc private func openPenBench() {
        let window = penBench ?? PenBenchWindow()
        penBench = window
        NSApp.activate()
        window.makeKeyAndOrderFront(nil)
    }
}

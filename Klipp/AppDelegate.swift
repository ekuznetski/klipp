import AppKit
import KlippCore

@main @MainActor
final class AppDelegate: NSObject, NSApplicationDelegate, NSMenuDelegate {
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
        LastScreen.removeLeftovers()
        let version = Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "?"
        Log.app.notice("launch version=\(version, privacy: .public) macOS=\(ProcessInfo.processInfo.operatingSystemVersionString, privacy: .public) screens=\(NSScreen.screens.map { "\(Int($0.frame.width))x\(Int($0.frame.height))@\($0.backingScaleFactor)" }.joined(separator: ","), privacy: .public), \(MemoryUsage.summary, privacy: .public)")
        let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        item.button?.image = NSImage(systemSymbolName: "scissors", accessibilityDescription: "Klipp")
        let menu = NSMenu()
        menu.addItem(withTitle: "Open Klipp", action: #selector(openKlipp), keyEquivalent: "").tag = 3
        menu.addItem(withTitle: "Capture Area", action: #selector(captureArea), keyEquivalent: "").tag = 1
        menu.addItem(withTitle: "Capture Full Screen", action: #selector(captureFullScreen), keyEquivalent: "").tag = 2
        menu.addItem(.separator())
        menu.addItem(withTitle: "Settings...", action: #selector(openSettings), keyEquivalent: ",")
        menu.addItem(.separator())
        menu.addItem(withTitle: "Quit Klipp", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
        menu.delegate = self
        item.menu = menu
        statusItem = item
        MainMenu.install()
        HistoryCleaner.start()
        // Memory over the whole run, so growth between captures and editor sessions shows up.
        let memoryTimer = Timer(timeInterval: 15 * 60, repeats: true) { _ in
            Log.app.notice("memory \(MemoryUsage.summary, privacy: .public)")
        }
        memoryTimer.tolerance = 60
        RunLoop.main.add(memoryTimer, forMode: .common)
        HotkeyController.shared.start { [weak self] action in
            switch action {
            case .capture: self?.capture.start()
            case .captureFullScreen: self?.capture.captureFullScreen()
            case .openEditor: EditorWindowController.shared.openLatest()
            }
        }
    }

    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        Log.app.notice("quit")
        EditorWindowController.shared.prepareForQuit()
        return .terminateNow
    }

    @objc private func openKlipp() { EditorWindowController.shared.openLatest() }
    @objc private func captureArea() { capture.start() }
    @objc private func captureFullScreen() { capture.captureFullScreen() }

    /// The menu items show the current shortcuts, which can change in Settings at any time.
    func menuNeedsUpdate(_ menu: NSMenu) {
        for (tag, action) in [(1, HotkeyAction.capture), (2, .captureFullScreen), (3, .openEditor)] {
            guard let item = menu.item(withTag: tag) else { continue }
            let key = HotkeyController.shared.hotkeys[action].flatMap { h in
                HotkeyKeyMap.name(for: h.keyCode).map { ($0.count == 1 ? $0.lowercased() : "", h.modifiers) }
            }
            item.keyEquivalent = key?.0 ?? ""
            var mask: NSEvent.ModifierFlags = []
            if let mods = key?.1 {
                if mods.contains(.command) { mask.insert(.command) }
                if mods.contains(.shift) { mask.insert(.shift) }
                if mods.contains(.option) { mask.insert(.option) }
                if mods.contains(.control) { mask.insert(.control) }
            }
            item.keyEquivalentModifierMask = mask
        }
    }
    @objc func openSettings() { SettingsWindowController.shared.show() }
}

import AppKit

/// Menu bar shown while a Klipp window is active. Without it Cmd+C, Cmd+Z and text editing keys
/// would not reach the editor. Actions go through the responder chain.
enum MainMenu {
    @MainActor static func install() {
        let main = NSMenu()

        let app = NSMenu()
        app.addItem(withTitle: "Settings...", action: #selector(AppDelegate.openSettings), keyEquivalent: ",")
        app.addItem(.separator())
        app.addItem(withTitle: "Close Window", action: #selector(NSWindow.performClose(_:)), keyEquivalent: "w")
        app.addItem(withTitle: "Quit Klipp", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
        main.addItem(submenu(app, title: "Klipp"))

        let file = NSMenu(title: "File")
        file.addItem(withTitle: "Save to History", action: #selector(EditorWindowController.saveDocument(_:)), keyEquivalent: "s")
        let pin = file.addItem(withTitle: "Pin on Top", action: #selector(EditorWindowController.pinOnTop(_:)), keyEquivalent: "p")
        pin.keyEquivalentModifierMask = [.command, .shift]
        main.addItem(submenu(file, title: "File"))

        let edit = NSMenu(title: "Edit")
        edit.addItem(withTitle: "Undo", action: Selector(("undo:")), keyEquivalent: "z")
        let redo = edit.addItem(withTitle: "Redo", action: Selector(("redo:")), keyEquivalent: "z")
        redo.keyEquivalentModifierMask = [.command, .shift]
        edit.addItem(.separator())
        edit.addItem(withTitle: "Cut", action: #selector(NSText.cut(_:)), keyEquivalent: "x")
        edit.addItem(withTitle: "Copy", action: #selector(NSText.copy(_:)), keyEquivalent: "c")
        let copyText = edit.addItem(withTitle: "Copy Text", action: Selector(("copyText:")), keyEquivalent: "c")
        copyText.keyEquivalentModifierMask = [.command, .shift]
        edit.addItem(withTitle: "Paste", action: #selector(NSText.paste(_:)), keyEquivalent: "v")
        edit.addItem(withTitle: "Duplicate", action: Selector(("duplicate:")), keyEquivalent: "d")
        edit.addItem(withTitle: "Delete", action: #selector(NSText.delete(_:)), keyEquivalent: "")
        edit.addItem(withTitle: "Select All", action: #selector(NSText.selectAll(_:)), keyEquivalent: "a")
        edit.addItem(withTitle: "Find Screenshot", action: #selector(EditorWindowController.findScreenshot(_:)), keyEquivalent: "f")
        main.addItem(submenu(edit, title: "Edit"))

        let view = NSMenu(title: "View")
        view.addItem(withTitle: "Zoom In", action: #selector(EditorWindowController.zoomIn(_:)), keyEquivalent: "=")
        view.addItem(withTitle: "Zoom Out", action: #selector(EditorWindowController.zoomOut(_:)), keyEquivalent: "-")
        view.addItem(withTitle: "Actual Size", action: #selector(EditorWindowController.zoomToActualSize(_:)), keyEquivalent: "0")
        view.addItem(withTitle: "Zoom to Fit", action: #selector(EditorWindowController.zoomToFit(_:)), keyEquivalent: "9")
        main.addItem(submenu(view, title: "View"))

        NSApp.mainMenu = main
    }

    private static func submenu(_ menu: NSMenu, title: String) -> NSMenuItem {
        let item = NSMenuItem(title: title, action: nil, keyEquivalent: "")
        item.submenu = menu
        return item
    }
}

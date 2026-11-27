import AppKit

/// Dock icon, shown while the editor is open. Drawn in code so the app needs no asset catalog.
enum AppIcon {
    @MainActor static func install() {
        let size = CGSize(width: 512, height: 512)
        NSApp.applicationIconImage = NSImage(size: size, flipped: false) { rect in
            let inset = rect.insetBy(dx: 40, dy: 40)
            let shape = NSBezierPath(roundedRect: inset, xRadius: 96, yRadius: 96)
            NSGradient(starting: NSColor(srgbRed: 1, green: 0.36, blue: 0.29, alpha: 1),
                       ending: NSColor(srgbRed: 0.86, green: 0.16, blue: 0.2, alpha: 1))?.draw(in: shape, angle: -90)
            let config = NSImage.SymbolConfiguration(pointSize: 240, weight: .semibold)
                .applying(.init(paletteColors: [.white]))
            if let symbol = NSImage(systemSymbolName: "scissors", accessibilityDescription: nil)?.withSymbolConfiguration(config) {
                let s = symbol.size
                symbol.draw(in: CGRect(x: rect.midX - s.width / 2, y: rect.midY - s.height / 2, width: s.width, height: s.height))
            }
            return true
        }
    }
}

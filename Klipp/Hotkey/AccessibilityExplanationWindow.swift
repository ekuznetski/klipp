import AppKit
import ApplicationServices
import SwiftUI

@MainActor
final class AccessibilityExplanationWindow {
    static let shared = AccessibilityExplanationWindow()
    private var window: NSWindow?

    func show() {
        if window == nil {
            let w = NSWindow(contentRect: .zero, styleMask: [.titled, .closable], backing: .buffered, defer: false)
            w.title = "Klipp needs Accessibility access"
            w.contentView = NSHostingView(rootView: AccessibilityExplanationView())
            w.isReleasedWhenClosed = false
            // No zoom-in on open: the window appears at its final size.
            w.animationBehavior = .none
            w.center()
            window = w
        }
        AppActivation.bringToFront()
        window?.makeKeyAndOrderFront(nil)
    }

    func close() { window?.close() }
}

private struct AccessibilityExplanationView: View {
    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Klipp needs Accessibility access")
                .font(.headline)
            Text("""
                Klipp starts a screenshot when you press its global shortcut. To take over a shortcut that macOS \
                already uses (the default is Command-Shift-5), Klipp has to see key presses system-wide, and macOS \
                only allows that with Accessibility access. Klipp does not read or store anything you type.
                """)
            Text("Until you grant it, the shortcut still works, but macOS opens its own screenshot toolbar instead of Klipp while its shortcut is enabled. The shortcut switches over automatically as soon as you allow it, with no restart.")
                .foregroundStyle(.secondary)
            HStack {
                Spacer()
                Button("Open Accessibility Settings") { openAccessibilitySettings() }
                    .keyboardShortcut(.defaultAction)
            }
        }
        .fixedSize(horizontal: false, vertical: true)
        .padding(20)
        .frame(width: 440)
    }

    private func openAccessibilitySettings() {
        // Asking once is what adds Klipp to the Accessibility list in the first place.
        _ = AXIsProcessTrustedWithOptions(["AXTrustedCheckOptionPrompt": true] as CFDictionary)
        if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility") {
            NSWorkspace.shared.open(url)
        }
    }
}

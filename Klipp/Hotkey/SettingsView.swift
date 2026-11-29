import AppKit
import KlippCore
import ServiceManagement
import SwiftUI

@MainActor @Observable
final class LaunchAtLoginModel {
    private(set) var status = SMAppService.mainApp.status
    private(set) var errorMessage: String?

    var isOn: Bool { status == .enabled || status == .requiresApproval }

    func refresh() { status = SMAppService.mainApp.status }

    func set(_ enabled: Bool) {
        errorMessage = nil
        do {
            if enabled { try SMAppService.mainApp.register() } else { try SMAppService.mainApp.unregister() }
        } catch {
            errorMessage = "Could not \(enabled ? "enable" : "disable") launch at login: \(error.localizedDescription)"
        }
        refresh()
    }
}

struct SettingsView: View {
    private let controller = HotkeyController.shared
    @State private var launch = LaunchAtLoginModel()
    @State private var hotkeyMessage: (action: HotkeyAction, text: String)?
    @AppStorage(CaptureSettings.dimKey) private var dimMode = CaptureSettings.dimMode
    @AppStorage(CaptureSettings.autosaveKey) private var autosave = true
    @AppStorage(CaptureSettings.openEditorKey) private var openEditor = false
    @AppStorage(CaptureSettings.retentionKey) private var retentionDays = 0
    @AppStorage(CaptureSettings.previewSecondsKey) private var previewSeconds = 5
    @AppStorage(CaptureSettings.loupeKey) private var loupeStyle = LoupeStyle.glass
    @State private var folder = CaptureSettings.folder

    var body: some View {
        Form {
            ForEach(HotkeyAction.allCases, id: \.self) { action in
                shortcutRow(action)
                if let hotkeyMessage, hotkeyMessage.action == action {
                    Text(hotkeyMessage.text).font(.caption).foregroundStyle(.red)
                }
            }
            Text("Full screen captures the display under the pointer, straight to the clipboard and history.")
                .font(.caption).foregroundStyle(.secondary)
            if controller.mode == .carbon {
                Text("Accessibility is not granted, so a shortcut macOS uses itself (such as Command-Shift-5) may still open the system's screenshot tools.")
                    .font(.caption).foregroundStyle(.secondary)
                Button("Open Accessibility Settings") {
                    if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility") {
                        NSWorkspace.shared.open(url)
                    }
                }
            }

            Picker("Dim the screen", selection: $dimMode) {
                Text("Never").tag(DimMode.never)
                Text("While dragging a selection").tag(DimMode.whileDragging)
                Text("Always, except the window under the cursor").tag(DimMode.always)
            }

            Picker("Loupe", selection: $loupeStyle) {
                Text("Liquid Glass").tag(LoupeStyle.glass)
                Text("Plain").tag(LoupeStyle.plain)
                Text("Off").tag(LoupeStyle.off)
            }

            Toggle("Open the editor right after a capture", isOn: $openEditor)
            Picker("Hide the preview after", selection: $previewSeconds) {
                Text("3 seconds").tag(3)
                Text("5 seconds").tag(5)
                Text("10 seconds").tag(10)
                Text("20 seconds").tag(20)
                Text("Never").tag(0)
            }

            Toggle("Save every screenshot to history", isOn: $autosave)
            Picker("Delete screenshots older than", selection: $retentionDays) {
                Text("Never").tag(0)
                Text("7 days").tag(7)
                Text("30 days").tag(30)
                Text("90 days").tag(90)
            }
            .onChange(of: retentionDays) { HistoryCleaner.run() }
            LabeledContent("History folder") {
                HStack {
                    Text(folder.path(percentEncoded: false).replacingOccurrences(of: NSHomeDirectory(), with: "~"))
                        .lineLimit(1).truncationMode(.middle)
                    Button("Change...") { chooseFolder() }
                    Button("Show") { NSWorkspace.shared.open(folder) }
                }
            }
            Text("Changing the folder does not move screenshots already saved.")
                .font(.caption).foregroundStyle(.secondary)
            if !autosave {
                Text("Screenshots go to the clipboard only. The latest one can still be edited and saved by hand.")
                    .font(.caption).foregroundStyle(.secondary)
            }

            Toggle("Launch at login", isOn: Binding(get: { launch.isOn }, set: { launch.set($0) }))
            if launch.status == .requiresApproval {
                Text("Approve Klipp in System Settings > General > Login Items.")
                    .font(.caption).foregroundStyle(.secondary)
                Button("Open Login Items") { SMAppService.openSystemSettingsLoginItems() }
            }
            if let error = launch.errorMessage {
                Text(error).font(.caption).foregroundStyle(.red)
            }
        }
        .formStyle(.grouped)
        // The window is sized to the whole form, so it never needs to scroll.
        .scrollDisabled(true)
        .frame(width: 440)
        .fixedSize(horizontal: false, vertical: true)
        .onAppear { launch.refresh() }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
            launch.refresh()
        }
    }

    private func chooseFolder() {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.canCreateDirectories = true
        panel.directoryURL = folder
        panel.prompt = "Choose"
        guard panel.runModal() == .OK, let url = panel.url else { return }
        CaptureSettings.folder = url
        folder = url
    }

    /// The shortcut button (click to record a new one) and Reset for area capture or Clear for full screen.
    private func shortcutRow(_ action: HotkeyAction) -> some View {
        LabeledContent(action.title) {
            HStack {
                Button(controller.recording == action ? "Press a shortcut..."
                       : controller.hotkeys[action]?.displayString ?? "Record Shortcut") {
                    toggleRecording(action)
                }
                .frame(minWidth: 140)
                if let fallback = action.defaultHotkey {
                    Button("Reset") {
                        controller.cancelRecording()
                        hotkeyMessage = nil
                        if !controller.setHotkey(fallback, for: action), let other = controller.owner(of: fallback, besides: action) {
                            hotkeyMessage = (action, "\(fallback.displayString) is used by \(other.title). Change that one first.")
                        }
                    }
                    .disabled(controller.hotkeys[action] == fallback && controller.recording != action)
                } else {
                    Button("Clear") {
                        controller.cancelRecording()
                        controller.setHotkey(nil, for: action)
                        hotkeyMessage = nil
                    }
                    .disabled(controller.hotkeys[action] == nil && controller.recording != action)
                }
            }
        }
    }

    private func toggleRecording(_ action: HotkeyAction) {
        if controller.recording == action {
            controller.cancelRecording()
            return
        }
        hotkeyMessage = nil
        controller.beginRecording(for: action) { outcome in
            switch outcome {
            case .unsupported: hotkeyMessage = (action, "Use at least one modifier (Command, Option, Control or Shift) with a key.")
            case .inUse(let other): hotkeyMessage = (action, "Already used by \(other.title). Press another shortcut.")
            case .recorded, .cancelled: hotkeyMessage = nil
            }
        }
    }
}

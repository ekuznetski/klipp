# Klipp - PRD

Native macOS menu-bar screenshot app. Personal replacement for Shottr: fast, no updates, no network, no nag screens.

## Goal

Hotkey, select an area, mark it up with a few tools, copy or save. Nothing else.

## Non-goals

No scrolling capture, OCR, color picker, numbered markers, screen recording, cloud upload, auto-updates, analytics, or any network access.

## Platform and stack

- Swift, AppKit and SwiftUI. No Rust, Qt or Electron.
- Minimum macOS: the latest stable release.
- No third-party dependencies unless the owner approves one first.
- Look up current docs for ScreenCaptureKit, SMAppService and the hotkey API before using them.

## Requirements

### App shell
- Menu-bar only (LSUIElement, no Dock icon). Menu items: Capture, Save folder, Launch at login, Quit.
- Launch at login through SMAppService, off by default, toggled from the menu.

### Hotkey
- Global hotkey Cmd+Shift+5.
- macOS uses Cmd+Shift+5 for its own screenshot toolbar. The owner disables that shortcut in System Settings > Keyboard > Keyboard Shortcuts > Screenshots ("Screenshot and recording options").
- If the app cannot register the hotkey, it shows a one-time hint that explains how to free it.
- README documents the same steps.

### Capture
- On the hotkey, show a freeze-frame overlay on every display (ScreenCaptureKit), with the screen dimmed.
- Drag selects a rectangle. Click selects the window under the cursor.
- Selection shows its size in pixels and can be moved and resized with handles.
- Retina-correct: the output is at native pixel resolution. Works with several monitors.
- Screen Recording permission is requested once, with a clear explanation. When it is denied, the app says how to grant it.

### Annotation (on the selected area)
- Tools: arrow, freehand pen, rectangle, text, blur or pixelate.
- Color picker (a small preset palette is enough) and line width.
- Cmd+Z undo, Cmd+Shift+Z redo.
- A compact toolbar next to the selection, with one-key tool shortcuts (A arrow, P pen, R rectangle, T text, B blur).

### Output
- Enter: copy the PNG to the clipboard and close.
- Cmd+S: save the PNG to the chosen folder and close. Ask for the folder the first time, then remember it. File name: `Klipp YYYY-MM-DD HH.MM.SS.png`.
- Esc: cancel and close.

## Quality bar

- Overlay appears in well under 200 ms after the hotkey.
- Idle CPU is about 0; memory stays small when no capture is open.
- Small codebase, one concern per file. No Russian text in code.

## Done when

- The app builds and runs from Xcode or `xcodebuild`.
- A real capture works through the app: hotkey, select, each tool, copy to clipboard, save to file.
- It works on a Retina display and on a second monitor, if one is connected.
- README covers install, freeing the hotkey, and the permission.

## Process

Plan first and wait for the owner's approval, then implement and verify.

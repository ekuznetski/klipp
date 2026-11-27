# Klipp - implementation plan

Decisions: docs/decisions-2026-11-27.md. Each stage = branch + PR into main, unit tests where logic is pure,
whole-project review by Fable and Codex before merge, findings verified and fixed or brought to the owner.

## Stage 0 - Repo and build
- git init, private GitHub repo `klipp`, beads, trail index (replaces graft/).
- Xcode project generated from `project.yml` by XcodeGen (needs owner's OK: brew tool, build-time only, nothing ships in the app).
- Signing: Apple Development certificate. `scripts/install.sh`: xcodebuild Release + copy to /Applications.
- Check: build passes; installed app launches as a menu-bar item. The unit-test target arrives with the first pure logic (stage 1).

## Stage 1 - Pen test bench
- Debug window: draw with the mouse, 4 variants side by side (lazy brush, exponential smoothing + Catmull-Rom,
  point simplification + curve, perfect-freehand outline), strength slider.
- Check: owner picks a variant and strength by eye against Shottr. Chosen variant becomes `StrokeSmoother` with a test.

## Stage 2 - App shell and hotkey
- LSUIElement menu-bar app. Left and right click open the menu: Capture, Open Klipp, Settings, Quit.
- Settings: hotkey recorder, autosave (on) + folder (~/Documents/Klipp), launch at login (SMAppService, off).
- Hotkey: CGEventTap engine from ~/www/TextlyMac (HotkeyEngine.swift), default Cmd+Shift+5, Accessibility permission
  with a clear explanation. Quick test today: a HID event tap saw Cmd+Shift+5 and swallowed it, and the system
  screenshot UI did not appear (control run without the tap not done yet - confirmed in this stage).
- Check: hotkey fires with the system shortcut still enabled; recorder changes it; launch at login toggles.

## Stage 3 - Capture
- On hotkey: grab every display in parallel (API chosen after reading current ScreenCaptureKit docs), show frozen
  dimmed overlay on each. Target: overlay under 100 ms (Shottr 99 ms, Capso 260 ms on this Mac).
- Drag selects a rectangle within one display, size label in pixels, loupe at the cursor; hover highlights a window,
  click selects its frame. Mouse-up captures at native pixels (Retina, second monitor). Esc cancels.
- Screen Recording permission asked once with explanation; denied -> how to grant.
- Check: bench script (hotkey -> overlay) median < 100 ms; tests for point-to-pixel mapping across scales.

## Stage 4 - Storage, history, preview
- Mouse-up: PNG to clipboard; if autosave on, `Klipp YYYY-MM-DD HH.MM.SS.png` in the folder plus hidden `.klipp/`
  with the original image and annotations JSON. Autosave off: memory only, Cmd+S saves into the folder.
- Preview near the cursor ~5 s, stays while hovered, click opens the editor, drag drops the PNG file, close button.
- Check: tests for file naming and document save/load round trip; manual capture -> preview -> drag into a chat.

## Stage 5 - Editor window
- Opened from preview or Open Klipp (latest screenshot). Left: history thumbnail strip, newest first, Delete removes.
  Right: canvas with zoom and scroll.
- Annotation model ported from macshot (Codable). Tools: arrow (A), pen (P, chosen smoother), rectangle with small
  rounded corners (R), text with solid background (T), pixelate (B). Tool stays selected after drawing.
- Preset palette, width S/M/L (also sets text size). Select, move, recolor, delete, re-edit text. Cmd+Z / Cmd+Shift+Z.
- Edits autosave (PNG re-rendered). Esc closes, Cmd+C copies, Enter does nothing.
- Check: tests for undo/redo, render size, edit -> reopen keeps editable objects; manual pass over every tool.

## Stage 6 - Finish
- README: install, hotkey and Accessibility, Screen Recording, history folder.
- Idle CPU ~0, small memory with no capture open (measured like Capso/Shottr today).
- Done when: all of the above works through the real app on Retina and a second monitor, PRs merged.

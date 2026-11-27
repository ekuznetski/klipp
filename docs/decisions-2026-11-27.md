# Klipp - grilling decisions, 2026-11-27

Source: prd.md. Each item: question, then the settled answer.

## Hotkey
- Fixed Cmd+Shift+5 or configurable? -> Configurable (menu item with a shortcut recorder).
- Default on first launch? -> Cmd+Shift+5, with a one-time hint when the system "Screenshot and recording options" shortcut is still on. README documents the same.
- Implementation? -> Reuse from ~/www/TextlyMac. Prefer the CGEventTap engine (HotkeyEngine.swift, needs Accessibility) if a check shows it can take Cmd+Shift+5 away from the system; otherwise the Carbon path (CarbonHotkeyFallback.swift, no permission). Check before the plan.
- Dependencies? -> Allowed with judgment (PRD's "no dependencies" relaxed by the owner). Prefer own proven code from other projects where it exists.

## Annotation
- Model? -> Like Shottr: editable objects (select, move, recolor, change width, delete, re-edit text), undo/redo.
- Source? -> Take code from Capso (github.com/lzhgus/Capso, MIT since 2026-11-16): AnnotationKit + canvas view, trimmed to the five tools. Pin the commit, keep the MIT notice. Capture and selection overlay code may be reused too.
- Blur tool (B)? -> Pixelate.
- Text size? -> Tied to the line width control (S/M/L).
- Palette? -> Small preset (6 colors), Capso-style selection behavior. (Default taken, not asked.)
- Where to annotate? -> On the frozen overlay now. Canvas is a standalone component so a separate editor window can be added cheaply later. Fast path always works: select, Enter, in clipboard.

## Capture
- Multiple displays? -> Selection limited to one display (the one where the drag started); output in that display's native pixels.
- Click on a window? -> Keep: hover highlights a window, click sets the selection to its frame on the frozen image (overlapping windows included, as on screen). Frame stays adjustable.

## Build, install, repo
- Signing? -> Existing "Apple Development" certificate (stable signature, Screen Recording granted once).
- Install? -> Script: xcodebuild Release + copy Klipp.app to /Applications.
- Repo? -> git init, private GitHub repo via gh, branches + PRs, merge to main. Beads for tasks, trail index instead of the old graft/.
- Tests? -> Unit tests for pure logic (pixel coordinate mapping, undo/redo, file name, rendering to PNG size) via xcodebuild test; manual UI run stays.

## Open
- Owner asked: why write our own if Capso already has everything? Checked (clone of 507f668, 2026-11-25): covers the PRD, but ships Sparkle auto-updates (can be turned off), cloud upload and translation code, ~73k lines. Owner installed Capso to try it first; the decision to build Klipp waits on that trial. Meanwhile: research why Shottr is popular and convenient.

## Decision: build Klipp (owner, after trying Capso)
- Capso as an app is rejected. Its editor is "8/10": no freehand smoothing, rectangles need small rounded corners, text must have a background. Searching other editors before deciding what to copy.
- Shottr nags to buy constantly - the main reason for Klipp.
- Overlay target: faster than 100 ms (Shottr measured 99 ms median).
- Selection aids: arrow-key nudge (1 px, Shift 10 px), loupe at the cursor. Zoom = zoom/scroll of the whole image in the editor.
- Ruler, color picker, OCR: not needed (owner never uses them).
- New flow (supersedes "annotate on the overlay"): after capture a preview appears near the cursor; clicking it opens the editor.
- History inside the app; all screenshots auto-saved to a folder under Documents, with annotations stored as editable objects so an old screenshot can be reopened and an arrow removed or text rewritten.
- Clicking the menu bar icon opens the app showing the latest screenshot; a menu line for it too; no hotkey for it.

## Round after "build Klipp"
- Mouse-up captures immediately (no Enter step). So no arrow-key nudge and no handles on the overlay; loupe stays (cheap: magnified crop of the frozen image near the cursor).
- Zoom: no zoom of the frozen screen during capture; zoom/scroll of the image in the editor - yes.
- Preview near the cursor: ~5 s, stays while hovered, click opens the editor, drag drops the PNG file, close button.
- Storage: ~/Documents/Klipp/Klipp YYYY-MM-DD HH.MM.SS.png (flattened, usable from Finder) + hidden .klipp folder with the original image and the annotation objects. Editing rewrites the PNG. No auto-delete.
- Menu bar: left and right click both open the menu. Menu has "Open Klipp" (window with the latest screenshot), Settings, etc.
- Editor window: history as a thumbnail strip on the left (newest on top), editor on the right.
- Keys in the editor: Enter does NOT close. Esc closes. Cmd+C copies the flattened image. Edits autosave.
- Settings: autosave toggle (default on) and the folder (default ~/Documents/Klipp).
- Autosave off: clipboard + preview only, nothing written to disk; the last screenshot stays editable while Klipp runs; Cmd+S saves it manually into the history folder with annotations.
- Autosave on: Cmd+S does nothing.
- Editor base candidates after a wider search: macshot (sw33tLie/macshot, GPL-3, all must-haves incl. Codable annotations and text background; canvas must be written), Screendrop engine (clean, Codable, perfect-freehand pen; add text background), Cuadro (small, weaker pen). Owner chose to try macshot Offline v4.4.0 and Screendrop v0.40.1 by hand first (installed to /Applications, both notarized). Result: neither has a smooth pen. Screendrop rejected (tool resets to the default after every shape, confusing UI). macshot is better; base = macshot, reuse anything from any project - drawing engines are similar, what matters is speed with no lag; UI and convenience we tune ourselves.
- Tools stay selected after drawing a shape (no reset to a default tool).
- Pen smoothing: our own. First plan step is a test bench window with 3-4 smoothing variants (lazy brush, exponential smoothing + curve, point simplification + curve, perfect-freehand) and a strength slider; owner picks by eye against Shottr.
- Flow confirmed: mouse-up -> clipboard + history -> preview near the cursor -> click opens the editor window with the history strip. No overlay editor (macshot-style overlay was acceptable to the owner, but the window serves history from day one; the canvas stays standalone).
- Loupe during selection: kept (owner allowed dropping it if hard; it is cheap).
- Editor base: license does not matter (personal use). Screendrop (fayazara/Screendrop, engine derived from tldraw) is allowed. Owner asked to search more libraries before choosing.
- Review: after each plan stage, a whole-project review by Fable (Claude Fable 5.2, fresh agent) and Codex (/codex); findings verified, then fixed or brought to the owner.

## Capso 1.2.11 vs Shottr 1.10.0, measured on this Mac (2026-11-27)
- Hotkey to overlay on screen (Cmd+Shift+5 posted by script, 10 runs, other app quit): Shottr median 99 ms (74-194), Capso median 260 ms (242-544). Capso code waits 50 ms before grabbing and grabs displays one by one on the main thread.
- Idle: Capso ~142 MB, 1.3-4% CPU constantly; Shottr ~67 MB, 0-0.1% CPU. App size 24 MB vs 7 MB.
- Capso checks for updates daily by default (Sparkle); no telemetry, no nag.
- Capso lacks: magnifier and arrow-key nudge during selection, pixel ruler, standalone color picker, erase. Has: frozen screen, OCR, scrolling capture, pin, editable objects (editor window and on-overlay mode).
- Owner's main complaint: cannot find how to reopen the last edited image. Capso: History window (Option+Shift+9) -> Edit, or menu "Reopen Last Closed Screenshot" (in memory only). Reopening from history loads the flattened image: annotations are no longer editable.

## Pen choice (bench, 2026-11-27)
- Owner's ranking: 1) exponential smoothing + curve (default), 2) perfect-freehand with speed-based width, 3) perfect-freehand even width. Strength ~30%.
- Editor toolbar, when the pen is selected: switch between the three, plus a strength slider defaulting to 30%.
- Switching changes only new strokes; every stroke keeps its own style and strength.

## Speed first (owner, 2026-11-27)
- Speed is the main goal. Any step that adds milliseconds to hotkey -> overlay -> clipboard is not done; every change is checked against it.
- Measured after stages 2-3: hotkey to overlay median 59 ms on three displays (Shottr 99, Capso 260). Clipboard encoding runs after the overlay is gone.
- Setting "Dim the screen while selecting" (default on); off looks like Shottr (frozen frame, border only).
- Crosshair cursor while capturing via the private "SetsCursorInBackground" connection property (macOS ignores cursor changes from a background app and a hotkey cannot activate one). Looked up at run time; if removed, the arrow stays.
- Resource use is checked after every stage (owner): baseline 14 MB idle after launch, 23 MB after a capture, 0% CPU idle. Overlay windows are closed (not just ordered out) so display frames are freed.

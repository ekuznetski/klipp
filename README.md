# Klipp

A small, fast macOS screenshot tool that lives in the menu bar. Press the hotkey, drag over an area,
and the screenshot is on the clipboard. No network access, no updates, no nag screens.

## Install

Requirements: macOS 27, Xcode 27, [XcodeGen](https://github.com/yonaskolb/XcodeGen) (`brew install xcodegen`),
an Apple Development signing certificate in the keychain (see `CODE_SIGN_IDENTITY` and `DEVELOPMENT_TEAM`
in `project.yml`).

```sh
./scripts/install.sh
```

The script generates the Xcode project, builds a Release copy, installs it to `/Applications/Klipp.app`
and starts it. Run it again to update; it quits the running copy first.

Turn on **Launch at login** in Klipp's Settings (scissors icon in the menu bar, then Settings).

## Permissions

Klipp asks for two permissions, each once:

- **Accessibility** - for the global hotkey. With it Klipp catches Cmd+Shift+5 before macOS does, so the
  system screenshot toolbar does not open. Grant it in System Settings > Privacy & Security >
  Accessibility (Klipp shows a button that opens the page). Klipp notices the grant within two seconds,
  no restart needed. Without it Klipp still registers the hotkey, but macOS keeps Cmd+Shift+5 for its own
  toolbar unless you turn that off in System Settings > Keyboard > Keyboard Shortcuts > Screenshots
  ("Screenshot and recording options"), or you pick another shortcut in Klipp's Settings.
- **Screen Recording** - to read the screen when you press the hotkey. Klipp explains it before the
  system asks. If it was denied, turn on Klipp in System Settings > Privacy & Security >
  Screen & System Audio Recording, then press the hotkey again (macOS may ask to restart Klipp).

## Use

- **Hotkey** (Cmd+Shift+5 by default): the screen freezes. Drag to select an area, or click a window to
  take the whole window. The size in pixels and a loupe follow the cursor. Esc or a right click cancels.
- On release the screenshot is on the clipboard and a preview appears next to the cursor for a few
  seconds. Drag the preview into another app to drop the PNG file; click it to open the editor.
  The preview card is always the same size; the screenshot fills it and the excess is cropped.
  The screenshot inside the preview zooms in very slightly under the mouse (not with Reduce Motion on).
- **Open Klipp** in the menu bar opens the editor with the latest screenshot and the history.

### Editor

| Key | Action |
|---|---|
| V | Select: click, Shift-click, or drag a frame to select several shapes |
| A / P / R / T | Arrow / pen / rectangle / text; the arrow is classic, ink (drawn by hand) or open-headed, switched in the toolbar |
| H | Marker: translucent highlight (Shift or holding still makes it straight) |
| N | Numbered step: each click places the next number |
| S | Spotlight: everything outside the area is dimmed |
| B | Hide: pixelate or solid fill in the current colour (switch in the toolbar; remembered, and applied to the selected hide shapes) |
| I | Eyedropper: pick a colour from the screenshot; it becomes the current colour and its HEX goes to the clipboard |
| C | Crop mode: drag a frame, adjust it by its handles or move it; Enter, a double-click inside the frame or another tool applies it and shows only the cropped part; Esc cancels the changes made since entering crop mode. C again to adjust; a click without dragging removes it |
| Arrow keys | Move the selected shapes by 1 point, with Shift by 10; a run of presses is one undo step and shapes stop at the canvas limit |
| Delete | Delete the selected shapes |
| Cmd+D | Duplicate the selected shapes, or the last shape drawn |
| Cmd+C, Cmd+V | Copy, paste shapes |
| Shift+Cmd+C (or the text button) | Copy the text in the screenshot, recognised on this Mac (in the crop, once applied) |
| Alt-drag a shape | Move a copy, leaving the original |
| Shift while drawing | Arrow at 15-degree steps, square rectangle or hiding area |
| Alt while drawing | Rectangle or hiding area from its centre |
| Hold the pen still for 0.5 s | The stroke becomes a straight line (Shift: 15-degree steps) |
| Cmd+C or Ctrl+C with nothing selected | Copy the image and close the window |
| Cmd+Z, Shift+Cmd+Z | Undo, redo |
| Cmd+=, Cmd+-, Cmd+0, Cmd+9 | Zoom in, out, actual size, fit (also pinch or Cmd+scroll) |
| Esc | Deselect, then close the window |

A shape can be started anywhere in the window: one that reaches past the screenshot (an arrow with a
caption beside the image, say) enlarges the image, filled with the colour of the screenshot's edge, and
the image shrinks back when the shape is moved in or deleted. It grows by at most the screenshot's own
size on each side (at least 1000 points, at most 8000 pixels in all); a shape past that stays whole in the
editor and is cut at the edge of the finished image. Finished images have rounded corners.

The clipboard follows the editor: opening a screenshot puts it on the clipboard and every edit
replaces it once you pause. These automatic updates are marked so clipboard history apps do not
record each one; if you copy something else meanwhile, Klipp leaves it alone until you press Cmd+C.

Shortcuts use physical keys, so they work with any keyboard layout. Shapes stay editable: reopen any
screenshot from the history to move an arrow, change a colour or rewrite text. Edits save themselves.

## History

The navigator on the left of the editor lists the screenshots, newest first:

- **Search** (Cmd+F) finds a screenshot by the text on it (read on this Mac in the background, once per
  screenshot), by your own captions, and by the app and window it was taken from.
- Each thumbnail shows the time, the size in pixels, the app and window (for screenshots taken since
  Klipp records it) and a pencil when it has edits.
- Up and down arrows step through the screenshots, from the list or from the canvas with nothing selected.
  Space shows the selected screenshot large in Quick Look.
- Cmd-click or Shift-click selects several: drag them into another app as PNG files, Cmd+C copies them,
  Delete moves them to the Trash.
- The right-click menu: Copy, Copy Text, Recapture Same Area (a new shot of exactly the same area, for a
  before and after), Show in Finder, Move to Trash; with several selected, Stitch Top to Bottom or Side by
  Side (a new screenshot), and with two, Compare (a slider over the same spot, or side by side; Copy puts
  the pair on the clipboard as one image).

Screenshots are saved to `~/Documents/Klipp` (change it in Settings):

- `Klipp YYYY-MM-DD HH.MM.SS.png` - the screenshot with annotations, usable from Finder;
- `.klipp/<name>/original.png` and `annotations.json` - the original and the editable shapes;
  `source.json` - the app, window and screen area it was taken from; `text.txt` - its recognised text.

Settings can turn saving off (clipboard only), open the editor right after each capture, and move
screenshots older than 7, 30 or 90 days to the Trash.

## Development

```sh
xcodegen generate
xcodebuild -project Klipp.xcodeproj -scheme Klipp -destination 'platform=macOS' test
```

Pure logic (geometry, storage, annotations, pen smoothing, hotkey matching) lives in the `KlippCore`
framework and is covered by unit tests that do not launch the app. Decisions and their reasons are in
`docs/decisions-2026-11-27.md`.

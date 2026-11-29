---
title: Editor toolbar keeps colour and size on top; the second row holds only tool options and hints
author: Egor
date: 2026-11-29
branch: toolbar-overflow
id: l-2aa137e2
scope: repo
status: active
src: agent
touches:
  - Klipp/Editor/CanvasView.swift
  - Klipp/Editor/EditorToolbar.swift
  - Klipp/Editor/EditorWindowController.swift
  - Klipp/Editor/HistorySidebar.swift
---

## Decided
- Row 1: tools, colour swatch (palette in a popover), S/M/L, undo, redo, Copy Text, Copy, and a » menu. Row 2 is always shown (the canvas never moves) and holds only the current tool's options, or the selected shape's options with the select tool, plus a grey hint about modifier keys.
- In a narrow window row 1 detaches controls one by one (copy text, redo, undo, sizes) and » lists them; tools, colour, Copy and » never go.
- Zoom lives in a faded pill in the canvas's bottom-right corner, not in the toolbar.
- Remove All Annotations is gone from the UI on purpose (owner: rarely used, destructive).

## Tried and ruled out
- Colour and S/M/L in row 2 (Fable and Codex both recommended it so row 1 fits the minimum window with nothing in »). Owner kept them on top.
- Oval, line and filled rectangle: owner does not use them; deferred.

## Watch out
- At minimum window width row 1 does not fit, so » is expected to show there.
- » shows or hides on the next run loop turn after NSStackView detaches or reattaches views, because the delegate calls arrive during layout.

In the code: Klipp/Editor/EditorToolbar.swift (row setup, overflowClicked, showOptions), Klipp/Editor/ZoomPill.swift.

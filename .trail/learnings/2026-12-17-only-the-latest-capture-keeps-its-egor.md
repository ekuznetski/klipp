---
title: "Only the latest capture keeps its whole screen frame, so it alone can be expanded in the editor; annotations get a light shadow in the editor and in the PNG"
author: Egor
date: 2026-12-17
branch: main
cost: { minutes: 11, tokens: 115687 }
id: l-1cf14e79
scope: repo
status: active
src: agent
---

## Decided
- Owner 2026-12-17: to let a screenshot be expanded after capture, the whole screen frame it was taken from is kept, but only for the latest capture; the next capture drops it. Expanding goes through a separate Expand button in the editor, not through the crop tool. Shapes placed beyond the expanded area keep the grey canvas as before.
- Owner 2026-12-17: a click on a shape brings it to the top. Arrows, rectangles, ellipses, text, counters and solid fills get a light shadow, both in the editor and in the exported PNG, so it is visible which shape lies above. Markers, pixelate and spotlight get no shadow.

## Tried and ruled out
- Keeping the screen frame for 7 days, for as long as the capture lives, or for the last 20 captures: 3-10 MB per capture, and it keeps on disk screen content the user never selected (chats, passwords).
- Expanding inside the crop tool: fewer buttons, but the feature is hidden.
- Shadow only in the editor: the editor would not match the result.

## Watch out
- A shadow drawn through the shared renderer goes into the flattened PNG too; this is intended.

In the code: click-to-raise is EditorModel.raiseSelection, called from CanvasView.mouseDown. Beads: klipp-bif (expand), klipp-i4f (shadow).

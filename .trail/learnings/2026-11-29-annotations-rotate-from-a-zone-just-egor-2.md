---
title: "Annotations rotate from a zone just outside their corners, with the classic quarter-arc cursor; no flip"
author: Egor
date: 2026-11-29
branch: main
cost: { minutes: 40, tokens: 191730 }
id: l-b85394b0
scope: repo
status: active
replaces: l-657efef6
src: agent
touches:
  - Klipp/Editor/EditorToolbar.swift
  - Klipp/Editor/CanvasView.swift
  - KlippCore/Annotation/Annotation.swift
  - KlippCore/Annotation/AnnotationRenderer.swift
  - KlippTests/RotationTests.swift
---

## Decided
- Every annotation except the counter rotates: arrow, rectangle, ellipse, solid, pixelate, spotlight, text, pen, marker. Rotation happens about the centre, and Shift snaps it to 15 degrees.
- The zone is Figma-style: an invisible ring just outside each corner. The corner's own resize handle keeps priority.
- The arrow rotates from its ends AND from all four corners of its dashed outline, about its middle, keeping its length and bend. The owner asked for the outline corners after trying ends-only.
- The cursor is the classic rotate cursor: a 90-degree arc with a filled head at each end, black on a white halo, bowing out towards the grabbed corner.

## Tried and ruled out
- Flip/mirror: the owner declined it.
- A separate rotation knob above the object.
- Short arcs (about 65 degrees) with small heads, and SF Symbol circular arrows: the owner rejected them as ugly. Only the full quarter arc was accepted.

## Watch out
- Arrows, pens and markers store rotated points. Rectangle-like shapes and texts store `rotation` instead, about the rect centre for shapes and the text origin for texts. The text tail tip stays in image space.
- A rectangle turned 45 degrees showed its top vertex cut on screen, but the flattened image draws it whole (open bug).

In the code: Klipp/Editor/CanvasView.swift (rotationGrips, rotationGrip(at:), rotationCursor), KlippCore/Annotation/AnnotationRenderer.swift (transform, localBounds), Annotation.rotated(by:about:).

---
title: Annotations rotate from a zone just outside their corners; no flip
author: Egor
date: 2026-11-29
branch: main
cost: { minutes: 8, tokens: 75889 }
id: l-657efef6
scope: repo
status: active
src: agent
touches:
  - Klipp/Editor/CanvasView.swift
  - KlippCore/Annotation/Annotation.swift
---

## Decided
- Each annotation except the counter rotates: arrow, rectangle, ellipse, solid, pixelate, spotlight, text, pen, marker.
- Figma-style: an invisible zone just outside each corner shows a rotate cursor; dragging rotates about the centre, Shift snaps to 15 degrees. The corner resize handle keeps priority.
- Pen, marker and text get a selection frame with corners so they have something to rotate from.
- Rotating the arrow is the owner's main need.

## Tried and ruled out
- Flip / mirror: the owner declined it. It changes nothing visible on rectangle-like shapes, and mirrored text is unreadable.
- A separate rotation knob above the object (Keynote/Snagit style): the owner chose the corner zone.

## Watch out
- How the arrow is rotated (a zone beyond each end that rotates around the middle, keeping length and bend) was proposed but not yet confirmed by the owner.
- Neither CleanShot X nor Snagit document rotating a single arrow; they only drag its ends.

In the code: Klipp/Editor/CanvasView.swift (Handle enum, handles(_:), mouseDown handle hit test), KlippCore/Annotation/Annotation.swift (Kind).

---
title: "Turned outlines must be turned as paths, not by turning the drawing context"
author: Egor
date: 2026-11-29
branch: main
cost: { minutes: 1, tokens: 1799 }
id: l-e6d71bf9
scope: repo
status: active
src: agent
touches:
  - KlippCore/Annotation/AnnotationRenderer.swift
  - Klipp/Editor/CanvasView.swift
---

## Decided
- Rectangle, ellipse and the dashed selection outline apply the rotation to the path (CGPath(..., transform:)) and leave the context upright. The reason: on screen a stroke drawn under a rotated context loses the tips of its corners, cut flat at the top or bottom vertex.
- Text, the solid fill and pixelation still concatenate the transform, because fills and images render whole under a rotated context. A live-window test showed that.

## Tried and ruled out
- Redraw invalidation (dirty rects, bounds cache) was ruled out because logs showed every redraw covered the whole shape, and a full needsDisplay still showed the cut.
- Wrong geometry was ruled out because flatten() and an offscreen cacheDisplay of the real CanvasView drew the corners whole.

## Watch out
- Bitmap contexts (flatten, cacheDisplay, unit tests) never show the cut, so only a live window catches it. To reproduce, put the real CanvasView in a scroll view in a window, pass NSEvent objects straight to mouseDown, mouseDragged and mouseUp, and capture it with `screencapture -l <windowNumber>`.

In the code: KlippCore/Annotation/AnnotationRenderer.swift draw(_:original:in:isComplete:), Klipp/Editor/CanvasView.swift drawSelection.

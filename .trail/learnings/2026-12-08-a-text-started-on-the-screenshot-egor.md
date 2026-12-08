---
title: A text started on the screenshot runs past its edge; it wraps only at the canvas limit
author: Egor
date: 2026-12-08
branch: main
cost: { minutes: 11, tokens: 105111 }
id: l-21b52b02
scope: repo
status: active
src: agent
touches:
  - Klipp/Capture/CaptureSettings.swift
  - Klipp/Editor/EditorWindowController.swift
  - Klipp/Editor/HistorySidebar.swift
  - KlippCore/Compose/Stitch.swift
  - KlippTests/StitchTests.swift
  - KlippCore/Annotation/AnnotationRenderer.swift
  - KlippTests/TextEditFieldTests.swift
  - KlippTests/TextWrapTests.swift
  - Klipp/Editor/CanvasView.swift
  - Klipp/Editor/TextEditField.swift
---

## Decided
- Owner 2026-12-08 (after photos of a plate near the right edge that broke a word mid-letter): a text plate started on the screenshot no longer wraps at the screenshot's right edge. Every text wraps at the canvas limit, so the plate runs past the edge and the finished image grows to hold it, like shapes placed outside already do. This replaces the 2026-12-05 rule "texts wrap at the screenshot's right edge" (learning l-650c188f); its other points still hold.
- The text field is a TextKit 1 NSTextView. With TextKit 2 (the default of NSTextView(frame:)) sizeToFit does not grow the field, so a wrapped second line was cut off inside the plate.

## Tried and ruled out
- Blaming the cut-off line on a font size change while typing: that was a separate bug (the field kept the old font); fixing it did not fix the cut-off line.

## Watch out
- Any test that touches textView.layoutManager silently switches the view to TextKit 1, so it cannot catch TextKit 2 bugs. TextEditFieldTests checks textLayoutManager == nil and fails on TextKit 2.

In the code: KlippCore/Annotation/AnnotationRenderer.swift textWrapWidth; Klipp/Editor/TextEditField.swift (also compiled into KlippTests); KlippTests/TextEditFieldTests.swift, TextWrapTests.swift.

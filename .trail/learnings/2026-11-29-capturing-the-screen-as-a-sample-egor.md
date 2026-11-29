---
title: "Capturing the screen as a sample buffer for a zero-copy loupe made captures slower, so it was dropped"
author: Egor
date: 2026-11-29
branch: loupe-zero-copy-frame
cost: { minutes: 12, tokens: 51333 }
id: l-1af16d14
scope: repo
status: active
src: agent
touches:
  - Klipp/Editor/CanvasView.swift
  - Klipp/Editor/EditorToolbar.swift
  - Klipp/Editor/EditorWindowController.swift
  - Klipp/Editor/HistorySidebar.swift
  - Klipp/Editor/ZoomPill.swift
  - Klipp/Capture/CaptureOverlay.swift
  - Klipp/Capture/LoupeGlassRenderer.swift
  - Klipp/Capture/LoupeLayer.swift
---

## Tried and ruled out
- Capturing with captureSampleBuffer instead of captureImage, so the loupe texture reads the IOSurface directly and the CGImage comes from VideoToolbox without a copy. Preparing the frame for the loupe fell from 10-15 ms to 1.5-3.5 ms. But inside the app the frame arrived after 99-114 ms instead of 47-68 ms, and the footprint after captures grew to 238 MB (peak 477 MB) instead of shrinking. Net loss, reverted.

## Watch out
- A standalone probe showed both calls at 52-58 ms, so the slowdown appears only inside the app, which excludes its own windows. The cause was not found. Measure inside the app before trusting a probe.

In the code: ScreenGrabber.grabAll keeps SCScreenshotManager.captureImage; LoupeGlassRenderer.setImage keeps the CGContext upload.

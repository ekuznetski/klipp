---
title: "The loupe's appear delay comes from the first Metal drawable, not from the big frozen screen image"
author: Egor
date: 2026-11-29
branch: preview-hover-match
cost: { minutes: 11, tokens: 204071 }
id: l-48a027ba
scope: repo
status: active
src: agent
touches:
  - Klipp/Capture/CaptureOverlay.swift
  - Klipp/Capture/CaptureSettings.swift
  - Klipp/Capture/LoupeGlass.metal
  - Klipp/Capture/LoupeGlassRenderer.swift
  - Klipp/Capture/LoupeLayer.swift
  - Klipp/Hotkey/SettingsView.swift
---

## Decided
- The delay before the loupe appears is caused by the first present of the loupe's Metal layer in each capture. The frozen full-screen image has nothing to do with it. The fix goes after the loupe's presentation path. Switching the frame capture to a zero-copy surface does not touch it.
- Direction chosen by the owner (pending advice from two reviewers): render the lens into the app's own pair of GPU surfaces and show them as ordinary layer contents instead of a Metal layer.

## Tried and ruled out
- Not setting the frozen image at all: the main thread still blocks 89-107 ms. So a zero-copy capture would not help the delay.
- Flushing the frozen-image transaction before the first loupe draw: refuted by the same run.
- Earlier attempts: reusing the Metal layer (the wait moves to the commit), presenting without the transaction (the frame is dropped), reusing the overlay windows, reassigning the colour space, keeping the layer unhidden at opacity 0. None of these helped.

## Watch out
- With the loupe Off the block is 0.04 ms, so the Metal layer is the whole cost.
- The first loupe frame is also dropped (presentedTime 0) even with presentsWithTransaction. Until the mouse moves, the loupe shows no content.

In the code: Klipp/Capture/LoupeGlassRenderer.swift draw() (nextDrawable 64-94 ms on the first frame, then the commit 20-26 ms in CaptureOverlay.refresh(cursor:)). Measured 2026-11-29 on a 5K Retina display, warm runs. Diagnostic defaults keys: diagNoFrozen (temporary), loupeStyle off.

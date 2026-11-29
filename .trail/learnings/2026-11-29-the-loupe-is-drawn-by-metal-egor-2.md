---
title: "The loupe is drawn by Metal off screen and shown as a fresh image per frame, not through a Metal layer"
author: Egor
date: 2026-11-29
branch: preview-hover-match
cost: { minutes: 1, tokens: 8314 }
id: l-69ab8c95
scope: repo
status: active
replaces: l-1dd6e2e6
src: agent
---

## Decided
- The loupe shader renders into an offscreen texture. After a synchronous GPU wait (about 0.03 ms), the pixels are copied into a new immutable CGImage, which becomes the plain layer's contents in the same transaction as the loupe move and guides. The first loupe frame now blocks for 2-3.6 ms instead of 86-96 ms, and it is no longer dropped. Claude, Fable and Codex converged on this.
- The overlay window does not set acceptsMouseMovedEvents. Its tracking area already delivers mouseMoved, so every move used to redraw twice.

## Tried and ruled out
- A pool of reused IOSurfaces: IOSurfaceIsInUse is no fence for a transaction still in flight, so a reused surface could tear.
- A GPU completion handler: it would publish the loupe a run-loop turn after the guides. Worth revisiting only if the rim goes above 5 ms.
- CAMetalDisplayLink: it uses the same swap queue, so the startup wait stays.
- Starting the frame grab at the hotkey, before the overlays are built: the frame still came at 68 ms (47-66 before). Reverted.

## Watch out
- The rim images must carry the colour space the frame was actually uploaded in (it can be the sRGB fallback).

In the code: LoupeGlassRenderer.draw, CaptureOverlayWindow init.

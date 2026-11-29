---
title: "The loupe is drawn by Metal off screen and shown as a fresh image per frame, not through a Metal layer"
author: Egor
date: 2026-11-29
branch: preview-hover-match
cost: { minutes: 25, tokens: 116821 }
id: l-1dd6e2e6
scope: repo
status: active
src: agent
---

## Decided
- The loupe shader renders into an offscreen texture. After the GPU finishes (synchronous wait, about 0.03 ms of GPU time), the pixels are copied into a new immutable CGImage. That image becomes the plain layer's contents in the same transaction as the loupe move, the pointer and the guides. The first loupe frame now blocks the main thread for 2-3.6 ms instead of 86-96 ms, and it is no longer dropped.
- The frame grab starts the moment the hotkey fires, while the overlays are still being built, whenever the cached shareable-content list already contains Klipp.
- The overlay window does not set acceptsMouseMovedEvents. Its tracking area already delivers mouseMoved, and the window delivered each move a second time, so every move redrew everything twice.
- This was agreed by three reviewers (Claude, Fable, Codex) after the owner asked them to converge.

## Tried and ruled out
- A pool of reused IOSurfaces as contents: IOSurfaceIsInUse is not a fence for a transaction that is still in flight, so a reused surface could tear. A fresh image costs about 225 KB per move and has no lifetime question.
- A GPU completion handler instead of the synchronous wait: it would publish the loupe one run-loop turn after the guides and delay the first frame. It is worth revisiting only if the rim time goes above 5 ms.
- CAMetalDisplayLink: it still uses the same CAMetalLayer swap queue, so it does not fix the startup wait.

## Watch out
- The rim images must carry the colour space the frame was actually uploaded in, which can be the sRGB fallback. Otherwise the loupe colours drift from the frozen layer around it.

In the code: LoupeGlassRenderer.draw (offscreen target, getBytes, CGImage with premultipliedFirst | byteOrder32Little), CaptureController.start (grabsNow), CaptureOverlayWindow init.

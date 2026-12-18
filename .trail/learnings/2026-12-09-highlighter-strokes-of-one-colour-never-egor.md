---
title: "Highlighter strokes of one colour never darken where they cross, and all highlights lie under the other shapes"
author: Egor
date: 2026-12-09
branch: main
cost: { minutes: 11, tokens: 259282 }
id: l-a05f4d57
scope: repo
status: active
src: agent
touches:
  - KlippCore/Annotation/AnnotationRenderer.swift
  - Klipp/Editor/CanvasView.swift
  - KlippCore/Annotation/Annotation.swift
  - KlippTests/AnnotationTests.swift
  - Klipp/Hotkey/HotkeyController.swift
  - Klipp/Hotkey/HotkeyEventTap.swift
  - Klipp/Hotkey/CarbonHotkey.swift
---

## Decided
Owner 2026-12-09: crossing one highlighter line over another must not show the overlap. All marker strokes of one colour are drawn opaque into one transparency layer that is laid down at 0.4 alpha, so a crossing looks exactly like a single stroke for any colour. Different colours still mix. Because one layer cannot sit at several places in the z-order, the owner chose to draw all highlights under every other shape (after spotlights): arrows, text and outlines are never tinted, a solid hide fill covers them.
Owner 2026-12-10: the area shortcut went dead with no error. Cause: Chrome held Secure Event Input; while any app holds it, macOS passes no key events to event taps, so Klipp's HID tap stays enabled with an idle thread and its callback is simply never called. Carbon RegisterEventHotKey is not affected (Apple TN2150; ghostty discussion 14232). Owner approved keeping Carbon registrations alongside the tap so the shortcut survives Secure Input; pending a live check of who gets Cmd+Shift+5 then, since the macOS screenshot-panel shortcut (symbolic hotkey 184) is enabled on this Mac and the HID tap is what normally beats it.

## Tried and ruled out
- Per-stroke alpha (the old way): crossing gives 1-0.6^2 = 0.64, visibly darker.
- Multiply blend like Flameshot (multiply + 0.35 per stroke, still darkens) or ksnip (multiply, opaque colour: invisible only for pure yellow, darkens other colours; also vanishes on dark screenshots).
- tldraw's two passes (0.82 underlay under all shapes + 0.35 overlay): overlap is faint but still there.
- Group placed at the z-position of the colour's last stroke: owner declined, an old stroke could jump above an arrow drawn after it.
- A hung tap or main thread: `sample` showed both idle in mach_msg; CGGetEventTapList showed the tap enabled.
- Accessibility lost after reinstall: the same process fired the hotkey hours after the install.

## Watch out
Canvas draw and flatten must both go through drawMarkers and skip markers in the per-shape loop, or markers get drawn twice.

In the code: AnnotationRenderer.drawMarkers (KlippCore/Annotation/AnnotationRenderer.swift), Annotation.isMarker, CanvasView.draw; tests in KlippTests/AnnotationTests.swift (Highlighter section).
- Diagnose with `ioreg -l -w 0 | grep kCGSSessionSecureInputPID` (the pid holding it) and the Klipp log: no "hotkey fired" lines while keys are pressed.
- Synthetic keys cannot test this; only real presses by the owner do.
- Reports suggest Option/Shift-only Carbon shortcuts may also be dropped under Secure Input; Cmd/Ctrl ones work.

In the code: Klipp/Hotkey/HotkeyController.swift (applyMode unregisters Carbon when the tap starts), Klipp/Hotkey/HotkeyEventTap.swift, Klipp/Hotkey/CarbonHotkey.swift. Bead klipp-8fd.

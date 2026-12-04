---
title: "When the signing certificate is revoked, pin the new one by its hash, keeping the same certificate name"
author: Egor
date: 2026-12-04
branch: main
cost: { minutes: 19, tokens: 222949 }
id: l-650c188f
scope: repo
status: active
src: agent
touches:
  - Klipp/Capture/CaptureController.swift
  - project.yml
  - Klipp/Hotkey/HotkeyController.swift
  - Klipp/Hotkey/HotkeyEventTap.swift
  - Klipp/Capture/ScreenGrabber.swift
---

## Decided
- The build signs with one certificate pinned by its SHA-1 hash. When Apple revokes that certificate, the build fails at signing before compiling ("Signing certificate is invalid ... may have been revoked"). The fix the owner chose (2026-12-04): pin the hash of the valid Apple Development certificate that has the same name.
- The same name matters: the installed app's designated requirement checks the leaf certificate's common name, so Accessibility and Screen Recording grants survive the switch.
- To time a hotkey press from the key event, read the event's raw timestamp as mach_absolute_time ticks and convert with mach_timebase_info; take the other end of the interval from mach_absolute_time too.

## Tried and ruled out
- Pinning by certificate name instead of hash: the keychain still holds several revoked certificates with the same name, so the choice could be ambiguous until they are deleted. Not taken.
- NSEvent(cgEvent:).timestamp: it reads the ticks as nanoseconds, so on Apple silicon (24 MHz timebase) the time ran at 1/41.67 of real time and key-to-tap came out as about 1.58 billion ms. Measured 2026-12-04 over three presses: the error grew by 0.976 of the real interval each time.

## Watch out
- `security find-identity -v -p codesigning` marks revoked ones with CSSMERR_TP_CERT_REVOKED; pick the one without it.

In the code: project.yml CODE_SIGN_IDENTITY (with CODE_SIGN_STYLE Manual, DEVELOPMENT_TEAM). Check the requirement with `codesign -d -r- /Applications/Klipp.app`.
- Apple documents CGEventTimestamp as nanoseconds; on Intel ticks are nanoseconds, so the bug only shows on Apple silicon.

In the code: Klipp/Hotkey/HotkeyEventTap.swift machSeconds(_:), used in handle(type:event:) and in HotkeyController.fire.

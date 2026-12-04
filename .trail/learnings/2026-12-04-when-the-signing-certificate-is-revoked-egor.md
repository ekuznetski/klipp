---
title: "When the signing certificate is revoked, pin the new one by its hash, keeping the same certificate name"
author: Egor
date: 2026-12-04
branch: main
cost: { minutes: 13, tokens: 72798 }
id: l-650c188f
scope: repo
status: active
src: agent
touches:
  - Klipp/Capture/CaptureController.swift
  - project.yml
---

## Decided
- The build signs with one certificate pinned by its SHA-1 hash. When Apple revokes that certificate, the build fails at signing before compiling ("Signing certificate is invalid ... may have been revoked"). The fix the owner chose (2026-12-04): pin the hash of the valid Apple Development certificate that has the same name.
- The same name matters: the installed app's designated requirement checks the leaf certificate's common name, so Accessibility and Screen Recording grants survive the switch.

## Tried and ruled out
- Pinning by certificate name instead of hash: the keychain still holds several revoked certificates with the same name, so the choice could be ambiguous until they are deleted. Not taken.

## Watch out
- `security find-identity -v -p codesigning` marks revoked ones with CSSMERR_TP_CERT_REVOKED; pick the one without it.

In the code: project.yml CODE_SIGN_IDENTITY (with CODE_SIGN_STYLE Manual, DEVELOPMENT_TEAM). Check the requirement with `codesign -d -r- /Applications/Klipp.app`.

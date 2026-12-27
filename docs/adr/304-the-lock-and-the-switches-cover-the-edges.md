---
title: "ADR-304: The lock and the privacy switches also cover the edges"
type: adr
status: accepted
date: 2026-12-27
tags: [adr, privacy, security, swift]
description: "Accepted 2026-12-27. A locked window takes no request from outside until it is unlocked, logos and news pictures follow the prices switch and carry no cookies, and a redirect never crosses between this Mac and the network."
aliases: [adr-304, requests of a locked window]
related_code:
  [
    "apps/native/Sources/VisionNativeCore/Navigation/NativeShellModel.swift",
    "apps/native/Sources/VisionNativeCore/Settings/NetworkPolicy.swift",
    "apps/native/Sources/VisionBackend/HTTP/ProviderFetcher.swift",
    "apps/native/Sources/VisionBackend/HTTP/UrlSafety.swift",
    "apps/native/Sources/VisionNativeCore/Backup/BackupFiles.swift",
    "apps/native/VisionNative/SettingsWindowController.swift",
  ]
---

# ADR-304 · The lock and the privacy switches also cover the edges

## Status

Accepted. Swift app only. Extends [[docs/adr/271-privacy-settings-network-policy|ADR-271]] and
[[docs/adr/285-hidden-balances-and-app-lock|ADR-285]].

## Date

2026-12-27

## Context

A review of the Swift app found requests that went around both decisions:

- The lock stopped menu commands and keys. A file opened from Finder or Open Recent, a link, a
  Spotlight result, a service and a shortcut still moved the hidden window to another page, and a
  settings window built while the lock was up showed its section.
- "Prices and research" off stopped prices, but not logos and news pictures. Their addresses name the
  holdings or the news the user reads. The shared URL session also kept the cookies of those hosts.
- The privacy settings judge the address that is asked for. A server on this Mac could answer a
  question for the AI with a redirect to another computer, and the request would follow with its body.

## Decision

- **A locked window takes no request from outside.** Requests wait in the intent queue and run after
  the unlock. Open Recent lists nothing, and a settings window that is built stays hidden.
- **Logos and news pictures need "Prices and research".** Their session, which the update check
  shares, sends and stores no cookies and no sign-ins.
- **A redirect never crosses between loopback and any other address.** The redirect itself is then
  the answer, which the caller reports as a failure.
- **Custom price addresses**: a dotted address with a leading zero (`0177.0.0.1`, which the system may
  read as 127.0.0.1), multicast and reserved addresses, and NAT64 and 6to4 addresses that carry a
  private IPv4 address are refused. An answer is cut off at 5 MB while it arrives.
- **Backup work folders** in the temporary folder hold an unencrypted copy of the database. A launch
  removes those that a crash or a forced quit left more than an hour ago.

## Consequences

A shortcut that opens a page or a form succeeds while Vision is locked, and its page appears after
the unlock. Work that finishes while the window is locked can still open a sheet over the lock
screen; no such sheet that shows an amount is known.

An Ollama server on this Mac that only redirects to another computer stops working. Set `OLLAMA_URL`
to that computer instead, which "Use AI on this Mac only" can then refuse.

See [[docs/features/settings]] and [[docs/security/input-validation]].

---
title: "ADR-285: Hidden balances and an app lock"
type: adr
status: accepted
date: 2026-12-22
tags: [adr, privacy, security, swift]
description: Mask money amounts in the formatter and lock the window with Touch ID; no capture protection.
related_code: ["apps/native/Sources/VisionNativeCore/Settings/BalancePrivacy.swift", "apps/native/Sources/VisionNativeCore/Settings/AppLock.swift", "apps/native/VisionNative/AppLockController.swift"]
---

# ADR-285 · Hidden balances and an app lock

## Status

Accepted. Swift app only.

## Context

[[docs/adr/271-privacy-settings-network-policy]] covers what leaves the Mac. Nothing covered what
another person in the room, or at the unattended Mac, can see.

## Decision

**Hide balances** (`hideBalances`, View › Hide Balances, ⇧⌘H) replaces every money amount with dots.
The mask sits in the money formatters of `VisionFormat`, so new screens get it without extra code.
Amounts drawn without a currency use `BalancePrivacy.amount`. Analysis results mask every number,
because a result column can hold any amount. Exchange rates, market quotes, the palette calculator
and the format preview stay readable. Edit fields, exported files, percentages, unit counts, chart shapes and the
text of AI answers are not masked; the setting's description says so.

**Lock Vision** (`appLock`: off, at launch, or also after 1, 5 or 15 idle minutes) covers the window
and hides the views under it, including from accessibility clients. It locks at launch, when the Mac
sleeps, when its screen locks and when another user takes over. `LAContext` opens it with Touch ID or
the Mac password. While locked, menu commands and keys other than Quit, Hide, Minimize and Close do
nothing. The mode is copied to `settings.json`, so a launch is locked before the database opens.

**Screen-capture protection is not built.** `NSWindow.SharingType.none` is a legacy constant that
recent macOS versions no longer apply to ScreenCaptureKit captures, and the app requires macOS 26.
A switch that does not protect would mislead. Hiding balances before sharing the screen does work.

## Consequences

The lock is a screen, not encryption. A person who can read the user's files can still read the
database; FileVault covers that case. Changing `settings.json` by hand can also skip the lock at
launch. A Mac without a password has nothing to ask for, so there the lock opens at once.

The mask is one switch for the process. Reading it is observed, so a view
that draws an amount redraws when it changes.
Tests use a task-local override instead of the switch.

See [[docs/features/settings]].

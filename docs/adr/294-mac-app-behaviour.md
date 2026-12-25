---
title: "ADR-294: The Swift app behaves like a Mac app"
type: adr
status: accepted
date: 2026-12-23
tags: [adr, macos, appkit, swift, app-intents, spotlight, notifications, menus, settings]
description: System menus, alerts, Undo, a Settings window and a window toolbar replace the ported web and Electron parts; Shortcuts, Spotlight, reminders, Services and a menu bar icon are added.
related_code: ["apps/native/Sources/VisionNativeCore/Shell/ApplicationMenu.swift", "apps/native/VisionNative/MenuBuilder.swift", "apps/native/VisionNative/ShellController+System.swift", "apps/native/VisionNative/VisionIntents.swift", "apps/native/VisionNative/SettingsWindowController.swift", "apps/native/VisionNative/SystemNotifier.swift", "apps/native/VisionNative/SpotlightIndexer.swift", "apps/native/VisionNative/MenuBarItemController.swift"]
---

# ADR-294 · The Swift app behaves like a Mac app

## Status

Accepted. Swift app only.

## Context

The Swift port copied the Electron shell and the web controls one to one, because parity was the goal
([[docs/adr/269-restart-swift-port]]). The port is complete, and Electron is deprecated
([[docs/adr/272-swift-app-drops-bun]]). An audit counted no use of Undo, Shortcuts, Spotlight,
Services, sharing, document types, a window toolbar or audio graphs, and found menus, pop-ups,
tooltips and alerts that were drawn by the app.

## Decision

**What macOS offers is used, not redrawn.** Menus, pop-up buttons, help tags, alerts and the
Settings window are the system's. Vision's look stays where it is Vision's: serif headings, colours,
cards, glass panels, form dialogs and side panels.

**Menu bar.** `ApplicationMenu` is still a value that tests can read. It lists every page, Back and
Forward, Find, Open and Open Recent, a Transaction menu for the selection, and the standard Edit
items. `ApplicationMenu.state(of:in:)` dims, ticks and renames items when a menu opens. Titles use
Apple's own Dutch terms.

**Undo.** Changes that a notice offered to undo are also on the window's `UndoManager`, so ⌘Z and
the menu's "Undo Change Category" work. `WindowUndoHistory` runs one step at a time. So are an
added or copied transaction, a transfer, and the saved forms of a category, payee, account and planned
payment. Undo never deletes a new transaction that was edited, split or given a file since, and new
loan terms are not a step because the server rebuilds the installments.

**Files.** The app declares CSV, Excel and Vision backup documents. Finder, the Dock, File › Open and
a drop on the window share one path (`OpenedFileKind`). Nothing is imported or restored before the
user confirms it on its page. Attachments can be dropped, pasted, dragged out, shared and scanned
with an iPhone. Tables copy as tab-separated text and charts copy as pictures.

**Settings is a window of its own.** It is not part of the page history. A `?settings=` link opens
the window and leaves the page alone.

**Shortcuts and Siri** (`VisionIntents`) can open a page, start a transaction, search
transactions, read an account balance, hide or show balances and back up. They run in the app, wait
until it is ready, and refuse while Vision is locked.

**Spotlight** finds accounts, payees and categories by name. It is off by default (`spotlightIndex`),
never holds an amount, and its index is deleted when the switch goes off.

**Payment reminders** (`paymentReminders`, the day before by default) are local notifications planned
45 days ahead, so they appear while Vision is closed. They name no payee while the app lock is on and
no amount while balances are hidden, because a notification shows on a locked screen. The "Vision is
running" and "Vision has been stopped" notices are gone.

**Menu bar icon and login item.** Both are off by default. The icon's menu lists what is due this
week (`menuBarItem`). Opening at login is the system's own record (`SMAppService`), so it is not
stored in Vision's settings.

**A Focus can hide the balances.** Vision's filter in System Settings › Focus draws every amount as
dots while that Focus is on, for a presentation or a shared screen. The saved setting does not change,
so the end of the Focus gives back what the user had, and View › Hide Balances still wins.

**The page on screen is a user activity** for Siri and Quick Note links. Handoff, search and public
indexing are off, so it stays on this Mac.

**Hardened runtime is on.** It was off for the bundled PostgreSQL, which is gone. Xcode leaves it off
for ad-hoc signatures.

## Consequences

Everything stays on the Mac: Spotlight's index, notifications, shortcuts and the user activity are
local, so [[docs/adr/271-privacy-settings-network-policy]] is unchanged.

A drawn alert could hold any view; a system alert holds a title, a text and buttons. Questions that
need a field stay form dialogs.

macOS draws file panels and the Services menu in the language the app started with. After a language
change in Settings they follow at the next start.

Widgets and Control Center controls are not built. They run in a separate sandboxed extension that
needs a shared container, and an ad-hoc signed build cannot have one without asking the user for
access each time.

See [[docs/architecture/native-app]] and [[docs/features/settings]].

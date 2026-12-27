---
title: "ADR-296: Screens follow the database"
type: adr
status: accepted
date: 2026-12-23
tags: [adr, swift, architecture, cache-invalidation, transactions]
description: The database reports which data a write changed, one table says which screen shows which data, and one user action is one database transaction.
related_code: ["apps/native/Sources/VisionNativeCore/Runtime/DataChanges.swift", "apps/native/Sources/VisionBackend/Database/WrittenData.swift", "apps/native/Sources/VisionBackend/Persistence/SQLiteConnection.swift", "apps/native/Sources/VisionBackend/Database/BackendDatabase.swift", "apps/native/Sources/VisionNativeCore/Navigation/ShellDataFollower.swift", "apps/native/Sources/VisionNativeCore/Screens/Shared/ScreenRead.swift", "apps/native/Sources/VisionNativeCore/Navigation/NativeShellModel.swift", "apps/native/Sources/VisionBackend/Services/BackendTransactionsService.swift", "apps/native/Sources/VisionBackend/Services/BackendPortfolioService.swift", "apps/native/Sources/VisionBackend/Services/BackendAccountsService.swift"]
---

# ADR-296 · Screens follow the database

## Status

Accepted. Swift app only.

## Context

The port kept two habits of a web client that talks to a remote server.

**Screens guessed what a write changed.** Every screen model caches its answers, for 30 seconds to 5
minutes. After a write, the model that wrote called `invalidate()` on the other models it knew of.
These lists were copied from the query keys of the React app and were incomplete:

- A new, changed or deleted transaction did not reach the Accounts totals and holdings, which stayed
  as they were for up to 2 minutes.
- A planned payment did not reach the upcoming-payments banner or the upcoming list on Home, for up
  to 5 minutes.
- Work without a screen told nobody: prices and rates stored after launch, and transfers paired
  after a save, showed only after the user left the screen and came back once the cache had expired.

Even a complete list would not have been enough. More than 20 models each had their own copy of
"one request at a time, reused while fresh", and in eight of them an answer that was read before a change
and arrived after it counted as fresh. The upcoming-payments banner, for example, is read at launch
while the database is still being updated, and then kept that answer for 5 minutes.

**Screens put one action together from several requests.** The Add transaction sheet recorded a
transfer as two payees, two transactions and a link. When a step failed it deleted what it had
created, and it ignored a failure of that delete. A new holding with a first purchase, and a balance
reading with its reconciliation, worked the same way. If the app quit or a clean-up failed halfway,
half a transfer or an empty holding stayed.

The app and its database are now one process, so neither is needed.

## Decision

1. **The database reports what changed.** SQLite names every table a statement may write while it
   compiles that statement, triggers and foreign-key actions included. `SQLiteConnection` keeps those
   names with the cached statement and collects them when the statement changed a row. After each
   body, `BackendDatabase` records the matching `DataArea`s in `DataChanges`. An area is a part of
   the data that changes as one, such as the ledger, the accounts or the planned payments.
2. **One table maps tables to areas.** `WrittenData.swift` gives every table an area, or names it as
   not observed with the reason. A test holds this against the migrated schema, so a migration that
   adds a table must decide.
3. **One table maps screens to areas.** `NativeShellModel.areas(shownBy:)` says what each screen
   shows. When the user opens another screen, `markStale` drops the cached answers of every model
   that shows something that changed during the visit. A model no longer calls another model after a
   write.
4. **An answer is fresh only when nothing changed since its read began.** `ScreenRead` holds this
   rule once: one read of a key at a time, its answer reused for a lifetime, and `expire()` during a
   read makes everyone who waits for that read, and the next visit, read again. The models with an
   abandoned-request token (Home, Statistics, Tax, Portfolio) drop the older read instead, also when
   a new one is forced.
5. **The screen in front follows work behind it.** Background work runs with
   `DataChanges.behindTheScreen` set. When it changed what the screen in front shows, that screen is
   read again: after 2 seconds of quiet, at most 10 seconds after the first change, and at most once
   in 20 seconds. A screen reads its own writes back itself, as before. A screen with unsaved work is
   left alone.
6. **One action is one transaction.** A save that touches several records is one operation of a
   backend service and one database transaction: `createTransfer`, `portfolioCreateInvestment` with
   its first purchase, and `reconcile` with its reading. A screen model does not undo a save by
   deleting its parts.

## Consequences

- A new write needs no invalidation code. A new screen adds one line to `areas(shownBy:)`.
- A rolled-back write is reported as well, because SQLite counts its rows. The cost is one extra read
  of a screen.
- Reports are per area, not per record, so a change to one transaction drops the cached answers of
  every screen that shows the ledger. They are read from a local database when their screen opens.
- `user_settings` is not observed. The settings model already tells the shell which setting changed,
  and most settings do not change what a screen reads.
- A refused first purchase now says "Couldn't create the investment", because nothing was saved.

## Rejected alternatives

- **`sqlite3_update_hook`.** SQLite does not call it for a DELETE without WHERE or for rows replaced by
  ON CONFLICT REPLACE, and it runs once for every changed row.
- **Complete the hand-written lists.** They were wrong because a writer has to know every reader. The
  next screen would break them again.
- **Shorter cache times.** Every visit would read more, and the screen in front would still not follow
  background work.
- **Read the open screen again after every write.** The screen that wrote has already read its answer
  back, so this would double the reads of every save.

## Related

- [[docs/adr/275-de-website-the-native-app|ADR-275: De-website the native app]]
- [[docs/adr/286-one-path-through-the-native-backend|ADR-286: One path through the native backend]]
- [[docs/architecture/native-app|Native app architecture]]
- [[docs/adr/index|All ADRs]]

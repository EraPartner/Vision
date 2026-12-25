---
title: "ADR-293: An import flushes the disk once"
type: adr
status: accepted
date: 2026-12-24
tags: [adr, architecture, swift, backend, performance, sqlite, durability, import, adr-263, adr-270]
description: "Accepted 2026-12-24. The Swift backend commits an import step by step but flushes the disk once at its end: SQLiteConnection.flushingOnce runs the work under synchronous = NORMAL and ends with one commit under FULL, before the request is answered. After a power cut in the middle the file is sound and holds the first commits of the import. Every other write still flushes at its commit."
aliases: [adr-293, flushingOnce, one flush per import]
related_code:
  [
    "apps/native/Sources/VisionBackend/Persistence/SQLiteConnection.swift",
    "apps/native/Sources/VisionBackend/Database/BackendDatabase.swift",
    "apps/native/Sources/VisionBackend/Areas/ImportUploads.swift",
    "apps/native/Sources/VisionBackend/Areas/ImportCommit.swift",
    "apps/native/Sources/VisionBackend/Areas/ImportBatches.swift",
    "apps/native/Sources/VisionBackend/Areas/PortfolioImportUploads.swift",
  ]
---

# ADR-293: An import flushes the disk once

## Status

Accepted. Narrows the connection settings of
[[docs/adr/263-sqlite-replaces-postgresql|ADR-263]] and
[[docs/adr/270-swift-backend-in-process|ADR-270]] for the Swift backend, which stay as they are for
every other write.

## Date

2026-12-24

## Context

Every connection runs with `synchronous = FULL` and `fullfsync = ON`: each commit asks the disk to
write out its own cache, and waits. For a single edit that is one flush.

An import commits many times. It stages 500 rows per transaction and commits 1,000, and each step
also marks the batch. SQLite also copies the log into the file after every 1,000 pages (4 MB), which
flushes up to three times. On Linux, `strace` counted 99 flushes for a file of 8,000 rows: 69 while
it was staged and matched, 30 while it was committed. A flush is slow on a Mac: one published
measurement, on an M1 MacBook Air, gives about 46 per second
([source](https://mjtsai.com/blog/2022/02/17/apple-ssd-benchmarks-and-f_fullsync)). It was not
measured for Vision on a Mac.

The steps must stay separate commits: a failed step leaves the batch with its error, and a retry
goes on from the rows already committed.

## Decision

1. `SQLiteConnection.flushingOnce` runs a piece of work under `synchronous = NORMAL`. It then sets
   `FULL` again, whether the work ended or threw, and commits one unchanged page. That commit
   flushes the write-ahead log, and with it every commit of the work. While the work runs, SQLite
   copies the log into the file after 10,000 pages (40 MB) instead of 1,000.
2. The bank import, its commit after a review and the portfolio import run inside it. The request is
   answered after the flush. A rollback does not: it deletes attachment files, so its commit has to
   be on the disk first.
3. Inside a transaction `flushingOnce` only runs the work: there is one commit anyway.
4. A piece of work may use it only when the state after each of its commits is one the app already
   handles after a crash. Everything else keeps one flush per commit.

## Consequences

- The same file takes 9 flushes instead of 99 (4 and 5), counted the same way.
- An answered request is on the disk, as before.
- A power cut in the middle of an import may lose its newest steps. In WAL mode `NORMAL` keeps the
  file consistent ([SQLite](https://www.sqlite.org/pragma.html#pragma_synchronous)), and the log
  is read up to its last whole commit. The file then holds the first commits of the import, which
  is what a power cut a little sooner leaves today. A crash of the app alone loses nothing.
- The log file can grow to about 40 MB during an import, and keeps its size until the app closes the
  database.
- Progress shown during an import can run ahead of what a power cut would keep.

## Related

- [[docs/adr/263-sqlite-replaces-postgresql|ADR-263]]
- [[docs/adr/270-swift-backend-in-process|ADR-270]]
- [[docs/adr/index|All ADRs]]

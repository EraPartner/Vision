---
title: "ADR-273: The Swift backend ports the Bun response caches over a write stamp"
type: adr
status: accepted
date: 2026-12-06
tags:
  [
    adr,
    architecture,
    swift,
    backend,
    performance,
    caching,
    staleness,
    adr-270,
    adr-272,
  ]
description: "Accepted 2026-12-06. The Swift backend ports the in-memory response caches the TypeScript backend kept but the Swift port had left out because there was no response plane to cache: the /api/info figure caches, the statistics pivots, the investments list and bulk caches, the recurring-pattern and category-outlier detector memos, and the month forecast's payload memo. An entry answers only while its TTL is unexpired and the write stamp (the single connection's identity plus sqlite3_total_changes) is unchanged, so the single serialized connection replaces both the TypeScript mutation funnels' synchronous clears and its in-flight deduplication."
aliases: [adr-273, response caches, write stamp, ttl caches, payload memo]
related_code:
  [
    "apps/native/Sources/VisionBackend/HTTP/ResponseMemo.swift",
    "apps/native/Sources/VisionBackend/Database/BackendDatabase.swift",
    "apps/native/Sources/VisionBackend/Persistence/SQLiteConnection.swift",
    "apps/native/Sources/VisionBackend/Areas/InfoFigures.swift",
    "apps/native/Sources/VisionBackend/Areas/Aggregations.swift",
    "apps/native/Sources/VisionBackend/Areas/AggregationPivots.swift",
    "apps/native/Sources/VisionBackend/Areas/Investments.swift",
    "apps/native/Sources/VisionBackend/Areas/Info.swift",
    "apps/native/Sources/VisionBackend/Areas/Insights.swift",
    "apps/native/Sources/VisionBackend/Areas/ForecastRoutes.swift",
    "apps/native/Sources/VisionBackend/Forecast/CashflowForecastRoutes.swift",
  ]
---

# ADR-273: The Swift backend ports the Bun response caches over a write stamp

## Status

Accepted on 2026-12-06, for the second performance phase of the Swift backend
([[docs/adr/270-swift-backend-in-process|ADR-270]], [[docs/adr/272-swift-app-drops-bun|ADR-272]]).

## Date

2026-12-06

## Context

The TypeScript backend keeps in-memory response caches that ADR-270 decision 4 did not port,
because at that decision's date the Swift backend had no response plane to cache: the `/api/info`
figure caches of `services/info/cache.ts` (net worth and performance 5 minutes, portfolio summary
and bank balances 1 minute, the statistics pivots' 5-minute safety net, 100 entries each, with
in-flight deduplication), the investments list and bulk 60-second caches of `investmentService.ts`,
the recurring-pattern and category-outlier detectors' 3-minute memos, and the month forecast's
input-keyed payload memo (the simulation and backtest cost about a second of CPU). ADR-272 made the
Swift backend the app's only backend, so the original non-port reasons expired: every request these
caches served in Bun now lands on the Swift request path and recomputes.

The TypeScript caches invalidate two ways: the mutation funnels call synchronous clears
(`invalidatePortfolioCaches`, `invalidateStatisticsCaches`, `clearInvestmentsCaches`), and
`revalidateAgainstExternalWrites` compares `PRAGMA data_version` for writers outside the process.
Neither mechanism exists in the Swift backend: it owns one connection, every write runs through it,
and `data_version` does not change for a process's own writes.

## Decision

1. **The caches port, with the same TTLs, keys and entry limits as the TypeScript's.** One
   `BackendResponseCaches` instance per `InProcessBackend.live` holds the ten caches; each is a
   keyed `ResponseMemo` (a `Mutex`-guarded map of entries, at most 100, insertion-order eviction).
   The forecast payload memo keeps its 8-entry limit and no TTL; the detector memos stay
   single-entry and TTL-only (3 minutes), exactly as eventually consistent as the TypeScript's.
2. **A hit needs the TTL unexpired and the write stamp unchanged.** The stamp is the serving
   connection's `ObjectIdentifier` plus `sqlite3_total_changes`: every data write through the
   backend's single connection bumps the count, and a reopen (`suspend`, or `resume` onto another
   file) swaps the identity, so a stamped entry can only be served while no write and no reopen
   happened since it was filled. This is the single connection's replacement for the TypeScript
   mutation funnels' synchronous clears, and it is strictly conservative: it invalidates on every
   write, not only the funnels', so a hit is never staler than the TypeScript's cache was.
3. **The actor replaces the in-flight deduplication.** A handler runs wholly inside
   `BackendDatabase.run`, one handler at a time, so a miss is computed exactly once and a
   concurrent request serializes behind it and hits the stored entry; the TypeScript's per-entry
   in-flight promise has no Swift counterpart to build. `requireData` and `keepPreviousData` are
   likewise single-flight artifacts and do not port: a successful Swift loader always answers with a
   value, and a concurrent miss cannot observe a refresh in progress.
4. **The forecast payload memo skips only the simulation, and the database cache write still
   runs.** As in Bun, a memo hit reuses the payload built from the same inputs (the memo key covers
   the loaded history, the actuals, the exclusions, the MC parameters and the accuracy rows), then
   still upserts `cashflow_forecast_mc`, whose `computed_at` the TypeScript kept fresh this way.
   The route's `meta.source` stays `live` on a memo hit, as in Bun.
5. **The clock is the backend's wall clock, so a corpus replay freezes the TTLs.** A parity replay
   answers from entries that never expire, and the write stamp keeps it byte-identical to a fresh
   recompute: every replayed write bumps the stamp, so the next read recomputes. The corpus
   therefore passes unchanged, which is the acceptance gate for this port.

## Consequences

- The `/api/info` reads, the statistics pivots, the investments list and bulk reads, the recurring
  and outlier detectors and a repeated month forecast stop recomputing on identical requests; the
  five statistics pivots keep their exact per-date FX semantics (the memoization is same-inputs,
  same-output, never a month-grain pre-aggregation).
- Staleness windows are at most the TypeScript's (the TTLs are unchanged), and in practice shorter:
  any write through the backend clears the stamped caches immediately. The two detector memos are
  TTL-only, so a dismissal may answer from up to 3 minutes stale detector output, exactly the
  eventually consistent window the TypeScript shipped.
- Cached answers pin the `computedAt` of the statistics pivots' and aggregations' `meta` for the
  entry's lifetime, as the TypeScript's cached envelopes did.
- No writes, timers or background work were added, and the change stamp is one `sqlite3_total_changes`
  read per cached route call.

## Related

- [[docs/adr/270-swift-backend-in-process|ADR-270]]
- [[docs/adr/272-swift-app-drops-bun|ADR-272]]
- [[docs/adr/index|All ADRs]]

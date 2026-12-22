---
title: "ADR-282: The response-cache write stamp ignores materialized-view refreshes"
type: adr
status: accepted
date: 2026-12-22
tags: [adr, architecture, swift, backend, performance, caching, staleness, adr-273]
description: "Accepted 2026-12-22. The write stamp of the Swift backend's response caches (ADR-273) no longer counts the rows a materialized-view refresh rewrites. The refresh runs seconds after a write and restates rows the source write already changed, so counting it dropped every cached response a second time. A handler that reads a materialized view must not cache its answer under the stamp."
aliases: [adr-282, write stamp derived tables, sourceChanges]
related_code:
  [
    "apps/native/Sources/VisionBackend/Persistence/SQLiteConnection.swift",
    "apps/native/Sources/VisionBackend/Database/BackendDatabase.swift",
    "apps/native/Sources/VisionBackend/Areas/MaterializedViews.swift",
  ]
---

# ADR-282: The response-cache write stamp ignores materialized-view refreshes

## Status

Accepted. Amends decision 2 of [[docs/adr/273-swift-backend-response-caches|ADR-273]], which stays
accepted otherwise.

## Date

2026-12-22

## Context

ADR-273 serves a cached response only while the connection's `sqlite3_total_changes` has not
moved. After a write that affects the dashboard aggregates, `MaterializedViewRefresher` waits a few
seconds and rewrites `mv_monthly_summary` and `mv_category_totals`. That rewrite also moves
`sqlite3_total_changes`. The caches were therefore dropped twice per write: once by the write, which is
needed, and once by the refresh, after the open screen had already filled them again.

The refresh changes no source row. No handler that caches under the stamp reads the two tables: only
the monthly aggregation does, and it does not cache.

## Decision

1. The stamp counts `SQLiteConnection.sourceChanges`: `sqlite3_total_changes` minus the rows written
   inside `rebuildingDerivedTables`.
2. Only `MaterializedViewRefresher.refresh` runs inside `rebuildingDerivedTables`. It may hold only
   statements that rewrite derived tables.
3. A handler that reads a materialized view must not cache its answer under the stamp.

## Consequences

- A cached response survives the refresh that follows a write. Every other write still drops it at
  once, so no response is staler than before.
- `SQLiteConnection.totalChanges` keeps its meaning for other callers.
- `MaterializedViewTests.aRefreshKeepsTheWriteStamp` checks both directions: a refresh leaves the
  stamp, a source write moves it.

## Related

- [[docs/adr/273-swift-backend-response-caches|ADR-273]]
- [[docs/adr/index|All ADRs]]

---
title: "ADR-297: Totals come from the ledger"
type: adr
status: accepted
date: 2026-12-23
tags: [adr, swift, architecture, aggregation, cache-invalidation, performance]
description: The Swift backend neither fills nor reads the two summary tables that replaced the materialized views, and a stored forecast is dropped with the write that outdates it.
related_code: ["apps/native/Sources/VisionBackend/Areas/AggregationMonthly.swift", "apps/native/Sources/VisionBackend/Database/WrittenData.swift", "apps/native/Sources/VisionBackend/Database/BackendDatabase.swift", "apps/native/Sources/VisionBackend/Areas/TransferReconciliation.swift", "apps/native/Sources/VisionBackend/Startup/WarmupTasks.swift", "apps/native/Sources/VisionBackend/Startup/BackgroundWork.swift"]
---

# ADR-297 · Totals come from the ledger

## Status

Accepted. Swift app only. Supersedes [[docs/adr/282-response-cache-stamp-skips-derived-tables|ADR-282]]
and, for the Swift app, [[docs/adr/005-materialized-views|ADR-005]]. The TypeScript backend is
unchanged.

## Context

Three answers were computed ahead and stored in the database: the monthly totals
(`mv_monthly_summary`), the category totals (`mv_category_totals`) and the cash-flow forecasts
(`cashflow_forecast_mc`, `cashflow_forecast_mc_rolling`). The Swift port copied how the TypeScript
backend keeps them up to date: each write path asks for a refresh, which runs 5 to 10 seconds after
the last write for the totals, and 1 second after it for the forecasts.

- **Home showed old totals.** It reads its months again right after a write, so it got the totals from
  before the write and kept them for as long as its answers count as fresh.
- **Write paths were missing.** A portfolio import that adds cash rows never asked for a refresh of
  the totals. A changed planned payment, exchange rate, recipient or category never dropped a stored
  forecast, which then stayed for up to 6 hours.
- **The work was wasted.** Nothing in the Swift app reads the category totals. The refresh reads the
  whole ledger twice and rewrites both tables, after every burst of writes and at every launch, and
  the launch waited for it.

The summary tables were made for a server that read a large PostgreSQL database over a socket. Only
one question used them: the last six months without filters. Every other period, filter or currency
is computed from the ledger already.

## Decision

1. **The totals are read from the ledger.** `AggregationsArea.monthlySummaryData` has one path. The
   Swift backend does not fill, index or read the summary tables. `MaterializedViewRefresher`, its
   call sites and the warmup steps are gone, and the launch does not wait for background work.
2. **The tables stay in the schema.** Dropping them needs a migration and a backup for no gain, and
   the frozen Electron app still uses them. The database editor keeps them read-only.
3. **The connection drops a stored forecast.** `StoredForecasts` in `WrittenData.swift` names the
   forecast tables and the tables they are computed from. After a body that wrote one of those,
   `BackendDatabase` empties them, before it tells the screens what changed. No write path has to
   remember it.
4. **The write stamp counts every write again.** Nothing rebuilds a derived table, so the exception
   of ADR-282 is gone.

An answer that costs too much to compute on each read is kept in memory under the write stamp
([[docs/adr/273-swift-backend-response-caches|ADR-273]]), which cannot outlive the data.

## Consequences

- A write costs less: no refresh follows it. What stays is the pairing of transfers.
- Six months of totals over 60,000 transactions took 0.05 to 0.09 s in a debug build on Linux, which
  is what each first read after a write now costs instead of the table read.
- The recorded chains `viewsPrepare` and `views` of the warmup corpus, and the `prepare` operations of
  the startup corpus, are not replayed.
- The answers still carry the TypeScript's `mv` or `live` label and `refreshScheduled` flag, because
  the recorded answers do. No screen reads them.

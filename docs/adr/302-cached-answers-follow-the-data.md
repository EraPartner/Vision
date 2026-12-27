---
title: "ADR-302: Cached answers follow the data and the day"
type: adr
status: accepted
date: 2026-12-27
tags: [adr, swift, backend, performance, caching, forecast]
description: "Accepted 2026-12-27. A cached answer of the Swift backend stays until data changes or a new day starts. What the forecast and the insights digest keep for themselves no longer drops it, the TypeScript time limits are gone, and the rolling forecast is kept in memory only."
aliases: [adr-302, answer stamp]
related_code:
  [
    "apps/native/Sources/VisionBackend/HTTP/ResponseMemo.swift",
    "apps/native/Sources/VisionBackend/Database/BackendDatabase.swift",
    "apps/native/Sources/VisionBackend/Database/WrittenData.swift",
    "apps/native/Sources/VisionBackend/Persistence/SQLiteConnection.swift",
    "apps/native/Sources/VisionBackend/Forecast/CashflowForecastRoutes.swift",
  ]
---

# ADR-302: Cached answers follow the data and the day

## Status

Accepted. Supersedes decisions 1 and 2 of [[docs/adr/273-swift-backend-response-caches|ADR-273]].
Swift app only.

## Date

2026-12-27

## Context

ADR-273 copied the response caches of the TypeScript backend with their time limits of 1 to 5
minutes, and added a stamp: the connection and SQLite's count of changed rows.

- The time limits guard against a write that the cache missed. In the Swift app every write goes
  through the one stamped connection, so a limit only makes the app calculate the same answer again.
  The one thing the stamp did not cover is a new day.
- The count includes rows that no answer is made from. A new forecast stores its accuracy, and the
  insights digest stores its count each time. Both dropped every cached answer.
- The rolling forecast was also stored in `cashflow_forecast_mc_rolling`. Its 165 KB of JSON was put
  in canonical form and then checked against that form.

Measured on Linux in a ledger of 27,076 transactions: net worth takes 0.3 ms from the cache and
64 ms after a digest. Storing the rolling forecast took 35 of its 72 ms, and the stored copy
answered in 27 ms.

## Decision

1. **The stamp counts statements that change data.** `SQLiteConnection.answerChanges` rises with
   every statement that changes a row, unless it writes only `KeptAnswers.tables`:
   the stored forecasts and their accuracy, the cash projections and the digest's state. No answer
   cached under the stamp may read those tables. It also rises with a rollback, because an answer
   read before it may rest on rows that are gone.
2. **The stamp holds the day** in the app's time zone, since many answers count from today.
3. **Answers under the stamp have no time limit.** The recurring-pattern and category-outlier
   detectors do not follow writes, as before, and keep their 3 minutes.
4. **The rolling forecast is kept in memory only.** Its simulation has a memory cache that covers
   all inputs (ADR-273). The table stays, so there is no migration; rows from before are deleted with
   the next change of the ledger (ADR-297). The month forecast keeps its stored copy, which the
   nightly job prepares.

## Consequences

- Opening Home, Accounts, Investments or Statistics again shows the same figures without calculating
  them again, also after the forecast or the digest ran.
- `computedAt` in an answer is the time it was calculated. It can now be hours ago on the same day.
- A new table that holds only the backend's own results belongs in `KeptAnswers.tables`. Leaving it out
  is safe and only costs speed.
- A cached answer that reads the clock more finely than the day, or anything outside the database,
  needs its own key or time limit.
- The first rolling forecast after the app starts is always calculated.

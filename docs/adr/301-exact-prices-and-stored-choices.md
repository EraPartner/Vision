---
title: "ADR-301: Exact prices and stored choices"
type: adr
status: accepted
date: 2026-12-26
tags: [adr, sqlite, migration, portfolio, transactions, planned-payments, swift]
description: "Accepted 2026-12-26. Migration 0008 lets a price have 12 decimals and stores five things the app could not remember: no category as a choice, loan installments that were skipped, a sale that ended a holding, income in the snapshots, and the import that made a holding."
aliases: [adr-301, migration 0008, vision_price]
related_code:
  [
    "db/migrations/0008_exact_prices_and_choices.sql",
    "apps/native/Sources/VisionBackend/Persistence/NumericSQLFunctions.swift",
    "apps/native/Sources/VisionBackend/Areas/Transactions.swift",
    "apps/native/Sources/VisionBackend/Areas/Planned.swift",
    "apps/native/Sources/VisionBackend/Portfolio/PortfolioCore.swift",
    "apps/native/Sources/VisionBackend/Areas/PortfolioImportBatches.swift",
  ]
---

# ADR-301: Exact prices and stored choices

## Status

Accepted. Swift app only: the TypeScript backend is deprecated (ADR-272) and does not use the new
columns.

## Date

2026-12-26

## Context

The bug sweep of December 2026 left findings that no code change alone could fix, because the
database had no place for the answer.

- Prices had 6 decimals. A coin at EUR 0.0000035 was stored as 0.000004, 14 % too high.
- "No category" on a payment to a payee with a default category came back as that default.
- A loan whose date was moved past installments came back to them after its last one.
- A bond, savings account or property without units that was sold for less than it cost kept the
  rest as value. Nothing said that the sale was the last one.
- The return formulas of [[docs/adr/300-returns-that-follow-the-money|ADR-300]] need the income and
  costs up to each day.
- Undoing a broker import left the holding that its review had made.

## Decision

Migration 0008:

1. `investments.current_price`, `asset_price_history.close_price`, `watchlist.target_price` and
   `watchlist.added_price` become `DECIMAL_TEXT(24,12)`. Their check accepts the canonical text of
   6 or of 12 decimals. `vision_price` writes 12 decimals only for a price below 1 that 6 decimals
   cannot hold, so all other prices look as before. The three tables are rebuilt with their columns
   in the same order; every row is copied as it is. A trade keeps the 6 decimals of
   `price_per_unit`, because its amount and units are exact. When they cannot give that price
   within 0.01 %, the trade names none.
2. `transactions.category_is_none`: the user chose "no category". The payee's default then no longer
   applies, in lists, totals, filters, statistics and reports. A new payment without a category still
   gets the default.
3. `planned_transactions.loan_installments_before`: installments that count as paid without a linked
   payment.
4. `portfolio_transactions.closes_position`: a sale without units that ended the holding. What it
   brought less than the money put in is a realised loss.
5. `portfolio_performance_snapshots.net_income`: income less costs since the first day.
6. `investments.created_by_import_batch_id`: the broker import whose review made the holding. Undoing
   the import deletes the holding when it has no other trade, transfer, adjustment, research link or
   document, no other import uses it, and the user filled in nothing on it. Holdings from before the
   migration have no import noted and stay.

## Backup and rollback

The migration runner writes a verified copy of the file before it applies anything
([[docs/adr/263-sqlite-replaces-postgresql|ADR-263]]), and applies the migration in one transaction
with a foreign key check. The down migration gives the schema of 0007 again. It rounds prices to 6
decimals and forgets the new choices. `BugSweepOpenQuestionsTests.theMigrationKeepsEveryRow` runs
both ways on a filled database and compares every row, the copy and the schema.

## Consequences

- The next price refresh stores the exact quotes; old rounded quotes in the history stay as they are.
- An older version of the app refuses the file, as after every migration.

## Related

- [[docs/reference/data-model|Data model]]
- [[docs/reference/sqlite-sql-dialect|SQLite SQL dialect]]
- [[docs/adr/index|All ADRs]]

---
title: Backend Architecture
type: architecture
status: active
description: "Node.js backend architecture and diagrams. Phase 3: infoRepository split into 7 domain-specific sub-modules. Phase 9: Decimal.js enforcement on all monetary paths. Phase E: Forecast cache materialization with 6-hour TTL and nightly job. May 2026: Transaction tags as orthogonal dimension (ADR-052). June 2026: Route→service boundary enforced (ADR-067, 14 new thin seams); global API rate limiter + trusted-proxy XFF + VISION_DEV fail-safe (ADR security); mv_recipient_monthly dropped (ADR-068); @vision/shared-utils package + banker's rounding canonical (ADR-069). September 2026: transaction ownership uses the ADR-088 Account entity and canonical account_id foreign keys."
date: 2026-12-23
last_modified: 2026-12-23
tags: [architecture, backend, uml, plantuml, phase-3, phase-6, phase-9, phase-e, decimal, money, precision, caching, materialization, nightly-job, startup, dependency-ordering, db-polling, graceful-shutdown, signal-handling, offline-resilience, network-reachability, tags, tagging, orthogonal-dimension, route-service-boundary, thin-seams, global-rate-limiter, trusted-proxies, vision-dev, mv-recipient-monthly-drop, shared-utils, banker-rounding]
aliases: [backend architecture, node architecture, server design]
---

# Backend Architecture

> [!warning] Archived code
> This page describes the Electron and TypeScript app, which is archived in Git history
> ([[docs/adr/287-archive-the-javascript-code|ADR-287]]). Its paths and commands do not exist in
> the current tree. The app in this repository is the Swift app:
> [[docs/architecture/native-app|Vision Native App Architecture]].

This document contains UML diagrams for the Node.js backend application.

> **Note**: These diagrams are generated from the codebase and should be regenerated when significant changes are made.

## Portfolio Upload Boundary

The portfolio router uses `lib/portfolioUpload.ts` for CSV, detailed Saxo XLSX and IBKR funding
XLS/XLSX uploads. Workbook preflight (`assertPortfolioUploadSupported` in
`services/portfolioImportPipeline/uploadSupport.ts`) validates archive bounds and joined
accounting detail before batch creation or SSE headers. Maintained statements stage first, then `portfolioImportReconciliationService.ts` builds
one reviewed source/history plan; `portfolioImportCrossFormat.ts` pairs rows that another export
of the same broker history records, so a Saxo CSV and XLSX or an IBKR CSV and funding workbook
import without double counting. `portfolioImportCommitService.ts` locks the scope and applies
adoption, canonical rows, and custody events atomically. Immutable receipt repositories retain
before/after financial images. The separate duplicate-repair service retains both manual/imported
images plus original staging/batch counters; since ADR-236 it only restores repairs applied
earlier. Custody
repositories store dated gross units and asset fees.
`portfolioAssetAdjustmentService.ts` adds immutable dated yield reversals/asset fees with original
lot allocation receipts and restrictive links to yield evidence. `portfolioHistoryWriteService.ts`
serializes manual mutations against trade, custody, and adjustment tables.
Public XML reference upload/application is unavailable. Previously retained original-document
proof remains read-only for strict historical matching, repeat and rollback checks.
The shared `portfolioCustody.ts` replay carries original acquisition lots and purchase FX into
summaries and snapshots. Budgeting uploads retain their CSV boundary. See
[[docs/features/portfolio-import]], [[docs/api/portfolio-imports]], and
[[docs/adr/177-reviewed-history-reconciliation-and-custody-ledger]] for contracts and recovery.

Kinesis fiat and IBKR deposits and withdrawals commit as ordinary brokerage cash through the
pipeline commit. A zero yield-basis Kinesis distribution commits its literal income through
`portfolioIncomeRecognitionRepository.ts` (`insertIncludedInUnitsIncome`) with the
`included_in_units` role beside its zero-basis units; shared portfolio math and reports expose it
as `totalInKindIncome`, separate from ordinary income and gains. `portfolioImportLegacyReceipts.ts`
and the duplicate-repair service only restore receipts written before
[[docs/adr/236-simplify-portfolio-import-reconciliation|ADR-236]], which removed the bounded cash
and income scopes and their proof services. See
[[docs/adr/188-proved-in-kind-income-recognition|ADR-188]] and [[docs/reference/data-model]].

![[docs/diagrams/backend-api-layer.puml]]

![[docs/diagrams/backend-service-layer.puml]]

![[docs/diagrams/backend-repository-layer.puml]]

![[docs/diagrams/backend-domain-model.puml]]

![[docs/diagrams/backend-database-schema.puml]]

![[docs/diagrams/system-architecture.puml]]

## Startup Sequence Ordering (Fixed 2026-04-25; Backend DB Polling 2026-04-27)

### Database Connection

The backend opens one SQLite file in-process, so it has no database server to wait for
([[docs/adr/263-sqlite-replaces-postgresql|ADR-263]]). `apps/node-backend/src/main.ts` first runs
`runMigrations()` on the file named by `VISION_DATABASE_PATH`. It then calls `checkConnection()`
once, which runs `SELECT 1` on the reader connection. If that fails, the backend stops with
`Failed to open the database at <path>`. The readiness poll of the PostgreSQL build (40 attempts
with exponential backoff) was removed.

### Initialization Dependency Chain

Once the database is open, initialization respects dependency ordering to prevent cache and snapshot jobs from running before FX data is populated:

1. **Database migrations** — `runMigrations()` applies pending `db/migrations/` files in-process
   in one `BEGIN IMMEDIATE` transaction and records each one with its SHA-256 in
   `vision_migrations`. Before it changes a database that holds data, it writes a `VACUUM INTO`
   copy to `pre-migration-backups/` next to the database file. It refuses a database that has
   tables but no ledger, a migration this build does not know, or a changed checksum, and leaves
   the database unchanged. See [[docs/guides/migrations|Database Migration Guide]],
   [[docs/adr/222-typescript-migrations-kysely-baseline|ADR-222]] and
   [[docs/adr/263-sqlite-replaces-postgresql|ADR-263]].
2. **Database open** — one `checkConnection()` call on the reader connection.
3. **Summary-table warmup** — after Express starts listening, fill the two summary tables
   (`mv_monthly_summary`, `mv_category_totals`) if they are empty, make sure their unique indexes
   exist, and refresh them. Each phase has its own boot trace mark; failures degrade
   `/health/detailed` and reads fall back to live SQL.
4. **Network reachability check** — Single `isInternetReachable()` call via [[apps/node-backend/src/lib/network.ts]]
   - Sends nothing ([[docs/adr/271-privacy-settings-network-policy|ADR-271]]): false in offline mode, otherwise true when a network interface has a routable (not link-local) address
   - If offline: skips all external data fetches; snapshots/info use DB/cache only
   - If online: proceeds with external warmups, each gated by its Settings › Privacy source switch and `priceRefresh`
5. **Exchange rate cache warmup** — `warmExchangeRateCache()` (online only; captured as promise)
6. **Portfolio historical FX backfill** — `backfillPortfolioHistoricalRates()` (online only; captured as promise). Cache backfill includes source-provenance records, but canonical rate stamping only updates rows without an import batch, source hash or duplicate fingerprint. Selection and locked update both check those guards to preserve immutable reconciliation after-images.
7. **Snapshot computation** — `computeAndStoreSnapshots` waits via `Promise.all([exchangeRateWarmPromise, fxBackfillPromise])` before proceeding
8. **Live price refresh** — Investment prices refreshed after snapshots (online only)
9. **Info caches** — `warmInfoCaches` runs after snapshot completion

**Prior issue (2026-04-25):** FX cache and backfill were fire-and-forget, causing snapshot/cache work to run before historical FX was available, producing "Historical FX missing" warnings during startup.

**Offline resilience (2026-05-03):** When the host has no internet connectivity, external data fetches (ECB rates, Yahoo quotes, Kinesis trendlines, historical backfills) would each burn 5–15 seconds on per-call timeouts before falling back to cached/DB data, delaying readiness and flooding logs with warnings. The reachability probe detects this early and skips these fetches entirely; the app reaches `/health/detailed` ready status ~15 seconds sooner when offline. Graceful degradation fallbacks remain intact: snapshots compute from stale/empty FX rows, info caches use existing DB data, and portfolio endpoints serve cached historical prices.

## Network Reachability Module (2026-05-03)

New module: [[apps/node-backend/src/lib/network.ts]] — detects internet connectivity at startup and during scheduled tasks.

> [!note] Changed by [[docs/adr/271-privacy-settings-network-policy|ADR-271]] (2026-11-26)
> The TCP probe to 1.1.1.1 is gone. `isInternetReachable()` reads offline mode from
> [[apps/node-backend/src/lib/networkPolicy.ts]] and checks for a routable interface address;
> it takes no options. The block below describes the 2026-05-03 probe.

**Usage in startup/warmup.ts:**

- **Startup check**: `const online = await isInternetReachable()` gates all external fetches
- **Scheduled 12h FX refresh**: skips itself when offline; FX and inflation each also need their source switch
- **Scheduled hourly quote refresh**: skips itself when offline, when market data is off, or when `priceRefresh` is `manual`; with `daily` it runs the `price_refresh` daily job

**Implementation:**

```javascript
isInternetReachable({
  force?: boolean,      // Bypass cache and probe immediately
  host?: string,        // Probe target (default 1.1.1.1)
  port?: number,        // Probe port (default 443)
  timeoutMs?: number    // Probe timeout in ms (default 1500)
}): Promise<boolean>
```

- TCP connection attempt to public host within timeout
- **Caching**: Result cached for 30s (reduces probe load during rapid startup calls)
- **Concurrent deduplication**: Multiple callers share in-flight promise to avoid redundant probes
- **Force refresh**: `force: true` bypasses cache, used by scheduled intervals to detect connectivity changes over time

**Fallback behavior when offline:**

All external APIs fall back to cached or database data:

- **Exchange rates**: In-memory cache (24h TTL) + stored database rates; a currency without a
  stored rate is reported as unconverted, never converted at a constant ([[docs/adr/216-server-owned-domain-calculations|ADR-216]])
- **Investment prices**: Cached current prices + historical DB → fallback to previous close
- **Portfolio snapshots**: Computed from existing FX rows (may be stale)
- **Info endpoints**: Aggregated from database only, no external calls

Users see no errors; data is simply older.

## Process Crash Handlers (2026-05-29)

`apps/node-backend/src/main.ts` registers process-level handlers for unhandled async and synchronous
errors. Previously only `SIGINT` and `SIGTERM` were caught, so failures could exit without a useful
structured trace.

```javascript
process.on("unhandledRejection", (reason, promise) => {
  logger.error({ reason, requestId: reason?.requestId }, "Unhandled rejection");
  process.exit(1);
});

process.on("uncaughtException", (err) => {
  logger.error({ err, stack: err.stack }, "Uncaught exception");
  process.exit(1);
});
```

**Behavior:**

- Both handlers log via the structured logger (message + stack + `requestId` when attached to the error object) before exiting non-zero.
- Non-zero exit lets the owning Electron runtime or process supervisor apply its restart policy.
- The structured entry is captured in native backend logs and the admin observability hub.

## Graceful Shutdown (2026-04-29)

SIGTERM handler in `apps/node-backend/src/main.ts` clears all background timers to enable clean process exit:

1. **Three background intervals** — cleared via `clearInterval()`:
   - `exchangeRateRefreshInterval` (existing; clears hourly FX refresh)
   - `quotesRefreshInterval` (added 2026-04-29; clears hourly active-holding quotes refresh)
   - `cashflowForecastRefreshInterval` (added 2026-04-29; clears 24h cashflow forecast refresh)

2. **Debounced aggregation refresh** — cleared via `cancelPendingAggregationRefresh()` from [[apps/node-backend/src/services/aggregationRefresh.ts]]:
   - All `setTimeout` calls in aggregationRefresh are `.unref()`-ed (added 2026-04-29) so they don't block exit
   - Pending debounce timer explicitly cancelled on shutdown

**Outcome:** SIGTERM causes clean shutdown within ~1s even with pending background work. No "process still running after 10s" warnings or orphaned Bun processes.

## Monetary Precision (Phase 9)

All repositories and services handling monetary values enforce [[docs/adr/021-decimal-arithmetic-for-monetary-values|Decimal.js precision]] to eliminate IEEE 754 floating-point drift. When reading NUMERIC/DECIMAL columns from the database, all values are wrapped with `toNumber(toDecimal(value))` at the repository layer. This ensures precise monetary calculations across splits, aggregations, currency conversions, and portfolio valuations.

## Domain Model

The core entities and their relationships.

```plantuml
@startuml
!theme plain
skinparam linetype ortho
skinparam nodesep 50
skinparam ranksep 80

package "Core Entities" {
  class Transaction {
    +id: integer
    +date: date
    +amount: numeric(15,2)
    +currency: varchar(3)
    +balance: numeric(15,2)
    +memo: text
    +comment: text
    +account_id: integer <<FK>>
    +recipient_id: integer <<FK>>
    +recipient_bank_account_id: integer <<FK>>
    +category_id: integer <<FK>>
    +is_active: boolean
  }

  class Account {
    +id: integer
    +name: text
    +display_name: text
    +currency: varchar(3)
    +is_active: boolean
    +closed_at: timestamptz
  }

  class Recipient {
    +id: integer
    +name: text
    +normalized_name: text
    +default_category_id: integer <<FK>>
    +primary_recipient_id: integer <<FK>>
    +notes: text
    +is_active: boolean
  }

  class Category {
    +id: integer
    +general: text
    +detail: text
    +description: text
    +is_active: boolean
  }

  class RecipientBankAccount {
    +id: integer
    +recipient_id: integer <<FK>>
    +account_number: varchar(34)
    +bank_name: text
    +is_primary: boolean
    +is_active: boolean
  }

  class PlannedTransaction {
    +id: integer
    +planned_date: date
    +amount: numeric(15,2)
    +account_id: integer <<FK>>
    +recipient_id: integer <<FK>>
    +category_id: integer <<FK>>
    +is_recurring: boolean
    +recurrence_pattern: text
    +is_loan: boolean
    +is_executed: boolean
    +is_active: boolean
  }

  class PlannedTransactionExecution {
    +id: integer
    +planned_transaction_id: integer <<FK>>
    +executed_transaction_id: integer <<FK>>
    +execution_date: date
  }

  class PlannedTransactionLoanSchedule {
    +id: integer
    +planned_transaction_id: integer <<FK>>
    +installment_number: integer
    +due_date: date
    +payment_amount: numeric(15,2)
    +principal_amount: numeric(15,2)
    +interest_amount: numeric(15,2)
    +remaining_principal: numeric(15,2)
  }
}

package "Investment & Portfolio" {
  class Investment {
    +id: integer
    +name: varchar(200)
    +symbol: varchar(20)
    +asset_class: asset_class
    +currency: varchar(10)
    +current_price: numeric(18,6)
    +is_active: boolean
  }

  class PortfolioTransaction {
    +id: integer
    +investment_id: integer <<FK>>
    +type: portfolio_txn_type
    +date: date
    +amount: numeric(18,4)
    +units: numeric(18,8)
    +fx_rate_to_eur: numeric(20,10)
  }

  class Watchlist {
    +id: integer
    +name: varchar(200)
    +symbol: varchar(20)
    +asset_class: asset_class
    +target_price: numeric(18,6)
  }
}

package "Supporting Entities" {
  class ExchangeRate {
    +id: integer
    +currency_code: varchar(3)
    +rate_to_eur: numeric(20,10)
    +rate_date: date
    +is_latest: boolean
  }

  class UserSetting {
    +key: text
    +value: jsonb
  }

  class SavedChart {
    +id: integer
    +name: text
    +chart_type: text
    +category_ids: integer[]
  }
}

' Relationships
Recipient "1" --> "0..1" Recipient : primary_recipient_id
Recipient "1" --> "0..1" Category : default_category_id
Recipient "1" *-- "*" RecipientBankAccount
Recipient "1" *-- "*" Transaction

Category "1" <-- "*" Transaction
Category "1" <-- "*" PlannedTransaction
Category "1" <-- "*" Recipient

Transaction "1" --> "0..1" RecipientBankAccount
Transaction "*" --> "0..1" Account : account_id

PlannedTransaction "1" --> "0..1" Recipient
PlannedTransaction "1" --> "0..1" Category
PlannedTransaction "*" --> "0..1" Account : account_id
PlannedTransaction "1" *-- "*" PlannedTransactionExecution
PlannedTransaction "1" *-- "*" PlannedTransactionLoanSchedule
PlannedTransactionExecution "1" --> "0..1" Transaction : executed_transaction_id

Investment "1" *-- "*" PortfolioTransaction

@enduml
```

Source diagram: [[docs/diagrams/backend-api-layer.puml]]

### Tags (May 2026)

Transactions and planned transactions support orthogonal freeform tagging via a second classification dimension (see [[docs/adr/052-transaction-tags-orthogonal-dimension|ADR-052]]). Three new entities:

| Entity                  | Purpose                                                                      |
| ----------------------- | ---------------------------------------------------------------------------- |
| `Tag`                   | Global tag registry: `id`, `slug` (unique), `color`, `is_active`, timestamps |
| `TransactionTag`        | Junction: `(transaction_id, tag_id)` composite PK, CASCADE on delete         |
| `PlannedTransactionTag` | Junction for planned transactions, same structure                            |

Slugs are globally unique (not partial-on-active) so junction rows survive soft-delete and reactivation. Read path uses batched second query after main transaction fetch. Filter semantics: OR (transaction matches if it has _any_ selected tags). Bulk-tag endpoint operates in single DB transaction for all-or-nothing atomicity. Planned transaction tags are inherited by executed copies inside the same transaction block.

## Repository Layer

Data access layer showing repositories and their dependencies.

```plantuml
@startuml
!theme plain
skinparam linetype ortho
skinparam nodesep 40
skinparam ranksep 60

package "Database" {
  class "db.ts (Kysely, ADR-226)" as DB {
    +db
    +checkedRows(schema, builder)
    +checkedRow(schema, builder)
  }
  class "connection.ts" as Conn {
    +query(sql, params)
    +withTransaction(fn)
  }
  DB --> Conn : compiled SQL via query()
}

package "Repositories" {
  class TransactionRepository {
    +getAll(opts)
    +getCount(opts)
    +getAllWithCount(opts)
    +getById(id)
    +create(data)
    +update(id, fields)
  }

  class RecipientRepository {
    +getAll(opts)
    +getById(id)
    +createOrGet(data)
    +update(id, fields)
    +flagAliasesOf(primaryId, aliasIds)
    +repointGrandchildAliases(primaryId, aliasIds)
  }

  class CategoryRepository {
    +getAll(opts)
    +getById(id)
    +createOrGet(data)
    +update(id, fields)
  }

  class PlannedTransactionRepository {
    +getAll(opts)
    +getById(id)
    +create(data)
    +update(id, fields)
    +addExecution(id, txId, date)
  }

  class InvestmentRepository {
    +getAll(opts)
    +getById(id)
    +create(data)
    +update(id, fields)
  }

  class PortfolioTransactionRepository {
    +getAll(opts)
    +getByInvestment(investmentId)
    +create(data)
  }

  class WatchlistRepository
  class RecipientBankAccountRepository
  class SplitRepository
  class SettingsRepository
  class SavedChartsRepository
  class RawTransactionRepository

  package "infoRepository (Phase 3: Composite)" {
    class InfoBarrel {
      +export all sub-repos
      +clearMvCache()
    }
    class StatisticsRepo {
      +getStatistics()
      +getCategoryBreakdown()
      +getBanks()
    }
    class MonthlyRepo {
      +getMonthlyFinancialSummary()
      +getAverageVsCurrentSpending()
      +getCashflowComparison()
    }
    class BanksRepo {
      +getBankBalances()
    }
    class NetWorthRepo {
      +getNetWorthFromSnapshots()
    }
    class PlannedRepo {
      +getPlannedExpensesNextMonth()
    }
    class RecipientsRepo {
      +getRecipientInsights()
    }
    class Helpers {
      +mvCache
      +buildMonthlySummary()
      +batchConvertGroupsWithHistoricalRateFallback()
    }
  }
}

' Relationships
DB <.. TransactionRepository
DB <.. RecipientRepository
DB <.. CategoryRepository
DB <.. PlannedTransactionRepository
DB <.. InvestmentRepository
DB <.. PortfolioTransactionRepository
DB <.. StatisticsRepo
DB <.. MonthlyRepo
DB <.. BanksRepo
DB <.. NetWorthRepo
DB <.. PlannedRepo
DB <.. RecipientsRepo

InfoBarrel <.. StatisticsRepo
InfoBarrel <.. MonthlyRepo
InfoBarrel <.. BanksRepo
InfoBarrel <.. NetWorthRepo
InfoBarrel <.. PlannedRepo
InfoBarrel <.. RecipientsRepo
InfoBarrel <.. Helpers

StatisticsRepo <.. Helpers
MonthlyRepo <.. Helpers
BanksRepo <.. Helpers
NetWorthRepo <.. Helpers
PlannedRepo <.. Helpers
RecipientsRepo <.. Helpers

@enduml
```

**Phase 3 Refactoring Note (2026-04-23):**

- Original `infoRepository.ts` monolith (1445 lines) was split into 7 domain-specific sub-modules
- Barrel re-export in main `infoRepository.ts` (37 lines) maintains backward compatibility
- All 9 consumer files import unchanged; internal organization is transparent to callers
- Repository-specific cache, aggregation, category, and FX helpers in `infoRepositoryHelpers.ts` reduce duplication across the sub-modules. Generic UTC keys live in `lib/dateKeys.ts`; money rounding stays in `lib/money.ts`; the shared needle algorithm lives in `lib/calculations/valueSpikeSanitizer.ts`; and `lib/calculations/netWorthSanitizer.ts` is the net-worth-specific recomputation wrapper.

## Service Layer

Business logic services and their interactions.

```plantuml
@startuml
!theme plain
skinparam linetype ortho
skinparam nodesep 40
skinparam ranksep 50

package "Import Services" {
  class ImportService {
    +importCSV(filePath, bankName, config)
  }

  class DataImportService
  class StreamingImportService
  class RawTransactionImportService
}

package "Business Logic Services" {
  class RecurringDetectionService {
    +detectRecurring()
  }

  class RecurrenceService {
    +generateOccurrences(startDate, pattern, endDate)
    +getNextOccurrence(date, pattern)
  }

  class LoanRepaymentService {
    +calculateAmortizationSchedule(principal, rate, months)
    +calculateMonthlyPayment(principal, rate, months)
  }

  class DeduplicationService {
    +isDuplicateByFields(date, amount, recipient, memo)
  }
}

package "External Services" {
  class CurrencyConversionService {
    +convert(amount, from, to)
    +getExchangeRate(from, to)
  }

  class PriceProviderService {
    +fetchPrice(provider, symbol)
    +updateInvestmentPrices()
    +sanitizePersistedKinesisHistory()
  }

  class BelgianInflationService {
    +getMonthlyRates(startMonth, endMonth)
    +refreshFromStatbel()
  }

  class PortfolioPerformanceSnapshotService {
    +computeAndStoreSnapshots(currency)
    +getSnapshots(startDate, endDate, currency)
  }

  class BankAdapters {
    +createAdapter(bankName, config)
  }
}

package "Supporting Services" {
  class TextNormalization {
    +normalizeForMatching(text)
  }

  class RecipientMergeService {
    +mergeRecipients(primaryId, aliasIds)
  }

  class RecipientNormalizationService {
    +findBestRecipientMatches(names, opts)
  }

  class IBANService {
    +validate(iban)
  }

  class MaterializedViewService {
    +refreshMaterializedViews()
  }
}

ImportService --> BankAdapters
ImportService --> DeduplicationService

@enduml
```

## Utility Libraries

### SSE Writer (Phase 3.2)

**File:** [[apps/node-backend/src/lib/sse.ts]]

Backpressure-aware Server-Sent Events utilities for streaming responses (AI chat, CSV import).

**Exports:**

| Export                      | Purpose                                                                                                                                                                     |
| --------------------------- | --------------------------------------------------------------------------------------------------------------------------------------------------------------------------- |
| `drainIfNeeded(res)`        | Returns resolved promise immediately if `res.writableNeedDrain` is false; otherwise awaits `res.once('drain', ...)` to pause writes until buffer drains                     |
| `createSseWriter(req, res)` | Factory returning `{ closed, write(event, data), end() }`. `write()` is async and calls `drainIfNeeded()` after each frame to propagate backpressure into the caller's loop |

**Why it matters:**
Without backpressure, streaming a large number of events (or import progress frames) faster than a slow client can consume them causes unbounded TCP buffer growth and memory exhaustion. The `drainIfNeeded()` pattern pauses the server loop whenever Node.js signals that its internal write buffer is full, giving the kernel and network time to drain before the next write.

**Usage in routes:** Both `POST /api/ai/chat/stream` and `POST /api/import/csv/stream` now use `createSseWriter()` to manage client lifecycle (track disconnects) and provide backpressure-aware `write()` callbacks.

---

## Aggregation Calculation Layer (Phase 2)

Pure computation modules for transaction aggregations, organized under `services/calculations/aggregation/`.

**Envelope Standard:**

All aggregation endpoints return:

```json
{
  "data": { /* calculation-specific result */ },
  "meta": {
    "source": "mv" | "live",
    "computedAt": "ISO 8601 timestamp"
  }
}
```

**Source Heuristic:**

- `'mv'` — Unfiltered request served from a summary table (fast, stale)
- `'live'` — Exclusions force dynamic transaction scan (slower, current)

**Modules:**

| Module                | Function                                                                                   | Endpoint                            |
| --------------------- | ------------------------------------------------------------------------------------------ | ----------------------------------- |
| `_envelope.ts`        | `buildEnvelope(data, { source, computedAt })`                                              | All endpoints                       |
| `monthly.ts`          | `computeMonthlySummary({ targetCurrency, excludedCategoryIds, excludedRecipientIds })`     | `/monthly-summary`                  |
| `category.ts`         | `computeCategoryBreakdown({ targetCurrency })`                                             | `/category-breakdown`               |
| `recipient.ts`        | `computeRecipientInsights({ targetCurrency })`                                             | `/recipient-insights`               |
| `cashflow.ts`         | `computeCashflowComparison({ targetCurrency, excludedCategoryIds, excludedRecipientIds })` | `/cashflow-comparison`              |
| `averageVsCurrent.ts` | `computeAverageVsCurrent({ targetCurrency })`                                              | `/average-vs-current` (always live) |
| `bankBalances.ts`     | `computeBankBalances({ targetCurrency })`                                                  | `/bank-balances`                    |

**Repository Integration:**

- `getMonthlyFinancialSummary()` now accepts 3rd positional parameter `excludedRecipientIds` (defaults `[]`)
- `getCashflowComparison()` already carries both exclusion lists
- Other reads use existing repository interfaces; no breaking changes

**Contract Tests:**

- `apps/node-backend/tests/services/aggregationCalcs.test.ts` — 13 tests covering envelope shape, argument forwarding, and source heuristic

Source code: [[apps/node-backend/src/services/calculations/aggregation]]

---

## API Layer

Express routes and their connections to repositories and services.

```plantuml
@startuml
!theme plain
skinparam linetype ortho
skinparam nodesep 30
skinparam ranksep 50

package "Express App" {
  class Main
}

package "Routes" {
  class TransactionsRouter
  class CategoriesRouter
  class RecipientsRouter
  class PlannedTransactionsRouter
  class InvestmentsRouter
  class ImportRouter
  class SettingsRouter
  class WatchlistRouter
  class SavedChartsRouter
  class SplitsRouter
  class MarketLookupRouter
  class AggregationsRouter
  class InfoRouter
  class AdminRouter
}

package "Repositories" {
  class TR
  class CR
  class RR
  class PTR
  class IR
}

Main --> TransactionsRouter
Main --> CategoriesRouter
Main --> RecipientsRouter
Main --> PlannedTransactionsRouter
Main --> InvestmentsRouter
Main --> ImportRouter
Main --> SettingsRouter
Main --> AggregationsRouter

TransactionsRouter --> TR
CategoriesRouter --> CR
RecipientsRouter --> RR
PlannedTransactionsRouter --> PTR
InvestmentsRouter --> IR

@enduml
```

Recent update note (2026-04-10):

The global destination Host guard runs immediately after request ID assignment, before parsers,
health checks, and every route. It accepts only `localhost`, `127.0.0.1` and `::1` with the backend
port. Startup refuses a non-loopback bind, the backend sends no CORS headers, and the `/api` CSRF
guard is a separate check ([[docs/adr/233-loopback-only-backend|ADR-233]]). See
[[docs/security/data-protection#Loopback-only boundary: bind gate, Host guard and CSRF guard (2026-10-20)|Data Protection]]
and [[docs/guides/deployment#Network boundary|Deployment]].

- Optional admin bearer-auth middleware was added in main app wiring (`ADMIN_AUTH_TOKEN`). It was removed on 2026-10-20 by [[docs/adr/233-loopback-only-backend|ADR-233]]; admin routes rely on the loopback-only boundary.
- `POST /api/info/refresh-views` now uses `adminRateLimiter` for additional protection of expensive refresh operations ([[apps/node-backend/src/routes/info.ts]]).
- Error responses for selected admin/import/transaction paths are now sanitized to avoid leaking internal exception details ([[apps/node-backend/src/routes/admin.ts]], [[apps/node-backend/src/routes/importRoutes.ts]], [[apps/node-backend/src/routes/transactions.ts]]).
- Settings route validation paths are now regression-covered for single-key and bulk upsert constraints (max key length, required `value`, `dashboard_settings` exclusion validation, DELETE not-found semantics) in [[apps/node-backend/tests/routes/settings.test.ts]] against [[apps/node-backend/src/routes/settings.ts]].
- The SQLite connection layer [[apps/node-backend/src/database/connection.ts]] is covered in [[apps/node-backend/tests/connection.test.ts]]: placeholder binding and type mapping, SQLSTATE translation of SQLite errors, transactions and savepoints, writer serialization, read snapshots, and health after `closePool()`.
- Pure value-validation rules live in [[apps/node-backend/src/lib/validation.ts]], while [[apps/node-backend/src/middleware/validation.ts]] keeps the Express path-parameter adapters and route compatibility exports. ID coercion and error semantics are covered in [[apps/node-backend/tests/validation.test.ts]].
- Runtime contracts ([[docs/adr/193-zod-runtime-contracts|ADR-193]]): routes parse params, query and body with `parseInput` from [[apps/node-backend/src/lib/zodInput.ts]] (400 `VALIDATION_ERROR`). Data Vision produced is checked with [[apps/node-backend/src/lib/dataContract.ts]] (bank and portfolio adapter output, stored parser configs) and [[apps/node-backend/src/database/rowContracts.ts]] (database rows of almost every repository and service read, against schemas in `database/rowSchemas.ts` and the per-area `database/rows/<area>.ts`; [[docs/adr/194-runtime-contracts-completion|ADR-194]]). Fallback `catch` blocks rethrow `RowContractError` instead of hiding it. Those checks throw in tests and development and follow `PRODUCTION_DATA_CONTRACT_MODE` elsewhere, which is `"throw"` (the owner chose to block, 2026-10-09); they never answer 400.

## Database Schema

ERD showing all tables and their relationships.

```plantuml
@startuml
!theme plain
skinparam linetype ortho
skinparam nodesep 25
skinparam ranksep 40
hide circle

entity "categories" as categories {
  * id : serial <<PK>>
  * general : text
  * detail : text
  description : text
  is_active : boolean
}

entity "recipients" as recipients {
  * id : serial <<PK>>
  * name : text
  * normalized_name : text <<UQ>>
  default_category_id : integer <<FK>>
  primary_recipient_id : integer <<FK>>
  notes : text
  is_active : boolean
}

entity "recipient_bank_accounts" as rba {
  * id : serial <<PK>>
  * recipient_id : integer <<FK>>
  * account_number : varchar(34) <<UQ>>
  bank_name : text
  is_primary : boolean
  is_active : boolean
}

entity "transactions" as transactions {
  * id : serial <<PK>>
  * date : date
  * amount : numeric(15,2)
  currency : varchar(3)
  memo : text
  comment : text
  * recipient_id : integer <<FK>>
  recipient_bank_account_id : integer <<FK>>
  category_id : integer <<FK>>
  is_active : boolean
}

entity "planned_transactions" as pt {
  * id : serial <<PK>>
  * planned_date : date
  * amount : numeric(15,2)
  recipient_id : integer <<FK>>
  category_id : integer <<FK>>
  is_recurring : boolean
  is_loan : boolean
  is_executed : boolean
  is_active : boolean
}

entity "planned_transaction_executions" as pte {
  * id : serial <<PK>>
  * planned_transaction_id : integer <<FK>>
  * executed_transaction_id : integer <<FK>>
  * execution_date : date
}

entity "investments" as investments {
  * id : serial <<PK>>
  * name : varchar(200)
  * asset_class : asset_class
  symbol : varchar(20)
  current_price : numeric(18,6)
  currency : varchar(10)
  is_active : boolean
  location : varchar(300)
  municipality : varchar(200)
  cadastral_income : numeric(12,2)
  municipality_tax_rate : numeric(8,4)
  interest_rate : numeric(8,4)
  maturity_date : date
}

entity "portfolio_transactions" as portfolio_transactions {
  * id : serial <<PK>>
  * investment_id : integer <<FK>>
  * type : portfolio_txn_type
  * date : date
  * amount : numeric(18,4)
  units : numeric(18,8)
  price_per_unit : numeric(18,6)
  currency : varchar(10)
  fx_rate_to_eur : numeric(20,10)
}

entity "watchlist" as watchlist {
  * id : serial <<PK>>
  * name : varchar(200)
  symbol : varchar(20)
  * asset_class : asset_class
  * target_price : numeric(18,6)
  currency : varchar(10)
}

entity "exchange_rates" as er {
  * id : serial <<PK>>
  * currency_code : varchar(3)
  * rate_to_eur : numeric(20,10)
  * rate_date : date
  is_latest : boolean
}

recipients }|--|| categories : default_category_id
recipients }|--|| recipients : primary_recipient_id
rba }|--|| recipients
transactions }|--|| recipients
transactions }|---|| rba
transactions }|---|| categories
pt }|---|| recipients
pt }|---|| categories
pte }|--|| pt
pte }|--|| transactions
investments ||--o{ portfolio_transactions : investment_id

@enduml
```

## Import Pipeline

End-to-end flow showing how CSV files are imported, parsed, deduplicated, and stored.

```plantuml
@startuml
!theme plain
skinparam linetype ortho
skinparam nodesep 30
skinparam ranksep 40

package "Frontend" {
  class ImportPage
  class ImportForm
}

package "Import Service" {
  class ImportService
  class BankAdapters
  class CSVParser
  class DeduplicationService
  class RecipientService
}

package "Raw Tables" {
  class BelfiusRaw
  class RevolutRaw
  class KbcRaw
  class WiseRaw
  class CustomRaw
}

package "Core Tables" {
  class Transactions
  class Recipients
}

ImportPage --> ImportForm : Upload CSV
ImportForm --> Backend : POST /api/import/csv

Backend --> BankAdapters : Parse CSV
BankAdapters --> CSVParser
CSVParser --> DeduplicationService : Check Duplicates
DeduplicationService --> RecipientService : Resolve Recipient
RecipientService --> RawTables : Store Raw First

RawTables --> DeduplicationService : Mark Duplicates
DeduplicationService --> ImportService : Insert New
ImportService --> Transactions : INSERT

note right of ImportService
  Phase 1: 20 concurrent
  Phase 2: 250 rows/batch
end note

@enduml
```

## System Architecture

High-level view of the complete system architecture.

```plantuml
@startuml
!theme plain
skinparam linetype ortho
skinparam nodesep 35
skinparam ranksep 60

actor "User" as User

package "Client" {
  rectangle "Browser (React App)" {
    node "React 19 + TypeScript" as ReactApp
    node "Vite" as Vite
    node "Tailwind CSS + Radix UI" as UI
    node "React Router v7" as Router
    node "TanStack Query" as ReactQuery
    node "React Context" as Context
  }
}

cloud "HTTP/JSON" as Network

package "Server" {
  rectangle "Node.js Backend" {
    node "Express.js" as Express
    node "Middleware" as Middleware {
      CORS, Compression, Rate Limiter
    }
    node "Routes" as Routes
    node "Services" as Services
    node "Repositories" as Repos
  }
}

database "SQLite file (vision.sqlite3)" as DB {
  node "Tables"
  node "Summary tables (mv_*)"
  node "Indexes"
  node "Triggers"
}

cloud "External Services" as External {
  node "ECB (Exchange Rates)"
  node "Binance (Crypto)"
  node "Yahoo Finance (Stocks)"
  node "Kinesis (US Stocks)"
  node "Statbel/Eurostat (Belgian Inflation)"
}

User --> ReactApp : HTTPS
ReactApp --> Express : REST API
Express --> Middleware
Middleware --> Routes
Routes --> Services
Services --> Repos
Repos --> DB : SQL
Services --> External : API Calls

@enduml
```

## Deployment Architecture

Native development, custom source hosting, and desktop deployment models.

```plantuml
@startuml
!theme plain
skinparam linetype ortho
skinparam nodesep 35
skinparam ranksep 50

package "Development" {
  node "Local Machine" as Dev {
    component "Frontend (Vite)" as FrontendDev
    component "Node.js (Bun)" as BackendDev
    component "SQLite file" as DevDb
  }
}

package "Source Hosting" {
  node "Application Host" as SourceHost {
    component "Bun backend + static frontend" as HostedApp
    database "SQLite file (VISION_DATABASE_PATH)" as HostedDb
  }
}

package "Desktop (Electron)" as Desktop {
  node "Electron Main"
  node "Electron Renderer"
  database "SQLite file in userData" as DesktopDb
}

actor "User" as User

User --> Dev : Dev Access
User --> SourceHost : HTTPS
User --> Desktop : Desktop App

BackendDev --> DevDb
HostedApp --> HostedDb

@enduml
```

## Startup Sequence

The application startup is orchestrated to respect critical dependencies between warming caches and backfilling data:

1. **Database migrations** — the SQLite migration runner described above
2. **Database open** — one `checkConnection()` call
3. **Express server listening** — immediately accept connections on configured port/host
4. **Summary tables** — fill, index, and refresh `mv_monthly_summary` and `mv_category_totals` after the server listens
5. **Exchange rate warm (captured promise) + FX backfill (captured promise)** — both run concurrently but promises are captured
6. **Portfolio snapshots + Info caches** — wait for both exchange rates and FX backfill via `Promise.all([exchangeRateWarmPromise, fxBackfillPromise])` before running, ensuring `exchange_rates` table is populated before queries try to fetch "historical FX" rows (2026-04-25 fix)
7. **Investment price refresh** — immediate/deferred split (Kinesis with valid stored price deferred to background)
8. **Scheduled tasks** — exchange rate refresh (12h), quote refresh (1h), cashflow forecast MC cache (24h)

**Key fix (2026-04-25):** `warmExchangeRateCache` and `backfillPortfolioHistoricalRates` are now properly awaited before `computeAndStoreSnapshots` (and subsequently `warmInfoCaches`), eliminating race condition where info caches would query `exchange_rates` before today's rates were written, producing spurious WARN logs.

## Currency Conversion Flow

How exchange rates are fetched, cached, and used for currency normalization.

```plantuml
@startuml
!theme plain
skinparam linetype ortho
skinparam nodesep 30
skinparam ranksep 40

actor "User" as User

package "Frontend" {
  class TransactionPage
  class ApiClient
}

package "Backend Services" {
  class CurrencyConversionService {
    +convert(amount, from, to)
    +getExchangeRate(from, to)
  }
  class ExchangeRateRepository
}

cloud "ECB API" as ECB
database "SQLite" as DB {
  table "exchange_rates"
}

User --> TransactionPage : View EUR
TransactionPage --> ApiClient : GET /transactions?normalize_to_eur=true
ApiClient --> CurrencyConversionService : convert(100, USD, EUR)
CurrencyConversionService --> ExchangeRateRepository : getExchangeRate(USD, EUR)

alt Cache hit
  ExchangeRateRepository --> DB : SELECT
  DB --> ExchangeRateRepository : rate
else Cache miss
  ExchangeRateRepository --> ECB : GET /rates
  ECB --> ExchangeRateRepository : rates
  ExchangeRateRepository --> DB : INSERT
end

ExchangeRateRepository --> CurrencyConversionService : rate
CurrencyConversionService --> ApiClient : converted
ApiClient --> TransactionPage : EUR amount
TransactionPage --> User : display

@enduml
```

## Price Provider Flow

Automatic price updates for investments from external providers.

Migration compatibility note:

- Historical migration `0017_investment_custom_provider_history` updated the retired inheritance
  compatibility view for custom-provider fields and metals. Migration 0087 later converged those
  installations on the flat schema ([[docs/adr/109-flat-investments-schema-canonical|ADR-109]]).
- `0019_asset_price_history_cache` adds persisted historical quote cache (`asset_price_history`) used by read-through provider history fetches and startup backfill for held assets (`0019_asset_price_history_cache`).

```plantuml
@startuml
!theme plain
skinparam linetype ortho
skinparam nodesep 30
skinparam ranksep 40

package "Backend Services" {
  class PriceProviderService {
    +updateInvestmentPrices()
  }
  class InvestmentRepository
}

cloud "Providers" as Providers {
  Binance
  YahooFinance
  Kinesis
  CustomJSON
}

database "SQLite" as DB

PriceProviderService --> InvestmentRepository : getActiveInvestments()
InvestmentRepository --> DB : SELECT

loop For each investment
  alt provider = 'binance'
    PriceProviderService --> Binance : GET price
  else provider = 'yahoo'
    PriceProviderService --> YahooFinance : GET price
  else provider = 'kinesis'
    PriceProviderService --> Kinesis : GET trendline
  else provider = 'custom'
    PriceProviderService --> CustomJSON : GET latest/history
  end
  Providers --> PriceProviderService : price
  PriceProviderService --> InvestmentRepository : update price
  InvestmentRepository --> DB : UPDATE current_price
end

@enduml
```

Source diagram: [[docs/diagrams/price-provider-flow.puml]]

Database addition note:

- Historical quote persistence table: `asset_price_history` (`investment_id`, `price_date`, `close_price`, `source`, `fetched_at`, `updated_at`) created by the schema migrations (now part of the `0001` baseline).

## Recurring Detection Flow

Automatic detection of recurring transactions from transaction history.

```plantuml
@startuml
!theme plain
skinparam linetype ortho
skinparam nodesep 30
skinparam ranksep 40

package "Backend Services" {
  class RecurringDetectionService {
    +detectRecurring()
  }
  class TransactionRepository
  class PlannedTransactionRepository
}

database "SQLite" as DB {
  table "transactions"
  table "planned_transactions"
}

RecurringDetectionService --> TransactionRepository : getLastN(1000)
TransactionRepository --> DB : SELECT
DB --> TransactionRepository : transactions

RecurringDetectionService --> DB : group by (recipient, amount)
DB --> RecurringDetectionService : candidate patterns

RecurringDetectionService --> PlannedTransactionRepository : create planned
PlannedTransactionRepository --> DB : INSERT
DB --> PlannedTransactionRepository : created

@enduml
```

## Materialized View Refresh Flow

How the two summary tables that replaced the PostgreSQL materialized views are maintained. The
baseline migration creates them as ordinary tables with unique indexes, and
`materializedViewService.ts` refills them.

```plantuml
@startuml
!theme plain
skinparam linetype ortho
skinparam nodesep 30
skinparam ranksep 40

package "Backend" {
  class Warmup
  class AggregationRefresh
  class MaterializedViewService
}

database "SQLite" as DB {
  node "Summary tables" as SummaryTables {
    mv_monthly_summary
    mv_category_totals
  }
  node "Unique indexes" as Indexes
}

Warmup --> MaterializedViewService : createMaterializedViews()\nensureMaterializedViewIndexes()\nrefreshMaterializedViews()
AggregationRefresh --> MaterializedViewService : scheduleRefresh() after mutations
MaterializedViewService --> SummaryTables : fill when empty
MaterializedViewService --> Indexes : CREATE UNIQUE INDEX IF NOT EXISTS
MaterializedViewService --> SummaryTables : DELETE + INSERT ... SELECT\n(one write transaction)

@enduml
```

## Cash Flow Forecast Materialization (Phase E)

How Monte Carlo forecast results are cached for daytime request efficiency.

```plantuml
@startuml
!theme plain
skinparam linetype ortho
skinparam nodesep 30
skinparam ranksep 40

participant "Frontend" as FE
participant "Forecast Router" as Router
participant "Forecast Service" as Service
participant "MC Cache Repo" as CacheRepo
participant "Accuracy Repo" as AccuracyRepo
database "SQLite" as DB {
  node "Cache Table" as CacheTable {
    cashflow_forecast_mc
  }
  node "History Table" as HistoryTable {
    cashflow_forecast_accuracy
  }
}

activate FE
FE -> Router : GET /api/aggregations/cashflow-forecast-methods\n(default params)
activate Router
Router -> Service : computeCashflowForecast({_forceCache: false})
activate Service

alt Cache Read (not nightly)
  Service -> CacheRepo : get({userId, month, filterHash})
  activate CacheRepo
  CacheRepo -> DB : SELECT payload, computed_at
  DB -> CacheRepo : cache row
  deactivate CacheRepo

  alt Fresh cache (<6h) AND diagnostics OK
    Service -> Service : return cached payload
    Service -> Router : {source: 'cache'}
  else Cache miss or stale
    Service -> Service : compute live
  end
else Nightly Job (_forceCache: true)
  Service -> Service : skip cache read
  Service -> Service : compute live
end

Service -> Service : run 7 methods + backtest
Service -> AccuracyRepo : recordAccuracy()
activate AccuracyRepo
AccuracyRepo -> DB : UPSERT to cashflow_forecast_accuracy
deactivate AccuracyRepo

alt Using default MC params
  Service -> CacheRepo : upsert({userId, month, ..., payload})
  activate CacheRepo
  CacheRepo -> DB : INSERT ON CONFLICT UPDATE
  DB -> CacheRepo : OK
  deactivate CacheRepo
end

deactivate Service
Router -> FE : {source: 'live' | 'cache', computedAt}
deactivate Router
deactivate FE

note right of CacheRepo
  Cache TTL: 6 hours
  UNIQUE(user_id, month, filter_hash)
  Index on (user_id, month)
end note

note right of Service
  Nightly job (every 24h):
  - Fetches active user IDs
  - Computes for each user
  - _forceCache=true skips read
end note

@enduml
```

## Recipient Merge Sequence

How recipients are merged and unmerged.

```plantuml
@startuml
!theme plain
skinparam participantSpacing 8
skinparam ranksep 40
skinparam linetype ortho

actor "User" as User
participant "RecipientsPage" as Page
participant "useRecipients" as Hook
participant "ApiClient" as API
participant "RecipientsRouter" as Router
participant "RecipientMergeService" as Service
participant "Repositories" as Repos
database "SQLite" as DB

User -> Page : Merge Recipients
Page -> Hook : mergeRecipients(primaryId, aliasIds)
Hook -> API : POST /api/recipients/:id/merge
API -> Router : POST /recipients/:id/merge
Router -> Service : mergeRecipients(primaryId, aliasIds)
Service -> Repos : read participants + repoint foreign keys + flag aliases
Repos -> DB : one BEGIN IMMEDIATE transaction
DB -> Repos : updated
Repos -> Service : merge results
Service -> Router : {mergedAliasIds, reassigned}
Router -> Router : fetch primary/aliases + build patternSuggestion
Router -> API : JSON
API -> Hook : MergeResponse
Hook -> Page : refresh
Page -> User : Success

note right of Repos
  Aliases point to primary
  via primary_recipient_id
end note

@enduml
```

## PlannedTransaction State Machine

Lifecycle states for planned transactions.

```plantuml
@startuml
!theme plain
skinparam linetype ortho
skinparam stateDimension 100, 60

title PlannedTransaction States

[*] --> Active
Active --> Pending
Pending --> Executed : execute()
Executed --> Pending : (recurring)

Active --> Recurring : is_recurring=true
Recurring --> Executed : execute()

Active --> Loan : is_loan=true
Loan --> Executed : payment

Executed --> [*] : delete()

note right of Pending
  Awaiting execution
end note
note right of Loan
  loan_schedule populated
end note

@enduml
```

## Diagram Source Files

The raw PlantUML source files are stored in `docs/diagrams/`:

**Backend Architecture:**

- `backend-domain-model.puml` - Core domain entities
- `backend-repository-layer.puml` - Data access layer
- `backend-service-layer.puml` - Business logic services
- `backend-api-layer.puml` - API routes and controllers
- `backend-database-schema.puml` - Database ERD

**Import & Processing:**

Bank staging rejects malformed transaction data before storing any rows; intentional non-settled
exclusions remain allowed. Both diagrams show this early failure path.

![[docs/diagrams/import-pipeline.puml]]
![[docs/diagrams/import-sequence.puml]]

- `import-pipeline.puml` - CSV import flow
- `import-sequence.puml` - Detailed import sequence
- `currency-conversion-flow.puml` - Exchange rate conversion
- `price-provider-flow.puml` - Investment price updates
- `recurring-detection-flow.puml` - Recurring transaction detection
- `materialized-view-flow.puml` - Materialized view refresh
- `cashflow-forecast-materialization.puml` - Phase E forecast cache with nightly job

**Sequence & State Diagrams:**

- `recipient-merge-sequence.puml` - Recipient merge workflow
- `planned-transaction-state.puml` - PlannedTransaction lifecycle
- `cashflow-forecast-cache-sequence.puml` - Phase E cache logic and nightly flow

**System-Wide:**

- `system-architecture.puml` - Full system overview
- `deployment-architecture.puml` - Deployment diagram
- `api-communication.puml` - Frontend to Backend communication
- `use-case-diagram.puml` - User interactions overview
- `transaction-state.puml` - Transaction lifecycle states

## Regenerating Diagrams

To regenerate these diagrams after code changes:

1. Review the relevant source files
2. Update the PlantUML source in the respective `.puml` file
3. The diagrams in this document will render the updated content

---

**Related Documentation**

- [[docs/api/index|API Documentation]] - API endpoint details
- [[docs/adr/002-database-schema|Database Schema]] - Detailed schema documentation
- [[docs/features/index|Features Overview]] - Feature descriptions

## Daily jobs across restarts

Vision supports one backend instance per shared database. [[docs/adr/174-single-instance-daily-job-catch-up|ADR-174]]
defines persisted successful-completion checkpoints for daily forecast cache and holding-gap jobs.
Startup and one-minute checks share a guard; overdue periods coalesce into one run after initial
portfolio warmup settles. Failed or offline work retries after an hour and does not advance the
checkpoint. Forecast cache writes are awaited for background refresh, and holding-gap completion
includes snapshots even when a retry inserts no quotes. Hourly quotes and 12-hour FX retain their
existing intervals. These guards do not coordinate multiple server instances.

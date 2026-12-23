---
title: Service Layer Reference
type: reference
status: active
date: 2026-12-23
last_modified: 2026-12-23
tags: [backend, services, reference, business-logic, phase-1, phase-c, import-pipeline, graceful-shutdown, bug-hunt-2026-05-05, error-handling, robustness, route-service-boundary, repo-service-boundary, layering, thin-seams, adr-067]
description: Reference for backend service responsibilities and route/repository boundaries enforced by the local architecture lint rules.
aliases: [services, service layer, business logic, backend services]
related_code: ["apps/node-backend/src/services/"]
---

# Service Layer Reference

> [!warning] Archived code
> This page describes the Electron and TypeScript app, which is archived in Git history
> ([[docs/adr/287-archive-the-javascript-code|ADR-287]]). Its paths and commands do not exist in
> the current tree. The app in this repository is the Swift app:
> [[docs/architecture/native-app|Vision Native App Architecture]].

> [!abstract] Purpose
> This document describes the backend service boundaries and selected domain responsibilities. The source tree is the authoritative module inventory; the listings below are navigation aids, not an exhaustive count. Designed for **developers** adding features, **AI agents** analyzing code, and **computer scientists** studying implementation patterns.

---

## Architecture Overview

The service layer sits between [[docs/api/index|API routes]] and [[docs/adr/006-three-layer-architecture|repositories]], implementing business logic, orchestration, and external integrations.

```
Route Layer (Express handlers)
        │
        ▼
   Service Layer ←── External APIs (ECB, Statbel, Yahoo, Binance, Kinesis)
        │
        ▼
Repository Layer (SQL queries)
```

**Design principles:**

- Services are pure functions or function modules — no classes
- External I/O (DB, HTTP) is encapsulated within services
- Pure computation services have zero dependencies
- Side-effect services depend on `connection.ts` (the SQLite connections)

### Service directory placement

The top level of `services/` is the public route/startup-facing seam. Keep domain facades, cross-domain orchestrators, infrastructure entry points, and established integration seams there. Put internal implementations in domain subdirectories such as `services/prices/`, `services/portfolio/`, `services/aiChat/`, and `services/importPipeline/`.

Top-level modules such as `priceProviderService`, `providerHealthService`, `quoteBackfillService`, `portfolioPerformanceSnapshotService`, `portfolioImportBatchService`, and `aiChatService` are intentional facades or orchestration seams with direct route, controller, or startup callers. Their domain subdirectories contain the lower-level implementation. `deduplication` and `bulkSelection` also remain services because they coordinate persistence or repository-backed selection; they are not pure calculations. Framework-free pure helpers belong in `lib/` or `services/calculations/`, as demonstrated by the move of `textNormalization` to `lib/textNormalization.ts`.

> [!note] Who owns HTTP semantics (route/service boundary)
> The rule is: **services throw typed `AppError` subclasses** (`ValidationError`, `NotFoundError`,
> `ConflictError`, … from `middleware/errorHandler.ts`); **only the error-handling middleware maps
> those to HTTP status codes**. A service should never set a status code or shape an HTTP response.
>
> Upstream failures have typed classes (2026-08-09): `UpstreamError` (502 `BAD_GATEWAY`) and
> `UpstreamTimeoutError` (504 `GATEWAY_TIMEOUT`) in `middleware/errorHandler.ts`. As 5xx errors,
> their messages are masked in production (they routinely embed provider URLs/upstream statuses);
> the stable `code` still reaches the client. Price-provider throws (`prices/priceProviderRegistry.ts`,
> `priceProviderService.ts`) use them; research adapters and import still `throw new Error(...)`
> in places — convert as you touch them.
>
> `AiChatServiceError` extends `AppError` and passes through `routes/ai.ts` to the middleware
> untranslated (no per-route shim). `ToolValidationError` (`services/aiChat/tools/_validate.ts`)
> deliberately stays **outside** `AppError`: it is an in-band tool-result error — `dispatchTool`
> catches it and feeds `{ok: false, error}` back to the model for retry; it never maps to an HTTP
> response. New service errors that DO represent an HTTP outcome should extend `AppError`
> (carrying `status` + `code`).

---

## 1. Import adapter registry

**File:** [[apps/node-backend/src/services/importPipeline/adapters/index.ts]]
**Purpose:** Parses bank-specific CSV files into a unified transaction format.

The compatibility entrypoint `services/bankAdapters.js` was removed in September 2026. Adapters
live one per module under `services/importPipeline/adapters/`, and callers use the registry
directly. See [[docs/integrations/bank-adapters#adding-new-banks|Adding New Banks]].

### Exported Functions

| Function            | Signature                                               | Returns                                                                                                                            |
| ------------------- | ------------------------------------------------------- | ---------------------------------------------------------------------------------------------------------------------------------- |
| `createAdapter`     | `(bankName: string, customConfig?: object) => Function` | Parser function for the given bank                                                                                                 |
| `getSupportedBanks` | `() => string[]`                                        | Non-generic adapter keys, derived from the registry (e.g. `['belfius', 'revolut', 'ing', 'bnp', 'kbc', 'vision', 'sabb', 'wise']`) |

### Supported Banks

| Bank    | Date Format | Key Characteristics                          |
| ------- | ----------- | -------------------------------------------- |
| Belfius | DD/MM/YYYY  | Reverse balance calculation from metadata    |
| Revolut | ISO 8601    | Standard CSV with type column                |
| KBC     | DD/MM/YYYY  | Transaction type prefixes in recipient field |
| Wise    | ISO 8601    | Multi-currency support                       |
| SABB    | DD/MM/YYYY  | Saudi Arabian bank format                    |
| Vision  | ISO 8601    | Internal self-import format                  |

### Key Algorithms

- **Factory Pattern:** `createAdapter` selects parser from `BANK_CONFIGURATIONS` registry
- **Generic Adapter:** Accepts `column_mapping`, `date_format`, `separator`, `skip_rows` for arbitrary CSV formats
- **Reverse Balance (Belfius):** Extracts last balance from CSV metadata, computes running balances backward
- **Text Normalization:** Delegates to `cleanRecipientName`, `cleanKbcRecipientName` from [[apps/node-backend/src/lib/textNormalization.ts]]
- **Output contract (ADR-193):** the registry wraps every adapter, including `generic`, with `withOutputContract`. Each `parse`/`parseWithConfig` result is checked once against `parsedBankTransactionsSchema` (`adapters/_shared.ts`) through `checkDataContract`. A mismatch is an adapter bug: it throws in tests and development, and in production too because `PRODUCTION_DATA_CONTRACT_MODE` is `"throw"` (the owner chose to block, 2026-10-09). `createAdapter` with a custom config and `stageBatch`'s generic fallback both go through the wrapped generic adapter. See [[docs/adr/193-zod-runtime-contracts|ADR-193]].

### Dependencies

- `lib/textNormalization.ts`
- `lib/dataContract.ts`
- `logger.ts`

---

## 2. belgianInflationService.ts

**File:** [[apps/node-backend/src/services/belgianInflationService.ts]]  
**Purpose:** Fetches, caches, and persists Belgian monthly inflation rates from Statbel (primary) and Eurostat HICP (fallback).

### Exported Functions

| Function                    | Signature                                                                                                    | Returns                                     |
| --------------------------- | ------------------------------------------------------------------------------------------------------------ | ------------------------------------------- |
| `getInflationRates`         | `({ startMonth, endMonth, forceRefresh?, dbOnly?, scheduleBackgroundRefresh? }) => Promise<InflationRate[]>` | Array of `{ month, rate }` objects          |
| `warmInflationCache`        | `() => Promise<void>`                                                                                        | Loads from DB, schedules background refresh |
| `clearInflationMemoryCache` | `() => void`                                                                                                 | Resets all in-memory state                  |

### Resolution Chain

```
1. Memory cache (24h TTL)
2. Database (belgian_inflation_rates table)
3. Statbel API (2 candidate URLs with retry)
4. Eurostat HICP index (fallback)
```

### Key Algorithms

- **Schema-agnostic JSON Parsing:** `extractObjectRows` recursively traverses arbitrary JSON structures; `normalizeRatesFromPayload` tries many candidate key names
- **Eurostat Index-to-Rate Conversion:** `rate = (currentIndex / previousIndex) - 1`
- **Background Refresh:** Non-blocking refresh scheduled after serving cached data
- **Throttled Warnings:** Suppresses repeated fetch failure warnings within 30-minute window

### Error Handling (2026-05-05 Bug Hunt)

- **Network failures:** Caught and logged at error level; fallback to the stored database rates
- **Malformed responses:** JSON parse errors and missing rate data handled gracefully with fallback
- **Timeout safety:** API fetch calls wrapped with timeout handling to prevent hung requests
- **Partial success:** If one provider fails, others are still attempted; service doesn't fail-fast

### Logging

- **Statbel/Eurostat fetch logs:** `debug` level (set `LOG_LEVEL=debug` to monitor external API calls)
- **Background refresh completion:** `debug` level; only logged when data is successfully fetched and persisted
- **Cache warming:** Success logged at `info` level; fetch failures at `error` level

### Dependencies

- `connection.ts` (SQLite)
- `logger.ts`

---

## 3. currency/currencyConversionService.ts

**File:** [[apps/node-backend/src/services/currency/currencyConversionService.ts]]  
**Purpose:** Converts amounts between currencies using ECB (primary), open.er-api.com (supplementary) and the stored database rates. Since 2026-10-19 there is no hard-coded tier: a currency without a stored rate is unavailable (ADR-216).

**Status:** Live canonical implementation (moved to `services/currency/` in Phase 0). Direct imports use this path.

### Exported Functions

| Function                           | Signature                                      | Returns                               |
| ---------------------------------- | ---------------------------------------------- | ------------------------------------- |
| `convertToCurrency`                | `(amount, fromCurrency, toCurrency) => number \| undefined` | Amount in target currency; `undefined` without a stored rate |
| `convertRowsToEur`                 | `(rows, targetCurrency, options?) => Row[]`    | Batch-converted rows                  |
| `warmCache`                        | `() => Promise<void>`                          | Fetches + merges + persists rates     |
| `clearMemoryCache`                 | `() => void`                                   | Clears 24h cache + 90-day ECB history |
| `backfillPortfolioHistoricalRates` | `() => Promise<void>`                          | Backfills missing FX rates            |

### Rate Sources (Priority Order)

1. **ECB XML API** — Daily reference rates (primary)
2. **open.er-api.com** — Supplementary rates for gaps
3. **Database** — Persisted latest and historical rates

There is no `FALLBACK_RATES` constant. `convertToCurrency` and `convertWithRates` return
`undefined`, and `convertRowsToEur` returns `amount_eur: undefined`, when a rate is missing; they
never pass an amount through 1:1. `lib/unconvertedTally.ts` holds the pure
bookkeeping callers use to leave such amounts out and report them (`createUnconvertedTally`,
`noteUnconverted`, `partitionConvertedRows`, `unconvertedFields`). Server-owned display totals and
the Belgian tax dashboards use `services/currency/latestRateConversion.ts`
(`loadLatestRatesToEur`, `convertAtLatestRates`). See
[[docs/integrations/currency-conversion|Currency Conversion]].

### Key Algorithms

- **Multi-source Merging:** ECB overwrites overlaps, supplementary fills gaps
- **XML Parsing:** Custom regex parser handles single-quoted (daily) and double-quoted (historical) ECB formats
- **Binary Search:** `findRateOnOrBeforeInIndex` finds the last quote on or before the requested date and excludes future quotes
- **Historical Rate Index:** Per-currency sorted index for efficient prior-date lookups; missing prior quotes are prefetched even when newer quotes exist
- **Batch Conversion:** `convertRowsToEur` supports `useHistoricalRatesByDate` option with configurable `dateField`

### Dependencies

- `connection.ts` (SQLite)
- `logger.ts`

---

## 4. dataImportService.ts

**File:** [[apps/node-backend/src/services/dataImportService.ts]]  
**Purpose:** Handles bulk CSV import for reference data (recipients and categories), not transactions.

### Exported Functions

| Function              | Signature                                       | Returns                         |
| --------------------- | ----------------------------------------------- | ------------------------------- |
| `importRecipientsCSV` | `(filePath, options?) => Promise<ImportResult>` | `{ imported, skipped, errors }` |
| `importCategoriesCSV` | `(filePath, options?) => Promise<ImportResult>` | `{ imported, skipped, errors }` |

### Key Algorithms

- **Flexible Column Matching:** Case-insensitive header matching, falls back to first column for categories
- **Non-destructive Upserts:** Never overwrites existing recipient notes or default categories
- **Category Parsing:** Splits on `:` to extract general/detail parts

### Dependencies

- `recipientRepository.ts`, `categoryRepository.ts`, `recipientBankAccountRepository.ts`
- `connection.ts`, `logger.ts`

---

## 5. deduplication.ts

**File:** [[apps/node-backend/src/services/deduplication.ts]]  
**Purpose:** Prevents duplicate transactions during import using SHA-256 hashing and field-based matching.

### Exported Functions

| Function                            | Signature                                                                                               | Returns                             |
| ----------------------------------- | ------------------------------------------------------------------------------------------------------- | ----------------------------------- |
| `createTransactionHash`             | `(transactionData) => string`                                                                           | SHA-256 hex string                  |
| `createManualTransactionHash`       | `({ date, amount, recipientId, memo, bankAccount }) => string`                                          | Hash with "manual\|" prefix         |
| `isDuplicate`                       | `(transactionData) => Promise<boolean>`                                                                 | True if duplicate found             |
| `isDuplicateByFields`               | `(date, amount, recipientName, memo) => Promise<boolean>`                                               | Field-based check                   |
| `isManualDuplicate`                 | `({ date, amount, recipientId, memo, bankAccount }) => Promise<{ isDuplicate, existingTransactionId }>` | Manual dedup result                 |
| `recordManualTransactionDedupClaim` | `(...) => Promise<void>`                                                                                | Records a neutral manual hash claim |

### Key Algorithms

- **SHA-256 Content Hashing:** Deterministic hash from raw CSV data or composite fields (date + amount + recipient + memo)
- **Dual Strategy:** Hash-based for imported, field-based for manual/fallback
- **Graceful Degradation:** Silently handles missing `manual_raw_transactions` table

### Dependencies

- `connection.ts` (SQLite)
- Node.js `crypto` module

---

## 6. iban.js (Removed — 2026-05-29)

> [!warning] Deleted
> **Status:** File deleted (zero importers; no active code path depended on it after the import pipeline consolidation). IBAN validation for recipient bank accounts is now handled inline in the relevant route/repository. The orphan test `tests/iban.test.js` was also deleted.

**Previous Purpose:** Validated and normalized IBAN strings (`normalizeIban`, `isValidIban`) using a Mod-97 checksum algorithm.

---

## 7. importPipeline/ (Phase C)

**File:** [[apps/node-backend/src/services/importPipeline/index.ts]]  
**Purpose:** Unified orchestrator for all CSV transaction imports (standard, custom, and streaming). Replaced legacy `importService`, `streamingImportService`, and `rawTransactionImportService` in Phase C.

### Exported Functions

| Function            | Signature                                                                                                                                     | Returns                       |
| ------------------- | --------------------------------------------------------------------------------------------------------------------------------------------- | ----------------------------- |
| `runImportPipeline` | `({ filePath, adapterName, customConfig?, filename?, sizeBytes?, onProgress? }) => Promise<{ batchId, total, imported, duplicates, errors }>` | Import results with batch ID  |
| `createBatch`       | `({ adapterName, filename?, sizeBytes?, customConfig? }) => Promise<number>`                                                                  | Batch ID                      |
| `stageBatch`        | `({ batchId, filePath, adapterName, customConfig?, onProgress? }) => Promise<{ rowsTotal }>`                                                  | Staged row count              |
| `validateBatch`     | `({ batchId, onProgress? }) => Promise<{ errors }>`                                                                                           | Validation error count        |
| `matchBatch`        | `({ batchId, onProgress? }) => Promise<void>`                                                                                                 | Recipients/categories matched |
| `commitBatch`       | `({ batchId, onProgress? }) => Promise<{ imported, duplicates, errors }>`                                                                     | Final counts                  |

### Pipeline Phases

```
createBatch → stageBatch → validateBatch → matchBatch → commitBatch → scheduleRefresh
```

1. **Stage:** Parse CSV via bank adapter, store raw rows in `import_staging` table
2. **Validate:** Check required fields, dedup hashes, mark invalid rows with errors
3. **Match:** Look up or create recipients, categories, resolve aliases
4. **Commit:** Insert canonical transactions, raw references, aggregate stats
5. **Refresh:** Schedule non-blocking summary-table refresh

### Key Features

- **Idempotent Phases:** Each phase isolated; failure marks batch as `failed` without cascade
- **Async Progress Callbacks:** `onProgress` callback is `await`-ed, propagates SSE backpressure into pipeline
- **Batch Persistence:** All imports assigned `batchId`, tracked in `import_batches` table for history/rollback
- **Chunked Commit:** Staging rows commit in chunks of 1000, each in one `BEGIN IMMEDIATE` transaction with a savepoint per row; there is no connection pool ([[docs/adr/263-sqlite-replaces-postgresql|ADR-263]])
- **Error Sanitization:** Generic error messages prevent internal exception leakage

### Sub-modules

| Module        | Export            | Purpose                               |
| ------------- | ----------------- | ------------------------------------- |
| `stage.ts`    | `stageBatch()`    | CSV parsing and row staging           |
| `validate.ts` | `validateBatch()` | Field validation and dedup detection  |
| `match.ts`    | `matchBatch()`    | Recipient/category lookup or creation |
| `commit.ts`   | `commitBatch()`   | Transaction insertion and accounting  |

`importStageLifecycle.ts` owns the staging transition, 500-row chunk loop, progress events, and
created-batch ID normalization shared by the bank and portfolio import pipelines. Each pipeline
retains its adapter selection and domain-specific staging INSERT.

### Dependencies

- `importPipeline/adapters/index.ts`, `deduplication.ts`, `lib/textNormalization.ts`
- `materializedViewService.ts` (post-pipeline refresh)
- `importBatchRepository.ts`, `connection.ts`, `logger.ts`

### Related Services (Removed)

> [!warning] Deleted (2026-05-29)
> The following legacy service files have been removed from the codebase (zero importers; the live path is `importPipeline/`):
>
> - `streamingImportService.js` — deleted
> - `rawTransactionImportService.js` — deleted
> - `iban.js` — deleted (IBAN logic was only used by the recipient-bank-account flow, which now handles validation inline)
>
> Their orphan tests (`tests/streamingImportService.test.js`, `tests/iban.test.js`) were also deleted.
>
> All import functionality consolidated into `importPipeline`.

---

## 8. calculations/loanSchedule.ts _(formerly loanRepaymentService.js)_

**File:** [[apps/node-backend/src/services/calculations/loanSchedule.ts]]  
**Purpose:** Generates loan repayment schedules for planned transactions.

### Exported Functions

| Function                        | Signature                                                            | Returns                    |
| ------------------------------- | -------------------------------------------------------------------- | -------------------------- |
| `validateLoanConfig`            | `(config) => { errors: string[], normalized: LoanConfig }`           | Validation result          |
| `generateLoanRepaymentSchedule` | `(config) => { regular_payment_amount, first_due_date, schedule[] }` | Full amortization schedule |

### Loan Types

| Type                | Formula                            | Description                         |
| ------------------- | ---------------------------------- | ----------------------------------- |
| **Amortizing**      | `PMT = (P × r) / (1 - (1+r)^(-n))` | Standard annuity — equal payments   |
| **Fixed Principal** | `principal/n + remaining × r`      | Equal principal, declining interest |
| **Interest-Only**   | `P × r` (final: `P + P × r`)       | Interest only, principal at end     |

### Key Algorithms

- **Month Arithmetic with Day Clamping:** `addMonthsAtDay` handles month-end edge cases (e.g., day 31 in a 30-day month)
- **Floating-Point Safety:** Uses `EPSILON` and `roundMoney` for monetary precision

### Dependencies

- None (pure computation)

---

## 9. materializedViewService.ts

**File:** [[apps/node-backend/src/services/materializedViewService.ts]]  
**Purpose:** Fills and refreshes the two summary tables (`mv_monthly_summary`, `mv_category_totals`) that pre-compute dashboard aggregations. On PostgreSQL they were materialized views; the SQLite baseline creates them as ordinary tables ([[docs/adr/263-sqlite-replaces-postgresql|ADR-263]]).

### Exported Functions

| Function                        | Signature             | Returns                              |
| ------------------------------- | --------------------- | ------------------------------------ |
| `createMaterializedViews`       | `() => Promise<void>` | Fills either table when it is empty, then runs `ANALYZE` |
| `ensureMaterializedViewIndexes` | `() => Promise<void>` | Recreates a dropped unique index (`CREATE UNIQUE INDEX IF NOT EXISTS`) |
| `refreshMaterializedViews`      | `() => Promise<void>` | Refills both tables in one write transaction |
| `scheduleRefresh`               | `() => void`          | Debounced refresh (5s, 10s max wait) |

### Materialized Views

| Table                | Purpose                                                         |
| -------------------- | --------------------------------------------------------------- |
| `mv_monthly_summary` | Income, spending and net per month, currency and category (last 12 months) |
| `mv_category_totals` | All-time totals per category and currency                       |

### Key Algorithms

- **Refill in one transaction:** `DELETE` + `INSERT ... SELECT` for both tables inside one `withTransaction()`. Readers on the reader connection see the old contents until `COMMIT`, never an empty table
- **Call Coalescing:** concurrent callers await the active refresh; one deferred follow-up captures mutations that arrive while it runs
- **Debounced Scheduling:** a 5-second trailing delay with a 10-second burst cap coalesces rapid changes
- **Failure:** A failed refill rolls the whole refresh back, so both tables keep their previous contents, and the caller's promise rejects

### Dependencies

- `connection.ts`, `logger.ts`

---

## 10. portfolioPerformanceSnapshotService.ts

**File:** [[apps/node-backend/src/services/portfolioPerformanceSnapshotService.ts]]  
**Purpose:** Computes aggregate daily portfolio performance and a separate forward-only per-broker history, including an explicit unassigned series.

### Exported Functions

| Function                     | Signature                                               | Returns                                      |
| ---------------------------- | ------------------------------------------------------- | -------------------------------------------- |
| `computeAndStoreSnapshots`   | `(targetCurrency) => Promise<void>`                     | Aggregate history plus today's broker rows   |
| `storeCurrentBrokerSnapshot` | `(currency, summary) => Promise<void>`                  | Transactionally replaces today's broker rows |
| `getSnapshots`               | `(startDate, endDate, currency) => Promise<Snapshot[]>` | Stored aggregate snapshots                   |
| `getBrokerSnapshots`         | `(startDate, endDate, currency) => Promise<Snapshot[]>` | Frozen broker rows in the requested range    |

### Broker snapshot validation

`computeAndStoreSnapshots` requests internal `brokerSnapshotParity` values through
`getPortfolioSummary(..., { includeBrokerSnapshotParity: true })`. The global and account
contribution values are compared before per-investment or per-account display rounding. A
non-zero difference at six decimal places aborts the broker-row replacement before its delete.
Ordinary summary callers omit this opt-in field; public responses and stored broker rounding
remain unchanged. The writer retains its existing rounded-value tolerance for callers that do
not supply the internal parity evidence.

### Snapshot Fields

- `snapshot_date` — Date of the snapshot
- `invested_stocks_etfs`, `invested_crypto`, `invested_metals` — Per-class invested capital (unit-based only)
- `stocks_etfs_value`, `crypto_value`, `metals_value` — Per-class market value (unit-based only)
- `value` — Total portfolio value (unit-based + fixed-income)
- `cash_value` — Fixed-income portion (real_estate, savings, bond) of total value
- `invested` — Cumulative capital deployed (unit-based transactions only)
- `inflation_adjusted_value` — Value adjusted for Belgian inflation
- `gain_loss`, `return_pct` — Performance metrics

### Key Algorithms

- **Daily Forward-Fill Simulation:** Iterates every day from first data date to today, applying transactions and market prices cumulatively
- **Unit-Based Assets:** Stocks, ETFs, crypto, metals — computed from portfolio transactions and historical price history
- **Fixed-Income Assets:** Real estate, savings, bonds — value stored in `current_price`, applied from `created_at` date onward to daily snapshots
- **Price Resolution Cascade:** Historical price > last known price > last transaction price > current price
- **Spike Sanitization:** `sanitizeIsolatedDailySpikes` detects "needle" anomalies using log-return analysis (18% jump + revert) and replaces with geometric mean of neighbors
- **Cumulative Inflation Adjustment:** Compounds monthly Belgian inflation rates, divides portfolio value by cumulative factor
- **Batch Upsert:** 500-row batches with `ON CONFLICT (snapshot_date) DO UPDATE SET`
- **Forward-only broker writer:** Writes only the current application date. It never reconstructs
  earlier broker rows. Each row copies the account identity and label, so later account retagging,
  renaming, archival, or deletion does not rewrite an already-recorded day. Holdings without an
  account are stored under the stable `unassigned` key.

### Dependencies

- `currencyConversionService.ts`
- `connection.ts`, `logger.ts`

---

## 11. priceProviderService.ts

**File:** [[apps/node-backend/src/services/priceProviderService.ts]]  
**Purpose:** Fetches live and historical asset prices from multiple providers with caching and spike sanitization.

### Exported Functions

| Function                          | Signature                                                       | Returns                             |
| --------------------------------- | --------------------------------------------------------------- | ----------------------------------- |
| `fetchLivePrices`                 | `(investments) => Promise<{ id: price }>`                       | Current price map                   |
| `fetchLivePricesDetailed`         | `(investments, options?) => Promise<{ id: { price, source } }>` | Price + source info                 |
| `fetchHistoricalPrices`           | `(investment, options?) => Promise<PricePoint[]>`               | Historical price points             |
| `getHistoricalPriceAt`            | `(points, timestampMs) => number`                               | Price at specific timestamp         |
| `saveHistoricalPointsToDatabase`  | `(points, investment, source) => Promise<void>`                 | Persists sanitized points to DB     |
| `sanitizePersistedKinesisHistory` | `() => Promise<void>`                                           | Re-sanitizes stored Kinesis history |
| `__resetPriceCache`               | `() => void`                                                    | Test-only: clears in-process cache  |

> **Note:** `backfillHistoricalAssetQuotes()` moved to [[apps/node-backend/src/services/quoteBackfillService.ts|quoteBackfillService.ts]] (2026-04-16)

### Providers

| Provider      | Assets              | Batch Support      |
| ------------- | ------------------- | ------------------ |
| Binance       | Crypto              | Yes (multi-symbol) |
| Yahoo Finance | Stocks, ETFs        | Yes (multi-symbol) |
| Kinesis       | Metals, commodities | No (per-symbol)    |
| Custom JSON   | Any                 | No (per-symbol)    |
| Manual        | Any                 | N/A                |

### Key Algorithms

- **Provider Grouping:** Groups investments by provider; batches Binance/Yahoo calls
- **5-minute In-Process Cache:** Per-symbol cache with TTL
- **Kinesis Spike Sanitization:** MAD-based (Median Absolute Deviation) outlier detection with 6-sigma threshold, 18% minimum move, geometric mean replacement
- **Binary Search:** `getHistoricalPriceAt` finds most recent price at or before timestamp
- **History Refresh Decision:** `_needsHistoryRefresh` checks if cached DB data covers requested range within 1-day tolerance
- **Range-Filtered Persistence (2026-04-26):** `_persistAndResolve()` filters fetched points to the requested window range `[fromMs, toMs]` before saving to the database. Providers return data beyond requested bounds; only the relevant subset is persisted to avoid accumulation of out-of-window rows that would be deleted and re-inserted on every startup. The in-memory cache retains the full provider response for reuse.

### Dependencies

- `yahoo-finance2` (npm package)
- `kinesisConfig.ts`
- `connection.ts`, `logger.ts`

---

## 12. quoteBackfillService.ts

**File:** [[apps/node-backend/src/services/quoteBackfillService.ts]]  
**Purpose:** Orchestrates historical quote backfill and maintenance for investments with holding window awareness.

### Exported Functions

| Function                           | Signature                                                | Returns                                                  |
| ---------------------------------- | -------------------------------------------------------- | -------------------------------------------------------- |
| `computeHoldingWindows`            | `(transactions) => Window[]`                             | Time periods where units > 0                             |
| `sanitizeIsolatedSpikes`           | `(points) => PricePoint[]`                               | Sanitized points (provider-agnostic spike detection)     |
| `getInvestmentsWithHoldingWindows` | `() => Promise<Investment[]>`                            | All unit-based investments with computed holding windows |
| `backfillHistoricalAssetQuotes`    | `() => Promise<{ processed, updated, skipped, failed }>` | Full startup backfill                                    |
| `refreshActiveHoldingQuotes`       | `() => Promise<{ processed, updated, skipped }>`         | Lightweight hourly refresh                               |
| `refreshQuotesForInvestment`       | `(investmentId) => Promise<void>`                        | Single-investment refresh (transaction-triggered)        |
| `cleanupStaleQuotes`               | `(investmentWindows) => Promise<{ deleted }>`            | Remove quotes outside holding windows                    |

### Holding Windows

Quotes are persisted **only for periods when units > 0**, not based on `is_active` flag:

- Computed from transaction history (buy/sell/gift/etc.)
- Handles multiple buy/sell cycles per investment
- Preserved across inactive investments (users can still view historical charts)

### Spike Detection

Uses **MAD-based statistical detection** (Median Absolute Deviation):

1. Compute log-returns between consecutive points
2. Calculate MAD of returns
3. Identify outliers: return > 3σ (σ = 1.4826 × MAD)
4. Confirm isolation (outlier reverts in next period) + local ratio check (> 1.8x) + minimum jump (>= 18%)
5. Replace isolated spikes with geometric mean of neighbors

**Why MAD over Z-score:** Robust to extreme outliers; no normal distribution assumption; works well for provider trendline artifacts

### Three Refresh Modes

| Mode                | Trigger                                   | Scope                                 | Speed                      |
| ------------------- | ----------------------------------------- | ------------------------------------- | -------------------------- |
| Startup Backfill    | Application start                         | All investments + full history        | Slow, comprehensive        |
| Hourly Refresh      | `setInterval` (1h)                        | Open holding windows + 7-day lookback | Fast, lightweight          |
| Transaction Trigger | POST/DELETE/PATCH investment transactions | Single investment                     | Immediate, fire-and-forget |

### Key Algorithms

- **Holding Window Computation:** Scans transactions chronologically, tracks cumulative units, marks windows where units transition 0↔positive
- **Batch Persistence:** Upserts to `asset_price_history` with ON CONFLICT DO UPDATE (idempotent)
- **Stale Cleanup:** Deletes quotes outside computed holding windows after backfill. Since `fetchHistoricalPrices()` now filters points to the requested `[fromMs, toMs]` window before persistence (2026-04-26), the cleanup step is more efficient — only intentional out-of-window rows are removed, not accumulated spillover from provider-returned bounds

### Dependencies

- `priceProviderService.ts` — Delegates `fetchHistoricalPrices()` and `fetchLivePricesDetailed()`
- `investmentRepository.ts` — Reads investment + transaction history
- `connection.ts`, `logger.ts`

---

## 13. rawTransactionImportService.js (Removed — 2026-05-29)

> [!warning] Deleted
> **Status:** File deleted. Superseded by `importPipeline` (Phase C). Functionality consolidated into `importPipeline/commit.ts`.

**Previous Purpose:** Imported CSV transactions while preserving raw data in bank-specific tables for audit trail.

**Current Implementation:** `importPipeline` handles raw data preservation in the **commit phase**. The pipeline's `commitBatch()` function inserts canonical transactions and raw references in a single coordinated operation with proper error handling and batch tracking.

**Key features now in importPipeline:**

- **Dual Storage:** Raw data in bank-specific tables + normalized transactions, linked via `raw_references`
- **Hash-based Raw Dedup:** SHA-256 hash validation moved to **validate phase**
- **Atomic Commits:** Transaction + raw reference insertion coordinated in single batch
- **Batch Persistence:** All imports tracked in `import_batches` table

See [[docs/features/import#import-pipeline-orchestrator|Import Feature — Pipeline Orchestrator]] for current implementation details.

---

## 14. lib/calculations/recurrence.ts _(formerly recurrenceService.js)_

**File:** [[apps/node-backend/src/lib/calculations/recurrence.ts]]  
**Purpose:** Calculates next occurrence dates for recurring patterns. **One grammar, two steppers (2026-08-09):** the pattern grammar lives only in `parseRecurrenceStep`; both the Date-space stepper (`calculateNextDate`, used by `/execute` and `expandOccurrences`) and the string-space stepper (`nextOccurrenceYmd` + `fastForwardYmd`, used by `infoRepositoryPlanned`'s next-month expansion) dispatch off it, so a new pattern is added in exactly one place.

### Exported Functions

| Function               | Signature                                                    | Returns                                                                                     |
| ---------------------- | ------------------------------------------------------------ | ------------------------------------------------------------------------------------------- |
| `parseRecurrenceStep`  | `(pattern) => { unit: 'day'\|'month', amount } \| undefined` | The single grammar: named cadences + `every N days` (N ≥ 1)                                 |
| `calculateNextDate`    | `(currentDate, recurrencePattern) => Date \| null`           | Next occurrence (Date-space; month steps clamp in APP_TIMEZONE)                             |
| `nextOccurrenceYmd`    | `(ymd, pattern) => string \| undefined`                      | Next occurrence (string-space `YYYY-MM-DD`; pure calendar math, DST-proof)                  |
| `fastForwardYmd`       | `(ymd, pattern, targetYmd) => string`                        | Bulk-jumps a stale day-stepped anchor to ≥ 1 step before `targetYmd`; no-op for month steps |
| `expandOccurrences`    | `(row, horizonYmd, { maxOccurrences? }) => string[]`         | Horizon-inclusive occurrence list, base date first, default 500-cap                         |
| `isValidPattern`       | `(pattern) => boolean`                                       | Pattern validity (= `parseRecurrenceStep` succeeds)                                         |
| `getSupportedPatterns` | `() => string[]`                                             | `['daily', 'weekly', 'biweekly', 'monthly', 'quarterly', 'yearly']`                         |

> [!warning] Known (preserved) stepper divergence
> The two steppers agree except for day-based steps whose walk starts on a DST-offset (summer) anchor and crosses APP_TIMEZONE's fall-back transition: Date-space lands a calendar day early (daily repeats the transition day) while string-space stays calendar-exact. Pinned by `tests/services/recurrenceStepper.test.ts` and `tests/services/recurrenceExpandOccurrences.test.ts`; changing either side changes published schedules.

### Dependencies

- `lib/timezone.ts` (ADR-009 helpers) — otherwise pure, no IO/DB

---

## 15. recurringDetectionService.ts

**File:** [[apps/node-backend/src/services/recurringDetectionService.ts]]  
**Purpose:** Analyzes transaction history to automatically detect recurring payment patterns.

### Exported Functions

| Function                 | Signature                            | Returns                                   |
| ------------------------ | ------------------------------------ | ----------------------------------------- |
| `detectRecurringPattern` | `() => Promise<PatternSuggestion[]>` | Ranked suggestions with confidence scores |

### Detection Algorithm

1. **Group by Recipient:** Cluster transactions by recipient
2. **Compute Intervals:** Days between consecutive transactions
3. **Pattern Matching:** Match median interval against known patterns with tolerance windows:
   - Weekly: 7 ± 1 day
   - Biweekly: 14 ± 2 days
   - Monthly: 30 ± 3 days
   - Quarterly: 91 ± 5 days
   - Yearly: 365 ± 7 days
4. **Consistency Check:** >= 60% of intervals must match pattern tolerance
5. **Custom Intervals:** Coefficient of variation (`stdDev / avgInterval < 0.25`)
6. **Confidence Scoring:** `consistency × 0.5 + min(occurrences, 12) / 12 × 30 + (no changes ? 20 : 10)`
7. **Cross-Reference:** Check if pattern already tracked in `planned_transactions`

### Dependencies

- `connection.ts`, `logger.ts`

---

## 16. streamingImportService.js (Removed — 2026-05-29)

> [!warning] Deleted
> **Status:** File deleted. Superseded by `importPipeline` (Phase C). Functionality consolidated into unified import orchestrator.

**Previous Purpose:** Imported CSV transactions with real-time progress reporting via callbacks.

**Current Implementation:** `importPipeline` handles streaming imports via the **streaming endpoint** (`POST /api/import/csv/stream`). The pipeline's `runImportPipeline()` function accepts an `onProgress` callback (async) that propagates backpressure from `createSseWriter()` into the batch processing loop.

**Key features now in importPipeline:**

- **Phase-based Progress Events:** Staging → validating → matching → committing (not raw line counts)
- **Async Backpressure:** Progress callbacks are `await`-ed to propagate TCP socket backpressure
- **Chunked Commit:** Staging rows commit in chunks of 1000, each in one `BEGIN IMMEDIATE` transaction with a savepoint per row
- **Batch Persistence:** All imports tracked in `import_batches` table with `batchId`

See [[docs/features/import#streaming-import-with-server-sent-events-sse|Import Feature — Streaming Import]] for current implementation details.

---

## 17. lib/textNormalization.ts

**File:** [[apps/node-backend/src/lib/textNormalization.ts]]
**Purpose:** Normalizes and cleans text data for consistent matching across the application.

### Exported Functions

| Function                | Signature                         | Returns                        |
| ----------------------- | --------------------------------- | ------------------------------ |
| `cleanRecipientName`    | `(recipient: string) => string`   | Strips common prefixes         |
| `cleanKbcRecipientName` | `(recipient: string) => string`   | KBC-specific cleaning          |
| `normalizeToUppercase`  | `(name: string) => string`        | Trims and uppercases           |
| `normalizeForMatching`  | `(name: string) => string`        | Canonical form for matching    |
| `formatAmountString`    | `(amountStr: string) => number`   | European number format parsing |
| `extractCurrencyCode`   | `(currencyStr: string) => string` | 3-letter ISO code extraction   |

### Key Algorithms

- **Canonical Token Sorting:** `normalizeForMatching` produces order-independent matching: "Smith John" and "John Smith" both become "JOHN SMITH"
- **Initial Filtering:** Removes single-letter tokens (initials) but keeps single-digit tokens
- **European Number Parsing:** Distinguishes comma-as-decimal (1.234,56) from comma-as-thousands (1,234.56) based on position of last comma vs last dot

### Dependencies

- None (pure utility)

---

## 18. aiChatService.ts

**File:** [[apps/node-backend/src/services/aiChatService.ts]]  
**Purpose:** Orchestrates natural-language financial queries using a local Ollama LLM with tool-calling. Implements the agentic loop: user message → LLM → tool dispatch → result → assistant narrative.

### Exported Functions

| Function     | Signature                                                                    | Returns                                                      |
| ------------ | ---------------------------------------------------------------------------- | ------------------------------------------------------------ |
| `chat`       | `({ conversationId, message, model, signal }) => Promise<ChatTurn>`          | Full turn object (user + tool messages + assistant response) |
| `chatStream` | `({ conversationId, message, model, onEvent, signal }) => Promise<ChatTurn>` | Streams events + returns final turn                          |

### Architecture

1. **History Load** — fetch prior messages, trim to `aiChat.maxHistoryMessages` (default 20)
2. **Prompt Build** — assemble system prompt + tool schema + history + user message
3. **Tool Loop** — invoke Ollama `/api/chat`, parse response, dispatch matching tools up to `MAX_TOOL_ITERATIONS` (default 3)
4. **Persistence** — save user message, tool calls, tool results, and assistant response to `ai_messages` table
5. **Streaming** — if `onEvent` provided, emit `user_message`, `token`, `tool_call`, `tool_result`, `done` events

### Key Algorithms

- **Agentic Loop:** Tool-calling pattern — LLM receives tool registry as JSON Schema, selects by name + args, backend validates + executes, result fed back as `role: "tool"` message
- **Tool Dispatch:** `aiChat/tools/index.ts` dispatcher validates args against Zod schema, rejects unknown tool names with structured error
- **Context Trimming:** Message history trimmed from oldest to newest; tool-result payloads pruned to summaries only
- **Abort Handling:** `AbortSignal` passed through Ollama client; on abort, in-flight assistant message marked aborted

### Dependencies

- `ollamaClient` (HTTP wrapper for Ollama)
- `aiChatRepository` (conversation + message CRUD)
- `aiChat/tools/*` (expense, portfolio, planned, tax tools)
- `logger.ts`

### Configuration

| Env                    | Default                  | Purpose                            |
| ---------------------- | ------------------------ | ---------------------------------- |
| `AI_CHAT_ENABLED`      | `true`                   | Feature flag                       |
| `OLLAMA_URL`           | `http://localhost:11434` | Ollama base URL                    |
| `OLLAMA_DEFAULT_MODEL` | `llama3.2:3b`            | Fallback model                     |
| `AI_CHAT_RATE_LIMIT`   | `30/min`                 | Rate limit for `/api/ai/chat`      |
| `AI_CHAT_MAX_HISTORY`  | `20`                     | Max prior messages loaded per turn |

### Error Handling

Maps Ollama errors to `AiChatServiceError` with HTTP status (aiChatService.ts: `ABORTED` → 499,
every other `OllamaError` incl. `TIMEOUT`/`NETWORK_ERROR` → 502; a 504 remap of `TIMEOUT` onto
`UpstreamTimeoutError` semantics is a possible follow-up, not current behavior):

- `OLLAMA_UNREACHABLE` → 502
- `OLLAMA_TIMEOUT` → 502 (not 504 today)
- `VALIDATION_ERROR` (tool args) → 400
- `CONVERSATION_NOT_FOUND` → 404

---

## 19. Manual analysis services

**Files:** [[apps/node-backend/src/services/analysisCatalog.ts|analysisCatalog.ts]],
[[apps/node-backend/src/services/analysisExecutor.ts|analysisExecutor.ts]], and
[[apps/node-backend/src/services/savedAnalysisService.ts|savedAnalysisService.ts]]

**Purpose:** Compile allowlisted visual plans, execute bounded read-only SQL, and preserve reusable
analysis definitions and run state.

- `analysisCatalog` exposes four versioned datasets and compiles only declared fields, filters,
  groups, measures, order terms, and the validated many-to-one account join.
- `analysisExecutor` accepts one `SELECT` or `WITH` statement over declared approved views. It
  copies the rows of the named `vision_analysis_*` views from one read snapshot into a child
  process with an in-memory SQLite database (`analysisSandbox.ts`), which never sees the database
  file. One sandbox runs at a time. Limits are a 5 s statement timeout (then SQLSTATE `57014` and
  the process is killed), a 1,000-row cap and a 2 MB response cap.
- `savedAnalysisService` validates the shared analysis contract, appends immutable definition
  versions, and stores charts, parameters, source references, refresh status, failures, and the last
  usable result across budgeting, portfolio, research, and cross-workspace libraries.

See [[docs/features/analysis-workspace|Analysis Workspace]] and
[[docs/adr/144-isolated-manual-analysis-workspace|ADR-144]].

---

## Dependency Graph

```
Routes and startup callers
            |
            v
Top-level service facades and cross-domain orchestrators
            |
            v
Domain internals
  prices/ | portfolio/ | aiChat/ | importPipeline/
            |
            v
Repositories and external APIs

Pure calculations branch separately: services/calculations/ and lib/ are
framework-free and do not depend on repositories or external APIs.
```

## Service Classification

| Category                    | Services                                                                                                                                                                                                           |
| --------------------------- | ------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------ |
| **Pure Computation**        | `services/calculations/loanSchedule`, `services/calculations/forecast/*`, `lib/calculations/recurrence`, `lib/textNormalization`, `lib/filterBuilder`                                                              |
| **External Data**           | `belgianInflationService`, `currency/currencyConversionService`, `priceProviderService`                                                                                                                            |
| **Quote Management**        | `quoteBackfillService`                                                                                                                                                                                             |
| **Import Pipeline**         | `importPipeline` (unified orchestrator, phases stage/validate/match/commit), `bankAdapters`, `dataImportService` (reference data); `streamingImportService` and `rawTransactionImportService` deleted (2026-05-29) |
| **Data Quality**            | `deduplication`, `recurringDetectionService`, `recipientClusterService`, `recipientPatternService`                                                                                                                 |
| **Identity & Aggregations** | `recipientMergeService`, `aggregationRefresh`, `materializedViewService`                                                                                                                                           |
| **Performance**             | `portfolioPerformanceSnapshotService`                                                                                                                                                                              |
| **Manual analysis**         | `analysisCatalog`, `analysisExecutor`, `savedAnalysisService`                                                                                                                                                      |
| **Storage**                 | `attachmentService`, `transactionExport`                                                                                                                                                                           |
| **Selection**               | `bulkSelection` (resolves `ids[]` or `filter` for bulk endpoints)                                                                                                                                                  |
| **Observability**           | `providerHealthService`, `routeManifest`                                                                                                                                                                           |
| **AI & Natural Language**   | `aiChatService` (+ `aiChat/` subdirectory)                                                                                                                                                                         |

## Info Repository Refactor (Net Worth)

**Note (2026-04-16):** The `infoRepository.ts` underwent a major refactor for net worth computation:

- **Removed:** Old `getNetWorth()` function (~580 lines, involved network calls to price providers for real-time portfolio valuation)
- **Added:** New `getNetWorthFromSnapshots()` function (350 lines, reads pre-computed investment values from `portfolio_performance_snapshots`)

**Impact:** Net worth endpoint (`GET /api/info/net-worth`) no longer makes requests to price providers at query time. All investment values are pre-computed daily by the snapshot service and read directly from the database. This eliminates latency/network dependency at request time, making the endpoint consistently fast regardless of portfolio size or number of price providers.

See [[docs/features/net-worth|Net Worth Feature]] for details on the new snapshot-backed architecture.

---

## aggregationRefresh.ts (2026-04-29)

**File:** [[apps/node-backend/src/services/aggregationRefresh.ts]]  
**Purpose:** Manages debounced and deferred refresh scheduling for the summary tables (the former materialized views) without blocking server shutdown.

### Exported Functions

| Function                          | Signature             | Returns                                                        |
| --------------------------------- | --------------------- | -------------------------------------------------------------- |
| `refreshAggregations`             | `() => Promise<void>` | Awaits both materialized-view refresh and forecast-cache clear |
| `clearForecastMcCaches`           | `() => Promise<void>` | Awaits both forecast-cache invalidation attempts               |
| `scheduleAggregationRefresh`      | `() => void`          | Schedules MV refresh and a separate 1s forecast-cache clear    |
| `scheduleMaterializedViewRefresh` | `() => void`          | Schedules only the 5s/10s materialized-view refresh            |
| `cancelPendingAggregationRefresh` | `() => void`          | Clears the pending forecast-cache timer                        |

### Key Behavior

- **Independent debounce windows:** forecast cache invalidation uses a 1-second timer; materialized views use the service's 5-second trailing delay and 10-second maximum wait
- **Deferred refresh timing:** both timers are `.unref()`-ed so background scheduling does not hold the process open
- **Graceful shutdown** — `main.ts` calls `cancelPendingAggregationRefresh()` during shutdown to clear pending timers before exit
- **No blocking:** All timers are `.unref()`-ed, so SIGTERM exits cleanly even with pending aggregation work

### Dependencies

- `materializedViewService.ts`, `connection.ts`, `logger.ts`

---

## attachmentService.ts

**File:** [[apps/node-backend/src/services/attachmentService.ts]]
**Purpose:** Owns the on-disk lifecycle of receipt attachments — validation, hashed-path layout, mime detection, and cleanup on transaction delete.

| Function                            | Returns                                      |
| ----------------------------------- | -------------------------------------------- |
| `storeAttachment(txId, file, opts)` | Persisted attachment metadata                |
| `streamAttachment(attachmentId)`    | Readable stream + content-type for downloads |
| `removeAttachment(attachmentId)`    | Deletes row + file (idempotent)              |

**Dependencies:** `attachmentRepository.ts`, `connection.ts`, `node:fs/promises`, `crypto`. Lives behind `attachmentRateLimiter` (60 req/min, ADR-042).

---

## providerHealthService.ts

**File:** [[apps/node-backend/src/services/providerHealthService.ts]]
**Purpose:** Records success/error metrics for every external data source call and exposes on-demand probe endpoints for the admin observability hub (ADR-034).

| Function                                                                  | Returns                                  |
| ------------------------------------------------------------------------- | ---------------------------------------- |
| `recordSuccess(providerKey, latencyMs)` / `recordError(providerKey, err)` | void (fire-and-forget)                   |
| `probe(providerKey)`                                                      | `{ ok, latencyMs, statusCode }`          |
| `getSummary()`                                                            | rolling-window stats grouped by provider |

**Dependencies:** `providerHealthRepository.ts`, `connection.ts`, the price/inflation provider modules it instruments.

---

## recipientMergeService.ts

**File:** [[apps/node-backend/src/services/recipientMergeService.ts]]
**Purpose:** Transactional merge of duplicate recipients into a primary; rewrites transaction FKs, transfers bank-account ownership, and warms aggregations.

| Function                                     | Returns                        |
| -------------------------------------------- | ------------------------------ |
| `mergeRecipients(primaryId, duplicateIds[])` | `{ mergedInto, affectedRows }` |
| `unmergeRecipient(id)`                       | boolean                        |

**Dependencies:** `recipientRepository.ts`, `recipientBankAccountRepository.ts`, `transactionRepository.ts`, `aggregationRefresh.ts`.

---

## recipientClusterService.ts

**File:** [[apps/node-backend/src/services/recipientClusterService.ts]]
**Purpose:** Identifies merge-candidate clusters from the recipient list using normalized-name similarity + alias overlap; powers `GET /api/recipients/clusters` and the Recipients page suggestions UI.

| Function             | Returns                                     |
| -------------------- | ------------------------------------------- |
| `findClusters(opts)` | `Array<{ primary, members[], confidence }>` |

**Dependencies:** `recipientRepository.ts`, `lib/textNormalization.ts`.

---

## recipientPatternService.ts

**File:** [[apps/node-backend/src/services/recipientPatternService.ts]]
**Purpose:** Creates, previews, caches, and applies literal-prefix, glob, and regex recipient match patterns for the import pipeline.

| Function                                            | Returns                              |
| --------------------------------------------------- | ------------------------------------ |
| `loadActivePatterns()`                              | Active patterns ordered for matching |
| `applyPatterns(rawNames, patterns?)`                | Raw-name to recipient match map      |
| `suggestPatternFromNames(names)`                    | Suggested literal-prefix pattern     |
| `previewPatternMatches(pattern)`                    | Matching raw-name preview            |
| `createPattern` / `updatePattern` / `deletePattern` | Pattern lifecycle                    |
| `listPatternsForRecipient(recipientId)`             | Recipient pattern list               |

**Dependencies:** `connection.ts`, `logger.ts`, typed error classes.

---

## transactionExport.ts

**File:** [[apps/node-backend/src/services/transactionExport.ts]]
**Purpose:** Builds export SQL from route-validated filter models and streams transaction exports (CSV + NDJSON), including ownership of the repeatable-read, read-only snapshot used by `POST /api/transactions/bulk-export`. It resolves the fixed selection, counts it, paginates the source query, applies `escapeCsvValue` / formula-injection protection, and commits or rolls back before releasing the database client.

| Function                                      | Returns                                                     |
| --------------------------------------------- | ----------------------------------------------------------- |
| `streamCsvExport(res, filters)`               | builds the WHERE model and streams `text/csv`               |
| `streamNdjsonExport(res, filters)`            | builds the WHERE model and streams `application/x-ndjson`   |
| `buildIdListWhere(ids)`                       | `{ where }`: fixed-id export predicate (`sql` fragment)     |
| `streamBulkTransactionExport(res, selection)` | resolves and streams a bulk export in one database snapshot |

**Dependencies:** `database/connection.ts`, `bulkSelection.ts`, `lib/filterBuilder.ts`, `lib/csv.ts`, `lib/money.ts`, `calculations/portfolioMath.ts`, logger and typed errors.

---

## routeManifest.ts

**File:** [[apps/node-backend/src/services/routeManifest.ts]]
**Purpose:** Scans the live Express router stack and emits a static manifest of every registered route (method + path + description). Drives the admin `/admin/endpoints` page and the dev observability inspector's "top endpoints" view.

| Function             | Returns                                |
| -------------------- | -------------------------------------- |
| `buildManifest(app)` | `Array<{ method, path, description }>` |

**Dependencies:** Express internals only.

---

## filterBuilder.ts

**File:** [[apps/node-backend/src/lib/filterBuilder.ts]]
**Purpose:** Builds parameterised `WHERE` clauses for transaction queries from a normalised filter object. Single source of truth shared by list, export, bulk and aggregation paths to keep filter semantics consistent.

| Function                         | Returns                                         |
| -------------------------------- | ----------------------------------------------- |
| `buildTransactionWhere(filters)` | Kysely `sql` fragment with bound values         |
| `exclusionClauses(opts)`         | `{ joins, where, active }` Kysely `sql` fragments |

**Dependencies:** `kysely` (`sql` tag only), `lib/validation.ts`.

---

## bulkSelection.ts

**File:** [[apps/node-backend/src/services/bulkSelection.ts]]
**Purpose:** Resolves either an explicit `ids[]` (≤500) or a `filter` object (capped at 5000 matches) into a concrete transaction id set for the bulk endpoints (`bulk-update`, `bulk-delete`, `bulk-export`, `bulk-tag`).

| Function                                    | Returns                       |
| ------------------------------------------- | ----------------------------- |
| `resolveSelection({ ids?, filter? }, opts)` | `{ ids[], count, truncated }` |

**Dependencies:** `transactionRepository.ts`, `filterBuilder.ts`. See [[docs/features/bulk-actions|Bulk Actions Feature]].

---

---

## Route → Service Boundary (Enforced, June 2026)

**ADR:** [[docs/adr/067-enforce-route-service-boundary|ADR-067]]

All 15 Express route files now import **only** from `services/<domain>Service.ts` — never directly from repository modules. The ESLint rule `vision-local/no-repo-direct-from-route` is now an **ERROR** (previously `warn`).

### New Thin Seam Service Modules

14 new thin service files were added to complete the boundary. Each is a pass-through delegation layer that owns orchestration, validation helpers, and future expansion points:

| Service Module                             | Route it covers                                  | Scope                                                                                                           |
| ------------------------------------------ | ------------------------------------------------ | --------------------------------------------------------------------------------------------------------------- |
| `categoryService.ts`                       | `categories.ts`                                  | CRUD + merge delegation                                                                                         |
| `transactionService.ts`                    | `transactions.ts`                                | Create/update/delete orchestration, PATCH name resolution, transfer marking, and reconciliation scheduling      |
| `recipientService.ts`                      | `recipients.ts`                                  | CRUD + cluster/merge delegation                                                                                 |
| `recipientBankAccountService.ts`           | `recipientBankAccounts.ts`                       | Bank account CRUD                                                                                               |
| `savedChartsService.ts`                    | `savedCharts.ts`                                 | Chart config persistence                                                                                        |
| `infoService.ts`                           | `info/` route group                              | Summary/net-worth/monthly delegation                                                                            |
| `plannedTransactionService.ts`             | `plannedTransactions.ts`                         | Planned CRUD delegation plus atomic parent/tag/loan-schedule update orchestration                               |
| `settingsService.ts`                       | `settings.ts`                                    | Settings read/write                                                                                             |
| `splitService.ts`                          | `splits.ts`                                      | Split allocation/payment validation, owed projections, lifecycle transactions, and atomic audit orchestration   |
| `watchlistService.ts`                      | `watchlist.ts`                                   | Watchlist CRUD                                                                                                  |
| `attachmentRecordService.ts`               | `attachments.ts`                                 | Attachment metadata (complements `attachmentService.ts`)                                                        |
| `importBatchService.ts`                    | `importRoutes.ts`                                | Batch management plus transaction-preview grouping and totals                                                   |
| `portfolioImportBatchService.ts`           | `portfolioImportRoutes.ts`                       | Portfolio batch coordination plus investment/raw/cash preview grouping and totals                               |
| `routes/importBatchRoutes.ts`              | Both import routers                              | Shared batch list/detail/status-guard/rollback route registration; each router supplies its own rollback policy |
| `customParserConfigService.ts`             | `importRoutes.ts`                                | Named parser CRUD                                                                                               |
| `investmentService.ts`                     | `investments.ts` route                           | Investment endpoint validation, response shaping, caching, and repository coordination                          |
| `portfolio/portfolioTransactionService.ts` | Investment service and portfolio import pipeline | Portfolio transaction create/update orchestration; delegates normalized persistence to the repository           |

**Pre-existing substantial services** (not newly added) remain unchanged: `portfolioPerformanceSnapshotService`, `recipientMergeService`, `aiChatService`, `importPipeline`, `bankAdapters`, `priceProviderService`, `quoteBackfillService`, `currencyConversionService`, `aggregationRefresh`, `attachmentService`, `transactionExport`, `bulkSelection`, etc.

Portfolio transaction domain rules are kept beside the orchestrator in [[apps/node-backend/src/services/portfolio/portfolioTransactionRules.ts|portfolioTransactionRules.ts]]. This module owns payload normalization, buy/sell unit math, recurrence validation, and account-aware unit-history policy. One ordered unit-event read supplies assignment state, sell availability, and before/after partition-deficit comparison. New or worsened oversells are rejected; unchanged or improving legacy-invalid histories remain editable for repair. Repository modules expose only parameterized reads and writes needed to apply those rules.

`plannedTransactionService` owns input normalization and the transaction boundaries for create-with-tags/schedule, update-with-tags, loan schedule replacement, and idempotent execute-and-advance. `splitService` owns split allocation and payment policy, maps raw owed rows to API projections, and writes each lifecycle audit record in the same transaction as its mutation. The corresponding repositories expose parameterized reads/writes and transaction-client primitives only.

### What the Rule Enforces

```javascript
// routes/transactions.ts
// ✅ Allowed — import from service seam
import { createTransaction } from "../services/transactionService.ts";

// routes/transactions.ts
// ESLint ERROR — no-repo-direct-from-route
import { insertTransaction } from "../repositories/transactionRepository.ts";
```

The lint rule inspects the resolved import path: any file under `src/routes/` importing from `src/repositories/` triggers the error. Services may still import repositories freely.

---

## Repository → Service Boundary (Enforced, August 2026)

The inverse edge is now guarded too. `vision-local/no-service-import-from-repo` (an **ERROR** on `src/repositories/**/*.js`) fires when a repository imports from `services/`, which would let the data-access layer pull in service state — a rate cache, a logger, provider health, or a service that opens its own `withTransaction`.

```javascript
// repositories/tagRepository.ts
// ESLint ERROR — no-service-import-from-repo
import { convertToCurrency } from "../services/currency/currencyConversionService.ts";
```

The rule carries a **closed allowlist** (`SANCTIONED_REPO_SERVICE_IMPORTS` in `eslint.config.js`) pinning both the service module and the exact binding names, so it also fires when a sanctioned repository reaches for a _different_ service or _widens_ its import. The seven sanctioned importers and the reasoning behind each are documented in [[docs/reference/code-patterns|Code Patterns → Layering: repositories must not import services]]; the allowlist and that callout must be edited together. Do not add entries — put the helper in `lib/`, or lift the call into the service that calls the repository.

---

## Related Documentation

- [[docs/adr/006-three-layer-architecture|ADR-006: Three-Layer Architecture]]
- [[docs/adr/067-enforce-route-service-boundary|ADR-067: Enforced Route → Service Boundary]]
- [[docs/reference/code-patterns|Code Patterns]]
- [[docs/features/import|Import Feature]]
- [[docs/features/net-worth|Net Worth Feature]]
- [[docs/features/ai-chat|AI Chat Feature]]
- [[docs/integrations/price-providers|Price Providers]]
- [[docs/integrations/currency-conversion|Currency Conversion]]
- [[docs/integrations/bank-adapters|Bank Adapters]]
- [[docs/integrations/ollama|Ollama Integration]]

---
title: Repository Layer Reference
type: reference
status: active
date: 2026-12-23
updated: 2026-12-23
tags: [backend, repositories, reference, data-access, sqlite, phase-0, phase-1, phase-3, phase-3-1, phase-9, phase-q, decimal, money, recipient-groups]
aliases: [repositories, repository layer, data access, DAL, database access]
description: Complete reference for all 21 backend repository domains (plus infoRepository's 7 sub-modules and portfolioTransactionRepository's 3 split files). Phase 3.1: infoRepository split into 7 domain sub-modules with batch FX optimization. Phase Q: transactionRepository supports recipientGroupId filtering via filterBuilder.
related_code: ["apps/node-backend/src/repositories/"]
---

# Repository Layer Reference

> [!warning] Archived code
> This page describes the Electron and TypeScript app, which is archived in Git history
> ([[docs/adr/287-archive-the-javascript-code|ADR-287]]). Its paths and commands do not exist in
> the current tree. The app in this repository is the Swift app:
> [[docs/architecture/native-app|Vision Native App Architecture]].

> [!abstract] Purpose
> This document is a complete reference for every repository in the backend's data access layer. Each repository is documented with its purpose, exported methods, and key query patterns. Designed for **developers** adding features, **AI agents** analyzing code, and **computer scientists** studying data access patterns.

---

## Architecture Overview

The repository layer is the lowest layer in Vision's [[docs/adr/006-three-layer-architecture|three-layer architecture]], responsible for all SQL queries and database interactions.

```
Service Layer (business logic)
        │
        ▼
   Repository Layer ←── db.ts (Kysely builder) → connection.ts query() (SQLite writer and reader)
        │
        ▼
   SQLite database file (vision.sqlite3)
```

**Design principles:**

- Repositories are function modules — no classes
- Queries are built with Kysely's `db` (`database/db.ts`) over the generated `DB` types, or with
  Kysely's `sql` tag for analytical SQL; every value is bound as a parameter and executes through
  `query()` in `connection.ts` ([[docs/adr/226-kysely-query-builder|ADR-226]])
- Repositories return plain JavaScript objects, not domain models
- Error handling is delegated to the calling service/route
- Almost every repository read whose rows are used is checked against a zod row schema through
  `queryRows`/`queryOne`/`checkRows` (`database/rowContracts.ts`). Shared primitives and the
  ledger schemas live in `database/rowSchemas.ts`; the other schemas live per area in
  `database/rows/<area>.ts`. Not checked: rows that are never read, DDL and infrastructure
  queries, and run-time tables (the admin database editor, analysis custom SQL). Rows pass through
  unchanged; a mismatch throws `RowContractError` in every environment, because
  `PRODUCTION_DATA_CONTRACT_MODE` is `"throw"`. `requireRow(row, label)` asserts the single row of
  an `INSERT … RETURNING` ([[docs/adr/194-runtime-contracts-completion|ADR-194]]).
  `customParserConfigRepository` re-checks each stored
  `config_json` against the save-path schema of its kind with `checkDataContract`. See
  [[docs/reference/database-query-patterns#Row contracts (ADR-193)|Row contracts]] and
  [[docs/adr/193-zod-runtime-contracts|ADR-193]].

**Phase 0+ Note:** A few hot-path queries compile their Kysely query and run it through `queryPrepared()`, for example `transactionRepository.getById` (statement name `'tx_get_by_id'`) and the statistics queries in `infoRepositoryStatistics.ts`. On SQLite the name is ignored: `query()` itself keeps up to 400 prepared statements per connection, keyed by SQL text. See `apps/node-backend/src/database/connection.ts` for the implementation and [[docs/reference/database-query-patterns|Database Query Patterns]] for usage guidelines.

**Phase 9+ Note — Decimal Enforcement (Mandatory):** All repositories returning monetary values must coerce NUMERIC/DECIMAL columns on emit to eliminate IEEE 754 floating-point drift (the SQLite driver returns `DECIMAL_TEXT` columns as JS strings, as node-postgres returned NUMERIC, so nothing is lost before the decimal.ts pipeline). Two helpers in `packages/shared-utils/src/money.ts` (re-exported via `apps/node-backend/src/lib/money.ts`) cover the boundary:

- `numericColumn(v)` — converts a single NUMERIC value to number; `null`/`undefined` pass through unchanged; `''` → `undefined`
- `coerceNumericFields(row, fields)` — shallow-copy coercion of named columns via `numericColumn`; no-op on nullish rows

Enforced across all monetary API output paths (Phase 9 + June 2026 stragglers):

- `splitRepository.ts` — split amounts, outstanding balance
- `infoRepositoryBanks.ts`, `infoRepositoryHelpers.ts`, `infoRepositoryMonthly.ts` — balance, total, running sums
- `portfolioTransactionRepository.ts` / `portfolioTxRepo.reads.ts` + `portfolioTxRepo.writes.ts` — amounts, units, fees, taxes, fx_rate_to_eur, getSummary totals
- `investmentRepository.ts` — current_price, interest_rate, cadastral_income, municipality_tax_rate (all read paths + create/update/updatePrice return through getById)
- `watchlistRepository.ts` — target_price

See [[docs/adr/021-decimal-arithmetic-for-monetary-values|ADR-021]] and [[docs/reference/code-patterns#money-utility-pattern-phase-9--june-2026|Money Utility Pattern]] for guidance.

---

## 1. transactionRepository.ts

**File:** [[apps/node-backend/src/repositories/transactionRepository.ts]]  
**Purpose:** CRUD operations for the `transactions` table with filtering, pagination, and virtual table support.

### Exported Methods

| Method             | Signature                                                                  | Returns                         |
| ------------------ | -------------------------------------------------------------------------- | ------------------------------- |
| `getAll`           | `(opts: { filters?, limit?, offset?, sort? }) => Promise<Transaction[]>`   | Filtered transaction list       |
| `getCount`         | `(opts: { filters? }) => Promise<number>`                                  | Total count matching filters    |
| `getAllWithCount`  | `(opts: { filters?, limit?, offset?, sort? }) => Promise<{ rows, total }>` | Paginated results with total    |
| `getUncategorised` | `(opts: { limit?, offset? }) => Promise<Transaction[]>`                    | Transactions without categories |
| `getById`          | `(id: number) => Promise<Transaction \| null>`                             | Single transaction or null      |
| `create`           | `(data: TransactionCreate) => Promise<Transaction>`                        | Created transaction             |
| `update`           | `(id: number, fields: Partial<Transaction>) => Promise<Transaction>`       | Updated transaction             |
| `hardDelete`       | `(id: number) => Promise<boolean>`                                         | Deletion success                |

### Key Query Patterns

- **Dynamic WHERE Building:** Constructs filter clauses from `opts.filters` object (date range, category, recipient, amount, bank account, currency, active status)
- **Pagination:** `LIMIT/OFFSET`, with the total as a **separate count query** issued in parallel with the row query (`getAllWithCount`). `COUNT(*) OVER ()` was removed: the window function forced the planner to materialize and sort the whole filtered join before `LIMIT` on every page. Same `WHERE`, so the total is unchanged.
- **Count join sets:** `getUncategorisedWithCount`'s total CTE counts over a **reduced** join set (`LEFT JOIN recipients r` only) rather than the full 6-way `TRANSACTION_JOINS` the row query uses for its labels. `r` is the one alias `buildTransactionWhere` can reference (`recipientName`'s `r.name ILIKE`); the other five are projection-only and a count selects no labels. All six are `LEFT JOIN`s onto a **primary key**, so dropping the unreferenced ones can neither drop nor duplicate a row — the count is identical.
- **Soft Delete:** Sets `is_active = false`, rather than deleting the row
- **Recipient Group Filtering (Phase Q):** Supports `recipientGroupId` via `filterBuilder` to resolve full primary-recipient groups with an indexable semi-join on `recipients`; enables linked-recipient transaction discovery in OwesPage

### Dependencies

- `connection.ts`
- `filterBuilder.ts` (Phase Q)
- `rowContracts.ts` + `rowSchemas.ts` (ADR-193 row checks)

---

## 2. recipientRepository.ts

**File:** [[apps/node-backend/src/repositories/recipientRepository.ts]]  
**Purpose:** CRUD for `recipients` table with merge/unmerge, alias management, and name-based matching.

### Exported Methods

| Method             | Signature                                                        | Returns                      |
| ------------------ | ---------------------------------------------------------------- | ---------------------------- |
| `getAll`           | `(opts: { filters?, limit?, offset? }) => Promise<Recipient[]>`  | Filtered recipient list      |
| `getCount`         | `(opts: { filters? }) => Promise<number>`                        | Total count matching filters |
| `getById`          | `(id: number) => Promise<Recipient \| null>`                     | Single recipient or null     |
| `getByName`        | `(name: string) => Promise<Recipient \| null>`                   | Recipient by exact name      |
| `createOrGet`      | `(data: { name, ... }) => Promise<{ recipient, created }>`       | Existing or new recipient    |
| `update`           | `(id: number, fields: Partial<Recipient>) => Promise<Recipient>` | Updated recipient            |
| `hardDelete`       | `(id: number) => Promise<boolean>`                               | Deletion success             |
| `mergeRecipients`  | `(primaryId: number, aliasIds: number[]) => Promise<number[]>`   | Merged alias IDs             |
| `unmergeRecipient` | `(id: number) => Promise<boolean>`                               | Unmerge success              |
| `getAliases`       | `(primaryId: number) => Promise<Recipient[]>`                    | Alias recipients             |

### Key Query Patterns

- **Optimistic Upsert:** `INSERT ... ON CONFLICT (normalized_name) DO NOTHING RETURNING id`
- **Merge Operation:** Updates `primary_id` on alias recipients, transfers transaction associations
- **Normalized Name Matching:** Uses `normalizeForMatching()` for case-insensitive, order-independent matching

### Dependencies

- `connection.ts`
- `textNormalization.ts`

---

## 3. categoryRepository.ts

**File:** [[apps/node-backend/src/repositories/categoryRepository.ts]]  
**Purpose:** CRUD for `categories` table with hierarchical `GENERAL:DETAIL` structure and recipient assignment.

### Exported Methods

| Method               | Signature                                                         | Returns                  |
| -------------------- | ----------------------------------------------------------------- | ------------------------ |
| `getAll`             | `(opts: { filters?, limit?, offset? }) => Promise<Category[]>`    | Category list            |
| `getCount`           | `(opts: { filters? }) => Promise<number>`                         | Total count              |
| `getById`            | `(id: number) => Promise<Category \| null>`                       | Single category or null  |
| `getByGeneralDetail` | `(general: string, detail: string) => Promise<Category \| null>`  | Category by parts        |
| `createOrGet`        | `(data: { general, detail }) => Promise<{ category, created }>`   | Existing or new category |
| `update`             | `(id: number, fields: Partial<Category>) => Promise<Category>`    | Updated category         |
| `hardDelete`         | `(id: number) => Promise<boolean>`                                | Deletion success         |
| `assignToRecipients` | `(categoryId: number, recipientIds: number[]) => Promise<number>` | Assignment count         |

### Key Query Patterns

- **General/Detail Split:** Categories stored as separate columns, joined with `:` for display
- **Assignment Table:** Many-to-many via `category_recipients` junction table

### Dependencies

- `connection.ts`

---

## 4. plannedTransactionRepository.ts

**File:** [[apps/node-backend/src/repositories/plannedTransactionRepository.ts]]  
**Purpose:** Parameterized persistence for `planned_transactions`, recurrence records, tags, executions, and loan schedules. Cross-entity update orchestration lives in `plannedTransactionService.ts`.

### Exported Methods

| Method                                  | Signature                                                                     | Returns                        |
| --------------------------------------- | ----------------------------------------------------------------------------- | ------------------------------ |
| `getAll`                                | `(opts: { filters?, limit?, offset? }) => Promise<{ items, total }>`          | Paginated planned transactions |
| `getById`                               | `(id: number) => Promise<PlannedTransaction \| null>`                         | Single planned transaction     |
| `hardDelete`                            | `(id: number) => Promise<boolean>`                                            | Deletion success               |
| `addExecution`                          | `(plannedTransactionId: number, txId: number, date: string) => Promise<void>` | Record execution               |
| `insertPlannedTransactionInTransaction` | `(client, data) => Promise<number>`                                           | Insert and return ID           |
| `applyPlannedFieldUpdate`               | `(client, id, fields) => Promise<boolean>`                                    | Parameterized parent update    |
| `replaceLoanScheduleInTransaction`      | `(client, id, schedule) => Promise<void>`                                     | Replace loan amortization      |
| `insertExecutionInTransaction`          | `(client, plannedId, transactionId, date) => Promise<boolean>`                | Idempotent execution insert    |
| `inheritTransactionTagsInTransaction`   | `(client, transactionId, tagIds) => Promise<void>`                            | Copy execution tags            |

The repository exports client-aware primitives for service-owned atomic work. `plannedTransactionService` composes creation, tag replacement, loan-schedule replacement, and execute-and-advance operations into transactions; the repository does not choose those workflows.

### Key Query Patterns

- **Recurrence Storage:** JSON field for recurrence pattern configuration
- **Loan Schedule:** Separate `loan_schedule` table linked to planned transaction
- **Execution Tracking:** `planned_executions` junction table tracks which planned transactions created which actual transactions

### Dependencies

- `connection.ts`
- `rowContracts.ts` + `rowSchemas.ts` (ADR-193 row checks)

---

## 5. recipientBankAccountRepository.ts

**File:** [[apps/node-backend/src/repositories/recipientBankAccountRepository.ts]]  
**Purpose:** CRUD for `recipient_bank_accounts` table with IBAN validation and primary account management.

### Exported Methods

| Method           | Signature                                                                     | Returns                |
| ---------------- | ----------------------------------------------------------------------------- | ---------------------- |
| `getAll`         | `(opts: { recipientId? }) => Promise<RecipientBankAccount[]>`                 | Bank account list      |
| `getById`        | `(id: number) => Promise<RecipientBankAccount \| null>`                       | Single account or null |
| `getByRecipient` | `(recipientId: number) => Promise<RecipientBankAccount[]>`                    | Accounts for recipient |
| `create`         | `(data: BankAccountCreate) => Promise<RecipientBankAccount>`                  | Created account        |
| `update`         | `(id: number, fields: Partial<BankAccount>) => Promise<RecipientBankAccount>` | Updated account        |
| `hardDelete`     | `(id: number) => Promise<boolean>`                                            | Deletion success       |

### Key Query Patterns

- **IBAN Normalization:** Stored uppercase, no spaces
- **Primary Flag:** Boolean `is_primary` per recipient (enforced at application level)

### Dependencies

- `connection.ts`
- ~~`iban.js`~~ (deleted 2026-05-29; IBAN validation now handled inline)

---

## 6. investmentRepository.ts

**File:** [[apps/node-backend/src/repositories/investmentRepository.ts]]  
**Purpose:** CRUD for the canonical flat `investments` table after ADR-109 conversion.

### Exported Methods

| Method       | Signature                                                           | Returns                                    |
| ------------ | ------------------------------------------------------------------- | ------------------------------------------ |
| `getAll`     | `(opts: { assetClass?, limit?, offset? }) => Promise<Investment[]>` | Investment list                            |
| `getCount`   | `(opts: { assetClass? }) => Promise<number>`                        | Total count                                |
| `getById`    | `(id: number) => Promise<Investment \| null>`                       | Single investment or null                  |
| `create`     | `(data: InvestmentCreate) => Promise<Investment>`                   | Created investment (routes to child table) |
| `update`     | `(id: number, fields: Partial<Investment>) => Promise<Investment>`  | Updated investment                         |
| `hardDelete` | `(id: number) => Promise<boolean>`                                  | Deletion success                           |

### Key Query Patterns

- **Flat table:** Reads and writes target `investments`; `asset_class` selects validation rules, not a child table.
- **NUMERIC Coercion (June 2026):** `coerceNumericFields(row, ['current_price', 'interest_rate', 'cadastral_income', 'municipality_tax_rate'])` is applied via `mapInvestmentRow` on every emitted row.

### Dependencies

- `connection.ts`
- `../lib/money.ts` (`coerceNumericFields`)

---

## 7. portfolioTransactionRepository.ts

**File:** [[apps/node-backend/src/repositories/portfolioTransactionRepository.ts]]  
**Purpose:** Parameterized persistence for the flat `portfolio_transactions` table. Portfolio transaction normalization, buy/sell math, recurrence hygiene, and sell-availability policy live in the portfolio transaction service.

### Exported Methods

| Method         | Signature                                                                              | Returns                     |
| -------------- | -------------------------------------------------------------------------------------- | --------------------------- |
| `getAll`       | `(opts: { investmentId?, type?, limit?, offset? }) => Promise<PortfolioTransaction[]>` | Portfolio transaction list  |
| `getById`      | `(id: number) => Promise<PortfolioTransaction \| null>`                                | Single transaction or null  |
| `insert`       | `(data: NormalizedPortfolioTransaction) => Promise<PortfolioTransaction>`              | Inserted transaction        |
| `updateFields` | `(id: number, fields, unchanged?) => Promise<PortfolioTransaction \| null>`            | Updated transaction or null |
| `hardDelete`   | `(id: number) => Promise<boolean>`                                                     | Deletion success            |

### Key Query Patterns

- **Flat table:** Migration 0087 converted legacy inheritance installs; reads and writes target `portfolio_transactions` directly.
- **Units Tracking:** `units`, `price_per_unit`, `total_amount` for unit-based assets
- **NUMERIC Coercion (June 2026):** `mapPortfolioTxRow` (exported from `portfolioTxRepo.reads.ts`) coerces `['amount', 'units', 'price_per_unit', 'fees', 'taxes', 'fx_rate_to_eur']` on every row; reused in `portfolioTxRepo.writes.ts` so write paths are also coerced. `getSummary` additionally coerces totals (`total_amount`, `total_units`, `total_fees`, `total_taxes`) and applies `parseInt` to `count`.

### Dependencies

- `connection.ts`
- `../lib/money.ts` (`coerceNumericFields`)

---

## 8. watchlistRepository.ts

**File:** [[apps/node-backend/src/repositories/watchlistRepository.ts]]  
**Purpose:** CRUD for `watchlist` table — track symbols without owning them.

### Exported Methods

| Method            | Signature                                                              | Returns                      |
| ----------------- | ---------------------------------------------------------------------- | ---------------------------- |
| `getAll`          | `(opts: { limit?, offset?, assetClass? }) => Promise<Watchlist[]>`     | Watchlist items              |
| `getAllWithCount` | `(opts: { limit?, offset?, assetClass? }) => Promise<{ rows, total }>` | Paginated results with total |
| `getCount`        | `(opts: { assetClass? }) => Promise<number>`                           | Total count                  |
| `getById`         | `(id: number) => Promise<Watchlist \| null>`                           | Single item or null          |
| `create`          | `(data: WatchlistCreate) => Promise<Watchlist>`                        | Created item                 |
| `update`          | `(id: number, fields: Partial<Watchlist>) => Promise<Watchlist>`       | Updated item                 |
| `delete`          | `(id: number) => Promise<boolean>`                                     | Deletion success             |

### Key Query Patterns

- **NUMERIC Coercion (June 2026):** `coerceNumericFields(row, ['target_price'])` via `mapWatchlistRow` on every emitted row. `current_price` and `price_change` are not stored in this table — they are appended by the route from the price provider.

### Dependencies

- `connection.ts`
- `../lib/money.ts` (`coerceNumericFields`)

---

## 9. splitRepository.ts

**File:** [[apps/node-backend/src/repositories/splitRepository.ts]]  
**Purpose:** Parameterized persistence and row mapping for transaction splits, payments, outstanding rows, settlements, exports, and audit records. `splitService.ts` owns lifecycle policy and orchestration.

### Exported Methods

| Method                         | Signature                                                                                | Returns                |
| ------------------------------ | ---------------------------------------------------------------------------------------- | ---------------------- |
| `getTransactionSplitTotals`    | `(transactionId: number) => Promise<{ transaction_total, current_split_total } \| null>` | Split totals           |
| `createSplit`                  | `({ transaction_id, recipient_id, amount, note }) => Promise<Split>`                     | Created split          |
| `getSplitsByTransaction`       | `(transactionId: number) => Promise<Split[]>`                                            | Splits for transaction |
| `getOwedSummaryRows`           | `() => Promise<SplitOutstandingRow[]>`                                                   | Raw owed summary rows  |
| `getOwedByRecipientRows`       | `(recipientId: number) => Promise<OwedSplitDetailRow[]>`                                 | Raw owed detail rows   |
| `getOwedExportRowsByRecipient` | `(recipientId: number) => Promise<OwedExportRow[]>`                                      | CSV export rows        |
| `getPayments`                  | `(splitId: number) => Promise<Payment[]>`                                                | Payments for split     |
| `settleSplit`                  | `(splitId: number) => Promise<Split>`                                                    | Settled split          |
| `settleAllByRecipient`         | `(recipientId: number) => Promise<{ settled_count: number }>`                            | Bulk settle count      |
| `deleteSplit`                  | `(splitId: number) => Promise<boolean>`                                                  | Deletion success       |

### Key Query Patterns

- **Owed Aggregation:** SQL returns aggregate/detail rows; `splitService` performs money-safe projections and remaining-balance calculations
- **Client-aware primitives:** The payment-cap read, inserts, conditional settlement, and audit inserts accept a transaction client so the service can make each lifecycle mutation atomic
- **Partial Payments:** Multiple payments per split tracked in `split_payments` table

### Dependencies

- `connection.ts`
- `rowContracts.ts` + `rowSchemas.ts` (ADR-193 row checks)

---

## 10. settingsRepository.ts

**File:** [[apps/node-backend/src/repositories/settingsRepository.ts]]  
**Purpose:** Key-value settings storage with JSON serialization.

### Exported Methods

| Method    | Signature                                          | Returns                    |
| --------- | -------------------------------------------------- | -------------------------- |
| `get`     | `(key: string) => Promise<any>`                    | Setting value or undefined |
| `set`     | `(key: string, value: any) => Promise<void>`       | Set single setting         |
| `setMany` | `(settings: Record<string, any>) => Promise<void>` | Bulk upsert                |
| `getAll`  | `() => Promise<Record<string, any>>`               | All settings as object     |
| `delete`  | `(key: string) => Promise<boolean>`                | Deletion success           |

### Key Query Patterns

- **JSON Storage:** Values stored as JSONB in `user_settings` table
- **Upsert Pattern:** `INSERT ... ON CONFLICT (key) DO UPDATE SET`

### Dependencies

- `connection.ts`

---

## 11. savedChartsRepository.ts

**File:** [[apps/node-backend/src/repositories/savedChartsRepository.ts]]  
**Purpose:** CRUD for `saved_charts` table — user-configurable chart configurations.

Filter identifiers are stored in the three normalized `saved_chart_*` membership tables. The
repository aggregates them into the existing sorted array fields on reads. Create and update use
one transaction; update locks the chart row before replacing only the membership sets present in
the patch. Foreign keys provide deletion cleanup and reject stale concurrent selections.

### Exported Methods

| Method       | Signature                                                          | Returns              |
| ------------ | ------------------------------------------------------------------ | -------------------- |
| `getAll`     | `() => Promise<SavedChart[]>`                                      | All saved charts     |
| `getById`    | `(id: number) => Promise<SavedChart \| null>`                      | Single chart or null |
| `create`     | `(data: SavedChartCreate) => Promise<SavedChart>`                  | Created chart        |
| `update`     | `(id: number, fields: Partial<SavedChart>) => Promise<SavedChart>` | Updated chart        |
| `hardDelete` | `(id: number) => Promise<boolean>`                                 | Deletion success     |

### Dependencies

- `connection.ts`

---

## 12. rawTransactionRepository (Removed)

> [!note] Removed
> `rawTransactionRepository` no longer exists in `apps/node-backend/src/repositories/`; the description below is historical.

**File:** `apps/node-backend/src/repositories/rawTransactionRepository.js` (removed)  
**Purpose:** Manages raw transaction data in bank-specific tables for audit trail and deduplication.

### Exported Methods

| Method       | Signature                                                             | Returns                     |
| ------------ | --------------------------------------------------------------------- | --------------------------- |
| `getAll`     | `(opts: { bankName?, limit?, offset? }) => Promise<RawTransaction[]>` | Raw transaction list        |
| `getByHash`  | `(hash: string) => Promise<RawTransaction \| null>`                   | Transaction by SHA-256 hash |
| `insert`     | `(data: RawTransactionCreate) => Promise<RawTransaction>`             | Inserted raw transaction    |
| `hardDelete` | `(id: number) => Promise<boolean>`                                    | Deletion success            |

### Key Query Patterns

- **Bank-Specific Tables:** Separate tables per bank (`raw_belfius`, `raw_revolut`, etc.) for raw CSV data
- **Hash-based Dedup:** SHA-256 hash of raw CSV line prevents re-importing same data
- **Reference Linking:** `transaction_raw_references` table links raw rows to normalized transactions

### Dependencies

- `connection.ts`

---

## 13. infoRepository.ts (Composite Module — Phase 3.1)

**File:** [[apps/node-backend/src/repositories/infoRepository.ts]]  
**Purpose:** Barrel module (37 lines) that re-exports analytics and statistics repositories organized by domain. Originally 1445-line monolithic repository; refactored in Phase 3.1 into 7 domain-specific sub-repositories for improved maintainability and separation of concerns.

**Phase 3.1 Refactoring (2026-04-23):**

- Monolithic 1445-line `infoRepository.ts` split into domain-organized sub-modules
- Batch FX conversion optimization: combined N-row groups into single `convertRowsToEur` call with one `exchange_rates` query, eliminating redundant per-group lookups
- `getCashflowComparison`: 4 sequential queries → `Promise.all` + 1 batch FX call (saved 3 `exchange_rates` queries)
- `getAverageVsCurrentSpending`: 2 sequential queries → `Promise.all` (FX already cached)
- `getBankBalances`: 2 sequential queries → `Promise.all` + 1 batch FX call (saved 1 `exchange_rates` query)
- All 1223 tests pass; API contracts unchanged

### Domain Sub-Repositories

| Sub-Module                    | File                                                                 | Lines | Purpose                                                                                                                                                                     |
| ----------------------------- | -------------------------------------------------------------------- | ----- | --------------------------------------------------------------------------------------------------------------------------------------------------------------------------- |
| `infoRepositoryHelpers.ts`    | `[[apps/node-backend/src/repositories/infoRepositoryHelpers.ts]]`    | 268   | Repository-specific MV cache, aggregation, category, row-mapping, and currency-conversion helpers; compatibility re-exports point generic helpers to their canonical owners |
| `statisticsRepository`        | `[[apps/node-backend/src/repositories/infoRepositoryStatistics.ts]]` | 186   | `getStatistics`, `getCategoryBreakdown`, `getBanks`, `getTransactionCount`, `getTransactionSummary`                                                                         |
| `monthlyRepository`           | `[[apps/node-backend/src/repositories/infoRepositoryMonthly.ts]]`    | 484   | `getMonthlyFinancialSummary`, `getAverageVsCurrentSpending`, `getCashflowComparison`; uses batch FX conversion and parallel queries                                         |
| `banksRepository`             | `[[apps/node-backend/src/repositories/infoRepositoryBanks.ts]]`      | 145   | `getBankBalances`; uses batch FX conversion and parallel queries                                                                                                            |
| `netWorthRepository`          | `[[apps/node-backend/src/repositories/infoRepositoryNetWorth.ts]]`   | 559   | `getNetWorthFromSnapshots` with snapshot-based valuation and spike sanitization                                                                                             |
| `plannedRepository`           | `[[apps/node-backend/src/repositories/infoRepositoryPlanned.ts]]`    | 94    | `getPlannedExpensesNextMonth`                                                                                                                                               |
| `recipientInsightsRepository` | `[[apps/node-backend/src/repositories/infoRepositoryRecipients.ts]]` | 124   | `getRecipientInsights`                                                                                                                                                      |

### Barrel Module Exports

The main `infoRepository.ts` file:

- Re-exports `clearMvCache` from helpers for cache invalidation
- Assembles all sub-repos into a single `infoRepository` object with all methods
- Supports both `export default infoRepository` and `export const infoRepository` for backward compatibility
- All 9 existing consumer files import unchanged from `infoRepository.ts`; internal organization is transparent

### Original Exported Methods (Now Delegated)

| Method                        | Delegated To                | Signature                                     | Returns                          |
| ----------------------------- | --------------------------- | --------------------------------------------- | -------------------------------- |
| `getStatistics`               | statisticsRepository        | `() => Promise<Statistics>`                   | General statistics               |
| `getBanks`                    | statisticsRepository        | `() => Promise<Bank[]>`                       | Supported bank list              |
| `getTransactionSummary`       | statisticsRepository        | `(filters?) => Promise<TransactionSummary>`   | Filtered transaction summary     |
| `getMonthlyFinancialSummary`  | monthlyRepository           | `() => Promise<MonthlySummary[]>`             | Monthly income/expense           |
| `getCategoryBreakdown`        | statisticsRepository        | `() => Promise<CategoryBreakdown[]>`          | Spending by category             |
| `getBankBalances`             | banksRepository             | `(targetCurrency?) => Promise<BankBalance[]>` | Bank balances with FX conversion |
| `getNetWorthFromSnapshots`    | netWorthRepository          | `(currency?) => Promise<NetWorth>`            | Net worth with daily breakdown   |
| `getRecipientInsights`        | recipientInsightsRepository | `(currency?) => Promise<RecipientInsight[]>`  | Recipient analytics              |
| `getAverageVsCurrentSpending` | monthlyRepository           | `() => Promise<...>`                          | Average vs. current spending     |
| `getCashflowComparison`       | monthlyRepository           | `() => Promise<...>`                          | Cashflow period comparison       |
| `getPlannedExpensesNextMonth` | plannedRepository           | `() => Promise<...>`                          | Planned expenses forecast        |
| `clearMvCache`                | helpers                     | `() => void`                                  | Clear the summary-table availability cache |

### Key Query Patterns (Unified)

- **Summary tables:** The monthly and statistics fast paths read `mv_monthly_summary` and `mv_category_totals` when `mvAvailable()` reports them filled, and fall back to live SQL otherwise
- **FX Conversion:** Multi-currency endpoints support `targetCurrency` parameter with date-aware historical rate fallback
- **Batch FX Optimization (Phase 3.1):** `batchConvertGroupsWithHistoricalRateFallback()` helper in `infoRepositoryHelpers.ts` combines N row groups into 1 `convertRowsToEur` call, eliminating redundant `exchange_rates` queries per group
- **Parallel Query Execution:** `Promise.all` for independent queries (`getMonthlyFinancialSummary`, `getCashflowComparison`, `getBankBalances`, `getAverageVsCurrentSpending`)
- **Spike Sanitization:** `getNetWorthFromSnapshots` applies `sanitizeIsolatedDailyInvestmentSpikes()` from `lib/calculations/netWorthSanitizer.ts`; the wrapper delegates needle detection and numeric smoothing to `lib/calculations/valueSpikeSanitizer.ts`, then recomputes the corrected row's net worth with liabilities included
- **Complex Aggregations:** CTEs with window functions for recipient insights and category breakdowns
- **Shared Utilities:** `infoRepositoryHelpers.ts` centralizes repository-specific MV caching, aggregation, category merging, row mapping, and currency conversion fallback. Generic date keys live in `lib/dateKeys.ts`; date serialization in `lib/dateFormat.ts`; numeric rounding in `lib/money.ts`.

### Dependencies (All Sub-Modules)

- `connection.ts`
- `currencyConversionService.ts` (for FX conversions)
- `infoRepositoryHelpers.ts` (repository aggregation helpers and MV cache)
- `lib/dateKeys.ts`, `lib/dateFormat.ts`, and `lib/money.ts` (generic formatting and rounding)
- `lib/calculations/valueSpikeSanitizer.ts` (shared numeric needle rule) and `lib/calculations/netWorthSanitizer.ts` (net-worth recomputation wrapper)

---

## Repository Dependency Map

```
database/db.ts (Kysely builder) ──→ connection.ts query() (SQLite writer and reader)
    │
    ├── transactionRepository
    ├── recipientRepository ──→ textNormalization
    ├── categoryRepository
    ├── plannedTransactionRepository
    ├── recipientBankAccountRepository ──→ iban
    ├── investmentRepository
    ├── portfolioTransactionRepository
    ├── watchlistRepository
    ├── splitRepository
    ├── settingsRepository
    ├── savedChartsRepository
    ├── rawTransactionRepository
    │
    └── infoRepository (barrel, Phase 3.1 refactor) ──→ currencyConversionService
            │
            ├─→ infoRepositoryHelpers (repository helpers: mvCache, aggregation/category/FX helpers,
            │                          batchConvertGroupsWithHistoricalRateFallback for batch FX optimization)
            ├─→ lib/dateKeys + lib/dateFormat + lib/money (generic date and rounding helpers)
            ├─→ lib/calculations/netWorthSanitizer ──→ valueSpikeSanitizer (shared needle rule)
            │
            ├─→ infoRepositoryStatistics (getStatistics, getCategoryBreakdown, getBanks, getTransactionCount, getTransactionSummary)
            │       └→ connection.ts
            │
            ├─→ infoRepositoryMonthly (getMonthlyFinancialSummary, getAverageVsCurrentSpending, getCashflowComparison)
            │       ├→ connection.ts
            │       └→ batchConvertGroupsWithHistoricalRateFallback (batch FX + parallel queries)
            │
            ├─→ infoRepositoryBanks (getBankBalances)
            │       ├→ connection.ts
            │       └→ batchConvertGroupsWithHistoricalRateFallback (batch FX + parallel queries)
            │
            ├─→ infoRepositoryNetWorth (getNetWorthFromSnapshots)
            │       └→ connection.ts
            │
            ├─→ infoRepositoryPlanned (getPlannedExpensesNextMonth)
            │       └→ connection.ts
            │
            └─→ infoRepositoryRecipients (getRecipientInsights)
                    └→ connection.ts
```

## Common Patterns

### Pagination Pattern

All list repositories support pagination via `LIMIT/OFFSET` with total count:

```javascript
// Pattern A: Separate count query
const total = await getCount(filters);
const rows = await getAll({ ...filters, limit, offset });

// Pattern B: Window function (single query)
const { rows, total } = await getAllWithCount({ filters, limit, offset });
```

The SQL below is what the Kysely builder emits; repositories write it with `db.insertInto(...)`,
`db.updateTable(...)` and so on rather than as query strings.

### Optimistic Upsert Pattern

```sql
INSERT INTO table (columns)
VALUES ($1, $2, ...)
ON CONFLICT (unique_constraint) DO NOTHING
RETURNING id
```

### Soft Delete Pattern

Uses the `is_active` flag instead of `DELETE`:

```sql
UPDATE transactions SET is_active = false WHERE id = $1
```

## 14. tagRepository.ts

**File:** [[apps/node-backend/src/repositories/tagRepository.ts]]
**Purpose:** CRUD for the `tags` table (orthogonal labelling dimension, ADR-052). Soft-delete via `is_active=false`.

| Method                                                                | Returns                   |
| --------------------------------------------------------------------- | ------------------------- |
| `getAll({ isActive? })`                                               | tag list                  |
| `findOrCreateBySlug(name, color)`                                     | upsert by normalised slug |
| `update(id, fields)`                                                  | updated tag               |
| `softDelete(id)`                                                      | boolean                   |
| `attachToTransactions(tagIds, txIds)` / `detachFromTransactions(...)` | join-table maintenance    |

---

## 15. attachmentRepository.ts

**File:** [[apps/node-backend/src/repositories/attachmentRepository.ts]]
**Purpose:** Persists receipt attachment metadata (stored path, mime type, size). The on-disk file lifecycle lives in [[apps/node-backend/src/services/attachmentService.ts|attachmentService.ts]].

| Method                                    | Returns     |
| ----------------------------------------- | ----------- |
| `insert(metadata)`                        | created row |
| `getById(id)` / `listByTransaction(txId)` | rows        |
| `delete(id)`                              | boolean     |

---

## 16. importBatchRepository.ts

**File:** [[apps/node-backend/src/repositories/importBatchRepository.ts]]
**Purpose:** Persists `import_batches` + `import_rows` for the import pipeline (stage / validate / match / commit phases).

| Method                               | Returns           |
| ------------------------------------ | ----------------- |
| `createBatch(meta)`                  | batch id          |
| `insertStaged(batchId, rows)`        | inserted count    |
| `markPhase(batchId, phase, payload)` | progress metadata |
| `listRecent(limit)`                  | history view      |
| `getRowsForReview(batchId)`          | ambiguous rows    |
| `deleteBatch(batchId)`               | rollback          |

---

## 17. aiChatRepository.ts

**File:** [[apps/node-backend/src/repositories/aiChatRepository.ts]]
**Purpose:** Persists Ollama chat conversations and per-turn tool transcripts for the AI Chat feature (ADR-024).

| Method                                            | Returns         |
| ------------------------------------------------- | --------------- |
| `loadConversation(id)`                            | message history |
| `persistTurn(id, prompt, toolTranscript, answer)` | inserted row    |
| `listConversations(limit)`                        | rows            |
| `delete(id)`                                      | boolean         |

---

## 18. providerHealthRepository.ts

**File:** [[apps/node-backend/src/repositories/providerHealthRepository.ts]]
**Purpose:** Rolling-window health metrics per external provider (latency, success/error counts). Drives the admin observability hub (ADR-034).

| Method                                                    | Returns                  |
| --------------------------------------------------------- | ------------------------ |
| `record({ provider, ok, latencyMs, statusCode, error? })` | void                     |
| `getSummary()`                                            | rows grouped by provider |
| `getRecent({ provider, window })`                         | sample rows              |

---

## 19. cashflowForecastMcRepository.ts

**File:** [[apps/node-backend/src/repositories/cashflowForecastMcRepository.ts]]
**Purpose:** Stores Monte-Carlo cashflow forecast snapshots (P25/P50/P75 paths) — the materialised cache for Phase 10 + Phase E forecast endpoints.

| Method                          | Returns                 |
| ------------------------------- | ----------------------- |
| `upsertSnapshot(params, paths)` | stored snapshot         |
| `getCached(params, ttl)`        | cached snapshot or null |

---

## 20. cashflowForecastMcRollingRepository.ts

**File:** [[apps/node-backend/src/repositories/cashflowForecastMcRollingRepository.ts]]
**Purpose:** Same shape as `cashflowForecastMcRepository.ts` but specialised for the Phase H rolling-window forecast (500 paths, P25/P75 defaults).

---

## 21. cashflowForecastAccuracyRepository.ts

**File:** [[apps/node-backend/src/repositories/cashflowForecastAccuracyRepository.ts]]
**Purpose:** Persists realised-vs-forecast accuracy metrics per snapshot. Powers the Phase D accuracy endpoint and dashboard widget.

| Method                                | Returns              |
| ------------------------------------- | -------------------- |
| `recordAccuracy(snapshotId, metrics)` | void                 |
| `getRolling({ window })`              | accuracy time-series |

---

## portfolioTransactionRepository sub-modules

`portfolioTransactionRepository.ts` composes three persistence files:

- [[apps/node-backend/src/repositories/portfolioTxRepo.common.ts|portfolioTxRepo.common.ts]] — the migration-window column probe and list-query clause builder.
- [[apps/node-backend/src/repositories/portfolioTxRepo.reads.ts|portfolioTxRepo.reads.ts]] — parameterized read paths and the small query primitives used by portfolio transaction policy. Exports `mapPortfolioTxRow` so write paths can reuse the NUMERIC/DATE coercion.
- [[apps/node-backend/src/repositories/portfolioTxRepo.writes.ts|portfolioTxRepo.writes.ts]] — parameterized insert, field update, delete, and account-repoint operations. It does not own portfolio transaction rules.

[[apps/node-backend/src/services/portfolio/portfolioTransactionService.ts|portfolioTransactionService.ts]] owns create/update orchestration. [[apps/node-backend/src/services/portfolio/portfolioTransactionRules.ts|portfolioTransactionRules.ts]] owns normalization, buy/sell unit math, recurrence values, and projected account-partition validation. The repository returns the investment's complete ordered unit-event history in one query; the service derives both current availability and downstream oversell effects from it. Both use [[apps/node-backend/src/lib/repositoryErrors.ts|repositoryErrors.ts]] for the stable `VALIDATION_ERROR` contract.

---

## Conditional settings writes

`settingsRepository.getRecord` and `getAllWithBaselines` separate raw persistence baselines
from revived display values. `replace` and `deleteExpected` compare persisted JSONB atomically;
`replaceMany` applies ordered conditional replacements in one transaction. A mismatch raises
409 CONFLICT. Internal scalar/flag commands, administrative database edits and authorized restore
remain explicit replacements. See [[docs/adr/173-conditional-settings-replacement|ADR-173]].


## Related Documentation

- [[docs/adr/006-three-layer-architecture|ADR-006: Three-Layer Architecture]]
- [[docs/reference/service-layer|Service Layer Reference]]
- [[docs/adr/004-postgresql-table-inheritance|ADR-004: PostgreSQL Table Inheritance]]
- [[docs/reference/data-model|Data Model Reference]]
- [[docs/diagrams/backend-repository-layer.puml|Repository Layer Diagram]]

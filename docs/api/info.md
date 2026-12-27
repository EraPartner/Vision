---
title: Info & Analytics API
type: endpoint
status: active
date: 2026-12-24
updated: 2026-12-24
tags: [api, analytics, statistics, dashboard, phase-g-deprecation, ing, bnp, supported-adapters]
description: API endpoints for statistics, analytics, and dashboard data. Phase G removed 6 overlapping endpoints; see aggregations API for their replacements. May 2026: Added ING and BNP Paribas Fortis adapters (8 total banks supported).
aliases: [info-api, analytics-api, statistics-api, dashboard-api]
related_code: ["apps/node-backend/src/routes/info.ts", "apps/node-backend/src/repositories/infoRepository.ts", "apps/node-backend/src/repositories/infoRepositoryHelpers.ts", "apps/node-backend/src/repositories/infoRepositoryStatistics.ts", "apps/node-backend/src/repositories/infoRepositoryMonthly.ts", "apps/node-backend/src/repositories/infoRepositoryBanks.ts", "apps/node-backend/src/repositories/infoRepositoryNetWorth.ts", "apps/node-backend/src/repositories/infoRepositoryPlanned.ts", "apps/node-backend/src/repositories/infoRepositoryRecipients.ts", "apps/node-backend/src/lib/dateKeys.ts", "apps/node-backend/src/lib/calculations/netWorthSanitizer.ts", "apps/node-backend/src/services/currency/currencyConversionService.ts", "apps/node-backend/src/services/portfolioPerformanceSnapshotService.ts", "apps/node-backend/src/services/info/performanceHelpers.ts", "apps/node-backend/src/services/tax/deductionCandidatesService.ts"]
---

# Info & Analytics API

Comprehensive analytics and statistics endpoints for dashboards and financial insights.

## Forward-only broker performance

`GET /api/info/portfolio-performance/by-broker?currency=EUR&from=YYYY-MM-DD&to=YYYY-MM-DD`
returns `dates`, frozen `series` identities, and daily `rows`. An unassigned holding uses
`accountKey: "unassigned"`, `accountId: null`, and `assignment: "unassigned"`. Account rows retain
the name captured on their snapshot date. No endpoint call recomputes or backfills historical broker
assignments; see [[docs/adr/143-forward-only-broker-performance-history|ADR-143]].

`from` defaults to `2000-01-01` and `to` defaults to today. An empty value also uses the default.
Any other value must be a real `YYYY-MM-DD` calendar date. A malformed or impossible date, such as
`2026-02-31`, or a repeated key returns `400 VALIDATION_ERROR` with `from must be a YYYY-MM-DD date`
(or `to …`). It no longer falls back to the default window silently.

> [!warning] Phase G Consolidation (April 2026)
> Six endpoints were removed and migrated to `/api/aggregations/*` (see [[#removed-endpoints-phase-g|Removed Endpoints]] below). Remaining endpoints continue as the production API surface. Earlier phases (2-8) migrated new logic to aggregations (see [[docs/adr/010-phase1-aggregation-strategy]], [[docs/adr/011-phase2-aggregation-envelope-standard]], [[docs/adr/016-aggregation-shadow-mode]]). See [[docs/reference/api-endpoint-matrix#phase-g-endpoint-consolidation|API Endpoint Matrix Phase G]] for consolidation summary.

## Base URL

```
/api/info
```

## Currency Query Parameters

- Conversion-capable info endpoints accept `currency` (preferred) and `target_currency` (alias).
- Values are normalized to uppercase 3-letter codes.
- Invalid/unsupported target values fall back to EUR behavior.
- A repeated or bracketed key (`?currency=EUR&currency=USD`) returns `400 VALIDATION_ERROR` with
  `currency must be a single value` (or `target_currency …`).

## Monetary Precision (Phase 9)

All monetary values in responses use **Decimal.js** for precision to eliminate IEEE 754 floating-point drift. Values are serialized as JSON `number` type, safe to 2 decimal places (cents). This enforcement is applied at the repository layer; see [[docs/adr/021-decimal-arithmetic-for-monetary-values|ADR-021]] and [[docs/reference/code-patterns#money-utility-pattern-phase-9|Money Utility Pattern]] for implementation details.

## Endpoints

### GET /api/info/banks

List all bank accounts in the workspace. Canonical collection body `{ items, total }` (unpaginated — `total` is the row count).

**Response:** `200 OK`

```json
{
  "items": ["BE68539007547034", "BE71096123456769"],
  "total": 2
}
```

---

### GET /api/info/supported-adapters

List all supported bank adapters.

**Response:** `200 OK`

Canonical collection body `{ items, total }`.

```json
{
  "items": [
    { "key": "belfius", "name": "Belfius" },
    { "key": "revolut", "name": "Revolut" },
    { "key": "ing", "name": "ING" },
    { "key": "kbc", "name": "KBC" },
    { "key": "bnp", "name": "BNP Paribas Fortis" },
    { "key": "sabb", "name": "SABB" },
    { "key": "wise", "name": "Wise" },
    { "key": "vision", "name": "Vision" }
  ],
  "total": 8
}
```

---

### GET /api/info/transaction-count

Get total number of transactions.

**Response:** `200 OK`

```json
{
  "total_transactions": 1250
}
```

---

### ~~GET /api/info/monthly-summary~~ _(removed — use `/api/aggregations/monthly-summary`)_

> **Removed in Phase G.** Route deleted. Use [[docs/api/aggregations|`GET /api/aggregations/monthly-summary`]] instead.

Get monthly financial summary for the last 12 months.

**Query Parameters:**

| Parameter               | Type     | Description                                                        |
| ----------------------- | -------- | ------------------------------------------------------------------ |
| `excluded_category_ids` | number[] | Categories to exclude                                              |
| `currency`              | string   | Target 3-letter currency code for converted amounts (default: EUR) |
| `target_currency`       | string   | Alias for `currency`                                               |

**Response:** `200 OK`

```json
{
  "months": [
    {
      "month": "2025-03",
      "income": 5000.0,
      "expenses": -3200.0,
      "net": 1800.0
    }
  ],
  "summary": {
    "avg_income": 4800.0,
    "avg_expenses": -3100.0,
    "avg_net": 1700.0
  }
}
```

Notes:

- Historical currency conversion is date-aware for this endpoint: each transaction/month row is converted using its own row date (instead of latest FX rates).
- This makes month-over-month values stable across restarts and exchange-rate cache refreshes.
- Phase 3.1 refactoring: monolithic 1445-line repository split into 7 domain modules; monthly summary logic now lives in `monthlyRepository` (`infoRepositoryMonthly.ts`). Repository-specific aggregation and conversion helpers remain in `infoRepositoryHelpers.ts`; generic date formatting and UTC keys are owned by `lib/dateFormat.ts` and `lib/dateKeys.ts` ([[apps/node-backend/src/repositories/infoRepositoryMonthly.ts]]).
- Phase 3.1 optimization: income/spending rows batch-converted in 1 `convertRowsToEur` call via `batchConvertGroupsWithHistoricalRateFallback()` instead of separate conversions per month.
- Monthly-summary MV fast path removed a redundant unused conversion pass (`mvConverted`) while keeping the merged income/spending conversion output path unchanged.

---

### GET /api/info/planned-expenses-next-month

Get planned expenses for next month.

**Query Parameters:**

| Parameter         | Type   | Description                                                        |
| ----------------- | ------ | ------------------------------------------------------------------ |
| `currency`        | string | Target 3-letter currency code for converted amounts (default: EUR) |
| `target_currency` | string | Alias for `currency`                                               |

**Response:** `200 OK`

```json
{
  "total": 1200.0,
  "items": [
    {
      "id": 1,
      "recipient": "Rent",
      "amount": 1000.0,
      "planned_date": "2025-04-01"
    }
  ]
}
```

---

Additive (2026-10-19): a planned row whose currency has no stored rate is left out of the totals,
never added 1:1. `unconverted_count` counts those planned rows and `unconverted_currencies` lists
their currencies.


### ~~GET /api/info/average-vs-current-spending~~ _(removed — use `/api/aggregations/average-vs-current`)_

> **Removed in Phase G.** Use [[docs/api/aggregations|`GET /api/aggregations/average-vs-current`]] instead.

Compare current month spending to historical average.

**Query Parameters:**

| Parameter         | Type   | Description                                                        |
| ----------------- | ------ | ------------------------------------------------------------------ |
| `currency`        | string | Target 3-letter currency code for converted amounts (default: EUR) |
| `target_currency` | string | Alias for `currency`                                               |

**Response:** `200 OK`

```json
{
  "current_month": "2025-03",
  "current_spending": 2500.0,
  "average_spending": 2800.0,
  "difference": -300.0,
  "percent_change": -10.7
}
```

---

### ~~GET /api/info/cashflow-comparison~~ _(removed — use `/api/aggregations/cashflow-comparison`)_

> **Removed in Phase G.** Use [[docs/api/aggregations|`GET /api/aggregations/cashflow-comparison`]] instead.

Compare cashflow between periods.

**Query Parameters:**

| Parameter                | Type     | Description                                                        |
| ------------------------ | -------- | ------------------------------------------------------------------ |
| `excluded_category_ids`  | number[] | Categories to exclude                                              |
| `excluded_recipient_ids` | number[] | Recipients to exclude                                              |
| `currency`               | string   | Target 3-letter currency code for converted amounts (default: EUR) |
| `target_currency`        | string   | Alias for `currency`                                               |

**Response:** `200 OK`

```json
{
  "current_period": {
    "income": 5000.0,
    "expenses": -3200.0,
    "net": 1800.0
  },
  "previous_period": {
    "income": 4500.0,
    "expenses": -2800.0,
    "net": 1700.0
  }
}
```

Notes:

- Historical and current transaction rows are converted with date-specific FX (`date` field).
- Planned rows are converted with date-specific FX using `planned_date`.
- This avoids retroactive movement of historical daily/average cashflow lines when latest exchange rates change.
- Phase 3.1 optimization: eliminated 3 redundant `exchange_rates` queries by batching all row groups into 1 `convertRowsToEur` call via `batchConvertGroupsWithHistoricalRateFallback()` helper.

---

### ~~GET /api/info/category-breakdown~~ _(removed — use `/api/aggregations/category-breakdown`)_

> **Removed in Phase G.** Use [[docs/api/aggregations|`GET /api/aggregations/category-breakdown`]] instead.

Get spending breakdown by category.

**Query Parameters:**

| Parameter         | Type   | Description                                                       |
| ----------------- | ------ | ----------------------------------------------------------------- |
| `currency`        | string | Target 3-letter currency code for converted totals (default: EUR) |
| `target_currency` | string | Alias for `currency`                                              |

**Response:** `200 OK`

```json
{
  "categories": [
    {
      "id": 1,
      "name": "FOOD:GROCERIES",
      "total": -450.0,
      "count": 15
    }
  ]
}
```

Implementation notes:

- Route calls dedicated repository method `getCategoryBreakdown(targetCurrency)` instead of full `getStatistics(...)`, avoiding unrelated top-level stats computation while preserving payload shape (`{ categories, links: [] }`) and currency behavior ([[apps/node-backend/src/routes/info.ts]], [[apps/node-backend/src/repositories/infoRepository.ts]]).
- Category aggregation in MV-backed breakdown/statistics paths uses map-based merge helpers instead of repeated array `.find(...)` scans, reducing merge complexity while preserving category totals/counts and sort order ([[apps/node-backend/src/repositories/infoRepository.ts]]).
- Phase 3.1: categorization logic is part of `statisticsRepository` domain module within composite `infoRepository` barrel ([[apps/node-backend/src/repositories/infoRepositoryStatistics.ts]]).

---

### ~~GET /api/info/bank-balances~~ _(removed — use `/api/aggregations/bank-balances`)_

> **Removed in Phase G.** Use [[docs/api/aggregations|`GET /api/aggregations/bank-balances`]] instead.

Get current and historical balances per bank account.

Notes:

- For non-EUR targets, conversion is date-aware for both the current account balances and monthly history rows.
- Historical FX lookup uses each row `date` when converting bank-balance datasets.
- If historical conversion fails for a row set, conversion retries with latest available rates so the endpoint still returns balance data.
- Phase 3.1 optimization: eliminated 1 redundant `exchange_rates` query by batching current balances and history rows into 1 `convertRowsToEur` call via `batchConvertGroupsWithHistoricalRateFallback()` helper; queries now execute in parallel via `Promise.all()` ([[apps/node-backend/src/repositories/infoRepository.ts]]).

**Query Parameters:**

| Parameter         | Type   | Description                                                         |
| ----------------- | ------ | ------------------------------------------------------------------- |
| `currency`        | string | Target 3-letter currency code for converted balances (default: EUR) |
| `target_currency` | string | Alias for `currency`                                                |

**Response:** `200 OK`

```json
{
  "accounts": [
    {
      "bank_account": "Main Account",
      "balance": 5000.0,
      "first_transaction": "2024-01-15",
      "last_transaction": "2025-03-18",
      "transaction_count": 450
    }
  ]
}
```

---

### GET /api/info/recurring-patterns

Detect recurring transaction patterns.

**Response:** `200 OK`

```json
{
  "patterns": [
    {
      "recipient_id": 1,
      "recipient_name": "Netflix",
      "amount": -15.99,
      "frequency": "monthly",
      "last_date": "2025-03-01"
    }
  ],
  "total": 1
}
```

What counts as a pattern, also in the Swift app, is in
the detection section of [[docs/features/plannedTransactions|Planned Payments]].

---

### GET /api/info/insights-digest

Return deterministic Smart Insights findings for subscriptions, category overspend, and expected
month-end net cash flow. The cash values accumulate income minus outflows from zero; they are not
an account balance or overdraft prediction. A negative value alone is a standing finding.
`monthEndNetCashflowLow` and `monthEndNetCashflowHigh` are nullable when the selected forecast
method does not provide uncertainty bands. Subscription price changes compare each recent charge
with the immediately preceding chronological charge; `previousAmount` is that prior charge, not an
all-history typical amount. Subscription and category dismissals are loaded on the server and
filtered before this response is shared with the Statistics panel or AI narration. A category
outlier of the Swift app also carries `currency`, the currency of its two amounts. See
[[docs/features/statistics#Smart Insights partial-month labels|Smart Insights]] for what counts.

**Response:** `200 OK`

```json
{
  "subscriptionCreep": { "new": [], "priceChanges": [] },
  "categoryOutliers": [],
  "cashForecast": {
    "month": "2026-09",
    "currency": "EUR",
    "monthEndNetCashflow": -150.0,
    "monthEndNetCashflowLow": -400.0,
    "monthEndNetCashflowHigh": 100.0,
    "movedSignificantly": false,
    "prominence": "standing",
    "methodId": "monte_carlo_parametric"
  }
}
```

---

### GET /api/info/insights-count

Read the persisted undismissed count without running the detectors inline. `status: "ready"`
includes the authoritative count. A dirty, expired, or missing projection returns `count: null`
with `pending` or `unavailable` and starts one coalesced background refresh. A refresh that runs
longer than 30 s answers `unavailable` until it ends, so the badge polls every 60 s instead of
every 2 s ([[docs/adr/247-launch-background-work-bounds|ADR-247]]).

### GET /api/info/deduction-candidates

Transaction-derived Belgian deduction candidates for the tax overview card and the
`getDeductibles` AI tool. `year` (1970-3000) defaults to the current calendar year; a malformed
`year` is `400`, an internal failure answers an empty `byDeductionType`.

```json
{
  "year": 2025,
  "from": "2025-01-01",
  "to": "2025-12-31",
  "currency": "EUR",
  "byDeductionType": [
    {
      "deductionType": "pensionSavings",
      "total": 1020,
      "byOwner": { "me": 510, "partner": 0, "joint": 510 },
      "partnerShares": { "A": 765, "B": 255 },
      "categoryCount": 1,
      "categories": [
        { "category": "SAVINGS:PENSION", "total": 1020, "count": 12 }
      ]
    }
  ]
}
```

All totals are in euros, the currency of the tax fields. The Swift app converts a payment in
another currency at the rate of its day. A payment without a stored rate is left out, and the
response then also carries `unconvertedCount` and `unconvertedCurrencies`, which the tax page and
the printed report show. The deprecated TypeScript backend adds the amounts as if they were euros.

`byOwner` (additive, 2026-10-11, [[docs/adr/201-belgian-tax-partner-account-mapping|ADR-201]])
splits each total by the owner of the transaction's account; a transaction without an account
counts as `me`. The three values add up to `total`. The frontend maps `me` to partner A,
`partner` to partner B and halves `joint`.

`partnerShares` (additive, 2026-10-13) returns `{ A, B }` computed by the shared TypeScript
attribution helper for a two-partner household. Partner B receives `partner + joint / 2`,
rounded to cents; A receives the remainder so the shares preserve the group total. A
single-person caller applies the complete total to A. Clients display and apply
these returned shares rather than recomputing financial attribution. This adds no writes or
migration; confirmation uses the existing settings CAS operation. See
[[docs/api/belgian-tax|Tax API]].

### PUT /api/info/insight-dismissals

Persist a subscription dismissal with `{ "kind": "subscription_new", "recipient_id": 12 }` (or
`subscription_price_change`), or a category dismissal with
`{ "kind": "category_outlier", "category_id": 5, "month_key": "2026-09" }`. Bodies are strict.
The server resolves an outlier's current deviation; clients cannot supply that threshold.

---

### GET /api/info/net-worth

Get net worth combining bank balances + portfolio value.

Holdings-only `crypto_exchange` and `wallet` accounts enter through portfolio value. Their ledger
cash is excluded from current liquid balances, history, fallback, and cash source-date discovery,
matching the Accounts surface (ADR-108). Ordinary brokerage cash remains included. Response
fields and pagination are unchanged.

**Query Parameters:**

| Parameter         | Type    | Description                                                          |
| ----------------- | ------- | -------------------------------------------------------------------- |
| `currency`        | string  | Target 3-letter currency code for converted snapshots (default: EUR) |
| `target_currency` | string  | Alias for `currency`                                                 |
| `limit`           | integer | Optional page size for `snapshots` (capped at 5000)                  |
| `offset`          | integer | Optional rows to skip in `snapshots` (default 0)                     |

Notes:

- Snapshot pagination is opt-in and reported in the **response body**: with neither
  `limit` nor `offset`, `snapshots` is the complete series and no pagination fields
  are emitted. With either, `snapshots` is a newest-first page and the body carries
  `snapshotsTotal` / `snapshotsLimit` / `snapshotsOffset`. (This endpoint previously
  also emitted an envelope-level `meta.pagination`; that convention is retired —
  see [[packages/types/src/api.ts]].)
- Route applies per-currency in-memory response caching (TTL 60s) to reduce repeated heavy repository recomputation on dashboard refreshes.
- Concurrent requests for the same currency are deduplicated in-flight and share the same repository promise.
- Route uses a modest per-route rate limiter (`30 requests / 60s` per key prefix) to protect expensive net-worth computations.
- Returns **daily** snapshots (not monthly) from the first available data date until today.
- Seed date (`first_data_date`) is the minimum of the first persisted portfolio snapshot in the requested currency and the first effective active cash transaction that the answering account walk or fallback can value. Tracking-only and holdings-only wallet rows cannot extend the cash history span.
- If neither source supplies a date, the endpoint returns an empty history with zero current totals.
- Portfolio history comes from persisted daily valuation snapshots; the current investment value is overlaid from the live portfolio summary.
- Bank balance and portfolio series both start at `first_data_date`, so timelines include transaction-only workspaces (no investments).
- Historical conversion is date-aware for both bank history and portfolio history using each snapshot `day`.
- FX changes are reflected over time in historical snapshots (instead of applying only latest rates).
- If historical conversion fails for a snapshot set, conversion retries with latest available rates so net worth data still loads.
- An account balance whose currency has no stored rate is left out of `liquid`, `liabilities` and the snapshots, never added 1:1. Additive (2026-10-19): `unconvertedCurrencies` lists those currencies; it is empty when every balance converted.
- When bank-account balance snapshots are unavailable, liquid net worth falls back to cumulative transaction flow (date- and currency-aware) so snapshots remain populated instead of returning empty liquid history.
- Regression coverage includes a transactions-only (no investments) case to ensure `/api/info/net-worth` still returns non-zero liquid/net worth when transaction data exists ([[apps/node-backend/tests/infoRepository.test.ts]]).
- Latest snapshot investment value is reconciled from active investment holdings (`units` × `current_price` for unit-based assets, principal-based for savings/bonds, plus appreciation for real estate) so current net worth is not stuck at `0` when historical portfolio aggregation is sparse.
- Historical unit-priced investment valuation uses persisted/provider historical quotes first and falls back to transaction-derived unit price carry-forward when quote history is missing; it does not backfill past days from mutable `current_price`.
- Backend emits debug/warn/info logs for net worth computation context (`firstDataDate`, snapshot count, current totals, fallback usage) to speed up production troubleshooting without changing API shape.
- Daily net-worth snapshots are sanitized for isolated one-day investment spikes/troughs: confirmed outlier days are replaced with geometric interpolation (`sqrt(prev*next)`) and `netWorth` is recomputed as `liquid + liabilities + correctedInvestments`, preserving that day's liquid and liabilities values; `monthlyChange` and baseline calculations use sanitized snapshots ([[apps/node-backend/src/lib/calculations/netWorthSanitizer.ts]], [[apps/node-backend/tests/infoRepositoryHelpers.test.ts]]).
- Net-worth daily timeline loops use the generic UTC/day helpers `addDaysUtc` and `getDayKeyUtc` from [[apps/node-backend/src/lib/dateKeys.ts]] to preserve endpoint behavior without making services depend on repository modules.

**Response:** `200 OK`

```json
{
  "current": {
    "liquid": 25000.0,
    "investments": 125000.0,
    "netWorth": 150000.0
  },
  "monthlyChange": 500.0,
  "monthlyChangePercent": 0.33,
  "snapshots": [
    {
      "date": "2026-01-15",
      "liquid": 24000.0,
      "investments": 120000.0,
      "netWorth": 144000.0
    }
  ]
}
```

---

### GET /api/info/net-worth/by-account

> [!info] Re-added 2026-10-19 (non-breaking, additive) as the WP-C5 current-point table
> ([[docs/adr/216-server-owned-domain-calculations|ADR-216]]). The earlier snapshot-based
> Σ-accounts route (ADR-100) was removed on 2026-07-22 (WP-C1 /
> [[docs/adr/108-portfolio-accounts-v2-broker-tags|ADR-108]]); this route has a different shape
> and reads live data only.

Current net worth per account, implemented by
[[apps/node-backend/src/services/info/netWorthByAccount.ts]] and read by the Net Worth page's
by-account list through `useNetWorthByAccount(currency)` in
`apps/frontend/src/features/portfolio/usePortfolioQueries.ts`. Accepts `currency` /
`target_currency` like the other info routes; rate limited to 30 requests per minute; not cached.

**Response:** `{ currency, rows[], total, unconvertedAccountIds }` (OpenAPI schema
`NetWorthByAccountResponse`, contract `NetWorthByAccountSchema` in `packages/types/src/contracts/info.ts`).

- Each open `in_net_worth` account contributes its `computed_balance` as `cash`, converted from the
  account currency at the latest **stored** rate. Holdings-only types (`crypto_exchange`,
  `wallet`) contribute cash `0`. Without a stored rate `cash` and `total` are `null` and the row is
  flagged `unconverted`; nothing is added 1:1 or at a hard-coded fallback constant.
- `holdings` sums the live portfolio-summary `byAccount` partitions for the account. Holdings not
  assigned to an account form a final row with `accountId: null`.
- `total` is the sum of row totals, or `null` while any account is in `unconvertedAccountIds`.

Covered against a real SQLite database by [[apps/node-backend/tests/netWorthByAccount.db.test.ts]].

---

### ~~GET /api/info/recipient-insights~~ _(removed — use `/api/aggregations/recipient-insights`)_

> **Removed in Phase G.** Use [[docs/api/aggregations|`GET /api/aggregations/recipient-insights`]] instead.

Get spending insights per recipient/merchant.

**Query Parameters:**

| Parameter         | Type   | Description                                                              |
| ----------------- | ------ | ------------------------------------------------------------------------ |
| `currency`        | string | Target 3-letter currency code for converted spend metrics (default: EUR) |
| `target_currency` | string | Alias for `currency`                                                     |

**Response:** `200 OK`

```json
{
  "recipients": [
    {
      "id": 1,
      "name": "Supermarket",
      "total_spent": -1200.0,
      "transaction_count": 25,
      "avg_transaction": -48.0,
      "last_transaction": "2025-03-15"
    }
  ]
}
```

---

### GET /api/info/exchange-rates

Get the latest stored exchange rate per currency from the database
([[apps/node-backend/src/routes/info/rates.ts]], schema `ExchangeRates` in `openapi.yaml`).

**Query parameters:**

| Parameter | Type    | Default | Description                                                                                                            |
| --------- | ------- | ------- | ---------------------------------------------------------------------------------------------------------------------- |
| `db_only` | boolean | `false` | Serve the stored rates without starting a background refresh when they are stale. Accepts `true`, `false`, `1` or `0`. |

Notes:

- When the stored rates are stale and `db_only` is not set, the backend clears its in-memory rate cache and starts a background refresh; the response never waits for it.
- `source` is `database` when stored rates exist and `fallback` when there are none; only EUR amounts can then be converted. Conversions on the server and in the web app use stored rates only (ADR-216): a currency without a stored rate is unavailable and flagged, never converted at a built-in constant.
- Contract change (2026-10-19, breaking for readers of the field): the `fallback_rates` field (the server's hard-coded constants) was removed from the response. The web app was its only reader (the removed Fallback tab of the admin Exchange Rates page).
- `is_stale` is `true` when the stored rate date is before today, or when nothing is stored.
- `last_fetched_at` is the latest `fetched_at` of the returned rows as an ISO timestamp, or `null` when there are none.
- Contract change (October 2026, non-breaking): `openapi.yaml` now types the response and documents `db_only`, `source`, `is_stale` and `last_fetched_at`, which the route already returned or accepted. It drops the `base` and `month` query parameters, which the route never read.

- Rates are fetched from ECB and supplemented with open.er-api for non-ECB currencies.
- Stats endpoints can be requested in any valid 3-letter code (ISO-style), with EUR fallback when invalid.
- Core tested currencies include EUR, USD, GBP, SAR, AED.
- Latest exchange-rate rows are updated per currency while historical rows are preserved.
- Route imports for DB/currency services are now module-scoped (instead of per-request dynamic imports) to remove avoidable hot-path import overhead while preserving endpoint behavior and response contracts ([[apps/node-backend/src/routes/info.ts]]).
- In-memory net-worth and portfolio-performance response caches now prune expired entries opportunistically and enforce a bounded size (`MAX_CACHE_ENTRIES`) to avoid unbounded growth across many currency/date key combinations while preserving cache-hit/inflight-dedupe semantics ([[apps/node-backend/src/routes/info.ts]]).

**Response:** `200 OK`

```json
{
  "total_rates": 30,
  "rates": [
    {
      "currency": "USD",
      "rate_to_eur": 0.92,
      "rate_date": "2025-03-18",
      "fetched_at": "2025-03-18T10:30:00Z"
    }
  ],
  "source": "database",
  "is_stale": false,
  "last_fetched_at": "2025-03-18T10:30:00.000Z"
}
```

---

### POST /api/info/exchange-rates/refresh

Force refresh exchange rates from ECB API.

**Response:** `200 OK`

```json
{
  "message": "Exchange rates refreshed from ECB"
}
```

---

### GET /api/info/inflation-rates

Get Belgian monthly inflation rates used by portfolio real-return calculations.

Notes:

- Source data is fetched from Statbel with Eurostat HICP index as fallback and cached server-side.
- Response `source` indicates where the response came from: `memory`, `database`, `statbel`, or `eurostat`.
- Supports optional month filtering with `start_month` and `end_month` in `YYYY-MM` (or `YYYY-MM-DD`, month part is used). A malformed month is ignored; a repeated key returns `400 VALIDATION_ERROR`.
- Supports optional `db_only=true|1` to force persisted DB rates for immediate responses (decoupled from external API latency).
- When `db_only` is enabled, the backend serves DB rates immediately and schedules background external refresh (Statbel then Eurostat fallback) without blocking the response.
- Statbel fetch uses retry + backoff across multiple candidate Statbel base URLs.
- On Statbel failure, service attempts Eurostat HICP monthly index and derives monthly inflation as month-over-month index change.
- If both external sources fail, API falls back to persisted DB rates and warning logs are throttled to reduce noise during prolonged outages.

**Query Parameters:**

| Parameter     | Type    | Description                                                                         |
| ------------- | ------- | ----------------------------------------------------------------------------------- |
| `start_month` | string  | Start month filter (`YYYY-MM`)                                                      |
| `end_month`   | string  | End month filter (`YYYY-MM`)                                                        |
| `db_only`     | boolean | If `true`/`1`, return persisted DB rates only and do external refresh in background |

**Response:** `200 OK`

```json
{
  "source": "database",
  "total_rates": 24,
  "rates": [
    { "month": "2024-01", "monthly_rate": 0.0021 },
    { "month": "2024-02", "monthly_rate": 0.0018 }
  ]
}
```

---

### POST /api/info/inflation-rates/refresh

Force refresh Belgian inflation rates from Statbel.

Notes:

- Admin-limited endpoint (same admin limiter pattern as exchange-rate refresh).
- Clears in-memory cache and repopulates persisted monthly rates.

**Response:** `200 OK`

```json
{
  "message": "Belgian inflation rates refreshed from Statbel",
  "source": "statbel",
  "total_rates": 120
}
```

---

### GET /api/info/portfolio-performance

Get pre-computed portfolio performance snapshots with enriched metrics, heatmap, and breakdown summary.

**Query Parameters:**

| Parameter         | Type   | Default | Description                                           |
| ----------------- | ------ | ------- | ----------------------------------------------------- |
| `period`          | string | `all`   | Period filter: `1m`, `3m`, `6m`, `1y`, `3y`, or `all` |
| `currency`        | string | EUR     | Target 3-letter currency code                         |
| `target_currency` | string | EUR     | Alias for `currency`                                  |

Notes:

- **Backend-computed response**: Metrics, heatmap, and per-investment breakdown are now computed server-side (no client-side computation). Client receives final aggregates ready to render.
- **Period filtering**: `period` parameter controls which snapshots are returned for charting (1m/3m/6m/1y/3y/all). Absent or empty means `all`. Any other value returns `400 VALIDATION_ERROR` (2026-10-09; it used to be served unfiltered under its own cache entry). Metrics and heatmap always use full historical data.
- **Short periods**: The frontend applies adaptive chart formatting for short periods (≤6m): x-axis shows day+month (e.g., "15 Jan"), y-axis uses `auto/auto` domain to zoom into data range. There is no `5d` period.
- **Full daily resolution**: Period-filtered snapshots are returned without LTTB downsampling. Even ten years of daily points is a modest chart payload, and retaining all days avoids preferentially preserving isolated price needles.
- **Heatmap correction**: Monthly heatmap now uses contribution-adjusted returns: `((curr.value / curr.invested) / (prev.value / prev.invested) - 1) * 100`. This fixes the old frontend formula which conflated cash deposits/withdrawals with investment performance.
- **Pre-converted values**: Breakdown summary values are converted to target currency server-side; client receives final amounts.
- **Cache key**: Response cache key now includes period: `${currency}:${period}` to preserve separate cached responses per period.
- Reads from the `portfolio_performance_snapshots` table — no on-demand computation.
- Persisted snapshots are authoritative: the response does not apply a second
  value-only spike-smoothing pass. This preserves real one-day cash movements
  and the stored value decomposition. `gain_loss` and `return_pct` are derived
  again from the value actually served, so the three fields cannot contradict
  each other ([[apps/node-backend/src/services/info/performanceHelpers.ts]],
  [[docs/reference/algorithms#spike-sanitization|Spike Sanitization]]).
- Every returned snapshot includes `is_provisional`. It is `true` only on the newest returned
  point. That endpoint remains raw until a later snapshot supplies the right-hand neighbour needed
  to decide whether it was an isolated price spike; the Performance page labels this state beside
  the chart controls.
- Includes per-class value/invested breakdowns (stocks+ETFs, crypto, metals) in metrics.
- Route-level rate limited (`30 req / 60s`) to protect against excessive queries.
- Caching behavior: shared cache/inflight utilities (`getFreshCachedData`, `setCachedData`, `setInflightCache`, `resolveCacheWithInflight`) now power both `/api/info/net-worth` and `/api/info/portfolio-performance` response caches for consistent TTL and concurrent-request deduplication ([[apps/node-backend/src/routes/info.ts]]).
- `warmInfoCaches` now warms the `all` period (full historical data) for instant startup responses ([[apps/node-backend/src/routes/info.ts]]).

**Response:** `200 OK`

```json
{
  "currency": "EUR",
  "start_date": "2000-01-01",
  "end_date": "2026-04-16",
  "snapshots": [
    {
      "date": "2026-04-01",
      "invested": 50000.0,
      "value": 52500.0,
      "stocks_etfs_value": 30000.0,
      "crypto_value": 10000.0,
      "metals_value": 12500.0,
      "stocks_etfs_invested": 28000.0,
      "crypto_invested": 9500.0,
      "metals_invested": 12500.0,
      "is_provisional": true
    }
  ],
  "metrics": {
    "currentValue": 52500.0,
    "totalInvested": 50000.0,
    "totalGainLoss": 2500.0,
    "totalReturnPct": 5.0,
    "annualizedReturn": 3.8,
    "realReturnPct": 2.1,
    "cumulativeInflation": 0.035
  },
  "heatmap": {
    "years": [2025, 2026],
    "data": {
      "2025": {
        "01": 1.5,
        "02": 2.1,
        "03": -0.8
      },
      "2026": {
        "01": 3.2,
        "02": 1.9,
        "03": 0.5,
        "04": null
      }
    },
    "maxAbsPct": 3.2
  },
  "breakdownSummary": [
    {
      "id": 1,
      "name": "Apple Inc.",
      "symbol": "AAPL",
      "assetClass": "stock",
      "currency": "USD",
      "currentValue": 15000.0,
      "totalInvested": 12000.0,
      "gainLoss": 3000.0,
      "gainLossPercent": 25.0
    }
  ]
}
```

**Response Field Descriptions:**

- `snapshots`: Period-filtered (5d/1m/3m/6m/1y/3y/all) daily snapshots at full resolution
- `metrics`: Overall portfolio performance metrics computed from full historical data
  - `currentValue`: Latest portfolio value
  - `totalInvested`: Total buy cost (in target currency)
  - `totalGainLoss`: Absolute gain/loss (currentValue - totalInvested)
  - `totalReturnPct`: Simple return percentage
  - `annualizedReturn`: CAGR (Compound Annual Growth Rate) from inception to today
  - `realReturnPct`: Inflation-adjusted return using Belgian monthly rates
  - `cumulativeInflation`: Total inflation impact over period
- `heatmap`: Monthly contribution-adjusted returns by year-month (uses corrected formula)
  - `years`: Array of year keys
  - `data`: Nested object `{year: {month: percent}}`; `null` for missing months
  - `maxAbsPct`: Max absolute percentage (for chart color scaling)
- `breakdownSummary`: Per-investment summary with pre-converted currency values. A holding without a quote or an exchange rate is left out: it has no value or return
  - All monetary fields (`currentValue`, `totalInvested`, `gainLoss`) are in target currency
  - `gainLossPercent`: Per-investment return percentage

---

### POST /api/info/refresh-views

Manually refresh the summary tables `mv_monthly_summary` and `mv_category_totals` (the former materialized views).

**Response:** `200 OK`

```json
{
  "message": "Materialized views refreshed",
  "duration_ms": 150
}
```

Security/performance notes:

- Endpoint now uses `adminRateLimiter` to protect materialized-view refresh from abuse bursts.
- Route registration/behavior is covered by targeted tests in [[apps/node-backend/tests/routes/info.test.ts]].

Code links: [[apps/node-backend/src/routes/info.ts]], [[apps/node-backend/src/middleware/rateLimiter.ts]]

---

## Removed Endpoints (Phase G)

The following endpoints were removed in Phase G (April 2026) as they are now handled by `/api/aggregations/*` equivalents:

1. **`GET /api/info/monthly-summary`** → Use [[docs/api/aggregations#monthly-summary|`GET /api/aggregations/monthly-summary`]]
2. **`GET /api/info/average-vs-current-spending`** → Use [[docs/api/aggregations#average-vs-current|`GET /api/aggregations/average-vs-current`]]
3. **`GET /api/info/cashflow-comparison`** → Use [[docs/api/aggregations#cashflow-comparison|`GET /api/aggregations/cashflow-comparison`]]
4. **`GET /api/info/category-breakdown`** → Use [[docs/api/aggregations#category-breakdown|`GET /api/aggregations/category-breakdown`]]
5. **`GET /api/info/bank-balances`** → Use [[docs/api/aggregations#bank-balances|`GET /api/aggregations/bank-balances`]]
6. **`GET /api/info/recipient-insights`** → Use [[docs/api/aggregations#recipient-insights|`GET /api/aggregations/recipient-insights`]]

**Frontend impact:** Four of these have `apiClient` method equivalents (`getMonthlyFinancialSummary()`, `getCashflowComparison()`, `getBankBalances()`, `getRecipientInsights()`) which now proxy to aggregations and unwrap the response envelope transparently. See [[docs/reference/frontend-api-client|Frontend API Client]].

**Historical note:** Earlier sections still document the deprecated endpoints with their response schema for reference. These routes return 404 in production after Phase G.

## Removed Endpoints (Phase 9)

The following endpoints were removed during Phase 9 cutover as they were superseded or no longer in use:

1. **`GET /api/info`** — General workspace statistics (total transactions, recipients, categories, investments). Removed; use targeted endpoints or `/api/aggregations/*` for similar aggregated data.
2. **`GET /api/info/transaction-summary`** — Transaction summary with bank/date/currency filters. Removed; use `GET /api/transactions` with filtering params for equivalent data.

---

## Use Cases

- **Dashboard**: Display key metrics on home screen
- **Reports**: Generate monthly/quarterly reports
- **Trends**: Analyze spending patterns over time
- **Budgeting**: Compare actual vs. expected spending

---

## Performance

These endpoints are optimized using:

- [[docs/performance/materialized-views]] - Pre-computed aggregations
- [[docs/performance/caching-strategies]] - Cached exchange rates

---

## See Also

- [[docs/api/index]] - API Index
- [[docs/features/transactions]] - Transactions Feature
- [[docs/performance/materialized-views]] - Materialized Views

Code links: [[apps/node-backend/src/repositories/infoRepository.ts]] (barrel), [[apps/node-backend/src/repositories/infoRepositoryHelpers.ts]] (repository-specific shared helpers), [[apps/node-backend/src/repositories/infoRepositoryMonthly.ts]] (monthly), [[apps/node-backend/src/repositories/infoRepositoryBanks.ts]] (banks), [[apps/node-backend/src/repositories/infoRepositoryNetWorth.ts]] (net worth), [[apps/node-backend/src/repositories/infoRepositoryStatistics.ts]] (stats), [[apps/node-backend/src/repositories/infoRepositoryPlanned.ts]] (planned), [[apps/node-backend/src/repositories/infoRepositoryRecipients.ts]] (recipients), [[apps/node-backend/src/lib/dateKeys.ts]] (UTC date keys), [[apps/node-backend/src/lib/calculations/netWorthSanitizer.ts]] (spike sanitization), [[apps/node-backend/src/services/currency/currencyConversionService.ts]], [[apps/node-backend/src/services/belgianInflationService.ts]], [[apps/node-backend/src/routes/info.ts]], [[apps/node-backend/tests/infoRepository.test.ts]]

---
title: API - Investments
type: endpoint
method: GET, POST, PUT, PATCH, DELETE
path: /api/investments
description: Investment portfolio management (stocks, crypto, real estate, savings)
date: 2026-12-24
last_modified: 2026-11-05
updated: 2026-12-24
tags:
  [
    api,
    investments,
    portfolio,
    stocks,
    crypto,
    metals,
    phase-9,
    decimal,
    money,
    offline-fallback,
    per-account,
    adr-091,
    show-in-ticker,
    portfolio-ticker,
  ]
status: active
aliases:
  [
    investments-api,
    portfolio-api,
    holdings,
    stocks,
    crypto,
    real-estate,
    savings,
    bonds,
    metals,
  ]
related_code:
  [
    "apps/node-backend/src/routes/investments.ts",
    "apps/node-backend/src/repositories/investmentRepository.ts",
  ]
---

# Investments API

## Overview

> [!info] Rate Limiting
> All `/api/investments/*` endpoints are subject to a 300 req/min route-group limiter (`investmentRateLimiter`). The limiter is bypassed in development. See [[docs/security/rate-limiting|Rate Limiting]] for details.

The Investments API manages investment holdings across various asset classes: stocks, ETFs, crypto, metals, real estate, savings, and bonds. It supports live price feeds from multiple providers.

The storage layer uses the canonical flat `investments` and `portfolio_transactions` tables.
Migration 0087 converted former PostgreSQL-inheritance installations before the runtime starts;
the old base/child/view shape is historical only (ADR-109).

Portfolio recurrence values use the canonical `biweekly` spelling (ADR-130). Requests using the
retired `bi-weekly` spelling are rejected, and every response emits `biweekly`. This is a breaking
input change made under the explicit cutoff in [[docs/adr/135-compatibility-cutoff-for-september-retirements|ADR-135]].

> [!info] Monetary Precision (Phase 9)
> All monetary values in responses (amounts, valuations, costs, prices) use **Decimal.js** for precision. Values are serialized as JSON `number` type, safe to 2 decimal places (cents). See [[docs/adr/021-decimal-arithmetic-for-monetary-values|ADR-021]] for details.

## Read-only income accounting role

Portfolio transaction reads add `income_recognition_role`: `standard` (default) or
`included_in_units` (dividend only). Older responses without the field are interpreted as standard.
The latter retains literal income already represented by a proved existing zero-basis unit
acquisition. Its amount remains in active/archived transaction listings and portfolio breakdowns,
while ordinary dividend/income/gain totals exclude it and expose separate `totalInKindIncome`.
This is not a tax classification.

Transaction create and update bodies reject an explicit role, including `standard`; it is assigned
only by the proved import writer. Active paired income/acquisition receipts prevent image changes
or deletion until guarded income rollback releases the pair. Existing ordinary CRUD behavior is
unchanged. The read-only field is additive; see
[[docs/adr/188-proved-in-kind-income-recognition|ADR-188]], [[docs/api/portfolio-imports]] and
[[docs/api/portfolio-summary]].

## Endpoints

### GET /api/investments

Retrieve a list of investments.

**Query Parameters:**

| Parameter   | Type    | Default | Description                                   |
| ----------- | ------- | ------- | --------------------------------------------- |
| limit       | integer | 200     | Max items (max 1000)                          |
| offset      | integer | 0       | Items to skip                                 |
| asset_class | string  | null    | Filter by asset class                         |
| active      | boolean | true    | true: active only; false: active and inactive |

**Asset Class Values:** stock, etf, crypto, metals, real_estate, savings, bond

**Response:**

```json
{
  "items": [
    {
      "id": 1,
      "name": "Apple Inc.",
      "symbol": "AAPL",
      "asset_class": "stock",
      "currency": "USD",
      "current_price": 185.5,
      "interest_rate": null,
      "maturity_date": null,
      "location": null,
      "municipality": null,
      "cadastral_income": null,
      "municipality_tax_rate": null,
      "notes": "Tech stock",
      "is_active": true,
      "price_provider": "yahoo",
      "price_provider_id": "AAPL",
      "price_provider_url": null,
      "price_provider_latest_url": null,
      "price_provider_latest_path": null,
      "price_provider_history_url": null,
      "price_provider_history_path": null,
      "price_provider_history_ts_path": null,
      "price_provider_history_price_path": null,
      "price_updated_at": "2026-03-18T10:00:00Z",
      "show_in_ticker": true,
      "created_at": "2026-01-01T00:00:00Z",
      "updated_at": "2026-03-18T10:00:00Z"
    }
  ],
  "total": 50,
  "limit": 200,
  "offset": 0,
  "links": []
}
```

Notes:

- Internal route refactor consolidated shared query/ID parsing helpers (`parseDefaultListOptions`, `parseBulkTransactionsOptions`, `parseInvestmentTransactionsOptions`, `parseDbOnlyQueryValue`, `parseRequestId`, `parseTxnRequestId`) to reduce duplication while preserving all defaults, clamping rules, and endpoint response semantics ([[apps/node-backend/src/routes/investments.ts]]).
- Follow-up route refactor extracted shared transaction-id validation for transaction mutation endpoints via `parseAndValidateTxnRequestId(req, res)` and centralized validation-error response mapping via `handleValidationError(res, err)`; status codes and error payloads remain unchanged ([[apps/node-backend/src/routes/investments.ts]]).
- Investment list (`GET /api/investments`) and per-investment transaction list (`GET /api/investments/:id/transactions`) now use repository one-query pagination helpers (`getAllWithCount`) instead of separate list/count route calls, preserving filters, totals, ordering, and response payload shape ([[apps/node-backend/src/routes/investments.ts]], [[apps/node-backend/src/repositories/investmentRepository.ts]], [[apps/node-backend/src/repositories/portfolioTransactionRepository.ts]]).

### GET /api/investments/exposure

Returns deterministic issuer, sector, and issuer-country exposure for the requested three-letter
reporting `currency` (default `EUR`). Direct classified positions are combined with supported rows
from attached version-1 fund-holdings documents. Each row includes its direct or fund contribution
drill-through. Each exposure row reports its value and effective percentage of total portfolio
value. The dimension totals and the uncovered and explicit-cash totals report both values and
percentages, alongside stale-source warnings and scope notes.
The `fundSources` list reports every attached fund's as-of date, read-time age, maximum age, stale
state, and coverage state even when the fund has no classified constituent contribution.

Unsupported rows and missing fund weight remain uncovered. They are not scaled to 100 percent.
Missing classifications remain unclassified. An ETF without a holdings document counts as uncovered
unless it has a direct classification, in which case its whole value is classified
([[docs/adr/267-manual-holding-classifications|ADR-267]]). Vision does not infer economic
foreign-exchange exposure.

### PUT /api/investments/exposure/sources

Adds or updates an explicit source bundle. `classifications` target exactly one investment ID or
typed identifier and supply issuer plus optional sector and issuer-country values. `fundDocuments`
attach the strict [[docs/reference/fund-holdings-import-contract|version-1 holdings document]] to an
investment. The supplied `shareClassIdentifier` must exactly occur in the document's share-class
identity, the investment must exist, and a fund document may target only an ETF investment.
Matching targets are updated atomically; sources omitted from the bundle are not deleted. A
classification set by hand (origin `manual`) is never overwritten: the response lists those
supplied targets in `keptManualInvestmentIds`.

Invalid shapes, duplicate targets, mismatched share classes, or invalid holdings documents return
`400 INVALID_PORTFOLIO_EXPOSURE_SOURCE`, with the validation issues in `error.details.issues`.
Unexpected persistence failures remain server errors. This
is an additive, non-breaking API change. See
[[docs/adr/150-explicit-portfolio-look-through-exposure|ADR-150]].

### GET /api/investments/exposure/classifications

Lists every active holding (ETFs included) with `hasFundDocument` and its direct classification
(`issuerId`, `issuerName`, `sector`, `issuerCountryCode`, `origin` `import` or `manual`,
`sourceLabel`, `updatedAt`) or `null`, plus the `issuers` and `sectors` already in use, for the
Classify holdings sheet ([[docs/adr/267-manual-holding-classifications|ADR-267]]).

### PUT /api/investments/exposure/classifications

Sets or clears classifications by hand in one transaction. Body: `set` (rows of `investmentId`,
`issuerName`, optional `sector` and `issuerCountryCode`) and `clear` (investment IDs); each
investment may appear once. Set rows are stored with origin `manual` and source label
`Set in Vision`, so later source imports skip them. The issuer ID is reused from the holding's own
classification or any stored classification with the same issuer name (case and spacing
ignored); otherwise it is `name:<normalized name>`. Cleared rows are deleted, so a later import
may classify the holding again. Returns the updated list. Unknown investments, duplicates or invalid
values return `400 INVALID_PORTFOLIO_EXPOSURE_SOURCE`. Additive, non-breaking.

### GET /api/investments/providers

Get supported price providers.

**Response:**

```json
{
  "providers": [
    { "key": "manual", "name": "Manual", "description": "Set price manually" },
    {
      "key": "binance",
      "name": "Binance",
      "description": "Free crypto prices (use symbol, e.g. \"BTCUSDT\", \"ETHUSDT\", \"BNBEUR\")"
    },
    {
      "key": "yahoo",
      "name": "Yahoo Finance",
      "description": "Stocks, ETFs & metals (use ticker, e.g. \"AAPL\", \"VWCE.DE\", \"GC=F\")"
    },
    {
      "key": "custom",
      "name": "Custom JSON",
      "description": "Any JSON endpoint with a configurable price path"
    },
    {
      "key": "kinesis",
      "name": "Kinesis",
      "description": "Precious metals & commodities (use symbol, e.g. \"KAU_USD\", \"XAU_USD\", \"XAG_USD\")"
    }
  ]
}
```

### GET /api/investments/:id/price-history

Fetch historical price points for an investment from its provider-specific history source.

Current support:

- All providers read persisted database history first and return it directly when it already covers the requested range (or when `db_only=true`).
- `yahoo` fetches daily chart quotes; `binance` walks the requested window through paginated daily klines; `kinesis` fetches trendline data and sanitizes isolated spikes; `custom` follows the configured, Server-Side Request Forgery-guarded history URL and JSON paths.
- Points are in the holding's currency, in its whole unit (pounds, not pence), each converted at the stored rate of its day ([[docs/integrations/price-providers|Price Providers]]).
- Successful live fetches are range-filtered and upserted into `asset_price_history`. Manual or unknown providers have no external history branch and therefore return persisted points only.

Persistence notes:

- Historical quotes are stored in `asset_price_history` (daily `price_date` and `close_price` per investment).
- Startup runs background backfill (`backfillHistoricalAssetQuotes`) for held market-priced assets from first transaction date.

**Query Parameters:**

| Parameter | Type                                | Default | Description                                                                                                                                                                                                                                                                                   |
| --------- | ----------------------------------- | ------- | --------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------- |
| from_ms   | integer                             | —       | Optional lower bound (unix timestamp ms)                                                                                                                                                                                                                                                      |
| to_ms     | integer                             | —       | Optional upper bound (unix timestamp ms)                                                                                                                                                                                                                                                      |
| db_only   | boolean (`true`/`false` or `1`/`0`) | `true`  | When true, serves only persisted DB history and skips external provider refresh/fetch. Defaults to `true` to prevent accidental external fetches when no `db_only` query is supplied (offline-resilience default). Frontend can opt out with `?db_only=false` to allow live provider refresh. |

**Response:**

```json
{
  "investment_id": 42,
  "provider": "custom",
  "points": [
    { "timestampMs": 1774461600000, "price": 716.75 },
    { "timestampMs": 1774462500000, "price": 717.0 }
  ]
}
```

### POST /api/investments/refresh-prices

Refresh prices from live providers for all investments.

Fallback chain for each investment price:

1. Live quote (`live`)
2. Previous close (`close`, when provider live price is missing/0)
3. Latest historical close from Yahoo chart data (`close`, when quote fields are unavailable)
4. Stored `current_price` in DB (`cached`)
5. Last persisted point from `asset_price_history` (`historical_fallback`, when live providers are unreachable and in-memory cache is cold)

Additional refresh behavior:

- Yahoo refresh accepts either `price_provider_id` **or** investment `symbol` (symbol fallback), matching Market Lookup symbol handling.
- Kinesis refresh/history resolution uses shared config resolution (`_resolveKinesisConfig`) so live and historical paths use the same symbol/timeframe mapping.
- Route-level live-refresh eligibility for `kinesis` accepts either explicit `price_provider_id` or asset-name/symbol mapping via `getKinesisAssetConfig`, so mapped metals can refresh even when `provider_id` is empty.
- Price writes target the canonical flat `investments` table.

Historical migration notes (not current runtime behavior):

- A DB migration adds an `INSTEAD OF UPDATE` trigger on the `investments` view, so legacy `UPDATE investments ...` statements are redirected to inheritance tables and no longer error.
- Migration `0017_investment_custom_provider_history` adds custom-provider latest/history columns on `investments_base`, conditionally applies legacy `investments` table column updates only for table/partition relations, creates `metals_investments` if missing, and refreshes both `investments` view + `investments_view_update_instead()` to include new provider fields and metals handling (`0017_investment_custom_provider_history`).
- Migration `0021_price_provider_binance` replaces `coingecko`/`kraken` enum values with `binance` by altering `investments_base.price_provider` directly (not the `investments` compatibility view), dropping the default before enum conversion, then restoring `DEFAULT 'manual'` after conversion. The migration also handles PostgreSQL relation dependencies by backing up and dropping all dependent `public` views that reference `investments_base` (table-level or `price_provider` column-level dependencies), then recreating them from captured definitions; when the `investments` view is restored and `investments_view_update_instead()` exists, it recreates trigger `update_investments_view_instead` (`0021_update_price_provider_enum`).
- Migration `0022_add_kinesis_price_provider_enum` extends enum `price_provider` with value `kinesis`. Downgrade remaps `kinesis` rows to `manual`, rebuilds the enum without `kinesis`, and applies the same dependent-view/trigger handling pattern used by the prior enum migration to keep compatibility views functional (`0022_add_kinesis_price_provider_enum`).
- Historical Alembic baseline migration `0001_initial_database_schema` guarded indexes and triggers to only operate on base tables (`relkind='r'`) in `public`, preventing `cannot create index on relation "investments"` when `investments` is a compatibility view in inheritance-schema setups (`0001_initial_database_schema`).

**Response:**

```json
{
  "updated": 9,
  "total": 15,
  "prices": {
    "1": 185.5,
    "2": 45000.0
  },
  "priceSources": {
    "1": "close",
    "2": "live",
    "3": "cached",
    "4": "historical_fallback"
  }
}
```

- `total`: investments considered for refresh (with live providers)
- `updated`: investments whose DB row was actively updated this run
- `priceSources`: Map of investment ID → source type (one of `live`, `close`, `cached`, `historical_fallback`). Clients use this to detect stale prices when the live provider is unreachable (offline scenario).

### POST /api/investments

Create a new investment.

**Request Body:**

```json
{
  "name": "Apple Inc.",
  "symbol": "AAPL",
  "asset_class": "stock",
  "currency": "USD",
  "current_price": 185.5,
  "price_provider": "yahoo",
  "price_provider_id": "AAPL",
  "price_provider_latest_url": "https://example.com/latest",
  "price_provider_latest_path": "data.price",
  "price_provider_history_url": "https://example.com/history",
  "price_provider_history_path": "points",
  "price_provider_history_ts_path": "timestamp_ms",
  "price_provider_history_price_path": "price",
  "notes": "Tech stock"
}
```

Create/update request schemas now declare the existing price, interest, property, provider and
custom path fields for generated clients; this documents current behavior without changing
writes. Numeric bounds: `current_price` and `cadastral_income` 0–1e12, `interest_rate` −100–100,
`municipality_tax_rate` 0–100. Explicit null/empty numeric values clear optional storage fields.
Currency cannot be cleared. Name/symbol/location/municipality bounds are 200/20/300/200
characters; provider IDs are 200, URLs 500 and JSON paths 300. Provider URLs must be public
HTTP(S) targets and retain the existing server checks. Update also supports `is_active`,
`show_in_ticker` and `price_updated_at`; asset class remains immutable. Optional response metadata
and price/property fields remain nullable. See [[docs/api/portfolio-summary|summary scopes]] for
canonical all-investment and retained archive presentation reads.

Custom provider path configuration fields:

- `price_provider_latest_url`: endpoint used to resolve current/refresh price.
- `price_provider_latest_path`: JSON path to latest price value.
- `price_provider_history_url`: endpoint used to resolve historical chart points.
- `price_provider_history_path`: JSON path to array of history rows.
- `price_provider_history_ts_path`: JSON path (relative to each history row) for timestamp in ms.
- `price_provider_history_price_path`: JSON path (relative to each history row) for price.

Fallback compatibility:

- legacy `price_provider_url` and `price_provider_id` are still read for custom latest-price resolution.
- legacy-schema create compatibility: when DB relation `investments` lacks new custom-provider columns, create falls back to legacy insert fields and maps `price_provider_latest_path` → `price_provider_id`, `price_provider_latest_url` → `price_provider_url`.
- recommended schema state for full custom-provider latest/history compatibility is migration `0017_investment_custom_provider_history` (`0017_investment_custom_provider_history`).

**Required Fields:** name, asset_class

When supplied, `currency` must be a non-empty three-letter ISO code. It is
trimmed and normalized to uppercase. Explicit `null` or empty values return
`400 VALIDATION_ERROR`; omitting it on create defaults it to `EUR`.
PATCH applies the same validation and does not allow the investment currency to
be cleared.

Create-path contract:

- `create()` writes the canonical flat `investments` table. The controller rejects symbols longer
  than the table's `VARCHAR(20)` boundary before repository access, including API/import callers.

### GET /api/investments/:id

Get a single investment by ID.

### PATCH /api/investments/:id

Update an investment.

Validation and mutability rules:

- `asset_class` is immutable after creation; attempts to change it return `400` with `VALIDATION_ERROR`.
- `symbol` (ticker) is editable for unit-based investments but must be non-empty when provided and globally unique (case-insensitive).
- Route-level update now maps repository validation failures to `400` instead of generic `500` for business-rule violations.
- Existing DB `updated_at` triggers keep timestamp-only edit history (no previous-value history required).
- Yahoo, Binance and Kinesis prices are stored in the holding's currency. A change of `currency` converts its `current_price` at the latest rate and each stored close at the rate of its day; a close without a rate is removed. A typed price and the prices of a custom address stay as they are (Swift app, December 2026).
- A change of the symbol, provider or address that the prices come from deletes the stored closes and fetches those of the new source. A holding that becomes manual keeps them (Swift app, December 2026).

**Accepted body field — `show_in_ticker`** (boolean, optional):

- Controls whether this investment appears in the Portfolio Overview ticker tape.
- `true` (default): the holding is included in the ticker and its symbol is quoted from Yahoo.
- `false`: the holding is excluded; no Yahoo quote request is made for it.
- Persisted in the **`investment_ticker_prefs` side table** (not a column on `investments`). The repository `update()` method peels `show_in_ticker` out of the body — it is **not** in the `allowed` / `BASE_ALLOWED_FIELDS` column allow-lists — and UPSERTs into `investment_ticker_prefs` via `INSERT ... ON CONFLICT (investment_id) DO UPDATE`. Reads use `LEFT JOIN investment_ticker_prefs tp ON tp.investment_id = i.id` and return `COALESCE(tp.show_in_ticker, true) AS show_in_ticker`. Historical migration `0061_investments_show_in_ticker` **created this table** (not a column); it is part of the `0001` migration baseline. There is no `investments.show_in_ticker` column.
- The response includes `show_in_ticker` once migration 0061 has been applied (via the joined read path described above).
- The frontend `PortfolioTicker` `TickerManager` popover uses this field via an optimistic `PATCH` + React Query cache update (rolls back on error, invalidates investments + portfolio-summary on settle).

Code links: [[apps/node-backend/src/routes/investments.ts]], [[apps/node-backend/src/repositories/investmentRepository.ts]]

### DELETE /api/investments/:id

Delete an investment (hard delete).

Delete-path contract: `hardDelete()` targets the canonical flat `investments` table.

An investment with imported asset transfers or asset adjustments cannot be deleted: `409`, with the
advice to roll back that import or to archive the holding (Swift app, December 2026). A change to a
transaction that those transfers do not allow answers `400` with the reason.

### GET /api/investments/:id/transactions

Get portfolio transactions for an investment.

**Query Parameters:**

| Parameter | Type    | Default | Description                |
| --------- | ------- | ------- | -------------------------- |
| type      | string  | null    | Filter by transaction type |
| limit     | integer | 200     | Max items                  |
| offset    | integer | 0       | Items to skip              |

**Transaction Types:** buy, sell, gift, dividend, fee, tax, interest, rent_income, appreciation

### GET /api/investments/transactions

Get portfolio transactions for **multiple investments** in a single request.

This endpoint is intended for portfolio pages that need to load many holdings at once and avoids client-side N-request fan-out.

**Query Parameters:**

| Parameter              | Type    | Default  | Description                                                                                                                                                        |
| ---------------------- | ------- | -------- | ------------------------------------------------------------------------------------------------------------------------------------------------------------------ |
| `investment_ids`       | string  | required | Comma-separated investment IDs (e.g. `1,2,5`). Every element must be a plain base-10 integer in 1..2,147,483,647 — one malformed element rejects the whole request |
| `type`                 | string  | null     | Optional transaction type filter                                                                                                                                   |
| `per_investment_limit` | integer | 1000     | Newest rows per investment; invalid/non-positive values default to 1000, positive values cap at 5000                                                               |
| `limit`                | integer | null     | Optional global cap after ranking; omitted/empty means none, explicit invalid/non-positive defaults to 1, max 200000                                               |
| `offset`               | integer | 0        | Global offset after ordering                                                                                                                                       |

**Behavior notes:**

- Repository uses per-investment ranking (`ROW_NUMBER() OVER (PARTITION BY investment_id ORDER BY date DESC, id DESC)`) so each investment contributes at most `per_investment_limit` rows.
- Final result is globally ordered by `date DESC, id DESC`.
- `total` is computed with the same `investment_ids` + `type` filter before **both** per-investment and global limits. A total greater than the returned count does not imply that offset paging can access rows beyond the per-investment cap.
- The response uses `PortfolioTransactionList`: `items`, `total`, `limit`, `offset`, and `links`. `limit` is numeric, never null: it is the explicit global cap or `items.length` when no cap was requested; an empty unbounded result therefore has `limit: 0`.
- This is the ordinary CRUD transaction table, excluding separate custody and asset-adjustment events. The web loader requests `per_investment_limit=1000`.
- The route also accepts repeated `investment_ids` occurrences; generated clients keep the existing comma-joined string form.
- The route cache key includes investment IDs, type, per-investment limit, global limit, and offset, so differently capped requests do not share a cached page.

### PUT /api/investments/transactions/broker

Atomically re-tag 1–500 reviewed portfolio transactions from one broker partition to another, or
to Unassigned (`null`). The request is a strict object:

```json
{
  "transaction_ids": [101, 102],
  "from_account_id": 4,
  "to_account_id": 7,
  "idempotency_key": "75557a9d-4dee-453a-9ef6-3b1b56a54b86"
}
```

All IDs must be distinct positive int32 values. The destination must be an active `brokerage`,
`crypto_exchange`, or `wallet` account; `null` means Unassigned. The source may be archived so
account-close recovery remains possible.

The source is a compare-and-set precondition. If any row is missing or no longer has exactly that
source assignment, the endpoint returns `409 CONFLICT` without changing any row. Before the one
set-based update, the service projects the complete affected investment histories and rejects a
move that creates or worsens a broker-partition oversell or breaks dated custody/adjustment history.
A re-tag is an assignment correction; imported dated partial transfers use the separate ADR-177
custody ledger and retain original acquisition lots/FX.

A repeated request is recognised from the current assignments, not from stored state
([[docs/adr/231-remove-audit-history|ADR-231]]). When `from_account_id` and `to_account_id`
differ and every selected row already sits on `to_account_id`, the endpoint writes nothing and
returns a receipt with `replayed: true` and `changed_count: 0`, whatever the key and even if the
request was never sent before. The destination eligibility check still runs first. `idempotency_key` must be a UUID; it is echoed in the receipt but never stored,
so reusing a key with a different body is not a `409`. A selection that is partly on the source
and partly on the destination is stale and returns `409`.

The receipt contains `idempotency_key`, both account IDs, the sorted `transaction_ids`,
`previous_assignments`, `selected_count`, `changed_count`, and `replayed`. `previous_assignments`
records each row's broker before this call, so a replay reports the destination. The receipt has
no `receipt_id` or `created_at` and is not persisted; removing those two fields was a breaking
change to the receipt schema. The web dialogs report `selected_count` as the moved count for a
replay (`retagMovedCount()` in `apps/frontend/src/lib/api/portfolio.ts`).

This route has a separate 30 requests/minute limiter in addition to the investments group limiter.
The eligibility check, the full-history invariant and the compare-and-set update run in one
`BEGIN IMMEDIATE` transaction on the single writer connection. No other write, including an
account close or a write to `portfolio_transactions`, `portfolio_asset_transfers` or
`portfolio_asset_adjustments`, can run until it commits. This replaces the former account row lock
and `SHARE ROW EXCLUSIVE` table lock ([[docs/adr/263-sqlite-replaces-postgresql|ADR-263]]).

> [!warning] `investment_ids` contract (2026-08-11 — breaking for malformed ids)
> A malformed element is now a `400 VALIDATION_ERROR` (`"investment_ids contains invalid value: <value>"`). It used to be `parseInt` + `filter(Number.isInteger)`, which took the leading digits of anything: `?investment_ids=12abc` returned **investment 12**'s transactions, `5,12abc` returned 5 **and** 12, and `1e3` returned investment 1 — a `200` describing a holding the caller never named. The identical parse ran again inside `portfolioTxRepo.reads.ts`; that layer now delegates to `validateId` too, but keeps dropping rather than throwing. Absent or empty is unchanged: this param is required, so it is still `400 investment_ids is required`.
>
> `openapi.yaml` documented this filter as `investment_id` (singular, optional) until 2026-08-11; the route has only ever read `investment_ids`. The spec now matches the implementation. `useInvestments.ts` already sent the plural form. Full accept set: [[docs/security/input-validation#Comma-separated ID Query Params (transactions list + export)|Input Validation]].

**Response:**

```json
{
  "items": [
    {
      "id": 1,
      "investment_id": 5,
      "type": "buy",
      "date": "2026-01-15",
      "amount": 1855.0,
      "units": 10,
      "price_per_unit": 185.5,
      "fees": 5.0,
      "currency": "USD",
      "fx_rate_to_eur": 0.92,
      "import_batch_id": "12",
      "created_at": "2026-01-15T10:00:00Z"
    }
  ],
  "total": 500,
  "limit": 1000,
  "offset": 0,
  "links": []
}
```

Code links: [[apps/node-backend/src/routes/investments.ts]], [[apps/node-backend/src/repositories/portfolioTransactionRepository.ts]], [[apps/frontend/src/lib/api.ts]], [[apps/frontend/src/hooks/usePortfolio.ts]]

`import_batch_id` records portfolio-import provenance. It is a decimal string
when the row was created by a portfolio import because the database driver reads `BIGINT`
columns as decimal strings, as node-postgres did before
[[docs/adr/263-sqlite-replaces-postgresql|ADR-263]]. It is `null` for manual transactions and
transactions created before migration 0086 added attribution.

### POST /api/investments/:id/transactions

Create a portfolio transaction.

POST and PATCH share one request-body parser for transaction type, dates, money fields, currency,
notes, recurrence fields, and `account_id`. Malformed dates, non-finite or out-of-range numbers,
non-boolean `is_recurring`, invalid recurrence intervals, and non-string notes return
`400 VALIDATION_ERROR` before a repository write. Decimal numeric strings, including exponent
notation, remain accepted and are normalized to numbers for compatibility. Create still requires
`type` and `date`; PATCH treats every field as optional.

**Request Body:**

```json
{
  "type": "buy",
  "date": "2026-01-15",
  "amount": 1855.0,
  "units": 10,
  "price_per_unit": 185.5,
  "fees": 5.0,
  "taxes": 0.0,
  "dividend_amount_convention": "unknown",
  "currency": "USD",
  "fx_rate_to_eur": 0.92,
  "note": "Initial purchase",
  "is_recurring": false,
  "recurrence_interval": "monthly",
  "recurrence_end_date": "2027-01-15"
}
```

**Request Body Fields:**

| Field                      | Type                    | Required | Description                                                                                                                                     |
| -------------------------- | ----------------------- | -------- | ----------------------------------------------------------------------------------------------------------------------------------------------- |
| type                       | string                  | Yes      | Canonical transaction type: buy, sell, dividend, fee, tax, interest, rent_income, appreciation, gift, split, merger, spinoff, return_of_capital |
| date                       | string                  | Yes      | Transaction date (YYYY-MM-DD)                                                                                                                   |
| amount                     | number                  | No       | Total amount (auto-computed if missing for unit-based types)                                                                                    |
| units                      | number                  | No       | Number of units (required for buy/sell/gift on unit-based assets)                                                                               |
| price_per_unit             | number                  | No       | Price per unit (auto-computed if missing for unit-based types)                                                                                  |
| fees                       | number                  | No       | Transaction fees                                                                                                                                |
| taxes                      | number                  | No       | Transaction taxes (supported for dividend transactions)                                                                                         |
| dividend_amount_convention | gross \| net \| unknown | No       | Whether a dividend amount is before or after withholding tax; defaults to `unknown` (ADR-126)                                                   |
| currency                   | string                  | No       | Currency code (defaults to investment currency)                                                                                                 |
| fx_rate_to_eur             | number                  | No       | FX rate to EUR at transaction date                                                                                                              |
| note                       | string                  | No       | Transaction note                                                                                                                                |
| is_recurring               | boolean                 | No       | Whether this transaction is recurring                                                                                                           |
| recurrence_interval        | string                  | No       | Recurrence pattern: daily, weekly, biweekly, monthly, quarterly, yearly.                                                                        |
| account_id                 | integer \| null         | No       | Owning account for the lot (ADR-091). Absent or `null` leaves it unassigned. Accepted here all along — undocumented until 2026-08-11            |
| recurrence_end_date        | string                  | No       | End date for recurring transactions (YYYY-MM-DD)                                                                                                |

**Required Fields:** type, date (additional type-specific validation below)

Unit-based buy/sell behavior (asset classes: stock, etf, crypto, metals):

- Request may include any 2 of `amount`, `units`, `price_per_unit`; backend computes the missing third value.
- If all 3 are provided and inconsistent, request is rejected with `400`.
- Precision policy during normalization/storage: `amount` (4 decimals), `units` (8 decimals), `price_per_unit` (6 decimals).
- `amount` must agree with `units × price_per_unit` within one cent, or within `units × 0.0000005 + 0.0001` when that is more: the rounding of the price to 6 decimals over that many units (Swift app, December 2026). A price that rounds to 0 is refused.
- Compatibility tolerance is applied for all-3-field consistency checks to avoid false rejections from client-side rounding differences.
- Oversell protection: `sell` transactions are rejected with `400` / `VALIDATION_ERROR` when `units` exceed net units held on the transaction date.

Dividend behavior:

- `dividend` transactions support optional `fees` and `taxes`.
- `dividend_amount_convention` records whether `amount` is gross, net, or unknown. A non-dividend
  row may only use `unknown`. Existing rows default to `unknown` after migration 0097.

Gift behavior (unit-based assets):

- New `gift` transaction type requires `units`.
- `amount` defaults to `0` when omitted (optional basis amount can still be provided).
- `fees` and `taxes` are forced to `0`.

Create-path compatibility:

- `portfolio_transactions` is one flat table on every supported install. Migration 0087 converts the former inheritance layout before the backend starts accepting requests ([[docs/adr/109-flat-investments-schema-canonical|ADR-109]]).
- `investmentService` validates request field shapes. `portfolioTransactionService.create` and `portfolioTransactionRules` own type-specific normalization, unit math, recurrence hygiene, and sell-availability policy before the repository performs a parameterized insert ([[apps/node-backend/src/services/investmentService.ts]], [[apps/node-backend/src/services/portfolio/portfolioTransactionService.ts]], [[apps/node-backend/src/services/portfolio/portfolioTransactionRules.ts]]).
- Optional `fx_rate_to_eur` is accepted and persisted for portfolio transactions, enabling transaction-level FX locking for later P&L calculations ([[apps/node-backend/src/services/investmentService.ts]], `0016_add_fx_rate_to_portfolio_transactions`, [[apps/frontend/src/types/api.ts]]).
- `POST /api/investments/:id/transactions` forwards the investment lookup's `asset_class` into `portfolioTransactionService.create` as `preloaded_asset_class`, so the service can skip a duplicate metadata query while preserving validation and response behavior ([[apps/node-backend/src/services/investmentService.ts]], [[apps/node-backend/src/services/portfolio/portfolioTransactionService.ts]]).
- `POST /api/investments/refresh-prices` now performs update writes in bounded batches (instead of one unbounded `Promise.all`) to reduce DB/pool contention spikes while preserving response payload semantics (`updated`, `total`, `prices`, `priceSources`) and per-investment update behavior ([[apps/node-backend/src/routes/investments.ts]]).
- Migration safety note: in inherited-schema deployments where `portfolio_transactions` is a compatibility view, migration `0016_add_fx_rate_to_portfolio_transactions` now checks relation kind before running `ALTER TABLE` (`r`/`p` only) and keeps the view recreation path for `relkind='v'`, so migration does not fail on view-backed schemas (`0016_add_fx_rate_to_portfolio_transactions`, [[docs/features/portfolio|Feature: Portfolio & Investments]]).
- Add/Edit portfolio transaction dialogs expose an optional `fx_rate_to_eur` field and pass it through to create payloads when set ([[apps/frontend/src/features/portfolio/AddPortfolioTxnDialog.tsx]], [[apps/frontend/src/features/portfolio/EditPortfolioTxnDialog.tsx]], [[apps/frontend/src/hooks/usePortfolio.ts]]).
- If `fx_rate_to_eur` is omitted, FX conversion uses historical rates from `exchange_rates` for transaction dates; missing rows are auto-backfilled from ECB historical data at startup, with nearest DB historical-rate fallback when exact dates are unavailable ([[apps/node-backend/src/services/currency/currencyConversionService.ts]], [[apps/node-backend/src/main.ts]]).

### ~~POST /api/investments/:id/move~~ _(removed 2026-07-22 — WP-C1 / ADR-108)_

> **Removed.** The ADR-091 move endpoint and `moveHoldingService` remain deleted. Whole-lot
> assignment correction uses `PUT /api/investments/transactions/broker`, or the transaction PATCH
> for one row. ADR-177 introduces dated partial custody through reviewed statement imports and
> `portfolio_asset_transfers`; it does not restore this deleted endpoint. Original acquisition
> lots and FX carry across custody. See [[docs/features/portfolio-import]] and
> [[docs/adr/177-reviewed-history-reconciliation-and-custody-ledger]].

### PATCH /api/investments/transactions/:txnId

Update a portfolio transaction by transaction ID.

> [!warning] `:txnId` and `account_id` contract (2026-08-11 — breaking for malformed ids)
> Applies to `PATCH` and `DELETE /api/investments/transactions/:txnId` and to `POST /api/investments/:id/transactions`.
>
> **`:txnId`** now accepts only a plain base-10 integer in 1..2,147,483,647 (`400 VALIDATION_ERROR` — `"Invalid transaction ID"` — otherwise). These two were the only routes in `routes/investments.ts` with **no id middleware at all**, and `requireTxnId` was a `parseInt` guarded by `isNaN`/`<= 0`: `DELETE /transactions/12abc` answered **`204` having hard-deleted transaction 12**, `1e3` deleted transaction 1, and `PATCH` retargeted the same way. Both routes now carry `validateIntParam('txnId')` as well.
>
> **`account_id`** on both write bodies now goes through `validateId`. It was a bare `Number()` with no integer check whatsoever — `'1e3'` booked the lot against account **1000**, `'0x10'` against 16, `true` against 1 and `[7]` against 7, all `201`, while `'12abc'` reached Postgres as `NaN` and 500'd. `PATCH` forwarded the field raw through the repository allow-list, where Postgres' hex-literal parsing turned `'0x10'` into account 16. `0`, negatives and `''` now 400 instead of 500ing at the FK.
>
> Null/absent semantics are unchanged: on create both mean _no account_; on `PATCH`, `null` unassigns and an absent key leaves the column alone. No shipped caller breaks — `lib/api/portfolio.ts` types `txnId` and `account_id` as `number`, and `EditPortfolioTxnDialog` takes the account id from the account picker's server rows. Full accept set: [[docs/security/input-validation#validateIntParam|Input Validation]].

Update endpoint notes:

- Route is available at `PATCH /api/investments/transactions/:txnId` ([[apps/node-backend/src/routes/investments.ts]]).
- The shared POST/PATCH body parser validates common field shapes at the service boundary;
  `portfolioTransactionService.update` and `portfolioTransactionRules` enforce type-specific unit
  math, oversell checks, and recurrence-window rules before a parameterized repository update.
- Transaction `type` is immutable on edit; attempts to change it return `400` with `VALIDATION_ERROR`.
- A dividend's `dividend_amount_convention` can be changed between `gross`, `net`, and `unknown`;
  this is the repair path for legacy rows whose tax estimates are incomplete (ADR-126).
- **Account reassignment:** `account_id` (integer) or `null` can be included in the PATCH body to reassign or unassign a lot's account without changing any other fields. An absent key leaves the column alone. This is how `EditPortfolioTxnDialog`'s account selector persists its change.
- Unit-based buy/sell updates enforce the same 2-of-3 pricing rule as create: when changing pricing fields, client must send at least 2 of `amount`, `units`, `price_per_unit`, and backend computes the missing value.
- If all 3 pricing fields are sent on update and inconsistent, request is rejected with `400` (with the same precision normalization and compatibility tolerance handling as create).
- Optional `fx_rate_to_eur` is supported on update payloads as well; `null` clears a stored rate,
  while an absent key leaves it unchanged. This includes the UI edit flow
  ([[apps/frontend/src/features/portfolio/EditPortfolioTxnDialog.tsx]],
  [[apps/node-backend/src/services/investmentService.ts]],
  [[apps/node-backend/src/services/portfolio/portfolioTransactionService.ts]]).
- `null` clears `recurrence_interval` and `recurrence_end_date`; absent keys leave them unchanged.
- Oversell protection also applies on update: edited `sell` rows are rejected when resulting sold units exceed holdings for the effective transaction date.

Update-path compatibility:

- Updates target the canonical flat `portfolio_transactions` table. Migration 0087 owns conversion from the retired inheritance layout; runtime schema-shape fallbacks are no longer part of the supported write path ([[docs/adr/109-flat-investments-schema-canonical|ADR-109]], [[apps/node-backend/src/repositories/portfolioTxRepo.writes.ts]]).
- Migration `0016_add_fx_rate_to_portfolio_transactions` retains its relation-kind guard for historical upgrade ordering, while current installs reach the flat-table runtime contract through the full migration chain (`0016_add_fx_rate_to_portfolio_transactions`).

### DELETE /api/investments/transactions/:txnId

Delete a portfolio transaction.

Delete-path contract: `hardDelete()` targets the canonical flat `portfolio_transactions` table.

### GET /api/investments/:id/summary

Get investment summary with holdings breakdown.

**Response:**

```json
{
  "investment_id": 1,
  "breakdown": {
    "total_units": 50,
    "total_cost": 9000.0,
    "current_value": 9275.0,
    "total_dividends": 250.0,
    "total_fees": 25.0
  }
}
```

## Examples

### List Investments

**curl:**

```bash
curl "http://localhost:3002/api/investments?limit=20"
```

**apiClient:**

```ts
const { data } = await apiClient.getInvestments({ limit: 20 });
```

### Create Investment

**curl:**

```bash
curl -X POST http://localhost:3002/api/investments \
  -H "Content-Type: application/json" \
  -d '{
    "name": "Apple Inc.",
    "asset_class": "stock",
    "symbol": "AAPL",
    "currency": "USD",
    "price_provider": "yahoo"
  }'
```

**apiClient:**

```ts
const investment = await apiClient.createInvestment({
  name: "Apple Inc.",
  asset_class: "stock",
  symbol: "AAPL",
  currency: "USD",
  price_provider: "yahoo",
});
```

### Add Portfolio Transaction

**curl:**

```bash
curl -X POST http://localhost:3002/api/investments/5/transactions \
  -H "Content-Type: application/json" \
  -d '{
    "type": "buy",
    "date": "2026-01-15",
    "units": 10,
    "price_per_unit": 185.50,
    "currency": "USD"
  }'
```

**apiClient:**

```ts
const txn = await apiClient.createPortfolioTransaction(5, {
  type: "buy",
  date: "2026-01-15",
  units: 10,
  price_per_unit: 185.5,
  currency: "USD",
});
```

### Update Prices

**curl:**

```bash
curl -X POST http://localhost:3002/api/investments/update-prices
```

**apiClient:**

```ts
await apiClient.updateInvestmentPrices();
```

## Price Providers

| Provider | Asset Classes       | Description         |
| -------- | ------------------- | ------------------- |
| manual   | all                 | Manual price entry  |
| binance  | crypto              | Binance market data |
| yahoo    | stock, etf, metals  | Yahoo Finance       |
| kinesis  | metals, commodities | Kinesis market data |
| custom   | all                 | Custom API          |

## Belgian Tax Fields

For real estate investments:

- `municipality`: Belgian municipality name
- `cadastral_income`: Cadastral income (kadastraal inkomen)
- `municipality_tax_rate`: Municipal tax rate

## Related

- [[docs/api/watchlist|Watchlist API]]
- [[docs/adr/002-database-schema|Database Schema]]
- [[docs/adr/231-remove-audit-history|ADR-231: Remove audit history]] (stateless broker re-tag replay)

Metals implementation code links: [[apps/node-backend/src/repositories/investmentRepository.ts]], [[apps/node-backend/src/repositories/infoRepository.ts]], [[apps/node-backend/src/services/priceProviderService.ts]]

Historical quote cache code links: [[apps/node-backend/src/services/priceProviderService.ts]], [[apps/node-backend/src/config/kinesisConfig.ts]], [[apps/node-backend/src/routes/investments.ts]], [[apps/node-backend/src/main.ts]], `0019_asset_price_history_cache`

## Research history contract

The named OpenAPI investment history response matches the existing runtime:
`{investment_id,provider,points:[{timestampMs,price}]}`. `from_ms`/`to_ms` are inclusive epoch
millisecond bounds; unparseable/non-finite values leave a bound absent. `db_only` defaults true.
The former documented `start_date`/`end_date` parameters remain accepted but ignored and are
deprecated in favor of the actual bounds. Clients can map timestamp/price fields structurally
to chart points for the browser presentation helpers in `packages/shared-utils/src/research/presentation.ts`,
retaining existing historical source/provider behavior.

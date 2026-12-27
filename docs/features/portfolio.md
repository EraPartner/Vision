---
title: Feature - Portfolio & Investments
type: feature
status: active
date: 2026-12-26
last_modified: 2026-12-26
updated: 2026-12-26
tags: [feature, portfolio, investments, stocks, crypto, metals, phase-1, phase-3.5, phase-3.6, phase-9, phase-8, phase-14, pdf-export, offline-resilience, stale-prices, online-status-detection, graceful-degradation, portfolio-summary, realtime-totals, decimal-precision, monetary-math, snapshot-valuation-parity, fixed-income-accrual, real-estate-appreciation, net-worth-reconciliation, historical-fx, snapshot-fx, loading-states, error-states, page-error, skeleton, portfolio-unit-math, shared-utils, splits-event, return-of-capital, banker-rounding, fx-attribution, asset-gain, fx-gain, purchase-date-rates, value-fx-neutral, adr-074, adr-091, adr-100, per-account, move-holding, close-account, brokerage-fanout, rebalancing, saved-plans, cash-aware, cross-workspace, adr-098, portfolio-ticker, marquee, live-quotes, ticker-manager, show-in-ticker, migration-0061, fx-aware-pnl, unified-detail-dialog, useFxAwarePnl]
aliases: [portfolio-feature, investments-feature, holdings, net-worth, stocks, crypto, real-estate, savings, bonds, metals, performance, watchlist]
description: "Track stocks, ETFs, crypto, metals, real estate, savings, and bonds; includes Phase 8 PDF report export with 6 portfolio sections. 2026-05-29 adds historical FX in snapshots and loading/error states on all asset pages. June 2026 adds snapshotBuilder split/return_of_capital events, APP_TIMEZONE day-boundary fix, shared portfolioUnitMath.ts, and FX attribution UI (ADR-074): asset gain / FX effect decomposition on overview, performance, asset pages, and investment detail."
related_code: ["apps/node-backend/src/routes/investments.ts", "apps/node-backend/src/services/priceProviderService.ts", "apps/node-backend/src/services/portfolioPerformanceSnapshotService.ts", "apps/node-backend/src/services/info/performanceHelpers.ts", "apps/node-backend/src/services/portfolio/portfolioSummaryService.ts", "apps/node-backend/src/services/portfolio/rebalanceTargets.ts", "apps/node-backend/src/routes/info/portfolioSummary.ts", "apps/frontend/src/pages/portfolio/PortfolioPage.tsx", "apps/frontend/src/pages/portfolio/MetalsPage.tsx", "apps/frontend/src/hooks/portfolio/usePortfolioSummary.ts", "apps/frontend/src/hooks/usePortfolio.ts", "apps/frontend/src/lib/api.ts"]
---

# Feature: Portfolio & Investments

## History completeness and error handling

`usePortfolio` separates inventory, valuation and transaction history. Inventory follows every
500-item page, including inactive investments; a short first page is not a complete inventory.
Ordinary overview consumers retain the latest 50 transactions per investment, requested in
sequential bulk groups of at most 100 IDs. A bulk endpoint failure is exposed to the user instead
of falling back to an unbounded request per investment or presenting empty history.

Consumers that calculate across history opt into `completeHistory`; tax overview, portfolio tax
and available tax years include archived holdings. `completeAssetClass: "real_estate"` retrieves
complete real-estate history without downloading every other holding's history. Complete reads
follow 1,000-row pages with at most four investments in flight. Premature pagination termination
is an error. Investment detail loads its own complete history only while open, with a retry state
on failure. Inventory and all history query paths forward cancellation to their HTTP requests;
unmounting stops active reads and queued pages instead of leaving old requests running during
a new mount. Caller cancellation is not retried, including during retry backoff. Overview
valuation remains server-summary based.

Monthly rent is computed on the server since 2026-10-19
([[docs/adr/216-server-owned-domain-calculations|ADR-216]]): each portfolio-summary item carries
`monthlyRent`, the latest `rent_income` amount converted from its booking currency (then the
investment's currency, EUR only if neither declares one) at the latest stored rate, and the
`real_estate` asset-class totals carry `estimatedMonthlyRent` plus `monthlyRentRateMissing`. A
missing stored rate makes `monthlyRent` `null`; the Real Estate page then shows an explicit
missing-rate error instead of a partial total. The browser rent conversion
(`hooks/portfolio/monthlyRent.ts`) was removed. A failed history request does not silently become
zero tax or rent. See [[docs/features/portfolio-tax]] and [[docs/performance/caching-strategies]].

Aggregate and per-property annual yield use the server's converted rent with the canonical
display-currency property value as denominator. Rendered page tests
(`RealEstateRent.integration.test.tsx`, MSW-mocked HTTP) cover server-supplied rent and yield, and
the missing-rate error with retry recovery.

The Stocks, Crypto, Metals, Real Estate and Savings page totals and the Portfolio allocation chart
read the server's `byAssetGroup` / `byAssetClass` totals through
`hooks/portfolio/assetGroupTotals.ts` (`findHoldingTotals`) instead of summing or converting
holdings in the browser; see [[docs/api/portfolio-summary|Portfolio Summary API]].



> [!tip] Historical performance and current totals
> [Open the journey](../flow-visualizer.html#portfolio-valuation). See [[docs/guides/visual-learning|Understand Vision Visually]] for the reading paths and conceptual diagrams.

## Shareable view state

- The merged Portfolio page stores the hero `period` (`1m|3m|6m|1y|3y|all`, default omitted) and the non-default `fx_neutral=true` toggle in the URL. `/portfolio/performance` redirects to `/portfolio` and preserves the query string.
- Rebalance stores the source model or plan plus the full custom draft in repeated `target=<sleeve>:<percentage>` params, with optional `name` and presence-based `cap`. Empty unfinished fields survive reload. Switching back to a model removes only rebalance-owned params.
- URL drafts contain allocation inputs only. They do not include account data, holdings, transaction data, or credentials. They do expose the saved plan identifier, draft plan name, target percentages, and optional cash-cap value to browser history and anyone who receives the URL.

## Overview

Vision's portfolio management tracks various investment types with live price updates and comprehensive transaction history.

### Merged Portfolio page (2026-10-06)

`/portfolio` renders one screen, `pages/portfolio/PortfolioPage.tsx`, which replaces the former
`PortfolioOverviewPage` and `PerformancePage`. `/portfolio/performance` is a legacy redirect to
`/portfolio` that keeps the query string, so saved `period`/`fx_neutral` links keep working. The
Performance sidebar entry was removed.

Layout, top to bottom:

- **Header**: title "Portfolio", subtitle "{n} investments · prices as of {time}" (the second part
  is omitted when no live quote timestamp exists), a Refresh prices icon button, a More-actions menu
  (Export PDF…, Customize…, Import history) and the primary Add investment action. The
  `StalePricesBanner` and the provisional-data note stay above the content.
- **Value hero**: eyebrow "Value", the live total, the period gain in gain/loss colour with sign and
  percentage, a 1M–All segmented period picker (URL `period`) and a scrubbable area chart of value
  with invested capital as a dashed series. For "all" the gain is the live `totals.totalGainLoss` /
  `totalReturnPct`; for a bounded period it is
  `(value_end − value_start) − (invested_end − invested_start)` over the first snapshot value plus
  net contributions.
- **Return figures**: Investment return (all-time), Per year (in the Swift app the
  money-weighted return, [[docs/adr/300-returns-that-follow-the-money|ADR-300]]), After inflation (`—` plus "Inflation data missing" when no inflation data) and Realized
  (`—` plus "No sales yet" when nothing was sold). Each has an ⓘ disclosure.
- **Unknown figures** (Swift app): a trade in a currency without any stored rate leaves the cost and
  the gain of its holding "Unavailable"; its value still counts. A share without a quote is in
  neither the total nor any day of the chart. Savings, a bond or a property with a value and no
  transactions counts that value as put in.
- **Sales and splits by hand** (Swift app): a sale of savings, a bond or property can be marked as the
  end of the holding, so what it brought less is a realised loss. A split is entered with the units
  held after it. Capital that is paid back in a foreign currency brings its exchange result as a
  realised gain or loss.
- **Holdings**: list rows with an asset-class glyph, name, "class · symbol", trailing value and
  return. A Value | Return segmented sort and the broker filter sit in the header. Activating a row
  opens the investment detail dialog; the row menu offers Details, Add transaction, Archive and
  Delete (both confirmed). Oversold badges, the unassigned-lot nudge and the subtotal footer are kept.
- **Asset allocation**: one horizontal stacked bar by asset class with a legend of amounts and
  shares, plus a Rebalance link to `/portfolio/rebalance`.
- **Widgets** (hideable via Customize…, page key `portfolio`): ticker, Gains, income and costs,
  exposure, value by class chart with the FX-neutral toggle, value by broker, relative performance,
  monthly returns and top performers, market news, and archived investments (with restore).

The Gains, income and costs breakdown shows proved imported broker account fees separately
from security fees, plus `gainAfterFees` from [[docs/api/portfolio-summary]]. Investment returns,
per-holding cost basis, realized/unrealized gains and charts retain their security scope. Account
fees convert at their transaction dates, count once and are not allocated to stocks. A missing
historical fee rate uses a disclosed current-rate fallback. Older summary responses omit these
rows because their account cost subtotal is unavailable.

When no snapshot history exists yet the hero chart slot shows "No performance history yet" with a
Refresh prices action; when there are no investments at all the page shows the empty state with
Add investment.

Code links: [[apps/frontend/src/pages/portfolio/PortfolioPage.tsx]], [[apps/frontend/src/lib/routePreload.ts]], [[apps/frontend/src/pages/__tests__/portfolio/PortfolioPage.integration.test.tsx]]

### Live-price provenance (2026-08-27)

Portfolio totals now show a compact `Prices as of …` caption even while quotes are still within the
24-hour stale threshold. The Portfolio page subtitle and the first summary card on Stocks, Crypto,
and Metals use the oldest valid `price_updated_at` among their live-provider holdings. That minimum
is the truthful lower bound for an aggregate value. Manual-provider holdings are excluded because
their values do not depend on a remote quote. If any included live holding has no valid timestamp,
the caption says `Live prices not fetched` instead of making a partial timestamp claim. The holdings
table repeats the same status in a keyboard-focusable tooltip on the Price column header.

This frontend aggregate rule intentionally differs from the portfolio PDF cover. The PDF keeps the
backend report-provenance contract based on `MAX(price_updated_at)`, which describes the latest
recorded live update rather than the freshness lower bound of every holding in the visible total.

Code links: [[apps/frontend/src/features/portfolio/PriceFreshnessCaption.tsx]], [[apps/frontend/src/utils/priceStaleness.ts]], [[apps/frontend/src/pages/portfolio/PortfolioPage.tsx]], [[apps/frontend/src/pages/portfolio/StocksPage.tsx]]

Under the hood, portfolio storage uses the canonical flat `investments` and
`portfolio_transactions` tables. Migration 0087 converted the former base/child inheritance shape
before the backend starts; those relations are retained only as operator-removable rollback copies
on installations that were converted (ADR-109).

## Supported Asset Classes

| Asset Class | Description                  | Examples           |
| ----------- | ---------------------------- | ------------------ |
| stock       | Individual stocks            | AAPL, MSFT, TSLA   |
| etf         | Exchange-traded funds        | IWDA, VWCE         |
| crypto      | Cryptocurrencies             | BTC, ETH           |
| metals      | Precious metals (unit-based) | GC=F, SI=F         |
| real_estate | Property investments         | Apartments, houses |
| savings     | Savings accounts             | Term deposits      |
| bonds       | Fixed income                 | Government bonds   |

## Investment Management

### Creating Investments

```javascript
POST /api/investments
{
  "name": "Apple Inc.",
  "symbol": "AAPL",
  "asset_class": "stock",
  "currency": "USD",
  "current_price": 185.50,
  "price_provider": "yahoo",
  "price_provider_id": "AAPL"
}
```

Implementation notes:

- Backend route parsing/normalization for investment list and transaction-list endpoints now reuses shared helpers (`parseDefaultListOptions`, `parseBulkTransactionsOptions`, `parseInvestmentTransactionsOptions`, `parseDbOnlyQueryValue`, `parseRequestId`, `parseTxnRequestId`) to reduce duplication while preserving endpoint defaults/clamping/validation behavior ([[apps/node-backend/src/routes/investments.ts]]).

### Price Providers

| Provider | Asset Classes       | API                                                   |
| -------- | ------------------- | ----------------------------------------------------- |
| manual   | all                 | User-entered prices                                   |
| binance  | crypto              | Binance market data                                   |
| yahoo    | stock, etf, metals  | Yahoo Finance                                         |
| kinesis  | metals, commodities | Kinesis market data                                   |
| custom   | all                 | Custom API endpoint(s) for latest + historical quotes |

### Editing Investments

Investment details can be edited from portfolio details/list UIs via dedicated edit dialogs.

Editable fields:

- Name (`name`)
- Ticker/symbol (`symbol`) for unit-based assets
- Currency (`currency`)
- Current price (`current_price`) when using manual provider on unit-based assets
- Price provider fields (`price_provider`, `price_provider_id`, `price_provider_url`)
- Custom provider advanced fields (`price_provider_latest_url`, `price_provider_latest_path`, `price_provider_history_url`, `price_provider_history_path`, `price_provider_history_ts_path`, `price_provider_history_price_path`)

Constraints:

- `asset_class` cannot be changed after creation.
- `symbol` must be non-empty when set and globally unique (case-insensitive).
- Edit history is timestamp-only via `updated_at` (no full value history).

Code links: [[apps/frontend/src/features/portfolio/EditInvestmentDialog.tsx]], [[apps/frontend/src/features/portfolio/InvestmentDetailDialog.tsx]], [[apps/node-backend/src/repositories/investmentRepository.ts]]

### Archiving and Restoring Investments

Archive is the reversible lifecycle action for a holding that should no longer appear in the
current portfolio. It sets `is_active=false`; it does not delete the investment or its transaction
history. Active portfolio pages, current totals, ticker choices, and manual trade broker defaults
exclude archived holdings.

The Portfolio page provides an **Archived investments** widget. Archived rows are clearly marked,
retain a read-only detail and transaction-history view, and can be restored. Restoring sets
`is_active=true` and returns the holding to current views and totals. Archive, restore, and other
investment mutations invalidate both the investment and portfolio-transaction query families.

Since 2026-10-19 archived figures come from the server: `usePortfolio` requests
`GET /api/info/portfolio-summary?active=false` (only when an archived holding exists) and
`usePortfolioSummaries` takes each archived holding's canonical summary, with dated FX and the
configured cost-basis method. The browser no longer rebuilds archived summaries at today's FX
([[docs/adr/216-server-owned-domain-calculations|ADR-216]]).

Code links: [[apps/frontend/src/features/portfolio/ArchivedInvestmentsCard.tsx]], [[apps/frontend/src/features/portfolio/InvestmentDetailDialog.tsx]], [[apps/frontend/src/hooks/usePortfolio.ts]], [[apps/frontend/src/hooks/portfolio/usePortfolioSummaries.ts]]

### Price Refresh

```
POST /api/investments/refresh-prices
```

Updates all investments with non-manual price providers.

When markets are closed or providers return missing/zero values, refresh uses a fallback chain:

- `live`: real-time quote
- `close`: previous close or latest historical close quote (Yahoo)
- `cached`: last non-zero `current_price` already stored in DB
- `historical_fallback`: last persisted point from `asset_price_history` when live providers are unreachable (offline scenario)

The refresh API response includes `priceSources` per investment ID so clients can show where each price came from. When the live provider is unreachable and the backend falls back to `historical_fallback` or `cached` sources, the frontend displays a warning toast (`portfolio.refreshedPricesStale`) with a count of stale prices instead of a plain success message, making the degradation explicit to the user.

Implementation notes:

- Yahoo provider resolution now follows Market Lookup style symbol handling by accepting `price_provider_id` first and falling back to `symbol` when needed.
- Kinesis provider now resolves symbol/timeframe/from-date through a shared helper for both live and historical paths, keeping lookup behavior consistent.
- Kinesis refresh eligibility accepts either explicit `price_provider_id` or name/symbol mapping via Kinesis asset config.
- Refresh price persistence updates the canonical flat `investments` table directly.
- Custom provider refresh can resolve latest quote either via explicit latest path, or from latest point in configured history payload when latest path is not provided.
- New API endpoint `GET /api/investments/:id/price-history` serves provider-backed history (yahoo/custom) with read-through DB persistence in `asset_price_history`.
- Historical migrations 0017, 0018, 0021, and 0022 contain inheritance-aware upgrade logic for databases that pass through those revisions; this is not a runtime schema fork.
- Migration dependency: `0017_investment_custom_provider_history` applies custom-provider latest/history columns to inheritance storage, conditionally patches legacy `investments` table only when relation kind is table/partition, creates `metals_investments` if missing, and refreshes the compatibility view/trigger for metals + new provider fields (`0017_investment_custom_provider_history`).
- Migration dependency: `0021_update_price_provider_enum` migrates the `price_provider` enum from `coingecko`/`kraken` to `binance` by altering `investments_base.price_provider`, dropping the column default before enum type conversion and restoring `DEFAULT 'manual'` after conversion. To prevent dependency failures in PostgreSQL, it dynamically backs up and drops all dependent `public` views referencing `investments_base` (including column-level dependencies such as `price_provider`), recreates those views from captured definitions after the enum swap, and recreates the `update_investments_view_instead` trigger on `investments` when `investments_view_update_instead()` exists (`0021_update_price_provider_enum`).
- Migration dependency: `0018_metals_transactions_inheritance_split` introduces dedicated `metals_transactions`, migrates existing metals transaction rows out of `stock_transactions`, and refreshes `portfolio_transactions` compatibility view joins (`0018_metals_transactions_inheritance_split`).

## Portfolio Transactions

### Transaction Types

| Type         | Description                                 |
| ------------ | ------------------------------------------- |
| buy          | Purchase of units                           |
| sell         | Sale of units                               |
| gift         | Gifted units (optionally with basis amount) |
| dividend     | Dividend payment                            |
| fee          | Transaction fees                            |
| tax          | Tax payments                                |
| interest     | Interest income                             |
| rent_income  | Rental income (real estate)                 |
| appreciation | Value appreciation                          |

### Recording Transactions

```javascript
POST /api/investments/:id/transactions
{
  "type": "buy",
  "date": "2026-01-15",
  "amount": 1855.00,
  "units": 10,
  "price_per_unit": 185.50,
  "fees": 5.00,
  "currency": "USD",
  "fx_rate_to_eur": 0.9200000000
}
```

- `fx_rate_to_eur` is optional and persisted per transaction to preserve the effective FX used at booking time.
- **Auto-resolve (2026-06-11, ADR-074):** On `POST /api/investments/:id/transactions` and `PATCH /api/investments/transactions/:txnId`, when `currency ≠ EUR` and `fx_rate_to_eur` is not supplied, the backend resolves the on-or-before stored rate from `exchange_rates` (≤7-day lookback, DB-only — no outbound HTTP). On PATCH, a date or currency change also recomputes `fx_rate_to_eur` unless the field is explicitly provided in the request. In the Swift app, a move to a day with no stored rate in that window clears the old rate, and the edit form drops the loaded rate when the date changes; a rate the user typed is kept ([[apps/native/Sources/VisionNativeCore/Screens/Portfolio/PortfolioEditingDraft.swift]]).
- Add/Edit portfolio transaction dialogs now expose an optional `fx_rate_to_eur` input so users can lock a manual booking FX per transaction.
- Backend create path reuses preloaded investment metadata by passing `preloaded_asset_class` from the investment controller into `portfolioTransactionService.create(...)`, removing a duplicate asset-class lookup query while preserving validation and response behavior.
- Investment live price refresh now applies bounded write concurrency (batched updates) instead of an unbounded all-at-once write fan-out, reducing pool contention risk while preserving refresh result payload semantics.
- Investment list (`GET /api/investments`) and per-investment transaction list (`GET /api/investments/:id/transactions`) now use repository one-query pagination (`getAllWithCount`) instead of separate list/count round-trips, preserving filters, ordering, and response payloads while reducing DB calls ([[apps/node-backend/src/routes/investments.ts]], [[apps/node-backend/src/repositories/investmentRepository.ts]], [[apps/node-backend/src/repositories/portfolioTransactionRepository.ts]]).
- Portfolio transaction update now reuses `existing.asset_class` from the already-loaded transaction and falls back to a repository lookup only when missing, reducing redundant lookups while preserving validation and write behavior ([[apps/node-backend/src/services/portfolio/portfolioTransactionService.ts]]).

### Editing Portfolio Transactions

Portfolio transaction edits are supported via a dedicated edit modal. In an investment's
transaction history, edit and delete controls identify the transaction type and date and show
that context in keyboard-focus tooltips.

Rules:

- `type` is immutable (cannot be changed after creation).
- An imported split has no amount: the edit form shows the units after the split instead.
- All other transaction fields are editable, including date, amount/unit/price inputs, fees/taxes, note, and recurring settings.
- `fx_rate_to_eur` is editable as an optional field in the transaction dialogs.
- Unit-based buy/sell edit math keeps the same 2-of-3 pricing normalization rules as create.
- Real-estate and savings/bond buy/sell forms use the amount directly. They do not require hidden unit or price inputs or display the unit-based 2-of-3 guidance.
- Appreciation uses **Increase in value**, with help explaining that the amount is the change since the last recorded value. It is added to the existing property value, not treated as a replacement valuation; see [[docs/features/net-worth#Non-Unit Asset Valuation Formulas (2026-05-18, ADR-061)|Net Worth]].
- Unit-based `sell` validation enforces holdings sufficiency on both create and update (oversell transactions are rejected).
- `updated_at` captures edit timestamps.
- Migration compatibility: when `portfolio_transactions` is a compatibility view in inherited schemas, migration `0016_add_fx_rate_to_portfolio_transactions` guards `ALTER TABLE` by relation kind (`r`/`p` only), while preserving the view recreation path for `relkind='v'` (`0016_add_fx_rate_to_portfolio_transactions`, [[docs/guides/deployment|Deployment Guide]]).

When `fx_rate_to_eur` is left empty, portfolio FX conversion uses historical rates from `exchange_rates` by transaction date; missing historical rows are auto-backfilled from ECB historical data on startup, with nearest stored DB rate as fallback.

Startup stamps a dated rate only onto transactions without import provenance. An import batch,
source-record hash or duplicate fingerprint prevents canonical stamping. Source rows keep an absent
literal FX rate empty while conversion resolves dated cached rates. The update repeats those guards
after acquiring the row lock, so concurrent adoption cannot change an immutable receipt after-image.

Code links: [[apps/frontend/src/features/portfolio/AddPortfolioTxnDialog.tsx]], [[apps/frontend/src/features/portfolio/EditPortfolioTxnDialog.tsx]], [[apps/frontend/src/hooks/usePortfolio.ts]], [[apps/node-backend/src/services/portfolio/portfolioTransactionService.ts]], [[apps/node-backend/src/services/portfolio/portfolioTransactionRules.ts]], [[apps/node-backend/src/repositories/portfolioTransactionRepository.ts]], [[apps/node-backend/src/services/currency/currencyConversionService.ts]], [[apps/node-backend/src/main.ts]]

## Holdings Calculation

Portfolio calculates:

- **Total Units**: Net units across buy/gift/sell transactions
- **Average Cost**: Weighted average purchase price (displayed in investment native currency on Stocks/ETFs/Metals page)
- **Current Value**: Units × Current Price (displayed in investment native currency on Stocks/ETFs/Metals page)
- **Total Dividends**: Sum of ordinary dividend transactions (`standard` accounting role)
- **Total Fees**: Sum of all fees
- **Gains/Losses**: Realized/Unrealized P&L is FX-aware using transaction `fx_rate_to_eur` when present, otherwise falling back to exchange-rate map conversion

Unit-based gain/loss deducts fees and taxes on dividend, interest, rent, and other rows outside
buy/gift/sell cost basis. A gross dividend of 100 with withholding tax 30 contributes 70 to
gain/loss. Gross dividend/income labels and expense totals remain separate. Acquisition and
disposal expenses are counted once through cost basis/net proceeds. Converted expenses use
their transaction-date FX rate, preserving asset/FX gain attribution.

Property, bonds and savings have no units. A sale takes the invested money first; what it brings above
that is the realized gain (see [[docs/features/net-worth#Non-Unit Asset Valuation Formulas (2026-05-18, ADR-061)|Net Worth]]
for the rule and its limits).

A return of capital lowers the cost of the held units. What it brings above that cost is a realized
gain (Swift app, December 2026; before, that part was in no figure).

Oversell safety behavior:

- Backend now blocks oversell create/update operations for unit-based assets (`stock`, `etf`, `crypto`, `metals`) by validating `sell` units against net holdings on the transaction date.
- Frontend calculation paths clamp sell processing to available pooled units so legacy invalid datasets do not produce exaggerated realized gains/losses.
- Investment detail modal can display both base portfolio metrics and FX-aware realized/unrealized values when provided by stocks/ETF listing flows.
- Metals listing explicitly uses base (non-FX-aware) realized/unrealized calculations.

Code links: [[apps/frontend/src/pages/portfolio/StocksPage.tsx]], [[apps/frontend/src/types/api.ts]], [[apps/node-backend/src/routes/investments.ts]], `0016_add_fx_rate_to_portfolio_transactions`

### Portfolio Unit Math — Shared Frontend Library (June 2026)

`apps/frontend/src/lib/portfolioUnitMath.ts` is a new shared module consumed by both the **Add** and **Edit** portfolio transaction dialogs:

```typescript
// Named precision constants (4 DP for units, 8 DP for price, 6 DP for FX)
export const UNIT_PRECISION = 4;
export const PRICE_PRECISION = 8;
export const FX_PRECISION = 6;
export const TOLERANCE = 0.0001;

// Derive the third field when two of amount/units/price are filled
export function deriveUnitMath(
  amount: number | null,
  units: number | null,
  price: number | null,
): { amount: number; units: number; price: number } | null;
```

`deriveUnitMath` fills the missing field (whichever of amount/units/price is null) using the other two and rounds to the appropriate precision. It returns `null` when fewer than two inputs are non-null (nothing can be derived).

This eliminates the prior copy-paste inconsistency where Add and Edit dialogs used different rounding constants and tolerance checks.

### snapshotBuilder Improvements (June 2026)

`apps/node-backend/src/services/portfolio/snapshotBuilder.ts` received three correctness fixes that make the historical Net Worth chart consistent with the live portfolio summary:

**1. Timezone-correct day-walk boundary**

The end-of-day boundary for the forward-simulation loop is now derived via `toAppDateString(new Date(), APP_TIMEZONE)` rather than UTC date. Portfolios with transactions close to midnight (in the user's timezone) were previously misattributed to the wrong day.

**2. `split` event type handling**

The day-loop now processes `split` transaction types. A stock split resets the per-investment unit count to the post-split total (rather than adding units as if it were a buy). This mirrors the live `calculateCostBasis` function and fixes Net Worth chart values for portfolios with historic splits.

**3. `return_of_capital` event type handling**

`return_of_capital` transactions now reduce the `runningInvested` cost basis by the returned amount, matching accounting convention and the live summary calculation.

**4. Buy/sell unit math uses Decimal**

`services/portfolio/portfolioTransactionRules.ts` buy/sell/gift calculations use Decimal `roundMoney()`, `multiply()`, and `divide()` instead of native float arithmetic. This keeps portfolio transaction policy above the repository layer and avoids floating-point drift.

Code links: [[apps/node-backend/src/services/portfolio/snapshotBuilder.ts]], [[apps/node-backend/src/services/portfolio/portfolioTransactionRules.ts]], [[apps/frontend/src/lib/portfolioUnitMath.ts]]

### Custody and adjustment snapshots (October 2026)

[[apps/node-backend/src/services/portfolio/snapshotBuilder.ts]] keeps replayed amounts, units,
asset-fee units, and account unit balances in Decimal. Fractional transfers, splits, and sales do
not lose residual units through binary floating-point arithmetic. Investments with custody or
adjustments replay by calendar date and the shared trade/event ID within each date. A same-day
sale therefore precedes a later-ID transfer even if the input rows arrive in another order.
Histories without these events retain the legacy acquisitions-before-sales day ordering.

Before the day walk, the shared weighted-average custody replay resolves adjustment legs and their
consumed original lots. A zero-yield reversal removes only eligible proven zero-basis gifted units.
An asset fee removes held units and their original purchase principal/FX from the FX-neutral
weights. Canonical lot basis includes purchase fees and taxes; snapshot FX weights use its
principal share. The event creates no artificial capital contribution, withdrawal, or sale, so
snapshot invested cash flow remains unchanged by the adjustment.

Custody history must be fully assigned and valid. Missing yield proof, invalid basis policy,
insufficient dated source holdings, or an unavailable adjustment allocation rejects computation.
`computeAndStoreSnapshots` completes that replay before deleting or inserting performance
snapshots. Invalid history therefore leaves the existing stored series intact; a valid rebuild
still replaces the series atomically. Regression cases are in
[[apps/node-backend/tests/portfolioPerformanceSnapshotService.test.ts]].

### Portfolio history in the Swift app (December 2026)

The Swift app owns the daily snapshots since ADR-272
([[apps/native/Sources/VisionBackend/Portfolio/SnapshotHistory.swift]]). Its rules where they differ
from the text above:

- **Active holdings only.** An archived holding counts neither in the value nor in the invested
  amount, and its transfers are not replayed. Restoring it brings its history back.
- **No holdings, no history.** When the last holding is deleted or archived, the next run clears the
  stored snapshots.
- **Foreign savings, bonds and property** are valued at the exchange rate of each day, like the unit
  holdings and the live totals. `value_fx_neutral` keeps their cost-weighted purchase-date rate. This
  lifts the limitation that [[docs/adr/074-fx-attribution-historical-rates|ADR-074]] had accepted.
- **Splits, first weekend and closed bonds.** A split without a newer quote keeps the position's
  value. A first trade on a day without a rate, such as a Saturday, converts at the last rate before it.
  A bond, property or savings account that was bought or sold never falls back to its stored
  `current_price` (nor does a gifted bond or savings account), and a return of capital lowers a bond
  that also carries units.
- **Reporting currency.** The history is kept in EUR and in the reporting currency of the settings.
  Saving another reporting currency computes its history before the save returns.
- **When it runs.** At start, after the daily gap-fill, and about five seconds after the last of a burst
  of portfolio writes, imports or import rollbacks. A price refresh alone does not start it.
- **Performance by broker.** Each run also replaces today's rows of `portfolio_broker_snapshots`
  ([[docs/adr/143-forward-only-broker-performance-history|ADR-143]]). Between the retirement of the
  Electron backend and 2026-12-23 no run wrote them, and those days cannot be rebuilt.

### Portfolio Decimal Precision (May 2026 Audit)

All portfolio aggregation now uses Decimal.js to eliminate IEEE 754 floating-point drift:

**Monetary calculation paths:**

- `portfolioSummaryService.ts`: Per-investment accumulators, FX multiplier aggregation, `aggregateTotals()` all use `multiply()` and Decimal accumulation
- `portfolio/snapshotBuilder.ts`: `cumulativeInvested`, per-class totals, `totalValue`, `cumulativeInflation` computed via Decimal; `convertAmount()` returns Decimal for safe FX composition
- Frontend hooks: `usePortfolioSummaries.ts`, `usePortfolioCalculations.ts` (fixed gross/net bug: `totalSellProceeds` now scales by `sellRatio` via Decimal division)
- `portfolioMath.ts`: `calculateAccruedInterest()`, `computeMetrics()` use `calendarDaysBetween` helper for precise day counts (not floating-point averages)

**Benefits:**

- No phantom balances from FX-aware composition (e.g., 3 FX rates × 20 stocks = exact sum, not ±0.01 rounding)
- Snapshot consistency: cost basis matches database NUMERIC precision
- Oversell prevention: unit holdings validated against precise cost basis, not approximated floats

## Belgian Tax Features

### Real Estate Fields

- `municipality`: Belgian municipality name
- `cadastral_income`: Kadastraal inkomen
- `municipality_tax_rate`: Municipal tax rate

These support Belgian tax reporting requirements.

## Watchlist

Track investments without owning them:

```javascript
POST /api/watchlist
{
  "name": "Tesla Inc.",
  "symbol": "TSLA",
  "asset_class": "stock",
  "target_price": 250.00,
  "currency": "USD"
}
```

Watchlist asset-class selection includes metals.

## Portfolio Routing and Reuse

### Metals Page DRY Refactor (Phase 3.5)

- Added a dedicated Metals page at `/portfolio/metals`.
- Sidebar navigation includes a Metals entry.
- Stocks listing page was refactored to accept configurable asset classes/title/empty state so Metals can reuse the same listing UX with metals-only filters.
- Default Stocks & ETFs page scope is now strictly `stock` + `etf` (metals excluded), while the Metals page remains metals-only via explicit props.
- Add Investment actions are context-restricted: Stocks & ETFs page allows only stock/etf classes, and Crypto page allows only crypto class.
- **Phase 3.5 Enhancement**: `MetalsPage.tsx` is now a thin DRY wrapper that passes configurable props to `StocksPage`: `assetClasses={["metals"]}`, `titleKey="metals.title"`, `emptyTitleKey="metals.noMetals"`, `emptyDescriptionKey="metals.noMetalsDesc"`, `allowedAddAssetClasses={["metals"]}`. FX-aware P&L is enabled by default. StocksPage handles all asset-class logic without code duplication.

Code links: [[apps/frontend/src/pages/portfolio/MetalsPage.tsx]], [[apps/frontend/src/App.tsx]], [[apps/frontend/src/components/layout/AppSidebar.tsx]], [[apps/frontend/src/pages/portfolio/StocksPage.tsx]], [[apps/frontend/src/pages/portfolio/PortfolioPage.tsx]]

## Backend Enablement (Metals)

- `asset_class` enum now includes `metals` with an idempotent `ALTER TYPE ... ADD VALUE` guard for existing databases.
- Schema version was bumped to `20260324_1`.
- Investment repository adds metals child-table mapping, validation, and allowed-field handling.
- Portfolio value computation includes metals in market-priced classes.
- Yahoo provider docs/description explicitly include metals tickers such as `GC=F`.
- Historical migration `0017_investment_custom_provider_history` added metals to the retired
  inheritance compatibility view. Migration 0087 later converted that shape to the canonical flat
  table used by current repositories.

Code links: [[apps/node-backend/src/repositories/investmentRepository.ts]], [[apps/node-backend/src/repositories/infoRepository.ts]], [[apps/node-backend/src/services/priceProviderService.ts]]

## Net Worth Tracking

Portfolio automatically contributes to net worth calculations.

Current behavior:

- Net Worth chart uses **daily snapshots** instead of monthly snapshots.
- Net Worth chart header now includes a series toggle (**Total / Investments / Liquid**) so users can inspect one component at a time instead of always overlaying all three lines.
- Zoom interactions now guard against empty/invalid visible-domain slices and fall back to full displayed data domain to avoid blank chart rendering when zooming out aggressively.
- Net Worth x-axis month labels now follow the app language locale (EN/NL) rather than numeric formatting locale, preventing unexpected German month names when number format is set to EU-style separators.
- Net Worth chart supports horizontal scrolling across multi-year ranges while keeping month-based x-axis labels, and opens focused on the latest period.
- When scrolled away from the right edge, a subtle **Latest** action appears in the chart header to jump back to the newest period.
- Net Worth chart includes lightweight x-axis zoom controls so users can zoom out and fit more daily history into a single viewport.
- Net Worth zoom-out levels now include ultra-wide densities (down to quarter-day width equivalents), so full history can be viewed in one screen when desired.
- Net Worth zooming now preserves the user’s viewport anchor ratio, preventing sudden loss of visible context after zoom in/out actions.
- Net Worth chart now runs in **daily mode only** (Daily/Weekly toggle removed), with per-day hover tooltips for exact portfolio values by date.
- Net Worth chart y-axis uses a selected-series, visible-window domain with explicit fallback domain handling; this avoids broad `0..max` autoscale ranges when data remains tightly clustered.
- Net Worth summary cards use localized `% of net worth` text without duplicating the `%` symbol.
- Chart now renders a horizontal reference guide at the current value of the selected series (Total/Investments/Liquid) and denser Y-axis ticks to improve value readability.
- The Y-axis visible-domain calculation and reference guide now follow the selected series (total/investments/liquid), improving fluctuation readability when one component dominates absolute portfolio size.
- Y-axis quantity labels are rendered on the right side of the graph for direct value reading without a separate legend panel.
- Y-axis domain snaps to “nice” rounded steps (1/2/5 × 10^n), producing human-friendly tick values (e.g. 100, 500, 1,000, 5,000) instead of arbitrary decimal breakpoints.
- Daily breakdown now uses the shared `VirtualDataTable` pattern (virtualized rows) so large histories don’t render all table rows at once.
- Y-axis domain adapts to the currently visible window so local movement remains readable even when global historical peaks exist.
- Net Worth requests and renders values in `appSettings.defaultCurrency` (via `GET /api/info/net-worth?currency=...`) and formats amounts with app locale + decimal settings.
- Snapshot range starts at the first available data date and runs through today.
- Net-worth route response is cached in-memory per target currency for 60 seconds with in-flight request deduplication to reduce repeated expensive recomputation.
- Seed date is the minimum of first portfolio transaction date, first active investment creation date, and first active transaction date.
- Portfolio cashflow contribution is computed from that seed date onward, removing prior-year hard-cutoff behavior.
- For unit-priced assets (stocks/ETFs/crypto/metals), daily net worth valuation now starts from each investment’s own first activity date and values days with provider historical close quotes first; when quote history is missing, it falls back to the latest known transaction unit price carry-forward (never mutable `current_price` for past days).
- Liquid side now falls back to cumulative transaction flow when account balance snapshots are unavailable.
- If seed date discovery via active-only rows returns empty, net worth now retries with non-filtered seed discovery so legacy rows still produce non-zero snapshots.
- Latest-day investment snapshot is now reconciled against active holdings and `current_price`, so net worth no longer stays at zero when historical portfolio transaction aggregation is incomplete.
- Daily net worth snapshots sanitize isolated one-day investment needles (spike/trough reversal + local needle ratio check) by replacing only the outlier day with geometric interpolation between neighboring days; downstream monthly change/baseline values use the sanitized series.
- Net worth backend logs fallback paths and final computed summary metrics (currency, seed date, snapshot count, current totals) for easier debugging when users report zeroed dashboards.
- Regression tests cover transactions-only (no investments) workspaces to keep non-zero liquid/net worth responses correct.
- Regression tests cover isolated one-day unit investment spike sanitization in net worth snapshots ([[apps/node-backend/tests/infoRepository.test.ts]]).
- The newest Performance chart snapshot remains raw because spike detection requires points on
  both sides. The API marks it `is_provisional`, and the page labels that status until a later
  snapshot can confirm or reject an isolated spike
  ([[docs/adr/125-provisional-latest-portfolio-snapshot|ADR-125]]).
- Backend startup now triggers live price refresh after the API starts accepting requests, so startup remains non-blocking for users.
- For Kinesis investments that already have a persisted `current_price`, startup uses that stored value immediately and defers the external Kinesis refresh to a background task.
- If a Kinesis investment has no usable stored price, startup still includes it in the immediate refresh set to preserve first-load correctness.
- Portfolio hook transaction loading now uses a single bulk API call (`GET /api/investments/transactions`) with fallback to per-investment calls when bulk endpoint is unavailable.
- Portfolio summaries now pre-group transactions by `investment_id` before per-investment calculations, reducing repeated global scans during render/memo recompute.
- **Snapshot atomicity (2026-04-29)**: `computeAndStoreSnapshots()` now wraps DELETE + batched INSERTs in a single PostgreSQL transaction. This guarantees concurrent readers (e.g., `/api/info/net-worth` requests during startup warmup) see either fully-old or fully-new snapshots via MVCC, never a torn/partial table. Fixes a race condition where concurrent reads could trigger cache of zero portfolio value. See [[docs/adr/043-portfolio-snapshot-atomicity|ADR-043]].
- **Snapshot valuation parity (2026-05-18)**: `snapshotBuilder` non-unit asset formulas were rewritten to mirror `portfolioSummaryService` exactly, eliminating a 2,142.24 € divergence between Net Worth "Investments" and Portfolio Overview / Performance "Portfolio Value". Fixed-income (savings/bond): `value = runningInvested + accruedInterest` where accrual walks `interest`/`buy`/`gift`/`sell` transactions day-by-day. Real-estate: `value = runningInvested + cumulativeAppreciation` via explicit `appreciation` transactions. Unit-based assets: the latest-day snapshot uses `investments.current_price` directly, so Net Worth always reconciles with the live summary even after a price refresh. All three pages (Dashboard, Performance, Net Worth) now show the same value for the same day. Historical chart will redraw on next snapshot run as accrued interest and appreciation are applied retroactively. See [[docs/adr/061-snapshot-valuation-parity|ADR-061]].

- **Historical FX in snapshots (2026-05-29)**: `snapshotBuilder.ts` now loads a full historical `exchange_rates` index (per currency, sorted day arrays) alongside the existing `is_latest` rates. A binary-search `rateToEurOnOrBefore(currency, day)` lookup finds the most recent stored rate on or before each day. `convertAmount(amount, currency, fxRateToEur, asOfDay)` uses this to convert values at the rate that applied at the time:
  - **Market value** (unit-based assets): converted at the rate on the snapshot day, not today's.
  - **Invested capital** (transaction amounts): converted at the rate on the transaction date, or at the stored `fx_rate_to_eur` when present.
  - **Latest day**: always uses the `is_latest` rate so the headline snapshot value reconciles with `/portfolio-summary` (and the Net Worth "Investments" total remains consistent with Portfolio Overview).

  > [!info] Invested cost-basis — resolved by ADR-074 (2026-06-11)
  > The snapshot `invested` column uses transaction-date FX rates. As of ADR-074, the live Portfolio Summary endpoint also converts invested capital at transaction-date rates (no longer at today's rate). The Portfolio page's period chart and "Total invested" breakdown row now use the same semantics — the prior divergence is closed.

Code links: [[apps/node-backend/src/repositories/infoRepository.ts]], [[apps/node-backend/tests/infoRepository.test.ts]], [[apps/frontend/src/pages/portfolio/net-worth/NetWorthPage.tsx]], [[apps/frontend/src/lib/api.ts]], [[apps/node-backend/src/services/portfolio/snapshotBuilder.ts]], [[apps/node-backend/tests/portfolioPerformanceSnapshotService.test.ts]]

## Cross-Currency Display Normalization

- Portfolio Overview, Performance, Portfolio Tax, and asset listing pages now normalize displayed monetary amounts to `appSettings.defaultCurrency`.
- Conversion happens on the server at stored rates ([[docs/adr/216-server-owned-domain-calculations|ADR-216]]): pages pass the display currency (for example `usePerformanceQueries(currency, period)` in `apps/frontend/src/features/portfolio/usePortfolioQueries.ts`) and render the returned figures. The browser-side `useCurrencyConverter` remains only for previews of unsaved input such as the command palette's FX calculator.
- Percentage metrics remain unchanged (no currency conversion applied).
- Asset page scope includes Stocks, Crypto, Real Estate, and Savings; Metals inherits the same behavior by reusing Stocks page logic.
- Performance chart valuation now consumes custom-provider historical points (when configured) for unit-based investments; past points without historical quotes are skipped instead of falling back to mutable `current_price`.
- Performance historical series determinism: historical unit-priced valuation no longer depends on live `current_price`, preventing retroactive chart shifts after startup price refresh.
- Performance startup rendering now avoids blocking day-level graph computation on net-worth snapshot availability; the chart can render immediately from portfolio transactions + persisted price history and later reconciles with net-worth overlays when snapshot data arrives.
- Performance price-history requests are bounded to the portfolio transaction date range (`from_ms`/`to_ms`) to reduce startup payload size and history-query latency.
- Performance graph history requests use DB-only mode (`db_only=true`) so chart rendering is decoupled from live provider latency/timeouts (for example Kinesis network timeouts) and uses persisted `asset_price_history` immediately.
- Performance inflation requests now use DB-only mode (`/api/info/inflation-rates?db_only=true`) so inflation-adjusted series render from persisted DB rates immediately while external Statbel/Eurostat refresh runs in background.
- Performance absolute class series (Stocks & ETFs, Crypto, Metals) no longer apply proportional rescaling to match net-worth total overlays; class lines remain true class-native valuations to avoid visual distortion.
- Performance top summary cards are now pinned to **overall portfolio** metrics (independent of selected chart period), matching portfolio-level totals.
- Performance invested-capital summary now aligns with dashboard semantics by using total buy cost aggregation in target currency.
- Performance total return uses aggregated `totalGain` semantics, while annualized return is computed as CAGR from current value vs invested capital over tracked duration.
- In the Swift app the return per year is money-weighted, the monthly heatmap time-weighted, and the return after inflation counts every payment in today's money ([[docs/adr/300-returns-that-follow-the-money|ADR-300]]). The formulas below for these three describe the deprecated TypeScript backend.
- Performance value-over-time now uses day-level snapshot points (daily timeline) for absolute and relative charts, improving fluctuation fidelity versus month-only series.
- Performance value-over-time class series (stocks+ETFs/crypto/metals) now align to the same day-level timeline used by portfolio totals.
- Performance chart x-axis now keys by day (`YYYY-MM-DD`) internally and formats ticks as locale-aware month-year labels for readability.
- Relative performance now applies contribution adjustment using day-keyed net flows (`YYYY-MM-DD`) rather than month-bucket flow alignment for chart series.
- Performance flow/invested conversion now uses transaction `fx_rate_to_eur` when present, reducing historical drift from live FX-rate refreshes.
- Performance includes a relative-performance chart for entire portfolio, stocks+ETFs, crypto, and metals using contribution-adjusted return chaining (Modified Dietz-style cash-flow handling) to avoid inflated percentages when capital contributions are large.
- Relative chart scaling fix: chained performance index baseline is `1` (not `100`), and plotted percentage now uses `(index - 1) * 100`; this removes 10x/100x over-scaling (for example, `2000%` shown instead of `200%`).
- Performance absolute chart now explicitly plots class lines for stocks+ETFs, crypto, and metals; stocks+ETFs line uses a red stroke for faster visual separation from total portfolio.
- Relative performance chart keeps stocks+ETFs line in red to align class-color semantics between absolute and relative views.
- Performance Portfolio Value Over Time legend de-duplicates Area series so each label appears once (Stocks & ETFs, Crypto, Metals, Portfolio Value) with no visual regression in plotted data ([[apps/frontend/src/pages/portfolio/PortfolioPage.tsx]]).
- Monthly heatmap remains **month-based** and represents relative monthly investment returns (%) (investment performance only; no liquid-cash component).
- Monthly heatmap return formula: `monthlyReturn = (currValue - prevValue - netFlow) / denominator`, with `denominator = prevValue + netFlow / 2` and fallback `denominator = prevValue` when computed denominator `<= 0`.
- Heatmap first month is now `null` (no data) instead of forced `0.00%`, so the first displayed month does not imply a measured return without a prior month anchor; YTD is compounded from available non-null monthly returns.
- Performance month labels for charts and heatmap now always follow app language locale (`en-US`/`nl-NL`) rather than number-format locale, preventing German month names when number format is set to EU style.
- Performance inflation adjustment now uses Belgian monthly rates from backend (`/api/info/inflation-rates`) instead of hardcoded EU annual assumptions; real return and inflation-adjusted value are compounded month-by-month using backend month keys (`YYYY-MM`).

## Offline Resilience: Stale Price Indicators & Empty States

When internet is unavailable and the backend cannot reach live price providers, the portfolio UI degrades gracefully:

### Online Status Detection & React Query Integration

- New hook `useOnlineStatus()` ([[apps/frontend/src/hooks/useOnlineStatus.ts]]) exposes browser online state via `navigator.onLine` and listens to window `online`/`offline` events for real-time updates.
- Components using online status gate expensive queries and refetch intervals:
  - **PortfolioNewsFeed**: query enabled only when `isOnline`, refetchInterval conditional, `retry: 1` only online, `refetchOnWindowFocus: false`, shows `WifiOff` empty-state when offline.
  - **WatchlistPage**: quotes query enabled only when `isOnline`, conditional refetchInterval, `retry: 1` only when online.
  - **AddToWatchlistDialog, WatchlistChartDialog**: queryFns wrapped in try/catch, `retry: false`, `refetchOnWindowFocus: false` to prevent unhandled rejections / spinner storms when offline.

### Price Guard Rails (2026-04-28 Bug Fixes)

- **WatchlistChartDialog**: Validates `target_price` against `Number.isFinite() && > 0` before rendering chart domain; falls back to `[0, 1]` when no valid prices exist; removed unsafe `priceDiff!` assertions to prevent NaN chart rendering.
- **AddToWatchlistDialog**: Guards `quoteData.price` with `Number.isFinite() && > 0` before `.toFixed()` to prevent "undefined" string interpolation and divide-by-zero in percentage calculations.
- **PortfolioPage**: Pre-computes `totalAllocation` to avoid O(N²) reduce calls inside legend `.map()`, improving render performance on large portfolios.

### Stale Price Indicators

- Frontend utility `priceStaleness.ts` detects investments with `price_updated_at` older than 24 hours.
- Component `StalePriceIndicator.tsx` renders a small clock icon next to stale prices in holdings tables. Its shared disclosure shows the last-updated date by tap, click, or keyboard and expands the touch target for coarse pointers.
- Manual-provider investments are never marked stale; missing/un-parseable `price_updated_at` is treated as stale.

Holding names in Stocks, ETFs, Crypto, and Metals, watchlist names, and the Investment Detail title expose real Market Lookup links carrying both symbol and investment ID when available. These replace double-click-only navigation and preserve provider-specific price-history lookup.

### Stale Prices Banner

- Component `StalePricesBanner.tsx` appears above portfolio holdings tables (Stocks, ETFs, Metals, Crypto) when one or more holdings have stale prices.
- Banner shows count of stale holdings and includes a "Refresh Prices" button that triggers `usePortfolio().refreshPrices` for explicit retry.
- Wired in `StocksPage.tsx`, `MetalsPage.tsx` (via DRY props to `StocksPage`), `CryptoPage.tsx`, and `PortfolioPage.tsx`.

### News Feed Reconciliation (2026-04-28 Bug Fix)

- **PortfolioNewsFeed**: Replaced index-based React key with `article.link` (with `publishedAt+title` fallback) to prevent reconciliation issues on refetch reorder; ensures articles maintain correct component state across API refreshes.
- **PortfolioNewsFeed density**: requests and renders at most six current articles per placement, keeping the portfolio and research two-column rows balanced instead of letting a 25-item feed create several screens of empty space beside its peer card.

### Performance & Net Worth Empty States

- `PortfolioPage.tsx`: the hero chart slot shows "No performance history yet" + a "Refresh prices" CTA when snapshots are empty, triggering the initial snapshot backfill.
- `NetWorthPage.tsx`: added empty-state branch ("No net worth history yet" + refresh CTA) when snapshots are empty; wires `StalePricesBanner` above the chart.
- Both pages show these states only when no snapshots have been recorded yet, allowing graceful display instead of indefinite spinners.

### Offline Error Handling

- `useInvestments()` hook's `refreshPricesMutation.onError` now checks `navigator.onLine` and shows i18n key `portfolio.refreshPricesOffline` instead of raw error message when offline.
- This provides user-friendly context-aware error messaging during connectivity issues.

### Report Timestamp Metadata (Phase 8)

- PDF report cover page now includes a "Prices as of <date>" row showing `MAX(price_updated_at)` across active holdings.
- If prices are >1 day old, age in days appears next to the date (e.g., "Prices as of 2026-04-25 (2 days old)").
- If no live prices have ever been recorded, shows "No live prices recorded" to indicate data freshness uncertainty.

Code links: [[apps/frontend/src/hooks/useOnlineStatus.ts]], [[apps/frontend/src/utils/priceStaleness.ts]], [[apps/frontend/src/features/portfolio/StalePriceIndicator.tsx]], [[apps/frontend/src/features/portfolio/StalePricesBanner.tsx]], [[apps/frontend/src/features/portfolio/PortfolioNewsFeed.tsx]], [[apps/frontend/src/pages/portfolio/PortfolioPage.tsx]], [[apps/frontend/src/pages/portfolio/net-worth/NetWorthPage.tsx]], [[apps/frontend/src/hooks/portfolio/useInvestments.ts]], [[apps/node-backend/src/services/reports/index.ts]], [[apps/node-backend/src/repositories/investmentRepository.ts]]

## Performance Page Rewrite (Server-Computed Response)

### Forward-only broker history

Migration 0109 starts an empty `portfolio_broker_snapshots` history. Each snapshot run appends or
atomically replaces only the current application date from the canonical `byAccount` summary. The
writer keeps an explicit Unassigned partition and verifies the global value against the account
contributions before replacing rows. This check uses unrounded valuations, with the difference
rounded to six decimal places, so accumulated display rounding cannot reject a valid snapshot.
A real partition mismatch still aborts the write. Public totals sum individually rounded
investments while account values round their aggregated contributions; displayed sums can therefore
differ by a few cents without a valuation mismatch. The stored broker values retain their existing
rounding. The writer copies account identity into the row so later retagging or renaming does not
rewrite recorded history. It never backfills earlier dates and does not expose the dormant replay-based
`portfolio_snapshot_accounts` table.

`GET /api/info/portfolio-performance/by-broker` supplies the Portfolio page's per-broker area
chart (widget `brokerChart`, filtered client-side to the hero period). A new install or upgraded database therefore shows the chart only from its first post-upgrade
snapshot day. The table is included in normal database backups. See
[[docs/adr/143-forward-only-broker-performance-history|ADR-143]].

The performance architecture was significantly refactored to move heavy computations from the client to the server:

**Backend enhancements (`/api/info/portfolio-performance`):**

- New `period` query parameter: `5d|1m|3m|6m|1y|3y|all` (default `all`) for period-filtered chart data
- Response now includes **pre-computed metrics, heatmap, and per-investment breakdown** — not just snapshots
- `metrics` object: `currentValue`, `totalInvested`, `totalGainLoss`, `totalReturnPct`, `annualizedReturn`, `realReturnPct`, `cumulativeInflation`
- `heatmap` object: contribution-adjusted monthly returns per year-month (fixed formula: `((curr.value / curr.invested) / (prev.value / prev.invested) - 1) * 100`)
- `breakdownSummary` array: per-investment values all pre-converted to target currency server-side
- **Period-filtered snapshots** retain full daily resolution. Metrics and heatmap also use full historical data; removing LTTB avoids preferentially retaining isolated price needles.
- Persisted snapshots remain the single source of truth during response shaping:
  the backend no longer applies a second total-only spike smoother that could
  erase a genuine one-day cash movement. It derives `gain_loss` and
  `return_pct` from the value it serves, preserving snapshot decomposition and
  FX-neutral parity ([[docs/reference/algorithms#spike-sanitization|Spike Sanitization]]).
- Cache key includes period: `${currency}:${period}` for independent caching per period
- New service: [[apps/node-backend/src/services/portfolioPerformanceSnapshotService.ts]] with functions: `computeMetrics(snapshots)`, `computeHeatmap(snapshots)`, `getBreakdownSummary(currency)`
- Payload shaping: [[apps/node-backend/src/services/info/performanceHelpers.ts]] filters the requested period and returns daily snapshots without downsampling

**Frontend simplification (now `PortfolioPage.tsx`, `PerformanceBreakdown.tsx`):**

- Removed 4 heavy useMemo blocks: `filteredSnapshots`, `downsampledSnapshots`, `overallMetrics`, `heatmapData`
- Kept only 2 lightweight mapping transforms: `chartData`, `relativePerformanceData`
- `selectedPeriod` now in query key and API call parameter
- `PerformanceBreakdown.tsx` now accepts pre-computed `breakdownSummary` and `heatmapData` as props (values already converted by server)
- Removed `usePortfolio()` hook (eliminated request waterfall)
- Removed `useQuery` for exchange rates in breakdown component
- Removed `convertToTarget` helper (server now does all conversions)

### Canonical portfolio-value hero

Since the 2026-10-06 merge the single Portfolio page owns the value hero (see
"Merged Portfolio page" above). The unused `features/portfolio/TotalValueCard.tsx`
and `netContributionSparkline.ts`, with their tests, were removed by
[[docs/adr/187-completeness-sweep|ADR-187]].

**Performance impact:**

- Page load requests: 4 sequential API calls → 1 single request
- Payload for 1-month view: ~1000 snapshot rows → ~30 rows + metrics + heatmap + breakdown
- Client-side memo chains: 6 heavy → 2 lightweight
- **Heatmap accuracy fix**: Contribution-adjusted returns now correctly account for cash flows; old formula conflated deposits/withdrawals with investment performance

**Short-period chart formatting:**

- **X-axis adaptive formatting**: For periods ≤ 6 months (5d, 1m, 3m, 6m), x-axis ticks use the shared `dayTick` role (day + month, e.g., "15 Jan"). Longer periods use `monthTick` (month + two-digit year, e.g., "Jan 26"). Detailed tooltips use `detail` (day + month + four-digit year). Locale-aware month names follow the app language.
- **Y-axis adaptive domain**: For short periods (5d, 1m, 3m), the Y-axis uses `auto/auto` domain to zoom into the data range and highlight price fluctuations. For longer periods (≥ 6m), Y-axis uses `0/auto` domain to anchor at zero, showing full historical context.

Code links: [[apps/frontend/src/pages/portfolio/PortfolioPage.tsx]], [[apps/frontend/src/features/portfolio/PerformanceBreakdown.tsx]], [[apps/node-backend/src/routes/info.ts]], [[apps/node-backend/src/services/portfolioPerformanceSnapshotService.ts]]

Code links: [[apps/frontend/src/pages/portfolio/PortfolioPage.tsx]], [[apps/frontend/src/pages/portfolio/tax/PortfolioTaxPage.tsx]], [[apps/frontend/src/pages/portfolio/StocksPage.tsx]], [[apps/frontend/src/pages/portfolio/CryptoPage.tsx]], [[apps/frontend/src/pages/portfolio/RealEstatePage.tsx]], [[apps/frontend/src/pages/portfolio/SavingsPage.tsx]], [[apps/frontend/src/pages/portfolio/MetalsPage.tsx]], [[apps/frontend/src/lib/api.ts]]

## Portfolio Summary: Single Source of Truth (Phase 14)

### Problem Solved

Prior to Phase 14 (2026-04-29), dashboard and performance page displayed portfolio totals via two separate computation paths with different FX timing, causing visible divergence:

- **Dashboard**: Client-side computation via loop over per-investment summaries; FX conversion applied at request time
- **Period chart and figures**: Server-side computation from pre-computed daily snapshots; FX rates embedded from snapshot creation time (potentially stale by days)

Result: Same portfolio, same moment, different total values shown on two pages (e.g., EUR 100,000 vs EUR 99,999.50).

### Solution: `/api/info/portfolio-summary`

New realtime endpoint serves portfolio totals (currentValue, totalInvested, totalGainLoss, realized, unrealized, fees, taxes, income, totalReturnPct) as single source of truth:

**Backend:**

- New service `portfolioSummaryService.ts` with `getPortfolioSummary(targetCurrency)` function
- Computes totals server-side with FX conversion applied pre-serialization
- Returns both aggregate `totals` object and per-asset-class `summaries` array
- 60-second in-memory cache with invalidation on any investment/transaction write
- Inflight request deduplication prevents cache stampede on cold start

**Frontend:**

- Dashboard headline cards now source from `usePortfolioSummaryQuery(displayCurrency)` instead of client-side FX loop
- Portfolio page headline metrics overridden with realtime values from portfolio-summary endpoint
- Snapshot timeseries (value-over-time chart) still uses historical performance snapshots; only headline totals come from realtime summary

**Reconciliation invariant** (verified by test):

```
sum(summaries[].currentValue) === totals.currentValue
sum(summaries[].invested) === totals.invested
(totalGainLoss / totalInvested) × 100 = totalReturnPct
```

### Cache Invalidation Strategy

Cache cleared atomically on any investment or transaction write:

- Investment creates, updates, deletes
- Portfolio transaction creates, updates, deletes
- Transaction creates, updates, deletes (affecting portfolio cash flows)

All invalidations cascade through `clearInvestmentsCaches()` → `invalidatePortfolioCaches()` for consistent state.

### Rate Limit & Performance

- **Rate limit**: 60 req/min (higher than portfolio-performance at 30 req/min due to frequent dashboard renders)
- **Cache TTL**: 60 seconds (balances freshness with latency; price refreshes happen on 5+ min intervals)
- **Latency**: ~200-400ms on cache miss (concurrent FX conversion + asset aggregation); instant on cache hit

### Reference

- **API doc**: [[docs/api/portfolio-summary|Portfolio Summary API]]
- **ADR**: [[docs/adr/044-portfolio-summary-single-source-of-truth|ADR-044]]
- **Code**: [[apps/node-backend/src/services/portfolio/portfolioSummaryService.ts]], [[apps/node-backend/src/routes/info/portfolioSummary.ts]], [[apps/frontend/src/hooks/portfolio/usePortfolioSummary.ts]]

## Belgian Inflation Data Flow

- Backend now owns Belgian inflation sourcing and caching via Statbel-backed service with Eurostat fallback; frontend consumes monthly rates through the info API.
- Data path and fallback order: in-memory cache (24h) -> persisted database rows -> remote Statbel fetch -> remote Eurostat HICP index fallback; if both remote sources fail, service falls back to persisted DB data.
- Startup/scheduled behavior: backend warms inflation cache at startup and refreshes together with exchange-rate refresh cadence.
- New persistence table `belgian_inflation_rates` stores monthly values (`month_date`, `monthly_rate`, `source`, `fetched_at`, `updated_at`) for deterministic portfolio calculations and offline resilience.

Code links: [[apps/node-backend/src/services/belgianInflationService.ts]], [[apps/node-backend/src/routes/info.ts]], [[apps/node-backend/src/main.ts]], [[apps/frontend/src/lib/api.ts]], [[apps/frontend/src/pages/portfolio/PortfolioPage.tsx]]

### Performance Improvements (2026-05-08 Bug Hunt)

**Batch INSERT for Inflation Data:** `belgianInflationService.ts` now chunks inflation rate inserts into 1000-row batches using multi-row `INSERT ... VALUES` instead of per-row INSERTs, eliminating N+1 round-trips and reducing import time by ~10x for full Statbel refreshes (400+ rates).

**UTC Date Handling in Quote Backfill:** `quoteBackfillService.ts` now uses `getDayKeyUtc()` helper instead of local-time `new Date().getFullYear/Month/Date()` to compute day keys, avoiding off-by-one errors near UTC midnight. Ensures consistent key format regardless of server timezone.

## Historical Asset Quote Persistence

- Historical provider prices are now persisted in `asset_price_history` and reused by portfolio valuation flows.
- Price history endpoint and portfolio calculations use read-through behavior: DB history first, provider fetch when needed, then DB upsert.
- Startup backfill populates historical quotes for currently held unit-based assets (`stock`, `etf`, `crypto`, `metals`) from first transaction date.

Code links: [[apps/node-backend/src/services/priceProviderService.ts]], [[apps/node-backend/src/main.ts]], `0019_asset_price_history_cache`, [[apps/frontend/src/pages/portfolio/PortfolioPage.tsx]]

## Cost Basis Methods (Phase 6)

Portfolio tax calculations support multiple cost basis accounting methods, configurable as a user preference in Settings.

> [!info] Wired end-to-end since 2026-06-11 (ADR-073)
> Until Audit Round 7 the setting was persisted but never read — both the backend summary
> service and the frontend hooks hard-called weighted average. The calculators now live in
> `@vision/shared-utils/portfolio` ([[docs/adr/073-shared-portfolio-math-package|ADR-073]]) and
> `portfolioSummaryService` / `usePortfolioSummaries` both dispatch on the stored
> `cost_basis_method` (invalid/missing values fall back to `weighted_avg`).
> Since 2026-10-19 only `portfolioSummaryService` applies it; `usePortfolioSummaries` reads the
> server summaries for active and archived holdings ([[docs/adr/216-server-owned-domain-calculations|ADR-216]]).
> The Swift backend read the setting wrongly and always used weighted average until 2026-12-24.

**Available methods:**

1. **Weighted Average** (default) — Moving average cost per unit; commonly used for tax simplicity
2. **FIFO** (First-In, First-Out) — Oldest lots sold first; often minimizes tax in rising markets
3. **LIFO** (Last-In, First-Out) — Newest lots sold first; often maximizes deductions in falling markets

**Selection:** User can set preferred cost basis method in Settings → General tab (`settings.general.costBasisMethod` in i18n).

**Implementation:**

- Shared calculation functions in `[[packages/shared-utils/src/portfolio.ts|@vision/shared-utils/portfolio]]` (used directly by backend portfolio services; the frontend wrapper `usePortfolioCalculations.ts` was deleted on 2026-10-19):
  - `calculateCostBasis()` — Weighted average method
  - `calculateCostBasisFIFO()` — FIFO method (immutable-safe: uses spread operations, returns immutable lot copies)
  - `calculateCostBasisLIFO()` — LIFO method (immutable-safe: uses spread operations, returns immutable lot copies)
  - All calculators accept optional `opts.fxMultiplier` (per-transaction FX multiplier array) and `opts.defaultFxMultiplier` (fallback when a transaction has no stamped rate); they return a parallel **converted track** (`totalCostConv`, `avgCostBasisConv`, `realizedGainConv`, `totalBuyCostConv`, `totalSellProceedsConv`) — added in ADR-074 so both sides compute lot-accurate converted realized gains
  - `buildInvestmentSummaryCore(inv, txns, opts)` accepts `opts.fxMultiplierNow` (today's rate for current-value conversion) and returns a `converted` block alongside the native block; with no FX inputs it degrades to native numbers (previous behaviour)
  - All support `buy`, `sell`, `gift`, `split`, `return_of_capital`, `merger`, `spinoff` transaction types
  - `applyEventToLots()` helper handles corporate actions (splits, return_of_capital) with immutable lot transformations
- Frontend types in `[[apps/frontend/src/stores/settingsStore.ts]]`: `type CostBasisMethod = 'weighted_avg' | 'fifo' | 'lifo'`
- Settings storage: persisted in user `AppSettings` via Zustand + backend sync
- Tax page displays gains/losses using the selected method for accurate year-end reporting

**Corporate Action Support:**

All cost basis methods handle:

- **Stock splits** — Unit count adjusts; cost basis per lot unchanged
- **Spinoffs** — New units tracked separately
- **Mergers** — Cost-basis-neutral treatment
- **Return of Capital** — Reduces cost basis per unit across all lots

Code links: [[packages/shared-utils/src/portfolio.ts]], [[apps/frontend/src/stores/settingsStore.ts]], [[apps/frontend/src/features/settings/DashboardSettingsDialog.tsx]]

## Info Card Security Hardening (Phase 9)

Portfolio info cards (Crypto, Savings, Real Estate, Stocks) previously rendered translations via `dangerouslySetInnerHTML`. This pattern was unnecessarily risky. Since translation strings are plain text with no embedded HTML, all info cards now render translations as plain text: `{t(...)}` instead of `dangerouslySetInnerHTML={{ __html: t(...) }}`. This eliminates the XSS surface while maintaining identical output.

Code links: [[apps/frontend/src/pages/portfolio/CryptoPage.tsx]], [[apps/frontend/src/pages/portfolio/SavingsPage.tsx]], [[apps/frontend/src/pages/portfolio/RealEstatePage.tsx]], [[apps/frontend/src/pages/portfolio/StocksPage.tsx]], [[docs/security/data-protection#xss-prevention]]

## Portfolio Asset Page Loading and Error States (2026-05-29)

The four portfolio asset pages — Stocks & ETFs, Crypto, Savings, and Real Estate (Metals renders via `StocksPage` with `assetClasses={["metals"]}`) — now handle loading and error conditions explicitly rather than falling through to the empty state.

### `usePortfolio` hook surface

`usePortfolio()` now surfaces the underlying React Query state from `useInvestmentsQuery`:

```typescript
const {
  isLoading,   // true while the initial investments fetch is in flight
  isError,     // true when the fetch has failed
  error,       // Error object (or null)
  refetch,     // () => void — re-trigger the failed query
  ...
} = usePortfolio();
```

Previously a failed fetch would resolve to an empty `investments` array, silently rendering the "no holdings yet" empty state and masking the error from the user.

### Page-level states

Each asset page checks these values before rendering the holdings list:

| State     | Rendered                                  | Trigger                           |
| --------- | ----------------------------------------- | --------------------------------- |
| Loading   | Skeleton placeholder                      | `isLoading === true`              |
| Error     | `PageError` component with "Retry" button | `isError === true`                |
| Empty     | Asset-class-specific empty state          | Fetch succeeded; zero holdings    |
| Populated | Holdings table / cards                    | Fetch succeeded; holdings present |

The "Retry" button on the error state calls `refetch()` so users can recover from transient network failures without a full page reload.

> [!tip]
> The `PageError` component is shared across portfolio pages. It accepts an `onRetry` callback prop and renders a localized error message with the underlying error detail.

Code links: [[apps/frontend/src/hooks/usePortfolio.ts]], [[apps/frontend/src/pages/portfolio/StocksPage.tsx]], [[apps/frontend/src/pages/portfolio/CryptoPage.tsx]], [[apps/frontend/src/pages/portfolio/SavingsPage.tsx]], [[apps/frontend/src/pages/portfolio/RealEstatePage.tsx]], [[apps/frontend/src/pages/portfolio/MetalsPage.tsx]]

## PDF Report Export (Phase 8)

Portfolio data can be exported as a comprehensive PDF report via the [[docs/features/pdf-report-export|PDF Report Export]] feature. The portfolio report includes:

- **Portfolio Executive Summary** — KPI grid with total value, invested, unrealised P/L, realised P/L, dividends YTD, and return %
- **Portfolio Allocation** — Asset-class breakdown (stocks/ETFs, crypto, metals, cash) with horizontal bars and table
- **Top Holdings** — Top 10 holdings by current value
- **Performance Trend** — Line chart overlaying portfolio value vs invested + inflation-adjusted; per-month table
- **Asset Class Detail** — Grouped bar chart (invested vs value) per asset class with P/L summary
- **Dividend Income** — Monthly dividend bar chart + top dividend-paying investments

Portfolio report is available from the Portfolio Overview page (`/portfolio`) and Stocks page (`/portfolio/stocks`).

See [[docs/api/reports#post-apireportsportfolio|Reports API: Portfolio Endpoint]] for request/response details.

## Portfolio Overview Ticker Widget (2026-06-24)

A Wall-Street-style horizontally scrolling ticker tape was added to the Portfolio Overview page (`/portfolio`). It displays each owned stock's live day-change data — symbol, current price, and today's % change — in a continuous marquee.

### Behaviour

- **Source**: The _manageable universe_ contains holdings configured with `price_provider: yahoo` and a nonempty provider identifier (or symbol when that Yahoo identifier is absent). Of these, only holdings where `show_in_ticker !== false` are actually quoted and displayed (the _included_ set). Manual and other-provider holdings are excluded even when they have a bare symbol. Non-symbol holdings such as real estate and savings are also excluded. Returned quotes must match the configured Yahoo identifier exactly; crypto pairs never fall back to the bare base symbol.
- **Excluded holdings make no network requests**: symbols filtered out by `show_in_ticker === false` are not passed to the Yahoo batch quote call — a deliberate network saving.
- **Symbol resolution**: Prefers `price_provider_id` when `price_provider === 'yahoo'`; falls back to the bare `symbol`. This mirrors how the rest of the codebase requests Yahoo quotes (e.g. a holding named "Apple" priced via provider id `AAPL` quotes as `AAPL`).
- **Live data**: Fetches batch day-change quotes from `GET /api/market/quote` with `detail=basic` (same endpoint as the Market Overview research page and the command palette ticker lookup). Returns `price`, `change`, `changePercent`, `currency` per symbol.
- **React Query cadence**: `staleTime` 60 s, `refetchInterval` 60 s, `retry: 1`, query key `["portfolio-ticker", symbols]`. The query is disabled when offline (`useOnlineStatus`). Polling is gated on visibility — `refetchInterval` is `false` whenever the tape is off-screen or the tab is hidden, so a backgrounded Portfolio page makes no quote requests; a stale tape refreshes the moment it reappears.
- **Rendering**: Content is duplicated twice inside `.ticker-track` for a seamless CSS loop (`@keyframes ticker-scroll`: `translateX(0) → translateX(-50%)`). Animation speed scales linearly with item count (`4.5 s / item`, minimum 24 s total).
- **Visibility pause (perf)**: An `IntersectionObserver` (120 px root margin) plus the Page Visibility API drive a `data-active` attribute on `.ticker-mask`. When the tape scrolls off-screen or the tab is hidden, `.ticker-mask[data-active="false"] .ticker-track` sets `animation-play-state: paused`, so no compositor cycles are spent animating a tape nobody can see. It resumes seamlessly from the same offset on return.
- **Interactivity**: Marquee pauses on hover (`.ticker-mask:hover .ticker-track`). Respects `prefers-reduced-motion` — animation is disabled via the `animation: none` rule in `@layer utilities`.
- **Gain/loss colour**: Uses `text-gain` / `text-loss` tokens, which are the colorblind-aware gain/loss CSS variables (orange/blue by default, toggleable in Settings → Appearance → Accessibility).
- **Empty-tape persistence**: The bar renders even when the included set is empty (i.e. the user has hidden all holdings) — the tape shows a muted placeholder instead. `portfolio.ticker.allHidden` is shown when everything in the manageable universe is excluded; `portfolio.ticker.offline` is shown when offline with no cached quotes. The component returns `null` only when there are no quotable holdings at all (the manageable universe itself is empty).

### Per-Stock Ticker Toggle (2026-06-24, migration 0061)

Each investment can be individually included in or excluded from the ticker. The preference is persisted in a **side table** `investment_ticker_prefs` (not a column on `investments`) and managed from a `TickerManager` popover on the ticker bar itself.

**TickerManager popover**

- Opened via a sliders icon at the tape's right edge, outside the edge-fade mask.
- Lists every holding in the manageable universe (has a quotable ticker symbol) with a Radix `Switch` per row.
- Toggling a switch calls `apiClient.updateInvestment(id, { show_in_ticker })` (`PATCH /api/investments/:id`) with an **optimistic cache update** on `INVESTMENTS_QUERY_KEY`; the update rolls back on error and invalidates `investments` + `portfolio-summary` queries on settle.

**Side table** (`investment_ticker_prefs`):

- Schema: `investment_ticker_prefs(investment_id INTEGER PRIMARY KEY, show_in_ticker BOOLEAN NOT NULL DEFAULT true)`.
- Created by the historical Alembic migration `0061_investments_show_in_ticker` via `CREATE TABLE IF NOT EXISTS`; the table is now part of `db/migrations/0001_baseline.sql` ([[docs/adr/222-typescript-migrations-kysely-baseline|ADR-222]]).
- The original side table has no FK on `investment_id` for historical upgrade compatibility. At head, `investments` is always a flat table; an orphaned pref row remains harmless because it never joins. There is **no `investments.show_in_ticker` column**.
- An absent row means visible (`COALESCE(tp.show_in_ticker, true)`); only explicit opt-outs need storing — no backfill required for existing holdings.
- **Read path**: `investmentRepository` reads (`getById`, `getAll`, `getAllWithCount`) each `LEFT JOIN investment_ticker_prefs tp ON tp.investment_id = i.id` and select `COALESCE(tp.show_in_ticker, true) AS show_in_ticker`.
- **Write path**: `investmentRepository.update()` peels `show_in_ticker` out of the PATCH body — it is **not** in `allowed` / `BASE_ALLOWED_FIELDS` — and UPSERTs it via `INSERT ... ON CONFLICT (investment_id) DO UPDATE`, then returns the joined read.
- **Backup**: `investment_ticker_prefs` is included in the whole-database copy (`db.sqlite3`) and travels with `.visionbak` exports.
- The table is part of the `0001` migration baseline, so every install has it.

### i18n keys

### Placement in PortfolioPage

The ticker is the **first widget** in `getPortfolioWidgets()` (id `ticker`, `defaultVisible: true`). It renders between `<StalePricesBanner>` and the value hero — at the top of the page content area, below the page header.

Users can hide it from the widget visibility dialog (`portfolio.widget.ticker` i18n key).

### i18n keys

| Key                            | en                                    | nl                                   |
| ------------------------------ | ------------------------------------- | ------------------------------------ |
| `portfolio.widget.ticker`      | "Price Ticker"                        | "Koersticker"                        |
| `portfolio.ticker.aria`        | "Live price ticker for your holdings" | "Live koersticker van je posities"   |
| `portfolio.ticker.manage`      | "Manage Ticker"                       | "Ticker beheren"                     |
| `portfolio.ticker.manageTitle` | "Manage Price Ticker"                 | "Koersticker beheren"                |
| `portfolio.ticker.manageCount` | "{shown} of {total} shown"            | "{shown} van {total} zichtbaar"      |
| `portfolio.ticker.allHidden`   | "All holdings hidden from ticker"     | "Alle posities verborgen uit ticker" |
| `portfolio.ticker.offline`     | "Ticker offline"                      | "Ticker offline"                     |

### No new API endpoint

The ticker reuses the existing `/api/market/quote` batch endpoint and the existing `PATCH /api/investments/:id` endpoint (with the new `show_in_ticker` field). The `docs/reference/api-endpoint-matrix.md` count is unchanged.

Code links: [[apps/frontend/src/features/portfolio/PortfolioTicker.tsx]], [[apps/frontend/src/pages/portfolio/PortfolioPage.tsx]], [[apps/frontend/src/index.css]], [[apps/frontend/src/hooks/useOnlineStatus.ts]], [[apps/frontend/src/lib/api.ts]]

## Per-Account Holdings (2026-06-18, ADR-091 / ADR-100)

> [!info] ADR-103 flag retired by ADR-108 / WP-C1
> The `VITE_ENABLE_PER_ACCOUNT_HOLDINGS` build flag and the old move-holding, cash-leg fan-out,
> per-account snapshot, and net-worth endpoint surfaces were deleted. The current portfolio
> summary still returns `byAccount` for ADR-108's partitioned profit-and-loss view. That response
> is always available and is not controlled by a frontend flag.

### Per-account breakdown in portfolio summary (ADR-108 partitioned P&L, 2026-08-10)

`getPortfolioSummary`'s top-level `byAccount` array now carries full per-broker P&L, computed by the ADR-108 partitioned engine — the existing lot engine run per (investment, account) partition with the user's configured cost-basis method: buys/gifts create lots in their row's account, sells consume **same-account** lots, corporate actions (split, return of capital) apply investment-wide across partitions, and a re-tag (`UPDATE … SET account_id`) corrects whole-lot assignment. Dated partial custody
now replays canonical transfer events with original lots under ADR-177. Each element is:

```typescript
{
  account_id: number | null,
  assignment: "account" | "unassigned",
  contribution_kind: "position" | "non_position",
  oversold: boolean,
  currentValue: number,
  totalInvested: number,   // gross buy cost, same grain as totals.totalInvested
  realizedGain: number,
  unrealizedGain: number,
  gainLoss: number,
}
```

For an instrument whose lots are fully broker-assigned, its per-investment summary **is** the sum of its partitions, so `Σ byAccount ≡ totals` holds field-by-field by construction (locked by the real-database parity suite `tests/portfolioSummaryPartitionParity.db.test.ts` under all three cost-basis methods). Each summary carries `fullyAssigned` and `oversold` booleans. While an instrument still has unassigned lot rows (transition rule), its **entire** value/P&L sits on the `account_id: null` row and its global figures stay the exact flat-replay values. The row also carries `assignment: "unassigned"`, which is the stable identity clients localize as Unassigned. `contribution_kind` separates lot-bearing `position` rows from `non_position` rows containing only income or adjustments. Thus an unassigned dividend does not make an otherwise assigned instrument incomplete, and it does not merge with a null-account position row from another instrument. Non-unit-based investments (savings/bond/real estate — no lot machinery, non-linear interest accrual) are attributed whole to their single account, or to the null row when their rows span accounts.

Sell validation is account-scoped on fully-assigned instruments: a sell exceeding the broker-local units is rejected with an error naming the broker (display name), even if investment-wide units would cover it; unassigned sells and instruments in transition validate globally, as before. Create and update also replay the complete ordered unit-event history and reject any newly introduced or worsened broker deficit, including a later oversell caused by reassigning or redating an earlier lot. Existing invalid data remains editable when the deficit is unchanged or improved. Assignment state, availability, and projected deficits come from one database read.

Two ADR-108 semantic edges on fully-assigned multi-broker instruments matter: under **weighted_avg**, a `return_of_capital` larger than one partition's basis share floors per partition instead of against the pooled basis, so the global invested/unrealized headline can differ from the old flat replay (the partitioned figure matches what FIFO/LIFO report for the same rows). A legacy sell tagged to a broker holding fewer units than it sold clamps to that partition's lots rather than raiding another broker's lots; the resulting `oversold` warning is visible on portfolio read surfaces until the affected transactions are reassigned.

Callers resolve names from the accounts list. See [[docs/api/portfolio-summary|Portfolio Summary API]] for the response shape and [[docs/adr/108-portfolio-accounts-v2-broker-tags|ADR-108]] for the model.

The Portfolio page **Holdings** card exposes an All brokers, named-account, and
Unassigned filter. Since 2026-10-19 ([[docs/adr/216-server-owned-domain-calculations|ADR-216]])
named and Unassigned views read server totals: each summary's `accountTotals` row for the selected
account gives that holding's value, gross invested cost and profit/loss, and the response's
top-level `accountTotals` row gives the holdings and profit/loss subtotal. The server sums the
partition kinds with Decimal; the page only derives the return percentage and no longer adds
`byAccount` rows. The filter's account list also comes from the top-level `accountTotals`. Units and global income labels are hidden in a filtered view
because the current response does not claim per-broker units or a separate income subtotal. While
the summary is loading or unavailable, the filter is disabled and no zero subtotal is presented.

Active holdings in [[apps/frontend/src/hooks/usePortfolio.ts]] and
[[apps/frontend/src/hooks/portfolio/usePortfolioSummaries.ts]] use the canonical server summary.
It includes dated custody transfers and unit adjustments that ordinary transaction lists omit.
The hook retains investment metadata and ordinary transactions for editing, while the server owns
active units, gains, assignment and oversold state. Pending or failed canonical queries surface
loading or errors instead of displaying an incomplete active replay. Since 2026-10-19 archived
holdings also use canonical summaries, from the `active=false` scope. The FX profit/loss helper
`holdingPnl` ([[apps/frontend/src/hooks/portfolio/holdingPnl.ts]]) reads the summary's
target-currency `realizedGain` and `unrealizedGain` directly and only derives the unrealized
percentage against `avgCostBasis × totalUnits`; it does not replay transactions or convert them again. Crypto units display eight
decimal places, matching the summary quantity precision.

The portfolio table, overview, and `InvestmentDetailDialog` render the shared oversold warning.
Historical snapshot replay tracks units and foreign-exchange-neutral basis per partition, so an
account-local sell does not reduce an unrelated broker's holding.

### Unassigned-lot nudge

The Portfolio page Holdings list shows one assignment nudge when an instrument has
unassigned lot-bearing rows (`buy`, `gift`, or `sell`). Unassigned dividends, fees, taxes, and
adjustments do not trigger it because they do not affect `fullyAssigned`.

The nudge first pages the instrument's complete transaction history, then selects an active
portfolio account and reviews the instrument name, broker, and exact lot count before calling the
bulk re-tag endpoint. It never treats the overview's bounded shared cache as complete. One
request moves the complete selected set; the success toast reports the moved count (`changed_count`, or `selected_count` for a replay). An ambiguous retry reuses the
same UUID while the transaction-ID and destination fingerprint is unchanged. A successful request
clears it. The UI refuses more than 500 selected rows instead of silently truncating or partially
batching an atomic whole-instrument action.

### Manual-trade broker picker

Manual trade dialogs keep broker selection optional. They default to the instrument's most recent
active portfolio account, then the most recent manually entered trade's active portfolio account,
then **Unassigned**. The default appears as a muted `→ broker · Change` affordance; selecting
Change opens the full picker. Initial purchases and trades started from market lookup use the same
rule. Imported rows can supply the instrument-specific default, but only rows without an import
batch supply the global manual-trade fallback.

`EditPortfolioTxnDialog` labels the assignment field **Broker**. `PATCH
/api/investments/transactions/:id` accepts `account_id` (integer to reassign a lot to a different
account, or `null` to unassign it). No other transaction fields are required alongside it.

### Account reassignment and closing after ADR-108

`EditPortfolioTxnDialog` can reassign a complete transaction row by updating its `account_id`, or
clear the assignment with `null`. ADR-108 deleted the old move endpoint, `MoveHoldingDialog`, and `moveHoldingService`.
Assignment correction does not manufacture custody history. ADR-177 adds a separate dated partial
custody ledger for imported transfers, carrying original acquisition basis and purchase FX.
Manual changes and re-tags validate complete custody history alongside partition oversells.

`CloseAccountDialog` first loads an exact server-side count of assigned `buy`, `gift`, and `sell`
rows. The user can keep them on the closed account, move the complete set to another active
portfolio account, or move them to Unassigned. The re-tag runs before close and carries
whole transaction histories without cost-basis surgery. Before updating, the server compares the
production partitioned totals under the configured weighted-average, FIFO, or LIFO method. It
rejects any move that would change global units, invested basis, or realized profit/loss. Selections
above 500 are never split; the keep option remains available. The cash residual choice is independent.

The active portfolio account detail menu also exposes **Transfer portfolio lots** without closing
the source account. It uses the same exact preview and destination selector, submits one re-tag,
and then shows the moved-row count (`selected_count` when the server reports a replay). The
receipt is not stored and has no ID ([[docs/adr/231-remove-audit-history|ADR-231]]). The operation changes only
`account_id`; the same transactional economics guard rejects unsafe broker-history merges.

Code links: [[apps/frontend/src/features/accounts/CloseAccountDialog.tsx]], [[apps/frontend/src/features/portfolio/BrokerTransferDialog.tsx]], [[apps/frontend/src/features/portfolio/PortfolioLotRetagChoice.tsx]], [[apps/frontend/src/features/portfolio/EditPortfolioTxnDialog.tsx]]

### Dated custody and reviewed imported history (ADR-177)

`portfolio_asset_transfers` stores dated full or partial moves between portfolio accounts. Shared
FIFO, LIFO, and weighted-average replay carries remaining original purchase lots, dates, native
basis, and acquisition FX. Same-asset fees remove units and their allocated purchase basis;
transfers create no fictional sale or cash proceeds. Live account summaries and historical
snapshots consume that event history. Snapshots keep Decimal units and same-day shared-ID ordering,
with adjustment allocations validated before the stored series is replaced. See
[[docs/features/portfolio#Custody and adjustment snapshots (October 2026)|snapshot replay guarantees]].
Assignment corrections remain guarded by complete projected custody and partition validation.

A multi-statement import can adopt a unique source-equivalent manual trade without adding units.
The original ID and notes survive; immutable before/after receipts support guarded restoration.
Unknown origins, original basis, ambiguous trade matches, and incomplete staging block commit.
See [[docs/features/portfolio-import]], [[docs/reference/data-model]], and
[[docs/adr/177-reviewed-history-reconciliation-and-custody-ledger]].

Unit adjustment events also replay at their recorded date. Zero-yield reversals consume only
remaining source-proven zero-basis gifted lots; asset fees consume original lot basis. All three
cost-basis methods retain acquisition dates/IDs and purchase FX in allocation receipts. These
events create no sale or cash proceeds. See
[[docs/features/portfolio-import#Unit adjustments and consumed basis|the import adjustment contract]].

### Brokerage batch routing after ADR-108

Portfolio imports retain ADR-095's batch-level `is_brokerage` classification and `account_id`.
Trade rows are stored as portfolio transactions assigned to that account. Real external or
instrument-less cash rows are stored in the budgeting ledger. ADR-108 deleted synthetic trade cash
legs, so an imported trade never manufactures a second cash movement.

Code links: [[apps/node-backend/src/services/importPipeline/brokerageRouting.ts]], [[apps/node-backend/src/services/portfolioImportPipeline/commit.ts]]

## FX Attribution (2026-06-11, ADR-074)

Multi-currency portfolios now expose a decomposition of total gain into **asset gain** (pure performance in the investment's native currency) and **FX gain** (currency movement). The identity `gainLoss = assetGain + fxGain` holds per investment and in totals.

When a transaction was booked in a different currency from the investment's quote, the native
calculation converts its principal, fees, taxes and income to the quote currency at the transaction
date. Custody replay carries that normalized native basis. The target-currency calculation keeps
the original booked amounts and their transaction-date rates. Daily on-or-before quote rates
separate asset and currency effects; this attribution does not reconstruct a broker's intraday
conversion price or isolate its conversion markup. Missing dated quote rates use the existing
fallback disclosure below.

Local frontend calculations have only current rates. For mixed booking currencies, the UI waits
for the canonical server summary instead of estimating historical basis with those current rates.
The investment detail headline uses `gainLoss` for both its amount and direction, matching the
total-return percentage, including income and standalone deductions. Trading realized and
unrealized gains remain separate in the breakdown.

### Where it appears in the UI

| Surface                                       | What is shown                                                                                                                       |
| --------------------------------------------- | ----------------------------------------------------------------------------------------------------------------------------------- |
| **Portfolio page — Gains, income and costs**  | "Asset gain" and "FX effect" rows beneath the unrealized gain                                                                       |
| **Stocks & ETFs / Metals tables**             | FX P/L column — shown only when at least one holding is in a foreign currency                                                       |
| **Crypto table**                              | FX P/L column — same condition                                                                                                      |
| **Portfolio page — value by class chart**     | Optional FX-neutral toggle (dashed series) showing `value_fx_neutral` when migration 0039 has been applied and snapshots recomputed |
| **Investment detail dialog**                  | FX Attribution card: shows `assetGain`, `fxGain`, `nativeCurrentValue`                                                              |

### Fallback rate disclosure

When a transaction or quote currency lacked a transaction-date rate and the backend fell back to today's rate, the `usedFallbackRate` flag is `true` in the API response. The UI surfaces this as a small warning callout on the relevant card or row, indicating that the FX attribution figures may be approximate for that investment.

> [!warning]
> The FX-neutral chart toggle on the Portfolio page needs `value_fx_neutral` (historical migration `0039_add_value_fx_neutral_to_snapshots`, now part of the `0001` baseline) to be populated by recomputed snapshots. Until then, the toggle is hidden.

### Semantics of invested/gainLoss after ADR-074

Before ADR-074, `totalInvested` was restated at today's FX on every request. After ADR-074:

- **`totalInvested`** reflects what was actually paid in EUR-equivalent at the time of purchase. It does not move with the FX market.
- **`gainLoss`** includes the FX component. A USD holding that gained 0% in USD terms but whose currency strengthened 5% vs EUR will show a positive `gainLoss` driven entirely by `fxGain`.
- The live portfolio totals and the snapshot series now agree on semantics (both use purchase-date rates for invested capital), closing the contradiction that existed before.

Code links: [[apps/node-backend/src/services/portfolio/portfolioSummaryService.ts]], [[apps/node-backend/src/services/info/performanceHelpers.ts]], [[apps/node-backend/src/services/investmentService.ts]], [[packages/shared-utils/src/portfolio.ts]], [[docs/adr/074-fx-attribution-historical-rates|ADR-074]]

### Unified FX-Aware P&L in InvestmentDetailDialog (2026-06-28)

> [!note] Replaced on 2026-10-19
> `useFxAwarePnl` and its browser EUR-pool replay were deleted. `InvestmentDetailDialog` and
> `StocksPage` now call `holdingPnl(holding)` from [[apps/frontend/src/hooks/portfolio/holdingPnl.ts]],
> which returns the server summary's `realizedGain` / `unrealizedGain` plus an unrealized
> percentage. The section below records the 2026-06-28 design.

> [!info] Breaking change for component API — props removed
> `InvestmentDetailDialog` no longer accepts `fxAwarePnl` or `fxAwareCurrency` props. Both computed internally via the new `useFxAwarePnl` hook. Callers that previously passed these props (i.e. `StocksPage`) must be updated.

**Problem:** `fxAwarePnl` and `fxAwareCurrency` were previously passed only by `StocksPage`, so the same holding showed different FX P&L data depending on whether the dialog was opened from the Stocks page or from another surface (dashboard, overview, crypto, savings, real estate). EUR/base-currency holdings also rendered spurious FX rows because the props were unconditionally displayed when non-null.

**Solution — `useFxAwarePnl` hook:**

A new shared hook at `apps/frontend/src/hooks/portfolio/useFxAwarePnl.ts` (deleted 2026-10-19) encapsulated the EUR-pool realized/unrealized P&L computation:

```typescript
export function useFxAwarePnl(
  targetCurrency: string,
): (holding: InvestmentSummary) => FxAwarePnl;
```

The hook:

- Converts each buy/sell/gift to EUR at its transaction-date `fx_rate_to_eur` (falls back to the live rate from `useCurrencyConverter` when the field is absent).
- Accumulates gains in EUR (handles `split` and `return_of_capital` events correctly, consistent with `snapshotBuilder` and `calculateCostBasis`).
- Returns `{ realizedTarget, unrealizedTarget, unrealizedPercent }` converted to `targetCurrency`.
- Returns stable references via `useCallback` — safe in `useMemo` dependency arrays.

**InvestmentDetailDialog behaviour after the change:**

- Calls `useFxAwarePnl(targetCurrency)` internally to compute the P&L.
- The FX-aware realized/unrealized rows and the FX attribution card are rendered **only** when the holding is in a genuinely foreign currency. The gate compares the holding's NATIVE currency (`holding.originalCurrency`) to `targetCurrency` — **not** `holding.currency`, which on an `InvestmentSummary` is the display/target currency (every monetary field is converted to it). The native-value row and the transactions tab also label amounts in the holding's own currency. This removes spurious FX rows for base-currency holdings while keeping them for foreign ones. (Editing the same `currency`-vs-`originalCurrency` distinction: [[apps/frontend/src/features/portfolio/EditInvestmentDialog.tsx]] edits `originalCurrency`.)
- The dialog renders identically regardless of which page opened it (Stocks, Crypto, Overview, dashboard, Real Estate, Savings).
- On the asset pages using `useHoldingActions`, the open detail dialog resolves the selected holding by ID from current portfolio summaries. Refreshed edits, additions, deletions, and totals appear without closing and reopening the window. The transaction editor continues resolving its selected transaction by ID from those refreshed rows.

**StocksPage:** Now uses `useFxAwarePnl` for its holdings table column as well, ensuring the table values match the detail dialog values. The previously passed-down props have been removed from the component signature.

**New i18n keys:**

| Key                           | Purpose                                                        |
| ----------------------------- | -------------------------------------------------------------- |
| `invDetail.fxAwareRealized`   | Label for the FX-aware realized P&L row (shows `{currency}`)   |
| `invDetail.fxAwareUnrealized` | Label for the FX-aware unrealized P&L row (shows `{currency}`) |

Code links: [[apps/frontend/src/hooks/portfolio/holdingPnl.ts]] (replaces the deleted `useFxAwarePnl.ts`), [[apps/frontend/src/features/portfolio/InvestmentDetailDialog.tsx]], [[apps/frontend/src/pages/portfolio/StocksPage.tsx]]

## Cash-Aware Rebalancing (ADR-098, updated 2026-06-19)

Compute follows all inputs, including custom allocation targets. The nearby explanation identifies cash-only/no-sells behavior before calculation; errors appear at the action. Saving or updating a plan is secondary to computing it.

The Rebalance page (`/portfolio/rebalance`, nav: Portfolio → Analysis → Rebalance) runs a
cash-deploy-only rebalancing calculation: given target sleeve weights and the user's available
spendable cash, it computes how much to put into each underweight sleeve without proposing any
sells. It calls `POST /api/cross-workspace/rebalance` (see [[docs/adr/098-cross-workspace-features|ADR-098]]).

### Allocation source

The page offers three mutually exclusive source modes:

| Mode             | Description                                                                 |
| ---------------- | --------------------------------------------------------------------------- |
| **Presets**      | Four built-in plans: `sixty_forty`, `all_weather`, `three_fund`, `awesome`  |
| **Saved plans**  | User-named custom allocations persisted across sessions (see below)         |
| **Custom (new)** | Editable per-sleeve target-% rows; unsaved until explicitly named and saved |

### Sleeve vocabulary

Sleeve names match the `SLEEVE_ROLLUP` grouping in `crossWorkspaceDataService.ts`:

`stocks` · `intl_stocks` · `bonds` · `gold` · `commodities` · `crypto` · `real_estate` · `savings`

The Awesome portfolio targets 20% each in real estate, stocks, gold, bonds, and
Savings investments (`savings`). Its bond sleeve does not impose a region or select
holdings. Savings investment value counts once in the target and actual allocation;
spendable account balances remain deployable cash, not holdings in that sleeve. An
already funded Savings tranche reduces its shortfall. The cash cap and no-sell rule
apply as they do for every preset. Users can load Awesome into an editable custom
plan and save the resulting weights. Selecting any preset shows its named target
sleeves and percentages before running the calculation.

### Commitment-aware cash estimate and optional cap

Before computing a plan, the page calls `POST /api/cross-workspace/commitment-aware-cash`
with an editable reserve floor. The server starts from spendable account balances and projects
active, unexecuted planned bills through the next 90 days. Future income is excluded so the cap
does not depend on it arriving as planned. Each recurring occurrence
counts once, subject to its end date and remaining execution limit. In the Swift app a loan counts
each installment with its own payment. Overdue pending items count
on the current day. The page shows the lowest projected end-of-day balance and a candidate cash
cap after the reserve floor. It uses the lower of that cap and any custom-plan cap for every
allocation source, including presets.

The estimate uses stored exchange rates no older than seven days for cash and planned items in other currencies. It excludes
unplanned irregular expenses, earmarks outside non-spendable accounts, and statistical forecasts
that may already represent the same planned bills. It is a candidate cap, not guaranteed
spendable cash. A custom numeric cap can further limit deployment. Blank uses the candidate cap;
the UI clamps custom input to `[0, availableCash]` before sending the effective cap as the
existing `availableCash` parameter on the rebalancing route.

The end-to-end data path is shown in [[docs/diagrams/commitment-aware-cash-flow.puml|Commitment-aware Cash Flow]]. The API contract is [[docs/api/cross-workspace|Cross-Workspace API]].

The **"Available cash"** summary card always shows the true spendable-balance sum drawn from
the uncapped inputs query, not the capped value. This means the card stays accurate regardless
of whether a cash cap is active -- the cap only limits deployment, not the displayed balance.

### Weight normalization

Target weights do not need to sum to 100%. The server's `normalizeWeights` function scales them
proportionally before running deployment math, so a user can enter rough ratios and get correct
allocation splits.

### Saved named plans

Custom allocations can be named, saved, updated, and deleted. They persist as a JSON array under
the `rebalance_plans` key in the settings store — no DB migration required. Allocation and target
percentage controls identify their row and selected allocation; remove buttons use the same
context in their accessible names and focus tooltips.

**Plan shape:**

```typescript
interface RebalancePlan {
  id: string;
  name: string; // 1–80 chars
  targetWeights: Record<string, number>; // sleeve → non-negative %
  cashCap?: number; // optional cap ≥ 0
}
```

- Max 50 saved plans per user. Enforced server-side with a 400 response on excess.
- Backend validation is in `assertRebalancePlansValue` inside `apps/node-backend/src/routes/settings.ts`.
- The `rebalance_plans` key returns `[]` by default (same pattern as `backup_settings`).

### Deployment plan Target column

The **Target** column in the deployment-plan result table renders target percentages to **1 decimal
place** (e.g. 7.5% instead of 8%). This ensures fractional preset weights such as All Weather's
7.5% sleeves display accurately and the column no longer visually sums to 101% due to rounding.

### i18n keys (2026-06-19)

New keys in `rebalance.*` namespace (en + nl). Notable renames: `rebalance.plan` →
`rebalance.deploymentPlan` (the deployment-result card). New: `rebalance.plan.*` (saved-plan
management UI), `rebalance.editor.*` (custom editor rows), `rebalance.sleeve.*` (sleeve labels),
`rebalance.customNew`, `rebalance.presets`, `rebalance.savedPlans`.

Code links: [[apps/frontend/src/pages/portfolio/RebalancePage.tsx]], [[apps/frontend/src/hooks/useRebalancePlans.ts]], [[apps/frontend/src/lib/api/crossWorkspace.ts]], [[apps/node-backend/src/routes/settings.ts]], [[apps/node-backend/src/routes/crossWorkspace.ts]], [[apps/node-backend/src/services/portfolio/rebalanceTargets.ts]], [[apps/node-backend/tests/settingsStorage.test.ts]]

See also: [[docs/api/settings|Settings API — `rebalance_plans` key]], [[docs/adr/098-cross-workspace-features|ADR-098]]

## Explicit look-through exposure (2026-09-14, ADR-150)

The Portfolio page's exposure widget shows issuer, sector, and issuer-country exposure across direct positions
and supported constituent rows from user-supplied fund-holdings documents. Source bundles use
explicit investment or typed security identifiers. Fund attachments require an exact typed
share-class identifier match; ticker, name, and currency guesses are not allowed.

Supported constituent weight is multiplied by the fund's current value with decimal arithmetic.
Unsupported and missing fund weight remains visible as uncovered, missing classifications remain
unclassified, and explicit fund cash stays separate. Rows and coverage totals show reporting-
currency values plus percentages of total portfolio value. Rows drill through to direct positions
or the source fund and show stale-source state. The view does not infer economic foreign-exchange exposure.

Exposure rows share one inset list with separators; each row retains its keyboard-accessible expander, provenance and values.

The coverage summary shows a proportional bar with a text legend, reporting-currency amounts, and
percentages for classified value, unclassified value, missing fund data, and fund cash. It renders
the bar only when these values form a valid nonnegative percentage partition; the numeric summary
remains visible otherwise. Dimension buttons expose their selected state to assistive technology.
Source metadata and the import control sit in a collapsed “Sources and import” section. Stale fund
names remain visible above the exposure rows even while that section is closed, and each row can
expand to show its contributing positions or funds.

Fund freshness is re-evaluated against the portfolio computation date on every read, using the
document's explicit as-of date and maximum age. Fund drill-through rows display that as-of date.
The synthetic Demo includes an explicit Apple direct-plus-IWDA overlap, separate cash, partial
coverage, and an entirely uncovered VWCE position for manual walkthroughs.
See [[docs/api/investments#GET /api/investments/exposure|Investments API]] and
[[docs/reference/fund-holdings-import-contract|Fund Holdings Import Contract]].

## Classify holdings by hand (2026-11-05, ADR-267)

_Classify holdings_ on the exposure card opens a sheet listing every active holding with its
sector, issuer country and issuer. Search narrows the list; selecting rows shows a bar that applies
one sector and/or country to all of them. Each holding's ••• menu on the asset pages has
_Classify…_, which opens the same sheet for that holding only. Sector is free text with
suggestions (sectors in use plus the eleven GICS sectors); country is picked by name and stored as
an ISO alpha-2 code; issuer defaults to the holding name. Each row shows whether its values were
imported or set by you. Clearing a row removes its classification.

Values saved here are manual: a later source import skips them and the card reports how many were
kept. A whole ETF without a holdings document can be classified and then counts as classified
instead of missing fund data; an ETF with a holdings document keeps look-through and is marked
_Look-through_ in the sheet. See [[docs/adr/267-manual-holding-classifications|ADR-267]].

## Income already represented by acquired units (ADR-188)

The read-only `income_recognition_role` distinguishes ordinary `standard` dividends from literal
`included_in_units` income proved against an existing zero-basis acquisition. Amount, date, currency
and source identity remain in transaction history. `totalInKindIncome` is a separate subtotal; it
is excluded from `totalDividends`, `totalIncome`, gain and return formulas because the acquired
units already represent that value. Existing units, basis, valuation and realized sale gains stay
unchanged. Missing role on older responses or immutable snapshots means `standard`.

Transaction rows and the edit dialog show the role as read-only. Optional summary panels are absent. Active and archived
income subtotals use canonical transaction-date conversion from the literal
income currency. Archived ordinary gain and basis retain their existing local policy; the additive
`archivedInKindIncome` projection overrides only the new subtotal. Missing foreign dated income
conversion is disclosed as unavailable rather than assigned the investment currency or current
rate. Ordinary manual create/update requests cannot set the role. Paired income is recorded
through the bounded Kinesis import scope, with
immutable pair receipts and guarded rollback. The role does not determine tax treatment. See
[[docs/adr/188-proved-in-kind-income-recognition|ADR-188]], [[docs/features/portfolio-import]],
[[docs/api/investments]], [[docs/api/portfolio-summary]] and [[docs/features/belgian-tax]].

## Related

- [[docs/api/investments|API: Investments]]
- [[docs/adr/150-explicit-portfolio-look-through-exposure|ADR-150]]
- [[docs/api/watchlist|API: Watchlist]]
- [[docs/api/portfolio-summary|Portfolio Summary API]] — FX attribution response fields; `byAccount` breakdown
- [[docs/integrations/price-providers|Price Providers]] — Live and historical price data
- [[docs/integrations/kinesis-price-provider|Kinesis Price Provider]] — Metals and commodities
- [[docs/integrations/currency-conversion|Currency Conversion]] — ECB full-history tier, startup backfill
- [[docs/adr/108-portfolio-accounts-v2-broker-tags|ADR-108]] — Current broker-tag design; supersedes the ADR-103 flag and move workflow
- [[docs/adr/100-net-worth-account-native-holdings|ADR-100]] — Historical per-account parity design, superseded where noted by ADR-108
- [[docs/adr/091-per-account-positioning|ADR-091]] — Historical per-account lot design; partial moves superseded by ADR-108
- [[docs/adr/095-brokerage-account-import|ADR-095]] — Batch-level brokerage import routing retained by ADR-108
- [[docs/adr/074-fx-attribution-historical-rates|ADR-074]] — FX attribution with purchase-date rates
- [[docs/adr/073-shared-portfolio-math-package|ADR-073]] — Shared portfolio math (converted track)
- [[docs/adr/002-database-schema|Database Schema]]

## Migrations

Historical Alembic revisions, kept as history. Their combined result is `db/migrations/0001_baseline.sql`
([[docs/adr/222-typescript-migrations-kysely-baseline|ADR-222]]); the `.py` files exist only in Git history.

- `0004_portfolio_tables.py` — Initial portfolio tables (`investments`, `portfolio_transactions`)
- `0006_price_providers.py` — Added `price_provider` enum type
- `0010_investments_municipality_tax_fields.py` — Added `municipality` and `cadastral_income` to real estate investments
- `0013_investment_inheritance.py` — Migrated to PostgreSQL table inheritance (`investments_base` + child tables)
- `0014_investments_view_update_trigger.py` — Added UPDATE trigger on `investments` view for inheritance-compatible writes
- `0015_add_gift_portfolio_txn_type.py` — Added `gift` to `portfolio_txn_type` enum
- `0016_add_fx_rate_to_portfolio_transactions.py` — Added `fx_rate_to_eur` column for cross-currency portfolio transactions
- `0017_investment_custom_provider_history.py` — Added custom provider history/latest URL and path fields; updated metals view/trigger wiring
- `0018_metals_transactions_inheritance_split.py` — Split metals transactions from stock_transactions into dedicated `metals_transactions` inheritance child
- `0019_asset_price_history_cache.py` — Added `asset_price_history` table for persisted historical quotes
- `0020_drop_asset_price_history_fk.py` — Dropped FK constraint on `asset_price_history.investment_id`
- `0021_update_price_provider_enum.py` — Added `custom` to `price_provider` enum
- `0022_add_kinesis_price_provider_enum.py` — Added `kinesis` to `price_provider` enum
- `0023_portfolio_performance_snapshots.py` — Added `portfolio_performance_snapshots` table for daily performance caching
- `0024_per_class_invested_columns.py` — Added per-class invested columns (`stocks_etfs_invested`, `crypto_invested`, `metals_invested`) to performance snapshots
- `0039_add_value_fx_neutral_to_snapshots.py` — Added nullable `value_fx_neutral NUMERIC(18,2)` to `portfolio_performance_snapshots`; writer detects column presence and degrades gracefully (ADR-074)
- `0057_portfolio_import_batches_account_id.py` — Adds `account_id` FK to `portfolio_import_batches` so committed lots inherit the destination account (now part of the `0001` baseline)
- `0058_watchlist_added_price.py` — Adds `added_price NUMERIC(18,6) NULLABLE` to `watchlist` for the what-if backtest (now part of the `0001` baseline)
- `0061_investments_show_in_ticker.py` — Historically created the `investment_ticker_prefs` side
  table without altering the then-variable `investments` relation. The side table remains part of
  the canonical schema after migration 0087. Absent row = visible; downgrade drops the table.
- `0112_portfolio_exposure_sources.py` — Adds explicit classifications and one validated fund-holdings document per investment for ADR-150 look-through exposure (**authored, not applied to user data in this session**).

## Overview hierarchy and asset entry

The portfolio summary precedes the exposure breakdown. Add investment is restricted to savings and bonds on Savings, and to real estate on Real Estate, in both populated and empty states.

### Asset page actions (ADR-187)

Stocks, Crypto, Metals, Real estate and Savings share `features/portfolio/assetPageParts.tsx` and `useHoldingActions.tsx` ([[docs/components/portfolio|Portfolio components]]). The header has the primary _Add investment_ and a ••• menu with _Export PDF_ (hidden on Crypto, which passes `showEmptyStateExport={false}` to `StocksPage`) and _Import history_. Holding rows (and the Real estate and Savings cards) carry a ••• menu with Details, Add transaction, Archive (confirmed, same as the Portfolio page) and Delete (confirmed). Rebalance's cash-cap option is a `Switch`. Empty states offer one Add action.

### Investment form feedback and transfer recovery

Edit investment shows the class fields and the notes of the holding too (Swift app, December 2026): interest rate and maturity date for savings and bonds; location, municipality, cadastral income and municipality tax rate for property. An emptied field is cleared, a manual price included. The interest rate applies to the whole period since the last interest payment.

Add and Edit investment show linked inline errors for malformed numeric text and focus the first invalid field before any save request. Optional zero values keep their existing meaning. The initial purchase form asks for total cost and, for unit-based assets, units; price per unit is calculated and is not an editable third input. Hidden asset-specific numeric fields and manual prices under another provider are not submitted by Add investment.

Transfer portfolio lots distinguishes account loading and failures from a successfully loaded list. Destination selection and submission wait for account data; a load failure offers Retry. The lot preview also offers Retry on failure. Unassigned remains an explicit choice once the account list loads, and existing transfer limits and receipt behavior are unchanged.

Exposure coverage and holding percentages use the app number-format locale, matching the amounts beside them. Display retains up to two decimal places without padding whole percentages; coverage calculations and visual bar widths remain unchanged.

Asset pages emphasize one primary total and keep supporting metrics neutral. Exposure explains incomplete coverage and offers retry on failure. Coverage-bar CSS widths use locale-independent numeric percentages while visible percentages retain the selected number format.

## Asset table controls

Stocks, crypto and metals share a combined security name/symbol column. The Columns menu can
reveal average cost, realized gain, currency exposure and dividends where those metrics apply.
Those supporting columns start hidden and their visibility lasts for the mounted page. This changes
presentation only; calculations and available investment records are unchanged. Savings rates use
the selected number format. Supporting summary cards align at their top edge instead of stretching
to match neighbouring explanatory content.

### Savings interest explanation

The annual-interest estimate is remaining principal multiplied by the annual rate, excluding accrued
interest already included in current value. Savings and bond help text uses this principal basis;
the valuation calculation remains the one defined by [[docs/adr/061-snapshot-valuation-parity]].


## Feature index

- [[docs/features/index]]

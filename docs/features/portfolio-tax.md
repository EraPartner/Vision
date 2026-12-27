---
title: Portfolio Tax Feature
type: feature
status: active
date: 2026-12-24
updated: 2026-12-24
tags: [feature, portfolio, tax, belgian, frontend, investments, audit-2026-05-11, etf-structure, reynders-override, tax-classifications, portfolio-tax-pure-module, decimal-migration, url-state]
description: Portfolio-level tax tracking with recorded taxes, manual adjustments, per-investment breakdowns, and Belgian tax rule integration. May 2026: Added per-investment ETF structure (accumulating/distributing) and Reynders routing override metadata. 2026-05-29: Portfolio-tax estimators extracted to portfolioTax.ts (pure, tested, Decimal-accumulating); PortfolioTaxPage now calls shared functions instead of inlining math.
aliases: [portfolio taxation, investment tax, capital gains tax, TOB]
related_code:
  - apps/frontend/src/pages/portfolio/tax/PortfolioTaxPage.tsx
  - apps/frontend/src/hooks/usePortfolioTaxAdjustments.ts
  - apps/frontend/src/features/portfolio/PortfolioTaxAdjustmentsDialog.tsx
  - apps/frontend/src/contexts/BelgianTaxProfileContext.tsx
  - packages/shared-utils/src/belgianTax/portfolioTax.ts
  - packages/shared-utils/tests/belgianTax/portfolioTax.test.ts
---

# Portfolio Tax Feature

## Overview

The Portfolio Tax page (`/portfolio/tax`) tracks taxes and fees associated with investment transactions. It combines automatically recorded taxes from portfolio transactions with manual adjustments, providing a comprehensive view of investment-related tax costs for a given tax year.

## Architecture

### Tax Sources

The feature aggregates taxes from multiple sources:

1. **Recorded Taxes**: Extracted from portfolio transaction `taxes` and `fees` fields
   - Capital gains tax (the part of a sell's taxes above the leg's statutory TOB, from 2026)
   - Dividend withholding (dividend transactions with taxes)
   - Transaction tax/TOB (buy taxes and the TOB part of sell taxes)
   - Explicit tax/fee transactions

2. **Manual Adjustments**: User-entered overrides stored in settings
   - Per-investment, per-year tax adjustments
   - Per-investment, per-year fee adjustments
   - Persisted via the Settings API under key `portfolio_tax_adjustments_v1`

### Total Calculation

```
totalTaxes = recordedTaxes + manualTaxes
totalFees = recordedFees + manualFees
totalCosts = totalTaxes + totalFees
```

## Pure Estimator Module (2026-05-29)

All portfolio-tax math previously inlined in `PortfolioTaxPage.tsx` has been extracted to a pure module, now `packages/shared-utils/src/belgianTax/portfolioTax.ts`, which the server runs for `GET /api/belgian-tax/portfolio-dashboard` ([[docs/adr/217-belgian-tax-figures-on-the-server|ADR-217]]). This module is:

- **Pure** — no React context imports, no side effects. Currency conversion is injected via a `ConvertFn` parameter.
- **Tested** — 12 golden-output cases in `packages/shared-utils/tests/belgianTax/portfolioTax.test.ts` (run by `bun run test:packages`) lock all estimator outputs to 8 decimal places.
- **Decimal-accumulating** — monetary sums and products run through `decimal.ts` internally to eliminate float-accumulation drift across many transactions; the public surface returns `number`.
- **Server-only** — `buildPortfolioTaxDashboard` (`packages/shared-utils/src/belgianTax/portfolioDashboard.ts`) calls the estimators for `GET /api/belgian-tax/portfolio-dashboard`, and the tax overview's `buildTaxDashboard` (`apps/node-backend/src/services/tax/dashboardService.ts`) calls `recordedTaxesForYear`.

`PortfolioTaxPage` renders the server's figures; it runs none of these functions in the browser.

See [[docs/features/belgian-tax#portfoliotaxts--pure-portfolio-tax-estimators-2026-05-29|Belgian Tax: portfolioTax.ts]] for the full function reference.

## Frontend Page

Located at `[[apps/frontend/src/pages/portfolio/tax/PortfolioTaxPage.tsx]]`.

### Widgets

Uses `useWidgetVisibility` with 7 configurable widgets:

| Widget ID             | Label Key                        | Default | Description                                                                          |
| --------------------- | -------------------------------- | ------- | ------------------------------------------------------------------------------------ |
| `summaryCards`        | `tax.widget.summaryCards`        | Visible | One hero (total costs) with a `dl` of taxes, fees, effective rate, total with PIT and manual adjustments |
| `taxByAssetClass`     | `tax.widget.taxByAssetClass`     | Visible | Bar chart of taxes/fees by asset class                                               |
| `taxTypes`            | `tax.widget.taxTypes`            | Visible | Breakdown by tax type (capital gains, dividend withholding, transaction tax, other)  |
| `yearlyTaxFeeTrend`   | `tax.widget.yearlyTaxFeeTrend`   | Visible | Monthly stacked bar chart of taxes + fees                                            |
| `investmentBreakdown` | `tax.widget.investmentBreakdown` | Visible | Per-investment `List` rows                                                           |
| `profileInputs`       | `tax.widget.profileInputs`       | Visible | Current Belgian tax profile inputs                                                   |
| `belgianRules`        | `tax.widget.belgianRules`        | Visible | Belgian-specific tax rules and estimates                                             |

### Page header and actions

`PageHeader` carries the year switcher, the shared `YearActionsMenu` with visible filing and CSV buttons and a ••• menu (freeze, unmark filed, history, plus _Set up_ / _Edit tax profile_ and _Customize_) and the primary _Manual adjustments_ button. `TaxProfileDialog` and `PortfolioTaxAdjustmentsDialog` are driven in controlled mode from the menu and button, and the Estimates heading repeats a profile button. With no data the page shows an `EmptyState` whose action links to `/portfolio` ([[docs/adr/187-completeness-sweep|ADR-187]]).

### Summary hero

1. **Total Taxes Paid**: Across all investments for the tax year
2. **Total Fees Paid**: Broker and management fees
3. **Total Costs**: Combined taxes and fees
4. **Effective Tax Rate**: Taxes as percentage of realized gains
5. **Total with PIT**: Portfolio taxes + Personal Income Tax from Belgian profile, both in the page's currency
6. **Manual Adjustments**: Total manually entered adjustments

## Tax Classification Metadata (May 2026 Audit)

Per-investment tax classification metadata is now persisted via `usePortfolioTaxClassifications` hook:

| Field                     | Type                               | Purpose                                                                                                                                                                                                                               |
| ------------------------- | ---------------------------------- | ------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------- |
| `etfStructure`            | `'accumulating' \| 'distributing'` | Determines TOB rate (1.32% for accumulating, 0.12% for distributing). Default: `'accumulating'` (May 2026: flipped from distributing to match 80%+ retail market).                                                                    |
| `subjectToReynders`       | `boolean \| undefined`             | Explicit override. `true` → bond / mixed-bond fund (Reynders applies). `false` → direct bond (exempt pre-2026; subject to 10% CGT from IY 2026 onwards). `undefined` → fall back to assetClass-based default.                         |
| `reyndersInterestPortion` | `number \| undefined`              | Share of realised gain attributable to interest (0–1), taxed at 30% under Reynders. Default 1.0 (pure accumulating bond fund). Remainder routes to 10% CGT from IY 2026 onwards. Stored only when ≠ 1.0 to keep persisted state tidy. |

Storage: Settings API key `portfolio_tax_classifications_v1` (JSONB).

## Manual Tax Adjustments

The dialog groups fields by investment and includes its name in each control's accessible
label. Taxes and fees stay visible. ETF structure and Reynders options, where applicable,
are inside a collapsed **Tax treatment** disclosure with their explanatory text. Closing it
preserves draft values. If a hidden percentage is invalid, validation opens its disclosure
and focuses the field for correction.


### Hook: usePortfolioTaxAdjustments

Located at `[[apps/frontend/src/hooks/usePortfolioTaxAdjustments.ts]]`:

```typescript
type AdjustmentEntry = { taxes: number; fees: number };
type PortfolioTaxAdjustmentMap = Record<string, AdjustmentEntry>;
// Key format: "taxYear:investmentId"
```

**API**:

- `getAdjustment(taxYear, investmentId)` — Get adjustment for a specific investment/year
- `setAdjustment(taxYear, investmentId, entry)` — Set a single adjustment
- `setManyForYear(taxYear, values)` — Set multiple adjustments for a year
- `saveManyForYear(taxYear, values)` — Set and persist to backend
- `saveAdjustments(next?)` — Persist current state
- `byYear(taxYear)` — Get all adjustments for a year

### Storage

Adjustments are stored as a JSONB value in the `settings` table under key `portfolio_tax_adjustments_v1`. The hook uses `SettingsPreloadContext` for initial load and the Settings API for persistence.

## Belgian Tax Integration

The page integrates with the `BelgianTaxProfileContext` to:

1. **Display profile inputs**: Employment type, gross income, dependents, etc.
2. **Calculate total tax burden**: Portfolio taxes + Personal Income Tax (PIT)
3. **Estimate dividend withholding tax**:
   - Belgian dividend exemption: €859
   - Estimated WHT: 30% on amount above exemption
4. **Track TOB (Transaction Tax on Securities)**: Recorded from buy and sell transaction taxes;
   the TOB is due on the sale and on the purchase (WDRT art. 122,
   [[docs/adr/240-portfolio-tax-per-tax-year|ADR-240]])

### Belgian Rules Widget

Shows the year-aware dividend WHT picture (using the active year's `dividendExemption` and `dividendWHTRate` from `getTaxTable`):

| Field                   | Calculation                                                                                                        |
| ----------------------- | ------------------------------------------------------------------------------------------------------------------ |
| Dividend income tracked | Sum of all `dividend` transaction `amount` fields for the tax year, currency-converted                             |
| WHT paid (gross)        | Sum of all `dividend` transaction `taxes` fields for the tax year (actual recorded WHT, not estimated)             |
| Gross dividend base     | Gross rows contribute `amount`; net rows contribute `amount + recorded WHT`                                        |
| WHT reclaimable         | `min(dividendWhtRecorded, min(grossDividendBase, €859) × 30%)` when every included dividend has a known convention |
| Net WHT cost            | `max(grossDividendWht − dividendWhtReclaim, 0)` when every included dividend has a known convention                |

Each dividend records `dividend_amount_convention` as `gross`, `net`, or `unknown` (ADR-126).
Existing rows are `unknown`. Recorded amounts and taxes remain visible, but reclaim and net-cost
estimates display **Incomplete** while any included row is unknown.

Plus:

- Total TOB recorded from buy-transaction taxes (currency-converted).

### Capital Gains Estimation (Arizona Reform / CGT)

The portfolio tax page estimates two types of modern capital gains taxation:

1. **Reynders tax (30%)** — Applied to the _interest-attributable_ portion of gains on bond and mixed-bond funds. Resolution order: explicit `subjectToReynders` override, else `assetClass === 'bond'` falls back to true (bond-fund proxy). The interest share is configured per-investment via `reyndersInterestPortion` (range 0–1, default 1.0). For IY 2026+, the _non-interest remainder_ (1 − portion) is taxed at 10% under the Arizona CGT — see point 2.

2. **Arizona CGT (10%)** — Applied to:
   - Equity and equity-ETF realised gains,
   - Reynders non-interest remainder (post-2026 split, per EY guidance),
   - **Direct bonds** when held in IY 2026+ (pre-2026 they remain exempt under normal-management private estate).

   Annual exemptions: €10,000 (single) / €20,000 (married).

   The profit of a sold property or savings account is a realised gain in the portfolio, but no
   financial asset, so neither estimate counts it (Swift app, December 2026).

> [!warning] CGT Modeling Limitations
> The 10% capital-gains tax (Arizona reform, effective **1 January 2026**) is estimated here using simplified assumptions. Broker-level withholding only starts 1 June 2026, but the taxable event covers the full year. The calculator does **not** model: (a) the 31 Dec 2025 step-up basis that shields historical gains (the page uses the existing `realizedGain`, which assumes original cost basis), (b) the 5-year +€1k/year carryforward of unused exemption (cumulative cap €5k single / €10k married), (c) the 33% rate on gains outside normal-management private estate. For detailed information on these limitations, see [[docs/features/belgian-tax#limitations-not-modeled|Belgian Tax Limitations]].

### Securities account tax (TACR)

0.15% of the current value of the holdings together once it is above €1M. Property and savings
accounts are left out: they are not in a securities account. The real tax is per account.

### TOB (Stock Exchange Tax) caps

TOB is rate-banded with statutory per-transaction caps:

| Rate  | Instrument                | Cap per tx |
| ----- | ------------------------- | ---------- |
| 0.12% | Bonds, distributing funds | €1,300     |
| 0.35% | Shares / other equities   | €1,600     |
| 1.32% | Accumulating funds        | €4,000     |

The cap is a function of the rate, not the instrument. A €1M share buy at 0.35% caps at **€1,600**, not €3,500.

## Tax Breakdown Categories

### Tax Types

- **Capital Gains Tax**: From 2026, the part of a sell's taxes above the leg's statutory TOB
  (an estimate; before 2026 a sell's taxes are TOB)
- **Dividend Withholding**: From dividend transactions with taxes
- **Transaction Tax (TOB)**: From buy transaction taxes and the TOB part of sell taxes
- **Other Taxes**: From explicit tax-type transactions
- **Manual Tax Adjustments**: User-entered overrides

### Fee Types

- **Broker Fees**: From buy/sell transaction fees
- **Management Fees**: From explicit fee-type transactions
- **Other Fees**: Other recorded fees
- **Manual Fee Adjustments**: User-entered overrides

## Currency Handling

All amounts are converted to the target currency (`appSettings.defaultCurrency`) on the server
(ADR-216): `getPortfolioTaxDashboard` (`apps/node-backend/src/services/tax/portfolioDashboardService.ts`)
returns figures already in the requested currency, so the page's `convertToTarget` is the
identity.

**Transaction-date rates (2026-10-21, ADR-240):** recorded taxes, fees, dividends and TOB legs
convert at their transaction date's rate (`restateAtTransactionDateRates` in
`apps/node-backend/src/services/tax/transactionDateFx.ts`: the stamped `fx_rate_to_eur`, else the
stored rate on or before the date), as the tax report does (ADR-085). Realized gains are the viewed
tax year's, from the portfolio summary replayed through 31 December of that year and of the year
before, so sells in other years do not enter the year's CGT estimate.

**Missing rates (2026-10-19):** a transaction without a dated rate converts with
`convertCodeAtLatestRates` at the latest stored rate. An amount without any stored rate is left out (the converter reports it), never added 1:1 or at a fallback constant. The
dashboard lists the currency in `unconvertedCurrencies` and the fields that miss it in
`incompleteFigures`, and the page shows an "Incomplete" warning.

**Conversion coverage (2026-04-26 fix):** the per-investment summary, tax/fee type breakdown, monthly tax/fee trend, total realized & unrealized gain, total dividend income, and TOB total are all converted (today by the server). An earlier implementation skipped conversion in the monthly trend chart and on `realizedGain`, which mixed native transaction currencies into the displayed totals.

## Query Configuration

`usePortfolioTaxData` (`apps/frontend/src/hooks/usePortfolioTaxData.ts`) reads
`GET /api/belgian-tax/portfolio-dashboard?year=&currency=` through `usePortfolioTaxDashboardQuery`
(`apps/frontend/src/hooks/useBelgianTaxDashboards.ts`, key `taxKeys.portfolioDashboard(year,
currency)`), which refetches after Belgian-tax settings saves.

## Related Features

- [[docs/features/belgian-tax#portfoliotaxts--pure-portfolio-tax-estimators-2026-05-29|Belgian Tax: portfolioTax.ts]] — Pure estimator module extracted from this page; function reference and Decimal accumulation notes
- [[docs/features/belgian-tax|Belgian Tax]] — Budget-side tax tracking (personal income tax)
- [[docs/features/portfolio|Portfolio]] — Investment management and tracking
- [[docs/features/exchange-rates|Exchange Rates]] — Currency conversion for multi-currency investments
- [[docs/adr/056-belgian-tax-audit-fixes-ay2026|ADR-056]] — Comprehensive audit fixes (ETF TOB defaults, Reynders routing, property tax, regional autonomy)
- [[docs/adr/057-belgian-tax-audit-followup-pwc-may-2026|ADR-057]] — Follow-up audit: TOB shares cap fix, CGT date docs, direct-bond CGT routing, Reynders interest-portion split, year-aware suggestions, per-residence centimes override
- [[docs/adr/058-belgian-tax-historical-year-snapshots|ADR-058]] — Historical year viewer shared with `/tax`; `TaxYearSwitcher` + `HistoricalYearBanner` drive a transient `viewedYear` state. Existing per-year `portfolio_tax_adjustments_v1` and `portfolio_tax_classifications_v1` storage keys are reused unchanged. `viewedYear` is mirrored into `?year=` on this route via [[docs/components/hooks#usetaxyearparam-aug-2026|useTaxYearParam]] (Aug 2026) — see [[docs/features/belgian-tax#url-state-year-param-aug-2026|Belgian Tax: URL State]].
- [[docs/adr/059-belgian-tax-historical-year-extensions|ADR-059]] — Extends ADR-058 with `YearActionsMenu` (freeze/file/history/export) and `HistoricalYearBanner` filed/frozen modes shared with `/tax`. Portfolio Tax now reads via `displayCalculationForYear`, so filed years surface their as-filed numbers rather than today's live recompute.
- [[docs/adr/021-decimal-arithmetic-for-monetary-values|ADR-021]] — Decimal.js monetary arithmetic pattern that `portfolioTax.ts` follows for frontend accumulation
- [[docs/adr/060-may-2026-monetary-precision-and-deduplication-audit|ADR-060]] — Established `apps/frontend/src/lib/decimal.ts`; `portfolioTax.ts` Decimal usage is consistent with this frontend pattern


## Task-focused guidance and hierarchy

Portfolio costs and Tax estimates and assumptions are separate named sections. `PortfolioTaxSummaryCards` renders one hero for total costs, with taxes, fees, effective rate, combined personal-income-tax estimate and manual adjustments as a quieter `dl` inside it (the former six cards and `TaxSummaryCard.tsx` are gone). Profile inputs and budget estimates sit with Belgian estimates. Duplicate header totals are removed; editing an existing profile sits in the ••• menu, while _Manual adjustments_ is the page's primary action. No metrics, widget identifiers, calculation caveats, or historical-year controls are removed.

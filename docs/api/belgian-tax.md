---
title: Belgian Tax Computation API
type: endpoint
status: active
date: 2026-12-24
updated: 2026-12-24
method: GET, POST
path: /api/belgian-tax
tags: [api, tax, belgian]
description: Stateless access to the shared TypeScript household tax engine for API clients.
related_code:
  - apps/node-backend/src/routes/belgianTax.ts
  - apps/node-backend/src/routes/belgianPortfolioTax.ts
  - apps/node-backend/src/services/tax/portfolioDashboardService.ts
  - packages/shared-utils/src/belgianTax/portfolioDashboard.ts
  - apps/node-backend/src/routes/belgianTaxDashboard.ts
  - apps/node-backend/src/services/tax/dashboardService.ts
  - packages/shared-utils/src/belgianTax/household.ts
---

# Belgian Tax Computation API

## Read a live or historical overview

`GET /api/belgian-tax/overview?year=2025` reads the tax settings and CAS baselines in one
database snapshot. Omit `year` to select the live household year. An explicit year must be
a single four-digit integer (0000–9999); malformed or repeated values return
`400 VALIDATION_ERROR`. Snapshots are stored only for 1900–2200, so any other year (a report's
custom period, for example) is a year-pinned live estimate, as the web report computes it. Storage or computation failures return an error, never empty success.

The response uses the standard envelope. It includes the selected and live households, normalized
household snapshots, snapshot metadata, the selected year and live year, profile/snapshot flags,
and both the PIT calculation and household result. Valid v2 settings take precedence; v1 settings
are upgraded using the same shared routines as the web provider. Invalid v2 storage yields the
existing fallback and `storedValueInvalid` plus warning key/kind/issues, without logging or
returning a copy of the invalid value in the warning. Original settings remain in `records`.

The live year uses the live household even if a snapshot exists for that year. A historical year
uses its snapshot, or a year-pinned live estimate when no snapshot exists. Neither read creates
a snapshot or writes an upgrade. `householdMigrationNeeded` and `snapshotsMigrationNeeded`
identify the normalizations the caller may later persist through the existing settings API.

`calculationSource` and `householdResultSource` distinguish `frozen` from `computed`. Frozen
values are returned verbatim. A fully frozen record does not invoke the current engine. A legacy
frozen PIT calculation without a frozen household result retains that calculation while obtaining
the missing household breakdown from the current engine, matching the web store. Old frozen
calculations may omit newer fields; consumers must display those as unavailable, not zero or
recomputed amounts. The OpenAPI historical calculation requires `totalPIT` and leaves other
fields optional for this compatibility case.

`records` contains the original values and `expected` baselines for the three v2/metadata setting
keys. Baselines preserve absent rows versus JSON null and legacy JSON-string storage. They must
be sent unchanged on a later save. This operation performs no writes or filing actions and does
not overwrite malformed records. It uses the global and aggregation rate limits.

Profile edits and snapshot/freeze/filing changes use the existing atomic settings CAS writes.

## Read Portfolio Tax widget data

`GET /api/belgian-tax/portfolio-dashboard` (`getBelgianPortfolioTaxDashboard`) is an additive,
read-only operation for `/portfolio/tax`. It accepts the same optional `year` (1900–2200)
and three-letter `currency` (default EUR, normalized uppercase). Invalid or repeated scalar
values return `400`; source read failures and malformed frozen PIT calculations return `500`,
never an empty dashboard. It shares the existing global and aggregation rate limits.

The typed response contains recorded/manual tax and fee totals, effective tax rate, frozen-first
selected-year PIT and combined budget, tax/fee localization-key breakdowns, asset-class costs,
per-investment costs and target-converted realized gains, monthly costs, Belgian TOB/TACR/Reynders/
CGT estimates, dividend withholding/reclaim details, fraction-valued tax rates and precomputed
percent badges. `isEmpty` reflects holdings; `hasProfile` reflects the live profile. The
`hasInKindIncomeUnclassified` flag identifies selected-year included-in-units income. Unknown
ordinary dividend conventions leave gross dividend base, reclaim, and net cost null; included-in-
units dividends do not enter dividend income/WHT estimates.

Source scope preserves `usePortfolioTaxData` rather than introducing fiscal changes: first 500 name-ordered investment metadata rows, their transactions of the viewed year
(since 2026-12-24; before, the newest 1000 per investment, which lost the first years of a
holding with daily interest), and the canonical all-holdings summaries (`active=false`) from
[[docs/api/portfolio-summary|Portfolio Summary]]. Since 2026-10-21 ordinary recorded amounts
(taxes, fees, dividends and TOB legs) convert at their transaction date's rate: the stamped
`fx_rate_to_eur`, else the stored rate on or before the date; the latest stored rate is only the
fallback for a transaction without a dated rate
([[docs/adr/240-portfolio-tax-per-tax-year|ADR-240]]). Since 2026-10-19 archived gains and current
values come from those canonical summaries (dated FX, configured cost-basis method), matching the
web portfolio ([[docs/adr/216-server-owned-domain-calculations|ADR-216]]); before that they used
the current-FX `archivedPresentation`. A historical
selection changes recorded cost/dividend/TOB-leg years, manual adjustment keys and annual tax tables.
Since 2026-10-21 realized gains (and the CGT/Reynders estimates and effective tax rate built on
them) are the viewed tax year's: the summary replayed through 31 December of that year minus the
summary through 31 December of the year before (ADR-240). Unrealized gains and current-value
estimates remain the current holdings figures. The TOB estimate and recorded TOB count sale legs
as well as purchases (WDRT art. 122).
PIT retains the selected overview's frozen-first number; it is a euro amount, converted to the
page's currency at the latest stored rate, and left out (0, with `EUR` in `unconvertedCurrencies`)
without one. The TACR estimate leaves property and savings accounts out: they are not in a
securities account. Monthly
series include transaction months with zero costs and exclude manual adjustments. Explicit tax/fee
transactions retain existing breakdown bucket precedence, which can differ from aggregate recorded
costs when their own `taxes`/`fees` fields are also populated.

`records` returns both complete `portfolio_tax_adjustments_v1` and
`portfolio_tax_classifications_v1` settings plus untouched CAS `expected` baselines. Missing values
are null with `exists: false`; unknown fields, other-year adjustments, JSON null, and legacy raw
JSON-string baselines remain intact. Edits use the existing atomic [[docs/api/settings|Settings API]];
this endpoint never writes settings. `summaries` supplies the investment identity/currency/asset
class rows needed by those editors. Fiscal formulas and cost bucket logic stay in shared TypeScript,
including the frontend compatibility exports. Clients must not recalculate fiscal or FX values. See
[[docs/features/portfolio-tax|Portfolio Tax]].

## Read Tax charts and widget data

`GET /api/belgian-tax/dashboard` is an additive, read-only operation. It accepts the same
optional four-digit `year`, a three-letter `currency` (default EUR), `start_date` and
`end_date` calendar dates, and repeatable `excluded_category_ids` / `excluded_recipient_ids`.
Malformed dates (including impossible days), IDs, repeated scalar inputs, and retired
`start`/`end` aliases return `400`. If bounds are omitted, the operation takes whole years through
today in the application timezone: from 1 January of the viewed year, or of the year 23 calendar
months back when that is earlier, so no bar shows a part of a year. The app omits them. Callers
resolve the Statistics settings/hidden-category
exclusions before requesting the data. The server does not invent exclusion defaults.

The response supplies monthly income/reserve and yearly income/PIT/net series, selected-category
and recorded-data empty-state flags, recorded income per partner, recorded portfolio tax totals,
per-year display calculations/status, the four static tax-rule localization-key groups, live-profile
deduction suggestions, the viewed profile projection, and household breakdown display rows.
`exportProfile` includes the complete v1 projection used by the existing CSV format; the editable
source remains the v2 household. Fiscal amounts remain server-owned TypeScript results.

Chart estimates: selected category ancestors include descendants;
positive income is split with account owner `partner` and half of `joint`; a frozen PIT scales by
the bar's gross relative to the frozen gross. Recorded income replaces the income of all of a
partner's activities, in proportion to the entered amounts. Monthly reserves prorate one annual PIT
over income shares, limited to the viewed historical year or the last twelve calendar months. Trend
and comparison entries prefer frozen calculations verbatim. Legacy missing calculation fields stay
unavailable, including a null property-inclusive total when no property estimate was frozen.
Household rows are omitted for single-person households and legacy frozen filings without a frozen
household result. `tableYear` (on the answer for the viewed year, and on each yearly row) is present
only for a year without its own tax table and names the year whose amounts were used.

Recorded portfolio taxes include active and inactive investments, explicit tax transactions and
per-transaction tax fields. Since 2026-10-21 they convert at each transaction date's rate
(stamped `fx_rate_to_eur`, else the stored on-or-before rate) and fall back to the latest stored
rate only without a dated rate (ADR-240). Since 2026-10-19 there are no static fallback rates and no original-amount fallback: an amount
without a stored rate is left out. Both dashboards add (additively) `unconvertedCurrencies` and
`incompleteFigures`, the response fields that miss such an amount (for this dashboard
`portfolioTaxesForYear`, `totalTaxIncludingPortfolio`, `totalTaxIncludingPropertyEstimate`, and
`yearlyIncome`, `monthlyIncomeTax` and `recordedIncomeByPartner` when recorded income has an
unconverted transaction). The portfolio dashboard lists `totals`, `taxBreakdown`, `feeBreakdown`,
`taxByAssetClass`, `investmentBreakdown`, `yearlyCostTrend`, `dividend` or `estimates.<name>`; an
estimate in that list is a lower bound, not a guess. Both arrays are empty when every amount
converted. Manual
adjustments are excluded from this recorded-only figure. Partner attribution and portfolio tax
helpers now live in the shared TypeScript package with frontend compatibility exports.

The operation uses the existing global and aggregation rate limits. Settings, aggregation,
portfolio, or rate-read failures return an error, never an empty setup prompt. It performs no
settings, migration, or filing writes. Targeted synthetic route tests cover category ancestry,
frozen scaling, partner attribution, recorded FX, exclusions, and read failures.

## Compute an unsaved household

`POST /api/belgian-tax/compute` runs the PIT and household engine for the web Tax screen, which
calls it for every unfrozen figure, debounced while the profile is edited
([[docs/adr/217-belgian-tax-figures-on-the-server|ADR-217]]). This is an additive, nonbreaking
API; existing settings and report operations retain their contracts. The shared implementation
lives in `packages/shared-utils/src/belgianTax/`; the browser no longer runs it.

Send `{ "household": <complete v2 household> }` with JSON content type. The household has the
same fields and bounds as the `belgian_tax_household_v2` setting. Partner A is required; partner
and activity IDs must be unique; dependent, event, and mortgage references must name existing
partners; a death event names the deceased partner. `pensionKind` applies only to a pension,
and `netProfessionalIncome` only to `net_professional_amount`. Extra household fields are
accepted, as in settings; extra top-level request fields are rejected. See `openapi.yaml` for
the full field definitions and [[docs/api/settings|Settings API]] for storage.

Success uses the standard `{ ok: true, data: { result, calculation } }` envelope;
`result` and `calculation` are structured objects, not serialized JSON strings.

`result` includes the engine version, income year, assessment decision, partner and activity
breakdowns, marital quotient, special social security contribution (CSSS), property estimate,
household totals, and issue codes. `calculation` is the existing legacy-compatible PIT
presentation, including breakdown rows and monthly reserve. Monetary values use EUR and retain
the engine's precision. Rates keep their existing engine units. Clients must not recalculate
taxes.

Unsupported years retain the engine's table approximation and issue behavior. Engine limitations
and `needs_source` issues remain visible; this endpoint does not make estimates authoritative.
See [[docs/reference/belgian-tax-rule-matrix|the rule matrix]] and
[[docs/reference/belgian-tax-scenario-matrix|the verified scenarios]].

The operation is stateless: it does not read a profile, transactions, settings, snapshots, or
filing records and does not persist the submitted household. It supports unsaved previews and
historical inputs. Clients select the correct household first and continue to prefer a frozen
calculation for filed years. Filing and settings edits keep their existing compare-and-swap flow.

Invalid input returns `400 VALIDATION_ERROR` in the standard error envelope. The API CSRF guard
returns `403` for cross-site requests, and the global and aggregation rate limiters return `429`
when exceeded. Request bodies use the API's existing 1 MB JSON limit.

The web app calculates live household previews through the same shared engine locally. Its
`/tax` and `/portfolio/tax` pages read their charts, recorded figures, per-year calculations,
suggestions and portfolio costs from `GET /api/belgian-tax/dashboard` and
`GET /api/belgian-tax/portfolio-dashboard` (`apps/frontend/src/lib/api/belgianTax.ts`), validated
at runtime against `BelgianTaxDashboardSchema` and `BelgianPortfolioTaxDashboardSchema` in
`@vision/types/contracts`.

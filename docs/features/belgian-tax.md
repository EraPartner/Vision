---
title: Feature - Belgian Tax
type: feature
status: active
date: 2026-12-29
updated: 2026-12-29
tags:
  [
    feature,
    tax,
    belgian,
    cadastral-income,
    deductions,
    phase-8,
    pdf-export,
    regional-own-home-credit,
    exemption-brackets,
    taxable-income-sources,
    audit-2026-05-11,
    disabled-dependents,
    regional-autonomy-factor,
    property-tax-centimes,
    etf-tob,
    reynders-routing,
    portfolio-tax-pure-module,
    decimal-migration,
    point-in-time-fx,
    url-state,
    filing-masthead,
    computation-flow,
    adr-105,
  ]
description: "Belgian tax profile management with PIT calculator using exemption-bracket method (CIR-92 art. 134 §3), regional own-home credits (Flemish woonbonus, Walloon chèque habitat), taxable income source filtering, cadastral income tracking, deduction management, PDF tax report export, and May 2026 PwC audit fixes (disabled-dependent doubling, child-under-3 forfeiture, regional autonomy factor, property-tax centimes calibration). May 2026: Portfolio-tax estimators extracted to a pure, tested module with Decimal.js accumulation."
aliases: [belgian-tax, tax-feature, cadastral, deductions, belgium]
related_code:
  - apps/frontend/src/pages/TaxOverviewPage.tsx
  - apps/frontend/src/features/tax/TaxProfileDialog.tsx
  - apps/frontend/src/features/tax/profile-steps/HouseholdStep.tsx
  - apps/frontend/src/features/tax/profile-steps/IncomeStep.tsx
  - apps/frontend/src/features/tax/HouseholdBreakdownCard.tsx
  - apps/frontend/src/features/tax/SuggestedDeductionsCard.tsx
  - apps/frontend/src/features/tax/DeductionCandidatesCard.tsx
  - apps/frontend/src/features/tax/TaxYearStatusIcon.tsx
  - apps/frontend/src/contexts/BelgianTaxProfileContext.tsx
  - apps/frontend/src/stores/belgianTaxStore.ts
  - apps/frontend/src/lib/belgianTax/householdRuntime.ts
  - packages/shared-utils/src/belgianTax/pit.ts
  - packages/shared-utils/src/belgianTax/householdOwnHome.ts
  - packages/shared-utils/src/belgianTax/constants.ts
  - packages/shared-utils/src/belgianTax/socialSecurity.ts
  - packages/shared-utils/src/belgianTax/propertyTax.ts
  - packages/shared-utils/src/belgianTax/portfolioTax.ts
  - packages/shared-utils/src/belgianTax/costBreakdown.ts
  - packages/shared-utils/src/belgianTax/taxYears.ts
  - apps/frontend/src/lib/belgianTax/exportTaxYearCsv.ts
  - apps/frontend/src/lib/belgianTax/partnerAttribution.ts
  - apps/frontend/src/features/tax/historySummary.ts
  - apps/frontend/src/features/reports/taxReportHousehold.ts
  - packages/shared-utils/tests/belgianTax/portfolioTax.test.ts
  - apps/node-backend/src/services/belgianInflationService.ts
---

# Feature: Belgian Tax

## Overview

Vision includes Belgian-specific tax features to support local tax filing requirements:

- A year-aware Personal Income Tax (PIT) calculator (federal brackets, personal exemption, tax credits, communal surcharge, social security).
- Cadastral income tracking and a regional property tax (`précompte immobilier` / `onroerende voorheffing`) estimate.
- Deduction & credit suggestions matched to the user's profile.
- Inflation-adjusted portfolio returns using Statbel / Eurostat HICP data.

Transaction-derived deduction candidates use replacement semantics: applying a candidate sets the
matching annual profile field to the detected total; it does not add to the existing value. For the
current calendar year, every application first requires an explicit acknowledgement that the year
is incomplete and the candidate may cover only part of it. The confirmation shows both the current
annual profile value and its replacement. Completed tax years retain direct confirmation.

Candidate matching is conservative. `PENSION SAVINGS` and `PENSIOENSPAREN` identify pension
savings; bare `PENSION`, `RETIREMENT`, or `RETIREMENT:FUND` do not. Group pension and group life
insurance take precedence over personal pension savings or life insurance. Generic group policies
and bare `SCHENKING` remain unclassified. Explicit phrases can span general/detail segments,
such as `UNION:DUES`, `CHILD:CARE`, and `GOEDE:DOELEN`.

A failed candidate request displays an error and a retry action. It does not display an empty
success or let the user confirm cached suggestions while the latest request has failed. These
category matches remain suggestions requiring confirmation; category text does not prove eligibility.

## Module layout

The PIT and household calculation engine lives in `packages/shared-utils/src/belgianTax/`,
exported through `@vision/shared-utils/belgian-tax/*`, and runs only on the server
([[docs/adr/217-belgian-tax-figures-on-the-server|ADR-217]]). None of it reaches the browser
bundle: `apps/frontend/src/lib/belgianTax/` keeps only types, the household shape helpers, the
supported tax years and default communal surcharges (`taxYears.ts`, kept apart from the year
tables), the Art. 51 category map, the CSV export and the partner attribution of recorded
amounts. The engine's unit, property and scenario tests live in
`packages/shared-utils/tests/belgianTax/` and run with `bun run test:packages`. The shared
package also owns v1/v2 migration, settings validation/loading, profile defaults and the overview
builder (`overview.ts`). React provider/store orchestration and CSV helpers remain in the
frontend. `householdRuntime` loads on demand and holds only shape helpers: the v1 projection and
patch, the household diff and the zod check of edits. The browser's projection does not decide
the assessment: with partner B it leaves `filingStatus` out, and the CSV export takes the filing
status from the server's assessment of the year.

`POST /api/belgian-tax/compute` exposes the same engine over HTTP. It accepts a
complete v2 household and returns `result` (assessment, partner/activity breakdowns, quotient,
CSSS, totals, and issues) plus `calculation` (the legacy-compatible PIT presentation). This is a
stateless preview: it does not select a live or historical profile, persist edits, create snapshots,
or mark a year filed. Callers must retain the existing frozen-result precedence. The web app
computes every unfrozen figure through it (see below). See [[docs/api/belgian-tax|the API contract]].

`GET /api/belgian-tax/overview` reads a normalized live or historical overview using those same
hydration routines. It preserves frozen PIT and household results verbatim and returns original
settings baselines. A fully frozen filing never calls the current engine. Legacy frozen PIT without
a household breakdown retains its PIT while obtaining that missing breakdown from the engine,
although the web screen shows no household breakdown for such a year. A read does not write an upgrade, create a snapshot, or file a year.
The `year` query accepts any four-digit year; a year outside the storable 1900–2200 snapshot range
gets the year-pinned live estimate, for example for a custom report period.

`GET /api/belgian-tax/dashboard` derives the chart, attribution, frozen scaling and fiscal display
values on the server. The web `/tax` page reads its yearly and monthly charts, recorded portfolio
taxes, recorded income per partner, per-year calculations (trend strip and year comparison) and
deduction suggestions from it through `useTaxOverviewData`. The viewed year's profile stays on the
household store, which the profile dialog edits live. Its figures (masthead, computation flow, PIT
breakdown, current inputs, household breakdown, the two totals and the household step's
assessment) come from `useTaxYearFigures` in `hooks/useBelgianTaxComputation.ts`: the frozen
figures of a frozen year, else `POST /api/belgian-tax/compute` on the year's household, 300 ms
after the last edit. Each household content is its own React Query entry, so a late response for
an older edit never replaces newer figures and superseded requests are aborted; the previous
figures of the same year stay on screen while an edit computes, and a failed computation shows
`tax.page.computeError`. The dashboard reads the stored
household, so `stores/taxPersistence.ts` notifies `onTaxSettingsSaved` listeners after each
acknowledged save and the page refetches; transaction and investment mutations invalidate it
through `invalidateTransactionData` / `invalidateInvestmentData`. `/portfolio/tax` likewise reads
`GET /api/belgian-tax/portfolio-dashboard` through `usePortfolioTaxData`; saving manual
adjustments or classifications refetches it. See [[docs/api/belgian-tax|the API contract]].

Modules are split by concern:

| Module                  | Responsibility                                                                                                                                           |
| ----------------------- | -------------------------------------------------------------------------------------------------------------------------------------------------------- |
| `types.ts`              | `BelgianTaxProfile`, `BelgianTaxCalculation`, region & employment unions                                                                                 |
| `constants.ts`          | Year-keyed `BelgianTaxYearTable` (IY 2024, 2025, 2026) — brackets, caps, rates                                                                           |
| `taxYears.ts`           | Supported income years and the latest default communal surcharges, apart from the tables so the browser can read them; `constants.ts` checks them at load |
| `pit.ts`                | `computeBelgianPIT(profile)` — composes deductions, credits, surcharge                                                                                   |
| `socialSecurity.ts`     | Employee SS + step-function special social security contribution (CSSS)                                                                                  |
| `propertyTax.ts`        | Indexed cadastral × regional rate × centimes additionnels                                                                                                |
| `portfolioTax.ts`       | Pure portfolio-tax estimators (see below)                                                                                                                |
| `costBreakdown.ts`      | Shared transaction tax and fee bucketing for portfolio-tax views                                                                                         |
| `exportTaxYearCsv.ts`   | Pure filed/frozen tax-year CSV serialization                                                                                                             |
| `personPit.ts`          | Per-person building blocks: progressive tax, exemption valuation, forfait per category, reductions, own-home and service-voucher credits, breakdown rows |
| `householdTypes.ts`     | `BelgianTaxHouseholdV2`, activities, relationship events, result and issue types                                                                         |
| `assessment.ts`         | `deriveAssessment` — single / separate / joint per income year (art. 126); `filesJointly` for the server's v1 projection                                |
| `exemptions.ts`         | Dependent supplements and tax-free sum allocation between partners                                                                                       |
| `maritalQuotient.ts`    | Arts 87-88 quotient on professional income, IY 2026 senior cap                                                                                           |
| `household.ts`          | `computeHouseholdTax`, `toBelgianTaxCalculation`                                                                                                         |
| `householdOwnHome.ts`   | Own-home credit of the household: one borrower, or a basket per borrower (ADR-202)                                                                       |
| `householdMigration.ts` | v1 profile ↔ v2 household upgrade, projection and patching; the caller passes the joint-filing check (`filesJointly` on the server, none in the browser)  |
| `settings.ts`           | Shared v1/v2 settings hydration and upgrade decisions                                                                                                    |
| `profileDefaults.ts`    | Shared v1 defaults and meaningful-profile detection                                                                                                      |
| `householdSchema.ts`    | zod schemas for the v2 setting values                                                                                                                    |
| `householdRuntime.ts`   | Frontend only, lazily loaded: v1 projection and patch, household diff, zod check of edits (no tax computation)                                            |
| `forfaitCategory.ts`    | Art. 51 forfait category of an activity kind, without the engine                                                                                         |
| `overview.ts`           | `buildTaxOverview` for `GET /api/belgian-tax/overview` (server and test stubs)                                                                           |
| `index.ts`              | Explicit supported public re-exports; year-table internals stay private                                                                                  |

### `portfolioTax.ts` — Pure Portfolio-Tax Estimators (2026-05-29)

`packages/shared-utils/src/belgianTax/portfolioTax.ts` contains the portfolio-tax computation functions that were previously inlined in `PortfolioTaxPage.tsx`. Extracting them to a pure, side-effect-free module enables independent golden-fixture testing and de-duplication between pages.

**Exported functions:**

| Function                                                                 | Inputs                                                   | Returns                                                                      |
| ------------------------------------------------------------------------ | -------------------------------------------------------- | ---------------------------------------------------------------------------- |
| `recordedTaxesForYear(transactions, year, convert)`                      | Portfolio transactions for a year + `ConvertFn`          | `{ total, byType }` — sum of recorded taxes grouped by tax type              |
| `recordedFeesForYear(transactions, year, convert)`                       | Portfolio transactions for a year + `ConvertFn`          | `{ total, byType }` — sum of recorded fees grouped by fee type               |
| `enrichInvestmentCosts(investments, transactions, year, convert)`        | All investments + transactions + `ConvertFn`             | Per-investment cost summary (taxes, fees, realized gain)                     |
| `computeTobRecorded(transactions, year, convert)`                        | Buy-type transactions + `ConvertFn`                      | Total TOB (transaction tax on securities) recorded from buy taxes            |
| `computeTobAutoEstimate(transactions, classifications, year, convert)`   | Transactions + per-investment ETF metadata + `ConvertFn` | Auto-estimated TOB using rate-banded caps (0.12%/0.35%/1.32%)                |
| `computeTacrEstimate(portfolio, year)`                                   | Portfolio summary + income year                          | TACR (securities-account tax) estimate for accounts ≥ €1M                    |
| `computeRealizedGainSplit(transactions, classifications, year, convert)` | Sell transactions + ETF metadata + `ConvertFn`           | Realized gain split into Reynders and CGT pools                              |
| `computeReyndersEstimate(gainSplit, year)`                               | Output of `computeRealizedGainSplit`                     | Reynders tax estimate at 30% on interest-attributable portion                |
| `computeCgtEstimate(gainSplit, profile, year)`                           | Gain split + Belgian profile + year                      | Arizona CGT (10%) estimate after annual exemption                            |
| `computeDividendWht(transactions, year, convert)`                        | Dividend transactions + `ConvertFn`                      | `{ tracked, whtPaid, reclaimable, netCost }` using Belgian WHT reclaim rules |

**Currency injection:** all functions accept a `ConvertFn = (amount: number, fromCurrency?: string) => number` parameter rather than accessing exchange-rate state directly. This keeps the module dependency-free and fully testable without React context.

**Decimal accumulation:** monetary sums and products inside these functions accumulate via `decimal.ts` internally and return `number`. This eliminates float-accumulation drift across many transactions while leaving the public API type-stable (`number` in, `number` out).

**Server-side use (ADR-217):** the pages no longer call these functions. `buildPortfolioTaxDashboard` (`packages/shared-utils/src/belgianTax/portfolioDashboard.ts`, served by `GET /api/belgian-tax/portfolio-dashboard`) runs the estimators for the Portfolio Tax page, and `buildTaxDashboard` (`apps/node-backend/src/services/tax/dashboardService.ts`, served by `GET /api/belgian-tax/dashboard`) calls `recordedTaxesForYear` for the tax overview.

**Tests:** `packages/shared-utils/tests/belgianTax/portfolioTax.test.ts` — 13 golden-output cases locking all estimators to 8 decimal places. Run by `bun run test:packages` since ADR-217 (previously part of the frontend Vitest suite (94 tax-unit + 88 portfolio-integration tests pass; see [[docs/testing/test-inventory|Test Inventory]]).

The Belgian-tax slice in [[apps/frontend/src/stores/belgianTaxStore.ts]] owns household, snapshot,
audit and viewed-year state; `profile` and `snapshots` are v1 projections of the household (see
[Household taxation](#household-taxation)). It holds no calculation: figures come from the server.
The compatibility provider in [[apps/frontend/src/contexts/BelgianTaxProfileContext.tsx]] hydrates
the slice from `GET /api/belgian-tax/overview` (which runs the v1→v2 upgrade), adopts the
overview's CAS baselines for later saves, writes the v2 keys once when the overview reports a
pending upgrade, and persists edits. Freezing, filing (`persistTaxFiling`), the year CSV and the
PDF report's precomputed PIT and household blocks take the server's figures for the year
(`computeTaxYearResults`, `resolveTaxYearFigures`); stored frozen metadata keeps its shape.
Consumers use narrow selectors. The `lib/belgianTax` barrel exports types, the supported tax
years, the default communal surcharges and the household constants; it re-exports no engine code.

## Sources of truth

Every rule and amount in the reference tables (`getTaxTable(year)`) is traced to a primary source
in [[docs/reference/belgian-tax-rule-matrix]] (one row per rule, per income year 2024-2026), as
decided in [[docs/adr/199-belgian-tax-source-verification|ADR-199]]. The primary sources are:

- FPS Finance _Avis relatif à l'indexation automatique_ for assessment years 2025, 2026 and 2027 (Fisconetplus) — every indexed amount.
- FPS Finance consumer pages on fin.belgium.be (tax rates, marriage and cohabitation, dependents, professional income, dividends, savings, reductions, previous-years amounts).
- The law of 18 December 2025 (indexation freeze, donations 30%, alimony 70/60/50%, domestic-help reduction abolished), the law of 15 July 2026 (PIT reform from AY 2027) and the law of 30 March 1994 (special social security contribution).
- PwC _Worldwide Tax Summaries — Belgium — Individual_ remains a secondary cross-check only; its IY 2025 dividend, savings and life-insurance figures ignore the freeze and are not used.

- For the regional layer (2026-10-11): the regional versions of WIB 92 on Fisconetplus (woonbonus, chèque habitat, service vouchers, property tax), the Vlaamse Codex Fiscaliteit on Justel, the FPS circulars 2026/C/63, 2026/C/18, 2025/C/20, 2026/C/34 and 2026/C/74, the Royal Decree of 19 December 2017 and the special finance law (state/regional factor), and Royal Decree no. 38 with its yearly art. 14 decrees (self-employed contributions).

Rows the matrix marks `unverified` (the communal property-tax centimes) keep their earlier values until their primary page is reached.

[[docs/reference/belgian-tax-scenario-matrix]] lists the end-to-end scenarios that check both
engines against figures worked out by hand from the cited articles and the matrix amounts, each
marked `verified` or `needs_source`.

`SUPPORTED_TAX_YEARS` (sorted numerically) lists the years with a complete table; `LATEST_TAX_YEAR` is the default.

**Exemption-bracket table (May 2026 audit):** IY 2025 boundaries confirmed as 25% (€0–€11,460), 30% (€11,460–€16,320), 40% (€16,320–€27,190), 45% (€27,190–€49,840), 50% (€49,840+). IY 2024 indexed back from IY 2025 by 3.15%; IY 2026 inherits IY 2025 (no forward guidance published).

**Tax table fallback:** The `getTaxTable(year)` function uses a nearest-year fallback:

- Years on or after the latest supported year → use LATEST table.
- Years between EARLIEST and LATEST → use the nearest supported year (no interpolation).
- Years before EARLIEST → use EARLIEST table.

`isApproximatedTaxYear(year)` is `true` for every year without a table of its own, before and after the supported years. The dashboard answer then holds the year whose amounts were used (`tableYear`, for the viewed year and per yearly bar), and the page says "Vision has no tax table for 2027 and uses the amounts of 2026" at the top and below the yearly chart.

New years are added by appending a `BelgianTaxYearTable` entry — no calculator changes required.

---

## Tax Profile

### Data tracked

| Field                                                                              | Description                                                                                                        |
| ---------------------------------------------------------------------------------- | ------------------------------------------------------------------------------------------------------------------ |
| Employment type                                                                    | `employee` / `civil_servant` / `self_employed` / `director` / `retired` / `other`                                  |
| Gross annual income                                                                | Salary / pension / freelance gross                                                                                 |
| Other taxable income                                                               | Rental, additional freelance, etc.                                                                                 |
| Region                                                                             | Flanders / Wallonia / Brussels                                                                                     |
| Communal surcharge %                                                               | Local surcharge on federal PIT                                                                                     |
| Dependent children                                                                 | Total count                                                                                                        |
| Dependent children (disabled)                                                      | Sub-count of disabled children — each counts as TWO per CIR-92 art. 132 4° (optional, clamped to total children)   |
| Other dependents                                                                   | Other persons ten laste / à charge                                                                                 |
| Other dependents (disabled)                                                        | Sub-count of disabled other dependents — each counts as TWO per CIR-92 art. 136 (optional, clamped to total)       |
| Dependents under 3                                                                 | Sub-count of children under 3 (forfeited if childcare reduction claimed per CIR-92 art. 132bis)                    |
| Disability flags                                                                   | Self / spouse — each adds €1,980 to personal exemption                                                             |
| Single-parent flag                                                                 | `isIsolatedParent` adds the single-parent supplement                                                               |
| Cadastral income + additional residences                                           | For property tax estimate                                                                                          |
| Mortgage details                                                                   | Interest, capital repaid, region, start year, primary residence status                                             |
| Taxable income source categories                                                   | Filter for income categories included in tax calculations; used for graph filtering                                |
| Alimony / pension savings / life insurance / donations / childcare / domestic help | With per-item eligibility flags                                                                                    |
| Service vouchers                                                                   | `serviceVoucherSpend` (EUR, optional, takes precedence) or the legacy `serviceVoucherCount`, with eligibility flag |
| Annual dividend income                                                             | Drives WHT reclaim estimate                                                                                        |
| Annual savings interest                                                            | Drives 15% above-exemption tax estimate                                                                            |
| Tax year                                                                           | Income year — selects the corresponding bracket table                                                              |

### Employment type → professional expense forfait

WIB 92 art. 51 (amounts from the FPS Finance indexation notice per assessment year, see [[docs/reference/belgian-tax-rule-matrix]]): employees, civil servants and self-employed **trading profits** (winsten) get the 30% forfait (cap €5,930 IY 2025, €6,070 IY 2026). Remunerated company directors get the 3% forfait (cap €3,130 IY 2025). Self-employed **fees** (baten, liberal professions) get the degressive 28.7% / 10% / 5% / 3% scale with its own cap (€5,210 IY 2025). The optional profile field `selfEmployedIncomeKind` (`profits` by default, `fees`) selects the scale; pensions and other replacement income get no forfait. Per art. 51 al. 1 the percentages apply to the gross income after the employee social-security contribution, so for employees and civil servants the 13.07% / 11.05% contribution comes off before the 30% (this matters below the cap, about €22,700 gross in IY 2025). This is enforced in `computeProfessionalExpenses` in [[packages/shared-utils/src/belgianTax/pit.ts|pit.ts]]. (Until 2026-10-11 the engine gave self-employed taxpayers no forfait at all.)

### Taxable Income Sources

The Tax Profile now includes a step to select which transaction categories are subject to tax. The `taxIncomeCategoryIds: number[]` array is persisted in the profile and used by the **Tax Overview** page to:

1. Filter the monthly and yearly charts to show only income from selected categories.
2. In the **monthly chart**: calculate each month's share of the taxable income of the last 12 calendar months (months without income count as months), then prorate the annual PIT across months by that share (instead of annualizing each month's income in isolation).
3. In the **yearly chart**: thread each year's own bracket table for year-aware PIT recalculation. Every year shown is a whole year: the window starts on 1 January of the viewed year, or of the year 23 months back when that is earlier.
4. Display an **empty-state CTA** when no income sources are configured, prompting the user to select categories.
5. Show a note that names both years for every year without its own tax table.

The selector is a step of `TaxProfileDialog` (step 4 of 6: `Household → Income → Home → Income sources → Deductions → Region`).

---

## Real Estate Tax Fields

Investments of type `real_estate` include Belgian-specific fields:

| Field                 | Type          | Description          |
| --------------------- | ------------- | -------------------- |
| municipality          | VARCHAR(200)  | Belgian municipality |
| cadastral_income      | NUMERIC(12,2) | Kadastraal inkomen   |
| municipality_tax_rate | NUMERIC(8,4)  | Municipal tax rate   |

**Migration:** historical Alembic `0010_investments_municipality_tax_fields.py`, now part of `db/migrations/0001_baseline.sql`

---

## PIT calculation pipeline (`computeBelgianPIT`)

1. Gross = salary + other taxable income.
2. Employee social security: 13.07% (employee) / 11.05% (statutory civil servant: 3.55% health care + 7.5% survivors' pension; 11.07% until 2026-10-11), salary only.
3. Professional expenses: lump-sum forfait (employee / director / self-employed profits or fees, see above) or actual.
4. Deductions from taxable basis: alimony at the art. 104 share for the income year (80% up to 2024, 70% in 2025, 60% in 2026 — law of 18 December 2025). (2026-06-11 correction: union dues now deduct only inside the _actual_ professional-expense method — they are professional expenses, not a separate deduction — and medical expenses no longer deduct at all; Belgian PIT has no general medical deduction. The breakdown also gained a 'Property Tax (estimate)' row so the visible rows reconcile to Net Take-Home.)
5. Personal exemption (`quotité du revenu exempté`): basic + dependents (with disabled count doubling per CIR-92 art. 132 4° / 136) + under-3 (forfeited if childcare claimed per CIR-92 art. 132bis) + other dependents + disability + single-parent supplements; applied at the **lowest brackets first** via a dedicated exemption-bracket rate table (CIR-92 art. 134 §3). The exemption amount is taxed from bracket 1 upward using reduced rates (25% on bracket-1 portion, 30% on bracket-2 overflow, then main rates above), and the result is subtracted from gross PIT and reported as `personalExemptionBenefit`. Disabled dependents count as TWO heads each; `dependentChildrenDisabled` and `dependentOtherPersonsDisabled` are clamped to their respective head counts.
   5b. Marital quotient under `married_joint` (arts 87-88): the spouse's own professional income is taxed in their own name with the basic exemption (art. 126 §1 al. 2, décumul); up to 30% of the household professional income is transferred to the spouse so that own income plus transfer reaches the indexed cap (art. 88), and the transfer is kept only when the two spouses' combined tax is lower than without it (art. 88 al. 2). In the household engine that comparison is made on the final tax (after each partner's reductions, the state/regional factor and the communal surcharge), so a partner's reductions cannot make an automatic transfer costly; the quotient benefit is that saving. Until 2026-10-11 the no-quotient baseline omitted the spouse's own tax.
6. Regional own-home credit (optional): applies to mortgages on the taxpayer's primary residence. The regime is that of the taxpayer's region (`region`, the fiscal domicile on 1 January of the assessment year; special finance law of 16 January 1989 arts 5/1 §2 and 5/5 §4), wherever the home lies; the deprecated `mortgageRegion` is ignored since 2026-10-11 ([[docs/adr/202-belgian-tax-region-and-own-home-baskets|ADR-202]]). The claimant's taxable income before the marital quotient sets the woonbonus marginal rate and the chèque habitat income limits (both engines; in the household engine the claimant is `mortgageCreditPartnerId`). Corrected on 2026-10-11 against the regional WIB 92 texts; amounts are not indexed.
   - **Flemish woonbonus (loans signed before 2020)**, credit = min(interest + capital repaid, base + increases) × rate:
     - _Loans before 2015_ (art. 145/37 §2): base €2,280 at the taxpayer's highest art. 130 rate, minimum 30%.
     - _Loans signed in 2015_ (art. 145/37 §3): base €1,520 at 40%.
     - _2016-2019 "geïntegreerde" woonbonus_ (art. 145/38/2): base €1,520 at 40%.
     - In the first ten taxable periods the base rises by €760, and by a further €80 when the taxpayer had three or more dependent children on 1 January of the year after the loan year, a disabled child counted twice (arts 145/37 §2 al. 3, 145/38/2 §2 al. 3); after year ten neither applies. `computeBelgianPIT` has no input for that date and counts the current dependent children (disabled twice) as a proxy; the household engine uses `home.woonbonusChildrenAtLoanStart` when set (corrected 2026-10-11).
   - **Walloon `chèque habitat` (loans signed 2016-2024)**, art. 145/46ter as coordinated in FPS circular 2026/C/18: €1,520 when the taxable income is at or below the lower limit; €1,520 − 1.275% × (income − lower limit) between the limits; nothing above the upper limit (IY 2024 26,394 / 101,805; IY 2025 27,353 / 105,503; IY 2026 28,024 / 108,093). Plus €125 per dependent child (disabled children count twice) except above the upper limit. Halved from the eleventh taxable period, granted for twenty assessment years at most (art. 145/46quinquies), and never more than the interest and capital paid; the loan age is counted from the income year being computed. Loans signed from 1 January 2025 no longer qualify. The halving for a second home is not modelled.
   - **Brussels & post-2020 Flanders**: Not modeled (regime = 'none', credit = 0).
7. Tax credits ("réductions d'impôt", IY 2025 amounts): pension savings (€1,050 @30% or €1,350 @25%), life insurance (30% of at most 15% of the first €2,040 of net professional income plus 6% of the rest, never more than €2,450, and less the payments that count for the woonbonus of a loan from before 2016; the cap is frozen by the law of 18 December 2025; the deprecated TypeScript engine applies €2,450 to every income), employee group insurance (30%), donations (30% since 2025, 45% in 2024, ≥€40, capped at 10% of the total net income before the alimony deduction and at €408,130; art. 145/33 §1 al. 4, base corrected 2026-10-11 from the taxable income after alimony; under `married_joint` the spouses' combined net income), childcare (45%, €16.90/day cap). The domestic-personnel reduction (art. 145/34) was abolished from income year 2025; the IY 2024 table keeps it (30% of half the wages, at most €8,160). All require an explicit eligibility flag in the profile. Tax credits are clamped so the total cannot reduce federal PIT below zero.
   - **Reduction for pensions** (arts 147-153, added 2026-10-11): for a `retired` profile, a base reduction (IY 2024 €2,151.72, IY 2025 €2,219.27, IY 2026 €2,182.06) and an additional reduction (€444.78 / €457.23 / €467.87), in proportion to net pensions / total net income when other income exists (art. 147 al. 1, 2°). The additional reduction tapers to nothing between the art. 151/1 limits (IY 2025 €19,630-€28,780); the base reduction tapers to one third between the art. 152 limits (IY 2025 €28,780-€57,560) and, from IY 2026, to nothing between €60,260 and €72,310 (art. 151/2). Art. 153 limits it to the share of the tax after the tax-free sum that relates to the pensions. Both engines compute it per spouse (art. 150) on each spouse's taxable income and own tax after the quotient; the pension part of the quotient counts as the receiving spouse's pension (corrected 2026-10-11: `computeBelgianPIT` took the art. 153 limit from the couple's tax). The reduction is charged before the other credits (special finance law art. 5/2 §2, 4°, a), so `pensionReduction` and its breakdown row show the applied amount.
   - **Breakdown rows of the credits** (2026-10-21): the credits charged on the tax appear once, one row per kind (reduction for pensions, service vouchers, "Other tax reductions", own-home credit), and add up to `federalTaxCredits`. Before, a "Tax Credits (reductions)" row repeated the total of the rows above it. When the credits exceed the tax, the rows show the part charged: the reduction for pensions first, then service vouchers, other reductions and the own-home credit (`splitAppliedTaxCredits` in `personPit.ts`; the order only splits the rows, the tax is unchanged). The result fields `ownHomeCredit` and `serviceVoucherCredit` keep the full credit.
   - **Service vouchers** (regional art. 145/21): reduction = rate × min(spend, cap per taxpayer). Flanders 20% up to €1,790 (IY 2024), abolished from IY 2025; Wallonia 30% up to €1,790 / €1,850 / €1,890; Brussels 15% up to €1,790 / €1,850, abolished from IY 2026. The spend is the optional `serviceVoucherSpend` field; when it is absent the legacy `serviceVoucherCount` is converted with the year table's voucher price (€9 or €10). Until 2026-10-11 the engine used voucher counts (€0.90 × 150 in Wallonia, 15% × 172 × €10 in Brussels).
8. **State + regional factor** (the Swift engine applies it after the reduction for pensions and before the other credits, art. 178/1): federal PIT after credits × (reduced state tax 75.043%) × (1 + regional opcentiemen) = 1.0000 for Flanders and Wallonia (33.257%) and 0.9950 for Brussels (32.591%), for IY 2024-2026. Until 2026-10-11 the engine used 0.9951 / 0.9951 / 0.9945, calibrated on a PwC sample whose factor matches Brussels; no Flemish 2% reduction exists in the sources read. The income tax table of the Taxes screen shows what the factor takes off as a "Regional factor" row (since 2026-12-29), so that its rows add up; the special social security contribution, which is in none of its totals, is its last row.
9. Communal surcharge applied to federal PIT after the state + regional factor.
10. Special social security contribution (law of 30 March 1994 arts 106-109): a step function of the household income (€0 up to €18,592.02, then the single or joint scale, cap €731.28). The base (art. 107, 2°) is each member's total net income of WIB 92 arts 7-116, every income category after the alimony deduction, less the art. 34 pensions; under a joint assessment the spouses' bases are summed and the joint scale applies.
11. Property tax (informational, not part of PIT): `nominalCI × indexationCoefficient × regionalBaseRate × (1 + centimes/100)`, summed across main + additional residences. **May 2026 audit:** centimes reductions calibrated to Belgium-wide commune medians (Flanders 1450→1100, Wallonia 4000→3300, Brussels 4500→4200) to align estimates with typical 20–50%-of-indexed-CI range.
12. Investment side calc:
    - `dividendWhtReclaim = min(recordedWHT, min(grossDividendBase, exemption) × WHT_rate)` — Belgian dividend withholding is taken at source; reclaim is capped by both the recorded WHT and the exemption. Gross base = dividend amount + recorded WHT, which handles both net and gross recording conventions. The €833 exemption (IY 2024-2026, frozen by the law of 18 December 2025) applies to the gross base and is reclaimed via the tax return.
    - `savingsInterestTax = max(savingsInterest − €1,020, 0) × 15%` — savings deposit excess (art. 21, 5°; €1,020 for IY 2024-2026).

### Calculation output fields

The `BelgianTaxCalculation` result object includes:

| Field                       | Definition                                                                                                                                   |
| --------------------------- | -------------------------------------------------------------------------------------------------------------------------------------------- |
| `federalPITBeforeExemption` | Federal PIT before personal exemption deduction                                                                                              |
| `personalExemptionBenefit`  | Tax benefit from applying personal exemption via exemption-bracket table                                                                     |
| `federalTaxCredits`         | Total tax credits (pension savings, life insurance, donations, childcare, domestic help, etc.), clamped so sum ≤ `federalPITBeforeExemption` |
| `ownHomeCreditRegime`       | Applicable regime: `'flemish_woonbonus'`, `'walloon_cheque_habitat'`, or `'none'`                                                            |
| `ownHomeCredit`             | Regional own-home credit amount (0 if regime is `'none'`)                                                                                    |
| `pensionReduction`          | Reduction for pensions (arts 147-153), part of `federalTaxCredits`; absent on calculations frozen before 2026-10-11                          |
| `totalPIT`                  | Federal PIT after exemption, credits, and communal surcharge (income tax only)                                                               |
| `totalTaxBurden`            | `totalPIT` + employee SS + special SS + property tax estimate (no double-counting)                                                           |

> **Compatibility cutoff (2026-09-11):** `federalPITTotal` is no longer emitted or accepted in frozen calculations. Migration 0106 removes it only when its numeric value equals `federalPITBeforeExemption`; alias-only, malformed, or divergent stored values stop the migration for operator review. The affected `user_settings` row is included in normal database backups. See [[docs/adr/135-compatibility-cutoff-for-september-retirements|ADR-135]].
>
> **Regression note (2026-04-26):** an earlier implementation added the communal surcharge twice into `totalTaxBurden`. Covered now by [[packages/shared-utils/tests/belgianTax/pit.test.ts|pit.test.ts]].

## Portfolio Tax Page (`/portfolio/tax`)

### Features

- **Tax-adjusted returns**: Portfolio returns adjusted for Belgian tax rates.
- **Inflation-adjusted values**: Real returns using Belgian inflation data.
- **Tax deductions tracking**: Track tax-deductible investment expenses.

### Dividend WHT widget (Belgian rules)

Shows four explicit values for dividend taxation:

| Tile                      | Definition                                                                                                                         |
| ------------------------- | ---------------------------------------------------------------------------------------------------------------------------------- |
| `Dividend income tracked` | Sum of all `dividend` transaction amounts for the tax year                                                                         |
| `WHT paid (gross)`        | Sum of all recorded WHT from `dividend` transactions — actual withheld amount, not estimated                                       |
| `WHT reclaimable`         | `min(recordedWHT, min(grossDividendBase, €833) × 30%)` — available only when every included dividend has a known amount convention |
| `Net WHT cost`            | `max(recordedWHT − reclaimable, 0)` — the unrecoverable portion                                                                    |

Each dividend row explicitly records whether its amount is `gross`, `net`, or `unknown` (ADR-126).
Gross rows contribute `amount`; net rows contribute `amount + recordedWHT`. Existing and
unclassified rows are `unknown`. Recorded amounts and taxes still display, but convention-dependent
reclaim and net-cost estimates are marked incomplete until every included row is classified.

### Cross-Currency Normalization

All monetary displays on the Portfolio Tax page are converted to `appSettings.defaultCurrency` by the server. Since 2026-10-21 recorded taxes, fees, dividends and TOB legs convert at their transaction date's rate (stamped, else stored on or before the date), with the latest stored rate only as a fallback, and realized gains are the viewed tax year's ([[docs/adr/240-portfolio-tax-per-tax-year|ADR-240]]). The yearly cost trend, total realized / unrealized gain, and tax/fee breakdowns now consistently apply the conversion (an earlier path mixed transaction-native currencies into the chart). Since 2026-10-19 an amount without a stored rate is left out rather than added 1:1. The dashboards list its currency in `unconvertedCurrencies` and the affected fields in `incompleteFigures`, and the Tax overview and Portfolio Tax pages show "Incomplete: no exchange rate is stored for …" under their disclaimer.

---

## Belgian Inflation Integration

### Data Sources

| Source            | Priority    | Description                         |
| ----------------- | ----------- | ----------------------------------- |
| **Statbel**       | Primary     | Belgian statistics office           |
| **Eurostat HICP** | Fallback    | Harmonised Index of Consumer Prices |
| **Persisted DB**  | Last resort | Previously fetched data             |

### Storage

Inflation data is persisted to `belgian_inflation_rates` table:

| Column       | Type          | Description            |
| ------------ | ------------- | ---------------------- |
| month_date   | DATE          | First of month         |
| monthly_rate | NUMERIC(10,8) | Monthly inflation rate |
| source       | VARCHAR(50)   | statbel or eurostat    |
| fetched_at   | TIMESTAMPTZ   | Fetch timestamp        |

### Usage

- **Performance calculations**: Real returns = nominal return - inflation
- **Net worth**: Inflation-adjusted portfolio values
- **Monthly compounding**: Rates compounded month-by-month using backend month keys

### API

| Method | Path                                     | Description                        |
| ------ | ---------------------------------------- | ---------------------------------- |
| GET    | `/api/info/inflation-rates`              | Get inflation rates                |
| GET    | `/api/info/inflation-rates?db_only=true` | Get from DB only (no remote fetch) |
| POST   | `/api/info/inflation-rates/refresh`      | Refresh from remote sources        |

**Migration:** historical Alembic `0023_portfolio_performance_snapshots.py`, now part of `db/migrations/0001_baseline.sql`

---

## Suggested Deductions

The tax overview page includes a `SuggestedDeductionsCard` component that suggests common Belgian tax deductions:

- Mortgage interest
- Pension savings
- Service vouchers
- Donations

## Household taxation

> [!info] Phase C1 (2026-10-11, [[docs/adr/200-belgian-tax-household-model|ADR-200]])
> The server computes the live tax from the household (ADR-217), and the tax profile sheet edits
> the household directly (see [[#Household editor and breakdown]]). The partner-to-account-owner
> link and exports follow in phase C2.

A household (`BelgianTaxHouseholdV2`) has one or two partners. Each partner has income
activities (employee, civil servant, director, self-employed profits or fees, helping spouse,
pension, other professional income, or an already-net amount), an expense choice per art. 51
forfait category, personal deductions and reductions. Relationship events (marriage, legal
cohabitation and its end, factual cohabitation, factual separation, divorce, death) are dated.

`computeHouseholdTax(household)` runs this pipeline; each step has a row in the
[[docs/reference/belgian-tax-rule-matrix|rule matrix]]:

1. **Assessment** (`deriveAssessment`, art. 126): one partner → single; no marriage or legal
   cohabitation → separate; the year of the marriage or declaration → separate, unless legal
   cohabitants marry (joint); the year of divorce or end of legal cohabitation → separate; the
   year of a factual separation → joint, later years separate; the year of a death → separate
   unless the survivor elects joint (art. 126 §3), later years → the survivor alone;
   treaty-exempt professional income above the threshold → separate.
2. **Activities**: 13.07% employee and 11.05% civil-servant contributions per activity;
   self-employed contributions entered for director, profits, fees and helping-spouse activities are
   deducted before the forfait (art. 52, 7°). The engine deducts the amount entered
   (`socialContributionsPaid`): the tax profile shows "Social contributions paid" for these kinds
   and clears it when the activity gets another kind. The amount is part of the total tax burden
   (`selfEmployedContributions`), so it is not counted as take-home. An empty field deducts nothing;
   `estimateSelfEmployedContributions(netProfessionalIncome, table)` estimates the RSVZ
   main-occupation contributions (20.50% up to the first threshold on at least the minimum income,
   14.16% up to the second, per-year thresholds in `selfEmployedContributions`) and is not used by
   the engine or the profile.
3. **Forfait per category and partner** (art. 51 al. 3): two part-time jobs share one capped
   forfait; trading profits form their own category (open item); helping spouses get 5%.
   Union dues count only inside an actual remuneration claim. A category never goes below 0.
4. **Alimony** at the year's deductible share, charged on the payer first and, under a joint
   assessment, on the other spouse for the balance (art. 105, 3°).
5. **Marital quotient** (joint only) on net professional income; the lower earner is topped up to
   30% of the total, capped (12,790 in IY 2026 when both spouses are 66 or older).
6. **Tax-free sum** per partner: basic amount and own disability supplement; dependent
   supplements to the higher taxable income under a joint assessment (to the claimant
   otherwise); the unused balance of one spouse moves to the other (art. 134).
7. **Tax per partner**, then reductions capped at that partner's tax, regional factor and
   communal surcharge. The reduction for pensions is computed per spouse (art. 150) on the
   partner's own pensions and net income, against the partner's taxable income and tax after the
   quotient. The quotient keeps the nature of the income it comes from (Com.IB 87/22-23; FPS
   circular AAFisc 40/2011): the receiving spouse has pensions pro rata and the transferring
   spouse's pensions are measured after the transfer (scenario JP-02). The pension type of each
   `pension` activity (`pensionKind`, the sub-line of box V, A.1 of the tax return: statutory
   pension from the legal pension age, codes 1228 and 1314; survivor's pension or transition
   allowance, 1229 and 1315; other, 1211 and 1316) decides the art. 147 al. 1, 2°, b-c
   exclusion. Separately taxed arrears (1230, 1231, 1212) are outside the engine's jointly
   taxable model. Activity income is, per art. 147 al. 2 and AAFisc 40/2011 no. 20, the
   professional income less pensions, rents and allowances in their place (art. 23 §1 5°) and
   less compensations for a temporary loss of income; the engine takes the net professional
   income less the net income of the `pension` activities, so replacement income (sickness,
   invalidity, unemployment) must be recorded as a `pension` activity. Income recorded as
   `other_professional` or `net_professional_amount` counts as activity income
   (`pension_exclusion_other_income_counted_as_activity`, info, when an exclusion applies). The
   activity income leaves the proportion in full with a survivor's pension or a gross statutory
   pension up to the lower limit (IY 2025 €19,630), in part ((upper − pension) / €9,160, the al. 3
   difference as the FPS notice publishes it; upper − lower would be €9,150) up to the upper
   limit (€28,780), and not above it. The art. 153 limit keeps the total net income. Under the
   quotient the receiving spouse also leaves out the transferor's activity income contained in
   the quotient (FPS circular AAFisc 40/2011 no. 19); for a transferor with a partial exclusion
   the engine carries the fraction over pro rata, an interpretation flagged
   `pension_quotient_partial_exclusion_unverified` (needs_source; scenarios SC-22, SC-24 to
   SC-28, JP-03, JP-04;
   [[docs/adr/203-belgian-tax-pension-type-activity-income|ADR-203]]). Gifts are pooled under a joint assessment, capped once at 10% of the spouses'
   combined net income, and apportioned on each spouse's taxed income (art. 145/33 §1 al. 5;
   `donation_joint_ceiling_unverified` when a per-spouse ceiling would give less). Childcare
   and domestic staff are split the same way (arts 145/34, 145/35); other reductions stay with the
   payer. A refundable credit for dependent children (art. 134 §3, at most €550 a child) pays back
   the tax on the child supplements that the income tax cannot absorb: `refundableChildCredit`
   lowers `totalTaxBurden`, not `totalPIT`.
8. **CSSS**: the base per partner is the total net income after the alimony deduction (allocated
   by art. 105, 3° under a joint assessment) less pensions (law of 30 March 1994 art. 107, 2°).
   Under a joint assessment the joint scale applies to the sum; otherwise the single scale per
   partner who is an employee.
9. Property tax for the home and the investment side calculation per partner.

The own-home credit goes to `mortgageCreditPartnerId`, unless both partners borrowed:
`home.mortgageSharePartnerB` (0-100, partner B's share of the payments, in Wallonia B's
ownership share) strictly between 0 and 100 gives each partner a basket of their own
(`householdOwnHome.ts`, [[docs/adr/202-belgian-tax-region-and-own-home-baskets|ADR-202]];
scenarios RG-16 to RG-18, RG-20). Under a joint assessment the woonbonus payments are divided
freely within the two caps: first where each spouse's tax can absorb the credit (higher rate
first; at equal rates each keeps their own payments and only what their tax cannot use moves),
then up to the caps; credit that is still lost raises `joint_reduction_allocation_unverified`.
The chèque habitat €125 per child goes to the borrower with the most room
under their payments cap. Outside a joint assessment each borrower claims their own share. The
regime follows `household.region`; a different stored `home.mortgageRegion` raises
`mortgage_region_not_used` (info, scenario RG-19). The chèque habitat €125 per child counts
this year's children under a joint assessment; otherwise only when that partner is also the
dependants' claimant (corrected 2026-10-11, scenario RG-12). The woonbonus €80 follows
`home.woonbonusChildrenAtLoanStart` (scenarios RG-05, RG-13); when it is absent, this year's
children stand in under the same claimant rule and the engine raises
`woonbonus_children_at_loan_start_missing` (info) while the €760 period runs (scenario RG-15).

The result lists per-partner and per-activity figures, the assessment decision with its legal
basis, totals and `issues`. An issue with severity `needs_source` marks a stated default that has
no verified source yet; each one is an open item in the matrix.

`toBelgianTaxCalculation(result, household)` returns the v1 `BelgianTaxCalculation` shape with
the same breakdown rows: income lines cover partners whose income is itemised, tax lines are
household totals. For one partner with one activity it equals `computeBelgianPIT`. A
`married_joint` v1 profile can differ after the upgrade where the household engine applies a rule
the v1 engine omits (the spouse's own exemption, disability and reductions, the art. 134 balance
transfer, the quotient on professional income only); the list is in
`packages/shared-utils/tests/belgianTax/householdParity.ts`.

### Storage and upgrade

The household is stored under `belgian_tax_household_v2`, snapshots under
`belgian_tax_household_snapshots_v2`, whose year keys must equal the stored household's
`taxYear` (see [[docs/api/settings|Settings API]]). `GET /api/belgian-tax/overview` upgrades
v1 data automatically on first load with `upgradeProfileV1ToHousehold` and
`upgradeSnapshotsV1ToV2` (deterministic and idempotent; no confirmation step). The v1 fields map
to partner A and activity `act_A_1`; a `married_joint` profile adds partner B with a
`net_professional_amount` activity `act_B_1` and is assumed joint until relationship dates are
entered. Spouse fields on a single profile and unknown keys are kept under
`migratedFrom.unmappedFields`. `projectHouseholdToProfileV1` and
`applyProfileV1PatchToHousehold` serve v1-shaped editors during the transition. With partner B,
the projection's `filingStatus` comes from the caller's joint-filing check (`filesJointly` on the
server); the browser passes none and gets no `filingStatus` (ADR-217). The projection
reports `isSpouseDisabled: false` when there is no partner B (the household engine grants no
spouse supplement then, and no step could clear the flag); removing partner B also drops a
migrated `isSpouseDisabled` entry. Frozen
snapshot meta may carry `frozenHouseholdResult`.

**Load (phase B2).** `BelgianTaxProfileProvider` loads `lib/belgianTax/householdRuntime.ts` with a
dynamic import, so its zod schemas stay out of the boot bundle, and in parallel reads
`GET /api/belgian-tax/overview`. The server resolves the stored values with `loadHouseholdSettings`
(`packages/shared-utils/src/belgianTax/overview.ts`):

- A v2 value that passes `parseHouseholdV2` / `parseHouseholdSnapshotsV2` is used as stored and
  never rewritten on load.
- An absent v2 key is upgraded from the matching v1 key (or built from the v1 defaults when the
  v1 key is absent too). The v1 settings schema accepts `null` fields, so the upgrade treats
  `null` as absent and fills the v1 defaults into the live profile and into each v1 snapshot
  (a v1 snapshot without `region` takes the default region). When the v1 key exists, the
  overview reports a pending upgrade and the provider writes the upgraded v2 value immediately,
  but only if it passes `parseHouseholdV2` / `parseHouseholdSnapshotsV2`; otherwise it stays in
  memory unsaved and the overview returns a warning that the provider logs, because the settings
  API would reject that write and every later save of the key.
- An invalid v2 value produces an overview warning (logged by the provider) and falls back to the
  v1 upgrade or the defaults; it is not overwritten until the user edits. The store sets
  `storedHouseholdUnreadable`, and the tax overview's disclaimer banner then says that the saved
  household could not be read and that the next change replaces it.

`loadHouseholdRuntime` retries the dynamic import once. When the retry or the overview request
fails, the store sets `householdLoadFailed` and clears `isLoading`: the tax overview shows an
error instead of its content, no Belgian-tax setting is written for the rest of the session, and
the deduction candidates card disables its confirm action (edits are no-ops while `household` is
`null`).

The v1 keys are kept but no longer written: no backend code reads `belgian_tax_profile` or
`belgian_tax_profile_snapshots_v1` (reports receive the projected profile in the request body).

**Store.** `household` and `householdSnapshots` are the source of truth. The store holds no
calculation (ADR-217): `hydratedComputation` keeps the overview's figures for the household they
were computed for, and every other figure comes from the server through
`POST /api/belgian-tax/compute` (`computeTaxYearResults`, `resolveTaxYearFigures`, and the
`useHouseholdComputation` / `useTaxYearFigures` hooks). `profile`, `snapshots` and
`profileForYear` are `projectProfileV1` projections (filled with the v1 defaults), and
`updateProfile` / `updateSnapshot` apply their v1 patches with `applyProfileV1PatchToHousehold`.
Freezing and filing store the server's `frozenHouseholdResult` next to `frozenCalculation`;
unfreezing clears both. A `'patched'` audit entry records the v1 `changes` and the top-level
`householdChanges`.

`updateHousehold(update)` and `updateHouseholdSnapshot(year, update)` take a shallow patch or an
updater returning the next household. The lazily loaded runtime applies it
(`applyHouseholdUpdate`) and rejects a result that fails `parseHouseholdV2`, so an invalid edit
never reaches the store or the settings API. A live edit updates the projection and archives
the previous year when the income year advances, like `updateProfile`;
live edits add no audit entry. A snapshot edit stays on its year and appends a `'patched'`
entry with only `householdChanges`, which the history dialog summarises.
`resolveTaxYearFigures(state, year)` returns the figures shown for a year: the frozen ones, or
the server's computation of that year's household.

**Issues.** Each `HouseholdTaxIssueCode` and severity has an EN/NL string under
`tax.household.issue.*`. The tax overview lists the live year's issues, one line per code, in its
disclaimer banner.

**Demo.** The native Demo seeds `belgian_tax_household_v2` (partner A with the v1 figures, partner
B with an employee job of 22,000 gross, a marriage before the income year) next to the v1 row,
whose figures equal the household's v1 projection.

### Household editor and breakdown

The tax profile sheet ([[docs/components/form-dialogs#TaxProfileDialog]]) edits the household:

- **Household** step: the assessment `deriveAssessment` gives for the income year (single,
  separate or joint) with its reason and article, read only; an "I have a partner" switch that
  adds partner B (one employee activity) or removes B with every reference to B (events naming
  B, B as claimant, the death-year election, the legacy joint assumption); relationship events
  (kind and date, the deceased partner for a death; a new event is a marriage on 1 January of
  the year before the income year, so a migrated joint household stays joint until the user
  enters the actual date); the death-year election when the year is
  electable; who claims the dependants and the own-home credit; with partner B, B's share of
  the home loan (`home.mortgageSharePartnerB`, empty for one borrower).
- **Income** step, per partner: activities (kind, gross amount or the net amount of a
  `net_professional_amount`, the pension type of a `pension` activity as on box V of the
  return or "Not entered", optional start and end dates; the pension type is dropped when the
  kind changes), the expense method per forfait
  category with the actual amount, other taxable income, alimony, union dues, birth year and
  disability. Activity ids follow `act_<partner>_<n>`; an expense choice is dropped when no
  activity uses its category any more. A one-partner household with one activity round-trips
  unchanged, and editing its amount gives the same household as the v1 gross-income patch.
- **Home** step: the v1 home fields except the mortgage region (ADR-202: the household region
  decides the regime; saving the step drops a stored `home.mortgageRegion`, and a v1-shaped edit
  through the projection drops `mortgageRegion` too, so `mortgage_region_not_used` clears after
  one edit), plus `home.firstQualifyingYear` for a Walloon loan and
  `home.woonbonusChildrenAtLoanStart` for a Flemish loan signed before 2020.
- **Deductions** step: dependants for the household and, per partner, the reductions of the v1
  sheet plus `serviceVoucherSpend` and the isolated-parent request.

The v1 employment-type step is replaced by the activity kind; the spouse disability switch of
the v1 sheet becomes partner B's disability switch.

`home.firstQualifyingYear` (optional, an income year) is the first taxable period in which the
Walloon chèque habitat was claimed. When set, `computeOwnHomeCredit` counts the halving from the
eleventh period and the twenty-period limit (art. 145/46quinquies) from it and grants nothing
for an earlier year; otherwise the loan year stays the proxy. It has no v1 source and is not
projected to the v1 profile, so `computeBelgianPIT` keeps the proxy. Limitation: the household
has one `firstQualifyingYear` for both chèque-habitat borrowers, while the twenty periods run per
taxpayer; a co-borrower who first claimed in another year cannot be entered (no model change
planned yet).

`home.woonbonusChildrenAtLoanStart` (optional, a non-negative integer) is the number of dependent
children of the borrower on 1 January of the year after the loan year, a disabled child counted
twice (Flemish arts 145/37 §2 al. 3 and 145/38/2 §2 al. 3). Three or more add the woonbonus €80
during the first ten periods. Without it the engine counts this year's dependent children of the
claimant (disabled twice) and raises `woonbonus_children_at_loan_start_missing` (info). The v1
upgrade leaves it undefined and it is not projected to the v1 profile, so a one-partner household
without it equals `computeBelgianPIT`.

The tax overview shows a **Per-partner breakdown** card (widget `householdBreakdown`) for a
year with two assessed partners: taxable income, tax-free sum charged (`exemption.applied`,
after the art. 134 transfer and capped at the partner's taxable income), tax after the tax-free
sum, the reduction for pensions (only when a partner has one), the other reductions charged,
the regional factor and communal surcharge (final tax − (tax after the
tax-free sum − reductions)) and final tax for each partner and the household, so each column
adds up; then the assessment mode and, under a joint assessment, the marital
quotient transfer and saving. A one-partner household shows no card.

### Partner attribution

Figures derived from transactions are attributed to partners by account owner
([[docs/adr/201-belgian-tax-partner-account-mapping|ADR-201]], superseding ADR-200 §7 for the
mapping): `me` is partner A, `partner` is partner B and `joint` accounts are split 50/50. A
transaction without an account counts as `me`. The mapping is fixed in
`lib/belgianTax/partnerAttribution.ts`; the backend reports amounts per owner
(`incomeByOwner` on category-pivot cells, `byOwner` on deduction candidates). Partner B's share
is rounded to cents and partner A receives the rest, so the shares add up to the total.

With partner B in the year's household:

- **Recorded income.** When some of the income recorded in the selected income categories is
  on a `partner` or `joint` account in the estimated period (the bar's year, or the reserve's
  window), the yearly chart and the monthly reserve tax each partner on their share of it,
  including a share of 0. A partner's share replaces the income of all their activities, in
  proportion to the entered amounts: a second job or a side business is part of the recorded
  income, not on top of it. Without such income, A receives the whole
  recorded income and B keeps the entered gross, so users who do not set account owners are
  unaffected. When B has no activity with a gross figure (for example a migrated spouse with
  only a net amount), the whole recorded income stays on A, as before.
- **Recorded vs entered.** The per-partner breakdown card adds a table with each partner's
  entered gross income and the income recorded in transactions. Bank credits are usually net
  pay, so there is no action that copies recorded income into an activity.
- **Deduction candidates.** Each group shows every partner's share and current value. Confirm
  sets each partner's field to their share, including 0 (SET semantics), so an amount that moved
  to the other partner's account is not counted twice; the eligibility flag is set only for a
  positive share. Partner fields (alimony, union dues) are written on the partner, reductions in
  `reductions`, and the home's mortgage interest receives the whole total.

A one-partner household attributes everything to partner A, so its recorded figures, actions and
exports are unchanged. Changing an account's owner clears the statistics cache, and the
frontend refetches the aggregations and deduction candidates.

## Limitations / not modeled

- Brussels stamp-duty rebate (one-time, not annual).
- Flemish post-2020 mortgages (no successor regime — capital owners only).
- Walloon chèque habitat: the halving when the taxpayer acquires a second home. With two borrowers the household engine places the per-child increase where it fits under a joint assessment; with one borrower the whole credit goes to `mortgageCreditPartnerId`.
- Reduction for pensions: only the pension part of art. 147 (no unemployment, sickness or other replacement income, no art. 154); the art. 147 al. 1, 2°, b-c exclusion of activity income is applied only in the household engine and only when the pension type is entered; without it (and without a survivor's pension, which decides the exclusion in full) the plain proportion applies and the engine raises `pension_reduction_activity_income_not_excluded` (warning, also for a spouse who receives pensions through the quotient). Other replacement income recorded as a `pension` activity is treated as pensions for the reduction (its own reductions, art. 147 al. 1, 3°-10°, are not modelled) and stays out of the activity income. Separately taxed pension arrears are not modelled. The v1 profile has no pension type. Bridging-pension supplements (AAFisc 40/2011 nos 17 c-d, 19 b-d) are not modelled.
- Co-parenting (art. 132bis): the household has one claimant for all dependants.
- Foreign tax credit on foreign dividends (DBI-RDT regime).
- Speculative capital gains (article 90, 1°).
- Securities account tax (TACR) for accounts ≥ €1M — values exposed in `BelgianTaxYearTable.securitiesAccountTaxRate` for future UI use.
- The extra supplement for a single parent on a low income with no other adult in the home, and its refundable credit: only the base €1,980 isolated-parent supplement is applied; the income-tested extra is not modeled.
- Reynders on mixed funds (post-ADR-057): the interest-attributable share is now configurable per investment via `reyndersInterestPortion` (range 0–1, default 1.0). For pure accumulating bond funds the default 100% portion matches reality; mixed funds need a manual lower value. The non-interest remainder routes to the 10% CGT pool from IY 2026 onwards.
- Capital gains tax (IY 2026, law of 6 April 2026, numac 2026002780; FPS circular 2026/C/74): the rate (10%) and the exemption of €10,000 **per taxpayer** (€20,000 for two spouses) are modeled. The tax applies to gains realized from **1 January 2026** (broker withholding starts 1 June 2026 but the full year is in scope). **Not** modeled: (a) the **31 Dec 2025 step-up basis** that shields pre-2026 historical gains — the calculator uses `realizedGain` against the original cost basis; (b) the per-taxpayer **carry-forward** of art. 96/2, 3° (an extra slice of base €480, set at €1,000 for AY 2028, per year without realised gains; at most base €2,426 used per period — there is no €20,000 carry-forward); (c) the **33% rate** on gains realized outside normal-management private estate; (d) direct-bond capital gains pre-2026 (correctly exempt under normal management — only the IY 2026+ inclusion is modeled, see ADR-057).

---

## Historical Year Viewer (ADR-058)

The Belgian Tax Overview and Portfolio Tax pages share a year switcher that lets the user view past income years without disturbing the live profile.

### Storage

- `belgian_tax_household_v2` — live, active household (always represents the user's current income year). Until phase B2 this was `belgian_tax_profile`, which is now only read once for the upgrade (see [Storage and upgrade](#storage-and-upgrade)).
- Year rollover (2026-11-05): after hydration the provider calls `_advanceLiveYear(current calendar year)`. When the live household is older, its year is archived as a snapshot (when none exists) and the live household becomes the saved snapshot of the current year, or the old live household moved to it; the viewed year follows and the change is saved like a live edit. It never moves the live year backwards and skips a failed or unreadable load. Until then nothing advanced the live year, so in 2026 the page still opened on 2025 and showed 2026 as a saved historical profile. The Swift app checks on every visit of a tax page whether a new Gregorian year began (2026-12-25), also while it stays open, and shows the reason when the move fails.
- `belgian_tax_household_snapshots_v2` — JSONB `Record<incomeYear, BelgianTaxHouseholdV2>` of frozen snapshots (formerly `belgian_tax_profile_snapshots_v1`). Created automatically when the live household's `taxYear` advances; can also be seeded retroactively for years that show up in the year list only because of transaction data.

### Store and compatibility hook surface

| Member                         | Purpose                                                                                     |
| ------------------------------ | ------------------------------------------------------------------------------------------- |
| `viewedYear` / `setViewedYear` | Transient UI year. Defaults to the live profile's `taxYear`; never persisted.               |
| `snapshots`                    | v1 projection of `householdSnapshots` (loaded from preload).                                |
| `profileForYear(y)`            | Returns snapshot when present, else live profile with `taxYear` overridden (estimate mode). |
| `useTaxYearFigures(y)`         | Hook, not a store member: frozen figures, else the server's compute result (ADR-217).       |
| `snapshotExistsForYear(y)`     | Boolean.                                                                                    |
| `createSnapshotFromLive(y)`    | Seeds `snapshots[y]` from the live profile (no-op if one already exists).                   |
| `updateSnapshot(y, updates)`   | Patches a snapshot; strips `taxYear` from patches so the year stays pinned.                 |
| `isViewingHistorical`          | `viewedYear !== profile.taxYear`.                                                           |

### Year list (`useAvailableTaxYears`)

Sorted descending union of:

- the live year (always flagged `isCurrent`),
- snapshot years (`hasSnapshot: true`),
- years with portfolio transactions carrying `taxes`/`fees` (or `type === 'tax' | 'fee'`),
- years with transactions in user-configured taxable-income categories.

Each entry exposes `{ year, isCurrent, hasSnapshot, hasTransactions }` for the switcher chips.
`TaxYearSwitcher` still derives this list in the browser. `MultiYearTrendStrip` and
`YearComparisonCard` on `/tax` use the server dashboard's `yearCalculations`, which apply the same
union and carry each year's frozen-first calculation.

### UI surfaces

- `TaxYearSwitcher` — dropdown trigger replacing the static "Tax year" badge on both `/tax` and `/portfolio/tax`. Each item shows a chip: **Current**, **Saved**, or **Data only**. Compact filed/frozen markers in this switcher and the comparison surfaces share `TaxYearStatusIcon`, with filed status taking precedence. A footer action "Create profile for {year}" appears when the viewed year is historical and has no snapshot yet.
- `HistoricalYearBanner` — shown above the page body when `isViewingHistorical` (via `HistoricalYearBannerSection`, still the composition used by `/portfolio/tax`). Two modes: `snapshot` (reconstructed from the saved profile) and `estimate` (live profile applied to that year's tax tables); the estimate mode exposes a primary CTA to seed the snapshot. On `/tax` this banner is no longer a separate element — `TaxFilingMasthead` renders the same modes and actions inline (see below).
- `TaxProfileDialog` is a right-hand `Sheet` with a segmented step picker (see [[docs/components/form-dialogs#TaxProfileDialog]]) and accepts an optional `targetYear` prop. When that year has a snapshot, the dialog reads/writes the snapshot and renders an amber warning banner; the snapshot's `taxYear` is locked. A past year without a snapshot is estimated from the live profile: in the Swift app the editor then edits the live year, follows that year's filing lock and says so, with the way to create a profile for the past year (2026-12-25). The form checks the storage limits itself (municipal surcharge 0 to 9 percent, amounts from zero) and can be closed without saving when a save is refused.

### Overview-page composition — filing-year masthead + computation flow (Aug 2026)

`/tax` is composed as the document it models — a Belgian assessment notice (_aanslagbiljet_) — rather than as a generic KPI dashboard:

- **`TaxFilingMasthead`** (`features/tax/TaxFilingMasthead.tsx`) is the page's document head. It states the income year once, large (Fraunces, `glass-elevated` per ADR-105), with the filing status beside it (`live` / `estimate` / `snapshot` / `frozen` / `filed`, resolved by the same `resolveHistoricalBannerMode`), the region and marginal rate as meta, and the **effective burden as the single hero figure**. It absorbs the three outline badges the page used to render (`tax.overview.badge.*`, removed) and, on historical years, the `HistoricalYearBanner` text plus its "Create profile for {year}" / "Back to {year}" actions. `TaxYearSwitcher` and `YearActionsMenu` live in the page header above it.
- **`TaxComputationFlow`** (`features/tax/TaxComputationFlow.tsx`) replaces the seven same-weight stat tiles (`TaxOverviewSummaryCards`, removed) with one connected downward ledger: gross income → deductions → taxable income → federal PIT after reductions → municipal surcharge → total PIT → social security & property tax → total burden → net take-home, closed by a "beyond personal income tax" coda (portfolio taxes, total incl. portfolio, total incl. property estimate). Signed operation rows only restate relations `computeBelgianPIT` holds exactly; the bracket/exemption step is prose, because the regional autonomy factor makes it not a plain subtraction — `PitBreakdownCard` itemises it directly below.

Both components are pure presentation over `useTaxOverviewData`'s output: every figure is a pass-through read of `BelgianTaxCalculation`, and no value changed with the recomposition. The `summaryCards` widget id is unchanged (persisted visibility survives); only its label moved to "Computation Flow".

### URL State (year param, Aug 2026)

[[docs/components/hooks#usetaxyearparam-aug-2026|useTaxYearParam]] is mounted on both `TaxOverviewPage` and `PortfolioTaxPage` and mirrors `viewedYear` into `?year=`, replacing the previous behavior where reloading either route while viewing a historical year silently snapped back to the live year (easy to miss behind `HistoricalYearBanner`, and the figures differ). On mount, an incoming `?year=` is adopted into `viewedYear` when it has a stored snapshot or falls within ±30 years of the live year; otherwise it falls back to the live year. This makes "taxes 2023" shareable/bookmarkable across both tax routes.

### Page integration notes

- The yearly chart's `pitForGross` resolves each bar's base profile via `profileForYear(y.year)` so historical bars use the snapshot's inputs when available.
- The monthly tax-reserve chart is scoped to months _within_ the viewed year when historical; otherwise it keeps the trailing-12-month behavior.
- Both pages keep a `liveProfile` alias for the empty-state / "is the user set up at all" guard so historical viewing never re-triggers the setup wizard.

### Known limits

- **Engine drift.** When no calculation is frozen for a year (see ADR-059), past displayed numbers reflect today's `computeBelgianPIT` — engine bug fixes propagate retroactively. Freezing or filing a year captures the calculation verbatim and blocks drift for that year.
- **Exchange rates.** The tax report (`dataFetcherTax.ts`) converts foreign-currency tax, fee, and dividend amounts at the exchange rate **on each transaction's date** (point-in-time), not today's rate — matching the Belgian rules for the TOB ("ECB rate of the day the transaction took place") and for foreign movable income (taxable at its date of collection). See ADR-085. The frontend tax-overview's live portfolio figures still display at current rates (a current-value concern, not the tax computation).
- **Soft lock.** Past snapshots remain editable behind a warning banner; filing upgrades the warning to an explicit "Amend this filed year" confirmation (ADR-059) but does not hard-freeze.

## Historical Year Extensions (ADR-059)

Layered on top of ADR-058. Adds engine-drift protection, a filed soft-lock, an audit log, multi-year comparison, a trend strip, and a CSV export.

### Storage

- `belgian_tax_profile_snapshot_meta_v1` — JSONB sparse `Record<incomeYear, BelgianTaxProfileSnapshotMeta>` sidecar. Meta entries are created lazily on first freeze / file / amendment; years without meta behave exactly as in ADR-058.

```ts
type BelgianTaxProfileSnapshotMeta = {
  frozenCalculation?: BelgianTaxCalculation; // "as-filed" calc, byte-stable
  frozenHouseholdResult?: HouseholdTaxResult; // household result frozen with it (ADR-200)
  filing?: { filedAt: string; reference?: string }; // present iff year is filed
  history?: SnapshotAuditEntry[]; // append-only, bounded
};
```

### Store and compatibility hook additions

| Member                                              | Purpose                                                                                                                    |
| --------------------------------------------------- | -------------------------------------------------------------------------------------------------------------------------- |
| `snapshotMetas`                                     | Sparse per-year meta map.                                                                                                  |
| `metaForYear(y)`                                    | Returns the meta entry or `null`.                                                                                          |
| `isYearFiled(y)`                                    | Boolean — true iff `meta.filing` is set.                                                                                   |
| `getFrozenCalculation(y)`                           | Returns `meta.frozenCalculation` or `null`.                                                                                |
| `displayCalculationForYear(y)`                      | Frozen calc when present, else `calculationForYear(y)`. Use this on read sites.                                            |
| `getSnapshotHistory(y)`                             | Audit log entries (newest last).                                                                                           |
| `freezeCalculation(y)` / `unfreezeCalculation(y)`   | Capture / clear the as-filed calc.                                                                                         |
| `markYearAsFiled(y, ref?)` / `unmarkYearAsFiled(y)` | Toggle the filing record. Filing implies freezing (preserves an existing frozen calc); unfiling preserves the frozen calc. |

`createSnapshotFromLive` and `updateSnapshot` now also append `'created'` / `'patched'` entries to the meta history. Patches store only the diff (capped at 200 entries per year).

### Atomic persistence and filing confirmation

The provider schedules profile, year snapshots and snapshot metadata as one debounced
`PUT /api/settings` write. The module-owned timer survives route unmounts. The grouped save
shares per-key queues and compare-and-swap baselines with ordinary settings saves, and advances
baselines only after acknowledgment. A conflict or failed write requires reloading before
saving again; a background read never silently authorizes overwriting newer data.

`MarkAsFiledDialog` prepares the snapshot and frozen calculation, then awaits this atomic save
before publishing Filed to the store or closing. While saving, confirmation and dismissal are
disabled. A failure keeps the dialog open and the year unfiled, with an error message. Other
profile edits retain the normal grouped debounce. No tax calculation or filing eligibility rule
changes as part of this persistence correction.
Acknowledgment merges only the confirmed year's snapshot and metadata into the latest local
state. Live-profile edits and changes to other years made during the request remain available
and are included in the next grouped save. The filed year retains its confirmation-time inputs.

### UI surfaces

- **`MultiYearTrendStrip`** — compact clickable year tiles (ghost `Button`s with `aria-pressed`) in the page header showing PIT, effective rate, and a normalized bar from the dashboard's `yearCalculations`. Clicking switches `viewedYear`.
- **`YearComparisonCard`** — side-by-side delta table comparing the viewed year against another year (picker; defaults to the immediately preceding tracked year). Surfaces gross income, total PIT, effective rate, net take-home.
- **`YearActionsMenu`** — visible Mark as filed (or Filed) and Export CSV buttons next to `TaxYearSwitcher`, plus the ••• menu for freeze/unfreeze, unmark filed and history. Pages pass their own items through `pageItems`: `/tax` adds Export PDF… and Customize…; `/portfolio/tax` adds Set up / Edit tax profile… and Customize…. On `/tax` the primary header button is _Set up tax profile_ or _Edit tax profile_; if the overview query errors, the header renders without these actions ([[docs/adr/187-completeness-sweep|ADR-187]]).
- **`MarkAsFiledDialog`** — records an optional filing reference after confirmation. This records a filing in Vision; it does not submit a declaration to a tax authority. The household must be loaded and prepared for the selected year; otherwise the dialog explains the prerequisite and disables confirmation. Eligible years are the live year, a year with its own household snapshot, and a year with an explicitly frozen calculation. A past year that would only use a live estimate is not eligible. Filing the live year pins its household as that year's snapshot, so later edits do not change the filed inputs. A year that already has a `frozenCalculation` is not pinned, because the live household would disagree with the frozen figures. Filing stores `frozenHouseholdResult` next to `frozenCalculation` unless the year was already frozen. The household, household snapshots and snapshot metadata are saved in one settings request (`stores/taxPersistence.ts`) before the year shows as filed.
- **`SnapshotHistoryDialog`** — read-only chronological list of audit entries with kind badge, timestamp, one-line patch summary, and the filing reference where applicable. An entry with `householdChanges` shows one translated line per changed section (partners with their activity count and gross income, relationship events, dependants, home, region, communal surcharge, income categories); `features/tax/historySummary.ts` builds the lines.
- **`HistoricalYearBanner`** extended with `filed` and `frozen` modes; priority order centralized in `resolveHistoricalBannerMode` and shared between `/tax` and `/portfolio/tax`.
- **`TaxProfileDialog`** upgrades the amber warning to an explicit "Amend this filed year" confirmation when editing a filed year; updates are blocked until the user opts in.

### CSV export

`exportTaxYearCsv` (in `apps/frontend/src/lib/belgianTax/exportTaxYearCsv.ts`) is a pure module that serialises a year's profile + calculation into a three-section CSV (metadata header, profile inputs, calculation breakdown). Values flow through `displayCalculationForYear` so filed/frozen years export their frozen numbers verbatim. Triggered from `YearActionsMenu` via the shared `downloadBlob` helper — no backend involvement.

When two partners are assessed, the CSV adds a per-partner inputs section and a per-partner calculation section (columns You, Partner and Household), then the assessment mode, its legal basis and, under a joint assessment, the marital quotient. A frozen year uses its `frozenHouseholdResult`; a year frozen before that result was stored gets no per-partner sections. A one-partner household exports exactly the previous lines.

### Behavioral rules

- **Filing implies freezing.** Marking a year filed captures the profile inputs and the calculation if it is not already frozen. The current profile year also shows filed status and requires amendment confirmation before profile edits. The dialog records Filed only after the atomic profile, snapshot and metadata write is acknowledged.
- **Pre-existing freezes win.** If a user deliberately froze a calc and _then_ filed, the deliberate freeze point is preserved.
- **Unfiling does _not_ unfreeze.** Unfiling is a clerical correction; the frozen calc is kept for the user's reference.
- **Banner priority.** `filed > frozen > snapshot > estimate`.
- **Frozen household result.** The per-partner breakdown card and the exports show a frozen year's `frozenHouseholdResult`. A year frozen before that result was stored (only `frozenCalculation`) shows no per-partner breakdown rather than a live recompute that could disagree with the frozen figures.
- **PIT-for-gross scaling.** The yearly chart's `pitForGross(gross, year)` helper scales the frozen PIT proportionally to the bar's gross income when a frozen calc exists, so historical filed bars stay aligned with the as-filed total.

## PDF Report Export

Tax data including Belgian tax profile and Personal Income Tax calculations can be exported as a comprehensive PDF report via the [[docs/features/pdf-report-export|PDF Report Export]] feature. The tax report (Phase 8, April 2026) includes:

- **Tax Executive Summary** — KPI grid with total taxes, fees, and effective rates
- **Tax Type Breakdown** — Horizontal bars of tax components (TOB, dividend WHT, capital gains, fees)
- **Tax by Asset Class** — Grouped bars showing taxes and fees per asset class
- **Monthly Tax Trend** — Stacked monthly bar chart of taxes and fees
- **Top Investments by Cost** — Ranked investments by total taxes and fees paid
- **Fee Breakdown** — Fee aggregation by asset class
- **Belgian Tax Rules Summary** — Static bracket/exemption tables + PIT summary when Belgian tax profile is active

The export describes the tax year the report period covers, the same year the backend puts in
the section heading: a full year is that year, the year to date and a rolling window use the
current year, and a custom range uses the year it starts in (the report notes a period that spans
two calendar years). For that year it sends the figures through the frozen-aware resolvers, so a
frozen or filed year exports its frozen calculation. With two partners in that year's household
it also sends the
`household` (validated by the backend's household settings schema) and `precomputedHousehold`
(assessment, quotient and each partner's gross income, taxable income and tax), and the Belgian
rules section adds a **Per Partner** table (You, Partner, Household total), the assessment mode
with its legal basis and, under a joint assessment, the marital quotient line. A one-partner
household sends neither field, so its request and rows are exactly as before.

See [[docs/api/reports#post-apireportstax|Reports API: Tax Endpoint]] for request/response details.

### Browser print layout

Printing `/tax` uses the current on-screen report rather than the server PDF endpoint. Print media
hides application chrome and interactive header controls, switches the report to a light paper
surface, removes glass blur and shadows, and avoids breaking cards, tables, and charts where the
browser can keep them together. The route scope prevents those rules from changing ordinary pages.

## Income included in acquired units

Proved Kinesis `included_in_units` income retains its literal amount and accounting role in source
history. It is excluded from ordinary dividend withholding estimates and dividend income totals;
this role does not establish a legal tax classification. The portfolio tax view discloses the
separate unclassified source income for the selected year. Tax report data keeps the role-aware
ordinary dividend exclusion; the executive summary adds no in-kind income paragraph. Explicit recorded source taxes and
fees remain recorded facts. See [[docs/adr/188-proved-in-kind-income-recognition|ADR-188]],
[[docs/features/portfolio]] and [[docs/features/pdf-report-export]].

## Related

- [[docs/adr/021-decimal-arithmetic-for-monetary-values|ADR-021]] — Decimal.js adoption for monetary arithmetic (Phase 9); `portfolioTax.ts` follows the same pattern for frontend accumulation
- [[docs/adr/060-may-2026-monetary-precision-and-deduplication-audit|ADR-060]] — May 2026 audit that established the `apps/frontend/src/lib/decimal.ts` frontend Decimal module; `portfolioTax.ts` Decimal accumulation is consistent with this pattern
- [[docs/adr/053-belgian-pit-exemption-bracket-correction|ADR-053]] — Exemption-bracket calculation correction (May 2026)
- [[docs/adr/054-belgian-regional-own-home-credits|ADR-054]] — Regional own-home credits implementation (May 2026)
- [[docs/adr/055-belgian-tax-income-source-filtering|ADR-055]] — Taxable income source filtering (May 2026)
- [[docs/adr/056-belgian-tax-audit-fixes-ay2026|ADR-056]] — Comprehensive audit fixes (disabled-dependent doubling, child-under-3 forfeiture, regional autonomy factor, property-tax centimes, ETF TOB defaults, Reynders routing) (May 2026)
- [[docs/adr/057-belgian-tax-audit-followup-pwc-may-2026|ADR-057]] — Follow-up audit (TOB shares cap €4,000 → €1,600, CGT effective date 1 Jan 2026, direct-bond CGT routing, Reynders interest-portion split, year-aware `SuggestedDeductionsCard`, per-residence centimes override) (May 2026)
- [[docs/adr/058-belgian-tax-historical-year-snapshots|ADR-058]] — Historical year viewer with frozen per-year profile snapshots, shared switcher across `/tax` and `/portfolio/tax`, soft-lock past-edit mode (May 2026)
- [[docs/adr/059-belgian-tax-historical-year-extensions|ADR-059]] — As-filed frozen calculations, filed soft-lock, snapshot audit log, year-over-year comparison, multi-year trend strip, single-year CSV export (May 2026)
- [[docs/adr/199-belgian-tax-source-verification|ADR-199]] — Source-verified rule matrix; self-employed forfait, art. 88 quotient cap, CSSS scale and household base, frozen IY 2025 amounts, post-reform IY 2026 table (October 2026)
- [[docs/adr/200-belgian-tax-household-model|ADR-200]] — Household of one or two partners with income activities, date-derived assessment, v2 setting keys (October 2026)
- [[docs/adr/202-belgian-tax-region-and-own-home-baskets|ADR-202]] — The household region decides the own-home regime (`mortgageRegion` deprecated); an own-home basket per borrower (October 2026)
- [[docs/adr/203-belgian-tax-pension-type-activity-income|ADR-203]] — The pension type follows box V of the return and decides the art. 147 exclusion of activity income (October 2026)
- [[docs/reference/belgian-tax-rule-matrix|Belgian tax rule coverage matrix]] — per-rule sources, code and test locations
- [[docs/reference/belgian-tax-scenario-matrix|Belgian tax scenario matrix]] — law-derived household scenarios per rule-matrix row
- [[docs/features/portfolio#belgian-tax-features]] — Tax fields in portfolio
- [[docs/features/portfolio#belgian-inflation-data-flow]] — Inflation data flow
- [[docs/features/pdf-report-export|PDF Report Export]] — Tax report generation with Phase 8 completion
- [[docs/adr/002-database-schema#belgian-inflation-rates]] — Database schema
- [[docs/integrations/index#government-data]] — Government data integrations

## Summary and supporting detail

The personal income tax breakdown starts collapsed beneath the summary, with its explanation and
full calculation table available on expansion. Reference rules also use a disclosure. Summary cards
size independently so explanatory text does not stretch neighbouring totals. These presentation
changes do not change tax calculations or profile inputs.

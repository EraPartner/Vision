---
title: Dashboard Components
type: component
status: active
date: 2026-12-23
updated: 2026-12-23
tags:
  [
    components,
    dashboard,
    charts,
    widgets,
    liquid-glass,
    liquid-glass-v2,
    premium-v3,
    design-system,
    phase-9,
    phase-d,
    phase-f,
    phase-h,
    phase-h-v2,
    ensemble,
    visx,
    url-persistence,
    rolling-cache,
    rolling-diagnostics,
    chart-scrub,
    chart-sync,
    per-widget-hydration,
    stat-scrub,
    june-2026,
    trend-hue,
    gain-loss,
    accessibility,
    screen-reader,
  ]
description: Dashboard-specific components for financial overview and visualization with liquid-glass aesthetic and visx charts, including dual-mode cash flow forecast with URL state persistence and rolling window diagnostics. Hero StatCard and NetSummaryCard surfaces use glass-elevated; ordinary KPI and chart Cards inherit the cheaper glass-thin baseline from ADR-132. June 2026 Premium v3 (ADR-071) added per-widget hydration, synced charts, ChartSkeleton, RollingNumber, and DeltaPill. V9 added NetSummaryCard sparkline scrub. The income/spending proportion bar has a localized screen-reader summary and gain/loss card wash uses TrendHue.
aliases: [dashboard-widgets, dashboard-charts, overview-components, stat-cards]
related_code: ["apps/frontend/src/features/dashboard/"]
---

# Dashboard Components

> [!warning] Archived code
> This page describes the Electron and TypeScript app, which is archived in Git history
> ([[docs/adr/287-archive-the-javascript-code|ADR-287]]). Its paths and commands do not exist in
> the current tree. The app in this repository is the Swift app:
> [[docs/architecture/native-app|Vision Native App Architecture]].

Components for the main Dashboard page (`/`), providing financial overview and visualization widgets. As of Phase 9, all dashboard components use the liquid-glass aesthetic, glass surfaces, and visx + d3 charts.

> [!info] June 2026 — Premium v3 V8-V11 (ADR-071)
> **V9 — NetSummaryCard sparkline scrub**: The sparkline strip in `NetSummaryCard` is now a pointer scrub surface (hover + `pointerdown` capture for touch, `touch-action: pan-y`). Scrubbing drives the hero `RollingNumber` value, its accent/destructive color, and the trend caption (shows the scrubbed month label) through the 12-month `netHistory` array. The card-level gradient and header icon stay on the live value. Leaving or releasing the pointer resets to the live value. `Sparkline` gained an optional `activeIndex` prop that renders a hairline + dot at the specified data point.
>
> **Per-widget dashboard hydration**: The all-queries loading gate in `DashboardPage` is removed. Each section renders its own skeleton keyed to its own query loading state. Chart skeletons use `ChartSkeleton` (ghost waveform). **StatCard** now uses `RollingNumber` for the hero value and `DeltaPill` for the change indicator. **Synced dashboard charts**: Time-series charts share `syncId="dashboard-timeline"` under a `ChartSyncProvider`; scrub is enabled on those same charts. See [[docs/adr/071-premium-v3-effects-toggle|ADR-071]].

### Query failure and recovery

Dashboard statistics, transactions, both monthly-summary variants, and the filtered recent-transactions query all contribute to the page error state. If at least one query has usable data, the dashboard keeps that data visible and shows the partial-data warning. If no query has usable data, the page renders the shared `PageError` recovery surface with a Retry action. Retry refetches the active dashboard queries; exclusion-specific queries are retried only when exclusions apply.

> [!info] June 2026 — Liquid Glass v2 (ADR-070)
> Dashboard stat cards and hero summary cards use `glass-elevated` (StatCard, NetSummaryCard) with
> tint overlays as child elements. Ordinary KPI/chart wrappers inherit the base `glass-thin`
> material from [[docs/adr/132-thin-default-card-material|ADR-132]]. Tables stay opaque. The current
> recipe is documented in [[docs/reference/code-patterns#surface-shell-pattern-phase-9|Surface Shell Pattern]].

## Visual Design

Dashboard components follow the [[docs/reference/code-patterns#surface-shell-pattern-phase-9|Surface Shell Pattern]] with:

- **StatCard**: `glass-elevated` surface with a neutral material sheen and a semantic icon tile
- **Chart sections**: bare title and description headers. Metric tiles keep semantic icons, while charts do not repeat their subject with decorative heading icons.
- **Chart containers**: `premium-frame` + `micro-lift` for elevated depth
- **Spacing**: Responsive via clamp-based token system
- **Motion**: Hover states use micro-lift. The full stat-card stagger and number reels run on the
  first Dashboard visit in a browser session, then return visits stay static behind the normal
  quiet route fade. Completing onboarding explicitly reserves one more full reveal so the motion
  is visible after the modal handoff rather than being spent behind it. Reduced-motion users keep
  static values throughout.

## Component List

| Component                   | Description                                                                                                                                 | File                                                                                                      |
| --------------------------- | ------------------------------------------------------------------------------------------------------------------------------------------- | --------------------------------------------------------------------------------------------------------- |
| StatCard                    | Shared summary stat card with trend and gradient icon tile                                                                                  | [[apps/frontend/src/components/shared/StatCard.tsx\|StatCard.tsx]]                                        |
| NetSummaryCard              | Hero net-worth summary with sparkline scrub (V9) and a localized accessible income/spending proportion summary                              | [[apps/frontend/src/features/dashboard/NetSummaryCard.tsx\|NetSummaryCard.tsx]]                           |
| MonthlyTrendsChart          | Monthly income vs expenses bar chart (visx)                                                                                                 | [[apps/frontend/src/features/dashboard/MonthlyTrendsChart.tsx\|MonthlyTrendsChart.tsx]]                   |
| CategoryPieChart            | Spending by category pie chart (visx)                                                                                                       | [[apps/frontend/src/features/dashboard/CategoryPieChart.tsx\|CategoryPieChart.tsx]]                       |
| CashFlowForecastChart       | Dual-mode forecast: Current Month (8-method ensemble + diagnostics, Phase C + F) + Rolling Window (flexible 30/60/90/180-day view, Phase H) | [[apps/frontend/src/features/dashboard/CashFlowForecastChart.tsx\|CashFlowForecastChart.tsx]]             |
| ForecastInner               | Month-view forecast rendering with multi-method chart, toggles, and diagnostics panel                                                       | [[apps/frontend/src/features/dashboard/ForecastInner.tsx\|ForecastInner.tsx]]                             |
| ForecastInnerRolling        | Rolling-window forecast rendering with preset duration chips and "today" reference line                                                     | [[apps/frontend/src/features/dashboard/ForecastInnerRolling.tsx\|ForecastInnerRolling.tsx]]               |
| CashFlowForecastDiagnostics | Diagnostics sheet showing backtest accuracy and the server-applied ensemble weights (Phase C + F)                                                              | [[apps/frontend/src/features/dashboard/CashFlowForecastDiagnostics.tsx\|CashFlowForecastDiagnostics.tsx]] |
| BankBalancesWidget          | Bank account balance cards and history chart with entity display names (hidden by default since ADR-181)                                    | [[apps/frontend/src/features/dashboard/BankBalancesWidget.tsx\|BankBalancesWidget.tsx]]                   |
| MonthToDateHero             | Home hero: month-to-date spending, pace against a typical month, cumulative spend line, income so far and planned in/out                    | [[apps/frontend/src/features/dashboard/MonthToDateHero.tsx\|MonthToDateHero.tsx]]                         |
| NeedsAttentionList          | Home list of items that need a decision, each linking to where it is settled                                                                | [[apps/frontend/src/features/dashboard/NeedsAttentionList.tsx\|NeedsAttentionList.tsx]]                   |
| NetWorthCard                | Home net-worth number, this month's change, assets against debt                                                                             | [[apps/frontend/src/features/dashboard/NetWorthCard.tsx\|NetWorthCard.tsx]]                               |
| UpcomingPaymentsList        | Home "Next 7 days" planned payments                                                                                                         | [[apps/frontend/src/features/dashboard/UpcomingPaymentsList.tsx\|UpcomingPaymentsList.tsx]]               |
| AccountsList                | Home list of active accounts with balance and provenance                                                                                    | [[apps/frontend/src/features/dashboard/AccountsList.tsx\|AccountsList.tsx]]                               |
| RecentTransactionsList      | Home recent-transactions list; a row opens it in Transactions                                                                               | [[apps/frontend/src/features/dashboard/RecentTransactionsList.tsx\|RecentTransactionsList.tsx]]           |

---

## Home layout (ADR-181)

[[docs/adr/181-home-transactions-redesign|ADR-181]] rebuilt Home (`DashboardPage`) around a month-to-date hero and lists. The page header shows a time-of-day greeting (morning before 12:00, afternoon before 18:00, otherwise evening) over today's long date, a **•••** menu whose **Customize…** item opens the widget-visibility dialog, and the Add Transaction button (it navigates to `/transactions` with `selectTransactionId` once a row is created). Top to bottom:

1. `MonthToDateHero` (widget id `hero`), full width.
2. A five-column grid. Left, three columns: `NeedsAttentionList` (`attention`), the optional stat cards (`statCards`, `NetSummaryCard` plus Income, Spending and Total Transactions `StatCard`s), the optional `BankBalancesWidget` (`bankBalances`) and `RecentTransactionsList` (`recentTransactions`). Right, two columns: `NetWorthCard` (`netWorth`), `UpcomingPaymentsList` (`upcoming`) and `AccountsList` (`accounts`).
3. The charts row (`MonthlyTrendsChart` over three columns, `CategoryPieChart` over two) and the lazily painted `CashFlowForecastChart` (`cashflowComparison`), unchanged.

### MonthToDateHero

Reads `GET /api/aggregations/average-vs-current` through `useMonthToDate(currency)` (`features/dashboard/useHomeQueries.ts`, key `dashboardKeys.monthToDate`, typed `AverageVsCurrentData`; see [[docs/api/aggregations#Average vs. Current]]) and `usePlannedTotals(currency)` (`features/planned/usePlannedTotals.ts`, `GET /api/planned-transactions/totals`; see [[docs/api/plannedTransactions#GET /api/planned-transactions/totals]]). The hero reads its `rest_of_month` block: every planned occurrence due from today to month end, recurring rows counted once per occurrence, converted to the display currency on the server at the latest stored rates. Before 2026-10-19 the hero summed up to 200 raw planned rows in the browser, counting each recurring rule once and adding amounts without FX conversion. It shows the spent-so-far amount, a pace sentence (nothing yet, no history, even, under or over a typical month, from `comparison.projected_monthly_total` against the six-month average; `pace` is nullable), income so far, planned in and planned out, and an SVG chart of cumulative spend with a dashed straight "typical month" guide and a dotted projection. The endpoint accepts no exclusion parameters, so settings-level category and recipient exclusions do not apply to the hero.

### Lists

- `NeedsAttentionList`: a "needs a category" row (`useNeedsCategoryCount`, links to `/transactions?uncategorised=true`), a "looks paid" row from `usePlannedMatchSuggestions` (links to `/planned`) and up to three accounts whose last transaction is older than 30 days (links to `/import`). With nothing to do it shows a positive empty row. Each account inactivity row has a separately labelled dismissal button beside its Import link. Dismissals map account IDs to last-transaction calendar dates in `vision.home.dismissedAccountInactivity`; they survive navigation and restart in that browser or desktop profile. Renaming the account does not restore the warning. A later last-transaction day can produce a new warning after 30 days. Filtering happens before the three-row limit. Restore dismissed alerts clears the dismissals; category and planned-payment alerts are unaffected. No account or transaction is changed. Storage failures leave a dismissal usable for the mounted session.
- `NetWorthCard`: net worth, the monthly change and percentage, and assets (liquid plus investments) against debt bars, from `useNetWorthSummary`; links to `/portfolio/net-worth`.
- `UpcomingPaymentsList`: up to five items from the shared `useUpcomingPlannedPayments` source, labelled Today, Tomorrow or the date; links to `/planned`.
- `AccountsList`: the six active accounts with the highest `computed_balance`, compared in the app's display currency using the server-converted `converted_balance` from `GET /api/accounts/totals` (`useAccountTotals`, ADR-216) before applying the row limit. Ties keep their incoming order; missing/non-finite balances and accounts with an unconverted balance partition sort last. Rows retain their native-currency amounts, type and balance provenance, and each links to `/accounts/:id`. Balance updates refetch the totals (same `['accounts']` key prefix) and recompute the order without changing cached account rows.
- `RecentTransactionsList`: the latest five rows (still honouring the per-graph exclusion toggle) with a category colour dot; a row links to `/transactions` with `state.selectTransactionId`.

---

## StatCard

Displays a single statistic with optional trend indicator.

### Props

```typescript
interface StatCardProps {
  title: string; // Card title
  value: string; // Main value to display
  titleValue?: string; // Full value for tap/click/keyboard disclosure
  change?: string; // Delta text (e.g., "+12%")
  changeType?: "positive" | "negative" | "neutral";
  subtitle?: string; // Subtitle when no change
  icon: LucideIcon; // Icon component
  trend?: "income" | "expense" | "up" | "down" | "neutral";
  /** Override the headline value colour class. Defaults to "text-foreground". Pass "text-primary" for featured-total cards. */
  valueClassName?: string;
}
```

### Usage

```tsx
import { Banknote } from "lucide-react";
import { useChartCurrencyFormatter } from "@/hooks/useChartCurrencyFormatter";

function MyCard() {
  const { formatCompact } = useChartCurrencyFormatter();
  const { display, full, isCompact } = formatCompact(5234.56);

  return (
    <StatCard
      title="Total Income"
      value={display}
      titleValue={isCompact ? full : undefined} // Disclosure shows full value
      change="+12% vs last month"
      changeType="positive"
      icon={Banknote}
      trend="income"
    />
  );
}
```

### Visual Features

- **TrendHue overlay** (2026-06-24) — card background tint rendered via `<TrendHue>` (see [[docs/components/shared-components#trendhue|TrendHue]]). The `trend` prop drives the variant: `"income"/"up"` → `gain`; `"expense"/"down"` → `loss`; `"neutral"` → `neutral`. The overlay is a child element so it survives the `backdrop-filter` cascade.
- `valueClassName` prop (default `"text-foreground"`) — pass `"text-primary"` on featured-total cards (e.g., the net-worth StatCard on `NetWorthPage`) to give the headline a coloured tint.
- Animated hover effect (lift + shadow)
- Color-coded change indicator via `DeltaPill`
- Large formatted value via `RollingNumber` (odometer reels; plain span under `prefers-reduced-motion`)
- **Compact currency display** — `formatCurrencyCompact` uses the locale's compact form only when `Intl.NumberFormat` emits a real compact-notation part and the result is shorter than the full value. Locale outputs that merely drop grouping or decimals stay fully formatted. Optional `titleValue` uses `CompactValueDisclosure` so the exact value is available by tap, click, and keyboard as well as to assistive technology.

### Surface Consistency

Dashboard supporting stat cards use the thin secondary `StatCard` presentation. Only linked tiles use the interactive `Card` recipe. Net Summary remains the single elevated hero, with static decoration; its chart controls retain their keyboard and pointer behavior. Ordinary chart wrappers omit corner ornaments. See [[docs/adr/172-calm-information-hierarchy|ADR-172]].

Code links: [[apps/frontend/src/pages/DashboardPage.tsx]], [[apps/frontend/src/components/shared/StatCard.tsx]], [[apps/frontend/src/features/dashboard/CategoryPieChart.tsx]], [[apps/frontend/src/features/dashboard/MonthlyTrendsChart.tsx]], [[apps/frontend/src/features/dashboard/CashFlowForecastChart.tsx]], [[apps/frontend/src/index.css]]

---

## NetSummaryCard (V9 — Sparkline Scrub)

Hero card showing net balance trend for the current period. As of V9, the sparkline strip is a full scrub surface.

### Sparkline Scrub Behavior

- **Hover**: moves `activeIndex` prop on `Sparkline` to the nearest data point; hairline + dot indicator follows.
- **Pointer capture (`pointerdown`)**: enables drag scrubbing on desktop and touch (with `touch-action: pan-y` so vertical scroll is preserved).
- **While scrubbing**: the hero `RollingNumber` value, its accent/destructive color tint, and the trend caption text all update to reflect the selected `netHistory[i]` entry; the caption swaps to the scrubbed month label.
- **On leave / pointerup / pointercancel**: resets to the live current value.
- **Card-level gradient and header icon**: deliberately stay on the live value (no strobing). The
  gradient is the shared `<TrendHue>` overlay rather than a local gain/loss wash.
- **Out-of-range guard**: if a `netHistory` refetch causes the scrubbed index to become out of range, resets to live value.
- **Reduced motion**: pointer events still fire; the `RollingNumber` switches to a plain span so there is no rolling animation during scrub.
- **Keyboard (2026-08-09)**: the scrub div is focusable (`tabIndex={0}`, `role="group"` labelled with the trend caption) and uses the shared chart key map from `useChartKeyboardNav` ([[docs/components/charts#keyboard-navigation-2026-08-09-keyboardnavts|Chart Primitives — Keyboard Navigation]]): ←/→ step months, Home/End jump, Escape/blur reset to the live value. Only rendered (hence only focusable) when there are ≥2 history points. Tests: `apps/frontend/src/features/dashboard/__tests__/NetSummaryCard.keyboard.test.tsx`.
- **Income/spending proportion accessibility (2026-08-22)**: the complete bar is one `role="img"` whose localized name includes both unabridged currency values and both percentages. Its two colour segments are `aria-hidden`, avoiding duplicate label-only image announcements. The adjacent visible amounts remain unchanged. Test: `apps/frontend/src/features/dashboard/__tests__/NetSummaryCard.accessibility.test.tsx`.

### Dependencies

- `Sparkline` `activeIndex` prop (see [[docs/components/charts#sparkline|Chart Primitives — Sparkline]]).
- `RollingNumber` for hero value display.
- `TrendHue` for the live-value gain/loss card wash.
- `useUpcomingPlannedPayments` is not consumed here (it backs `UpcomingPaymentsNotification` in AppLayout).

Code links: [[apps/frontend/src/features/dashboard/NetSummaryCard.tsx]], [[apps/frontend/src/components/charts/Sparkline.tsx]]

---

## MonthlyTrendsChart

Bar chart showing monthly income vs expenses.

### Props

```typescript
interface MonthlyTrendsChartProps {
  data: Array<{
    month: string;
    income: number;
    expenses: number;
  }>;
  currency?: string;
}
```

### Usage

```tsx
<MonthlyTrendsChart
  data={[
    { month: "Jan", income: 5000, expenses: 3200 },
    { month: "Feb", income: 4800, expenses: 3100 },
  ]}
  currency="EUR"
/>
```

### Features

- Dual bar chart (income/expenses)
- Responsive design
- Tooltip on hover
- Dark mode support

---

## CategoryPieChart

Donut chart showing transaction-count distribution by category over the latest 50 active transactions.

### Props

```typescript
interface CategoryPieChartProps {
  data: Array<{
    name: string;
    value: number;
    to?: string;
    color?: string;
  }>;
  formatValue?: (value: number) => string;
}
```

### Usage

```tsx
<CategoryPieChart
  data={[
    { name: "Food", value: 12, to: "/transactions?category_id=4" },
    { name: "Transport", value: 8, to: "/transactions?category_id=7" },
  ]}
  formatValue={String}
/>
```

### Features

- Donut style with center label
- Legend with category colors
- Animated transitions
- Custom colors per category
- SVG slices with real hrefs. The top five categorized identities, uncategorised transactions, and the combined Other category-ID set retain exact filter destinations.

Dashboard Income and Spending `StatCard`s link to the exact latest non-empty month used for their displayed values and carry the matching transaction type. Total Transactions links to the default transaction list. The shared `transactionDrillUrl` builder also serves Statistics pivot links and handles leap-month boundaries.

---

## Historical: CashFlowComparisonChart

> [!info] Removed component
> This comparison chart was removed and superseded by [[apps/frontend/src/features/dashboard/CashFlowForecastChart.tsx|CashFlowForecastChart]]. The notes below describe the retired component.

Compares current period cashflow with previous period.

### Props

```typescript
interface CashFlowComparisonChartProps {
  currentPeriod: {
    income: number;
    expenses: number;
    net: number;
  };
  previousPeriod: {
    income: number;
    expenses: number;
    net: number;
  };
  currency?: string;
}
```

### Usage

```tsx
<CashFlowComparisonChart
  currentPeriod={{ income: 5000, expenses: 3200, net: 1800 }}
  previousPeriod={{ income: 4500, expenses: 2800, net: 1700 }}
  currency="EUR"
/>
```

### Features

- Side-by-side comparison bars
- Percentage change indicators
- Color-coded (green for improvement)

### Date Label Formatting

- Semantic date-label UX pass adds shared month helpers in [[apps/frontend/src/lib/dateUtils.ts]]:
  - `formatMonthYearWithAppSettings(date, appDateFormat, locale?)`
  - `formatMonthLabelWithLocale(date, locale?, width?)`
- [[apps/frontend/src/features/dashboard/MonthlyTrendsChart.tsx]] now uses the month-year helper for chart labels (avoids overly detailed full dates while respecting settings)
- [[apps/frontend/src/features/dashboard/MonthlyTrendsChart.tsx]] x-axis readability for dense month labels is reinforced with `interval="preserveStartEnd"` and `minTickGap={20}`
- The retired `CashFlowComparisonChart.tsx` and [[apps/frontend/src/pages/DashboardPage.tsx]] used the month-year helper for cashflow month descriptions.

Current code links: [[apps/frontend/src/pages/DashboardPage.tsx]], [[apps/frontend/src/features/dashboard/CashFlowForecastChart.tsx]], [[apps/frontend/src/features/dashboard/MonthlyTrendsChart.tsx]], [[apps/frontend/src/lib/dateUtils.ts]]

---

## CashFlowForecastChart (Phase C + F + H + H v2)

Multi-method cash flow forecast visualization with 8 statistical forecasting methods (7 base + inverse-MSE ensemble), confidence bands, and interactive diagnostics (Phase 10 + Phase C + Phase F). Features dual-mode view: **Current Month** (classical month-view with 8 methods, diagnostics, and walk-forward backtest) and **Rolling Window** (flexible 30/60/90/180-day window with 8-method ensemble, optional walk-forward diagnostics, and 6-hour TTL cache). By default displays 6 methods (5 point methods + ensemble); Monte Carlo methods are hidden by default but toggleable in month view. URL state persistence (`forecastMode=rolling&rollingDays=90`) enables bookmarking and direct-linking to preferred forecast views.

### Props

```typescript
interface CashFlowForecastChartProps {
  excludedCategoryIds?: number[]; // Categories to exclude from forecast
  excludedRecipientIds?: number[]; // Recipients to exclude from forecast
  currency?: string; // Target currency (default: EUR)
}
```

### Features

#### Month View (Default)

- **Multi-method ensemble** — Displays all 8 forecasting methods: 5 point methods (Simple Average, Weighted Average, EWMA, Holt-Winters, Prophet Lite) + 2 Monte Carlo methods (Parametric, Block Bootstrap) + 1 ensemble method (inverse-MSE weighted combination)
- **Default visibility** — Shows 6 methods by default: 5 point methods + ensemble inv-MSE. Monte Carlo methods hidden by default but can be toggled on via pill controls
- **View modes** — Tabs toggle between cumulative balance and daily net views
- **Planned transaction overlay** — Switch to include pending planned transactions in cumulative forecast; triggers API refetch
- **Per-method toggles** — Pill-button controls to show/hide individual methods on chart
- **Monte Carlo confidence bands** — Daily view renders marginal P10/P90; cumulative view renders path-wise cumulative P10/P90 supplied by the backend (visible when MC methods are toggled on)
- **Diagnostics panel** — Right-side sheet with backtest accuracy table, method rank badges, MAE sparklines, ensemble weights visualization (`diagnostics.ensemble_weights` from the server)
- **Diagnostics button** — Icon button to open/close sheet

#### Rolling Window View (Phase H + v2)

- **Flexible window duration** — Preset chip row: 30, 60, 90, 180 days; selected window determines forecast horizon and historical lookback
- **Full 8-method ensemble** — All 8 forecasting methods available (5 point + 2 MC + 1 ensemble), same as month view
- **MC confidence bands** — Toggleable P25/P75 bands for Monte Carlo methods
- **Cumulative anchor** — Cumulative balance computed relative to window start (not absolute account balance), enabling rolling trend visualization
- **Today reference line** — Vertical line marking current date within the rolling window
- **Optional diagnostics** — Diagnostics panel available when `include_backtest=true`; shows walk-forward results for rolling window
- **MC rolling cache** — Uses 6-hour TTL cache when using default MC params (1000 paths, [10,50,90] percentiles); skipped when `include_backtest=true`
- **URL state persistence** — `forecastMode=rolling&rollingDays=90` saved to URL via `useSearchParams()` with replace history; users can bookmark and share preferred views

#### Shared

- **Tab segmented control** — `[Current month | Rolling window]` at top of card
- **Self-contained data loading** — Internal query logic with params derived from props and local state

### Usage

```tsx
<CashFlowForecastChart
  currency="EUR"
  excludedCategoryIds={[5, 10]}
  excludedRecipientIds={[3]}
/>
```

### Data Fetching

#### Month View

Component calls `getCashflowForecastMethods()` with parameters:

- `currency` (from props)
- `excluded_category_ids[]`, `excluded_recipient_ids[]` (from props)
- `history_months` (default 36)
- `mc_paths` (default 500)
- `mc_percentiles` (default [25, 75])
- `include_planned` (from local Switch state)
- `include_backtest` (true, always included for diagnostics)

Query refetches when `includePlanned` toggle changes or props change.

#### Rolling Window View

Component calls `getCashflowForecastRolling()` with parameters:

- `currency` (from props)
- `days_forward` (30, 60, 90, or 180 from preset chips, matching selected `rollingDays`)
- `days_back` (same as `days_forward`, symmetric window)
- `history_months` (default 36 for training)
- `mc_paths` (default 500 for reduced computation)
- `mc_percentiles` (default [25, 75] for tighter confidence bands)
- `include_planned` (from local Switch state)
- `include_backtest` (true, always included for diagnostics consistency with month view)

Query refetches when window preset changes (chip selection) or props change.

**State Persistence:**

- `forecastMode` and `rollingDays` stored in URL query params via `useSearchParams()`
- Setters use `{ replace: true }` to prevent building browser history
- Page initialization derives mode/rollingDays from URL on mount

### Default Visibility

Component maintains two method ID constants:

- `ALL_METHOD_IDS`: All 8 methods (simple_avg, weighted_avg, ewma, holt_winters, prophet_lite, ensemble_imse, monte_carlo_parametric, monte_carlo_block_bootstrap)
- `DEFAULT_VISIBLE_METHOD_IDS`: 6 methods (simple_avg, weighted_avg, ewma, holt_winters, prophet_lite, ensemble_imse) — excludes Monte Carlo methods

The `visibleMethodIds` state is initialized to `DEFAULT_VISIBLE_METHOD_IDS`. Users can toggle any method on/off via pill controls, but Monte Carlo methods start hidden to keep the default view less cluttered.

### Visual Design

- Container: `surface-elevated premium-frame micro-lift` (glass surface)
- Chart area: SVG with actual-to-date grey background, forecasts as colorful lines
- MC bands: Dashed lines (P10 lower bound, P90 upper bound)
- Legend: Colored dots with method labels below chart
- Tooltips: Show date, method name, daily value, cumulative value on hover
- Responsive: Mobile-friendly with stacked tabs, single-column legend

### Related

- [[docs/features/cash-flow-forecast|Cash Flow Forecast Feature]]
- [[docs/components/dashboard|Dashboard Components]]
- [[docs/api/aggregations|Aggregations API]]
- [[docs/components/charts|Chart Primitives]]

---

## CashFlowForecastDiagnostics (Phase C + D + F + H v2)

Right-side diagnostics sheet panel for forecast accuracy metrics, persisted accuracy history, and ensemble weight visualization. Supports both month-view (per-calendar-month backtest) and rolling-window (walk-forward rolling backtest) diagnostics by detecting active forecast mode and fetching appropriate data source.

### Props

```typescript
interface CashFlowForecastDiagnosticsProps {
  diagnostics: ForecastDiagnostics | null; // Backtest results from API (Phase C)
  open: boolean; // Sheet open state
  onOpenChange: (open: boolean) => void; // Callback when sheet open state changes
}
```

### Features

- **Accuracy table** — Shows MAE, RMSE, MAPE per method
  - Sorted by MAE (ascending; lower is better)
  - Rank badge: 🥇 1st, 🥈 2nd, 🥉 3rd place methods
  - Per-method MAE sparkline (24-month trend from persisted accuracy history — Phase D)
  - Helps identify best-performing forecasting method for your data

- **Data loading (Phase D + H v2)** — Sheet-open triggered lazy loading
  - Fetches persisted accuracy history through `useCashflowForecastAccuracy` when open; `useDashboardQueries.ts` owns the query definition
  - staleTime 10 minutes to avoid excessive refetch
  - Falls back to current session backtest if the accuracy table is missing (the backend maps SQLite's "no such table" to 42P01)
  - **Mode detection (H v2):** Detects active forecast mode (month vs. rolling) and selects appropriate data source
    - Month view: Uses per-calendar-month backtest from API response
    - Rolling view: Uses rolling walk-forward backtest when `include_backtest=true`

- **Ensemble weights visualization (Phase F)** — Bar chart showing inverse-MSE normalized weights per method
  - Heights represent relative weighting of each point method in ensemble combination
  - Labeled with method name and weight percentage
  - Updates dynamically as persisted accuracy metrics improve

- **Sheet positioning** — Right side of screen, overlays chart; dismissible via close button or background click

- **Informational note** — Distinguishes backtest results (current session) from persisted history (nightly updates, Phase D)

- **Multi-mode support (H v2)** — Diagnostics button and sheet visible in both month and rolling modes; content adapts to active mode

### Usage

```tsx
const { diagnostics } = data; // from CashFlowForecastChart parent
const [diagnosticsOpen, setDiagnosticsOpen] = useState(false);

<CashFlowForecastDiagnostics
  diagnostics={diagnostics}
  open={diagnosticsOpen}
  onOpenChange={setDiagnosticsOpen}
/>;
```

### Data Sources

**Phase C:** Receives `ForecastDiagnostics` object from parent chart's API response:

- `history_months` — Training window (e.g., 36)
- `backtest[]` — Per-method accuracy metrics (MAE, RMSE, MAPE) + per-month breakdown

**Phase D:** Lazily fetches `getCashflowForecastAccuracy()` when sheet opens:

- Per-method latest accuracy record with full history array (24 months)
- Used to construct MAE sparklines for visual trend analysis
- Persisted data allows tracking method stability across nightly batch updates

### Visual Design

- Sheet: Radix UI Sheet, right-aligned, semi-transparent overlay
- Table: Compact rows, monospace numbers for alignment
- Sparklines: Inline 24-point MAE trend per method (Phase D), sourced from persisted history
- Weights chart: Horizontal stacked bar, color-coded per method
- Typography: Tight spacing, hierarchical labels for readability

### Related

- [[docs/features/cash-flow-forecast|Cash Flow Forecast Feature]]
- [[docs/components/dashboard|Dashboard Components]]
- [[docs/api/aggregations|Aggregations API]]

---

## ForecastInnerRolling (Phase H)

Rolling-window cash-flow forecast rendering component — displays actual transactions (past), planned transactions (overlay), and statistical projection across a flexible N-day rolling window.

### Props

```typescript
interface ForecastInnerRollingProps {
  data: CashflowForecastRollingData; // Merged daily entries from API
  currency: string; // Display currency
  isLoading: boolean; // Data loading state
  daysForward: 30 | 60 | 90 | 180; // Active window duration preset
  onDaysForwardChange: (days: 30 | 60 | 90 | 180) => void; // Preset changed
}
```

### Features

- **Preset window chips** — Four fixed durations: 30, 60, 90, 180 days; user selects via pill buttons
- **Merged daily series** — Shows actual transactions (grey/muted), planned transactions (colored overlay), and statistical simple-average forecast
- **Cumulative balance chart** — LineChart rendering cumulative balance through window, with visual distinction for data sources
- **Today reference line** — Vertical line marking current date within rolling window (enables "before/after today" visualization)
- **Source coloring** — Visually distinct colors for `'actual'` (muted), `'planned'` (highlight), `'forecast'` (projection)
- **Window boundaries** — Displays window start and end dates for context
- **Loading state** — Renders skeleton/spinner during API fetch

> [!info] X-axis month-label locale
> Month abbreviations on the rolling forecast x-axis follow the app **language** setting, not the number-format setting. The component derives `monthLabelLocale` through `appLanguageToLocale(language)` and uses the shared `CHART_DATE_PATTERNS.dayTick` role (`d MMM`). This matches the short-period axes on `NetWorthPage` and `PortfolioPage`; Portfolio and Bank Balances use the full-year `detail` role for detailed tooltips. The y-axis currency formatter continues to use `numberFormatToLocale(appSettings.numberFormat)`.
>
> **Root cause (fixed):** Previously, `ForecastInnerRolling` passed the number-format locale to `formatDate` for `xTickFormat`. Because the default number format is `'eu'` (which maps to `'de-DE'`), the x-axis showed German month abbreviations regardless of the selected app language. Chart month-name call sites now use the app-language locale explicitly.

### Data Shape

Receives pre-merged data from `getCashflowForecastRolling()`:

```typescript
interface CashflowForecastRollingData {
  currency: string;
  days_forward: number;
  days_back: number;
  today: string; // YYYY-MM-DD
  window_start: string; // today - days_back
  window_end: string; // today + days_forward
  merged: Array<{
    date: string; // YYYY-MM-DD
    net: number; // Daily net amount
    cumulative: number; // Cumulative from window start
    source: "actual" | "planned" | "forecast";
  }>;
}
```

### Usage (within CashFlowForecastChart)

```tsx
const [daysForward, setDaysForward] = useState(30);

const { data: rollingData } = useQuery({
  queryKey: ['cashflowForecastRolling', daysForward, ...],
  queryFn: () => getCashflowForecastRolling({
    days_forward: daysForward,
    days_back: daysForward * 3,  // 3× lookback
    currency
  })
});

<ForecastInnerRolling
  data={rollingData}
  currency={currency}
  isLoading={isLoading}
  daysForward={daysForward}
  onDaysForwardChange={setDaysForward}
/>
```

### Visual Design

- **Container**: `surface-elevated premium-frame` (glass surface, consistent with month-view)
- **Chart area**: LineChart with cumulative series, muted grid, "today" vertical reference
- **Preset chips**: Horizontally scrollable row of pill buttons (one active)
- **Legend**: Simplified — shows three data sources (actual, planned, forecast)
- **Tooltips**: Show date, source, daily net, cumulative balance on hover
- **Responsive**: Mobile-friendly with stacked chips, responsive chart height

### Related

- [[docs/features/cash-flow-forecast|Cash Flow Forecast Feature]] — Phase H
- [[docs/components/dashboard|Dashboard Components]]
- [[docs/api/aggregations|Aggregations API]] — `/api/aggregations/cashflow-forecast-rolling`
- [[docs/components/charts|Chart Primitives]] — LineChart + vertical reference lines

---

## BankBalancesWidget

Displays current balances for all bank accounts and a 12-month Balance History chart (stacked area or multi-line).

The component loads chart history and the net-position total from `GET /api/aggregations/bank-balances` via React Query key `["bankBalances", currency]`. It also loads all account entities from `GET /api/accounts?active=all` for user-facing names, while current balance cards remain limited to active accounts. Loading inactive entities matters because an archived account can remain `in_net_worth` and therefore still appear in history. The component does not accept props.

### Data shape consumed

```typescript
{
  accounts: Array<{
    bank_account: string;
    balance: number;
    transaction_count: number;
    first_transaction: string; // YYYY-MM-DD
    last_transaction: string; // YYYY-MM-DD
  }>;
  total_net_position: number;
  // One entry per calendar day over the last 12 months (daily since 2026-06-11).
  history: Record<string, Array<{ date: string; balance: number }>>;
  total_history: Array<{ date: string; balance: number }>;
}
```

> [!info] Daily history (2026-06-11)
> `history` and `total_history` now carry one point per day (`date: 'YYYY-MM-DD'`) over ~365 days. The former `month: 'YYYY-MM'` field is gone. The Balance History chart no longer pins `xTickValues`; the time-scale auto-ticks at a density that matches the ~365-point series, eliminating the duplicate month-label problem that appeared with sparse monthly data.

### Features

- Total net-position hero card
- The net-position amount uses a solid foreground color so the full financial figure keeps consistent contrast.
- Per-account balance cards (accounts with a current non-zero balance)
- **Shared account-detail navigation:** Each per-account card exposes its account name as a real `/accounts/:id` link. The card itself stays a container because exact-value, provenance, and drift disclosures are independent controls.
- Balance History chart: stacked area when all balances are non-negative, multi-line when any account carries a negative balance (overdraft)
- Chart series and legend labels use the matching account entity's `display_name`, falling back to its canonical `name`; an unmatched aggregation row keeps the shortened bank-account label. The aggregation `bank_account` remains the series and history key.
- Currency formatting — large balances use locale-native compact notation (`formatCurrencyCompact`) only when it genuinely abbreviates the value; otherwise they retain full grouping and decimals. Compacted values expose the full value through the shared touch-accessible disclosure. Truncated account names, provenance, and drift explanations use the same disclosure inside the account link surface.
- Integer transaction counts use app locale formatter for consistent separators/grouping
- `premium-frame` treatment on the net-position and per-account cards for consistent visual hierarchy

Code links: [[apps/frontend/src/features/dashboard/BankBalancesWidget.tsx]], [[apps/frontend/src/pages/DashboardPage.tsx]], [[apps/node-backend/src/repositories/infoRepositoryBanks.ts]], [[docs/api/aggregations#bank-balances|Bank Balances API]]

---

## Historical: MonthlySpendingChart

> [!info] Removed component
> This chart was removed; [[apps/frontend/src/features/dashboard/MonthlyTrendsChart.tsx|MonthlyTrendsChart]] is the current income-versus-spending chart. The notes below describe the retired component.

Renders a Recharts BarChart comparing monthly spending vs income.

### Props

```typescript
interface MonthlySpendingChartProps {
  data: Array<{
    month: string;
    spending: number;
    income: number;
  }>;
}
```

### Usage

```tsx
<MonthlySpendingChart
  data={[
    { month: "2025-01", spending: 3200, income: 5000 },
    { month: "2025-02", spending: 2800, income: 5000 },
  ]}
/>
```

### Features

- Recharts BarChart with two data series (spending in destructive color, income in accent color)
- Responsive container for adaptive sizing
- Formatted currency tooltips
- Compact Y-axis labels for space efficiency
- Legend for series identification
- No-data state when data array is empty

**Current code**: [[apps/frontend/src/features/dashboard/MonthlyTrendsChart.tsx]]

---

## Widget Visibility System

Dashboard uses a widget visibility system to let users customize their view.

### Usage

```tsx
import { useWidgetVisibility, WidgetVisibilityDialog } from "@/hooks/useWidgetVisibility";

const DASHBOARD_WIDGETS = [
  { id: 'hero', label: t('dashboard.hero') },
  { id: 'statCards', label: t('dashboard.statCards'), defaultVisible: false },
  { id: 'monthlyTrends', label: t('dashboard.monthlyTrends') },
  // ...
];

function Dashboard() {
  const { isVisible, setWidgetVisible, setAllVisible, resetToDefaults, widgets } =
    useWidgetVisibility('dashboard', DASHBOARD_WIDGETS);
  const [customizeOpen, setCustomizeOpen] = useState(false);

  return (
    <>
      {isVisible('hero') && <MonthToDateHero ... />}
      {isVisible('monthlyTrends') && <MonthlyTrendsChart ... />}

      {/* Opened from the header ••• menu ("Customize…"); controlled, so no trigger button */}
      <WidgetVisibilityDialog
        open={customizeOpen}
        onOpenChange={setCustomizeOpen}
        widgets={widgets}
        isVisible={isVisible}
        setWidgetVisible={setWidgetVisible}
        setAllVisible={setAllVisible}
        resetToDefaults={resetToDefaults}
      />
    </>
  );
}
```

Widget ids (page key `dashboard`, persisted in the `widget_visibility` setting): `hero`, `attention`, `netWorth`, `upcoming`, `accounts`, `monthlyTrends`, `categoryPie`, `cashflowComparison` and `recentTransactions` are visible by default. `statCards` and `bankBalances` are hidden by default since ADR-181 (the hero covers last month's totals); a user who explicitly saved a value for either keeps it. `WidgetVisibilityDialog` lives in `components/shared/` and accepts controlled `open` / `onOpenChange` ([[docs/components/shared-components#WidgetVisibilityDialog]]).

### Hook API

```typescript
// Hook return values
{
  isVisible: (id: string) => boolean;
  setWidgetVisible: (id: string, visible: boolean) => void;
  setAllVisible: () => void;
  resetToDefaults: () => void;
  widgets: WidgetDefinition[];
}
```

---

## Performance Optimizations (April 2026)

Dashboard Page (`DashboardPage.tsx`) uses `useMemo` to stabilize frequently-recomputed values and prevent unnecessary child re-renders:

The boot-time category preload is intentionally unconditional. Gating it from a local settings copy
would create a second settings authority; users who disable hidden-category exclusions may pay one
unused request, while all other users avoid a serial settings-to-categories round trip. Queries whose
keys contain the resolved exclusion arrays wait for `useExcludedIds().isReady`. The unfiltered monthly
summary is enabled only when exclusions do not apply or a graph explicitly selects “ignore filters.”

| Value                      | Dependencies                                  | Purpose                                                                                                       |
| -------------------------- | --------------------------------------------- | ------------------------------------------------------------------------------------------------------------- |
| `integerLocaleFormatter`   | `locale`                                      | Reusable `Intl.NumberFormat` for transaction count formatting                                                 |
| `DASHBOARD_WIDGETS`        | `t` (translation function)                    | Widget definition array with i18n labels                                                                      |
| `filteredExclusionParams`  | `excludedCategoryIds`, `excludedRecipientIds` | Stable query params object for API calls — values now sourced from `useExcludedIds('dashboard')` (2026-05-29) |
| `transactions`             | Transaction query key                         | Memoized transaction list result                                                                              |
| `monthlyData`              | Monthly summary query keys                    | Memoized filtered/unfiltered monthly summaries                                                                |
| `categoryBreakdown`        | Category query key                            | Memoized category spending breakdown                                                                          |
| `categoryData`             | `categoryBreakdown`                           | Processed category data for chart rendering                                                                   |
| `recentTransactionsSource` | `recentFilteredTransactions`                  | Memoized recent transaction array                                                                             |

> [!info] Memoization Strategy
> These `useMemo` wraps replace previous inline-IIFE patterns and unstable object/array literals. By memoizing derived data and stable references, child components (charts, stat cards) remain stable across exclusion toggling and settings changes, reducing unnecessary chart re-renders and improving perceived responsiveness.

Code: [[apps/frontend/src/pages/DashboardPage.tsx]]

---

## Data Flow — Phase 2 (April 2026)

```
API (/api/aggregations/monthly-summary) → Hook (useFilteredDashboardStats) → Component → Dashboard
                        ↓
         (with category/recipient exclusions applied server-side)
```

**Phase 2 Update:** Dashboard stat cards now fetch from `/api/aggregations/monthly-summary`, a server-computed aggregation endpoint with materialized-view/live source distinction. Category and recipient exclusions are applied server-side; no client-side re-filtering. The hook resolves hidden category IDs (if enabled) and passes `excluded_category_ids[]` and `excluded_recipient_ids[]` as query parameters.

**Source Heuristic:**

- `meta.source === 'mv'` when no exclusions (fast, from materialized view)
- `meta.source === 'live'` when exclusions are applied (dynamic scan, current data)

### Related Hooks

- `useFilteredDashboardStats()` - Fetches `/api/aggregations/monthly-summary` with server-side exclusions and returns the `latestPeriod` used by linked income/spending cards.
- `useExcludedIds('dashboard')` — Single source of truth for excluded category/recipient IDs; consumed by `useFilteredDashboardStats` and `DashboardPage` (2026-05-29) — see [[docs/components/hooks#useexcludedids-2026-05-29|Custom Hooks — useExcludedIds]]
- `useUpcomingPlannedPayments()` — Shared hook for "due in next 7 days" payments + module-level dismissed-ID store; AppLayout keeps its native badge effect active on all routes while the visible `UpcomingPaymentsNotification` is dashboard-only — see [[docs/components/hooks#useupcomingplannedpayments-v11|Custom Hooks — useUpcomingPlannedPayments]]
- `useTransactions()` - Transaction list with filters
- `useWidgetVisibility()` - Widget visibility state
- `useMonthToDate()` (`features/dashboard/useHomeQueries.ts`) / `usePlannedTotals(currency)` (`features/planned/usePlannedTotals.ts`) — Home hero queries

---

## Related Documentation

- [[docs/api/aggregations]] - Aggregations API (Phase 2, includes Phase 10 multi-method forecast and Phase D accuracy endpoint)
- [[docs/features/cash-flow-forecast]] - Cash Flow Forecast Feature (Phase 6/10/C/D)
- [[docs/components/index]] - Components Index
- [[docs/components/charts]] - Chart Primitives (visx/d3)
- [[docs/features/views]] - Dashboard view
- [[docs/adr/181-home-transactions-redesign]] - Home and Transactions redesign
- [[docs/features/transactions]] - Transactions (recent-transactions rows open the inspector)
- [[docs/api/info]] - Legacy Info API (coexists through Phase 8)
- [[docs/performance/materialized-views]] - Dashboard optimization

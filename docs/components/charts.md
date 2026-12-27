---
title: Chart Primitives
type: component
status: active
date: 2026-12-23
updated: 2026-12-23
tags: [components, charts, visx, d3, visualization, phase-9, phase-h, accessibility, aria-label, screen-reader, i18n, localization, premium-v3, chart-scrub, chart-sync, chart-skeleton, sweep-reveal, sparkline-scrub, keyboard-navigation, june-2026]
description: Low-level chart primitives built on visx + d3, replacing Recharts with design-token-aware styling. 2026-05-29: chartAria.ts generators now accept t()/kindKey for fully localized chart screen-reader summaries across all 7 chart types and both supported languages. June 2026 Premium v3 (ADR-071): scrubbable prop + useChartScrub (scrub-to-compare), syncId prop + ChartSyncContext (synced crosshairs), sweep reveal on AreaChart, ChartSkeleton ghost waveform. V9: Sparkline activeIndex prop (hairline + dot indicator for stat-card scrub). 2026-08-27: keyboardNav.ts provides shared keyboard access to per-point values across all interactive visx primitives and the NetSummaryCard sparkline scrub. 2026-08-23: ChartPeriodSelector uses native toggle-button semantics with aria-pressed instead of incomplete ARIA tab semantics.
aliases: [charts, chart-components, visx-charts, charting, visualization]
related_code:
  - apps/frontend/src/components/charts
  - apps/frontend/src/components/charts/CartesianChartFrame.tsx
  - apps/frontend/src/components/charts/chartAria.ts
  - apps/frontend/src/components/charts/__tests__/chartAria.test.ts
  - apps/frontend/src/components/charts/scrub.ts
  - apps/frontend/src/components/charts/ScrubOverlay.tsx
  - apps/frontend/src/components/charts/__tests__/chartScrub.test.tsx
  - apps/frontend/src/components/charts/__tests__/ScrubOverlay.test.tsx
  - apps/frontend/src/components/charts/keyboardNav.ts
  - apps/frontend/src/components/charts/__tests__/chartKeyboardNav.test.tsx
  - apps/frontend/src/components/charts/ChartSyncContext.tsx
  - apps/frontend/src/components/charts/ChartSkeleton.tsx
  - apps/frontend/src/components/charts/ChartPeriodSelector.tsx
  - apps/frontend/src/components/charts/ResearchRangeSelector.tsx
  - apps/frontend/src/components/charts/__tests__/ChartPeriodSelector.test.tsx
---

# Chart Primitives

> [!warning] Archived code
> This page describes the Electron and TypeScript app, which is archived in Git history
> ([[docs/adr/287-archive-the-javascript-code|ADR-287]]). Its paths and commands do not exist in
> the current tree. The app in this repository is the Swift app:
> [[docs/architecture/native-app|Vision Native App Architecture]].

Vision frontend uses **visx + d3** for low-level chart primitives, replacing Recharts. All charts consume design tokens directly and support reduced-motion via conditional animation.

`ChartCard` owns title, description, controls, content, and legend layout. Its header is intentionally icon-free because the chart is already the visual identity. Use icons inside chart content only for state or action feedback.

## Migration from Recharts (Phase 9)

**Rationale:** Recharts provided good defaults but lacked control for design-token integration and tight aesthetic alignment. visx + d3 enables:

- **Design token consumption**: Colors, spacing, typography all inherit from token system
- **Bundle savings**: ~35kb gzipped reduction (Recharts ~50kb → visx ~15kb)
- **Visual cohesion**: Seamless integration with liquid-glass aesthetic
- **Performance**: d3 scales and shapes are battle-tested; optional downsampling via LTTB for large datasets

See [[docs/adr/018-visx-d3-chart-migration|ADR-018: visx/d3 Chart Migration]] for architectural decision.

## Chart Library

**Location:** `apps/frontend/src/components/charts/`

### Core Primitives

| Component          | Purpose                                             | Use Case                                                         | Example Consumer                                                |
| ------------------ | --------------------------------------------------- | ---------------------------------------------------------------- | --------------------------------------------------------------- |
| `AreaChart`        | Stacked time-series areas                           | Monthly income/expense trends                                    | DashboardPage, StatisticsPage                                   |
| `BarChart`         | Grouped or stacked bars                             | Category breakdown, monthly comparison                           | StatisticsPage, DashboardPage                                   |
| `StackedBarChart`  | Multi-series bar stacks                             | Side-by-side category comparison                                 | Statistics CustomChart                                          |
| `PieChart`         | Basic pie distribution                              | Exported primitive; currently no direct production consumer      | —                                                               |
| `DonutChart`       | Donut/ring distribution                             | Segmented breakdown with center label                            | Dashboard, Statistics, PortfolioOverview                        |
| `LineChart`        | Multi-line trends + reference lines                 | Portfolio performance, rolling cashflow forecast                 | PortfolioPage, WatchlistPage, CashFlowForecastChart (Phase H) |
| `Sparkline`        | Mini inline sparkline with optional hover indicator | Micro-charts in stat cards or tables                             | StatCard, NetSummaryCard scrub surface, performance tables      |
| `ComposedChart`    | Mixed line/area/bar/candlestick series              | Research chart builder                                           | ChartBuilderPage                                                |
| `TreemapChart`     | Hierarchical rectangles                             | Category spending breakdown                                      | StatisticsPage                                                  |
| `SankeyChart`      | Flow diagram (in-repo Sankey layout)                | Income-to-category allocation                                    | StatisticsPage Flow tab                                         |

### Shared Components

| Component             | Purpose                                                                                                |
| --------------------- | ------------------------------------------------------------------------------------------------------ |
| `ChartTooltip`        | Shared tooltip renderer with design-token colors                                                       |
| `ChartLegend`         | Shared legend component respecting reduced-motion                                                      |
| `ChartAxis`           | Shared axis renderer (x, y) with token-based color, inherited type, and tabular numeric ticks          |
| `ChartSkeleton`       | Ghost waveform + shimmer loading placeholder (Premium v3)                                              |
| `ChartPeriodSelector` | Segmented native-button control for selecting a chart window; `aria-pressed` exposes the active period |

### Interaction Modules (Premium v3)

| Module                    | Exports                             | Purpose                                                                                                                            |
| ------------------------- | ----------------------------------- | ---------------------------------------------------------------------------------------------------------------------------------- |
| `scrub.ts`                | `useChartScrub`, `useChartPointer`, `formatScrubDelta`, `scrubView`, `scrubMarkers` | Range compare state: drag or click-anchor gesture, pinned range, per-series start/end values; pointer handlers for the hover-capture rect |
| `ScrubOverlay.tsx`        | `ScrubBand`, `ScrubReadout`         | Range compare overlay: tinted band with edge hairlines and value dots, Δ readout per series                                        |
| `ChartSyncContext.tsx`    | `ChartSyncProvider`, `useChartSync` | Synced crosshairs across charts sharing a `syncId`                                                                                 |
| `keyboardNav.ts`          | `useChartKeyboardNav`               | Keyboard access to per-point values: shared ←/→ · Home/End · Shift+←/→ · Escape map (2026-08)                                      |
| `CartesianChartFrame.tsx` | frame components and bounds hook    | Shared responsive sizing, x-scale construction, bounds, and accessible SVG shell for `AreaChart`, `LineChart`, and `ComposedChart` |

## Usage Patterns

### Basic AreaChart

```tsx
import { AreaChart } from "@/components/charts/AreaChart";

function MonthlyTrendsPage() {
  const data = [
    { month: "Jan", income: 5000, expenses: 3200 },
    { month: "Feb", income: 4800, expenses: 3100 },
    // ...
  ];

  return (
    <AreaChart
      data={data}
      xKey="month"
      areas={[
        { key: "income", color: "emerald", label: "Income" },
        { key: "expenses", color: "red", label: "Expenses" },
      ]}
      height={300}
      margin={{ top: 10, right: 30, bottom: 30, left: 60 }}
      showLegend
      showTooltip
    />
  );
}
```

### Sparkline in StatCard

> [!note] Surface class update
> The example below uses the pre-ADR-070 surface recipe. New ordinary chart cards use `<Card>` and
> inherit `glass-thin` plus `premium-frame`; interactive behavior comes from
> `variant="interactive"`. Hero statistics cards choose explicit `glass-elevated`. See
> [[docs/adr/132-thin-default-card-material|ADR-132]].

```tsx
import { Sparkline } from "@/components/charts/Sparkline";

function StatCard() {
  const sparkData = [100, 120, 110, 150, 130, 160, 140];

  return (
    <div className="surface-elevated premium-frame">
      <div className="mb-2">
        <h3>Monthly Income</h3>
        <p className="text-2xl font-semibold">€5,000</p>
      </div>
      <Sparkline
        data={sparkData}
        width={200}
        height={40}
        strokeColor="emerald"
        fillColor="emerald"
        opacity={0.2}
      />
    </div>
  );
}
```

### Sparkline `activeIndex` Prop (V9)

`Sparkline` accepts an optional `activeIndex?: number` prop. When set:

- A vertical hairline is drawn at the corresponding data point's x position.
- A dot is rendered on the line at that point.
- Used by `NetSummaryCard` to show which month is being scrubbed when the user hovers or drags over the sparkline strip.

```tsx
const [activeIndex, setActiveIndex] = useState<number | undefined>(undefined);

<Sparkline
  data={netHistory}
  width={200}
  height={32}
  activeIndex={activeIndex}
  strokeColor="emerald"
/>;
```

**Code:** [[apps/frontend/src/components/charts/Sparkline.tsx]]

### LineChart with Multiple Series

```tsx
import { LineChart } from "@/components/charts/LineChart";

function PerformanceChart() {
  const data = [
    { date: "2026-01-01", stocks: 10000, crypto: 2000 },
    { date: "2026-01-02", stocks: 10200, crypto: 2100 },
    // ...
  ];

  return (
    <LineChart
      data={data}
      xKey="date"
      lines={[
        { key: "stocks", color: "emerald", label: "Stocks" },
        { key: "crypto", color: "gold", label: "Crypto" },
      ]}
      height={400}
      showLegend
      showTooltip
      showGrid
    />
  );
}
```

### LineChart with Vertical Reference Line (Phase H)

`LineChart` supports an optional vertical reference line to mark a point-in-time (e.g., "today" in a rolling forecast):

```tsx
import { LineChart, LineReferenceLine } from "@/components/charts/LineChart";

function RollingForecastChart() {
  const data = [
    { date: new Date("2026-04-28"), cumulative: 3450.75 },
    { date: new Date("2026-04-29"), cumulative: 3365.75 },
    { date: new Date("2026-05-01"), cumulative: 6865.75 },
  ];

  return (
    <LineChart
      data={data}
      xKey="date"
      xIsDate={true} // Enable date-based X-axis scaling
      lines={[{ key: "cumulative", color: "emerald", label: "Cumulative" }]}
      height={300}
      referenceLines={[
        {
          x: new Date("2026-04-28"), // Vertical line at today's date
          label: "Today",
          color: "var(--color-text-muted)",
          strokeDasharray: "4 4",
        },
      ]}
    />
  );
}
```

**Props:**

- `xIsDate?: boolean` — When `true`, interprets `xKey` values as `Date` objects and scales X-axis to date range
- `referenceLines?: LineReferenceLine[]` — Array of vertical reference lines
  - `x?: Date | number` — Vertical line position (Date when `xIsDate=true`, numeric value otherwise)
  - `y?: number` — Horizontal line position (for compatibility with existing usage)
  - `label?: string` — Optional label for the reference line
  - `color?: string` — Line color (CSS color or token variable)
  - `strokeDasharray?: string` — Line dash pattern (e.g., "4 4" for dashed)

## Design Token Integration

All charts automatically consume tokens from `apps/frontend/src/styles/tokens.css`:

```tsx
// Colors are token-aware
<AreaChart
  areas={[
    { key: 'income', color: 'var(--color-emerald)' },
    { key: 'expenses', color: 'var(--color-red)' },
  ]}
/>

// Typography inherits font families
<ChartAxis
  fontSize="var(--font-size-xs)"
  fontFamily="var(--font-family-body)" // Inter Tight
/>

// Spacing uses token spacing
margin={{
  top: 'var(--space-2)',     // clamp-based responsive
  right: 'var(--space-4)',
  bottom: 'var(--space-4)',
  left: 'var(--space-6)',
}}
```

## Reduced-Motion Compliance

All charts disable animations when `prefers-reduced-motion: reduce` is active:

```tsx
import { useReducedMotion } from "@/lib/motion";

export function MyChart() {
  const prefersReduced = useReducedMotion();

  return (
    <AreaChart
      data={data}
      animate={!prefersReduced} // Skip animations if reduced-motion
      transitionDuration={300}
      // ...
    />
  );
}
```

### ChartTooltip Behavior

- **Normal**: Spring entry + fade exit (150ms)
- **Reduced-motion**: Instant appearance, no animation

```tsx
<ChartTooltip content={<div>{value}</div>} prefersReduced={prefersReduced} />
```

## Performance Considerations

### Large Datasets (>1000 points)

Use LTTB (Largest-Triangle-Three-Buckets) downsampling on the backend (see [[docs/adr/008-performance-page-server-computed-response|ADR-008]]):

```tsx
// Backend computes downsampled data (e.g., ~400 points)
const response = await apiClient.getPerformanceData({
  period: "1y",
  // Backend returns pre-downsampled snapshots
});

<LineChart data={response.data.snapshots} />;
```

### Medium Datasets (100-1000 points)

Chart rendering is performant with visx; no client-side downsampling needed.

### Small Datasets (<100 points)

All chart types perform optimally; no optimization required.

## Accessibility

### Period Selector Semantics (2026-08-23)

`ChartPeriodSelector` renders each period as a native button with `aria-pressed` on the active
choice. It deliberately does not expose `tablist` or `tab` roles: the control switches one chart's
data window and does not own discrete `tabpanel` elements or implement the tabs arrow-key pattern.
Every period therefore remains reachable and operable with the browser's standard button keyboard
behavior without promising unsupported tab semantics.

Period buttons use the shared 40×40px minimum touch target. The segmented rail is bounded to its
container and scrolls horizontally when a range ladder is wider than a small card. Research pages
use `ResearchRangeSelector`, a thin adapter that maps their range/interval options and localized
English/Dutch labels onto this same primitive; Market Lookup stacks its card header on narrow screens.

**Tests:** `apps/frontend/src/components/charts/__tests__/ChartPeriodSelector.test.tsx` verifies the
absence of tab roles, pressed state, 40px target, and selection callbacks;
`ResearchRangeSelector.test.tsx` verifies localized adapter labels and option selection.

### Generated `aria-label` Summaries (2026-05-29)

**Location:** `apps/frontend/src/components/charts/chartAria.ts`

Eight chart components (`BarChart`, `LineChart`, `AreaChart`, `StackedBarChart`, `PieChart`, `DonutChart`, `Sparkline`, and `ComposedChart`) generate a meaningful one-line `aria-label` by default. The original seven were localized in 2026-05; `ComposedChart`, including candlestick use, joined the same localized summary contract in 2026-08. The `ariaLabel` prop remains available for a caller-supplied data-story description.

Three generator functions handle the main chart shapes. Each now accepts `t` (the `TFn` translator from `useLanguage()`) and a `kindKey` string instead of a hardcoded English label:

| Function                   | Signature                                    | Output example (EN)                                        |
| -------------------------- | -------------------------------------------- | ---------------------------------------------------------- |
| `summarizeSeriesChart`     | `(t, kindKey, categoryCount, seriesLabels?)` | `"Bar chart with 12 categories, series: Income, Expenses"` |
| `summarizeProportionChart` | `(t, kindKey, names)`                        | `"Pie chart with 5 segments"`                              |
| `summarizeSparkline`       | `(t, values)`                                | `"Sparkline of 7 points, ranging 100 to 160"`              |

Chart kind keys live in the `chart.aria.kind.*` namespace (e.g. `chart.aria.kind.bar`, `chart.aria.kind.pie`). All callers pass the appropriate key:

```tsx
// BarChart.tsx — example caller
const { t } = useLanguage();
const ariaLabel =
  ariaLabelProp ??
  summarizeSeriesChart(
    t,
    "chart.aria.kind.bar",
    data.length,
    series.map((s) => s.label),
  );
```

The generated label is used as the default value for `role="img"` on the outermost SVG element. The `ariaLabel` prop still overrides the default when callers supply a custom description.

**Tests:** `apps/frontend/src/components/charts/__tests__/chartAria.test.ts` — unit tests covering all three generators (empty data, single series, multiple series, label-key variation, Dutch locale).

> [!tip] When to supply a custom `ariaLabel`
> The generated summaries describe shape and axis dimensionality. For charts showing specific business KPIs (e.g., "Year-to-date tax spend by asset class"), supply a custom `ariaLabel` that describes the _data story_, not just the chart structure.

### Color

- Use semantic colors (emerald = positive, red = negative, gold = accent)
- Tooltip always shows numeric values (not just color coding)
- Avoid red-green-only color schemes for color-blind users

### Tooltips & Legends

- All interactive charts expose numeric values through their existing pointer and keyboard readout (`ChartTooltip` or Donut center morph).
- Legends are keyboard-accessible (tab to focus, arrow keys to navigate)
- SVG elements carry a generated `aria-label` describing chart type and data dimensions (see above)

### Keyboard Navigation (2026-08-09, `keyboardNav.ts`)

Per-point values are reachable without a pointer. `useChartKeyboardNav` provides one shared key map, wired into `LineChart`, `AreaChart`, `BarChart`, `StackedBarChart`, `DonutChart`, `PieChart`, and `ComposedChart` (including its candlestick series), plus the `NetSummaryCard` sparkline scrub div. Each SVG root gets `tabIndex={0}` only when it has data, so empty charts are never dead tab stops.

- **Tab** focuses the chart (`:focus-visible` shows the app's global focus ring; mouse clicks don't).
- **←/→** step one data point, clamped at the ends; from an empty state → starts at the first point, ← starts at the last. Reuses the exact hover state the pointer drives, so the existing `ChartTooltip`/readout renders — no new visual affordance.
- **Home/End** jump to the first/last point.
- **Shift+←/→** extend a range-compare scrub on `scrubbable` charts (`LineChart`/`AreaChart`/`ComposedChart`), showing the same glass Δ pill as a pointer drag. On a range pinned by the pointer they move its head, not the hover position. A range the keyboard starts, or takes over from a click anchor, is pinned: pointer movement does not move it and a click clears it. A plain arrow ends the scrub.
- **Escape** clears hover + scrub. While a range or anchor is active on the focused chart, a window capture listener claims the key before Radix's document capture listener, so the first Escape clears the range and the next closes an enclosing dialog. With only a hover, the dialog closes straight away. Arrows/Home/End are always consumed when handled (else the page would scroll).
- **Blur** clears the hover and any scrub — no tooltip lingers on an unfocused chart. The exception is a window switch, where the window itself loses focus: it blurs the chart too, but with a range or anchor active it clears only the hover, and the range or anchor stays for the return. There, Shift+←/→ continue from its head, Escape clears it, and a plain arrow ends it and restarts from an end of the chart.

ARIA: the SVG keeps `role="img"` + the generated `aria-label` summary (above); focusable images are valid and keep the SR overview intact. `role="application"` was deliberately avoided (would drop virtual-cursor semantics), and no `aria-live` was added to the tooltip (it re-renders at pointermove rate — live announcement would be SR spam).

Charts synced via `syncId` publish keyboard hover the same way as pointer hover, so siblings mirror the crosshair. Stacked bars reuse their existing per-category tooltip; donut slices reuse the center morph; pie and composed/candlestick charts reuse their existing tooltips. Data replacement safely invalidates a stale keyboard index instead of dereferencing a removed point.

**Tests:** `apps/frontend/src/components/charts/__tests__/chartKeyboardNav.test.tsx` (hook unit + wiring per chart), `apps/frontend/src/features/dashboard/__tests__/NetSummaryCard.keyboard.test.tsx`.

## Responsive Design

All charts use SVG viewBox for automatic scaling:

```tsx
<AreaChart
  width="100%" // Fills container width
  height={300} // Fixed height
  responsive={true} // Auto-resize on window change
/>
```

Mobile breakpoints automatically adjust:

- **320px–375px**: Reduced margins, smaller fonts, single-line legend
- **375px–768px**: Standard margins, standard fonts
- **768px+**: Enhanced margins, larger fonts, multi-column legend

## SankeyChart

**Purpose:** Directed flow diagram showing income allocation to spending categories.

**Location:** `apps/frontend/src/features/statistics/SankeyChart.tsx`

**Implementation:**

- Uses `sankeyLayout.ts`, an in-repo port of d3-sankey 0.12.3 (ADR-245) for layout computation
- SVG rendering with curved links, rectangular nodes, and text labels
- The layout copies its input; query data is never mutated
- Interactive hover with opacity-based highlighting

**Critical Detail:** links reference nodes by string `id`. An unknown id throws `missing: <id>`, which the chart catches (graph = null).

**Example:**

```tsx
import { SankeyChart } from "@/features/statistics/SankeyChart";

function FlowTab() {
  const flowData = {
    nodes: [
      { id: "__income__", label: "Income", value: 5000 },
      { id: "cat:Groceries", label: "Groceries", value: 2000 },
      { id: "__savings__", label: "Savings", value: 3000 },
    ],
    links: [
      { source: "__income__", target: "cat:Groceries", value: 2000 },
      { source: "__income__", target: "__savings__", value: 3000 },
    ],
    year: 2026,
  };

  return <SankeyChart data={flowData} height={420} />;
}
```

**Related:** [[docs/features/sankey-flow|Sankey Flow Feature]], [[docs/components/statistics|Statistics Components]]

---

## Premium v3 Chart Features (ADR-071, June 2026)

### Scrub-to-Compare (`scrubbable` prop)

**Files:** [[apps/frontend/src/components/charts/scrub.ts]], [[apps/frontend/src/components/charts/ScrubOverlay.tsx]]

`AreaChart`, `LineChart` and `ComposedChart` accept a `scrubbable?: boolean` prop. When enabled (2026-10-30 rework, hardened 2026-11-02):

- **Drag:** press on a point and drag either way. The range always reads earlier → later. It stays on screen after release.
- **Click, move, click:** a click anchors a point (an edge hairline with value dots marks it), the range follows the pointer, and a second click pins it. A second click on the anchor cancels it. A press that moves up to 4px is a click, however dense the data.
- **Clearing:** a click on a pinned range, Escape, a plain arrow key or blur clears it. A window switch is the exception: it clears only the hover and keeps the range or anchor. Moving the data to another timeline (a refetch that adds a day, another period) also clears it, because the range is held as indices. The clear runs while the chart renders the new data, so the old range is never painted on it. A new array of the same timeline keeps the range.
- **Leaving keeps the range:** the pointer leaving the chart clears only the hover. A drag may end outside the plot, a touch leaves on every lift, and an anchor survives brushing past the edge. A press that ends without a release (the browser takes it over for a scroll with `pointercancel`, or its pointer capture is lost) restores what that press replaced: a pinned range or anchor comes back, and a press from idle leaves nothing. A `pointercancel` with no press held leaves the scrub as it is.
- **Pointers:** only the primary pointer's main button starts a gesture. While one pointer holds a press, events from any other pointer are ignored, so a second finger or a mouse cannot steer, end or replace it.
- The band is tinted gain/loss by the lead row: the series flagged `primary`, or the only series. With several peer series and no `primary`, it stays neutral. It has hairlines and value dots at both ends. Stacked areas show no dots because the stack offsets them.
- The readout shows the period (tooltip titles of both ends) and `formatScrubDelta` (absolute change and %) per series, with the `primary` series first. It shows up to 4 rows, then "+N". Its width is capped at the chart box, which keeps it inside the box: the period line wraps, each row wraps its label, Δ and shortened span onto further lines, and the Δ text itself stays on one line. Before the box has a width, no cap is set. `AreaChart`'s `scrubPercent={false}` drops the percent for values that are percentages themselves (relative performance).
- A series without a value at a range end reads its nearest value inside the range, and its row shows that shorter span. A series with fewer than two values inside the range is left out.
- The standard `ChartTooltip` is suppressed while a range is shown.
- Pointer capture keeps a drag going when the pointer leaves the plot.
- `useChartPointer` holds the hit-testing and gesture handlers (`onPointerMove`, `onPointerLeave`, `onPointerDown`, `onPointerUp`, `onPointerCancel` and `onLostPointerCapture`), so the three charts spread one set onto their hover-capture rect. A held press ends on `pointerup`, `pointercancel` or lost capture, so the whole set must be spread.
- Clicking a chart no longer draws the browser's default focus outline. Keyboard focus still shows the ring (`CartesianChartFrame`).

**Enabled on:** `BankBalancesWidget`, `ForecastInner`, `ForecastInnerRolling`, `PortfolioPage` (value hero, by broker and relative performance), `NetWorthChart`, `WatchlistChartDialog` (price), `MarketLookupPage` (price), `ResearchComparePage`, `ChartBuilderPage` (main `ComposedChart`) and `PortfolioForecastPage`. `ChartBuilderPage` flags a price series `primary` only when exactly one is plotted, of any chart type, so volume and indicators beside it do not take the lead from it. With two or more price series, none is flagged: they are peers and the band stays neutral. Statistics flow charts (monthly net, category trends, custom charts), the chart builder oscillator and AI chat tool charts stay off.

### Synced Crosshairs (`syncId` prop + `ChartSyncContext`)

**Files:** [[apps/frontend/src/components/charts/ChartSyncContext.tsx]]

Charts sharing the same `syncId` string under a `ChartSyncProvider` mirror hover position:

- `ChartSyncProvider` maintains a shared hovered x-key via React context.
- Each participating chart calls `useChartSync(syncId)` to read the hovered position and to publish its own hover.
- **Domain guard**: If the hovered x-key falls outside a chart's domain, no crosshair is shown (prevents edge-pinning across disjoint timelines).
- **Dashboard usage**: All dashboard time-series share `syncId="dashboard-timeline"`. `ChartSyncProvider` wraps `DashboardPage`.
- **BarChart excluded**: The categorical `MonthlyTrendsChart` uses a band scale and is not synced.

```tsx
// DashboardPage wraps with provider
<ChartSyncProvider>
  <CashFlowComparisonChart syncId="dashboard-timeline" ... />
  <BankBalancesWidget syncId="dashboard-timeline" ... />
</ChartSyncProvider>
```

### Sweep Reveal (AreaChart)

`AreaChart` sweeps its series in from left to right on mount, and again when the plot grows wider. Since [[docs/adr/258-chart-entrances-and-compositor-diagnostics|ADR-258]] the sweep runs in CSS on HTML wrappers (`ChartReveal` in [[apps/frontend/src/components/charts/chartEntrance.tsx]]): an `overflow: hidden` wrapper and its child slide in opposite directions with transforms, so the edge moves while the series stays still. Each series is its own `<svg>` (`ChartLayerSvg`, `aria-hidden`), the grid is a layer underneath, and the frame `<svg>` on top keeps the role, label, keyboard handling, hover rect and axes. Skipped under `prefers-reduced-motion: reduce` by the CSS media query.

`LineChart` and `Sparkline` keep their per-series fade-in, and stacked areas their fade and 12 px rise, through `ChartEntrance` (CSS keyframes, same durations and delays from `lib/motion.ts`). Sweep is area-only. `BarChart`, `DonutChart`, `PieChart` and `StackedBarChart` still animate with Framer.

### ChartSkeleton

**File:** [[apps/frontend/src/components/charts/ChartSkeleton.tsx]]

Renders an SVG ghost waveform path with a shimmer animation as a chart loading state. Used in `DashboardPage` to replace plain rectangle `Skeleton` placeholders for chart card sections. Accepts a `height` prop.

---

## Related Documentation

- [[docs/adr/071-premium-v3-effects-toggle|ADR-071: Premium v3 (chart scrub, sync, skeleton)]]
- [[docs/adr/018-visx-d3-chart-migration|ADR-018: visx/d3 Chart Migration]]
- [[docs/adr/017-liquid-glass-aesthetic-design-system|ADR-017: Liquid Glass Aesthetic]]
- [[docs/adr/008-performance-page-server-computed-response|ADR-008: Performance Page Server-Computed Response]]
- [[docs/components/dashboard|Dashboard Components]]
- [[docs/features/statistics|Statistics Feature]]
- [[docs/features/sankey-flow|Sankey Flow Feature]]
- [[docs/features/portfolio|Portfolio Feature]]
- [[docs/performance/chart-downsampling|Chart Downsampling (LTTB)]]


## Clarity and recovery feedback

BottomAxis selects readable ticks using estimated formatted-label widths and their positions on the scale. It reduces labels at narrow widths without removing data points or changing the scale. Forecast uses short month/year axis labels in the app language and retains full dates in tooltips.

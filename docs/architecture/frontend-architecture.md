---
title: Frontend Architecture
type: architecture
status: active
description: "React frontend architecture, design system, and diagrams with liquid-glass aesthetic, visx charts, Framer Motion, and Zustand store. May 2026 Tailwind v4 migration with unified CSS architecture. June 2026 Liquid Glass v2 — atmosphere layer, saturated blur tiers, CommandPalette, optimistic mutations, route preload. June 2026 Premium v3 — RollingNumber/Money/DeltaPill, chart scrub+sync, ChartSkeleton, PageTitleContext, palette v2, ShortcutsOverlay + go-to sequences, animated tabs, workspace aurora, ShaderAurora behind visual-effects tier model (ADR-075), per-widget dashboard hydration, optimistic create. 2026-06-24: --gain/--loss CSS semantic tokens unified app-wide (tokens.css baseline, skin-v2.css Okabe-Ito overrides); gain/loss Tailwind color utilities added; colorblindGainLoss default OFF/classic."
date: 2026-12-23
updated: 2026-12-23
tags: [architecture, frontend, uml, plantuml, react, phase-4, phase-6, phase-9, liquid-glass, liquid-glass-v2, premium-v3, visx, framer-motion, statistics-refactoring, zustand, state-management, tailwind-v4, css-architecture, command-palette, optimistic-updates, route-preload, chart-scrub, chart-sync, shader-aurora, visual-effects-tiers, auto-adapt-display, fx-reduced, role-based-glass, glass-by-default, june-2026, gain-loss, css-tokens, skin-v2, tailwind-colors]
aliases: [frontend architecture, react architecture, frontend design, design system]
---

> [!info] June 2026 — Semantic Token Sweep + UI Fixes
> Raw Tailwind palette colors route through semantic `success`, `destructive`, `warning`, and `info` tokens, including import status, frozen-year information, and devtools HTTP-method accents. Categorical and chart-series palettes remain deliberately raw. `focus:ring` → `focus-visible:ring` on two stragglers. `body` gains `overscroll-behavior-y: none`. See [[docs/components/ui-components|UI Components]] for the full token table.

> [!info] June 2026 — Premium v3 (ADR-071) + Visual-Effects Tiers (ADR-075)
> The second June 2026 batch adds RollingNumber/Money/DeltaPill shared components, chart scrub-to-compare and synced crosshairs, ChartSkeleton, large-title collapse (PageTitleContext), palette v2 with recents and recipient search, ShortcutsOverlay, go-to key sequences (g+key), animated tab indicator, workspace-aware aurora, ShaderAurora (WebGL aurora), light-mode paper & ink token pass, per-widget dashboard hydration, and optimistic transaction CREATE. See [[docs/adr/071-premium-v3-effects-toggle|ADR-071]]. On 2026-06-12 the original `AppSettings.enhancedEffects` boolean was superseded by the ADR-075 tier model — see [[docs/adr/075-visual-effects-tiers-display-adaptation|ADR-075]] and the Enhanced-Effects Toggle section below.

> [!info] June 2026 — Liquid Glass v2 (ADR-070)
> The design system was overhauled in June 2026. The atmosphere layer has been restored, blur tiers raised to 12–32px with saturation, the material class vocabulary simplified, `PageTransition` re-added as an enter-only spring, `CommandPalette` wired, sidebar active rail converted to a framer `layoutId` element, and `useUpdateTransaction`/`useDeleteTransaction` made optimistic. See [[docs/adr/070-liquid-glass-v2-premium-frontend|ADR-070]] for the full decision record.

# Frontend Architecture

> [!warning] Archived code
> This page describes the Electron and TypeScript app, which is archived in Git history
> ([[docs/adr/287-archive-the-javascript-code|ADR-287]]). Its paths and commands do not exist in
> the current tree. The app in this repository is the Swift app:
> [[docs/architecture/native-app|Vision Native App Architecture]].

This document contains UML diagrams for the React frontend application.

The browser bundle includes a minimal Web App Manifest (`public/manifest.json`) with Vision's
name, standalone launch metadata, brand colors, and SVG/192/512 icons. `index.html` links it and
publishes light/dark browser-chrome colors. This is install metadata only: Vision does not register
a service worker and does not claim offline web-app behavior.

> **Note**: These diagrams are generated from the codebase and should be regenerated when significant changes are made.

## Deferred Settings and consumer-scoped queries

The shell loads `DashboardSettingsDialog` on first open; lightweight section IDs live in
`lib/settingsSections.ts`, and each panel is lazy-loaded behind a section loader. Statistics owns
`VirtualRecipientExclusions`, with a bounded viewport and keyboard navigation across all rows.
Dashboard waits for widget preferences, then enables only the queries needed by visible widgets.
Portfolio consumers explicitly choose recent windows or complete paged history. Import review
owns a serialized edit queue which commit must await. These relationships are reflected in the
embedded component and data-flow diagrams. See [[docs/features/settings]], [[docs/features/portfolio]]
and [[docs/features/import]].

## Portfolio Import Selection

`PortfolioImportPage` owns `PortfolioImportSession`, a multi-statement maintained-source workflow
alongside the custom/saved-parser path. Complete-file signature detection selects an account only
when its identity/broker has one active eligible match. Explicit account choices survive current
file updates; stale detection cannot replace them. Each statement can configure a transfer
counterpart and adoption-policy override. Sequential POST SSE staging persists tab-scoped batch
metadata without file bytes. The session previews a combined before/source plan and commits only
its current ready fingerprint. Scope/configuration changes invalidate the review; confirmed
success invalidates portfolio queries. Existing imports enter scope only through explicit selection.
Queued broker batches keep their IDs and retained server proof without XML reattachment. The public
XML reference upload workflow is unavailable. Server staging and financial history remain authoritative.
See [[docs/features/portfolio-import]], [[docs/adr/177-reviewed-history-reconciliation-and-custody-ledger]],
and [[docs/architecture/index]] for the workflow and architecture catalogue.

![[docs/diagrams/frontend-pages-routes.puml]]

![[docs/diagrams/frontend-component-structure.puml]]

![[docs/diagrams/frontend-state-management.puml]]

![[docs/diagrams/frontend-data-flow.puml]]

## Feature Folder Organization (Phase 6 — migration complete)

Feature-specific components are organized by feature in the `apps/frontend/src/features/` folder.
Sixteen feature folders exist today:

`accounts`, `ai-chat`, `categories`, `dashboard`, `imports`, `onboarding`, `planned`, `portfolio`,
`recipients`, `reports`, `research`, `settings`, `splits`, `statistics`, `tax`, `transactions`.

`apps/frontend/src/components/` now holds only genuinely shared surface: `components/ui/` (Radix
primitives), `components/shared/`, `components/charts/`, `components/layout/`,
`components/notifications/`, `components/devtools/`, `components/auth/`.

> [!important] The `features/` → `components/` edge is one-way
> A feature may import shared components; a shared component must not import a feature. This is
> enforced by the custom `vision-local/no-feature-import-from-component` ESLint rule in
> `apps/frontend/eslint.config.js`, which is scoped to `src/components/**` and errors on any
> `import`, `export … from` or lazy `import()` reaching `@/features/…`.
>
> The rule carries a **closed allowlist** of two sanctioned exceptions, which is the
> machine-readable twin of this callout — keep the two in sync, and prefer moving the component
> into the feature over widening the list:
>
> - `components/layout/AppLayout.tsx` — the app shell / composition root, which mounts
>   `@/features/settings/DashboardSettingsDialog` and `@/features/onboarding/OnboardingWizard`, and
>   consumes `@/features/onboarding/useOnboarding` over every page. It is `components/`-shaped only
>   because there is no `app/` directory.
> - `components/shared/__tests__/loadingSurface.test.tsx` — a test of the _shared_ loading-surface
>   contract that uses `@/features/research/ResearchAnalystTab` as its worked example. Test-only:
>   never bundled into the app.

When adding a component, put it in `features/<feature>/` unless it is reused by unrelated features
_and_ carries no feature-specific domain logic — in which case it belongs in `components/shared/`
(or `components/ui/` for a design-system primitive).

### Shared code placement

- `hooks/` owns reusable cross-feature React hooks. `hooks/portfolio/` groups the larger reusable
  portfolio hook family without changing that ownership rule. Browser or React lifecycle state
  belongs here, even when the returned callback also performs utility work.
- `lib/` owns generic shared primitives and cross-cutting application infrastructure. Examples
  include CSV/decimal parsing, storage keys, logging, API seams, and generic React composition
  helpers. A reusable lifecycle hook still belongs in `hooks/`, not `lib/`.
- `utils/` owns feature-agnostic Vision domain and presentation helpers, such as currency
  formatting, accessibility preferences, price staleness, rolling averages, and asset classes.
  New generic primitives belong in `lib/`; new feature-specific helpers stay in features.
- Feature-specific hooks and helpers remain beside their feature when they are not shared. A
  feature may use a `hooks/` subdirectory when several local hooks need grouping; a single local
  hook such as `features/imports/useAdapters.ts` may stay at the feature root.
- Pages and components consume named server-state hooks. They do not call TanStack Query's
  `useQuery`, `useInfiniteQuery`, or `useQueries` directly. Query definitions live in `hooks/`, a
  feature `hooks/` directory, or a feature-local `use*.ts(x)` module. The
  `vision-query/no-inline-server-query` ESLint rule enforces this boundary while allowing
  `useQueryClient` for local mutation invalidation.

Frontend API calls follow the same ownership signal: new narrow consumers import directly from
`@/lib/api/<domain>`. The `@/lib/api` `apiClient` facade remains a compatibility and
multi-domain-orchestration surface; the two forms delegate to the same domain modules.

Devtools hooks are intentionally co-located under `lib/devtools/` because each belongs to that
single subsystem rather than serving as a general application hook.

## Technology Stack

- **Framework**: React 19 with TypeScript
- **Build Tool**: Vite
- **Styling**: **Tailwind CSS v4** (4.2.4) with unified `@tailwindcss/postcss` plugin + Radix UI + design tokens
- **Design System**: Liquid-glass aesthetic (emerald + champagne-gold palette)
- **Typography**: Fraunces (display) + Inter (body) via vendored static WOFF2 weights (400/500/600) in `src/assets/fonts/`
- **Motion**: Framer Motion with centralized motion system + reduced-motion compliance
- **Charts**: visx + d3 primitives in `apps/frontend/src/components/charts/` (AI chat tool results use them too since ADR-245)
- **Notifications**: Sonner 2.0.7 (improved toast API and accessibility)
- **State Management**: React Query (server state) + Zustand (client state) + React Context (hydration/persistence)
- **Routing**: React Router v7
- **HTTP Client**: native Fetch API (custom ApiClient wrapper)

## Component Architecture

```plantuml
@startuml
!theme plain
skinparam linetype ortho
skinparam nodesep 30
skinparam ranksep 50

package "Root" {
  class App {
    +QueryClient
  }
}

package "UI Components" {
  class Button
  class Dialog
  class Select
  class Input
  class Table
  class Calendar
  class Toast
}

package "Layout" {
  class AppLayout {
    +Sidebar
    +Content
  }
  class AppSidebar
}

package "Dashboard" {
  class DashboardStatsCard
  class CategoryBreakdownWidget
  class RecentTransactionsWidget
}

package "Portfolio" {
  class PortfolioOverview
  class InvestmentTable
  class PerformanceChart
  class WatchlistCard
}

package "Forms" {
  class TransactionForm
  class CategoryForm
  class InvestmentForm
  class PlannedTransactionForm
}

package "Statistics (April 2026 Refactoring)" {
  class StatisticsPage {
    +Tabs orchestrator
    +Widget visibility
    +232 lines
  }

  class ChartCard {
    +Exclusion toggle
    +Render-prop children
  }

  class MonthlyRhythm
  class MonthlyChart
  class NetTrendChart
  class CategoryPieChart
  class CategoryTrendChart
  class CategoryPivotTable
  class TopRecipientsChart
  class YearlyComparisonChart
  class YearlySummaryTable
  class RecipientInsightsTab
  class SavedChartsSection

  StatisticsPage --> ChartCard
  StatisticsPage --> MonthlyRhythm
  StatisticsPage --> MonthlyChart
  StatisticsPage --> NetTrendChart
  StatisticsPage --> CategoryPieChart
  StatisticsPage --> CategoryTrendChart
  StatisticsPage --> CategoryPivotTable
  StatisticsPage --> TopRecipientsChart
  StatisticsPage --> YearlyComparisonChart
  StatisticsPage --> YearlySummaryTable
  StatisticsPage --> RecipientInsightsTab
  StatisticsPage --> SavedChartsSection
}

App --> AppLayout
AppLayout --> DashboardPage
AppLayout --> TransactionsPage
AppLayout --> PortfolioOverview

@enduml
```

## State Management (Phase 4)

Zustand for client state (settings) + React Context wrappers for hydration/persistence + React Query for server state.

### Zustand Settings Store

Unified store at `[[apps/frontend/src/stores/settingsStore.ts|settingsStore.ts]]` consolidates four previously separate state owners:

- AppSettingsHydration (app settings)
- SettingsHydration (dashboard/exclusion settings)
- ThemeHydration (theme settings)
- Belgian tax profile, snapshots, filing metadata, and viewed year (ADR-121)

Context Providers still exist as thin wrappers for hydration and persistence side-effects.

```plantuml
@startuml
!theme plain
skinparam linetype ortho
skinparam nodesep 35
skinparam ranksep 50

package "Zustand Stores (Phase 4)" {
  class useSettingsStore {
    +appSettings
    +dashboardSettings
    +theme, themeMode, themeSchedule, themeVariant
    +profile, snapshots, snapshotMetas, viewedYear
    +updateAppSettings()
    +updateDashboardSettings()
    +setTheme(), toggleTheme()
    +updateProfile(), updateSnapshot(), markYearAsFiled()
  }
}

package "Context Providers" {
  class QueryClientProvider {
    +QueryClient (staleTime: 30s)
  }

  class SettingsPreloadContext {
    +Fetches before render
    +Passes to store
  }

  class ThemeHydration {
    +Wraps useSettingsStore theme slice
    +Handles DOM effects (CSS class, matchMedia)
    +Debounced persistence
  }

  class SettingsHydration {
    +Wraps useSettingsStore dashboard slice
    +Debounced persistence
  }

  class AppSettingsHydration {
    +Wraps useSettingsStore appSettings slice
    +useShallow() for performance
  }

  class LanguageHydration {
    +language
    +t(key)
  }

  class BelgianTaxProfileHydration {
    +Scope compatibility
    +Hydration and debounced persistence
  }
}

package "React Query Hooks" {
  class useTransactions
  class useCategories
  class useRecipients
  class usePlannedPayments
  class usePortfolio
  class useStatistics
  class useSplits
  class useSavedCharts
}

package "Utility Hooks" {
  class useDebounce
  class useMobile
  class useToast
  class useConfirmDialog
  class useFormState
}

QueryClientProvider --> SettingsPreloadContext
SettingsPreloadContext --> useSettingsStore
useSettingsStore --> ThemeHydration
useSettingsStore --> SettingsHydration
useSettingsStore --> AppSettingsHydration
AppSettingsHydration --> LanguageHydration
useSettingsStore --> BelgianTaxProfileHydration
LanguageHydration --> BelgianTaxProfileHydration

useTransactions --> QueryClientProvider
useCategories --> QueryClientProvider
useRecipients --> QueryClientProvider
useAppSettings -.-> useSettingsStore
useSettings -.-> useSettingsStore
useTheme -.-> useSettingsStore

@enduml
```

## Data Flow & API Layer

```plantuml
@startuml
!theme plain
skinparam linetype ortho
skinparam nodesep 35
skinparam ranksep 45

package "Pages" {
  class Pages
}

package "Custom Hooks" {
  class useTransactions
  class useCategories
  class usePortfolio
  class useStatistics
}

package "API Client" {
  class ApiClient {
    +request<T>()
    +retry()
    +cancelAll()
  }

  class DEFAULT_TIMEOUT_MS = 30000
  class MAX_RETRIES = 2
}

package "Types" {
  class Transaction
  class Category
  class Recipient
  class Investment
  class PlannedTransaction
}

package "Utilities" {
  class formatCurrency
  class sanitizeInput
  class categoryColors
}

package "Backend" {
  class RESTAPI
  class Express
  class Database
}

Pages --> useTransactions
useTransactions --> ApiClient
ApiClient --> Transaction
Transaction --> RESTAPI
RESTAPI --> Database

@enduml
```

## Routes & Pages

### Route-scoped browser reports

`AppLayout` enables print-report mode only for `/tax`, `/statistics`, and
`/portfolio/net-worth`. Stable `data-print-*` hooks let `index.css` hide shell chrome, notifications,
dialogs, and page actions under `@media print`, while flattening glass materials into a light paper
surface and retaining ordinary screen behavior everywhere else. Each report page owns its content
marker; the shared shell owns route detection and cleanup of the document-level print marker.

```plantuml
@startuml
!theme plain
skinparam linetype ortho
skinparam nodesep 25
skinparam ranksep 40

package "Budgeting" {
  class DashboardPage <<path: />>
  class TransactionsPage <<path: /transactions>>
  class CategoriesPage <<path: /categories>>
  class RecipientsPage <<path: /recipients>>
  class PlannedPaymentsPage <<path: /planned>>
  class StatisticsPage <<path: /statistics>>
  class ImportPage <<path: /import>>
  class OwesPage <<path: /owes>>
  class TaxOverviewPage <<path: /tax>>
}

package "Portfolio" {
  class PortfolioPage <<path: /portfolio>>
  class StocksPage <<path: /portfolio/stocks>>
  class CryptoPage <<path: /portfolio/crypto>>
  class MetalsPage <<path: /portfolio/metals>>
  class RealEstatePage <<path: /portfolio/real-estate>>
  class SavingsPage <<path: /portfolio/savings>>
  class NetWorthPage <<path: /portfolio/net-worth>>
  class PortfolioTaxPage <<path: /portfolio/tax>>
}

package "Research" {
  class ResearchHomePage <<path: /research>>
  class MarketLookupPage <<path: /research/market>>
  class WatchlistPage <<path: /research/watchlist>>
}

package "Admin" {
  class AdminOverviewPage <<path: /admin>>
  class ExchangeRatesPage <<path: /admin/exchange-rates>>
}

package "Shared" {
  class AppLayout
  class NotFound <<path: *>>
}

AppLayout --> DashboardPage
AppLayout --> TransactionsPage
AppLayout --> CategoriesPage
AppLayout --> RecipientsPage
AppLayout --> PlannedPaymentsPage
AppLayout --> StatisticsPage
AppLayout --> ImportPage
AppLayout --> OwesPage
AppLayout --> TaxOverviewPage

AppLayout --> PortfolioPage
PortfolioPage --> StocksPage
PortfolioPage --> CryptoPage
PortfolioPage --> MetalsPage
PortfolioPage --> RealEstatePage
PortfolioPage --> SavingsPage
PortfolioPage --> NetWorthPage
PortfolioPage --> PortfolioTaxPage

AppLayout --> ResearchHomePage
ResearchHomePage --> MarketLookupPage
ResearchHomePage --> WatchlistPage

AppLayout --> AdminOverviewPage
AdminOverviewPage --> ExchangeRatesPage

@enduml
```

## Design System: Emerald + Gold Aesthetic (Liquid Glass v2, June 2026)

The frontend implements a premium emerald + champagne-gold aesthetic. The June 2026 Liquid Glass v2 pass ([[docs/adr/070-liquid-glass-v2-premium-frontend|ADR-070]]) restored the atmosphere layer and simplified the material vocabulary.

### Color Palette

- **Primary**: Emerald (`oklch(54% 0.15 161)`)
- **Accent**: Champagne gold (`oklch(74% 0.09 73)`)
- **Background**: Deep charcoal (`oklch(14% 0 0)`)
- **Neutral**: Supporting grays for hierarchy

All colors defined in `apps/frontend/src/styles/tokens.css` and consumed via Tailwind theme extension. Aurora blob colors derive from `--primary` / `--accent`, so all five theme variants work without changes to `themes.ts`.

### Atmosphere Layer

`AppLayout` renders a `position: fixed; z-index: -1` liquid canvas layer (`liquid-canvas` class) containing:

- Two slow-drifting aurora blobs animated via compositor-only `transform` (64s / 76s alternating cycles) — drift pauses under `prefers-reduced-motion`.
- A static radial wash behind the blobs.
- An SVG `feTurbulence` film-grain overlay child.
- New CSS tokens: `--aurora-one-alpha`, `--aurora-two-alpha`, `--grain-alpha` (higher in dark mode for luminosity).

With real background content behind glass surfaces, `backdrop-filter` now produces a visible refraction effect instead of tinted-card appearance.

### Material Hierarchy (Liquid Glass v2)

Five saturated blur tiers (blur + `saturate(var(--glass-saturate))`):

| Class            | Blur | Saturate  | Usage                                                                                                                                                                                                                 |
| ---------------- | ---- | --------- | --------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------- |
| `glass-thin`     | 12px | 180%/150% | Default ordinary Card material and subtle interactive elements                                                                                                                                                        |
| `glass-regular`  | 20px | 180%/150% | Explicit stronger content material and non-Card glass panes                                                                                                                                                           |
| `glass-chrome`   | 24px | 180%/150% | Sidebar, AppLayout topbar                                                                                                                                                                                             |
| `glass-thick`    | 28px | 180%/150% | All floating overlays: Modal dialogs (Dialog, AlertDialog, Sheet), Sonner toasts, **and** the full popover family (Popover, DropdownMenu/SubContent, SelectContent, ContextMenu, MenuBar content, HoverCard, Tooltip) |
| `glass-elevated` | 32px | 180%/150% | Explicit primary StatCards and Dashboard NetSummaryCard                                                                                                                                                               |

Saturate: 180% in light mode, 150% in dark (tokens `--glass-saturate`).

Thick and elevated materials gain lensing edges (inset top specular + bottom concave shade + long soft drop shadow).

> [!info] June 2026 — Role-based glass
> ADR-070 rolled out glass selectively ("only ~6 KPI/hero/chart surfaces per viewport"). The June
> 2026 role-based broadening later put `glass-regular` on the base Card so peer content surfaces
> stayed visually consistent. That made card-dense pages exceed the old blur-region budget.

> [!info] September 2026 — ADR-132 default material
> [[docs/adr/132-thin-default-card-material|ADR-132]] moves the base Card to `glass-thin` so every
> ordinary Card keeps the rich material system at a lower 12px blur cost. Explicit elevated hero
> cards and chrome surfaces remain unchanged. A semantic `card-material` marker keeps these Cards
> in the native-vibrancy blur substitution without disabling local blur on transient thin controls.

**Opaque surfaces (deliberate — role-based exceptions):**

- `VirtualDataTable`, Watchlist grid, holdings tables (pivot/summary/RatesTable) — intentionally opaque; dense row rendering under a backdrop-filter would exceed GPU budget with no readability benefit.
- Dense form/import cards — opaque by design.
- Dashed "add" placeholder cards (`bg-muted/30 border-dashed`) — intentionally flat.
- Accent/danger callout cards (`bg-primary/5`, `bg-destructive/5`) — colored tint defeats glass.
- Cards nested inside an already-glass dialog (e.g., `InvestmentDetailDialog`) — avoids double-blur.
- Dashboard recent-transactions skeleton — pairs with its opaque `VirtualDataTable`.
- `Input`, `Textarea`, `Button`, `Tabs` — no blur.
- Select/Menu **triggers** (`SelectTrigger`, `MenubarTrigger`) — `bg-background/80`; floating content layers are glass-thick.

> [!info] Popover family now glass-thick (June 2026 consistency pass)
> Previously `DropdownMenu`, `Select` content, `ContextMenu`, `MenuBar` content, `Popover`, `HoverCard`, and `Tooltip` were on the flat `bg-popover` fallback. All were converted to `glass-thick` in a June 2026 consistency audit, completing uniform glass coverage across every floating overlay. Triggers remain opaque by design.

Additional layout utilities:

- `premium-frame` — baked into the base `Card` component; provides its resting embossed frame. `Card variant="interactive"` adds `premium-frame-interactive` for the primary-tinted hover outline and lift.
- `micro-lift` — subtle hover elevation (`translateY(-2px)`, GPU-safe).
- `liquid-canvas` — fixed-position atmosphere wrapper rendered by `AppLayout`.
- `liquid-canvas-grain` — SVG grain child of the atmosphere layer.

### A11y Correction (Liquid Glass v2)

`backdrop-filter` stripping was previously gated on `prefers-reduced-motion` (incorrect — blur is static). As of ADR-070 it is gated on `prefers-reduced-transparency`, with near-opaque fallbacks. Aurora drift still pauses under `prefers-reduced-motion`.

See [[docs/adr/070-liquid-glass-v2-premium-frontend|ADR-070]] for the full material decision and [[docs/adr/020-glass-system-downgrade-liquid-canvas-removal|ADR-020]] for the prior downgrade context.

### Typography

- **Display**: Fraunces (static weights: 400/600/700, latin subset) — headlines, hero text, stats
- **Body**: Inter (static weights: 400/500/600/700 plus 400 italic, latin subset) — copy,
  labels, form inputs, and monetary values
- **Self-hosted**: WOFF2-only static faces vendored in `src/assets/fonts/` (from Fontsource 5.3.0; ADR-245);
  legacy WOFF fallbacks are not emitted
- **Cold-load preloads**: the build injects hashed WOFF2 preloads for Inter 400 and Fraunces 600,
  the two weights needed for first body and display text. Other WOFF2 weights remain
  CSS-discovered assets.

Previous variable fonts were superseded by static weight selection for performance; both token and Tailwind fallback stacks now start with the installed static family names.

### Motion System (Liquid Glass v2)

Centralized in `apps/frontend/src/lib/motion.ts`:

- **Durations**: press (90ms), fast (150ms), dismiss (200ms), normal (260ms), slow (420ms), page (520ms), reveal (600ms)
- **Easings**: glide, out-expo, and in-out-quart
- **Spring configs**: snappy
- **Reduced-motion**: `useReducedMotion()` hook ensures `prefers-reduced-motion: reduce` compliance
- **Page transitions**: `PageTransition.tsx` (re-added June 2026) — enter-only spring keyed on pathname; no `AnimatePresence` exit to avoid double-rendering Suspense boundaries around lazy routes.
- **Route loading**: 2px top hairline shimmer replaces the old `PageLoader` full-screen spinner.
- **Dialog/alert-dialog**: `dialog-in` / `dialog-out` CSS keyframes with overshoot bezier (`cubic-bezier(0.34, 1.45, 0.64, 1)`); `motion-reduce` disables both. Fixes Tailwind v4 `translate`-property double-offset bug from the prior shadcn recipe.
- **Sidebar selection**: the active row carries a `primary` selection fill. The former framer `ActiveRail` glide was removed with the workspace sidebar ([[docs/adr/180-sidebar-sections-replace-workspaces|ADR-180]]).
- **Chart animations**: Stagger + fade entry (extended to 12 children, was 8); gated by `useReducedMotion()`.
- **Theme crossfade**: `ThemeHydration` wraps the dark-class flip in `document.startViewTransition` (degrades gracefully on unsupported browsers / reduced-motion).

### Charts

Migrated from Recharts to visx + d3 primitives in `apps/frontend/src/components/charts/`:

- `AreaChart.tsx` — time-series area stacks
- `BarChart.tsx`, `StackedBarChart.tsx` — category/recipient breakdown
- `PieChart.tsx`, `DonutChart.tsx` — distributions
- `LineChart.tsx` — multi-line trends
- `Sparkline.tsx` — mini inline charts for cards
- `Candlestick.tsx` — OHLC price action
- `TreemapChart.tsx` — hierarchical spending

All charts consume design tokens directly and respect reduced-motion via Framer Motion integration.

### CSS Architecture: Tailwind v4 (May 2026)

Upgraded to Tailwind CSS v4 (4.2.4) with unified build system:

**PostCSS Configuration** (`apps/frontend/postcss.config.cjs`):

```js
module.exports = {
  plugins: {
    "@tailwindcss/postcss": {},
  },
};
```

Replaced v3's plugin-based config with v4's unified `@tailwindcss/postcss` single plugin. Config resolution automatic.

**CSS Entry Point** (`apps/frontend/src/index.css`):

```css
@import "tailwindcss";
@config '../tailwind.config.ts';
```

The `@import "tailwindcss"` loads entire Tailwind v4 layer system; explicit `@config` ensures deterministic config resolution.

**@apply Restrictions (v4)**:

- Tailwind v4 restricts `@apply` to registered utilities only
- Custom glass/surface class aliases declare full CSS rules instead of @apply
- All `.glass*` variants in `@layer utilities` are now complete declarations

**Typography Optimization**:

- Static font weights (400/500/600), vendored WOFF2 files, instead of variable fonts
- Reduces payload; no visual regression for current design

See [[docs/adr/047-tailwind-v4-migration-dependency-upgrades|ADR-047: Tailwind v4 Migration]] for full migration details.

### Command Palette (Liquid Glass v2)

`components/shared/CommandPalette.tsx` — new ⌘K / Ctrl+K palette (built on `cmdk`). Pure FX,
arithmetic, and ticker-query logic plus the recent-route storage adapter live in
`lib/commandPalette.ts`, while server requests live in `hooks/useCommandPaletteQueries.ts`; the
component owns presentation and navigation only:

- Covers all budgeting and portfolio pages, admin pages (when enabled), theme and settings actions.
- Mounted by `AppLayout` with a topbar `⌘K` trigger button.
- Palette jumps just navigate; a destination inside a hidden sidebar section shows that section ([[docs/adr/180-sidebar-sections-replace-workspaces|ADR-180]]).
- 5 new i18n keys: `commandPalette.*` (en + nl).

### Route Preload (Liquid Glass v2)

`lib/routePreload.ts` owns one ordered page-route metadata manifest with each path, literal
`import()` loader, and admin-gate flag. It derives the hover-preload lookup from that manifest;
`App.tsx` derives stable module-scope `React.lazy()` components and route elements from the same
records:

- `src/build-support/defaultRoutePreload.ts` computes the default Dashboard route's complete static chunk closure at build time and removes chunks already reachable from the HTML entry. Its Vite plugin emits the remaining `modulepreload` links plus hashed WOFF2 preloads for critical Inter 400 and Fraunces 600 assets into production HTML, removing serial discovery round trips on a cold web load.
- The build-time traversal follows only Rollup `imports`. Dynamic locale, AI chat, and motion-feature chunks remain lazy. A missing entry or Dashboard chunk fails the build instead of silently dropping the optimization.
- Sidebar item `onMouseEnter` triggers `routePreload(path)`, warming the chunk before click.
- `App.tsx` creates each lazy component once at module scope and applies `RequireAdmin` only to the
  manifest's six admin routes. Redirects and the catch-all remain explicit routing behavior.
- Errors fall through to the normal lazy path (no UI impact on failure).
- De-duplicated via a `Set` — repeated hover events do not fire multiple fetches.

### Premium v3 (ADR-071, June 2026)

A second June 2026 batch with 18 items. See [[docs/adr/071-premium-v3-effects-toggle|ADR-071]] for the full decision record.

#### Shared Components (new)

| Component          | Location                                 | Purpose                                                                                                                                                                                                                                                                                                                                           |
| ------------------ | ---------------------------------------- | ------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------- |
| `RollingNumber`    | `components/shared/RollingNumber.tsx`    | Odometer digit reels (per-digit 0–9 strips, em-based transforms, keyed from right); reduced-motion → plain span. Replaces `useCountUp` in StatCard/NetSummaryCard hero values.                                                                                                                                                                    |
| `Money`            | `components/shared/Money.tsx`            | `Intl.NumberFormat.formatToParts`-based micro-typography: raised small currency symbol, de-emphasized fraction+separator, and optional explicit signed deltas. Adopted across transaction, account, portfolio, net-worth, and portfolio-tax page values; string formatters remain for translated interpolation, chart callbacks, and input hints. |
| `DeltaPill`        | `components/shared/DeltaPill.tsx`        | Standardized tinted change chip (success/destructive/muted, `invert` prop for spend-down-is-good). Adopted in StatCard `change` prop; portfolio holdings tables and summary cards (StocksPage, CryptoPage unrealized-percent cells; RealEstatePage Total Return ROI subtitle and per-property ROI — B3 complete 2026-06-11).                      |
| `ShortcutsOverlay` | `components/shared/ShortcutsOverlay.tsx` | `?` key opens a glass dialog listing real shortcuts (⌘K, ?, Esc, chart scrub). Mounted in AppLayout. i18n keys: `shortcuts.*`.                                                                                                                                                                                                                    |
| `ChartSkeleton`    | `components/charts/ChartSkeleton.tsx`    | Ghost waveform + shimmer; replaces rectangle skeletons for charts in DashboardPage.                                                                                                                                                                                                                                                               |

#### Chart Interactions (new)

- **Scrub-to-compare**: `scrub.ts` exports `useChartScrub`, `useChartPointer` + `formatScrubDelta`; `ScrubOverlay.tsx` draws the band and readout. AreaChart/LineChart/ComposedChart accept a `scrubbable` prop. Drag (either direction) or click-move-click selects a range that stays until a click, Escape or blur (leaving the chart or switching windows keeps it), shows a Δ readout (abs + %) per series, and suppresses the tooltip meanwhile. Moving chart tooltips and delta pills avoid backdrop blur so pointer movement does not re-rasterize a thick glass surface. Enabled on every price/value-over-time chart; list in [[docs/components/charts#scrub-to-compare-scrubbable-prop]].
- **Synced crosshairs**: `ChartSyncContext.tsx` exports `ChartSyncProvider` + `useChartSync`. Charts sharing a `syncId` under one provider mirror hover (nearest point, with a domain guard so disjoint timelines don't pin to edges). Dashboard time-series share `syncId="dashboard-timeline"`. `ChartSyncProvider` wraps `DashboardPage`. BarChart (MonthlyTrends) excluded — categorical band scale.
- **Sweep reveal**: AreaChart animates a clipPath on mount.

#### Navigation Additions

- **Large-title collapse**: `PageTitleContext` in `contexts/PageTitleContext.tsx`. `PageHeader` registers its title; the topbar shows it (fade/slide) past 96px scroll (separate `titleVisible` state).
- **Keyboard shell structure**: a focus-visible skip link is the first shell control and hands focus to `main#main`. The shared desktop/mobile sidebar menu is a localized `<nav>` landmark; the sidebar trigger and rail share the localized toggle label.
- **Palette v2**: Recents track last ~5 visited routes in `localStorage` (`LOCAL_STORAGE_KEYS.PALETTE_RECENTS = 'vision.palette.recents'`, registered in `lib/localStorage-keys.ts` and added to `LOCAL_STORAGE_EXCLUDED_KEYS` — not backed up). Debounced recipient search (≥2 chars, `SEARCH_DEBOUNCE_MS` = 300ms) deep-links to `/transactions?recipient_id=…&filter_label=…`. "Search transactions for X" action navigates to `/transactions?search=…`; `TransactionsPage` seeds and syncs its search state from that URL param.
- **Animated tab indicator**: `tabs.tsx` rewritten — `Tabs` mirrors active value via React context (both controlled and uncontrolled); `TabsTrigger` renders a framer `layoutId` pill scoped per-tablist via `useId`. Static active background/ring removed in favor of pill. New Tabs consumers must route through the wrapper; existing consumers already do.

#### Materials & Atmosphere (Premium v3)

- **Go-to key sequences**: `hooks/useGoToShortcuts.ts` — `g` then a destination key (900 ms window, inert in inputs); route table (`GO_TO_ROUTES`, derived from the navigation registry in `lib/navigation.ts`) shared with ShortcutsOverlay so the help sheet stays truthful. (A cursor-specular sheen was implemented and removed same-day at user request.)
- **Route-tinted aurora**: `AppLayout` sets `data-tint="wealth"` on `.liquid-canvas` under `/portfolio`, otherwise `"money"` (replaces the `useWorkspace()`-derived `data-workspace`, ADR-180). CSS swaps blob hue emphasis (wealth = gold-led, money = emerald-led).
- **Light-mode paper & ink**: Conservative token deltas in `tokens.css` light block (warmer paper background `oklch(40 36% 96%)`, deeper ink foreground, warmed border/muted). `premium-frame` gains an embossed bottom hairline. `styles/themes.ts` `defaultLight` palette kept mirrored; `themes.test.ts` 4/4 green.
- **`ShaderAurora`** (`components/layout/ShaderAurora.tsx`): Raw WebGL (no external dependency), one fullscreen triangle, 4-octave value-noise fbm tinted from `--primary`/`--accent` CSS vars (re-resolved on theme change via `MutationObserver`). Renders at 0.25× resolution upscaled and additionally capped at 640px wide, ~20 fps cap (ADR-261), single static frame under `prefers-reduced-motion`, rAF-paused when `document.hidden`. Any WebGL creation failure silently leaves the CSS blobs (always rendered underneath) as the fallback. Mounted in `AppLayout` only when the _effective_ visual-effects tier (ADR-075) is `'enhanced'`.

#### Visual-Effects Tier Model (ADR-075, supersedes ADR-071 boolean)

`AppSettings.visualEffects: 'reduced' | 'standard' | 'enhanced'` (default `'standard'`) + `AppSettings.autoAdaptDisplay: boolean` (default `true`) persisted in the settings store and applied on dialog Save in **Settings → Appearance** (`AppearanceTab.tsx`).

**Tier semantics**: `reduced` = no backdrop-filter glass + no liquid canvas; `standard` = animated CSS aurora blobs + glass; `enhanced` = adds `ShaderAurora` (WebGL) + Electron vibrancy. A successfully built shader marks `fx-webgl-live` and freezes the CSS blobs as a static fallback, leaving one live animator; failed initialization or context loss removes that marker and restores CSS drift. **Effective tier**: `reduced` when `autoAdaptDisplay` is on and the window is on a large display (`screen.width × screen.height × devicePixelRatio² > 6,000,000` px), otherwise the chosen tier.

**Session-scoped override (ADR-075 addendum, 2026-06-12)**: The Appearance-tab tier Select shows the **effective tier currently in use**, not the synced preference. `settingsStore` carries `sessionTierOverride` outside `appSettings` — never persisted, cleared on restart. `resolveEffectiveTier` accepts it as an optional 4th argument and uses it to replace the auto-adapt cap while `autoAdaptDisplay && isLargeDisplay`; on a small display or after a restart the synced preference governs. `DashboardSettingsDialog` stages a `tierSelection` value and routes it on Save: capped display → `sessionTierOverride` (picking `'reduced'` clears it); uncapped display → synced `visualEffects` + override cleared; toggling auto-adapt clears the override. `useVisualEffectsTier` reads the override from the store. 4 new tests (17 total in `visualEffects.test.ts`).

**New files introduced by ADR-075**:

- `lib/visualEffects.ts` — `isLargeDisplay()` + `resolveEffectiveTier()` (4-arg)
- `hooks/useVisualEffectsTier.ts` — resize listener + 5s property-read poll; reads `sessionTierOverride`
- `components/layout/VisualEffectsController.tsx` — tags `<html>` with `fx-reduced` / `fx-static-atmosphere`

`ShaderAurora` backing store is additionally capped at 640px wide (`MAX_CANVAS_WIDTH`). The gate moves from a boolean in `AppLayout` (`enhancedEffects === true`) to a check against the _effective_ tier (`=== 'enhanced'`). See [[docs/adr/075-visual-effects-tiers-display-adaptation|ADR-075]] and [[docs/adr/020-glass-system-downgrade-liquid-canvas-removal|ADR-020]] for the GPU-budget rationale.

i18n keys added: `settings.appearance.visualEffects`, `settings.appearance.visualEffects.reduced|standard|enhanced`, `settings.appearance.visualEffectsHint`, `settings.appearance.autoAdaptDisplay`, `settings.appearance.autoAdaptDisplayHint`, `settings.appearance.visualEffectsAutoNote`, `settings.appearance.visualEffectsOverrideNote`. Removed: `settings.general.enhancedEffects`, `settings.general.enhancedEffectsHint`.

#### Perceived Speed (Premium v3)

- **Per-widget dashboard hydration**: The all-queries loading gate in `DashboardPage` is gone. Each section (stats, chart widgets, recent table) renders its own skeleton keyed to its own query's loading state. `ChartSkeleton` replaces rectangle placeholders for chart cards.
- **Optimistic CREATE**: `useCreateTransaction` in `hooks/useTransactions.ts` inserts a temp negative-id row (`id: -Date.now()`) at the head of plain `['transactions']` caches on `onMutate`; swaps temp→server row on `onSuccess`; removes row and rolls back on `onError`; calls `onSettled` invalidation to restore true ordering and filtering. `['transactions-virtual']` is still deliberately excluded (virtual list mirrors first-page cache into local state). 6 tests total in `useOptimisticTransactions.test.tsx`.

#### Component Hierarchy (updated)

```
AppLayout
├── VisualEffectsController (renders null; tags <html> fx-reduced / fx-static-atmosphere — ADR-075)
├── LiquidCanvas (fixed atmosphere layer)
│   ├── CSS aurora blobs (always rendered)
│   └── ShaderAurora (WebGL, only when effective tier = 'enhanced')
├── Topbar (scroll-linked ::before + ⌘K trigger + page title collapse)
├── CommandPalette (⌘K, all pages + theme/settings + palette v2 recents+search)
├── ShortcutsOverlay (? key, glass dialog)
├── AppSidebar (sections, NavItemBadge counts)
├── PageTransition (enter-only spring)
└── Routes (each page wrapped in per-widget skeleton pattern)
```

### Read-only income accounting role

Transaction and edit dialogs disclose the read-only accounting role. Canonical active summaries
and the additive archived income projection retain transaction-date conversion, while ordinary
income, gain and tax calculations exclude income already represented by acquired units. The import
session keeps bounded source metadata and validates fresh reviews after remount. There is no added
income summary panel or public XML reference control. See
[[docs/adr/188-proved-in-kind-income-recognition|ADR-188]], [[docs/features/portfolio]] and
[[docs/features/portfolio-import]].

## Related Documentation

- [[docs/adr/075-visual-effects-tiers-display-adaptation|ADR-075: Visual-Effects Tiers and Per-Display Auto-Adaptation]] (2026-06-12)
- [[docs/adr/071-premium-v3-effects-toggle|ADR-071: Premium v3 — Numbers, Chart Interactions, and Enhanced-Effects Toggle]] (June 2026; enhancedEffects boolean superseded by ADR-075)
- [[docs/adr/070-liquid-glass-v2-premium-frontend|ADR-070: Liquid Glass v2 Premium Frontend Overhaul]] (June 2026)
- [[docs/adr/017-liquid-glass-aesthetic-design-system|ADR-017: Liquid Glass Aesthetic]]
- [[docs/adr/018-visx-d3-chart-migration|ADR-018: visx/d3 Chart Migration]]
- [[docs/adr/019-framer-motion-adoption|ADR-019: Framer Motion Adoption]]
- [[docs/adr/020-glass-system-downgrade-liquid-canvas-removal|ADR-020: Glass System Downgrade & Liquid Canvas Removal]] (superseded in implementation by ADR-070)
- [[docs/adr/047-tailwind-v4-migration-dependency-upgrades|ADR-047: Tailwind v4 Migration & Dependency Upgrades]]
- [[docs/components/ui-components|UI Components]]

## Component Hierarchy

```
App
├── QueryClientProvider
│   └── QueryClient
├── SettingsPreloadProvider
│   └── ThemeProvider
│       └── ThemeHydration
│       └── SettingsProvider
│           └── AppSettingsProvider
│               └── BelgianTaxProfileProvider
│                   └── LanguageHydration
│                       └── TooltipProvider
│                           └── ErrorBoundary
│                               ├── Sonner
│                               └── RouterProvider
│                                   └── UnsavedChangesProvider
│                                       └── AppLayout
│                                       ├── VisualEffectsController (null render; html class mgr — ADR-075)
│                                       ├── LiquidCanvas (fixed atmosphere layer)
│                                       ├── Topbar (scroll-linked ::before + ⌘K trigger)
│                                       ├── CommandPalette (⌘K, all pages + theme/settings)
│                                       ├── AppSidebar (sections, NavItemBadge counts)
│                                       ├── PageTransition (enter-only spring)
│                                           └── Routes
│                                               ├── Budgeting (/, /transactions, etc.)
│                                               └── Portfolio (/portfolio/*)
```

`App.tsx` uses a React Router data router because route blocking is unavailable
to declarative `BrowserRouter`. `UnsavedChangesProvider` owns the single
`useBlocker` and `beforeunload` listeners. Forms register a boolean dirty state
through `useUnsavedChanges`; pathname changes show the localized leave/stay
confirmation, while query-only state updates remain unblocked. Successful
workflows that navigate before their dirty state settles call the provider's
one-shot bypass immediately before that navigation.

## Key Patterns

### 1. Code Splitting with Route Preload

All pages are lazy-loaded using the shared route metadata manifest:

```typescript
// lib/routePreload.ts — one record owns path, loader, and admin gating
const appRouteManifest = [
  { path: "/", loader: () => import("./pages/DashboardPage"), admin: false },
];
const routeLoaders = Object.fromEntries(
  appRouteManifest.map(({ path, loader }) => [path, loader]),
);
// App.tsx maps the manifest to module-scope lazy components and <Route> elements.
// AppSidebar onMouseEnter: routePreload('/') — warms chunk before click
```

### 2. React Query Configuration

```typescript
const queryClient = new QueryClient({
  defaultOptions: {
    queries: {
      staleTime: 30_000,
      gcTime: 5 * 60_000,
      refetchOnWindowFocus: false,
      retry: 1,
    },
  },
});
```

Active portfolio summaries are server state. `usePortfolio` combines investment metadata and CRUD
transactions with `usePortfolioSummaryQuery`; it gates active display on the canonical query's
loading/error state. `usePortfolioSummaries` preserves ordinary transaction arrays for editing,
while active holdings, custody-aware quantities and gains come from the server. Since 2026-10-19
archived holdings also use server summaries (`useAllHoldingsSummaryQuery`, `active=false`); the
browser computes no portfolio figures ([[docs/adr/216-server-owned-domain-calculations|ADR-216]]). See [[docs/features/portfolio#Per-account breakdown in portfolio summary (ADR-108 partitioned P&L, 2026-08-10)|Portfolio summary ownership]].

### 3. API Client Pattern

- Automatic retry with exponential backoff
- Request cancellation support
- Timeout handling (30s default)
- Error transformation

## API Communication

Frontend to Backend request/response flow with React Query integration.

```plantuml
@startuml
!theme plain
skinparam linetype ortho
skinparam nodesep 40
skinparam ranksep 60

actor "User" as User

package "Frontend (React)" {
  class Browser
  class useTransactions
  class useCategories
  class ApiClient {
    +timeout: 30s
    +retry: 2 attempts
  }
}

cloud "HTTP/JSON" as Network

package "Backend (Express)" {
  class ExpressRoutes
  class TransactionRoutes
  class CategoryRoutes
}

database "SQLite" as DB

User --> Browser : Action
Browser --> ApiClient : API Call
ApiClient --> Network : HTTP
Network --> ExpressRoutes : Request
ExpressRoutes --> TransactionRoutes : Route
TransactionRoutes --> DB : SQL
DB --> TransactionRoutes : Result
TransactionRoutes --> Network : JSON
Network --> ApiClient : Response
ApiClient --> Browser : Data
Browser --> User : UI Update

note right of ApiClient
  Request timeout: 30s
  Max retries: 2
  Exponential backoff
end note

@enduml
```

## Transaction Creation Flow

Sequence diagram showing how a transaction is created from frontend to database.

```plantuml
@startuml
!theme plain
skinparam participantSpacing 12
skinparam ranksep 40
skinparam linetype ortho

actor "User" as User

participant "TransactionPage" as Page
participant "useTransactions" as Hook
participant "ApiClient" as API
participant "Express Routes" as Routes
participant "TransactionRepository" as Repo
database "SQLite" as DB

User -> Page : Submit Form
Page -> Hook : createTransaction(data)
Hook -> API : POST /api/transactions
API -> Routes : POST /transactions
Routes -> Repo : create(transaction)
Repo -> DB : INSERT
DB -> Repo : RETURNING *
Repo -> Routes : transaction
Routes -> API : JSON
API -> Hook : Transaction
Hook -> Page : update
Page -> User : Show success

@enduml
```

## Use Case Diagram

Overview of all user interactions with the system.

```plantuml
@startuml
!theme plain
skinparam linetype ortho
skinparam nodesep 30
skinparam ranksep 45
left to right direction

actor "User" as User

package "Budgeting" {
  usecase "View Dashboard" as UC1
  usecase "Manage Transactions" as UC2
  usecase "Import CSV" as UC3
  usecase "View Statistics" as UC4
}

package "Portfolio" {
  usecase "Manage Investments" as UC5
  usecase "View Watchlist" as UC6
  usecase "Net Worth" as UC7
}

package "Planning" {
  usecase "Planned Payments" as UC8
  usecase "Recurring Detection" as UC9
}

package "Tax" {
  usecase "Tax Overview" as UC10
  usecase "Deductions" as UC11
}

User --> UC1
User --> UC2
User --> UC3
User --> UC4
User --> UC5
User --> UC6
User --> UC7
User --> UC8
User --> UC9
User --> UC10
User --> UC11

note right of UC3
  CSV from banks:
  Belfius, Revolut, KBC, etc.
end note

note right of UC9
  AI-assisted pattern detection
end note

@enduml
```

## Transaction State Diagram

Transaction lifecycle and categorization states.

```plantuml
@startuml
!theme plain
skinparam linetype ortho
skinparam stateDimension 90, 50

title Transaction States

[*] --> Active : create()

state Active {
  state Categorized
  state Uncategorised
}

Active --> Categorized : assignCategory()
Active --> Uncategorised : (no category)

Categorized --> Categorized : changeCategory()
Uncategorised --> Categorized : assignCategory()

Active --> [*] : delete()

note right of Uncategorised
  Filter: ?uncategorised=true
end note

@enduml
```

## Chart Library Architecture (Phase 9)

The frontend implements a low-level chart library using **visx + d3** primitives, replacing Recharts.

### Chart Components

Located in `apps/frontend/src/components/charts/`:

**Primitive Chart Components:**

- `AreaChart.tsx` — Stacked time-series areas (DashboardPage, StatisticsPage)
- `BarChart.tsx` — Grouped or stacked bars (StatisticsPage, DashboardPage)
- `StackedBarChart.tsx` — Multi-series bar stacks (PortfolioPage)
- `PieChart.tsx` — Basic pie distribution (StatisticsPage)
- `DonutChart.tsx` — Donut/ring distribution (StatisticsPage)
- `LineChart.tsx` — Multi-line trends (PortfolioPage, WatchlistPage)
- `Sparkline.tsx` — Mini inline sparklines (StatCard, tables)
- `Candlestick.tsx` — OHLC price action (StocksPage, CryptoPage)
- `TreemapChart.tsx` — Hierarchical spending breakdown (StatisticsPage)

**Shared Chart Components:**

- `ChartTooltip.tsx` — Shared tooltip renderer (design-token colors)
- `ChartLegend.tsx` — Shared legend component (keyboard accessible)
- `ChartAxis.tsx` — Shared axis renderer (x, y with token-based styling)

### Design Token Integration

All charts consume `apps/frontend/src/styles/tokens.css`:

- **Colors**: Emerald + gold + supporting palette (semantic, not hardcoded)
- **Typography**: Fraunces (display), Inter (body)
- **Spacing**: Clamp-based responsive margins from token system
- **Motion**: Framer Motion animations check `useReducedMotion()` and disable if needed

### Accessibility

- SVG `role="img"` + `aria-label` for chart purpose
- Tooltips & legends keyboard-accessible (tab, arrow keys)
- Color-blind palette support (deuteranopia, protanopia)
- Reduced-motion fully honored: no animation if `prefers-reduced-motion: reduce`

### Performance

Charts receive full-resolution daily data. LTTB was removed after the historical ADR-008 design because multi-thousand-point SVG paths remained practical and downsampling could preserve isolated price needles preferentially; see [[docs/performance/chart-downsampling|Chart Downsampling]].

### Migration Impact

- **Bundle savings**: ~35kb gzipped (Recharts ~50kb → visx ~15kb)
- **Visual cohesion**: Charts inherit liquid-glass aesthetic tokens
- **Implementation effort**: All chart consumers rewritten to use new primitives
- **No data model changes**: API contracts unchanged; chart data format preserved

See [[docs/adr/018-visx-d3-chart-migration|ADR-018: visx/d3 Chart Migration]] and [[docs/components/charts|Chart Primitives]] for details.

## Diagram Source Files

The raw PlantUML source files are stored in `docs/diagrams/`:

**Frontend Architecture:**

- `frontend-component-structure.puml` - UI components and features
- `frontend-state-management.puml` - Context providers and hooks
- `frontend-data-flow.puml` - API layer and data flow
- `frontend-pages-routes.puml` - Route structure and pages
- `transaction-creation-sequence.puml` - Transaction create flow
- `use-case-diagram.puml` - User interactions overview
- `transaction-state.puml` - Transaction lifecycle states

Recent update note (2026-04-10):

- Shared table architecture now uses `VirtualDataTable` with extracted `ColumnFilter` and explicit source-row identity (`sourceIndex`) mapping semantics ([[apps/frontend/src/components/shared/ColumnFilter.tsx]], [[apps/frontend/src/components/shared/VirtualDataTable.tsx]], [[apps/frontend/src/pages/TransactionsPage.tsx]], [[apps/frontend/src/pages/RecipientsPage.tsx]]).

**System-Wide:**

- `api-communication.puml` - Frontend to Backend communication
- `system-architecture.puml` - Full system overview
- `deployment-architecture.puml` - Deployment diagram

**Backend Flow Diagrams:**

- `import-pipeline.puml` - CSV import flow
- `import-sequence.puml` - Detailed import sequence
- `currency-conversion-flow.puml` - Exchange rate conversion
- `price-provider-flow.puml` - Investment price updates
- `recurring-detection-flow.puml` - Recurring transaction detection
- `materialized-view-flow.puml` - Materialized view refresh
- `recipient-merge-sequence.puml` - Recipient merge workflow
- `planned-transaction-state.puml` - PlannedTransaction lifecycle

## Regenerating Diagrams

To regenerate these diagrams after code changes:

1. Review the relevant source files
2. Update the PlantUML source in the respective `.puml` file
3. The diagrams in this document will render the updated content

---

## Design System & Theming

The frontend uses a token-based theming system with runtime color palette swapping via CSS variables.

### Tokens & Palette System

**Location**: `apps/frontend/src/styles/` with `themes.ts` as the source of truth for color values.

- **tokens.css**: HSL-component CSS variables (`--primary-h`, `--primary-s`, `--primary-l`, etc.). Also defines always-present **gain/loss semantic tokens**: `--gain` (classic gold) and `--loss: var(--destructive)` (classic red). Gain is `36 74% 33%` in the default light theme, a deeper gold than `--accent` that meets WCAG AA for text, and `var(--accent)` in dark mode and in the other variants. These are the baseline values; `skin-v2.css` overrides them to Okabe-Ito green/orange when colorblind mode is active.
- **themes.ts**: Five variant definitions with light/dark sub-palettes
  - `default` (emerald + gold) — Apple liquid glass
  - `dracula` (purple + pink) — Dark-optimized moody
  - `solarized` (yellow-green + blue) — High contrast, reading-friendly
  - `nord` (frost blue + aurora) — Arctic-inspired calm
  - `high-contrast` (navy + neon green) — WCAG AAA accessibility

### Gain / Loss Semantic Tokens (2026-06-24)

`--gain` and `--loss` are app-wide semantic CSS tokens for financial positive/negative values. They live in `tokens.css` and are the single source of truth for all gain/loss coloring — text, backgrounds, gradients, borders, charts, and glass trend indicators all consume them.

| Mode                                     | `--gain` resolves to                                                                                     | `--loss` resolves to                     |
| ---------------------------------------- | -------------------------------------------------------------------------------------------------------- | ---------------------------------------- |
| Classic (default, `.skin-v2` absent)     | `36 74% 33%` — AA gold in the default light theme; `var(--accent)` in dark mode and the other variants   | `var(--destructive)` — variant-aware red |
| Colorblind-safe (`.skin-v2` on `<html>`) | Okabe-Ito green `#009E73`                                                                                | Okabe-Ito orange/vermillion `#D55E00`    |

The toggle is controlled by `AppSettings.colorblindGainLoss` (default `false`) via **Settings → Appearance → Accessibility → Gain & loss colors**. See [[docs/features/appearance#gain--loss-colors--accessibility-setting-2026-06-24|Appearance — Gain & Loss Colors]].

**Tailwind color utilities** (registered in `tailwind.config.ts`):

```ts
gain: 'hsl(var(--gain) / <alpha-value>)',
loss: 'hsl(var(--loss) / <alpha-value>)',
```

Enables utilities such as `text-gain`, `text-loss`, `bg-gain/12`, `bg-loss/12`, `from-gain/20`, `ring-loss/25`, `border-loss/30`. All follow the toggle automatically.

> [!warning] Contributor rule
> Any gain/loss-semantic color must use the `gain`/`loss` Tailwind utilities or `hsl(var(--gain))`/`hsl(var(--loss))` in CSS/inline styles. Never use raw `text-success`, `text-destructive`, `text-accent`, or hardcoded hex values for gain/loss meaning. Generic status/error/delete UI is unaffected and continues to use `--destructive`/`--success`.

### Runtime Palette Application

`applyThemePalette(variant, mode, root)` in `themes.ts` updates all CSS variables on the document root, enabling instant theme switching without CSS rebuilding. It also records the variant as `data-theme-variant` on the root, which `tokens.css` uses to keep the default theme's light gain gold off the other variants.

> [!info] Inline-token constraint
> `applyThemePalette()` writes color tokens (`--background`, `--card`, `--primary`, `--accent`, `--destructive`, etc.) as **inline styles** on `document.documentElement`. Inline styles beat any external stylesheet. `skin-v2.css` therefore overrides only `--gain` and `--loss`, which `applyThemePalette()` does NOT set — those two tokens are safe to override from CSS.

### FOUC Prevention

`public/theme-boot.js`, a render-blocking classic script in the `index.html` head, selects light/dark
and applies a validated three-token boot palette before first paint. It is an external file because
the packaged CSP (`script-src 'self'`) blocks inline scripts. In follow-system mode it re-resolves
`prefers-color-scheme` instead of trusting the last run's theme, and it applies the boot palette only
for the theme it was saved under. `theme-flash.ts` then applies the complete palette before React
mounts, and the settings store starts from the class the boot script set. `ThemeHydration` refreshes
`vision_theme`, `vision_theme_mode` and the boot palette whenever mode or variant changes. This
prevents both a base theme flash and the former pre-mount re-tint of the static boot placeholder.

### Settings Integration

`ThemeHydration` in `stores/hydration/ThemeHydration.tsx` tracks current variant and mode, applies palette to DOM on change, and persists user preference to backend `theme_settings` via 500ms debounced API calls. It is a Zustand hydration and effects bridge, not a React context.

**Related Diagrams & Code**:

- [[apps/frontend/src/styles/themes.ts|Theme Variants Source]]
- [[apps/frontend/src/styles/tokens.css|CSS Tokens]]
- [[apps/frontend/src/styles/skin-v2.css|skin-v2 overrides]]
- [[apps/frontend/tailwind.config.ts|Tailwind Config]]
- [[apps/frontend/src/stores/hydration/ThemeHydration.tsx|Theme hydration bridge]]
- [[docs/adr/025-theme-variant-system|ADR-025: Theme Variant System]]
- [[docs/adr/104-skin-v2-dense-fintech-visual-redesign|ADR-104: skin-v2 / gain-loss tokens]]
- [[docs/features/appearance|Appearance Feature]]

---

**Related Documentation**

- [[docs/adr/075-visual-effects-tiers-display-adaptation|ADR-075: Visual-Effects Tiers and Per-Display Auto-Adaptation]] (2026-06-12)
- [[docs/adr/071-premium-v3-effects-toggle|ADR-071: Premium v3 — Numbers, Chart Interactions, and Enhanced-Effects Toggle]] (June 2026; enhancedEffects boolean superseded by ADR-075)
- [[docs/adr/070-liquid-glass-v2-premium-frontend|ADR-070: Liquid Glass v2 Premium Frontend Overhaul]] (June 2026)
- [[docs/adr/017-liquid-glass-aesthetic-design-system|ADR-017: Liquid Glass Aesthetic]]
- [[docs/adr/018-visx-d3-chart-migration|ADR-018: visx/d3 Chart Migration]]
- [[docs/adr/019-framer-motion-adoption|ADR-019: Framer Motion Adoption]]
- [[docs/adr/020-glass-system-downgrade-liquid-canvas-removal|ADR-020: Glass System Downgrade & Liquid Canvas Removal]]
- [[docs/adr/025-theme-variant-system|ADR-025: Theme Variant System]]
- [[docs/architecture/backend-architecture|Backend Architecture]] - Backend diagrams
- [[docs/api/index|API Documentation]] - API endpoint details
- [[docs/components/index|Components]] - Component documentation
- [[docs/components/charts|Chart Primitives]] - Chart library documentation
- [[docs/components/layout|Layout Components]] - AppLayout, AppSidebar, CommandPalette, PageTransition
- [[docs/components/hooks|Hooks]] - Custom hooks reference (see useTransactions optimistic mutations)
- [[docs/reference/code-patterns#motion-consumer-pattern-phase-9|Motion Consumer Pattern]]
- [[docs/reference/code-patterns#surface-shell-pattern-phase-9|Surface Shell Pattern]]

### Calm information hierarchy

[[docs/adr/172-calm-information-hierarchy|ADR-172]] makes supporting StatCards neutral and thin by default, with explicit primary emphasis for selected totals. It separates visual importance from click affordance and removes repeated decoration on ordinary chart panels. Shared section, badge and table typography supports scanning; semantic colors, glass tiers and focus indicators remain unchanged. See [[docs/components/ui-components|UI components]] for the component contract.

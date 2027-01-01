---
title: Architecture Decision Records Index
type: adr-index
status: active
date: 2027-01-01
updated: 2027-01-01
last_modified: 2027-01-01
tags: [adr, index, architecture, decisions, phase-1, phase-4, phase-5, phase-6, phase-7, security, dependency-slim-down, container-hardening, docker, backup, encryption, aead, aes-256-gcm, codeql, dependabot, rate-limiting, tailwind-v4, css-architecture, dependencies, ai, streaming, useSyncExternalStore, bug-hunt, recovery-hardening, updated-at-constraints, concurrent-backup, ci-cd, secrets-scanning, supply-chain-security, gitleaks, deps-audit, trivy-scan, docker-compose-sync, named-volumes, data-loss, tags, tagging, transaction-tags, orthogonal-dimension, belgian-tax, exemption-brackets, own-home-credits, taxable-income-sources, audit-2026-05-11, disabled-dependents, regional-autonomy-factor, property-tax-centimes, etf-tob, reynders-routing, as-filed, audit-log, comparison, trend-strip, may-2026-audit, monetary-precision, decimal-enforcement, tx-hash-dedup, race-safe-dedup, portfolio-precision, import-precision, forecast-precision, timezone-consistency, snapshot-valuation-parity, fixed-income-accrual, real-estate-appreciation, net-worth-reconciliation, live-overlay, valuation-freshness, price-history, binance, quote-backfill, gap-fill, daily-granularity, sparsity, densify, saved-custom-parsers, custom-parser-configs, named-parsers, bank-label, generic-adapter-fallback, route-service-boundary, lint-enforcement, mv-recipient-monthly-drop, shared-utils, banker-rounding, global-rate-limiter, trusted-proxies, vision-dev, zip-bomb, response-cap, liquid-glass-v2, glass-materials, atmosphere-layer, command-palette, optimistic-updates, route-preload, premium-v3, rolling-number, money-typography, chart-scrub, chart-sync, shader-aurora, enhanced-effects, visual-effects-tiers, auto-adapt-display, fx-reduced, webgl, electron-native, macos, ipc, hiddeninset, vibrancy, system-accent, native-menu, dock-badge, csv-open-with, electronapi, june-2026, fx-attribution, historical-rates, ecb-full-history, purchase-date-rates, asset-gain, fx-gain, value-fx-neutral, portfolio-import, instrument-matching, type-normalizer, kind-discriminator, migration-0040, migration-0041, adr-078, adr-081, adr-082, monte-carlo, portfolio-projection, fundamentals-scorecard, chart-builder, technical-indicators, pillar-c, macro, macroeconomic, fred, dbnomics, eurostat, provider-pinned, db-data-editor, adr-101, xmin, optimistic-concurrency, audit-trail, skin-v2, dense-fintech, visual-redesign, feature-flag, theming, css-scoping, unlayered-css, inline-token-constraint, apple-refined, jewel-emerald, refined-geometry, glass-differentiation, hairlines, tabular-nums, press-feedback, motion-spring, insight-agent, anomaly-agent, detection-layer, narration-layer, insightsDigest, no-external-calls, ollama, native-runtime, postgresql-18, adr-110, adr-111, adr-112, adr-113, recurrence, adr-130]
description: "Architecture Decision Records documenting significant technical choices and their rationale. 2026-12-08: ADR-276 (phase 2 of the de-website refactor: the ported JavaScript runtime leaves the backend — typed Swift values and typed-initializer `ValidationError` decoding replace `JSValue`/`Zod` in the area cores, a typed Instant/CalendarDay layer over Date/Calendar/DateComponents replaces the epoch-millisecond JS-Date model, `Nullable` retires from the app runtime, and the load-bearing JS byte-contracts — `JSON.stringify` stored-JSON text, CSV parser-rule regex semantics — stay in named compatibility codecs; supersedes the JS-runtime record of ADR-275 decision 3). 2026-12-08: ADR-274 (maximal Swift language-level safety: warnings as errors and every adoptable Swift 6.2 upcoming feature per target in Package.swift, defaultIsolation(MainActor) for the UI targets, typed throws(DatabaseError) on the SQLite statement/connection path, the five mutex-guarded caches converted to Mutex-backed checked Sendable with stress tests, the raw FFI contained by strict lint rules with the SQLITE_TRANSIENT bitcast in one documented constant and defer-covered handle lifetimes, a generated NativeTextKey type behind 3300 converted localization call sites, public-API Sendable and switch-exhaustiveness ratchets, and a required ThreadSanitizer CI job; ADR-252's two open items are closed). 2026-12-06: ADR-273 (the Swift backend ports the Bun response caches: /api/info figures, statistics pivots, investments list and bulk, the recurring and outlier detector memos and the forecast payload memo; a hit needs its TTL unexpired and the write stamp — the single connection plus sqlite3_total_changes — unchanged, so the serialized actor replaces the mutation funnels' clears and the in-flight deduplication; corpus parity holds because every replayed write bumps the stamp). 2026-12-06: ADR-272 (the Swift app ships no Bun: every operation it calls, the migrations and the database-file operations run in-process; no loopback HTTP; vision:// share links; the TypeScript backend and Electron are deprecated, fixes only, removal in a later ADR). 2026-11-26: ADR-271 (Settings › Privacy in the Swift app: offline mode, per-source switches, price refresh interval, daily or manual update check, AI on this Mac only; enforced by the Bun backend, the Swift backend and the Swift shell from app_settings; the 1.1.1.1 probe is removed). 2026-11-06: ADR-270 (the Swift app's backend is ported to Swift as an in-process library with no HTTP server and no new dependencies; the generated client routes ported operations in-process and the rest to the bundled Bun backend; same SQLite file, pragmas, SQL functions and persistence contracts; amends ADR-269 decision 3). 2026-11-05: ADR-269 (restart the Swift port, frontend first, compiled in CI; supersedes ADR-254), ADR-268 (budget imports start on Detect automatically; built-in bank signatures shared with the adapters, a saved parser fits when its mapped columns are in the header, ambiguous files wait for a manual choice), ADR-267 (classify holdings by hand; manual values win over imports; a whole ETF without a holdings document can be classified; amends ADR-150), ADR-266 (Insights opens on All time; Last 24 months is ?window=24m; supersedes ADR-131's default). 2026-11-03: ADR-263 (SQLite replaces PostgreSQL; one SQLite file, exact decimal text with decimal.js functions, PostgreSQL month arithmetic, a verified one-time script for 2.0.0 data), ADR-264 (desktop computes calendar days in the Mac's time zone), ADR-265 (Vision 2.0 compatibility code retired; transition script kept in Git history at dd4cc71). 2026-10-29: ADR-262 (app role gets MAINTAIN so admin VACUUM runs). 2026-10-28: ADR-255 (cheaper full effects; Full effects is now auto|on|off, default auto — ADR-244's off-by-default boolean is amended), ADR-256 (Electron memory, boot bundle, idle renderer work), ADR-257 (ledger scroll, squircle clips, page transitions), ADR-258 (chart entrances on the compositor, compositor diagnostics), ADR-259 (reduced tier turns glass filters off), ADR-260 (ledger card material on a childless pseudo-element). 2026-10-26: ADR-254 stops the Swift port and removes it from main (ADR-249, 250, 252 superseded; Electron/TypeScript is the only desktop app). 2026-10-25: ADR-246 (Apple Foundation Models through the vision-apple-ai helper). 2026-10-20: ADR-229 removes the OpenAI API route, the Codex experiment and AgentCloak (Ollama is the AI backend). ADR numbers 232, 241 and 243 are intentionally unused. 2026-07-11: ADR-110 NEW (detection-layer/narration-layer split for local-LLM insights — deterministic detection runs auto on page load, local-LLM narration gated behind an explicit click; scheduled background narration rejected as unprompted inference on unknown hardware, scoped to narration only; Statistics-panel + button-badge surfacing, no new dashboard banner/card; server-side pre-call so the model only narrates; ADR-024 no-external-calls guarantee + fetch-spy CI test extended to the narration tool). 2026-07-10: ADR-107 (Accounts budgeting UX remake — one anchor+delta balance definition on every surface with provenance lines, reconcile-as-a-flow, grouped hub, new /accounts/:id running-balance ledger route; look-changing scope user-signed-off) + ADR-108 (Portfolio accounts v2 — whole-lot broker tagging: every lot belongs to one broker account, sells consume same-broker lots, transfers are re-tags carrying basis; per-broker positions AND P&L as parity-tested partitions of the global engine; trade cash legs + moveHoldingService + snapshot value_by_account walk deleted; brokerage cash-statement import path kept and fixed; retires VITE_ENABLE_PER_ACCOUNT_HOLDINGS; supersedes UI scope of ADR-090/091/095/100/103); ADR-088/089/094/103 addenda — accounts-rewrite decisions D1–D5 (normalized implicit minting + case-insensitive identity + lifecycle + contract runbook; multi_currency_cash activated as per-currency balance series; guarded opening-balance anchor via transfer_source='opening'; per-account holdings flag committed to flip default-on as rewrite Phase E behind an 8-item prerequisite gate); round 2 same day D6–D9 — ADR-095 addendum (instrument-less brokerage rows → signed cash row), ADR-060 addendum (NUMERIC(18,4) domain money precision, widen siblings), ADR-109 NEW (flat investments schema canonical, one-time legacy conversion, supersedes ADR-004), D9 recurrence badge-only confirmed (TODO-level). 2026-06-23: ADR-105 (Apple-refined visual pass — bakes refined geometry + jewel accent + differentiated glass shadows into the BASE design, no flag; --radius 0.625rem; Card rounded-[0.75rem]; glass-regular vs glass-elevated shadow differentiation; jewel emerald primary/ring/sidebar-primary/sidebar-ring light 164 78% 26% / dark 160 74% 52%; ease-out-quint + ease-out-expo → cubic-bezier(0.32,0.72,0,1); press-feedback:active scale 0.97; tabular-nums letter-spacing -0.006em; 0.5px hairlines on glass-regular/premium-frame/glass-thin at @media min-resolution:2dppx; aurora/glass/hover/typography kept; VITE_SKIN_V2 gain/loss flag independent and unaffected; label-opacity text hierarchy deferred). ADR-104 (Dense-fintech visual skin behind a flag — ships the \"skin-v2\" redesign as CSS scoped under :root.skin-v2, toggled by VITE_SKIN_V2 (default OFF); applySkinV2Class() called pre-render; localStorage override + window.__setSkinV2 for dev comparison; UNLAYERED CSS wins over Tailwind layers; critical constraint: applyThemePalette() writes color tokens as inline styles — only structural tokens freely overridden from CSS; Phases 0–2 CSS-only implemented; Phase 3 component wiring in progress). 2026-06-20: ADR-103 (Gate per-account holdings UI behind a flag — VITE_ENABLE_PER_ACCOUNT_HOLDINGS default off). 2026-06-18: ADR-101 (Admin DB data editor — JetBrains-style table browser/editor under /admin/db/:table; 3 new admin endpoints (schema/rows/mutate); xmin optimistic concurrency; dryRun SQL preview; db_editor_audit table (migration 0059); matview auto-refresh on transactions/recipients/categories; bypass-domain-validation caveat documented). 2026-06-17: ADR-082 (Macroeconomic Indicators Data Vertical — adds FRED, Eurostat, and DBnomics macro adapters to the research aggregation layer; macro series are provider-pinned, never raced; two new endpoints GET /api/research/macro/search and GET /api/research/macro/series; storage boundary preserved: in-memory cache only, never persisted; keyless degradation to Eurostat catalog + DBnomics when FRED_API_KEY absent; Chart Builder unified search now surfaces Economic data alongside Markets results). 2026-06-16: ADR-081 (Research Analytics & Forecasting Expansion — delivers deferred Pillar C via Monte Carlo portfolio projection engine (drift/risk decoupled: RISK from aggregate NAV daily-return history, DRIFT per-holding blend of historical mean + forward analyst inputs via forwardBlend; parametric and block-bootstrap simulators; non-persisted, seeded PRNG; POST /api/research/portfolio-forecast); deepens Pillar B with freeform Chart Builder at /research/charts (multi-symbol, dual-axis, candlesticks, SMA/EMA/Bollinger/RSI/MACD client-side, presets, localStorage layout); deepens Pillar D with heuristic fundamentals scorecard (0-100/A-F, per-metric flags, missing-field-skip invariant; GET /api/research/scorecard) and extended fundamentals normalization across Yahoo/Finnhub/FMP adapters; adds optional provider param to GET /api/research/chart; openapi.yaml now 192 operations). ADR-079 (Multi-Provider Research Data Aggregation — Research section aggregates Yahoo + Twelve Data + Finnhub + FMP + Alpha Vantage behind priceProviderRegistry; capability map + persisted quota governor (token buckets) + type-aware cache TTLs route around rate limits; research data fetched live, never persisted to asset_price_history; user-confirmed ISIN-anchored cross-provider symbol map is the fool-proof anchor; unlocks pillars A/B strongly, D partially; C deferred designation superseded by ADR-081). 2026-06-15: ADR-078 (Portfolio CSV Import — parallel pipeline over generalizing budgeting import; symbol→name exact matching + mandatory review step for unresolved rows; conservative auto-commit; custom_parser_configs kind discriminator; migrations 0040+0041). 2026-06-12: ADR-075 (Visual-Effects Tiers and Per-Display Auto-Adaptation — replaces ADR-071's enhancedEffects boolean with reduced/standard/enhanced tier + autoAdaptDisplay; large-display heuristic >6M physical px drops tier to reduced automatically; VisualEffectsController tags <html> with fx-reduced/fx-static-atmosphere; ShaderAurora canvas capped at 640px; migration in migrateAppSettings; new settings.appearance.visualEffects*/autoAdaptDisplay* i18n keys, settings.general.enhancedEffects* removed). 2026-06-11: ADR-074 (FX attribution with purchase-date rates — invested capital locks at purchase-date FX rates; total gain = assetGain + fxGain; ECB full-history backfill since 1999; value_fx_neutral snapshot series; fx_rate_to_eur auto-resolved on transaction write). ADR-073 (Shared Portfolio Math in @vision/shared-utils — cost-basis calculators incl. FIFO/LIFO dispatch, accrued interest, buildInvestmentSummaryCore shared by backend service and frontend hooks; cost_basis_method setting wired end-to-end; frontend summaries FX-converted via useExchangeRates). 2026-06-10: ADR-072 (Electron-Native Desktop Integration — hiddenInset traffic lights, native menu bar + dock menu/badge, CSV drag/open-with import handoff, under-window vibrancy behind enhancedEffects toggle, system-accent color overlay, new window.electronAPI contextBridge surface; sandbox posture unchanged). ADR-071 (Premium v3 — RollingNumber/Money/DeltaPill shared components, chart scrub+sync, ChartSkeleton, PageTitleContext large-title collapse, palette v2 + recents, ShortcutsOverlay + go-to key sequences, animated tabs pill, workspace-aware aurora, ShaderAurora behind enhancedEffects toggle [boolean superseded by ADR-075 tier model], light-mode paper&ink tokens, per-widget dashboard hydration, optimistic CREATE). ADR-070 (Liquid Glass v2 — atmosphere layer restored, saturated blur tiers 12–32px, PageTransition re-added as enter-only spring, 45 cards migrated to glass-regular/elevated, CommandPalette, sidebar magic-move ActiveRail, optimistic transaction update/delete, route-chunk hover prefetch). 2026-06-01: ADR-069 (@vision/shared-utils monorepo package; banker's rounding canonical); ADR-068 (drop mv_recipient_monthly — unread MV, write-amplification removed, migration 0038); ADR-067 (enforce route→service boundary — no-repo-direct-from-route promoted to ERROR, 14 new thin service seams). Also June 2026 security hardening: global baseline rate limiter on /api (RATE_LIMIT_GLOBAL_MAX/WINDOW_MS), XFF trusted-proxy gating (TRUSTED_PROXIES), VISION_DEV fail-safe dev bypass, zip-bomb guard on restore, 5 MB response cap on price-provider fetches; snapshotBuilder split/return_of_capital events + APP_TIMEZONE day boundary; portfolioUnitMath.ts shared between Add/Edit dialogs; PlannedPaymentsPage migrated to VirtualDataTable + toast errors; tc() plural function in LanguageContext. Earlier: 2026-06-01 (ADR-066): Saved Named Custom CSV Parsers. 2026-05-31 (ADR-065): Daily gap-fill for dense asset price history. 2026-05-31 (ADR-064): Net Worth current value live overlay. 2026-05-29 (ADR-063): Admin auth token-or-open + CSRF guard supersedes ADR-037 RFC1918 IP-allowlist. May 2026 (ADR-061): Snapshot valuation parity. Prior May 2026: ADR-060 Monetary Precision; ADR-059 Belgian Tax historical year extensions; ADR-058 Belgian Tax historical year snapshots; ADR-057 Belgian Tax follow-up; ADR-056 Belgian Tax audit fixes; ADR-055/054/053 tax correctness; ADR-052 Transaction Tags; ADR-051 Docker Compose sync; ADR-050 CI supply chain; ADR-049 bug hunt; ADR-048 AI Chat stream store; ADR-047 Tailwind v4."
aliases: [ADRs, decisions, architecture decisions]
---

# Architecture Decision Records

> [!abstract] What is an ADR?
> An ADR (Architecture Decision Record) documents a significant architectural decision along with its context, consequences, and status. Use these to understand **why** the system is built the way it is.

## Desktop app decision

[[docs/adr/269-restart-swift-port|ADR-269]] restarts the Swift port (superseding
[[docs/adr/254-remove-swift-app|ADR-254]]): `apps/native/` is restored from `7334283` and brought,
phase by phase, to complete functional, visual and behavioural parity with the React/TypeScript
frontend, with the Electron optimisations ported. It stays a frontend over the TypeScript backend
until then; a native backend comes after with its own ADR. The Electron app stays the product
until a switch-over ADR. CI's `swift` job builds and tests it on macOS when Swift paths change.
[[docs/adr/270-swift-backend-in-process|ADR-270]] then ports the backend into the Swift app as an
in-process library with no HTTP server: the generated client sends ported operations to Swift
handlers and the rest to the bundled Bun backend, over the same SQLite file and contracts.
[[docs/adr/272-swift-app-drops-bun|ADR-272]] completes it: the Swift app ships no Bun and runs every
operation, the migrations and the database-file operations in-process.
[[docs/adr/287-archive-the-javascript-code|ADR-287]] then archives the Electron app and all
TypeScript code in Git history, so the Swift app is the only app in the repository.

## Database decision

[[docs/adr/263-sqlite-replaces-postgresql|ADR-263]] replaces the bundled PostgreSQL 18 server with
one SQLite file opened in-process by the backend. NUMERIC columns stay exact decimal text and SQL
arithmetic on them goes through `decimal.js` functions. 2.0.0 data moved once through a
standalone script, retired by [[docs/adr/265-retire-vision-2-compatibility|ADR-265]] and kept in
Git history at `dd4cc71`.

## Recovery and report resource bounds

[[docs/adr/207-coordinated-native-recovery|ADR-207]] coordinates native snapshot capture and interrupted restore recovery.
[[docs/adr/208-bounded-report-pipeline|ADR-208]] bounds complete PDF jobs before data fetching and HTML allocation.

## Bank chronology

[[docs/adr/206-bank-chronology|ADR-206]] preserves bank sequence through import and uses it for same-day balance anchors without guessing missing chronology.

## Latest visual hierarchy decision

[[docs/adr/172-calm-information-hierarchy|ADR-172]] reserves primary emphasis for selected totals and makes supporting surfaces quieter while preserving the visual identity.

## Current copy decision

[[docs/adr/182-ui-copy-plain-words|ADR-182]] puts the English and Dutch UI copy on the
plain-words rule: sentence case outside navigation labels and proper names, *payee* for the
counterparty, *excluded* for a transaction left out of totals, *income tax* instead of PIT,
*exchange rate* instead of FX, and planned payments *marked as paid*.

## Current screen redesign decision

[[docs/adr/190-primitives-follow-up|ADR-190]] turns the sweep's primitive wishes into shared
primitives (ListRow actions and selection, RowMenu, destructive menu items, mini sizes, labelled
segmented controls, Disclosure, Select none-sentinel helpers, PageHeader back, Alert role by
variant) and moves the last native selects, in the portfolio import session, to the design-system
Select.

[[docs/adr/187-completeness-sweep|ADR-187]] closes the redesign roadmap: every remaining screen
and dialog (money pages, taxes, portfolio assets and imports, research, analysis, AI chat, admin
and shared components) adopts PageHeader with one primary action and a ••• menu, List rows with
row menus, SegmentedControl and Select, Alert and EmptyState, and undo or confirm per action,
without cutting any action. Navigation labels read in sentence case.

[[docs/adr/183-remaining-screens-redesign|ADR-183]] merges the Portfolio overview and the
Performance page into one Portfolio screen and moves Net worth, Insights (formerly Statistics),
Import, Planned and the Settings window onto the design system without cutting any action.

[[docs/adr/181-home-transactions-redesign|ADR-181]] moves Home, Transactions and New Transaction
onto the design system: a month-to-date hero and Needs attention list on Home, filter chips, a
View menu and a docked inspector on Transactions, and a New Transaction sheet that records
expenses, income and transfers and opens from N on the web.

## Current navigation decision

[[docs/adr/180-sidebar-sections-replace-workspaces|ADR-180]] replaces the three workspaces with
one labelled sidebar whose Money, Wealth and Research sections are visible together and
individually hideable; icons-only is remembered, the topbar theme and update controls move into
Settings, the palette and the Electron View menu, and live counts sit on the rows that need
attention. Supersedes the layout of [[docs/adr/099-sidebar-navigation-ia|ADR-099]].

## Current design-system decision

[[docs/adr/179-primitives-adopt-role-tokens|ADR-179]] moves the shared primitives onto the
[[docs/adr/178-design-system-role-tokens|ADR-178]] role tokens: one control height scale,
concentric corners, one keyboard focus ring, elevation-backed glass tiers and CSS springs, plus a
segmented control, an inset list, an inspector panel and an Undo toast helper.

## Current agent execution decision

[[docs/adr/176-built-in-agent-sandboxes|ADR-176]] retires the project agent container and uses
built-in Claude Code and Codex sandboxes with the native development workflow.

## Current portfolio history decision

[[docs/adr/177-reviewed-history-reconciliation-and-custody-ledger|ADR-177]] adds reviewed adoption
receipts, atomic statement sessions, and dated partial custody with original acquisition basis.
It supersedes whole-lot re-tagging for dated custody history and records guarded schema recovery.

## Current source-owned cash decision

[[docs/adr/189-proved-brokerage-cash-history|ADR-189]] adds complete proved cash-only review,
source-owned broker transfer classification, literal withdrawal fee expenses and guarded rollback.
Its cash-only scope, funding confirmation and closed-cash proof are superseded by ADR-236.

## Current reconciliation simplification

[[docs/adr/236-simplify-portfolio-import-reconciliation|ADR-236]] removes the bounded
reconciliation scopes, the Kinesis, IBKR, Saxo and Portfolio Performance proof frameworks, plan
fingerprints and trigger-enforced receipt immutability. Kinesis and IBKR cash import as ordinary
brokerage cash. The in-kind income role of ADR-188, undo of applied adoptions and every journal
table stay. Parts of ADR-177, ADR-188 and ADR-189 are superseded. Its 2026-10-21 amendment
restores the IBKR funding workbook (.xls/.xlsx) and pairs Saxo CSV with XLSX and the IBKR CSV with
the funding workbook inside the plan, so either export can be imported in any order without
double counting.

## All ADRs

```dataview
TABLE WITHOUT FILE status AS "Status", date AS "Date", description AS "Summary"
FROM "docs/adr"
WHERE !contains(file.name, "template") AND type = "adr"
SORT date DESC
```

> [!note] Numbering gaps
> ADR numbers 232, 241 and 243 were never used and have no file. Do not reuse them.

## Active Decisions

[[docs/adr/171-packaged-openai-explicit-configuration|ADR-171]] (Accepted for implementation; superseded by ADR-229)
permits the packaged OpenAI API route only with explicit private runtime configuration. It
supersedes ADR-167's unconditional packaged disablement; live synthetic route acceptance is
still pending review.

[[docs/adr/170-agentcloak-desktop-detection-and-scoped-protection|ADR-170]] (Accepted; superseded by ADR-229) adds
experimental AgentCloak Desktop detection. Vision protects selected findings with encrypted scoped
tokens before consent and restores answer text locally; the MCP gate remains available.

[[docs/adr/169-operator-managed-agentcloak-preflight|ADR-169]] (Accepted; superseded by ADR-229) adds an optional
operator-managed loopback AgentCloak check before cloud preview and send. It blocks a changed
result while preserving Vision's exact OpenAI payload and grant.

[[docs/adr/168-github-release-trust-boundary|ADR-168]] (Accepted) uses GitHub's protected
release process as the desktop update trust root, without a separately managed signing key.
The updater still requires matching ZIP and checksum assets; a new malicious GitHub release
remains a trusted-publisher risk.

[[docs/adr/164-disposable-codex-session-cleanup|ADR-164]] (Accepted; superseded by ADR-229) removes
abandoned marked synthetic Codex session roots on the next start while leaving
active and unrelated temporary files alone.

[[docs/adr/163-audit-transfer-recovery-journal|ADR-163]] (Accepted; superseded by ADR-231) recovers an
interrupted protected audit transfer only when the current or journal checkpoint
matches the independent Keychain witness.

[[docs/adr/162-one-year-audit-retention|ADR-162]] (Accepted; superseded by ADR-231) binds a
one-year-old audit prefix to an external receipt before guarded atomic pruning.

[[docs/adr/161-password-protected-audit-device-transfer|ADR-161]] (Accepted; superseded by ADR-231)
adds a password-protected transfer of the trusted audit checkpoint to a fresh
Mac before restoring the matching backup.

[[docs/adr/160-explicit-audit-enrollment-baseline|ADR-160]] (Accepted; superseded by ADR-231) lets an
existing native installation deliberately create a forward-looking Keychain
checkpoint while marking earlier entries as accepted at enrollment.

[[docs/adr/158-macos-keychain-audit-witness|ADR-158]] (Accepted; superseded by ADR-231) adds a
macOS Keychain checkpoint outside the application-data tree. Existing version
2 receipts do not enroll automatically, and key recovery remains open.

[[docs/adr/157-electron-local-audit-receipt|ADR-157]] (Accepted; superseded by ADR-231) adds a
main-process local audit receipt, a private loopback verification bridge, and
startup and restore checks. Existing-install enrollment and ongoing checkpoint
promotion remain open.

[[docs/adr/156-forward-only-audit-chain-foundation|ADR-156]] (Accepted; superseded by ADR-231) records a
forward-only audit-chain cutover and backup coverage. ADR-157 adds the later
installation-local receipt and lifecycle checks.

[[docs/adr/155-evidence-led-electron-surface|ADR-155]] (Accepted; partly superseded by ADR-234) keeps the required
native desktop journeys while narrowing renderer navigation and IPC trust and
removing measured package-only assets.

[[docs/adr/154-local-analysis-monitors|ADR-154]] (Accepted) persists deterministic local checks,
visible observations, deduplicated notification episodes, and a server-owned inbox without
background provider or AI calls.

[[docs/adr/153-persistent-research-dossiers|ADR-153]] (Accepted) keeps user-authored research,
evidence provenance, live and deleted links, and conclusions in local versioned dossiers with a
guarded downgrade and complete JSON export.

[[docs/adr/152-depth-agnostic-category-hierarchy|ADR-152]] (Accepted) keeps stable category IDs,
adds ordered parent-linked paths and ancestor rollups, and preserves the old two-field contract as
compatibility aliases with a guarded downgrade.

[[docs/adr/151-scoped-reversible-ai-references|ADR-151]] (Accepted; superseded by ADR-229) replaces explicitly marked
private literals with one-job cryptographic tokens for cloud disclosure, then restores allowlisted
answer text locally under an installation-held key. It is pseudonymization, not anonymity.

[[docs/adr/150-explicit-portfolio-look-through-exposure|ADR-150]] (Accepted; amended by ADR-267) combines direct and
supported fund holdings only through explicit classifications and exact share-class identifiers,
while preserving uncovered weight and excluding inferred economic foreign-exchange exposure.

[[docs/adr/149-cloud-authored-catalog-analysis-plans|ADR-149]] (Accepted; superseded by ADR-229) lets the cloud planner
propose strict identifier-only analysis plans while trusted scope injection, SQL compilation,
execution, private results, and final synthesis remain local.

[[docs/adr/148-user-default-openai-model|ADR-148]] (Accepted; superseded by ADR-229) persists a user-selected default
OpenAI API model in AI settings. Per-investigation selection still overrides it, while removed or
unapproved models fall back to the operator-approved catalog.

[[docs/adr/147-allowlisted-openai-model-selection|ADR-147]] (Accepted; superseded by ADR-229) exposes a server-approved
OpenAI API model picker with per-model prices. The selected model is bound into the exact preview,
consent digest, and spend reservation; ChatGPT subscriptions remain a separate unsupported route.

[[docs/adr/146-explicit-selected-evidence-cloud-synthesis|ADR-146]] (Accepted; superseded by ADR-229) adds a separate
consent profile where OpenAI writes the final answer from only the exact user-selected evidence in
the approved payload, without tools, hidden context, or automatic local fallback.

[[docs/adr/144-isolated-manual-analysis-workspace|ADR-144]] (Accepted) isolates visual and SQL
analysis behind a fixed read-only PostgreSQL role and persists immutable definitions and runs.

[[docs/adr/143-forward-only-broker-performance-history|ADR-143]] (Accepted) starts a new daily
per-broker portfolio history without synthesizing or rewriting earlier account assignments.

[[docs/adr/142-retire-electron-legacy-install-guards|ADR-142]] (Accepted) ends support for legacy
Electron application-data and Docker-runtime recovery after the sole maintained install completed
the native cutover.

[[docs/adr/141-provider-neutral-transaction-provenance|ADR-141]] (Accepted) replaces provider-specific
raw transaction tables with an exact neutral archive, preserved links, and manual duplicate claims.

[[docs/adr/140-versioned-analysis-datasets|ADR-140]] (Accepted) defines four versioned,
deny-by-default financial analysis datasets and their reconciliation rules.

[[docs/adr/139-fund-holdings-source-and-import-contract|ADR-139]] (Accepted) defines the
user-supplied fund-holdings baseline, provenance, coverage, and fail-closed import contract.

[[docs/adr/138-openai-codex-assistance-boundary|ADR-138]] (Accepted; superseded by ADR-229) separates OpenAI API and
Codex subscription assistance and keeps both behind an explicit local disclosure boundary.

[[docs/adr/137-shared-analysis-definition-and-result-contract|ADR-137]] (Accepted) defines the
versioned, runtime-validated definition and execution-result contract shared by future manual, SQL,
spreadsheet, chart, and AI-assisted financial analyses.

[[docs/adr/136-same-release-http-import-and-navigation-contract|ADR-136]] (Accepted) defines the
same-release frontend/backend support policy and retires legacy HTTP error parsing, import
query-field fallbacks, and old frontend entry points.

[[docs/adr/134-versioned-import-identity-and-exact-provenance|ADR-134]] (Accepted) separates exact
CSV provenance from versioned, occurrence-aware duplicate identity shared by budgeting and
portfolio imports.

[[docs/adr/133-native-only-runtime-and-delivery|ADR-133]] (Accepted) retires active Docker and
Compose support across the product, development, CI, and releases while preserving real native
PostgreSQL verification and a fail-closed legacy migration boundary.

[[docs/adr/132-thin-default-card-material|ADR-132]] (Accepted) makes `glass-thin` the default Card
material while preserving explicit elevated hero cards and chrome surfaces.

[[docs/adr/131-bounded-statistics-window|ADR-131]] (Accepted; default window superseded by
ADR-266) bounded the default Statistics view to 24 calendar months while preserving an explicit
all-time mode and exact historical FX conversion.

[[docs/adr/130-canonical-biweekly-recurrence|ADR-130]] (Accepted) canonicalizes portfolio and
planned-transaction recurrence values to `biweekly`, with a one-release compatibility mapper for
legacy portfolio writes.

```dataview
LIST WITHOUT FILE
FROM "docs/adr"
WHERE status = "Accepted"
SORT date DESC
```

## Creating a New ADR

See [[docs/adr/template\|the ADR template]] for the format to use when creating a new decision record.

> [!tip] When to Create an ADR
>
> - Choosing a new technology or framework
> - Changing a fundamental architectural pattern
> - Documenting a significant bug fix with architectural implications
> - Recording a decision that affects multiple parts of the system

## Recent Decisions

### 2026-12-23 · The JavaScript and TypeScript code is archived

[[docs/adr/287-archive-the-javascript-code|ADR-287]] moves the Electron app, React frontend, Express backend and Bun tooling out of the tree, CI and releases into Git history. It lists what existed only there and how to bring it back, and carries out the later-removal clause of ADR-272 decision 7.

### 2026-12-26 · Returns that follow the money

[[docs/adr/300-returns-that-follow-the-money|ADR-300]] shows the yearly return money-weighted, the monthly return time-weighted and the return after inflation in today's money. It supersedes the formulas of ADR-008.

### 2026-12-26 · Exact prices and stored choices

[[docs/adr/301-exact-prices-and-stored-choices|ADR-301]] lets prices have 12 decimals and stores "no category", skipped loan installments, a closing sale, income in the snapshots and the import that made a holding (migration 0008).

### 2026-12-27 · Cached answers follow the data and the day

[[docs/adr/302-cached-answers-follow-the-data|ADR-302]] keeps a cached answer of the Swift backend until data changes or a new day starts, and no longer stores the rolling forecast in the database. It supersedes the time limits and the row count of ADR-273.

### 2026-12-27 · No counted exceptions in the Swift lint

[[docs/adr/303-no-counted-exceptions-in-the-swift-lint|ADR-303]] brings the ten counted rules of the Swift lint from 2,577 hits to none and makes them strict. It extends ADR-290.

[[docs/adr/304-the-lock-and-the-switches-cover-the-edges|ADR-304]] makes requests from outside wait for the unlock, puts logos and news pictures behind the prices switch without cookies, and keeps redirects on their side of this Mac. It extends ADR-271 and ADR-285.

### 2027-01-01 · A chart draws its own lines

[[docs/adr/313-a-chart-draws-its-own-lines|ADR-313]] draws the lines of a chart and the areas under them as paths over the plot of Swift Charts, which a new size only stretches. VoiceOver still gets the marks.

### 2027-01-01 · Cards below the window follow a resize later

[[docs/adr/312-cards-below-the-window-follow-a-resize-later|ADR-312]] lets the cards of a page that nobody sees keep their width while the window is resized, keeps breakpoints and not widths in views, and gives the cards their turn in one task, so that none is left out.

### 2027-01-01 · Rows that become columns are placed, not rebuilt

[[docs/adr/311-rows-that-become-columns-are-placed-not-rebuilt|ADR-311]] builds content that stands in a row or in a column once, in a layout that only moves it, and keeps `ViewThatFits` for versions with different content.

### 2027-01-01 · Background steps that follow the colours

[[docs/adr/310-background-steps-that-follow-the-colours|ADR-310]] moves the background of the Swift app only when a pixel would change by a whole colour level, under one step a second on average. It replaces the four steps a second of ADR-309.

### 2027-01-01 · Decoration that the window server plays

[[docs/adr/309-decoration-that-the-window-server-plays|ADR-309]] moves the background of the Swift app in four steps a second that are too small to see, lets Core Animation play the opening animations, and draws shadows once. It replaces the drift rate of ADR-255.

### 2026-12-29 · Liquid Glass for floating parts, the aurora off the main thread

[[docs/adr/308-floating-liquid-glass-and-the-aurora-off-the-main-thread|ADR-308]] replaces Vision's own drawn glass with the Liquid Glass of macOS 26 for what floats over the page, leaves cards and chart readouts without glass, and draws the animated aurora on a queue of its own. It extends ADR-250 and ADR-261.

### 2026-12-29 · Few tests that each earn their place

[[docs/adr/307-few-tests-that-each-earn-their-place|ADR-307]] says when a test of the Swift app is worth having, counts three weak kinds of test in the lint and limits the share of test code. It extends ADR-215.

### 2026-12-27 · Backend messages in the language of the app

[[docs/adr/305-backend-messages-in-the-language-of-the-app|ADR-305]] shows the messages of the backend, the backup code and the imports in Dutch in the Dutch app. They stay English in the code, the database and the log. It supersedes the English texts of ADR-298.

[[docs/adr/306-ask-before-unencrypted-automatic-backups|ADR-306]] asks once whether automatic backups without a passphrase are encrypted, kept or stopped, and holds the first one to iCloud Drive until the answer.

### 2026-12-24 · The app has no request client

[[docs/adr/289-the-app-has-no-request-client|ADR-289]] completes ADR-275: every screen of the Swift app calls a typed service, the admin page about endpoints counts backend operations, and an AI investigation runs beside the screen that started it.

[[docs/adr/298-one-error-for-the-screens|ADR-298]] gives every screen of the Swift app one error type that says its own text, logs what Vision's own code got wrong, and drops the "outcome uncertain" states: a failed write changed nothing and can be tried again.

[[docs/adr/299-a-restore-is-one-sequence|ADR-299]] runs a restore from the chosen file to the new screens in one tested function in core; the window only pauses, resumes and replaces its screens.

### 2026-12-24 · Areas answer the screens' own values

[[docs/adr/292-areas-answer-screen-values|ADR-292]] lets a Swift backend area answer the type the screen holds and builds the JSON form only when something reads it, completing ADR-283.

### 2026-12-24 · The Mac app follows the day, the trackpad and the Mac's own state

[[docs/adr/295-mac-app-second-pass|ADR-295]] lets Shortcuts add a transaction, turns pages with a swipe, keeps an open app on today's date with a daily backup, and stops local pages from waiting for the internet.

### 2026-12-23 · The Swift app behaves like a Mac app

[[docs/adr/294-mac-app-behaviour|ADR-294]] replaces the ported web and Electron parts with system menus, alerts, Undo, a Settings window and a window toolbar, and adds Shortcuts, Spotlight, payment reminders, Services and a menu bar icon.

### 2026-12-24 · An import flushes the disk once

[[docs/adr/293-one-disk-flush-per-import|ADR-293]] lets the Swift backend commit an import step by step and flush the disk once at its end, before the request is answered. It narrows the connection settings of ADR-263 and ADR-270.

### 2026-12-23 · Merged and closed accounts keep their past

[[docs/adr/288-merged-and-closed-accounts-keep-their-past|ADR-288]] stores the import labels of merged accounts and keeps a closed account in the net worth history up to its closing day.

### 2026-12-23 · One Apple model session per chat

[[docs/adr/291-one-apple-model-session-per-chat|ADR-291]] gives every chat its own Apple model session in its own helper process, so a turn sends only new messages and no text passes between chats.

### 2026-12-23 · Keeping the Swift code rules

[[docs/adr/290-keeping-the-swift-code-rules|ADR-290]] extends the Swift lint to the app target and the tests, refuses discarded errors, counts unused code, and guards the safety settings themselves.

### 2026-12-23 · One path through the native backend

[[docs/adr/286-one-path-through-the-native-backend|ADR-286]] makes the privacy gate, the shared services, error mapping, logging and the restore fence part of the path every area of the Swift backend uses, and lints it.

[[docs/adr/296-screens-follow-the-database|ADR-296]] lets the database report which data a write changed, so the shell drops the cached answers of the screens that show it, and makes one user action one database transaction.

[[docs/adr/297-totals-come-from-the-ledger|ADR-297]] reads the totals from the ledger instead of the summary tables that replaced the materialized views, and drops a stored forecast with the write that outdates it. It supersedes ADR-282.

### 2026-12-22 · Hidden balances and an app lock

[[docs/adr/285-hidden-balances-and-app-lock|ADR-285]] masks money amounts in the formatter, locks the window with Touch ID, and explains why capture protection is not built.

### 2026-12-22 · Monthly plans keep their day of the month

[[docs/adr/284-planned-recurrence-day|ADR-284]] stores the day of a monthly plan, so it returns to the 31st after February.

### 2026-12-22 · In-process answers without JSON text

[[docs/adr/283-in-process-answers-without-json-text|ADR-283]] hands an in-process answer to the client as a JSON value and decodes it directly, amending ADR-270's response body.

### 2026-12-22: The response-cache write stamp ignores materialized-view refreshes (accepted)

[[docs/adr/282-response-cache-stamp-skips-derived-tables|ADR-282]] keeps the Swift backend's cached responses across a materialized-view refresh. It amends decision 2 of ADR-273.

### 2026-12-20 · Previous statement readings

[[docs/adr/281-account-statement-history|ADR-281]] keeps replaced account readings by currency for reconciliation.

### 2026-12-09: The Swift app and its flows use no JavaScript or TypeScript (accepted)

[[docs/adr/280-swift-app-free-of-javascript|ADR-280]] removes Bun, Node, JavaScript and TypeScript from the Swift app's build, Demo, tests and tools. It supersedes ADR-272's Demo-seed sentence and parity-reference clause.
- **Build:** `install-native.sh` stages the payload with shell tools; the Demo generates its seed in-process.
- **Sources:** the generated Swift files become hand-maintained; the generators and the parity recorders are deleted, and the recorded corpora are frozen fixtures.
- **Tools:** the lint and the data copy and compare tools are Swift executables in `apps/native/Tools`.

### 2026-12-09: Recipient pattern review flags in a side table (accepted)

[[docs/adr/279-recipient-pattern-review-table|ADR-279]] executes ADR-277 phase 6: the native app's last JavaScript engine is gone.
- **Regex:** recipient patterns are read in JavaScript's dialect and matched with Swift `Regex`, keeping Bun's error messages.
- **Review:** a one-time check flags stored patterns that no longer compile, or no longer match a name they assigned in a past import, in a new `recipient_pattern_reviews` table (migration 0004). A table, not a column, so that the patterns' `updated_at` trigger does not fire.
- **API:** `needs_review: true` appears on flagged patterns (additive); the rule builder shows a badge.

### 2026-12-08: Typed destination navigation over NavigationStack (accepted)

[[docs/adr/278-typed-destination-navigation|ADR-278]] executes phase 4 of the de-website refactor (ADR-275 decision 4). A typed `Destination` enum replaces the path-and-query router.
- **Navigation:** sidebar sections are the roots of a `NavigationStack` in the split view's detail column, and drill-downs push onto it. A typed section history keeps ⌘[ and ⌘] working across sections.
- **Links:** one `Destination ↔ URL` codec decodes every URL form the app has written and writes one canonical spelling, for `vision://` links, Chart Builder shares and last-route restore.
- **Admin:** the admin API Inspector is replaced by a typed log of in-process service calls.
- **Query parsing:** the Node `querystring` port becomes a natively named wire-query codec.

It supersedes the route-authority design of ADR-209/211.

---

### 2026-12-08: Swift-native engines and vocabulary — no JavaScript left in the native app (accepted)

[[docs/adr/277-swift-native-engines-and-vocabulary|ADR-277]] extends the de-website refactor: phase 5 also renames the JS-cored-but-Swift helpers (`DecimalJS`, `JavaScriptNumber`, …) to native names with behavior-first docs, and phase 6 replaces the one remaining JavaScript engine — the JavaScriptCore-backed `JavaScriptRegExp` for user-authored recipient patterns — with Swift `Regex`, behind a one-time stored-pattern migration that re-compiles every saved pattern and flags behavior differences for review. The parity corpus stays the frozen wire contract, served by natively named codecs. Extends ADR-275 and ADR-276; the owner wants only Swift-native features and patterns in the app.

---

### 2026-12-08: Native value primitives — the ported JavaScript runtime leaves the backend (accepted)

[[docs/adr/276-native-value-primitives|ADR-276]] executes phase 2 of the de-website refactor
(ADR-275): `JSValue`, `Zod` and the JavaScript coercion helpers are deleted from the backend's
computation path — area cores take and return typed Swift values, and request decoding goes
through typed initializers that throw `ValidationError`, with `Codable` at the real JSON wires
(backup format, import/export files, parity fixtures). A typed `Instant`/`CalendarDay` layer over
`Date`/`Calendar`/`DateComponents` replaces the epoch-millisecond model bounded by the JS `Date`
range, with serialized epoch-ms kept only at persistence and JSON edges; `Nullable` retires from
the app runtime; the load-bearing JS byte-contracts (`JSON.stringify` text for stored JSON, the
CSV parser rules' regex semantics) stay in named compatibility codecs. Supersedes the JS-runtime
record of ADR-275 decision 3; the parity corpus and `openapi.yaml` stay the external contract.

---

> [!note] Renumbered on 2026-10-18
> The Vision Native ADRs written on the native branch as ADR-206 to ADR-210 are ADR-209 to
> ADR-213 after merging `main`, which already uses ADR-206 to ADR-208 (bank chronology,
> coordinated native recovery, bounded report pipeline).

### 2026-12-06: De-website the native app (accepted)

[[docs/adr/275-de-website-the-native-app|ADR-275]] removes the residual web/JavaScript architecture between
the native app's modules: screens reach typed area services over Swift values with a typed domain error, the
generated OpenAPI client is demoted to the parity harness and external-contract check, navigation becomes a
typed destination with one URL edge codec for deep links/share links/restore, shell state becomes a typed
settings model with the legacy `localStorage` key list kept as a backup-format codec, and the ported JS
runtime primitives (`JSValue`, `Zod`, Node `querystring`, JS-`Date` epoch milliseconds) shrink to explicit
compatibility edges or are deleted. Supersedes ADR-270 decision 2 and the debug loopback override of
ADR-272 decision 2; `openapi.yaml` and the parity corpus stay the external contract.

---

### 2026-12-08: Maximal Swift language-level safety (accepted)

[[docs/adr/274-swift-language-safety|ADR-274]] turns on every language-level safety feature the Swift 6.2
toolchain offers: warnings are errors on every target, all adoptable upcoming features are enabled per target
in the manifest, VisionNativeUI is MainActor-isolated by default, and debug builds enforce strict memory
safety. The SQLite statement/connection path is `throws(DatabaseError)`, the five mutex-guarded caches
(TunerState, ToolCache, Budget, RegexCache, QueryCache) are Mutex-backed checked `Sendable` with stress
tests, the raw FFI is the only unsafe surface (one documented SQLITE_TRANSIENT constant, defer-covered
handle lifetimes, strict lint rules for every pointer escape), and `NativeTextKey` — generated from
i18n-keys.txt — types 3300 localization call sites. TSan runs in CI as a required job. ADR-252's two open
items (warnings as errors, typed localization keys) are closed.

---

### 2026-12-06: The Swift backend ports the Bun response caches over a write stamp (accepted)

[[docs/adr/273-swift-backend-response-caches|ADR-273]] ports the in-memory response caches ADR-270
decision 4 had left out because there was no response plane to cache: the `/api/info` figure caches,
the statistics pivots, the investments list and bulk caches, the recurring-pattern and category-outlier
detector memos and the month forecast's payload memo, with the TypeScript's TTLs, keys and limits. A hit
needs its TTL unexpired and the write stamp — the single connection's identity plus
`sqlite3_total_changes` — unchanged, so the backend's serialized actor replaces both the mutation
funnels' synchronous clears and the in-flight deduplication, and a parity replay (which freezes the
clock and bumps the stamp on every write) answers byte-identically to a fresh recompute.

### 2026-12-06: The Swift app drops Bun; the TypeScript backend is deprecated (accepted)

[[docs/adr/272-swift-app-drops-bun|ADR-272]] finishes the switch of ADR-270: the Swift app serves
every operation it calls in-process, runs the migrations and `tools/db-file.js`'s operations
itself, sends nothing over loopback HTTP and ships no Bun, compiled backend, Bun tools or frontend
build. Chart Builder shares `vision://` links. Electron keeps the TypeScript backend; both are
deprecated, take only security and data-safety fixes and are removed by a later ADR.

### 2026-11-26: Privacy settings and one network policy (accepted)

[[docs/adr/271-privacy-settings-network-policy|ADR-271]] adds Settings › Privacy to the Swift app:
offline mode, switches for market data, exchange rates and inflation, an hourly, daily or manual
price refresh, a daily or manual update check, and AI on this Mac only. The fields live in
`app_settings`; the Bun backend, the Swift backend and the Swift shell enforce them, and the
reachability check no longer probes 1.1.1.1.

### 2026-11-06: Swift backend as an in-process library (accepted)

[[docs/adr/270-swift-backend-in-process|ADR-270]] amends ADR-269 decision 3: the backend is ported
to Swift as a library in the app process, with no HTTP server and no new dependencies, through an
in-process transport of the generated client. Unported operations keep going to Bun; both open the
same SQLite file with the same pragmas and SQL functions, and an area moves only with its Bun
caches accounted for. Parity is checked against a recorded corpus of TypeScript responses.

### 2026-11-05: Restart the Swift port (accepted)

[[docs/adr/269-restart-swift-port|ADR-269]] supersedes ADR-254: the Swift app returns under
`apps/native/` from `7334283`, catches up with the current TypeScript frontend and reaches complete
functional, visual and behavioural parity with the Electron optimisations ported, as a frontend
over the TypeScript backend first. A path-gated macOS `swift` job in CI compiles and tests it.

### 2026-11-05: Detect the bank format of a budget import (accepted)

[[docs/adr/268-budget-import-format-detection|ADR-268]] starts the budget import card on "Detect
automatically". The eight built-in bank signatures move to `@vision/shared-utils` and the adapters
delegate to them; a saved custom parser fits when every column it maps is in the file's header.
Overlapping built-in formats resolve in registry order; a built-in plus a saved parser, or several
saved parsers, wait for a manual choice. Manual choice stays available.

### 2026-11-05: Classify holdings by hand (accepted)

[[docs/adr/267-manual-holding-classifications|ADR-267]] adds a Classify holdings sheet (Portfolio
exposure card and each holding's ••• menu) for sector, issuer country and issuer, one holding or
many at once. Values set by hand are `manual` and later source imports skip them; clearing a
holding hands it back to imports. A whole ETF without a holdings document can be classified.
Migration `0003` adds the `origin` column. Amends ADR-150.

### 2026-11-05: Insights opens on All time (accepted)

[[docs/adr/266-insights-default-all-time|ADR-266]] makes All time the Insights default so the
pivot's year selector and the year-over-year views cover the whole ledger. Last 24 months stays
as `?window=24m`; old `?window=all` links still work. Supersedes ADR-131's default window.

### 2026-11-03: Retire the Vision 2.0 compatibility code (accepted)

[[docs/adr/265-retire-vision-2-compatibility|ADR-265]] removes the transition script (kept in Git
history at `dd4cc71`), the startup refusal over Vision 2.0 data, the 2.0 backup refusal, the
"needs review" flag for PostgreSQL custom SQL and the PostgreSQL-only database stats fields.
Supersedes those parts of ADR-263.

### 2026-11-03: Desktop computes calendar days in the Mac's time zone (accepted)

[[docs/adr/264-desktop-calendar-days-in-system-zone|ADR-264]] starts the desktop backend with
`APP_TIMEZONE` set to the Mac's zone, so the backend's "today" matches the screen's. Instants stay
UTC. It amends [[docs/adr/009-timezone-policy|ADR-009]] for the desktop only.

### 2026-11-03: SQLite replaces PostgreSQL (accepted)

[[docs/adr/263-sqlite-replaces-postgresql|ADR-263]] drops the PostgreSQL server, roles, payload and
CI install. The backend opens one SQLite file through `node:sqlite` with a single writer;
decimals stay PostgreSQL-formatted text with `decimal.js` SQL functions, months keep
PostgreSQL's clamp-to-month-end rule, migrations restart at `0001_baseline.sql` with checksums,
pre-migration copies and a newer-database refusal, and a standalone script converts a 2.0.0 backup
with per-table verification. Supersedes the PostgreSQL parts of ADR-113, ADR-226 and ADR-262.

### 2026-10-29: App role gets MAINTAIN so admin VACUUM runs (superseded by ADR-263)

[[docs/adr/262-app-role-maintain-for-admin-vacuum|ADR-262]] grants `MAINTAIN` on public tables to
the least-privilege app role, because the admin page's VACUUM was silently skipped for every table.
The route returns `403` when a table lacks the privilege, and the page shows manual vacuum and
analyze times.

### 2026-10-28: Ticker and Settings material hosts, 20 fps WebGL aurora (accepted)

[[docs/adr/261-ticker-and-settings-material-hosts-and-20-fps-aurora|ADR-261]] makes the portfolio
ticker box and the Settings dialog material hosts, gives the ticker the cards' saturate-only filter,
clips the Settings pane with a rounded-rect wrapper and caps the enhanced WebGL aurora at ~20 fps.
Checked in headless Chromium only.

### 2026-10-28: Ledger card material on a childless pseudo-element (accepted)

[[docs/adr/260-ledger-card-material-on-a-pseudo|ADR-260]] draws the ledger card's glass on a
`::before` under the rows (`material-host`), cutting ledger-scroll GPU 24% and sustained GPU 22% on
the standard tier. Other cards keep the box material, because converting them all doubled the
compositor layers. The window-scroll measurement now bounces on short pages.

### 2026-10-27: Reduced tier really turns glass filters off (accepted)

[[docs/adr/259-reduced-tier-backdrop-filter-order|ADR-259]] reorders the `backdrop-filter: none`
pairs in the reduced-tier, reduced-transparency and print rules. The minifier kept only the
prefixed declaration, which Chromium ignores, so those paths still filtered every card, the rail
and the top bar under opaque fills.

### 2026-10-27: Chart entrances on the compositor and compositor diagnostics (accepted)

[[docs/adr/258-chart-entrances-and-compositor-diagnostics|ADR-258]] runs the area, line and
sparkline entrance animations as CSS transforms and opacity on HTML wrappers, so the chart SVG
rasters once, and adds window-scroll and chat-stream segments, a GPU readout, a `cc` trace summary
and `--chromium-switch` to `mac-baseline`. Gains are unmeasured until the Mac run.

### 2026-10-26: Cheaper ledger scroll, squircle clips and page transitions (accepted)

[[docs/adr/257-ledger-scroll-and-squircle-clips|ADR-257]] stops squircle boxes clipping composited
content, cuts the ledger's per-scroll-frame React work (memoised header, one body context menu),
keeps one layer for page transitions, renders only the AI chat transcript per streamed token, memoises the analysis panels, fixes the ledger row-height estimate, pauses the ticker when unseen, makes reduced-tier cards opaque, and adds three diagnostic `mac-baseline` variants. Gains are
unmeasured until the Mac run.

### 2026-10-26: Lighter Electron memory, boot bundle and idle renderer work (accepted)

[[docs/adr/256-electron-memory-and-idle-work|ADR-256]] (phases E and F of the Mac optimisation
plan) shares one display probe that stops while hidden, slows the sidebar monitor badge to 5 min,
pauses renderer polls while the user is away, collects large list caches after 2 min, caches V8
code from the first run and moves lucide icons out of the boot chunk. zod/mini and an API client
split were measured and declined.

### 2026-10-26: Cheaper full effects (accepted)

[[docs/adr/255-cheaper-full-effects|ADR-255]] keeps the Full effects look while cutting its GPU work: 30 fps aurora drift, the WebGL aurora drawing its own blobs, saturate-only glass on cards and the sidebar, a single sidebar pass, the aurora paused under modals and no ledger hover chase while scrolling, plus Mac measurement variants.

### 2026-10-26: Strict type-checked TypeScript (accepted)

[[docs/adr/253-strict-type-checked-typescript|ADR-253]] lints every TypeScript project, tests
included, with typescript-eslint's strict-type-checked rules, types translation keys and in-app
paths, checks raw SQL rows against their schemas at compile time, parses more API responses and
all third-party JSON at the boundary, and audits type assertions. No new CI step.

### 2026-10-26: Stop the Swift port and remove it from main (accepted; superseded by ADR-269)

[[docs/adr/254-remove-swift-app|ADR-254]] closes the Swift port: `apps/native/`, its generators,
lint, build workflow, install script and Swift measurement mode leave `main`. It supersedes
ADR-249, ADR-250 and ADR-252. `vision-apple-ai` (ADR-246) and the ADR-251 enum checks stay.

### 2026-10-25: Swift type strictness (accepted; superseded by ADR-254)

[[docs/adr/252-swift-type-strictness|ADR-252]] types the Swift app as strictly as the TypeScript
app: an identifier type per entity, currency codes, enums with unknown values, calendar days and
instants, typed unions, typed settings and routes, a decode fixture per generated model and a
ban-list lint with a ratchet. It mirrors [[docs/adr/220-branded-ids-currency-codes-and-money|ADR-220]]
without editing it.

### 2026-10-25: Exhaustive API enums in TypeScript (accepted)

[[docs/adr/251-exhaustive-api-enums-in-typescript|ADR-251]] keeps every `openapi.yaml` string enum
a literal union in the frontend: `contract-guard.ts` fails the typecheck when a consumed type
widens one to `string`, and frontend switches over a union list every member even with a
`default` arm. Runtime tolerance for unknown values is unchanged.

### 2026-10-25: Swift design-system parity foundation (accepted; superseded by ADR-254)

[[docs/adr/250-swift-design-system-parity|ADR-250]] makes the token generator the single source of
the Swift design system and adds glass materials, centred in-window glass dialogs, web-sized
controls, Full effects in Swift and Settings as an in-window dialog. Phase 2b applies it to every
screen. It adds to [[docs/adr/249-revive-swift-app|ADR-249]] without editing it.

### 2026-10-25: Revive the Swift app (accepted; superseded by ADR-254)

[[docs/adr/249-revive-swift-app|ADR-249]] restores the Swift app from `d9b0836`, catches it up to
today's TypeScript app and brings it to full parity. Swift builds run only in the manual
`swift-build` workflow; `apps/native/` changes skip the application CI.

### 2026-10-22: Apple Foundation Models helper (accepted)

[[docs/adr/246-apple-foundation-models-helper|ADR-246]] adds Apple's on-device model next to Ollama through `vision-apple-ai`, a small Swift helper that speaks the Ollama chat format over stdin/stdout, built at release time on the Mac.

[[docs/adr/248-ollama-request-tuning|ADR-248]] sizes each Ollama request to the prompt, the model and the Mac's RAM: relevant tools only, bucketed `num_ctx`, `keep_alive` tied to the chat page, a steady prompt prefix and leaner tool results.

[[docs/adr/247-launch-background-work-bounds|ADR-247]] bounds and defers background work after launch: a 30 s pending limit for the insights count, a 15 s timeout on every Yahoo request, startup price fetches 20 s after boot, and a 30 s health watchdog while healthy.

### 2026-10-22: Dependency supply chain (accepted)

[[docs/adr/245-dependency-supply-chain|ADR-245]] makes installs wait 7 days for new releases, run no dependency lifecycle scripts and use the frozen lockfile, and replaces commitlint, concurrently, supertest, recharts in AI chat, clsx, cva, zustand, @visx/gradient, tailwindcss-animate, @fontsource, d3-sankey, archiver and read-excel-file with in-repo code proven equal by differential tests.

### 2026-10-21: Full effects switch (accepted)

[[docs/adr/244-full-effects-switch|ADR-244]] adds `AppSettings.fullEffects` (a boolean, off by default; [[docs/adr/255-cheaper-full-effects|ADR-255]] made it `auto|on|off` with default `auto`), which restores the effects removed or reduced to save GPU work within each tier's scope, exempts built-in panels from the ADR-075 large-display cap, and lets `scripts/mac-baseline.ts` measure the switch off and on with repeats.

### 2026-10-21: Backup before boot migrations (accepted)

[[docs/adr/242-backup-before-boot-migrations|ADR-242]] has the desktop app take a `.visionbak` backup before the backend applies pending migrations to an existing database, stop the launch if it fails, and remove audit-history leftovers only after migration 0004 is recorded.

### 2026-10-21: Portfolio tax per tax year (accepted)

[[docs/adr/240-portfolio-tax-per-tax-year|ADR-240]] makes the Belgian portfolio-tax dashboard use the viewed tax year's realized gains and transaction-date FX, and counts the TOB on the sale as well as the purchase; supersedes the dashboard statements of ADR-216.

### 2026-10-21: Import review owner choices (accepted)

[[docs/adr/239-import-review-owner-choices|ADR-239]] pairs Saxo CSV cash with the workbook by `Bk Record Id` and direction, limits nearby candidates to the row's own account and source id, adds per-row `row_choices` (keep both or same transaction), makes preview duplicate counts and disjoint commit counts match what commit writes, and reads Saxo and IBKR numbers in the export's own convention, holding back trades whose numbers disagree.

### 2026-10-21: Edit-check hook for shell edits (accepted)

[[docs/adr/238-edit-check-hook-for-shell-edits|ADR-238]] runs the ADR-227 edit-check hook after
`Bash` calls too. A start mark per call lets it check only the TypeScript and JavaScript files the
command wrote; calls that change more than 25 such files are skipped. AGENTS.md asks agents to
edit code with `Edit` or `Write`. No CI job or CI time is added.

### 2026-10-21: Cross-site guard for every method (accepted)

[[docs/adr/237-cross-site-guard-for-every-method|ADR-237]] makes the `/api` cross-site guard reject
cross-site and same-site requests of every method, `GET` included, so a malicious page can no
longer trigger aggregations, provider calls or timing probes. `/health` and SPA navigations stay
outside the guard. Amends ADR-063 and ADR-233.

### 2026-10-20: Simplify portfolio import reconciliation (accepted)

[[docs/adr/236-simplify-portfolio-import-reconciliation|ADR-236]] removes the bounded Kinesis
scopes, the IBKR, Saxo and Portfolio Performance proofs, plan fingerprints and receipt triggers.
Migration 0005 drops seven triggers and their functions; no table or row is dropped. Kinesis fiat
cash is ordinary brokerage cash. This is a breaking API change.

### 2026-10-20: Hash the native runtime payload once per installed version (accepted)

[[docs/adr/235-launch-runtime-verification-marker|ADR-235]] hashes the native runtime payload in
full on the first launch of each installed manifest and records a marker in the application data
directory. Later launches check only the file set and sizes and fall back to the full hash on any
mismatch. The boot trace shows `runtime_manifest_full` or `runtime_manifest_cached`.

### 2026-10-20: Print report PDFs with Electron's own Chromium (accepted)

[[docs/adr/234-electron-report-pdf-printing|ADR-234]] returns a print-ready report document from
`POST /api/reports/*` and prints it in the Electron main process with `webContents.printToPDF`
in a hidden, sandboxed, script-free window without network access. Puppeteer and the bundled
Chrome Headless Shell are removed. A plain browser opens its print dialog instead. This is a
breaking API change. It supersedes the PDF-browser part of ADR-155.

### 2026-10-20: Loopback-only backend (accepted)

[[docs/adr/233-loopback-only-backend|ADR-233]] makes the backend refuse any non-loopback bind and
fixes the Host allowlist to `localhost`, `127.0.0.1` and `::1` with the backend port. It removes
the Docker/LAN/browser-deployment leftovers: the `ADMIN_AUTH_TOKEN` bearer check and admin token
UI, CORS and `CORS_ORIGINS`, `SERVER_ALLOWED_HOSTS`, `TRUSTED_PROXIES`, the gzip middleware, HSTS,
the `HOSTNAME` bind fallback, `VISION_VITE_BIND_HOST` and the role-bootstrap connect retry. The CSRF
guard's Origin fallback accepts only the backend's own loopback origins. It supersedes the admin
token of ADR-063 and corrects ADR-077's status to superseded by ADR-176.

### 2026-10-20: Remove the Life scenario panel (accepted)

[[docs/adr/230-remove-life-scenario|ADR-230]] removes the Life scenario panel from the Portfolio
Forecast page, its saved `life_scenarios` setting and the `lifeScenarioPrepare` and
`lifeScenarioCompare` presentation kinds. Migration 0003 deletes the stored setting row. The
portfolio forecast endpoint is unchanged. This is a breaking API change.

### 2026-10-20: Remove audit history (accepted)

[[docs/adr/231-remove-audit-history|ADR-231]] removes the audit-history feature: the PostgreSQL
hash chain, the Electron signed receipt and macOS Keychain witness, the private audit bridge,
enrollment, device transfer, key rotation, retention, the Admin audit view and the
`db_editor_audit`, `split_audit` and `portfolio_retag_audit` tables. Migration 0004 drops the
tables; a one-time Electron cleanup removes the leftover receipt folder and Keychain item. The
broker re-tag recognises a repeat from the current assignments. It supersedes ADR-156, 157, 158,
160, 161, 162 and 163, and the audit parts of ADR-013, ADR-101, ADR-207 and ADR-222.

### 2026-10-20: Remove cloud AI, the Codex experiment and AgentCloak (accepted)

[[docs/adr/229-remove-cloud-ai-codex-and-agentcloak|ADR-229]] removes the OpenAI API investigation
route with its disclosure preview, grants, records, model allowlist and budget, the experimental
Codex route, AgentCloak, and the scoped reversible references. Investigations run only on the
configured Ollama endpoint; public web and provider research stay. Migration 0002 drops the
disclosure and reference tables and deletes non-local jobs. It supersedes ADR-138, 146, 147, 148,
149, 151, 159, 164, 167, 169, 170 and 171, and the OpenAI egress parts of ADR-145.

### 2026-10-20: TypeScript navigation MCP server (accepted)

[[docs/adr/228-typescript-navigation-mcp|ADR-228]] replaces the local-only TypeScript
language-server plugin from ADR-227 with `vision-typescript`, an in-repo MCP server over the
repository's own `tsserver`. Local and cloud sessions get symbol search, go-to-definition,
cross-package references, hover types and per-file diagnostics with no global install.

### 2026-10-20: Claude Code static-analysis aids (accepted)

[[docs/adr/227-claude-code-static-analysis-aids|ADR-227]] commits Claude Code tooling in the
repository: an asynchronous edit hook that runs the owning tsc project, ESLint and
dependency-cruiser on each edited file and wakes Claude only on errors; a cloud-only session-start
hook that installs dependencies; the TypeScript language-server plugin for local sessions; a
read-only PostgreSQL MCP server for a local database; and ast-grep (`bun run search:ast`). No CI
job or CI time is added.

### 2026-10-19: Kysely query builder over query() (accepted)

[[docs/adr/226-kysely-query-builder|ADR-226]] builds backend queries with Kysely against the
generated schema types. The driver runs compiled SQL through `query()`, so ambient transactions,
the slow-query log and row contracts keep working. Generated types brand ids and currencies and
type money amount columns as `MoneyAmount`.

### 2026-10-19: Static checks for agents (accepted)

[[docs/adr/225-static-checks-for-agents|ADR-225]] makes `bun run lint` run frontend ESLint,
`lint:deps` (dependency-cruiser: no runtime cycles, unresolvable or undeclared imports, app-to-app
imports, packages importing apps, or frontend imports of the Belgian tax engine) and `lint:dead`
(knip) in parallel. Frontend and backend share type-aware typescript-eslint rules from
`config/eslint-type-aware.mjs`. The checks run in the existing CI `Lint` job; no job is added.
Intended exports without a static importer carry the `@public` JSDoc tag; knip's duplicate-export
rule is off.

### 2026-10-19: Remove Alembic adoption (accepted)

[[docs/adr/224-remove-alembic-adoption|ADR-224]] removes the Alembic bridge, the takeover and
the drift check now that the only database is on the Kysely baseline. A database still on Alembic
is refused unchanged.

### 2026-10-19: Adopt Alembic 0126 and 0127 through a bridge (superseded by ADR-224)

[[docs/adr/223-adopt-alembic-0126-through-bridge|ADR-223]] amends ADR-222: a database stopped at
Alembic `0126` or `0127` gets the frozen `0127`/`0128` SQL from `db/alembic-bridge/` before the
fingerprint check. Electron reports a backend startup failure instead of polling for minutes.

### 2026-10-19: TypeScript migrations with Kysely; one squashed baseline (accepted)

[[docs/adr/222-typescript-migrations-kysely-baseline|ADR-222]] removes Python, Alembic and the
PyInstaller runner. `db/migrations/0001_baseline.sql` is the full schema at the former `0128`
head, and Kysely's migrator applies numbered SQL files in-process. The existing database is
adopted only at Alembic `0128` with an identical catalog fingerprint; only backups taken after the
switch restore. It supersedes ADR-027, ADR-165, ADR-166 and ADR-184.

### 2026-10-19: Proportional CI (accepted)

[[docs/adr/221-proportional-ci|ADR-221]] cuts `ci.yml` from about 22 jobs to seven and removes
the Quality Gate job. Pull requests run the frontend suite in two shards without coverage; pushes
to `main` keep the coverage ratchet. Native runtime verification and the live API contracts run
inside `Test (Backend)`, also on drafts. Trivy is removed from CI and release, Dependabot groups
updates per ecosystem, and release verification requires a passing `CI Complete` on the tagged
commit instead of re-running the suites. It supersedes the Trivy part of ADR-050.

### 2026-10-19: Branded ids, currency codes and Money values (accepted)

[[docs/adr/220-branded-ids-currency-codes-and-money|ADR-220]] brands entity ids and ISO currency
codes (`@vision/types/brands`) at the row-schema, route, wire-contract and frontend API
boundaries, so mixed-up ids and free-text currencies fail to compile. Server totals sum converted
figures as `Money` through `sumMoney`, which refuses to add different currencies. The existing
typecheck enforces it; no CI step is added.

### 2026-10-19: Minimal macOS Electron shell hardening; retire v1 backups (accepted)

[[docs/adr/219-minimal-electron-shell-hardening|ADR-219]] makes the shell macOS-only, flips
packaged Electron fuses before the ad-hoc seal (`NODE_OPTIONS` and inspect arguments off, asar
integrity and asar-only loading on, RunAsNode kept for the update installer), denies permissions
in every profile, sandboxes all renderers and refuses webviews. The watchdog pauses during sleep,
logout or shutdown skips backup-on-quit, native UI follows the Appearance choice, `.csv` files
offer Vision in Open With, and a banner shows backend loss. Restore refuses retired v1
(AES-256-CBC) backups. It supersedes ADR-040's v1-readable clause and extends ADR-155.

### 2026-10-19: Retire the source-launcher update channel (accepted)

[[docs/adr/218-retire-source-launcher-update-channel|ADR-218]] removes `launch.command`, the
`vision-source-launcher-*.zip` release asset with its source SBOM and attestation, and the
generated shell installer. The packaged app updater is the only in-app install path; development
runs report `update_mode: "source"` and open the release page. It supersedes the source-launcher
parts of ADR-023, ADR-116 and ADR-196.

### 2026-10-19: Compute Belgian tax figures on the server (accepted)

[[docs/adr/217-belgian-tax-figures-on-the-server|ADR-217]] removes the PIT/household engine, including
the assessment and the year tables, from the browser bundle. The tax store hydrates from `GET /api/belgian-tax/overview`, the editor's live
figures come from a debounced `POST /api/belgian-tax/compute`, and freezing, filing and exports
use server figures. It amends the lazily loaded engine of ADR-200 phase B2.

### 2026-10-19: Domain calculations run on the server (accepted)

[[docs/adr/216-server-owned-domain-calculations|ADR-216]] keeps financial figures on the
server; the browser only previews unsaved input. It adds `GET /api/planned-transactions/totals`,
returns the applied forecast `ensemble_weights`, and reads archived holdings from
`portfolio-summary?active=false` instead of rebuilding them in the browser.

### 2026-10-19: Test behaviour at stable boundaries (accepted)

[[docs/adr/215-behaviour-boundary-tests|ADR-215]] lets agents restructure code freely: tests that
assert internal structure may be deleted with a one-line reason, and a behaviour they alone
covered gets a boundary test in the same change.

### 2026-10-19: Retire the Vision Native Swift port (accepted; superseded by ADR-249, reinstated by ADR-254)

[[docs/adr/214-retire-vision-native-swift-port|ADR-214]] retires the Swift app under
`apps/native/`, its generators, CI jobs, frontend bridges and documentation, on Tor's decision.
It supersedes ADR-204, ADR-205, ADR-209, ADR-211 and ADR-212 (ADR-210 was already superseded)
and rejects the proposed ADR-213. Electron stays the only desktop app; the Electron native
PostgreSQL runtime, Vision Demo and the shared TypeScript logic and endpoints extracted during
the port stay.

### 2026-10-18: Move the backend into the Mac app in Swift (proposed; rejected 2026-10-19 by ADR-214)

[[docs/adr/213-vision-native-swift-backend|ADR-213]] proposes replacing the TypeScript backend,
route by route behind `openapi.yaml`, with a Swift backend (Hummingbird 2, PostgresNIO) running
inside the Mac app. PostgreSQL stays supervised; Docker/Linux and Electron keep the TypeScript
backend until they are retired. Decision record only; no code yet.

### 2026-10-18: Retire the helper document (accepted; superseded by ADR-214)

[[docs/adr/212-vision-native-retire-helper-document|ADR-212]] supersedes ADR-210's helper
document: native-only is the passing Debug Demo default, so the helper's entry, build, backend
route, Swift bridge and e2e mode are removed. The retained web document stays as the opt-out and
for every ineligible build; native-only stays Debug Demo only.

### 2026-10-17: Finish phase 4 without web content (accepted; superseded by ADR-214)

[[docs/adr/211-vision-native-without-web-content|ADR-211]] amends ADR-210: the helper document's
calculations (palette answers, tax report profile and context) and its storage move to Swift,
and a default-off native-only mode stops creating the WKWebView until CI and the macOS smoke
prove it. The e2e smoke measures the Electron Demo as the missing phase-0 baseline.

### 2026-10-17: Phase-4 go for ADR-209 and ADR-210 (accepted, default-off)

Tor gave the phase-4 go on 2026-10-17 on the condition that new authorities stay default-off.
[[docs/adr/210-vision-native-helper-document|ADR-210]] is accepted and implemented in the SDK
behind an explicit Debug Demo opt-in; [[docs/adr/209-vision-native-staged-web-retirement|ADR-209]]
is accepted and its native history is what that mode uses. Every other launch keeps the
retained web document; no real data moves.

### 2026-10-15: Isolate a native Demo helper document (proposed; accepted 2026-10-17; superseded by ADR-212)

[[docs/adr/210-vision-native-helper-document|ADR-210]] proposes a default-off Debug Demo
experiment with native presentation and routing plus a same-origin document for unchanged
TypeScript helpers and scoped storage. It records build/readiness and native-owner prerequisites;
no helper-only SDK mode, real-data migration or phase-4 completion is enabled by the proposal.

### 2026-10-15: Stage native route authority before web retirement (proposed; accepted 2026-10-17; superseded by ADR-214)

[[docs/adr/209-vision-native-staged-web-retirement|ADR-209]] proposes explicit opt-in native
history while the SDK retains renderer routing. It preserves query/leave-guard/Settings contracts
and records storage, helper-runtime and restore-readiness gates before web retirement. The proposal
and preparatory APIs do not certify switch-over or authorize real-data migration.

### 2026-10-12: Vision Native phase 1 hand-over (accepted; superseded by ADR-214)

[[docs/adr/205-vision-native-hand-over|ADR-205]] was accepted on 2026-10-12. It records what
phase 1 of Vision Native delivered (runtime, shell, backup, audit anchor, Demo variant, the
phase 1 exit checklist and backup interop in CI),
keeps the Demo-only rule until phase 4, lists the switch-over steps deferred to phase 4 (restore
through a backup, audit key and witness migration, Keychain service names, iCloud backup folder)
and the product questions for Tor.

### 2026-10-12: The pension type follows the tax return

[[docs/adr/203-belgian-tax-pension-type-activity-income|ADR-203]] adds the optional
`pensionKind` to a household pension activity, split as in box V of the return (codes 1228 /
1229 / 1211). The engine then leaves a pensioner's activity income out of the art. 147 al. 1, 2°
proportion (art. 147 al. 1, 2°, b-c), tests the statutory-pension limit on the gross amount, keeps
the art. 153 limit on the total net income and applies AAFisc 40/2011 no. 19 under the quotient.

### 2026-10-12: Vision Native is a Swift app target (superseded by ADR-214)

[[docs/adr/204-vision-native-swift-app-target|ADR-204]] records a separate Swift app, Vision
Native (`apps/native/`, `com.vaultvoyager.vision-native`), with its own data directory. It runs
only on the Demo dataset until the phase 4 switch-over, targets Apple-silicon Macs on current
macOS, installs locally with a personal-team signature and has no updater. The backend and data
are unchanged. It supersedes nothing yet. Swift checks run on a GitHub-hosted macOS runner, and
the Belgian tax engine (which runs in the frontend today) moves behind a backend endpoint before
the Tax screen goes native.

### 2026-10-11: The household region decides the own-home regime

[[docs/adr/202-belgian-tax-region-and-own-home-baskets|ADR-202]] supersedes ADR-054 for the
mortgage region only: the Flemish or Walloon own-home regime follows the household's region (the
fiscal domicile on 1 January of the assessment year, special finance law art. 5/1 §2), and
`mortgageRegion` is deprecated but kept. The optional `home.mortgageSharePartnerB` gives each of
two borrowers their own woonbonus or chèque habitat basket.

### 2026-10-11: Tax partners map to account owners by a fixed rule

[[docs/adr/201-belgian-tax-partner-account-mapping|ADR-201]] supersedes ADR-200 §7 for the
mapping only: account owner `me` is partner A, `partner` is partner B, and `joint` accounts are
split 50/50. The mapping is fixed in the frontend, not stored; the backend reports amounts per
account owner.

### 2026-10-11: Belgian tax is computed for a household of one or two partners

[[docs/adr/200-belgian-tax-household-model|ADR-200]] replaces the single-person tax profile with a
version-2 household (one or two partners, several income activities each, dated relationship
events) under the `belgian_tax_household_v2` and `belgian_tax_household_snapshots_v2` setting
keys. The assessment mode follows WIB 92 art. 126 per income year, tax is computed per partner,
and the frontend upgrades v1 data automatically on first load. Partner ids `A` / `B` are the
contract for the later mapping to account owners.

### 2026-10-11: Every TypeScript project uses exactOptionalPropertyTypes and no explicit any

[[docs/adr/198-exact-optional-property-types|ADR-198]] turns on `exactOptionalPropertyTypes` in
every TypeScript project, widens optional properties that accept `undefined` to `T | undefined`,
removes the last explicit `any` and makes the backend `no-explicit-any` lint rule an error.

[[docs/adr/199-belgian-tax-source-verification|ADR-199]] requires every Belgian tax rule and
amount to be traced to a primary source in a rule coverage matrix, and records the corrections
that audit produced (self-employed forfait, art. 88 marital-quotient cap, CSSS scale and
household base, frozen IY 2025 amounts, post-reform IY 2026 table).

### 2026-10-11: The frontend compiles with the backend's stricter TypeScript flags

[[docs/adr/197-stricter-frontend-compiler-flags|ADR-197]] turns on `noUncheckedIndexedAccess`,
`noImplicitOverride`, `noImplicitReturns`, `erasableSyntaxOnly` and `verbatimModuleSyntax` for the
frontend's source and tests, and converts the bundle-size guard to TypeScript.

### 2026-10-11: The Electron shell is strict TypeScript compiled into out/

[[docs/adr/196-electron-shell-typescript|ADR-196]] converts the Electron shell to strict
TypeScript that `tsc` compiles to CommonJS in `packaging/electron/out/`. Every launch, test and
packaging path builds first, and `paths.ts` `appRoot` locates the resources that are not compiled.

### 2026-10-11: Repository scripts are strict TypeScript run on Bun

[[docs/adr/195-repository-scripts-typescript|ADR-195]] converts every JavaScript script under
`scripts/` and `apps/node-backend/scripts/`, and the script tests, to strict TypeScript that Bun
runs directly. CI type-checks them and installs a pinned Bun in every job that runs one.

### 2026-10-10: Runtime contracts cover the backend reads and the frontend client

[[docs/adr/194-runtime-contracts-completion|ADR-194]] completes ADR-193: almost every backend
query whose rows are read is checked against a row schema kept per area in `database/rows/`,
`query<R>()` defaults to `unknown` rows, backend source and tests turn on
`noUncheckedIndexedAccess`, and the frontend checks about 170 more API calls with wire schemas
that require every field the backend always sends, including the save responses the UI reads.

### 2026-10-08: Zod runtime contracts at the boundaries

[[docs/adr/193-zod-runtime-contracts|ADR-193]] checks boundary data at runtime with zod: HTTP
requests through one `parseInput` helper (400 on failure), adapter output, stored parser configs
and PostgreSQL rows through data contracts (they block in every environment, production included,
and never answer 400), selected frontend API reads, and every Electron IPC channel.

### 2026-10-08: Backend tests move to strict TypeScript

[[docs/adr/192-backend-tests-strict-typescript|ADR-192]] converts the backend Vitest suites to
strict TypeScript over a few pull requests, checked by a separate strict `tsconfig.tests.json` in
the backend typecheck and CI.

### 2026-10-08: Backend source is fully strict TypeScript

[[docs/adr/191-retire-backend-checkjs|ADR-191]] converts the backend entry point to `main.ts` and
retires the checkJs program, its `noImplicitAny` ratchet and the ambient module shims, leaving the
strict `tsconfig.json` as the only backend type check.

### 2026-10-08: The sweep's primitive wishes become shared primitives

[[docs/adr/190-primitives-follow-up|ADR-190]] extends ListRow, Button, menu items,
SegmentedControl, Alert and PageHeader, adds Disclosure, RowMenu and the Select none-sentinel
helpers, adopts them on every screen and dialog, and moves the five native selects in the
portfolio import session to the design-system Select.

### 2026-10-07: Proved brokerage cash history

[[docs/adr/189-proved-brokerage-cash-history|ADR-189]] adds complete proved cash-only review,
source-owned broker transfer classification, literal withdrawal fee expenses and guarded rollback.

### 2026-10-07: Proved in-kind income recognition

[[docs/adr/188-proved-in-kind-income-recognition|ADR-188]] records literal income already represented
by proved acquired units separately from ordinary income and gains. Immutable paired receipts guard
repeat imports, rollback and downgrade; no legal tax classification is inferred.

### 2026-10-07: Every remaining screen and dialog adopts the design system

[[docs/adr/187-completeness-sweep|ADR-187]] finishes the redesign roadmap by moving the money,
tax, portfolio asset, research, analysis, AI chat, admin and shared surfaces onto the design
system with one primary action and a ••• menu per page, row menus, segmented controls and
selects, consistent states, undo or confirm per action, and sentence-case navigation labels.

### 2026-10-07: Backend source moves to strict TypeScript by directory

[[docs/adr/186-backend-strict-typescript|ADR-186]] converts the Node backend from JSDoc JavaScript to
strict TypeScript one directory group at a time, checked by a separate strict tsconfig in CI while
the remaining JavaScript keeps the checkJs gate and ratchet.

### 2026-10-07: Shared packages are strict TypeScript source

[[docs/adr/185-shared-packages-typescript|ADR-185]] replaces the JavaScript and hand-written
declarations in `@vision/types` and `@vision/shared-utils` with strict TypeScript that every runtime
loads directly, checked in CI by `bun run typecheck:packages`.

### 2026-10-07: Python is type-checked with mypy --strict (superseded by ADR-222)

[[docs/adr/184-strict-python-type-checking|ADR-184]] checks Alembic env and migrations, repository
scripts and the packaged Alembic wrapper with `mypy --strict` in a required CI job, using
hash-pinned dev requirements.

### 2026-10-06: Remaining screens adopt the design system

[[docs/adr/183-remaining-screens-redesign|ADR-183]] merges Portfolio and Performance, gives Net
worth an assets-and-debt hero, renames Statistics to Insights, reorders Import file-first, puts
Planned actions in words and menus, and restyles Settings as a sectioned window.

### 2026-09-04: Provisional latest portfolio snapshot

[[docs/adr/125-provisional-latest-portfolio-snapshot|ADR-125]] keeps the newest portfolio snapshot
raw until a later point enables two-sided spike detection. The performance API marks that point as
provisional, and the Performance page explains the status beside the chart controls.

### 2026-09-04: Net-worth history requires an active source

[[docs/adr/124-net-worth-active-source-span|ADR-124]] removes the inactive-transaction fallback
from the net-worth start-date probe. Inactive-only ledgers now return no snapshot history, while
investment snapshots can still establish the series.

### 2026-09-04: Effective-date current balances

[[docs/adr/123-effective-date-current-balances|ADR-123]] keeps future-dated ledger rows visible but
excludes them from current balances and history until their application-timezone date. Forecasts
receive those rows as a distinct, always-on scheduled-actual overlay.

### 2026-09-04: Normalized saved-chart filters

[[docs/adr/122-normalized-saved-chart-filters|ADR-122]] replaces saved-chart identifier arrays with
three foreign-keyed membership tables. The repository preserves the array-shaped API contract and
updates memberships atomically.

### 2026-09-04: Belgian tax Zustand slice

[[docs/adr/121-belgian-tax-zustand-slice|ADR-121]] moves persisted Belgian-tax state and atomic
actions into the shared settings store, narrows production subscriptions with selectors, and
coalesces multi-year comparison calculations while preserving the live current-year preview.

### 2026-09-04: Cash-flow cache date keys

[[docs/adr/120-cashflow-cache-date-keys|ADR-120]] converts the three forecast cache/history date
keys from free text to PostgreSQL `DATE`, preserves their string boundary contracts, and records
why the live logical `user_id` cache partition remains.

### 2026-09-04: Trigger-owned `updated_at` policy

[[docs/adr/119-trigger-owned-updated-at-policy|ADR-119]] makes the shared PostgreSQL trigger the
final authority for every mutable table with `updated_at`, and adds update timestamps to the three
audited mutable tables that lacked them.

### 2026-09-04: Balance-provenance lateral naming

[[docs/adr/118-balance-provenance-lateral-naming|ADR-118]] (Accepted) renames the account-level SQL lateral to `BALANCE_PROVENANCE_LATERAL`. It supersedes ADR-107's outdated name and clarifies that current balance values come from the per-currency helpers while the shared lateral returns provenance only.

### 2026-09-04: On-demand Electron vibrancy

[[docs/adr/117-on-demand-electron-vibrancy|ADR-117]] (Accepted) supersedes ADR-072's always-present macOS material. The typed renderer bridge now enables `under-window` vibrancy only while the effective visual-effects tier is enhanced and removes it for standard, reduced, cleanup, and auto-adapt downgrades.

### 2026-09-04: Native vibrancy substitutes persistent web blur

[[docs/adr/129-native-vibrancy-substitutes-persistent-web-blur|ADR-129]] (Accepted) makes the active native macOS material replace `backdrop-filter` on persistent cards, chrome, hero surfaces, the app top bar, and the full-window modal scrim. Thin navigation and thick transient panels keep local blur.

### 2026-08-31: Gated release candidate promotion and artifact attestation

[[docs/adr/116-gated-release-candidate-promotion|ADR-116]] (Accepted) publishes Docker candidates
without tags, scans and migration-tests the exact digest, and promotes only a passing index. The
release scan shares CI's accepted-risk file, while the DMG, native ZIP, and source-launcher ZIP gain
GitHub attestations before the release is created. (Source-launcher ZIP retired by ADR-218.)

### 2026-08-31: Asynchronous import materialized-view refresh

[[docs/adr/115-asynchronous-import-materialized-view-refresh|ADR-115]] (Accepted) removes full materialized-view scans from the import response path. The pipeline awaits forecast-cache invalidation after transfer reconciliation, schedules one coalesced rebuild of the three managed views, and documents the resulting eventual-consistency boundary for MV-backed projections.

### 2026-08-31: Native deterministic Vision Demo runtime

[[docs/adr/114-native-deterministic-demo-runtime|ADR-114]] (Accepted) moves Vision Demo from its
separate Docker stack to the same bundled native runtime as production, while retaining a distinct
application-data directory, runtime identity, PostgreSQL cluster, port, roles, and database. A
disposable migrated build database produces a checksummed custom-format synthetic seed. Demo
launch activates it with exact row-count validation, detailed readiness, and automatic rollback.

### 2026-08-30: Native macOS runtime with optional Docker provider

[[docs/adr/113-native-macos-runtime|ADR-113]] (Accepted) makes a bundled, Vision-managed PostgreSQL
18.6 cluster, standalone migration executable, Bun backend, and Chrome Headless Shell the normal
macOS and packaged-Electron runtime. Docker Compose remains an explicit provider. Existing Docker
installations require an opt-in, fail-closed logical migration with all-table row counts,
attachment hashes, representative API/PDF verification, an authoritative cutover marker, and a
preserved stopped Docker rollback source.

### 2026-08-19: Retire the legacy split-payment overpayment trigger

[[docs/adr/112-retire-legacy-split-overpayment-trigger|ADR-112]] (Accepted) — Migration 0088
drops the pre-squash `trg_split_payment_overpayment_guard` before widening
`split_payments.amount`. Upgraded databases converge on the fresh-install trigger inventory, while
`splitService.addPayment` remains the authoritative exact four-decimal cap under a row lock.
This supersedes only ADR-013's database-trigger defense-in-depth claim.

### 2026-08-19: Complete legacy investment delete cascades during conversion

[[docs/adr/111-complete-legacy-investment-delete-cascades|ADR-111]] (Accepted) — Migration 0087
now recognizes orphan portfolio transactions as residue of the former inheritance-schema delete
path. It warns with their IDs, omits them from the canonical flat copy to match
`ON DELETE CASCADE`, preserves the source rows in `legacy_inh_*` for downgrade, and retains the
legacy sequence high-water mark so omitted IDs are not reused. Those rollback copies can later be
removed only through the verified-backup manual cleanup documented by ADR-109. This supersedes only ADR-109's
abort-on-orphan rule.

### 2026-07-11: Detection-layer / narration-layer split for local-LLM insights

[[docs/adr/110-insight-detection-narration-layer-split|ADR-110]] (Accepted) — Splits the AI insight /
anomaly agent into two layers by **cost**, not by feature. **Detection layer** (new subscriptions,
price creep, category outliers, cash forecast) is plain deterministic code — same cost class as any
page — so it runs automatically on page load with zero LLM involvement and zero hallucination risk;
also exposed as one read-only `insightsDigest` tool
(`apps/node-backend/src/services/aiChat/tools/insights.js`) whose return contract
(`{ subscriptionCreep:{new,priceChanges}, categoryOutliers, cashForecast }`, undismissed findings
only, pre-capped) is the sole cross-layer interface. **Narration layer** (local Ollama model explains
/ prioritizes / phrases the precomputed findings) is the only part that spends inference and the only
part gated behind an explicit click. Records why a **scheduled background narration job was rejected**
(unprompted inference on unknown hardware) and that this reasoning is scoped to narration only — the
detection layer is not click-gated. **Surfacing**: a Statistics-page panel (reuses
`RecurringDetectionPanel.tsx` Card UI) + a button badge counting undismissed findings; **no** new
dashboard banner/card (un-arbitrated `AppLayout.tsx` banner stacking + the `SuggestionCard` `6785a3eb`
removal precedent). Narration tool-call reliability resolved via the **server-side pre-call** approach
— the tool runs server-side before the model turn and its result is fed into context, so the model
only narrates and never decides whether to fetch. Extends ADR-024's no-external-calls guarantee and
its `global.fetch` fetch-spy CI test (`aiChatService.test.js`) to the new narration path. Builds on
[[docs/adr/024-local-llm-chat|ADR-024]]; does not weaken it.

### 2026-07-10: Accounts UX remake (budgeting) + Portfolio accounts v2 (broker tags)

[[docs/adr/107-accounts-budgeting-ux-remake|ADR-107]] (Accepted) — Restructures the budgeting accounts surface around **Glance → Overview → Ledger**: one anchor+delta balance definition (ADR-094 lateral, now returning `anchor_date` + `post_anchor_count`) on every surface — dashboard widget, hub, net-worth — each with a provenance subline ("as of {date} bank statement + {n} entries since"); reconciliation becomes a first-class per-account flow (statement input, drift preview, re-anchor / show-transactions-since exits) instead of a permanent red badge; the hub groups Cash & Savings · Portfolio · Liabilities · Archived with subtotals and a Net cash line; a new **`/accounts/:id` ledger route** (first consumer of the backend's per-account running-balance window) becomes the feature's center of gravity; lifecycle cleanup (one Close verb, merge preview + receipt, opening-balance field, dormant flags hidden). Look-changing scope explicitly signed off by the user; visual language (ADR-105) untouched. Driven by the 2026-07-10 four-pass accounts research (TODO.md).

[[docs/adr/108-portfolio-accounts-v2-broker-tags|ADR-108]] (Accepted) — Replaces the flag-hidden ADR-091/100 per-account holdings machinery with **whole-lot broker tagging**: every lot belongs to exactly one broker account (`portfolio_transactions.account_id`, migration 0052 — no new columns), sells consume same-broker lots, in-specie transfers/closes are bulk re-tags that carry basis — giving per-broker positions **and P&L** as partitions of the one global engine (Σ partitions ≡ global totals, parity-tested; tax stays global). Broker cash = reconcile-anchored ordinary ledger fed by real transfers + imported brokerage cash statements (kept and fixed per user decision) — **no synthesized trade cash legs**. Deleted rather than fixed: `tradeCashLegService`/ADR-090 legs, `moveHoldingService` + `/move`, snapshot `value_by_account` walk + by-account history endpoint/chart (rebuilt later on a persisted side table), and the `VITE_ENABLE_PER_ACCOUNT_HOLDINGS` flag itself — mooting ~9 filed bugs. Supersedes the UI scope of ADR-090/091/095/100 and retires ADR-103's flag. Implementation plan: TODO.md § Accounts feature research 2026-07-10 → 5️⃣.

### 2026-07-10: Accounts-rewrite decisions (D1–D5) — four addenda

Decision records for the accounts rewrite (TODO.md → Feature work → "Accounts rewrite").
D1/D4/D5 implementation landed with the 2026-07 integration (migrations 0066/0067/0069/0073/0075

- `accountService` + the opening-balance and reconcile endpoints).

**ADR-088 addendum** — D1: implicit account minting on INSERT stays, but identity becomes
case/whitespace-insensitive (`lower(btrim(name))` unique expression index; trigger + service
layer normalize identically; blanking `bank_account` on UPDATE now also NULLs `account_id`).
D5: lifecycle active → closed (`is_active=false` + new `closed_at`) → delete only when zero
referencing rows, with the 409 routing to close. Plus the **contract runbook**: four explicit
preconditions (parity query zero; all string readers flipped incl. `mv_bank_balances` re-grain;
import writes the FK; drop ships as its own revision with rollback) — until then no new code may
bind to the `bank_account` string. See [[docs/adr/088-account-entity|ADR-088 addendum]].

**ADR-089 addendum** — D2: `multi_currency_cash` is activated for real. Cash becomes per-currency
series keyed `(account_id, currency)`: anchor+delta partitions by currency, all consumers
(`getBankBalances`, hub, net worth, `mv_bank_balances`) move to that grain, statement/drift moves
to an `account_statement_balances` side table (per-currency drift), Revolut keeps ONE account with
per-currency rows (replaces the filed split-per-currency fix; Wise's split stays valid),
`accounts.currency` becomes the primary/reporting currency. Sequenced inside rewrite Phase C, not
piecemeal. See [[docs/adr/089-account-typed-model|ADR-089 addendum]].

**ADR-094 addendum (second)** — D4: guarded opening-balance anchor. A dedicated
`POST /api/accounts/:id/opening-balance` creates one server-stamped system row per
(account, currency): `amount 0`, `balance` = opening figure, `is_transfer=true`,
`transfer_source='opening'` (new CHECK value, `'trade'` precedent). The 2026-06-25 balance
write-protection stays intact — this is the single auditable exception; manual accounts can
finally anchor. See [[docs/adr/094-balance-reconciliation-drift|ADR-094 addendum]].

**ADR-103 addendum** — D3: go decision. `VITE_ENABLE_PER_ACCOUNT_HOLDINGS` flips default-on as
the final phase (E) of the accounts rewrite, strictly after identity (B) + balance engine (C),
gated on eight prerequisite fixes (per-account sell-units validation, moveHoldingService,
CloseAccountDialog NaN, snapshot split rescale, sanitize Σ-invariant, import dedup account_id,
instrument-less rows path, per-account snapshot persistence). Funding-account picker and bulk
lot-assignment UX come in scope with it; flag kept temporarily as kill-switch. See
[[docs/adr/103-per-account-holdings-ui-flag|ADR-103 addendum]].

**Round 2 (same day) — four rewrite-adjacent forks decided (D6–D9):**

**ADR-095 addendum** — D6: instrument-less brokerage rows (sleeve interest, unmapped
distributions, custody fees) route `'cash'` — one signed sleeve transaction auto-categorized by
row kind — instead of erroring "unresolved instrument". Accepted trade-off: they live in the
ledger, not per-instrument portfolio analytics. Resolves prerequisite 7 of the ADR-103 gate. See
[[docs/adr/095-brokerage-account-import|ADR-095 addendum]].

**ADR-060 addendum** — D7: NUMERIC(18,4) is the domain money precision. One alignment revision
widens the (15,2) sibling money columns (splits, planned, loan schedule,
`accounts.statement_balance`, raw tables); new money columns (incl. `account_statement_balances`
from the ADR-089 addendum) ship at (18,4). Rollback: re-narrow with USING round(). See
[[docs/adr/060-may-2026-monetary-precision-and-deduplication-audit|ADR-060 addendum]].

[[docs/adr/109-flat-investments-schema-canonical|ADR-109]] (Accepted) — D8: the flat
investments/portfolio_transactions shape is canonical; legacy inheritance installs (base + 7
children + view) convert via a guarded one-time migration (parity pre-flight, name-swap,
rename-based rollback, no-op on flat installs). Ends runtime `to_regclass` shape-probing (≥11
files), conditionally-absent FKs (incl. `portfolio_transactions.account_id` — needed by rewrite
Phase E), and the side-table idiom. Converted installs may remove the renamed rollback relations
through `alembic/manual/drop_adr109_legacy_relations/` only after a verified logical backup.
**Supersedes ADR-004** (status updated).

**D9 (no ADR — recorded on the TODO finding):** portfolio-transaction recurrence fields are
**badge-only by design**; the missing backend consumer is not a bug. Remaining work is hygiene:
interval whitelist, `end ≥ start` validation, clearing stale fields on recurrence-off.

[[docs/adr/127-no-synthetic-fx-for-account-totals|ADR-127]] (Accepted) — Account and merge-preview
converted totals exclude partitions whose source or requested target exchange rate is unavailable.
Affected APIs return native partitions plus explicit incomplete metadata; the UI shows the native
amounts and never presents a silent 1:1 fallback as a valid converted total.

[[docs/adr/128-account-currency-running-balances|ADR-128]] (Accepted) — Transaction running
balances are partitioned by both account and currency. The main Transactions page exposes explicit
Currency and Running balance columns; account-detail sparklines use only the account's declared
currency rather than connecting incomparable currency series.

[[docs/adr/135-compatibility-cutoff-for-september-retirements|ADR-135]] (Accepted) — Ends the
transaction-date response alias, runtime `bi-weekly` normalization, the Belgian-tax
`federalPITTotal` alias, completed browser settings migrations, and the browser-only insight
dismissal gate. Migration 0106 removes only proven-equal persisted tax aliases. The decision records
that the recurrence release gate and centrally unknowable browser-profile census were explicitly
overridden rather than completed.

[[docs/adr/145-bounded-ai-research-orchestration|ADR-145]] (Accepted; partly superseded by ADR-229) — Adds provider-neutral,
recoverable AI investigations, bounded local document and public-web research, structured evidence
answers, and an opt-in consent-bound OpenAI Responses egress helper without requiring a container.

[[docs/adr/146-explicit-selected-evidence-cloud-synthesis|ADR-146]] (Accepted; superseded by ADR-229) — Preserves the two
cloud-planning modes and adds explicit final synthesis from a manually selected, previewed evidence
bundle. The cloud receives no tools, database access, or implicit local context.

[[docs/adr/159-experimental-isolated-codex-route|ADR-159]] (Accepted for synthetic experimentation; superseded by ADR-229) —
Adds an opt-in, admin-only Codex App Server session with disposable state, macOS Seatbelt, a local
allowlisted proxy, device-code login, and a fixed fictional turn. Private input remains blocked.

[[docs/adr/165-reviewed-fresh-database-baseline|ADR-165]] (Accepted; superseded by ADR-222) — Uses one reviewed
PostgreSQL 18 SQL snapshot for empty installs and preserves the historical Alembic graph. Existing
installations defer the no-data-rewrite 0119 bridge until a restore-tested maintenance window.

[[docs/adr/166-maintained-database-canonical-conversion|ADR-166]] (Accepted; superseded by ADR-222) — Converts the
reviewed maintained legacy installation to the exact fresh `0119` shape during an explicit
maintenance window. Old timestamps are interpreted as UTC; the 390-row archive is exported and
verified. A full backup, retained prior database, and guarded rollback remain available.

[[docs/adr/167-packaged-openai-api-release-gate|ADR-167]] (Accepted historical decision;
packaged disablement superseded by ADR-171; superseded by ADR-229) — Kept the OpenAI API investigation route disabled
when live synthetic acceptance had been declined. Its evaluation evidence remains historical.

[[docs/adr/173-conditional-settings-replacement|ADR-173]] (Accepted) — Requires loaded persistence
baselines for whole-value settings mutation, rejects stale saves, and defines browser/Electron
queues plus explicit internal/admin/restore writer policy.

[[docs/adr/174-single-instance-daily-job-catch-up|ADR-174]] (Accepted) — Supports one backend
instance per shared database and coalesces overdue daily work using successful-completion checkpoints.

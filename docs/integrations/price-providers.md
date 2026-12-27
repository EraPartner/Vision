---
title: Integration - Price Providers
type: integration
description: Live and historical price feeds for stocks, crypto, and other investments. Startup price refresh is skipped when the host is offline (2026-05-03).
date: 2026-12-24
last_modified: 2026-12-24
updated: 2026-12-24
tags:
  [
    integration,
    price,
    stocks,
    crypto,
    api,
    historical-quotes,
    quote-backfill,
    phase-1,
    eur-to-usd-mapping,
    data-sanitization,
    kinesis,
    offline-resilience,
    price-history-default,
    provider-timeout,
    parallel-fetching,
    startup-optimization,
    network-reachability,
    ssrf,
    url-safety,
    binance-pagination,
    gap-fill,
    daily-granularity,
    densify,
    research,
    adr-079,
    adr-082,
    capability-map,
    quota-governor,
    macro,
    macroeconomic,
    fred,
    dbnomics,
    eurostat,
    provider-pinned,
  ]
aliases:
  [price providers, market data, Binance, Kinesis, Yahoo Finance, live prices]
status: active
related_code:
  [
    [apps/node-backend/src/services/priceProviderService.ts],
    [apps/node-backend/src/services/quoteBackfillService.ts],
    [apps/node-backend/src/services/prices/priceProviderRegistry.ts],
    [apps/node-backend/tests/priceProviderRegistry.test.ts],
    [apps/node-backend/src/lib/network.ts],
  ]
---

# Integration: Price Providers

## Overview

Price providers fetch live and historical market prices for investments, supporting multiple asset classes and data sources.

> [!info] Note (2026-04-16)
> The **net worth endpoint** (`GET /api/info/net-worth`) no longer calls price providers at request time. Investment values are now pre-computed daily via `portfolioPerformanceSnapshotService` and persisted to `portfolio_performance_snapshots`. Price providers are used only during snapshot backfill (application startup) and hourly refresh cycles, not during request handling.

## Supported Providers

### Manual

- **Asset Classes**: All
- **Usage**: User enters prices manually
- **Implementation**: No API calls, uses stored `current_price`

### Binance

- **Asset Classes**: Crypto
- **API**: Binance market data API
- **Endpoint**: `https://api.binance.com/api/v3/ticker/price` (live); `/api/v3/klines` (historical)
- **Features**:
  - Real-time crypto quote data
  - Broad pair coverage
  - **Full-window paginated history (2026-05-31):** Historical fetch uses `/api/v3/klines` with `startTime`/`endTime`/`limit=1000` (BINANCE_PAGE_LIMIT) across the full holding window. A runaway guard of 30 pages maximum (BINANCE_MAX_PAGES) logs a `WARN` if hit. The old `days = Math.min(daysDiff, 365)` cap that silently discarded all history older than ~1 year has been removed. A crypto position held since 2023 now receives 3+ years of daily closes on first backfill. Cache key is window-aware: `binance-history:${symbol}:${dayKey(start)}:${dayKey(end)}`.

### Kinesis

- **Asset Classes**: Metals, commodities
- **API**: Kinesis market trendline API
- **Endpoint**: default `https://api.kinesis.money/api/market-data/trendlines` via `KINESIS_BASE_URL` ([[apps/node-backend/src/config/kinesisConfig.ts]])
- **Features**:
  - Live/latest price from trendline points
  - Historical points from same symbol stream
  - Symbol resolution from either explicit `price_provider_id` or configured asset-name mapping
  - **EUR-to-USD remapping (2026-04-25):** When `price_provider_id` is set to a EUR-denominated symbol (e.g., `KAU_EUR`, `XAU_EUR`), it is remapped to its USD equivalent (`KAU_USD`, `XAU_USD`) before API requests. Unmapped EUR symbols trigger a `WARN`-level log message to catch misconfiguration early, since Kinesis only provides USD symbols
  - **Currency conversion for EUR investments (May 2026):** Live prices converted to investment currency at current FX rate; historical series converted per-date using historical FX rates (single bulk-loaded query). EUR-denominated investments now store currency-native prices instead of USD
  - **Stale-run removal (2026-04-26):** Kinesis API occasionally stalls for 60–137 hours (observed on KAU/KAG), returning ≥ 8 consecutive identical prices before jumping to new levels. Sanitizer collapses these runs to first point only, preserving correct price level without chart flatlines
  - **Edge-point anomalies (2026-04-26):** Year-boundary rollover bugs cause first/last points at ~50% of real price (Jan 1, 2025 artifact on KAU observed). Edge sanitizer checks first and last points using local needle ratio `1.8x`, replacing anomalies with neighbor value
  - Isolated needle-spike sanitization (up/down) replaces only confirmed single-point anomalies using geometric interpolation from neighboring points, preserving non-spike detail; thresholds are tuned for moderate one-day needles (robust `6σ`, bridge `4σ`, min jump `18%`, local needle ratio `1.8x`)

> [!warning] Kinesis `timeFrame` unit ambiguity (open follow-up)
> The Kinesis provider's default `timeFrame=60` parameter has an unresolved unit ambiguity: `kinesisConfig.ts` comments say "minutes"; `docs/reference/environment-variables.md` says "days"; `providerHealthService` probes using 60. The value was deliberately **not changed** in the 2026-05-31 daily gap-fill work. Changing it without first running an empirical diagnostic (fetching with different values and inspecting returned point density) risks breaking Kinesis history coverage. Resolve via a targeted diagnostic before any change. Tracked in `TODO.md`.
> Note: `normalizeHistoryPoints` deduplicates by date, so finer-than-daily provider cadence does not itself cause sparsity — only missing date rows do.

### Yahoo Finance

- **Asset Classes**: Stocks, ETFs, Metals
- **Implementation**: Web scraping / Yahoo Finance API
- **Features**:
  - Real-time quotes
  - **Batched quote requests (2026-05-29):** `PROVIDERS.yahoo` in `priceProviderRegistry.ts` now issues a single `yahooFinance.quote([symbols])` call for all Yahoo-backed investments, normalizing the result to an array. A portfolio of ~30 holdings drops from ~30 outbound requests to 1. The per-symbol chart-close fallback (`_fetchYahooLatestClose`) is retained for symbols unresolved by the batch and for whole-batch failure.
  - Previous close fallback when real-time quote is unavailable/zero
  - Historical data
  - Wide coverage
  - Supports futures-style metals tickers (for example, `GC=F`)

### Custom

- **Asset Classes**: All
- **Configuration**: Custom latest/history URLs and JSON paths
- **Usage**: For proprietary or unsupported APIs

#### Custom Provider URL Constraints (2026-05-29)

Custom provider URLs (`price_provider_url`, `price_provider_latest_url`, `price_provider_history_url`) are validated at two points to prevent SSRF:

1. **Write time** (`investmentService.ts`): scheme and IP-literal check (no DNS resolution) — rejects non-http(s) schemes and IP-literal private/loopback/link-local addresses with a 400 before the row is stored.
2. **Fetch time** (`priceProviderRegistry.ts`): full DNS resolution via `assertPublicHttpUrl` (with `resolveDns: true`), repeated for every redirect hop. Responses are capped at 5 MB.

URLs that target private networks (RFC 1918, loopback, CGNAT `100.64/10`, cloud metadata `169.254.169.254`, IPv6 ULA/link-local) are blocked at both boundaries. See [[docs/security/input-validation#outbound-request-guard-ssrf-2026-05-29|Input Validation — SSRF guard]] for the full range list and module reference.

## Live request concurrency

Custom and Kinesis live holdings and unresolved Yahoo chart fallbacks run with at most six
workers per provider batch. A worker retains its slot until response-body parsing and fallback
work complete. Yahoo still attempts one bulk quote call first. Failures stay isolated to their
holding; no holdings are discarded to enforce the bound.

The limit applies to one provider batch, not all server requests combined. Market quote requests
have their own six-call bound, documented in [[docs/api/marketLookup]]. Provider quotas and
process-wide traffic limits are separate concerns.

## Historical Quote Cache

- Historical quotes for provider-backed assets are persisted in `asset_price_history` (daily close per investment).
- `GET /api/investments/:id/price-history` uses read-through behavior: read DB first, fetch provider when coverage is missing, then upsert refreshed rows.
- Startup backfill for held unit-based assets (`stock`, `etf`, `crypto`, `metals`) is orchestrated by [[apps/node-backend/src/services/quoteBackfillService.ts|quoteBackfillService]]:
  - Computes **holding windows** (periods where units > 0) from transaction history
  - Fetches and sanitizes historical prices (provider-agnostic spike detection)
  - Persists quotes only within holding windows
  - Cleans up stale quotes outside windows after backfill
  - Ignores `is_active` flag — all investments with transaction history get quotes
- Lightweight hourly refresh via `refreshActiveHoldingQuotes()` updates currently-held investments (7-day lookback, open windows only)
- **Daily gap-detecting backfill (2026-05-31, ADR-065):** `backfillHoldingGaps({ thresholdDays })` runs on a daily `setInterval` in `warmup.ts` (wrapped in `withInFlightGuard` + offline guard). It detects interior gaps in `asset_price_history` that `needsHistoryRefresh` cannot catch (endpoint-only check), then re-fetches with `force=true` to bypass the short-circuit:
  - `holdingWindowsNeedBackfill(holdingWindows, storedDates, { thresholdDays=9, todayUtc })` — pure fn; walks `[windowStart, ...storedDatesInWindow, windowEnd]` per holding window; returns `true` if any consecutive-date gap exceeds the threshold (`GAP_THRESHOLD_DAYS=9` — above weekend/holiday gaps, below ~14-day biweekly cadence).
  - Covers **all** holding windows including closed positions, unlike the hourly refresh.
  - If `result.filled > 0`, `computeAndStoreSnapshots()` is called so Performance and Net Worth charts reflect the denser history.
  - Idempotent: `filled` increments only when the stored row count actually grows; a run against an already-dense series makes one DB read per investment and no provider calls.
- Transaction-triggered refresh via `refreshQuotesForInvestment()` (fire-and-forget) handles single-investment updates on buy/sell/edit
- **`force` option on `fetchHistoricalPrices`:** `force=true` bypasses both database coverage and the provider memory cache for Yahoo, Binance, Kinesis, and custom history. Provider failure still returns persisted history. `dbOnly=true` takes precedence and prevents outbound requests even when `force` is set.
- **Yahoo windows:** Cache keys include the symbol and UTC start/end days. A narrow request cannot satisfy a wider history request. Yahoo receives an inclusive start day and an exclusive end bound at the day after the requested final day. Returned points are still filtered to the caller's exact bounds before persistence.
- **Binance pagination timeout:** Each history page has a fresh 8-second abort signal, including
  response-body reads. A stalled page returns persisted history without saving a partial provider
  result; a later call can retry. This is a per-page bound, with at most 30 pages per fetch.
- Startup live refresh now prioritizes fast availability for Kinesis-backed investments: when a valid persisted `current_price` exists, it is used immediately and the external Kinesis refresh is deferred to background execution.
- If provider fetch fails, history requests fall back to persisted DB rows.
- `fetchLivePricesDetailed` uses provider-consistent cache keys, including investment-scoped keys for `custom`/`kinesis` to keep cache reads and writes aligned. In the Swift app the key is the provider with what it is asked (symbol, or address and path), so a corrected symbol or address is asked at once.
- Live refresh keeps an explicit Binance batch fetch block in `fetchLivePricesDetailed` for crypto provider efficiency.
- Kinesis sanitization is applied before latest extraction and before historical cache/persist writes so cached history avoids isolated trendline needles ([[apps/node-backend/src/services/priceProviderService.ts]]).
- `fetchHistoricalPrices` sanitizes Kinesis points and persists through `saveHistoricalPointsToDatabase()` before returning (moved from `_saveHistoricalPointsToDatabase`, now exported) ([[apps/node-backend/src/services/priceProviderService.ts]]).
- Persisted Kinesis history can be re-sanitized in place via `sanitizePersistedKinesisHistory()`: it scans `investments.price_provider='kinesis'`, loads persisted `asset_price_history` points, applies isolated spike sanitization, upserts corrected points with source `kinesis`, and returns `{ processed, updated, correctedPoints, failed }`.
- Internal historical-fetch refactor in `fetchHistoricalPrices` extracts shared range-filter and persist+resolve helpers to reduce duplication while preserving provider-specific behavior, cache keys, and fallback semantics ([[apps/node-backend/src/services/priceProviderService.ts]]).
- **Range-filtering on persist (2026-04-26):** `_persistAndResolve()` now filters historical points to the requested `[fromMs, toMs]` window before saving to the database via `saveHistoricalPointsToDatabase()`. Providers (Yahoo, Binance, Kinesis) return data beyond the requested bounds; previously, all points were persisted unfiltered, causing `cleanupStaleQuotes` to delete thousands of out-of-window rows on every startup, which were then re-inserted on the next startup. The in-memory provider cache still retains the full response for reuse across multiple window calls, but only the relevant subset is persisted to the DB.

## Currency, Units and Splits (Swift app, December 2026)

A stored price is always per unit the user holds, in the currency of the holding. The rule is
`QuoteCurrency` ([[apps/native/Sources/VisionBackend/Prices/QuoteCurrency.swift]]), for live prices,
history and backfill alike:

- **Hundredths:** Yahoo quotes London in pence (`GBp`, `GBX`), Johannesburg in cents (`ZAc`) and Tel
  Aviv in agorot (`ILA`). Such a price is divided by 100.
- **Another currency:** the currency Yahoo names, the quote part of the Binance pair (a dollar
  stablecoin counts as USD) or the ending of the Kinesis symbol is converted to the holding's
  currency. A live price uses the latest stored rate, a close the stored rate on or before its own
  day.
- **No stored rate:** the price is left out. The holding keeps its stored price (`cached`), and the
  day gets no close. The ECB's daily rates of a currency that is only quoted, not booked in, are
  fetched with the closes that need them.
- **No currency named:** a custom address answers in the currency of the holding.
- **Binance symbols:** a pair is used as it is, a single coin is priced in dollars (`SOL` is
  `SOLUSDT`), and a pair quoted in another coin (`ETHBTC`) has no price.
- **Splits:** Yahoo states its closes in today's units. The closes from before a split that is booked
  are multiplied back by the split's ratio, and so are those of a position that was sold before the
  split. Units held through a split that is not booked are today's units and keep Yahoo's closes.
  Closes that still jump by the ratio on the day of the split are not restated yet and stay. Binance,
  Kinesis and custom closes are stored as they come. That Yahoo's chart closes are adjusted for splits
  is from Yahoo's own description of its Close column; it was not tested against a live answer.
- **Day of a close:** the exchange's own calendar day, not the day in UTC.

The setting `quote_history_basis` remembers per investment what its closes were made from: a hash of
the source, the currency, the booked splits and the days a position closed
([[apps/native/Sources/VisionBackend/Prices/QuoteBasis.swift]]). When that changes, the next backfill
fetches the closes again and replaces them. Closes without an entry are from before December 2026 and
are replaced the same way at the first start, except where they cannot be wrong. Offline, the next
start tries again.

Another symbol, provider or address deletes the stored closes at once and starts a backfill. A holding
that becomes manual keeps them. A provider's answer is stored only while the holding still has the
source and currency it was asked for.

## Usage

### Configure Investment

```javascript
POST /api/investments
{
  "name": "Bitcoin",
  "symbol": "BTC",
  "asset_class": "crypto",
  "price_provider": "binance",
  "price_provider_id": "BTCUSDT"
}
```

### Refresh Prices

```javascript
POST / api / investments / refresh - prices;
```

Response:

```json
{
  "updated": 10,
  "total": 15,
  "prices": {
    "1": 45000.0,
    "2": 185.5
  },
  "priceSources": {
    "1": "live",
    "2": "close",
    "3": "cached"
  }
}
```

## Price Provider Fields

| Field              | Type      | Description          |
| ------------------ | --------- | -------------------- |
| price_provider     | enum      | Provider name        |
| price_provider_id  | string    | Provider-specific ID |
| price_provider_url | string    | Custom endpoint URL  |
| price_updated_at   | timestamp | Last price fetch     |

### Aggregate UI freshness

Portfolio UI totals derive an aggregate freshness status from active live-provider holdings. They
use `MIN(price_updated_at)` because the oldest constituent quote limits the truth of an aggregate
`as of` claim. Manual holdings are excluded. A missing or invalid timestamp on any live holding
produces a localized not-fetched state, while a manual-only aggregate has no live-price caption.

The PDF report contract below remains different by design: its backend helper uses
`MAX(price_updated_at)` to report the latest recorded price update. It must not be interpreted as a
guarantee that every holding in the report was updated at that instant.

## Rate Limits

- Binance: provider/network dependent
- Kinesis: provider/network dependent
- Yahoo: Depends on usage

## Error Handling & Offline Fallback

If price fetch fails:

- Fallback to previous close where available (Yahoo)
- Fallback to latest historical close from Yahoo chart data when quote fields are unavailable
- Fallback to existing stored `current_price` (`cached` source) when provider data is unavailable
- Fallback to last persisted `asset_price_history` point (`historical_fallback` source) when live providers are unreachable and in-memory cache is cold (e.g., app restart with no internet)
- Log error
- Continue with other investments

**Offline Resilience (Apr 2026):**
Each fallback source is tracked in the refresh response as `priceSources: Record<investmentId, PriceSource>`. The frontend uses this to differentiate:

- `live`: Fresh real-time quote — no warning
- `close`, `cached`: Potentially stale but known good — no warning
- `historical_fallback`: Database-backed but may be stale — frontend shows warning toast `portfolio.refreshedPricesStale` with count of stale prices

This makes graceful offline degradation visible without blocking the user.

**Startup Behavior When Offline (May 2026):**
During server startup, before any price refresh attempts, `isInternetReachable()` decides if the host is online. Since [[docs/adr/271-privacy-settings-network-policy|ADR-271]] it sends nothing: offline mode or no routable interface address reads as offline. The startup refresh is also skipped when Settings › Privacy turns market data off or sets `priceRefresh` to `manual`. When offline:

- **Startup refresh skipped**: `refreshInvestmentPricesOnStartup()` is not called
- **Historical backfill skipped**: `backfillHistoricalAssetQuotes()` is not called
- **No timeouts**: Avoids 5–15s burn-time on per-call timeouts waiting for unreachable providers
- **Cached/DB fallback**: Snapshots and info endpoints use existing stored `current_price` and `asset_price_history` rows
- **Faster readiness**: `/health/detailed` ready status reached ~15 seconds sooner when offline

Scheduled hourly refreshes (`refreshActiveHoldingQuotes()`) also skip themselves when `isInternetReachable()` returns false, when market data is off, or when `priceRefresh` is `manual`; with `daily` the hourly tick runs the `price_refresh` daily job instead. Every price-provider request goes through `policyFetch("marketData", …)` and is refused while market data is off or offline mode is on.

**Startup Delay and Yahoo Timeout (Oct 2026):**

- When online, the startup historical quote backfill and `refreshInvestmentPricesOnStartup()` start 20 s after boot (`STARTUP_PRICE_REFRESH_DELAY_MS`) so they do not compete with the first Dashboard load
- Every yahoo-finance2 request, including the crumb fetch, has a 15 s timeout (`YAHOO_FETCH_TIMEOUT_MS` in `services/prices/yahooClient.ts`)
- See [[docs/adr/247-launch-background-work-bounds|ADR-247]]

**Provider Timeout Safety (Apr 2026):**

- Binance ticker fetch now includes `signal: AbortSignal.timeout(8_000)` to abort after 8 seconds if the provider is unreachable/slow
- Prevents hung refresh requests that would block startup or user-initiated refreshes indefinitely
- Timeouts fall through to cached/historical fallback without blocking other providers

**Parallel Provider Fetching (Apr 2026):**

- The four provider buckets in `fetchLivePricesDetailed` (Binance, Yahoo, Custom, Kinesis) are now wrapped in async IIFEs and awaited via `Promise.allSettled()`
- Changes from sequential bucket execution (wall time = sum of provider times) to parallel execution (wall time = max of provider times)
- Improves overall refresh latency, especially when individual providers are slow or unresponsive
- Failures in one provider (e.g., timeout) no longer block execution of other providers
- Fallback chain is applied per-investment based on individual provider success/failure

**Custom Provider Health Recording (2026-04-28):**

- Custom provider now records success/error health metrics via `recordProviderSuccess('custom')` and `recordProviderError('custom', err)` to maintain consistency with Yahoo, Binance, and Kinesis health tracking
- Previously custom provider errors were silently logged without health recording

**Binance Symbol Coercion Fix (2026-04-28):**

- Binance historical symbol coercion now correctly appends `USDT` only when symbol lacks a known quote suffix
- Previously: `symbol.replace(/EUR$/, 'USDT')` was a no-op on non-EUR symbols (e.g., `BTCUSDT` remained unchanged, no USDT appended)
- Now: Logic checks for existing `EUR`, `USDT`, `USDC`, `BUSD`, `BTC`, `ETH` suffixes before appending `USDT`, preventing duplicate suffixes
- **Binance Ticker Validation (2026-04-28):** Parsed ticker prices now validate `Number.isFinite(p) && p > 0` before populating priceMap, preventing NaN/zero prices from being stored as valid quotes

**Price Cache Eviction (2026-04-28):**

- In-memory price cache now runs scheduled `sweepExpiredCacheEntries()` every 5 minutes (with `unref()` for graceful shutdown) to prevent unbounded Map growth
- Previously relied on lazy-delete only; large portfolios over extended uptime could accumulate orphaned cache entries
- Entries expire based on provider-specific TTLs (typically 60 minutes for live quotes)

Code links: [[apps/node-backend/src/services/prices/priceProviderRegistry.ts]], [[apps/node-backend/src/services/priceProviderService.ts]]

**Price History & Report Timestamp Metadata (Apr 2026):**

- Price-history endpoint (`GET /api/investments/:id/price-history`) now defaults `db_only=true` to prevent accidental external-fetch when no query is supplied (safe default for offline-first). Frontend can opt out with `?db_only=false` for explicit provider refresh.
- Backend provides `getLatestPriceUpdatedAt()` helper returning `MAX(price_updated_at)` across active non-manual investments for report provenance.
- Portfolio PDF reports include a "Prices as of <date>" meta row on the cover page. If prices are >1 day old, age in days is shown. If no live prices ever recorded, shows "No live prices recorded".

## Research Aggregation Layer (ADR-079)

The research aggregation layer (`apps/node-backend/src/services/research/`) builds on this provider infrastructure to serve a provider-agnostic `/api/research/*` surface for arbitrary-symbol market research. It reuses `providerHealthService` for health-signal routing and adds three new mechanisms:

- **Capability map** — routes each data type (quote/chart/fundamentals/analyst/news) to an ordered provider preference per asset class.
- **Quota governor** — per-minute in-memory + per-day persisted token buckets (via the `provider_quota` table) guard against free-tier 429s.
- **Type-aware TTL cache** — research data for arbitrary symbols is cached in memory only and is **never written to `asset_price_history`**.

All five adapters are wired (Yahoo needs no key; Twelve Data, Finnhub, FMP, and Alpha Vantage activate when their API key is set in the root `.env` — see [[docs/adr/080-layered-env-loading-shared-secrets|ADR-080]]). See [[docs/features/research|Research Feature]] and [[docs/adr/079-multi-provider-research-aggregation|ADR-079]] for full details.

> [!info] FMP base URL (2026-06-16)
> FMP retired its legacy `/api/v3` base URL for accounts not subscribed before 2025-08-31. The FMP adapter now uses the current **stable API** at `https://financialmodelingprep.com/stable` with symbol passed as a query param. `FMP_API_KEY` is unchanged. See [[docs/adr/079-multi-provider-research-aggregation#follow-up-note--fmp-stable-api-migration-2026-06-16|ADR-079 follow-up note]] for details.

> [!info] Quote / chart / news provider ordering — Yahoo-first (2026-06-16)
> The capability map (`capabilityMap.ts`) was reordered so that **Yahoo leads the `quote`, `chart`, and `news` default chains**, with paid providers (Twelve Data, Finnhub, FMP, Alpha Vantage) as fallbacks. Yahoo is keyless and carries no contractual per-day cap, so routing it first avoids burning paid-tier quota on the highest-frequency data types. The aggregator's fall-through semantics are unchanged — a Yahoo failure still routes to Twelve Data → Finnhub → …. `fundamentals.default` remains FMP-first (Yahoo's fundamentals depth is shallower). See [[docs/adr/079-multi-provider-research-aggregation#follow-up-note--yahoo-first-provider-ordering-for-quote--chart--news-2026-06-16|ADR-079 follow-up note (2026-06-16)]] for the full change table and rationale.

> [!info] Fundamentals: one composed data type, not raced (2026-06-16)
> **Fundamentals is the only data type that is composed rather than raced.** `GET /api/research/scorecard` and the AI chat research tool call `researchAggregator.fetchFundamentals()`, which fetches **FMP and Yahoo in parallel** and merges their fields with FMP preferred. FMP-only fields (e.g. `interestCoverage`) and Yahoo-only fields (e.g. `forwardPE`, `freeCashFlow`) both appear in every response — the result is the union. `meta.provider` is `"fmp+yahoo"` when both contribute, or the single provider name when only one responds. All other research data types (quote, chart, news, analyst, search) continue to use the race-to-first capability-map chain unchanged. See [[docs/adr/079-multi-provider-research-aggregation#follow-up-note--fundamentals-merged-across-fmp--yahoo-2026-06-16|ADR-079 follow-up note (2026-06-16)]].

> [!info] Macro vertical (ADR-082, 2026-06-17) — provider-pinned, never persisted
> The macroeconomic data vertical adds **three new adapters** to the research aggregation layer: `fredAdapter` (keyed via `FRED_API_KEY`), `eurostatAdapter` (keyless, first-party), and `dbnomicsAdapter` (keyless). Unlike the equity data types above, **macro series are provider-pinned, not raced** — a series code (e.g. `CPIAUCSL` on FRED) identifies exactly one provider. Two aggregator functions handle this: `searchMacro(query)` fans out across all usable macro adapters in parallel (union, not race), and `fetchMacroSeries({ provider, seriesId, range })` routes to exactly one provider with no fallback chain.
>
> Two new endpoints are exposed under the existing `/api/research` surface: `GET /api/research/macro/search?q=` and `GET /api/research/macro/series?provider=&series_id=&range=`. Both carry the standard `meta.provider`/`meta.source` provenance envelope.
>
> **Storage boundary:** macro observations are cached in memory only (TTLs: `macro_search` 1 h, `macro_series` 12 h) and are **never written to `asset_price_history`** — the ADR-079 storage boundary is preserved. FRED is quota-governed (`{ perMinute: 120 }`); Eurostat and DBnomics are unmetered. No DB migration is required — macro reuses the existing `provider_quota` table and the `provider_api_keys` table (migration 0043) for the FRED key.
>
> With no `FRED_API_KEY`, the surface degrades gracefully to the keyless Eurostat catalog and DBnomics fetch-by-id (ECB rates, OECD CLI). See [[docs/adr/082-macroeconomic-indicators-data-vertical|ADR-082]] and [[docs/features/research#macroeconomic-indicators-adr-082|Research Feature — Macro section]] for full details.

## Adding a Price Provider

Unlike the [bank-adapter seam](bank-adapters.md#adding-new-banks), adding a price provider is **not**
a single registration point. The provider identity is spread across backend dispatch, a database
CHECK constraint, and the OpenAPI contract. The frontend picker gets its normal membership and ordering from
the backend catalog instead of maintaining separate Add and Edit dialog lists. It also keeps a
compact offline/loading fallback catalog in `usePriceProviderCatalog.ts`. The current touchpoints:

> [!note] The steps name files of the archived backend and frontend ([[docs/adr/287-archive-the-javascript-code|ADR-287]]).
> The Swift counterparts are in `apps/native/Sources/VisionBackend/`; find each by its type name. The
> database and contract steps apply unchanged.

**Backend**

1. Add the fetch strategy to `PROVIDERS` in `services/prices/priceProviderRegistry.ts`.
2. Add a `SUPPORTED_PROVIDERS` entry (key/name/description) in `services/priceProviderService.ts`.
3. Extend live-price fetching in the same file: add the provider's key to the
   `stale = { … }` bucket and to either `idBasedProviders` or `investmentBasedProviders`.
4. Add per-provider handling in `fetchHistoricalPrices` (`services/priceProviderService.ts`).
5. Add a probe entry in `services/providerHealthService.ts` when the provider supports a useful
   health probe.

**Database** 6. Add the value to the `investments_price_provider__vtype` CHECK on
`investments.price_provider` via a **new** numbered `db/migrations/` file. The column is `TEXT` with
`CHECK (price_provider IN (...))`, defined in `db/migrations/0001_baseline.sql`. SQLite cannot alter
a CHECK in place, so the migration rebuilds the `investments` table.
See [[docs/guides/migrations#What ALTER TABLE can and cannot do|Database Migration Guide]] and
[[docs/adr/263-sqlite-replaces-postgresql|ADR-263]].

**Contract + frontend** 7. Add the value to the `price_provider` enum in `openapi.yaml`, and
update the hand-written `PriceProvider` union in `apps/frontend/src/types/api.ts`. 8. Add the provider to `FALLBACK_CATALOG` in `features/portfolio/usePriceProviderCatalog.ts` so an
existing holding remains editable while the catalog request is loading or unavailable. Add an
`addInv.provider.hint.*` localization key and `HINT_KEYS` mapping when the backend's English
description is not sufficient. Add and Edit both render the shared `PriceProviderFields`, so
they need no separate per-dialog catalog edits.

> [!tip] Reducing this cost
> Live fetching already groups providers into identifier-based and investment-based descriptor
> loops. Historical fetching still has provider-specific branches. The database enum and OpenAPI
> union remain explicit compatibility boundaries. The backend serves the normal frontend option
> catalog; the frontend fallback is an explicit offline-resilience touchpoint.

## Related

- [[docs/api/investments|API: Investments]]
- [[docs/api/admin|API: Admin]] (Kinesis history sanitization endpoint)
- [[docs/api/research|Research API]] — provider-agnostic research surface
- [[docs/features/portfolio|Feature: Portfolio]]
- [[docs/features/research|Research Feature]] — capability map, quota governor, cache TTLs
- [[docs/performance/chart-downsampling|Chart Data Downsampling]]
- [[docs/adr/065-daily-gap-fill-dense-asset-history|ADR-065]] — Daily gap-fill decision record (Binance pagination, force-refetch, gap-threshold rationale)
- [[docs/adr/079-multi-provider-research-aggregation|ADR-079]] — Research aggregation architectural decision
- [[docs/adr/082-macroeconomic-indicators-data-vertical|ADR-082]] — Macro data vertical (FRED + Eurostat + DBnomics, provider-pinned, in-memory only)

Code links: [[apps/node-backend/src/services/priceProviderService.ts]], [[apps/node-backend/src/config/kinesisConfig.ts]], [[apps/node-backend/src/main.ts]], [[apps/node-backend/src/routes/admin.ts]], [[apps/frontend/src/features/portfolio/usePriceProviderCatalog.ts]], [[apps/frontend/src/features/portfolio/PriceProviderFields.tsx]], `0019_asset_price_history_cache`

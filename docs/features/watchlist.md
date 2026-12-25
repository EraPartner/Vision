---
title: Watchlist Feature
type: feature
status: active
date: 2026-12-24
last_modified: 2026-12-24
updated: 2026-12-24
tags: [feature, watchlist, investments, tracking, alerts, phase-3.6, offline-resilience, online-status-detection, api-client-migration, validation, june-2026, backtest, added-price, adr-097, destructive-confirm]
description: Investment watchlist for tracking securities not yet in the portfolio with target price alerts. June 2026: POST/PATCH return 400 ValidationError for invalid fields; what-if backtest shows return since add date using added_price (migration 0058, ADR-097).
aliases: [watch list, price alerts, investment tracking]
related_code:
  - apps/frontend/src/pages/research/WatchlistPage.tsx
  - apps/frontend/src/features/research/useWatchlistData.ts
  - apps/frontend/src/features/portfolio/AddToWatchlistDialog.tsx
  - apps/frontend/src/hooks/usePortfolio.ts
  - apps/frontend/src/types/watchlist.ts
  - apps/frontend/src/lib/api.ts
  - apps/node-backend/src/routes/watchlist.ts
  - apps/node-backend/src/repositories/watchlistRepository.ts
---

# Watchlist Feature

## Overview

The Watchlist feature (`/research/watchlist`) allows users to track securities they are interested
in but have not yet added to their portfolio. Users can set target prices and receive visual
indicators when targets are met. The retired `/portfolio/watchlist` alias now renders Not Found.

## Data Model

### TypeScript Type

```typescript
interface WatchlistItem {
  id: number;
  symbol: string;
  name: string;
  provider: string;
  target_price?: number;
  current_price?: number;
  created_at: string;
  updated_at: string;
}
```

### Database Table: `watchlist`

| Column          | Type      | Description                 |
| --------------- | --------- | --------------------------- |
| `id`            | SERIAL    | Primary key                 |
| `symbol`        | VARCHAR   | Ticker symbol               |
| `name`          | VARCHAR   | Security name               |
| `provider`      | VARCHAR   | Price provider key          |
| `target_price`  | DECIMAL   | Optional target price alert |
| `current_price` | DECIMAL   | Latest fetched price        |
| `created_at`    | TIMESTAMP | Creation timestamp          |
| `updated_at`    | TIMESTAMP | Last update timestamp       |

## API Endpoints

### GET /api/watchlist

Returns all watchlist items with current prices.

Implementation note:

- Backend list pagination now normalizes `limit` and `offset` (`limit` clamped to `1..5000`, `offset` floored at `0`) to prevent pathological page sizes while preserving payload shape (`{ items, total, limit, offset }`) ([[apps/node-backend/src/routes/watchlist.ts]]).
- Backend watchlist list endpoint now uses repository one-query pagination (`getAllWithCount`) instead of separate list + count calls, preserving filter/order/response semantics while reducing DB round-trips ([[apps/node-backend/src/routes/watchlist.ts]], [[apps/node-backend/src/repositories/watchlistRepository.ts]]).

### POST /api/watchlist

Adds a security to the watchlist. Required fields: `name`, `asset_class`, `target_price`.

### PATCH /api/watchlist/:id

Updates a watchlist item (e.g., set target price). All fields are optional (partial update).

### Input Validation (June 2026)

POST and PATCH now validate typed fields before the database layer, returning `400 ValidationError` for:

- `target_price` that is not a finite number ≥ 0
- `asset_class` outside `{stock, etf, crypto, metals}`
- `currency` that is not a 3-letter alphabetic code

Previously these reached the typed DB column and surfaced as opaque 500 errors. Callers sending valid data are unaffected.

See [[docs/api/watchlist|Watchlist API]] for the full error-response table.

### DELETE /api/watchlist/:id

Removes a security from the watchlist.

## Display Logic

The watchlist page uses a smart display strategy:

- **Current price and target**: Aligned amounts remain visible on each row; an unavailable quote is named explicitly.
- **At or below target**: A status badge indicates that the current price meets the target.
- **Above target**: A percentage shows the distance above the target.
- **Since added**: Shows a signed percentage from the stored added price

Security names and descriptive text wrap instead of truncating. Below 36rem of list-container width, prices and target details stack beneath the security information; wider lists align them at the right.

Target amounts and status occupy separate lines so a status badge does not shift the amount alignment.
Target distance and since-added change use the shared `DeltaPill`: direction, semantic gain/loss
tone, neutral zero, and locale-aware precision therefore match the other market-change surfaces.

## Keyboard controls

Each row has a labelled Open chart button. The security name links to Market lookup; the row itself is not an additional click target. A ••• menu also offers Open chart, Open in Market lookup and Remove (destructive, last, confirmed). The row menu identifies the item's name and symbol ([[docs/adr/187-completeness-sweep|ADR-187]]). In the chart dialog, the target-price button identifies the edit action,
item, and current value, with a visible focus ring and tooltip. Opening its editor focuses the
labelled price input immediately.

## API Integration (Phase 3.6)

### ApiClient Watchlist Methods

**Phase 3.6 Enhancement**: WatchlistPage now uses encapsulated `apiClient` methods instead of raw `fetch()` calls, improving code maintainability and enabling shared error handling.

Available methods:

- `getWatchlist(params?)` — `GET /api/watchlist` with optional `limit`/`offset` pagination
- `createWatchlistItem(data)` — `POST /api/watchlist` to add item
- `updateWatchlistItem(id, data)` — `PATCH /api/watchlist/:id` to update (e.g., set target price)
- `deleteWatchlistItem(id)` — `DELETE /api/watchlist/:id` to remove item — **gated by a destructive confirm dialog since Aug 2026** (`useConfirmDialog`; the row's target price and notes are deleted with it and cannot be recovered). Previously the trash icon fired the mutation directly; Remove now lives in the row ••• menu.
- `getMarketQuotes(symbols)` — `GET /api/market/quotes?symbols=...` to fetch current prices for multiple symbols

All methods are typed and integrate with React Query for caching and invalidation.

Code links: [[apps/frontend/src/lib/api.ts]], [[apps/frontend/src/pages/research/WatchlistPage.tsx]]

## Price Updates

Watchlist prices are updated when:

1. The user manually refreshes investment prices via `POST /api/investments/refresh-prices`
2. The price provider service fetches live prices for all tracked symbols
3. **Phase 3.6**: `useWatchlist()` and `useDeleteWatchlistItem()` in `features/research/useWatchlistData.ts` own watchlist reads/deletion, while `useMarketQuotesQuery` uses `watchlistKeys.quotes(symbols)` for the shared current-quote cache.

## API Client Migration (2026-04-29)

**AddToWatchlistDialog** refactored to use encapsulated `apiClient` methods instead of raw `fetch()` calls:

- Replaced 3 raw `fetch()` calls with `searchMarket()`, `getMarketQuotes()`, `createWatchlistItem()` from api client
- Removed hardcoded `API_BASE_URL` dependency (now sourced via api client)
- Uses the canonical `ResearchSearchItem` type from `[[apps/frontend/src/types/research.ts]]`
- Dialog now benefits from shared error handling, retry logic, and timeout controls

### Prefill from Market Lookup (2026-06-16)

`AddToWatchlistDialog` accepts an optional `prefill?: WatchlistPrefill` prop:

```typescript
interface WatchlistPrefill {
  symbol: string;
  name: string;
  type?: string; // maps to asset class auto-detection
  currency?: string;
  price?: number; // seeds the target price field
}
```

When `prefill` is provided the dialog **skips its internal search step**: it seeds the selected asset, auto-detects asset class from `type`, sets currency, and defaults the target price to the current price. The user is one confirm away from adding the item. Search-based usage (no `prefill`) is completely unchanged.

The primary caller of the prefill path is `[[apps/frontend/src/pages/research/MarketLookupPage.tsx]]`: when a Yahoo symbol's detail view is open, the "Add to watchlist" item in the page header ••• menu opens this dialog pre-populated from the current live quote. See [[docs/features/market-lookup|Market Lookup]] for the full quote-header action context.

## Offline Resilience

The watchlist page gracefully degrades when offline:

- **Online status detection**: Uses `useOnlineStatus()` hook to monitor browser connectivity
- **Query gating**: Quotes query is enabled only when `isOnline`, preventing unnecessary API calls during offline periods
- **Conditional refetch**: refetchInterval is conditional on `isOnline`; when offline, no background refetches occur
- **Retry strategy**: `retry: 1` only when online; offline requests skip retries to fail fast
- **Dialog handling**: Add/edit dialogs wrap queryFns in try/catch, set `retry: false`, and `refetchOnWindowFocus: false` to prevent unhandled rejections or spinner storms
- **User feedback**: When quotes are unavailable (offline or provider error), a banner displays showing i18n key `watchlist.quotesOffline` ("Live quotes unavailable. Showing target prices only.")
- **Target price fallback**: Page continues to show target prices and allow editing even when live quotes are unavailable
- **Inline target editing**: The chart dialog's target-price editor is a labeled form. Enter and the named Save button submit the same single update; Cancel never submits. After a successful save and watchlist refresh, the open chart uses the refreshed target price without requiring the dialog to be reopened.

Code links: [[apps/frontend/src/pages/research/WatchlistPage.tsx]], [[apps/frontend/src/hooks/useOnlineStatus.ts]]

## i18n Fixes (2026-04-28)

**Dutch Localization Cleanup:**

- Fixed corrupted `watchlist.empty` i18n key in Dutch (`nl.json`): previously contained ~80 escaped backslashes instead of actual newline character (`\n`)
  - Fixed in: `i18n/source/nl.json`, `apps/frontend/src/locales/nl.ts`, `packaging/electron/i18n/nl.json`
- Translated `portfolio.refreshPricesFailedTitle` from English "Refresh prices failed" to Dutch "Bijwerken van koersen mislukt"
- Translated `portfolio.recordTxnFailedTitle` from English "Record transaction failed" to Dutch "Registreren van portfoliotransactie mislukt"

**Dutch Translation Gap — RESOLVED (2026-06-16):**

- The `*FailedTitle` keys (categories/recipients/transactions/portfolio — 18 keys total) that
  previously displayed English text in the Dutch locale are now fully translated in
  `i18n/source/nl.json`. No remaining `*FailedTitle` gap.

## What-If Backtest (2026-06-18, ADR-097)

`WatchlistPage` shows a **"Since added {date} +X%"** label for each item that has an `added_price`:

```
return = (current_price − added_price) / added_price × 100
```

`added_price` is snapshotted from the live quote at the moment the item is added. This gives a concrete "had I bought when I added it" answer without requiring price-history coverage back to the add date.

### Database column

Historical migration 0058 added `added_price NUMERIC(18,6) NULLABLE` to the `watchlist` table; the column is part of the `0001` migration baseline.

### API behavior

`POST /api/watchlist` now accepts `added_price` as an optional field. If not supplied, the backend
attempts to set it from the live quote returned by the market-lookup provider at add time. If no
live quote is available, `added_price` is stored as `null` and the "Since added" label is omitted.

`PATCH /api/watchlist/:id` can update `added_price` (e.g., to reset the baseline).

See [[docs/api/watchlist|Watchlist API]] for the updated request/response shape.

> [!info] Migration required
> The "Since added" UI is gated on `added_price` being non-null, so existing watchlist items will
> not show the backtest label until `added_price` is set. After applying migration 0058 and
> re-adding items (or manually PATCHing `added_price`), the label appears automatically.

## Adding from Watchlist

Users can promote a watchlist item to a full portfolio investment with one click, which:

1. Opens the `AddInvestmentFromMarketDialog` pre-filled with the watchlist data
2. Creates the investment in the portfolio
3. Optionally removes the item from the watchlist

## Related Features

- [[docs/features/portfolio|Portfolio]] — Full investment tracking
- [[docs/features/market-lookup|Market Lookup]] — Finding securities to add to watchlist or portfolio
- [[docs/integrations/price-providers|Price Providers]] — Live price fetching
- [[docs/adr/097-portfolio-research-analytics|ADR-097]] — Watchlist backtest decision (added_price approach)
- [[docs/api/watchlist|Watchlist API]] — added_price field and updated POST/PATCH contract

## Clarity and recovery feedback

Watchlist list-query failures have a retry action and do not appear as empty onboarding. Cached rows remain visible after refresh failure. Target-price comparisons appear only for finite positive input, so invalid text is not interpreted as a zero target.

## Shared target presentation

Target distance, since-added return, Add-dialog preview and chart-domain padding now share the
pure TypeScript Research presentation helpers in `packages/shared-utils/src/research/presentation.ts`. List and
chart target-validity conventions remain distinct, and source provenance stays with the original
read. In the Swift app the list, the chart window and the Add dialog compare in the currency of the
target: a quote or close in another currency is converted at the latest stored euro rate first, and a
price quoted in hundredths (`GBp`) counts as its whole currency. Without a stored rate the price
shows in its own currency and nothing is compared.

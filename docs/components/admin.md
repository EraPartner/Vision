---
title: Admin Pages
type: component
status: active
date: 2026-12-23
updated: 2026-12-23
tags: [component, admin, observability, dashboard, provider-health, endpoint-liveness, phase-f]
description: System observability dashboard components (Phase F) - AdminOverviewPage, ProviderHealthPage, EndpointLivenessPage
aliases: [admin pages, observability dashboards, system admin UI]
related_code:
  - apps/frontend/src/pages/admin/AdminOverviewPage.tsx
  - apps/frontend/src/pages/admin/ProviderHealthPage.tsx
  - apps/frontend/src/pages/admin/EndpointLivenessPage.tsx
  - apps/frontend/src/lib/api/admin.ts
  - apps/node-backend/src/routes/admin.ts
---

# Admin Pages

> [!warning] Archived code
> This page describes the Electron and TypeScript app, which is archived in Git history
> ([[docs/adr/287-archive-the-javascript-code|ADR-287]]). Its paths and commands do not exist in
> the current tree. The app in this repository is the Swift app:
> [[docs/architecture/native-app|Vision Native App Architecture]].

> [!abstract] Overview
> Three system observability dashboard pages gated behind the Admin Mode toggle in Settings (ADR-034). All pages consume typed API methods from `apiClient.admin.*` with error handling and loading states.

## AdminOverviewPage

Path: `/admin`

Summary dashboard with four metric tiles:

| Tile | Metric | Source |
|------|--------|--------|
| Database Size | Total table sizes + row counts | `GET /api/admin/db/stats` |
| Data Sources | Provider health status (failing count) | `GET /api/admin/providers/health` |
| Endpoints | Total routes + error rate % | `GET /api/admin/metrics/requests` |

Each tile links to its detail page. Auto-refreshes every 10 seconds via polling interval.

### Usage

```tsx
<AdminOverviewPage />
```

### API Methods

- `getAdminStatus()` — Initial health check
- `getProviderHealth()` — List all providers
- `getRequestMetrics()` — Aggregate request counts

## ProviderHealthPage

Path: `/admin/providers`

Data source health tracking for 7 providers across three kinds (price, FX, inflation):

| Provider | Kind | Tracked Metrics |
|----------|------|-----------------|
| Binance | price | Last success, last error, failure streak |
| Yahoo Finance | price | Last success, last error, failure streak |
| Kinesis | price | Last success, last error, failure streak |
| ECB | FX | Last success, last error, failure streak |
| Open Exchange Rates | FX | Last success, last error, failure streak |
| Statbel | inflation | Last success, last error, failure streak |
| Eurostat | inflation | Last success, last error, failure streak |

### UI Features

- Per-row "Check now" button triggers active probe (`POST /api/admin/providers/:provider/probe`)
- Toast feedback on probe success/failure
- Last success/error timestamps with "Never" fallback
- Failure count and streak tracking
- Passive tracking data from all operations (price fetch, FX lookup, inflation fetch)

### Usage

```tsx
<ProviderHealthPage />
```

### API Methods

- `getProviderHealth()` — List all provider rows with timestamps and error messages
- `probeProvider(provider)` — Trigger active on-demand probe for one provider

## EndpointLivenessPage

Path: `/admin/endpoints`

Route liveness matrix with rolling request metrics (15-minute window):

| Column | Data | Calculation |
|--------|------|-------------|
| Path | Route path (e.g. `/api/transactions`) | Static manifest |
| Method | HTTP method (GET, POST, etc.) | Static manifest |
| Requests | Request count in window | Rolling counter |
| Errors | Error count in window | Rolling counter |
| Error % | (Errors / Requests) * 100 | Derived |
| p50 | Median response time | Percentile from buckets |
| p95 | 95th percentile response time | Percentile from buckets |

### UI Features

- Filter input to search routes by path/method
- Sort by any column
- Color-coded error rate (green < 5%, yellow 5-20%, red > 20%)
- Metrics reset on backend restart (acceptable for single-user app)

### Usage

```tsx
<EndpointLivenessPage />
```

### API Methods

- `getEndpointManifest()` — Static list of all routes (method, path, description)
- `getRequestMetrics()` — Rolling metrics per route (counts, error count, p50/p95)

## DbMaintenancePage

Path: `/admin/db`

Per-table statistics + VACUUM ANALYZE controls (Phase 7).

| Column | Data | Calculation |
|--------|------|-------------|
| Table | Table name (e.g. `transactions`) | SQLite's table list |
| Rows | Live rows | `count(*)` per table |
| Size | Pages of the table and its indexes | `dbstat`; shows "—" when the system SQLite lacks it |
| Last analyse | When this backend process last ran ANALYZE on the table | Empty until then |
| Last vacuum | When this backend process last ran VACUUM | Empty until then |

SQLite keeps no per-table maintenance history, so the analyse and vacuum times reset when the
backend restarts ([[docs/adr/263-sqlite-replaces-postgresql|ADR-263]]).

### UI features

- Per-table "VACUUM ANALYZE" button → `POST /api/admin/db/vacuum?table=<name>`
- "Run all" button → bulk VACUUM ANALYZE across non-system tables
- Live polling (10s) for size + analyse / vacuum timestamps
- SQLite's VACUUM rebuilds the whole database file, even when one table is selected. It runs on the writer connection outside any transaction, then ANALYZE refreshes the selected table (or every table)

### Usage

```tsx
<DbMaintenancePage />
```

### API methods

- `getDbStats()` — `GET /api/admin/db/stats`
- `runVacuum({ table? })` — `POST /api/admin/db/vacuum` (admin rate-limited)

**Code:** [[apps/frontend/src/pages/DbMaintenancePage.tsx]]

> The Feature Flags admin page was removed in [[docs/adr/035-remove-feature-flags|ADR-035]] (along with the runtime feature-flag system); the four current admin pages are Overview, Providers, Endpoints, and DB Maintenance.

## Type Signatures

Frontend types in `apps/frontend/src/lib/api/admin.ts`:

```typescript
export interface ProviderHealth {
  provider: string;
  kind: 'price' | 'fx' | 'inflation';
  label: string;
  last_success_at: string | null;
  last_error_at: string | null;
  last_error: string | null;
  consecutive_failures: number;
  updated_at: string | null;
}

export interface ProbeResult {
  ok: boolean;
  provider: ProviderHealth;
  error?: string;
}

export interface RouteMetric {
  route: string;
  method: string;
  path: string;
  count: number;
  errors: number;
  error_rate: number;
  p50_ms: number;
  p95_ms: number;
  window_minutes: number;
}

export interface EndpointEntry {
  method: string;
  path: string;
}
```

## Integration Points

- **Settings**: Admin mode toggle (`adminMode: boolean`) in `AppSettings` Zustand store
- **Sidebar**: Rendered conditionally in `AppSidebar` when `adminMode === true`
- **i18n**: ~60 keys under `admin.*`, `nav.admin*`, `settings.app.admin*`

## Related Documentation

- [[docs/adr/034-admin-environment|ADR-034: Admin Environment]] — Architecture decision
- [[docs/adr/032-zustand-unified-settings-store|ADR-032: Zustand Unified Settings Store]] — Settings persistence
- [[docs/features/admin-observability|Admin Observability Feature]] — Feature spec
- [[docs/features/provider-health|Provider Health Tracking]] — Provider tracking details
- [[docs/api/admin|Admin API]] — Backend endpoint contracts
- [[docs/components/layout|Layout Components]] — AppSidebar rendering

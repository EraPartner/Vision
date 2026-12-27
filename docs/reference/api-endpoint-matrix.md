---
title: API Endpoint Matrix
type: reference
status: active
date: 2026-12-26
updated: 2026-12-26
last_modified: 2026-12-26
adr-reference: 026
# Authoritative HTTP-operation count from openapi.yaml. The CI checker also
# compares every method/path pair; update concrete resource rows when routes change.
api_operation_count: 291
tags:
  [
    reference,
    api,
    endpoints,
    matrix,
    overview,
    openapi,
    phase-1,
    phase-2,
    phase-3,
    phase-4,
    phase-5a,
    phase-5,
    phase-6,
    phase-7,
    phase-8,
    phase-g,
    phase-9,
    phase-13,
    phase-c,
    phase-d,
    phase-e,
    phase-f,
    cashflow-forecast,
    bill-reminders,
    sankey,
    pdf-report,
    db-maintenance,
    db-data-editor,
    electron-print,
    reports,
    multi-method-forecast,
    accuracy-persistence,
    materialized-cache,
    ensemble-methods,
    dependency-slim-down,
    backup,
    ipc,
    electron,
    drillthrough,
    export-filters,
    multi-select,
    ing,
    bnp,
    supported-adapters,
    portfolio-import,
    portfolio-csv-import,
    adr-078,
    adr-101,
    research,
    adr-079,
    adr-081,
    multi-provider,
    capability-map,
    quota-governor,
    monte-carlo,
    portfolio-projection,
    fundamentals-scorecard,
    chart-builder,
    auto-link,
    planned-match,
  ]
description: Complete matrix of all 291 HTTP API operations (authoritative count from openapi.yaml), health endpoints, and Electron IPC channels. The shared Electron contract defines invoke and renderer event channels.
aliases:
  [api matrix, endpoint matrix, all endpoints, api overview, endpoint list]
---

# API Endpoint Matrix

> [!abstract] Overview
> **291 HTTP API operations** (the count and concrete method/path pairs in `openapi.yaml` are checked by `scripts/check-endpoint-matrix.ts` in CI), unversioned `/health` endpoints, and Electron invoke channels. `openapi.yaml` owns HTTP operations; `packaging/electron/electron-api.d.ts` owns Electron invoke and event channels.
>
> **Note:** As of Phase 2.4, `openapi.yaml` is the authoritative API specification. This matrix provides a quick lookup; see the OpenAPI spec for formal schemas and examples.
>
> **2026-10-09 — two status changes (operation count unchanged):** `GET /api/info/portfolio-performance` rejects a `period` outside `1m`, `3m`, `6m`, `1y`, `3y`, `all` with `400 VALIDATION_ERROR` (absent or empty still means `all`; an unknown value used to be served unfiltered). `POST /api/analysis/saved/:id/ai-proposal` answers `502 BAD_GATEWAY` instead of `400` when the local model fails, returns invalid JSON, or returns a proposal outside the edit contract. Breaking only for clients that sent an unknown period or branched on the old `400`.
>
> **2026-10-11 — Belgian tax partner attribution (ADR-201, non-breaking, count 300 → 301):** `GET /api/info/deduction-candidates` was served but missing from `openapi.yaml` and this matrix; it is now declared, and each `byDeductionType` group gains an additive `byOwner` (`me` / `partner` / `joint`) split of its total. `GET /api/aggregations/category-pivot` cells gain an optional `incomeByOwner` (`partner` / `joint`). `POST /api/reports/tax` accepts optional `household` (validated like the household setting) and `precomputedHousehold` and renders per-partner rows for two partners. No field is removed or renamed.
>
> **2026-10-11 — import rejection and Unicode payee search:** Bank CSV uploads reject malformed data before staging with `400 VALIDATION_ERROR` (or an SSE `error` event). Intentional non-settled exclusions remain supported. This breaks prior partial acceptance of malformed files but changes no paths or response schemas. Recipient `name` and `search` use Unicode case-insensitive matching on PostgreSQL 18 without a schema change. See [[docs/api/imports]] and [[docs/api/recipients]].
>
> **2026-12-26 — unlink a planned payment (count 290 → 291, Swift backend only):** `DELETE /api/planned-transactions/{id}/executions/{transaction_id}` takes back the link between a plan and the transaction that paid it. Planned transactions gain an optional `recurrence_day`, portfolio transactions an optional `closes_position`, the account merge preview an optional `balancesOnBoth`. A split needs no `amount`. Non-breaking.
>
> **2026-10-24 — Ollama residency (count 285 → 288):** `GET /api/ai/model/fit`, `POST /api/ai/model/warm` and `POST /api/ai/model/release` added ([[docs/adr/248-ollama-request-tuning|ADR-248]]); non-breaking.
>
> **2026-10-21 — API dates and spec drift (count 284 → 285):** `GET /api` (the static service identity, plain JSON without the envelope) was served but missing from `openapi.yaml`; it is now declared. Response fixes, breaking only for clients that parsed the old wrong values: `GET /api/splits/owed/:id` sends `transaction_date` as `YYYY-MM-DD` (it was the previous day's UTC timestamp east of UTC); the owed CSV export writes `YYYY-MM-DD` in its Date column (it wrote `Date.toString()`); `PUT /api/accounts/:id/statement-balances/:currency` returns `balance` and `POST /api/accounts/:id/reconcile` returns `transaction.amount` as JSON numbers (they were decimal strings); the DB editor's `/rows` and `/mutate` send `DATE` cells as `YYYY-MM-DD`. `GET /api/admin/metrics/requests` records failed requests under their full mounted path. Spec-only corrections (the responses did not change): nullable fields on `Transaction`, `Category`, `Recipient`, `PlannedTransaction` and `PortfolioTransaction`; the aggregation `{ data, meta: { computedAt, source } }` wrapper; `{ items, total }` for `GET /api/recipients/:id/bank-accounts`; no `meta.provider` on the portfolio-forecast, mapping and provider-key research operations; and the `502` and `404` statuses the routes already returned.
>
> **2026-10-20 — unused operations removed (BREAKING for direct HTTP callers only, count 293 → 284):** no frontend, Electron, script or AI-chat caller used these nine operations, so they are gone: `POST /api/analysis/interchange/import` and `POST /api/analysis/interchange/export` (the browser parses and writes CSV/XLSX itself with `@vision/shared-utils/analysis`), `POST /api/research/presentation` (the browser computes presentations with `@vision/shared-utils/research/presentation`), `GET /api/research/quote` and `GET /api/research/fundamentals` (the UI uses `/api/research/chart`, `/api/research/scorecard` and `/api/market/quote`; the AI chat research tool still calls the aggregator directly), `GET /api/ai-research/status`, `POST /api/ai-research/documents/search/passages` (the AI chat and investigation tools still search passages in-process), `GET /api/admin/endpoint-liveness` (the Admin Endpoints page reads `GET /api/admin/endpoints` and `GET /api/admin/metrics/requests`, which remain), and `GET /api/aggregations/cashflow-forecast` (the non-Monte-Carlo planned-transaction projection; the `cashflow-forecast-methods`, `-rolling` and `-accuracy` operations are unchanged).
>
> **2026-10-20 — cloud AI, Codex and AgentCloak removed (ADR-229, BREAKING, count 312 → 299):** the eight `/api/ai-research/agentcloak-desktop` and `/api/ai-research/disclosures/*` operations (`GET`/`PUT` agentcloak-desktop, `POST` disclosures/preview, `GET`/`POST` disclosures/grants, `POST` disclosures/grants/:id/revoke, `GET`/`DELETE` disclosures/records) and the five `/api/admin/codex-experimental/{status,session,login,synthetic-turn,logout}` operations are gone. `POST /api/ai-research/investigations` accepts `route: "local"` only and rejects the removed `publicQuestion`, `grantId`, `selectedSummary`, `selectedEvidence` and `referenceScopeId` fields; investigation rows no longer return `grantId`; `GET /api/ai-research/status` no longer has the `openai` block or the `openai-api` provider. See [[docs/adr/229-remove-cloud-ai-codex-and-agentcloak|ADR-229]].
>
> **2026-10-21 — cross-export portfolio imports (ADR-236 amendment, additive, operation count unchanged):** portfolio uploads accept `portfolio_format=ibkr_funding_history` again, for the IBKR funding workbook as `.xls` or `.xlsx`; its completed deposits and withdrawals stage in their own currency. The probe reports `presetKey: ibkr_funding_history` for that workbook. Reconciliation plans pair a Saxo CSV with its detailed XLSX and an IBKR Transaction History CSV with its funding workbook, in any order or together, and adopt matching manual brokerage cash: actions gain `crossFormat`, `cash` and `duplicateOfRowId`, and blockers gain `cross_format_source_conflict`, `ambiguous_funding_history`, `ambiguous_cash_history`, `funding_date_mismatch` and `cross_format_identity_missing`; the last two clear on the existing `batchPolicies`/`adoptPolicy` (`prefer_source` pairs, `preserve_existing` keeps both), and a paired near match's action carries `policy: prefer_source`. Request fields are unchanged. See [[docs/adr/236-simplify-portfolio-import-reconciliation#Amendment: cross-export imports (2026-10-21)|the ADR-236 amendment]].
>
> **2026-10-21 — import review owner choices and truthful counts (ADR-239, BREAKING for the reconciliation commit counts, operation count unchanged):** `POST /api/portfolio/import/reconciliation/preview` and `/commit` accept optional `row_choices` (`keep_both` or `same_transaction` per staged row) and plans echo `rowChoices`. Nearby history candidates are limited to the row's own account and to transactions without a different source id of the same specialized export format. `cross_format_identity_missing` also clears on `row_choices` (`same_transaction` records the Saxo pair once, `keep_both` keeps both) and no longer on `preserve_existing`, which now leaves it blocked. A cash row the ledger already holds previews as `duplicate` with `cash: true`. The commit result's `imported`, `duplicates` and `adopted` are now disjoint: adopted rows no longer also count as duplicates. `GET /api/import/batches/:id/preview` rows gain `already_imported` and the response gains an `already_imported` count. See [[docs/adr/239-import-review-owner-choices|ADR-239]].
>
> **2026-10-21 — IBKR funding near matches answered per row (ADR-239 amendment, BREAKING for direct HTTP callers, operation count unchanged):** `funding_date_mismatch` no longer clears on `preserve_existing`, which now leaves it blocked. It clears on `prefer_source` or on `row_choices` (`same_transaction` records the movement once, `keep_both` keeps both), like `cross_format_identity_missing`. Several near look-alikes that cannot be paired one to one block with the new reason `funding_date_ambiguous`, which only `keep_both` clears; `ambiguous_funding_history` now covers in-window movements only. Request and response shapes are unchanged. See [[docs/adr/239-import-review-owner-choices#Amendment: IBKR funding near matches (2026-10-21)|the ADR-239 amendment]].
>
> **2026-10-20 — portfolio reconciliation simplified (ADR-236, BREAKING, operation count unchanged):** `POST /api/portfolio/import/reconciliation/preview` and `/commit` take only `batch_ids`, `adopt_policy` and `batch_policies`; `reconciliation_scope`, `cash_funding_policy` and `expected_plan_fingerprint` are rejected with `400`. Plans drop `planFingerprint`, `selectedRowIds`, `pending`, `complete`, `deferredCounts`, `batchProgress` and the cash, income and date proof fields; commit results drop `repaired`, `recordedIncome` and `recordedCash`, and the `409` details drop `planFingerprint`. Commit rebuilds the plan at commit time and returns `409 stale_existing_transaction` when an existing transaction changed. Portfolio uploads no longer accept the `ibkr_funding_history` format or `.xls` workbooks, and the probe no longer reports `native_receipts` or `presetKey`. Kinesis fiat and IBKR deposits and withdrawals commit as ordinary brokerage cash. See [[docs/adr/236-simplify-portfolio-import-reconciliation|ADR-236]].
>
> **2026-10-21 — cross-site guard covers every method (ADR-237, non-breaking for the app, operation count unchanged):** every `/api` operation, `GET`, `HEAD` and `OPTIONS` included, now returns `403 FORBIDDEN` (`Cross-site request blocked`) when `Sec-Fetch-Site` is `cross-site` or `same-site`, or when `Sec-Fetch-Site` is absent and `Origin` is not one of the backend's own loopback origins. `/health`, `/health/detailed` and SPA routes are not guarded. See [[docs/adr/237-cross-site-guard-for-every-method|ADR-237]].
>
> **2026-10-20 — reports return print-ready documents (ADR-234, BREAKING, operation count unchanged):** `POST /api/reports/financial`, `/portfolio` and `/tax` keep their request bodies but now answer `200` with the success envelope `{ ok: true, data: { filename, html, footerTemplate } }` instead of `application/pdf` bytes with `Content-Disposition`/`Content-Length`. The backend no longer bundles or launches a browser. The Electron shell prints `html` to PDF through the new `report:print-pdf` invoke channel (`window.electronReports.printToPdf`); a plain browser opens its print dialog on the document. Breaking for any client that expected PDF bytes; the shipped frontend is updated. See [[docs/adr/234-electron-report-pdf-printing|ADR-234]].
>
> **2026-10-20 — audit history removed (ADR-231, BREAKING, count 299 → 293):** the six private `POST /api/internal/audit/{verify,read,retention-plan,retention-prune,checkpoint,update-decision}` operations, the `AuditBridgeToken` security scheme and the `Audit*` schemas are gone. `PUT /api/investments/transactions/broker` no longer stores receipts: its receipt drops `receipt_id` and `created_at`, a request whose rows already sit on `to_account_id` returns `replayed: true` with `changed_count: 0` and no write, and reusing an `idempotency_key` with a different body is no longer `409`. Split routes ignore `x-actor`; the database editor no longer returns `403` for audit tables. The `electronAudit` bridge and its six `audit:*` IPC channels are removed. See [[docs/adr/231-remove-audit-history|ADR-231]].
>
> **2026-10-20 — import rate-limit scope narrowed (non-breaking, operation count unchanged):** `importRateLimiter` (20 req/min, shared `import` bucket) now covers only uploads, the portfolio probe, and commits under `/api/import` and `/api/portfolio/import`. Batch previews, row and investment overrides, batch list/detail/rollback, saved parsers, and reconciliation preview are limited only by the global API limiter. Clients previously throttled during review no longer receive those `429` responses. See [[docs/security/rate-limiting]].

> **2026-10-08 — request input parsed with zod at the route edge (runtime validation; operation count unchanged):** routes parse `req.params`, `req.query`, and `req.body` with `parseInput` (`apps/node-backend/src/lib/zodInput.ts`), and every failure is `400 VALIDATION_ERROR` ([[docs/adr/193-zod-runtime-contracts|ADR-193]]). Accounts, Attachments, Investments, Recipients, Recipient Bank Accounts, Splits, Tags, Transactions, and Watchlist no longer use `validateIdParam`/`validateIntParam`; their ids go through `idParams`/`idSchema` (`routes/_requestSchemas.ts`) or `idParamsSchema` (`routes/_inputBridges.ts`) with the same accept set. Categories (legacy and `/tree`), Planned Transactions, Research (`DELETE /mappings/:id`), Saved Charts, and the saved-parser routes still use `validateIdParam`. Some 400 texts now carry a field path (for example `id: must be a positive integer`). Newly rejected inputs include mistyped body fields that used to reach the database as `500`s, `withBaselines` values other than `true`/`false`, malformed `by-broker` `from`/`to` dates, repeated `currency` keys on `/api/info/*`, an admin `dryRun` sent as a string, an unknown `/api/market/chart` `interval`, and JSON array bodies on import overrides. `openapi.yaml` also corrects request parameters that never matched the routes: `range` (not `period`) on `/api/market/chart`, `symbols`/`count` on `/api/market/news`, `active` (not `is_active`) on `GET /api/tags` and `GET /api/recipients`, `period` on `/api/info/portfolio-performance`, `start_month`/`end_month`/`db_only` on `/api/info/inflation-rates`, and the recipient-pattern and bank-account update fields. Breaking only for clients that sent the now-rejected inputs.
>
> **Breaking compatibility cleanup (2026-09-11):** `POST /api/categories/assign` was removed. Category assignment now uses only `POST /api/categories/:id/assign`. AI streams terminate only with `complete`; AI conversation lists are always bounded; aggregation date filters accept only `start_date`/`end_date` and tag pivot accepts only `all`; admin database reset requires the JSON boolean body `{ "force": true }`.
>
> **2026-09-03 — Research response contracts made endpoint-specific (schema correction; operation count unchanged):** all successful `/api/research` responses now reference concrete OpenAPI data schemas instead of the untyped base envelope. The generated frontend contract guard covers every Research operation. The scorecard unavailable response now serializes `data: null`, and mapping resolution exposes the documented `instrument_key` / `key_type` wire keys instead of service-internal camel-case keys. Provider-dependent optional fields are recorded explicitly. This is a breaking correction only for clients that depended on the two undocumented response mismatches.
>
> **Phase 3 Update (April 2026):** PDF report generation redesigned with Puppeteer rendering, modular section renderers, and theme-aware styling. Three new POST endpoints: `/api/reports/financial`, `/api/reports/portfolio`, `/api/reports/tax`. Legacy GET endpoint (PDFKit-based) kept for backward compatibility.
>
> **Phase 5 Update (April 2026):** Dependency slim-down removes `pdfkit` and related legacy GET `/api/reports/financial` endpoint (ADR-038). All PDF generation now uses POST endpoints with Puppeteer rendering.
>
> **Phase G Update (April 2026):** Six legacy `/api/info/*` endpoints removed in favor of `/api/aggregations/*` alternatives. See [[#phase-g-endpoint-consolidation|Phase G Endpoint Consolidation]] below.
>
> **Phase 9 Update (April 2026):** Aggregation shadow mode validation complete. Shadow divergence admin endpoints (`GET /api/admin/shadow-divergences/summary`, `GET /api/admin/shadow-divergences`) removed. `/api/aggregations/*` is now the sole aggregation path. Legacy `/api/info/*` aggregation routes removed from wiring (see [[docs/adr/011-phase2-aggregation-envelope-standard|ADR-011]]), though `info.ts` persists for unrelated endpoints (portfolio-performance, net-worth, exchange-rates, inflation-rates).
>
> **2026-04-29 Security Update:** CodeQL + Dependabot remediation (ADR-042): `attachmentRateLimiter` (60 req/min) added to all attachment endpoints; `spaRateLimiter` (600 req/min) added to SPA fallback route. See [[docs/adr/042-codeql-dependabot-remediation-2026-04|ADR-042]] for full details.
>
> **2026-08-22 — import batch/row OpenAPI path types corrected (BREAKING schema correction, no runtime or route change; operation count unchanged at 212):** all `:id` / `:rowId` parameters on `/api/import/batches/*` and `/api/portfolio/import/batches/*` are now published as `integer` / `int64`, range 1..`Number.MAX_SAFE_INTEGER`, instead of `string`. This matches the shared runtime validator and shipped frontend callers. Generated TypeScript path parameters therefore change from `string` to `number`. External clients generated from the former schema may need a source-type update, but accepted HTTP requests and response payloads are unchanged. The `ImportBatch.id` and `PortfolioImportBatch.id` fields in batch list/detail responses remain strings because those repositories return raw node-postgres `BIGINT` values.
>
> **2026-08-26 — report exclusion IDs bounded at the route edge (BREAKING only for out-of-range input; operation count unchanged at 213):** `excludedCategoryIds` and `excludedRecipientIds` on all three report POST bodies now reject values above PostgreSQL `int4` maximum with `400 VALIDATION_ERROR`, before report generation reaches the SQL exclusion builder. `openapi.yaml` now publishes both arrays as positive `int32` IDs. Shipped callers already send database IDs in this range; valid report requests are unchanged.
>
> **2026-08-11 — path-param id validation tightened (BREAKING, no route changes; operation count unchanged at 212):** every integer `:id` / `:patternId` / `:accountId` / `:txnId` path param now accepts **only** a plain base-10 integer in 1..2³¹−1. Previously `validateId` used `parseInt`, so `"12abc"` and `"12.5"` resolved to id **12** and `"1e3"` to id **1** — a malformed id silently addressed a record the client never named (e.g. `DELETE /api/research/mappings/12abc` deleted mapping 12). Such requests now return **400 `VALIDATION_ERROR`** (`"<field> must be a positive integer"`) instead of acting on a coerced id. Affects the 13 routers on `validateIdParam`/`validateIntParam`: Accounts, Attachments, Categories, Investments, Planned Transactions, Recipients (+ Recipient Bank Accounts), Research (`DELETE /mappings/:id`), Saved Charts, Splits, Tags, Transactions, Watchlist. (Since 2026-10-08 most of these parse ids through zod schemas with the same accept set; see the 2026-10-08 note above.) Breaking **only** for clients that were sending malformed ids — a plain integer behaves exactly as before, and `openapi.yaml` already typed these params `integer` (now annotated `format: int32, minimum: 1`), so the implementation moved _onto_ the published contract rather than away from it. Import batch/row ids (`/api/import/batches/*`, `/api/portfolio/import/batches/*`) were unaffected by _this_ change — they used a separate validator that already rejected `"12abc"` — but see the follow-up below, which converged them.
>
> **2026-08-11 — id-array and import batch/row id validation converged on `validateId` (BREAKING, no route changes; operation count unchanged at 212):** follow-up to the entry above, closing the two residues it left.
>
> 1. **`validateIntArray`** carried the same `parseInt` truncation for **body id arrays**: `["12abc"]` was silently accepted as `[12]`. Because these feed exclusion and filter sets rather than a record lookup, a truncated element did not 404 — it quietly changed which rows an aggregation or saved chart covered, with no error surfaced. Affects `POST`/`PATCH /api/saved-charts` (`categoryIds`, `recipientIds`, `tagIds`) and `PUT /api/settings/:key` + the bulk upsert (`dashboard_settings.excludedCategoryIds` / `.excludedRecipientIds`). Each element now goes through `validateId`; one bad element rejects the whole request with **400 `VALIDATION_ERROR`**.
> 2. **`coercedIdSchema`** (`lib/importBatchIds.ts`, the batch/row ids on the 11 `/api/import/batches/*` and `/api/portfolio/import/batches/*` sites) was a bare `Number()` coercion and now delegates to `validateId`, so the repo has **one** definition of a valid id instead of two kept in step by hand. It previously addressed a _different batch_ on `"0x10"` → 16, `"1e3"` → 1000, `"0o17"` → 15, `"0b11"` → 3 and `"9007199254740993"` → …992, and additionally took `"+5"`, `" 12 "` and `"12.0"`; all now **400**. The bound is deliberately `Number.MAX_SAFE_INTEGER`, not `int32`, because `import_batches.id` and `import_staging_rows.id` (and the portfolio pair) are `BIGSERIAL` — an integral id above `int32` is a legal row and still reaches the repository, 404ing if absent. `"1e300"`, previously let through to that same 404, is now a 400.
>
> Breaking **only** for clients sending malformed ids; plain integers behave exactly as before, and no shipped frontend caller emits an affected shape (all four array fields are typed `number[]`, and `batchId`/`rowId` are `number`). No `openapi.yaml` operation, path or schema changed. See [[docs/security/input-validation#ID Validation|Input Validation]].
>
> **2026-08-11 — id-array _query_ params and the AI-chat tool parser converged too (BREAKING for malformed ids, no route changes; operation count unchanged at 212):** the last two id parsers, closing the class.
>
> 1. **`parseNumericArrayQueryParam`** (`routes/aggregations.ts`) was `.map(Number).filter(Number.isFinite)`, so it **dropped** a bad element instead of rejecting it — worse than the body case above, which at least refused the request. `?excluded_category_ids=12abc` yielded `[]`, switching the exclusion **off entirely** and answering with a different dataset than the user asked for, with nothing surfaced; `"0x10"` decoded to 16 and `"1e3"` to 1000, excluding a category nobody named. Id params now go through `parseIdArrayQueryParam` → `validateIntArray` → `validateId` and a bad element is a **400 `VALIDATION_ERROR`** (`"<field> contains invalid value: <value>"`). Affects `excluded_category_ids` / `excluded_recipient_ids` on `GET /api/aggregations/{monthly-summary, recipient-insights, cashflow-comparison, cashflow-forecast-methods, cashflow-forecast-rolling, sankey, category-pivot, recipient-by-year}`, plus `recipient_ids` on `recipient-pivot` and `tag_ids` on `tag-pivot`. **An absent or empty param is unchanged** — `?excluded_category_ids=` still means "no exclusions" and answers 200, which is what every shipped caller sends when its list is empty. `mc_percentiles` deliberately keeps the lenient numeric parser (percentiles are not ids).
> 2. **`parsePositiveInt`** (`services/aiChat/tools/_validate.ts`) was still `parseInt`-based, so the AI-chat tools' `categoryId`/`recipientId`/`plannedId` took `"12abc"` as 12 — a model emitting a malformed id operated on the wrong record and got a plausible answer instead of an error it could correct. It now delegates to `validateId` for shape, keeping each call site's own `min`/`max`, and returns a `VALIDATION_ERROR` naming the field and the received value.
>
> Non-breaking for every shipped caller: the frontend builds these query params from `number[]` state with `String(id)` and omits the param entirely when the list is empty. No `openapi.yaml` operation, path or schema changed. See [[docs/security/input-validation#Repeatable ID Query Params (aggregations)|Input Validation]].
>
> **2026-08-11 — the last six operations with no `:id` middleware, plus two unvalidated body FKs (BREAKING for malformed ids, no route changes; operation count unchanged at 212):** closes the id-parser class.
>
> 1. **`PATCH`/`DELETE /api/import/parsers/:id` and `/api/portfolio/import/parsers/:id`** carried **no `validateIdParam`** and a `parseInt` guarded only by `Number.isNaN`. `DELETE /api/import/parsers/12abc` returned **`204` having deleted parser 12** — an irreversible delete of a record the caller never named, reported as success. `12.5` hit 12, `1e3` hit 1, `-1`/`0` reached the repository.
> 2. **`PATCH`/`DELETE /api/investments/transactions/:txnId`** were the same story with `requireTxnId`: `DELETE /transactions/12abc` returned **`204` having hard-deleted transaction 12**. These six were the only numeric-id operations in the app without the middleware; a sweep of every `:param` route found no others (`/api/ai/conversations/:id` is a UUID, `:table`/`:provider`/`:key` are strings, the import batch/row ids go through `coercedIdSchema`).
> 3. **`account_id`** on `POST /api/investments/:id/transactions` and `PATCH /api/investments/transactions/:txnId` was a bare `Number()` with no integer check at all — `'1e3'` booked the lot against account **1000**, `'0x10'` against 16, `true` against 1, `[7]` against 7, all `201`. The PATCH forwarded it raw. **`category_id`** on `POST /api/transactions` had no guard whatsoever and 500'd on a cast error instead.
> 4. **`investment_ids`** on `GET /api/investments/transactions` was `parseInt` + `filter(Number.isInteger)` at both the controller and the repository: `?investment_ids=5,12abc` read investments 5 **and** 12 with a `200`. Read-only, hence lowest severity of the set.
>
> `openapi.yaml` changes are documentation-only: this operation's filter was published as `investment_id` (singular, optional) though the route has only ever read `investment_ids` and 400s without it — now corrected, along with `account_id` on the portfolio-transaction create body, which was accepted but undocumented. No operation, path or method added or removed. No shipped caller breaks: every affected id is typed `number` in the API clients and taken from server-supplied rows. See [[docs/security/input-validation#validateIntParam|Input Validation]].
>
> **2026-08-11 — the transactions list/export id query params, the fifth and last set (BREAKING for malformed ids, no route changes; operation count unchanged at 212):** these sat **upstream** of `validateInt4Ids`, so the SQL-build convergence above did not close them — the truncated value was already a clean integer by the time the builder saw it.
>
> 1. **Comma-separated id lists** — `category_ids` on `GET /api/transactions` and both export endpoints, `account_ids` on both export endpoints — were `.split(',').map(parseInt).filter(isFinite && > 0)` and had _both_ failure modes. **Retarget:** `?category_ids=5,12abc` filtered by categories 5 **and 12**; `?account_ids=12abc` exported account **12**. **Widen:** an all-bad list parsed to `[]`, which the caller mapped back to "no filter", so `?account_ids=abc` emitted no account predicate at all and `GET /export/csv` streamed **every account's transactions** into the downloaded file, 200 and all. They now go through `parseIdListQueryParam` → `validateIntArray` → `validateId`; a bad element is **400 `VALIDATION_ERROR`** (`"<field> contains invalid value: <value>"`). `account_ids` is validated in full _before_ `EXPORT_MAX_LIST_SIZE` caps it.
> 2. **Scalar id filters** — `transaction_id`, `category_id`, `recipient_id`, `recipient_group_id` on the list and both exports — were bare `parseInt`, so `?category_id=12abc` filtered by category 12 and `?recipient_group_id=1e3` by group 1. They now use `assertOptionalId`, joining `account_id`, which already did. A `NaN` (what the Transactions page sends for a hand-edited URL) previously passed the builder's `!= null` guard and 500'd at Postgres as 22P02; it is now a 400.
> 3. **`POST /api/transactions/transfers`** (`aId`/`bId`) was bare `parseInt` guarded only by `Number.isInteger`, so `"12abc"` stamped transaction **12** as one leg of a transfer pair — a wrong-record _write_ — and an id past `int4` passed the guard and 500'd at the column. Both now go through `validateId`.
>
> **Absent and empty are unchanged** — `?category_ids=`, `?category_id=` still mean "no filter" and answer 200. Non-breaking for shipped callers: the Transactions page and the Imports Export card build these with `ids.join(',')` from `number[]` state and omit empty values; nothing in the frontend sends `account_ids`. `openapi.yaml` already typed the four scalars `integer` (now annotated `format: int32, minimum: 1`, and the two comma lists carry a documented `pattern`), so the implementation moved _onto_ the published contract. See [[docs/security/input-validation#Comma-separated ID Query Params (transactions list + export)|Input Validation]].

Every HTTP operation first checks its destination Host authority: only `localhost`, `127.0.0.1`
or `::1` with the backend port pass; anything else returns 403 before body parsing. No operation
sends CORS headers ([[docs/adr/233-loopback-only-backend|ADR-233]]). See
[[docs/security/data-protection]] and [[docs/guides/deployment]].
Generic custom CSV uploads accept `number_format`; ambiguous automatic values and unsupported
encodings return 400. Saved parser configs retain this option. See [[docs/api/imports]] and
[[docs/api/portfolio-imports]].

Portfolio upload paths retain `/csv/custom` and `/csv/stream` but also accept detailed Saxo XLSX
with `portfolio_format=saxo_transaction_history`. Workbook validation runs before staging or SSE
headers. This is additive and leaves the 297-operation set unchanged. Saxo net-only CSV dividends
now stage review errors rather than being treated as gross income; use the detailed workbook.
Bank-statement upload endpoints remain CSV-only. Reviewed commits for maintained adapters now
return `409 CONFLICT` before new writes when staging is incomplete or unstamped history may
overlap. This tightens previously accepted commit behavior; generic partial imports are unchanged.
See [[docs/api/portfolio-imports]].

Portfolio reconciliation can correct an unchanged prior Saxo workbook adoption with explicit
`prefer_source`, the same verified literal source and its active receipt after-image. The old
batch joins the lock scope; a new reversible receipt preserves the original transaction ID and
notes. This adds supported reconciliation behavior without changing operation paths or shapes.
Matching CSV rows, including net-only dividends, may settle as duplicate evidence against a
selected detailed Saxo workbook after literal header, identity and financial proofs. Only proved
companions receive readiness exceptions; their status/error counters update in the atomic commit. Superseded by [[docs/adr/236-simplify-portfolio-import-reconciliation|ADR-236]].

IBKR staging retains literal header and Summary currency context. Verified context can support
currency and separate-withholding corrections for imported-copy repairs or standalone legacy sales.
Unique same-date economic claims narrow overlapping copy candidates; proved different copies stay
duplicates. Missing or ambiguous evidence blocks. Operation paths, response shapes and match windows
remain unchanged. Superseded by [[docs/adr/236-simplify-portfolio-import-reconciliation|ADR-236]].

> Generic portfolio uploads accept additive optional `source_id_column` and `source_account_column` mappings for literal provider identity. Omitted mappings preserve the existing configuration shape; see [[docs/api/portfolio-imports|Portfolio imports]].

> Portfolio statement uploads also accept an optional `included_symbols` scope. This additive field preserves the original file and records excluded parsed rows separately from errors; see [[docs/api/portfolio-imports|Portfolio imports]].

The optional Kinesis `record_in_kind_income_only` scope records literal income paired with already
proved zero-basis units under explicit `preserve_existing`, complete source proof and zero yield
policy. It emits `record_income`/typed `incomeProof`, separate `recordedIncome` counts and the existing
partial-scope progress fields. It creates no acquisitions, cash or custody and retains other pending
source rows. Transaction DTOs add the read-only `income_recognition_role` and portfolio summaries add
`totalInKindIncome` plus `archivedInKindIncome` dated subtotals, separate from ordinary
dividends/income/gains. Archived ordinary calculations remain unchanged. Role setters are rejected; old
absent role means standard. No operation is added or removed; these fields and optional scope are
additive. See [[docs/adr/188-proved-in-kind-income-recognition|ADR-188]], [[docs/api/portfolio-imports]],
[[docs/api/investments]] and [[docs/api/portfolio-summary]]. Superseded by [[docs/adr/236-simplify-portfolio-import-reconciliation|ADR-236]].

Full history can compose paired income with its one selected zero-basis Gift action.
Output-only `incomeProof.unitRowId` binds the same batch and investment; existing units and income
repeats also require canonical unit identity. The unit is proved before income is written in the
same atomic commit. Full `recordedIncome` and `recordedCash` are additive subtotals within
`imported`; older responses may omit them. Exact owned cash repeats remain compatible, while new
Kinesis cash still requires its confirmed bounded review. No operation or scope is added. Superseded by [[docs/adr/236-simplify-portfolio-import-reconciliation|ADR-236]].

## Integrity and report contract changes (2026-10-11)

Operation paths are unchanged. Previously accepted unsafe writes can now fail: planned-execution
links block transaction deletion and import rollback with `409`; closed-account ledger mutation
requires reopening (`400`); changed ownership requires reload/retry (`409`). Completed one-off
plans and currency-mismatched clearing are rejected. Import review edits and commit serialize on
the batch, with `409` after another action claims its state. Protected system transfer origins
cannot be manually marked or unmarked. See [[docs/api/transactions]], [[docs/api/plannedTransactions]],
[[docs/api/imports]] and [[docs/api/portfolio-imports]].

New manual and automatic planned executions require active ledger rows. Existing pairs remain
replayable after deactivation.

Transfer suggestions retain `data.items` but are bounded: clients must follow `nextCursor` while
`hasMore` is true, including when the same outflow spans pages. Report admission covers data
loading through PDF rendering and returns `503` when its bounded queue is full. These are
behavioral compatibility changes; clients must handle the documented errors and pagination.

## Accounts

| Method | Path                                             | Description                                                                                                                                                      | Rate Limit | Doc                             |
| ------ | ------------------------------------------------ | ---------------------------------------------------------------------------------------------------------------------------------------------------------------- | ---------- | ------------------------------- |
| GET    | `/api/accounts`                                  | List accounts (`?active=true\|false\|all`, default true; optional `limit`/`offset` — omit both for the full list) (ADR-088)                                      | —          | [[docs/api/accounts\|Accounts]] |
| POST   | `/api/accounts`                                  | Create account                                                                                                                                                   | —          | [[docs/api/accounts\|Accounts]] |
| GET    | `/api/accounts/totals`                           | Hub totals in `?currency=` at the latest stored rates: converted per-account balance, group subtotals, net cash, unconverted counts (ADR-216)                     | —          | [[docs/api/accounts\|Accounts]] |
| GET    | `/api/accounts/:id`                              | Get single account                                                                                                                                               | —          | [[docs/api/accounts\|Accounts]] |
| PATCH  | `/api/accounts/:id`                              | Update account (partial)                                                                                                                                         | —          | [[docs/api/accounts\|Accounts]] |
| DELETE | `/api/accounts/:id`                              | Delete account (409 if still referenced — archive instead)                                                                                                       | —          | [[docs/api/accounts\|Accounts]] |
| GET    | `/api/accounts/:id/portfolio-lot-retag-preview`  | Count assigned buy/gift/sell rows and return their complete ID selection only when it fits the 500-row re-tag limit                                              | —          | [[docs/api/accounts\|Accounts]] |
| POST   | `/api/accounts/:id/close`                        | Atomically close; optionally add one zero-out adjustment per non-zero native currency partition                                                                  | —          | [[docs/api/accounts\|Accounts]] |
| GET    | `/api/accounts/:id/merge-preview`                | Read-only dry-run of merging `:id` into `?into=`: reassigned row counts, projected post-merge computed balance over the union, `stampsInterleaved` (§1 F2 guard), `custodyHistory` (Swift: custody records that block the merge) | —          | [[docs/api/accounts\|Accounts]] |
| POST   | `/api/accounts/:id/merge`                        | Merge source accounts into this survivor; repoints all references + deletes sources (ADR-088)                                                                    | —          | [[docs/api/accounts\|Accounts]] |
| POST   | `/api/accounts/:id/opening-balance`              | Set the opening-balance anchor (one system row per account+currency; ADR-094 D4)                                                                                 | —          | [[docs/api/accounts\|Accounts]] |
| POST   | `/api/accounts/:id/reconcile`                    | Resolve the drift: accept the computed balance or add an adjustment transaction (ADR-094 Phase C)                                                                | —          | [[docs/api/accounts\|Accounts]] |
| PUT    | `/api/accounts/:id/statement-balances/:currency` | Store an authoritative statement reading for one native currency (ADR-089 D2)                                                                                    | —          | [[docs/api/accounts\|Accounts]] |
| DELETE | `/api/accounts/:id/statement-balances/:currency` | Remove an authoritative statement reading for one native currency (ADR-089 D2)                                                                                   | —          | [[docs/api/accounts\|Accounts]] |

## Cross-Workspace

| Method | Path                                         | Description                                                                                                                                                | Rate Limit | Doc                                    |
| ------ | -------------------------------------------- | ---------------------------------------------------------------------------------------------------------------------------------------------------------- | ---------- | -------------------------------------- |
| POST   | `/api/cross-workspace/rebalance`             | Cash-aware rebalancing: deploy spendable cash into underweight sleeves toward a target allocation, no sells; supports Awesome's five 20% sleeves (ADR-098) | —          | [[docs/features/portfolio\|Portfolio]] |
| POST   | `/api/cross-workspace/commitment-aware-cash` | Estimate a 90-day candidate cash cap from spendable balances, pending planned and recurring items, and an editable reserve floor                           | —          | [[docs/features/portfolio\|Portfolio]] |

## Analysis Workspace (19 operations — ADR-144)

| Method           | Path                                  | Description                                                | Rate Limit  | Doc                             |
| ---------------- | ------------------------------------- | ---------------------------------------------------------- | ----------- | ------------------------------- |
| POST             | `/api/analysis/pivot`                 | Complete-source pivot detail, subtotals and shares         | 600 req/min | [[docs/api/analysis\|Analysis]] |
| POST             | `/api/analysis/extensions/evaluate`   | Preparation, calendar comparisons, scenarios and Goal Seek | 600 req/min | [[docs/api/analysis\|Analysis]] |
| GET              | `/api/analysis/catalog`               | Approved dataset, field, measure, and join catalog         | 600 req/min | [[docs/api/analysis\|Analysis]] |
| POST             | `/api/analysis/compile`               | Currency-safe visual plan to inspectable SQL               | 600 req/min | [[docs/api/analysis\|Analysis]] |
| POST             | `/api/analysis/execute`               | Paged visual or bounded custom SQL execution               | 600 req/min | [[docs/api/analysis\|Analysis]] |
| POST             | `/api/analysis/cancel/:requestId`     | Cancel the queued or running sandbox statement              | 600 req/min | [[docs/api/analysis\|Analysis]] |
| POST             | `/api/analysis/drill`                 | Grouped row to bounded contributing records                | 600 req/min | [[docs/api/analysis\|Analysis]] |
| GET, POST        | `/api/analysis/saved`                 | List or create reusable analyses                           | 600 req/min | [[docs/api/analysis\|Analysis]] |
| GET, PUT, DELETE | `/api/analysis/saved/:id`             | Read, version, or delete one analysis                      | 600 req/min | [[docs/api/analysis\|Analysis]] |
| POST             | `/api/analysis/saved/:id/run`         | Refresh and record success or failure                      | 600 req/min | [[docs/api/analysis\|Analysis]] |
| POST             | `/api/analysis/formulas/evaluate`     | Evaluate formulas with explicit cell/completeness errors   | 600 req/min | [[docs/api/analysis\|Analysis]] |
| POST             | `/api/analysis/ai-proposals/preview`  | Preview a version-bound AI edit                            | 600 req/min | [[docs/api/analysis\|Analysis]] |
| POST             | `/api/analysis/ai-proposals/apply`    | Apply an inspected version-bound AI edit                   | 600 req/min | [[docs/api/analysis\|Analysis]] |
| GET              | `/api/analysis/saved/:id/versions`    | List immutable definition versions                         | 600 req/min | [[docs/api/analysis\|Analysis]] |
| POST             | `/api/analysis/saved/:id/restore`     | Restore a prior definition as a new version                | 600 req/min | [[docs/api/analysis\|Analysis]] |
| POST             | `/api/analysis/saved/:id/ai-proposal` | Generate an inspectable local-model edit proposal          | 600 req/min | [[docs/api/analysis\|Analysis]] |

## AI Research (10 operations)

| Method      | Path                                             | Description                                                        | Rate Limit          | Doc                                   |
| ----------- | ------------------------------------------------ | ------------------------------------------------------------------ | ------------------- | ------------------------------------- |
| GET, POST   | `/api/ai-research/investigations`                | List or start recoverable local jobs                               | 600 req/min         | [[docs/api/ai-research\|AI Research]] |
| GET, DELETE | `/api/ai-research/investigations/:id`            | Inspect or delete one investigation                                | 600 req/min         | [[docs/api/ai-research\|AI Research]] |
| POST        | `/api/ai-research/investigations/:id/resume`     | Resume completed checkpoints                                       | 600 req/min         | [[docs/api/ai-research\|AI Research]] |
| POST        | `/api/ai-research/investigations/:id/cancel`     | Cancel queued or active work                                       | 600 req/min         | [[docs/api/ai-research\|AI Research]] |
| GET, POST   | `/api/ai-research/documents`                     | List or locally index selected research documents                  | attachment/standard | [[docs/api/ai-research\|AI Research]] |
| GET, DELETE | `/api/ai-research/documents/:id`                 | Inspect or delete a document and its derived passages              | attachment/standard | [[docs/api/ai-research\|AI Research]] |

## Research Dossiers (9 operations — ADR-153)

The local dossier API is additive. The list is paged and returns bounded summaries; individual
reads and exports include full evidence. The group uses the aggregation rate limiter.

| Method | Path                                  | Description                                                  | Rate Limit  | Doc                                               |
| ------ | ------------------------------------- | ------------------------------------------------------------ | ----------- | ------------------------------------------------- |
| GET    | `/api/research-dossiers`              | List bounded summaries with `limit`/`offset` and total count | 600 req/min | [[docs/api/research-dossiers\|Research Dossiers]] |
| POST   | `/api/research-dossiers`              | Create dossier version 1                                     | 600 req/min | [[docs/api/research-dossiers\|Research Dossiers]] |
| GET    | `/api/research-dossiers/export`       | Export all current dossiers and versions as JSON             | 600 req/min | [[docs/api/research-dossiers\|Research Dossiers]] |
| GET    | `/api/research-dossiers/:id`          | Read one full dossier with live/deleted link details         | 600 req/min | [[docs/api/research-dossiers\|Research Dossiers]] |
| PUT    | `/api/research-dossiers/:id`          | Append version with `expectedVersion` conflict check         | 600 req/min | [[docs/api/research-dossiers\|Research Dossiers]] |
| DELETE | `/api/research-dossiers/:id`          | Delete dossier and private history                           | 600 req/min | [[docs/api/research-dossiers\|Research Dossiers]] |
| GET    | `/api/research-dossiers/:id/versions` | List immutable content snapshots                             | 600 req/min | [[docs/api/research-dossiers\|Research Dossiers]] |
| POST   | `/api/research-dossiers/:id/restore`  | Restore snapshot as a new version                            | 600 req/min | [[docs/api/research-dossiers\|Research Dossiers]] |
| GET    | `/api/research-dossiers/:id/export`   | Export one dossier and all versions as JSON                  | 600 req/min | [[docs/api/research-dossiers\|Research Dossiers]] |

## Analysis Monitors (8 operations — ADR-154)

The local rule API is additive. Rule, observation, and inbox lists are bounded and paged; the
first valid check establishes a baseline without a notification. Failures remain visible in
history. This group uses the aggregation rate limiter.

| Method | Path                                            | Description                                          | Rate Limit  | Doc                                               |
| ------ | ----------------------------------------------- | ---------------------------------------------------- | ----------- | ------------------------------------------------- |
| GET    | `/api/analysis/monitors`                        | List paged rules with latest observations            | 600 req/min | [[docs/api/analysis-monitors\|Analysis Monitors]] |
| POST   | `/api/analysis/monitors`                        | Create local threshold or dossier-evidence rule      | 600 req/min | [[docs/api/analysis-monitors\|Analysis Monitors]] |
| PATCH  | `/api/analysis/monitors/:id`                    | Edit rule and reset baseline for a changed condition | 600 req/min | [[docs/api/analysis-monitors\|Analysis Monitors]] |
| DELETE | `/api/analysis/monitors/:id`                    | Delete rule, observations, and inbox entries         | 600 req/min | [[docs/api/analysis-monitors\|Analysis Monitors]] |
| POST   | `/api/analysis/monitors/:id/check`              | Persist an on-demand observation                     | 600 req/min | [[docs/api/analysis-monitors\|Analysis Monitors]] |
| GET    | `/api/analysis/monitors/:id/observations`       | List paged observation history                       | 600 req/min | [[docs/api/analysis-monitors\|Analysis Monitors]] |
| GET    | `/api/analysis/monitors/notifications`          | List paged inbox and unread count                    | 600 req/min | [[docs/api/analysis-monitors\|Analysis Monitors]] |
| POST   | `/api/analysis/monitors/notifications/:id/read` | Mark one notification read                           | 600 req/min | [[docs/api/analysis-monitors\|Analysis Monitors]] |

## Transactions

With `include_balance=true`, transaction lists carry the latest preceding statement balance and
then apply subsequent amounts, independently per account and currency. This corrects zero-amount
opening anchors without changing request fields, response shape or operation count.

> [!warning] Breaking transaction response cleanup (2026-09-11)
> Transaction list, single-row, create, and update responses expose only `transaction_date`. The undocumented duplicate `date` property and the frontend fallback were removed under [[docs/adr/135-compatibility-cutoff-for-september-retirements|ADR-135]]. Request-side date compatibility is unchanged. The operation count did not change.

| Method | Path                                     | Description                                                                                                                                                                                                                                                                                                                                                                                                                                                                                | Rate Limit | Doc                                          |
| ------ | ---------------------------------------- | ------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------ | ---------- | -------------------------------------------- |
| GET    | `/api/transactions`                      | List with filtering/pagination (Phase 13: supports `transaction_id`, `recipient_id`, `recipient_name`, `search`, `transaction_type`, `category_ids`, `bank_accounts`; also single `bank_account` — used by the accounts-hub double-click deep link, 2026-06-19; 2026-06-28 additive: `amount_min`, `amount_max`, `amount_exact` filter on ABS magnitude, plus `amount_signed=true` to compare the signed `t.amount` instead; `search` now also matches ISO date text and active tag slugs) | —          | [[docs/api/transactions\|Transactions]]      |
| GET    | `/api/transactions/export/csv`           | Export as CSV (streaming, chunked); accepts same filters as `GET /api/transactions` (Phase 13); 2026-06-28: `amount_min`/`amount_max` added                                                                                                                                                                                                                                                                                                                                                | 30 req/min | [[docs/api/transactions\|Transactions]]      |
| GET    | `/api/transactions/export/json`          | Export as NDJSON (streaming, chunked); accepts same filters as `GET /api/transactions` (Phase 13); 2026-06-28: `amount_min`/`amount_max` added                                                                                                                                                                                                                                                                                                                                             | 30 req/min | [[docs/api/transactions\|Transactions]]      |
| GET    | `/api/transactions/:id`                  | Get single                                                                                                                                                                                                                                                                                                                                                                                                                                                                                 | —          | [[docs/api/transactions\|Transactions]]      |
| POST   | `/api/transactions`                      | Create                                                                                                                                                                                                                                                                                                                                                                                                                                                                                     | —          | [[docs/api/transactions\|Transactions]]      |
| PATCH  | `/api/transactions/:id`                  | Update                                                                                                                                                                                                                                                                                                                                                                                                                                                                                     | 30 req/min | [[docs/api/transactions\|Transactions]]      |
| DELETE | `/api/transactions/:id`                  | Hard delete                                                                                                                                                                                                                                                                                                                                                                                                                                                                                | —          | [[docs/api/transactions\|Transactions]]      |
| POST   | `/api/transactions/bulk-tag`             | Atomically add/remove tags on 1–500 transactions                                                                                                                                                                                                                                                                                                                                                                                                                                           | 30 req/min | [[docs/features/tags\|Tags]]                 |
| POST   | `/api/transactions/bulk-delete`          | Hard-delete by `ids` (≤500) or `filter` plus required confirmed `expected_count` (≤5000); response distinguishes requested, matched, and deleted counts (breaking filter request change 2026-08-27)                                                                                                                                                                                                                                                                                        | 30 req/min | [[docs/features/bulk-actions\|Bulk Actions]] |
| POST   | `/api/transactions/bulk-update`          | Apply category/recipient/active update; filter mode requires confirmed `expected_count`, and response distinguishes requested, matched, and updated counts (breaking filter request change 2026-08-27)                                                                                                                                                                                                                                                                                     | 30 req/min | [[docs/features/bulk-actions\|Bulk Actions]] |
| POST   | `/api/transactions/bulk-export`          | Stream CSV/NDJSON from one repeatable-read snapshot; filter mode requires confirmed `expected_count`; `X-Exported-Count` is the exact streamed row count (breaking filter request change 2026-08-27)                                                                                                                                                                                                                                                                                       | 30 req/min | [[docs/features/bulk-actions\|Bulk Actions]] |
| GET    | `/api/transactions/transfer-suggestions` | Ambiguous internal-transfer matches awaiting confirmation (ADR-083)                                                                                                                                                                                                                                                                                                                                                                                                                        | —          | [[docs/features/transfers\|Transfers]]       |
| POST   | `/api/transactions/transfers`            | Manually confirm a transfer pair `{aId,bId}`                                                                                                                                                                                                                                                                                                                                                                                                                                               | —          | [[docs/features/transfers\|Transfers]]       |
| DELETE | `/api/transactions/transfers/:id`        | Clear a transfer mark (and its peer)                                                                                                                                                                                                                                                                                                                                                                                                                                                       | —          | [[docs/features/transfers\|Transfers]]       |
| GET    | `/api/tags`                              | List tags; `?active=true\|false\|all` (default `true`)                                                                                                                                                                                                                                                                                                                                                                                                                                     | —          | [[docs/features/tags\|Tags]]                 |
| POST   | `/api/tags`                              | Find-or-create tag by slug; response includes `created`                                                                                                                                                                                                                                                                                                                                                                                                                                    | —          | [[docs/features/tags\|Tags]]                 |
| PATCH  | `/api/tags/:id`                          | Update tag color or is_active                                                                                                                                                                                                                                                                                                                                                                                                                                                              | —          | [[docs/features/tags\|Tags]]                 |
| DELETE | `/api/tags/:id`                          | Soft-delete tag (`is_active=false`)                                                                                                                                                                                                                                                                                                                                                                                                                                                        | —          | [[docs/features/tags\|Tags]]                 |

## Categories

| Method | Path                             | Description                                              | Rate Limit | Doc                                 |
| ------ | -------------------------------- | -------------------------------------------------------- | ---------- | ----------------------------------- |
| GET    | `/api/categories`                | List with filtering                                      | —          | [[docs/api/categories\|Categories]] |
| POST   | `/api/categories`                | Create or get existing; response includes `created`      | —          | [[docs/api/categories\|Categories]] |
| GET    | `/api/categories/:id`            | Get single                                               | —          | [[docs/api/categories\|Categories]] |
| PATCH  | `/api/categories/:id`            | Update                                                   | —          | [[docs/api/categories\|Categories]] |
| DELETE | `/api/categories/:id`            | Hard delete                                              | —          | [[docs/api/categories\|Categories]] |
| POST   | `/api/categories/:id/assign`     | Canonical category resource action: assign to recipients | —          | [[docs/api/categories\|Categories]] |
| GET    | `/api/categories/tree`           | List ordered hierarchy paths and assignable roots        | —          | [[docs/api/categories\|Categories]] |
| POST   | `/api/categories/tree`           | Create a node at any depth                               | —          | [[docs/api/categories\|Categories]] |
| GET    | `/api/categories/tree/:id`       | Get one node and its ordered path                        | —          | [[docs/api/categories\|Categories]] |
| PATCH  | `/api/categories/tree/:id`       | Rename, move, or change node state                       | —          | [[docs/api/categories\|Categories]] |
| DELETE | `/api/categories/tree/:id`       | Delete a childless node                                  | —          | [[docs/api/categories\|Categories]] |
| POST   | `/api/categories/tree/:id/merge` | Merge children and references atomically                 | —          | [[docs/api/categories\|Categories]] |

## Recipients

| Method | Path                                      | Description                                                                                   | Rate Limit | Doc                                 |
| ------ | ----------------------------------------- | --------------------------------------------------------------------------------------------- | ---------- | ----------------------------------- |
| GET    | `/api/recipients`                         | List with filtering                                                                           | —          | [[docs/api/recipients\|Recipients]] |
| POST   | `/api/recipients`                         | Create or get existing; response includes `created`                                           | —          | [[docs/api/recipients\|Recipients]] |
| GET    | `/api/recipients/:id`                     | Get single                                                                                    | —          | [[docs/api/recipients\|Recipients]] |
| PATCH  | `/api/recipients/:id`                     | Update                                                                                        | —          | [[docs/api/recipients\|Recipients]] |
| DELETE | `/api/recipients/:id`                     | Hard delete                                                                                   | —          | [[docs/api/recipients\|Recipients]] |
| POST   | `/api/recipients/:id/merge`               | Merge aliases with ordered participant locks; 404 removed target, 409 concurrent alias target | —          | [[docs/api/recipients\|Recipients]] |
| POST   | `/api/recipients/:id/unmerge`             | Unmerge from primary                                                                          | —          | [[docs/api/recipients\|Recipients]] |
| GET    | `/api/recipients/:id/aliases`             | Get aliases                                                                                   | —          | [[docs/api/recipients\|Recipients]] |
| GET    | `/api/recipients/clusters`                | Identify merge-candidate clusters                                                             | —          | [[docs/api/recipients\|Recipients]] |
| GET    | `/api/recipients/:id/patterns`            | List matching patterns for recipient                                                          | —          | [[docs/api/recipients\|Recipients]] |
| POST   | `/api/recipients/:id/patterns`            | Create matching pattern                                                                       | —          | [[docs/api/recipients\|Recipients]] |
| POST   | `/api/recipients/:id/patterns/preview`    | Preview payees matched by a pattern                                                           | —          | [[docs/api/recipients\|Recipients]] |
| PATCH  | `/api/recipients/:id/patterns/:patternId` | Update pattern                                                                                | —          | [[docs/api/recipients\|Recipients]] |
| DELETE | `/api/recipients/:id/patterns/:patternId` | Delete pattern                                                                                | —          | [[docs/api/recipients\|Recipients]] |

## Planned Transactions — Phase 3 / Phase 6 / June 2026

| Method | Path                                          | Description                                                                                 | Rate Limit | Doc                                                    |
| ------ | --------------------------------------------- | ------------------------------------------------------------------------------------------- | ---------- | ------------------------------------------------------ |
| GET    | `/api/planned-transactions`                   | List                                                                                        | —          | [[docs/api/plannedTransactions\|Planned Transactions]] |
| POST   | `/api/planned-transactions`                   | Create (supports loans)                                                                     | —          | [[docs/api/plannedTransactions\|Planned Transactions]] |
| GET    | `/api/planned-transactions/:id`               | Get single                                                                                  | —          | [[docs/api/plannedTransactions\|Planned Transactions]] |
| PATCH  | `/api/planned-transactions/:id`               | Update                                                                                      | 30 req/min | [[docs/api/plannedTransactions\|Planned Transactions]] |
| POST   | `/api/planned-transactions/:id/execute`       | Link and advance under parent lock; completed bounded series return 409; replay returns 200 | —          | [[docs/api/plannedTransactions\|Planned Transactions]] |
| DELETE | `/api/planned-transactions/:id/executions/:transaction_id` | Take back a payment's link; without its newest payment the plan is due on that date again (Swift backend only) | —          | [[docs/api/plannedTransactions\|Planned Transactions]] |
| DELETE | `/api/planned-transactions/:id`               | Hard delete                                                                                 | —          | [[docs/api/plannedTransactions\|Planned Transactions]] |
| GET    | `/api/planned-transactions/due-soon`          | Upcoming bills within N days (Phase 6)                                                      | —          | [[docs/api/plannedTransactions\|Planned Transactions]] |
| GET    | `/api/planned-transactions/match-suggestions` | Ambiguous auto-link candidates for user confirmation (June 2026; registered before `/:id`)  | —          | [[docs/api/plannedTransactions\|Planned Transactions]] |
| GET    | `/api/planned-transactions/totals`            | Server-computed rest-of-month, monthly-equivalent and next-8-day (`next_days`, `next_days_total`) totals in `currency` (2026-10-19; registered before `/:id`) | —          | [[docs/api/plannedTransactions\|Planned Transactions]] |

## Investments

| Method | Path                                   | Description                                                        | Rate Limit | Doc                                   |
| ------ | -------------------------------------- | ------------------------------------------------------------------ | ---------- | ------------------------------------- |
| GET    | `/api/investments`                     | List                                                               | —          | [[docs/api/investments\|Investments]] |
| POST   | `/api/investments`                     | Create                                                             | —          | [[docs/api/investments\|Investments]] |
| GET    | `/api/investments/providers`           | List price providers                                               | —          | [[docs/api/investments\|Investments]] |
| POST   | `/api/investments/refresh-prices`      | Refresh all prices                                                 | —          | [[docs/api/investments\|Investments]] |
| GET    | `/api/investments/exposure`            | Issuer, sector, and issuer-country exposure with uncovered weight  | —          | [[docs/api/investments\|Investments]] |
| PUT    | `/api/investments/exposure/sources`    | Upsert explicit classifications and typed fund-holdings documents  | —          | [[docs/api/investments\|Investments]] |
| GET    | `/api/investments/exposure/classifications` | Holdings with their classification for editing by hand  | —          | [[docs/api/investments\|Investments]] |
| PUT    | `/api/investments/exposure/classifications` | Set or clear holding classifications by hand (manual wins) | —          | [[docs/api/investments\|Investments]] |
| GET    | `/api/investments/transactions`        | Bulk portfolio transactions                                        | —          | [[docs/api/investments\|Investments]] |
| PUT    | `/api/investments/transactions/broker` | Bulk broker re-tag; a repeat is a no-write replay                  | 30 req/min | [[docs/api/investments\|Investments]] |
| GET    | `/api/investments/:id/price-history`   | Historical price data (db_only=true by default for offline safety) | —          | [[docs/api/investments\|Investments]] |
| GET    | `/api/investments/:id`                 | Get single                                                         | —          | [[docs/api/investments\|Investments]] |
| PATCH  | `/api/investments/:id`                 | Update                                                             | —          | [[docs/api/investments\|Investments]] |
| DELETE | `/api/investments/:id`                 | Hard delete                                                        | —          | [[docs/api/investments\|Investments]] |
| GET    | `/api/investments/:id/transactions`    | Portfolio transactions                                             | —          | [[docs/api/investments\|Investments]] |
| POST   | `/api/investments/:id/transactions`    | Create portfolio transaction (shared typed body validation)        | —          | [[docs/api/investments\|Investments]] |
| DELETE | `/api/investments/transactions/:txnId` | Delete portfolio transaction                                       | —          | [[docs/api/investments\|Investments]] |
| PATCH  | `/api/investments/transactions/:txnId` | Update portfolio transaction (shared typed body validation)        | —          | [[docs/api/investments\|Investments]] |
| GET    | `/api/investments/:id/summary`         | Investment summary                                                 | —          | [[docs/api/investments\|Investments]] |

## Watchlist

| Method | Path                 | Description | Rate Limit | Doc                               |
| ------ | -------------------- | ----------- | ---------- | --------------------------------- |
| GET    | `/api/watchlist`     | List        | —          | [[docs/api/watchlist\|Watchlist]] |
| GET    | `/api/watchlist/:id` | Get single  | —          | [[docs/api/watchlist\|Watchlist]] |
| POST   | `/api/watchlist`     | Create      | —          | [[docs/api/watchlist\|Watchlist]] |
| PATCH  | `/api/watchlist/:id` | Update      | —          | [[docs/api/watchlist\|Watchlist]] |
| DELETE | `/api/watchlist/:id` | Delete      | —          | [[docs/api/watchlist\|Watchlist]] |

## Market Lookup

| Method | Path                 | Description                                                                                                                                                                                           | Rate Limit | Doc                                      |
| ------ | -------------------- | ----------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------- | ---------- | ---------------------------------------- |
| GET    | `/api/market/search` | Search tickers                                                                                                                                                                                        | —          | [[docs/api/marketLookup\|Market Lookup]] |
| GET    | `/api/market/quote`  | Get quotes; optional `detail=basic\|full` (default `full`) — `basic` skips `quoteSummary` fetch, returns price-only fields, halves Yahoo calls for benchmark strip / watchlist / chart-dialog callers | —          | [[docs/api/marketLookup\|Market Lookup]] |
| GET    | `/api/market/chart`  | Historical chart data                                                                                                                                                                                 | —          | [[docs/api/marketLookup\|Market Lookup]] |
| GET    | `/api/market/news`   | News articles                                                                                                                                                                                         | —          | [[docs/api/marketLookup\|Market Lookup]] |

## Research — ADR-079, ADR-081, ADR-082

Provider-agnostic research surface mounted at `/api/research` under `marketRateLimiter`. Six data endpoints route through the capability map → quota governor → cache → race-to-first provider, **except `fundamentals`** which fetches FMP + Yahoo in parallel and merges field-by-field (FMP preferred) via `researchAggregator.fetchFundamentals()`. Two analytics endpoints (`scorecard`, `portfolio-forecast`) compute derived outputs from aggregated data; the projection endpoint is non-persisted (ADR-079 / ADR-065 storage boundary). All data-endpoint responses carry `meta.provider` (which provider answered, or `null`; may be `"fmp+yahoo"` composite for fundamentals/scorecard) and `meta.source` (`'cache'` | `'live'` | `'unavailable'`). All five symbol adapters are wired; the keyed four (Twelve Data / Finnhub / FMP / Alpha Vantage) light up when their API key is set via Settings (`/provider-keys`) or the root `.env` (ADR-080). The **macro vertical** (ADR-082) adds three more adapters — FRED (keyed `FRED_API_KEY`), Eurostat and DBnomics (keyless) — behind two **provider-pinned** endpoints (`macro/search` fans out + unions a catalog; `macro/series` fetches one provider's observations); macro data is never raced and never persisted to `asset_price_history`. See [[docs/api/research|Research API]] and [[docs/features/research|Research Feature]].

| Method | Path                                    | Description                                                                                                                                                                                                                                                                                                                                 | Rate Limit | Doc                             |
| ------ | --------------------------------------- | ------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------- | ---------- | ------------------------------- |
| GET    | `/api/research/search`                  | Search tickers / securities by name or symbol; returns `{ items: [] }` when query is blank                                                                                                                                                                                                                                                  | —          | [[docs/api/research\|Research]] |
| GET    | `/api/research/chart`                   | Historical chart points; `range` default `1mo` (1d/5d/1mo/3mo/6mo/1y/2y/5y/max); optional `provider` param pins preferred provider (ADR-081)                                                                                                                                                                                                | —          | [[docs/api/research\|Research]] |
| GET    | `/api/research/analyst`                 | Analyst consensus + price targets + recent rating actions; 24 h cache                                                                                                                                                                                                                                                                       | —          | [[docs/api/research\|Research]] |
| GET    | `/api/research/news`                    | News articles for a symbol; 2 h cache                                                                                                                                                                                                                                                                                                       | —          | [[docs/api/research\|Research]] |
| GET    | `/api/research/macro/search`            | Search macroeconomic series (CPI, rates, unemployment, …); fan-out union across FRED (open) + Eurostat/DBnomics (curated catalog); items carry `{ provider, seriesId, title, region, units, source }` (ADR-082); 1 h cache                                                                                                                  | —          | [[docs/api/research\|Research]] |
| GET    | `/api/research/macro/series`            | Observations for one provider-pinned macro series; params `provider` (fred/eurostat/dbnomics), `series_id`, `range`; value→close chart points (ADR-082); 12 h cache                                                                                                                                                                         | —          | [[docs/api/research\|Research]] |
| GET    | `/api/research/scorecard`               | Heuristic fundamentals scorecard: 0–100 score, A–F grade, per-metric flags with severity (ok/caution/warn/risk); missing fields skipped not penalized (ADR-081); fundamentals sourced via merged FMP + Yahoo (same as `/fundamentals`); `meta.provider` may be `"fmp+yahoo"`                                                                | —          | [[docs/api/research\|Research]] |
| POST   | `/api/research/portfolio-forecast`      | Monte Carlo projection of aggregate portfolio value; body: horizon_months, monthly_contribution, paths, forward_blend, method (parametric/block_bootstrap), target_value, currency, seed; returns P10–P90 bands + summary + forward-input provenance; non-persisted (ADR-081)                                                               | —          | [[docs/api/research\|Research]] |
| GET    | `/api/research/mappings`                | List stored cross-provider mappings for `instrument_key`/`key_type`                                                                                                                                                                                                                                                                         | —          | [[docs/api/research\|Research]] |
| POST   | `/api/research/mappings/resolve`        | Auto-propose per-provider symbols (provider searches; user confirms resolved instrument)                                                                                                                                                                                                                                                    | —          | [[docs/api/research\|Research]] |
| POST   | `/api/research/mappings`                | Persist user-confirmed mappings (upsert per provider)                                                                                                                                                                                                                                                                                       | —          | [[docs/api/research\|Research]] |
| DELETE | `/api/research/mappings/:id`            | Delete a stored mapping                                                                                                                                                                                                                                                                                                                     | —          | [[docs/api/research\|Research]] |
| POST   | `/api/research/mappings/audit`          | Cross-provider self-audit (currency/price agreement); stamps `verified_at`                                                                                                                                                                                                                                                                  | —          | [[docs/api/research\|Research]] |
| GET    | `/api/research/provider-keys`           | List keyed-provider API-key statuses (masked)                                                                                                                                                                                                                                                                                               | —          | [[docs/api/research\|Research]] |
| PUT    | `/api/research/provider-keys/:provider` | Set/replace a provider's API key (Settings)                                                                                                                                                                                                                                                                                                 | —          | [[docs/api/research\|Research]] |
| DELETE | `/api/research/provider-keys/:provider` | Clear a provider's stored API key                                                                                                                                                                                                                                                                                                           | —          | [[docs/api/research\|Research]] |

## Import

| Method | Path                                                    | Description                                                                  | Rate Limit                 | Doc                           |
| ------ | ------------------------------------------------------- | ---------------------------------------------------------------------------- | -------------------------- | ----------------------------- |
| POST   | `/api/import/csv`                                       | Import CSV; `bank_name` is a required multipart body field                   | importRateLimiter          | [[docs/api/imports\|Imports]] |
| POST   | `/api/import/csv/custom`                                | Import with custom mapping                                                   | importRateLimiter          | [[docs/api/imports\|Imports]] |
| POST   | `/api/import/csv/stream`                                | SSE streaming import; `bank_name` is a required multipart body field         | importRateLimiter          | [[docs/api/imports\|Imports]] |
| POST   | `/api/import/recipients`                                | Bulk import recipients; options are multipart body fields                    | importRateLimiter          | [[docs/api/imports\|Imports]] |
| POST   | `/api/import/categories`                                | Bulk import categories; options are multipart body fields                    | importRateLimiter          | [[docs/api/imports\|Imports]] |
| GET    | `/api/import/batches`                                   | List import batches                                                          | —                          | [[docs/api/imports\|Imports]] |
| GET    | `/api/import/batches/:id`                               | Get import batch                                                             | —                          | [[docs/api/imports\|Imports]] |
| DELETE | `/api/import/batches/:id`                               | Rollback import batch                                                        | —                          | [[docs/api/imports\|Imports]] |
| GET    | `/api/import/batches/:id/preview`                       | Review preview (groups + categories)                                         | ADR-046                    | [[docs/api/imports\|Imports]] |
| POST   | `/api/import/batches/:id/rows/:rowId/override`          | Override recipient on staged row                                             | —                          | [[docs/api/imports\|Imports]] |
| POST   | `/api/import/batches/:id/rows/:rowId/category-override` | Override category on staged row                                              | ADR-046                    | [[docs/api/imports\|Imports]] |
| POST   | `/api/import/batches/:id/commit`                        | Commit reviewed batch; derived summary tables refresh asynchronously         | importRateLimiter; ADR-115 | [[docs/api/imports\|Imports]] |
| GET    | `/api/import/parsers`                                   | List saved custom parser configs (ADR-066)                                   | —                          | [[docs/api/imports\|Imports]] |
| POST   | `/api/import/parsers`                                   | Create saved parser; 409 on duplicate name; 400 if required columns missing  | —                          | [[docs/api/imports\|Imports]] |
| PATCH  | `/api/import/parsers/:id`                               | Update saved parser name and/or config; 404 if missing; 409 on name conflict | —                          | [[docs/api/imports\|Imports]] |
| DELETE | `/api/import/parsers/:id`                               | Delete saved parser; 204 on success; 404 if missing                          | —                          | [[docs/api/imports\|Imports]] |

## Portfolio Import — ADR-078

All routes mounted at `/api/portfolio/import`; `importRateLimiter` applies to uploads, probe, and commits only. The pipeline stages,
validates, and matches CSV history, supported Saxo XLSX or the IBKR funding XLS/XLSX. Maintained formats always require review.
Non-brokerage generic imports auto-commit only with no name matches, unresolved rows, or errors;
exact symbols and explicit provider aliases use `match_source='symbol'`. Commit processes dates
in ascending order and preserves source order within a date. See
[[docs/api/portfolio-imports|Portfolio Imports API]] and
[[docs/features/portfolio-import|Portfolio Import Feature]].

| Method | Path                                                                | Description                                                                                                        | Rate Limit        | Doc                                               |
| ------ | ------------------------------------------------------------------- | ------------------------------------------------------------------------------------------------------------------ | ----------------- | ------------------------------------------------- |
| POST   | `/api/portfolio/import/probe`                                       | Read-only full-file maintained detection and bounded CSV header preview; no batch writes                           | importRateLimiter | [[docs/api/portfolio-imports\|Portfolio Imports]] |
| POST   | `/api/portfolio/import/csv/custom`                                  | One-shot CSV/maintained workbook portfolio import; multipart options; returns 201 or 202                           | importRateLimiter | [[docs/api/portfolio-imports\|Portfolio Imports]] |
| POST   | `/api/portfolio/import/csv/stream`                                  | CSV/maintained workbook import; workbook preflight before SSE progress/review/terminal events                      | importRateLimiter | [[docs/api/portfolio-imports\|Portfolio Imports]] |
| GET    | `/api/portfolio/import/parsers`                                     | List saved portfolio parser configs (kind=portfolio)                                                               | —                 | [[docs/api/portfolio-imports\|Portfolio Imports]] |
| POST   | `/api/portfolio/import/parsers`                                     | Create saved portfolio parser; 409 on duplicate name                                                               | —                 | [[docs/api/portfolio-imports\|Portfolio Imports]] |
| PATCH  | `/api/portfolio/import/parsers/:id`                                 | Update saved portfolio parser name/config                                                                          | —                 | [[docs/api/portfolio-imports\|Portfolio Imports]] |
| DELETE | `/api/portfolio/import/parsers/:id`                                 | Delete saved portfolio parser; 204 on success                                                                      | —                 | [[docs/api/portfolio-imports\|Portfolio Imports]] |
| GET    | `/api/portfolio/import/batches`                                     | List portfolio import batches (limit/offset)                                                                       | —                 | [[docs/api/portfolio-imports\|Portfolio Imports]] |
| GET    | `/api/portfolio/import/batches/:id`                                 | Get portfolio import batch detail                                                                                  | —                 | [[docs/api/portfolio-imports\|Portfolio Imports]] |
| DELETE | `/api/portfolio/import/batches/:id`                                 | Rollback batch (deletes committed portfolio_transactions, marks aborted)                                           | —                 | [[docs/api/portfolio-imports\|Portfolio Imports]] |
| GET    | `/api/portfolio/import/batches/:id/preview`                         | Rows grouped by investment; unresolved rows per distinct raw symbol/name                                           | —                 | [[docs/api/portfolio-imports\|Portfolio Imports]] |
| POST   | `/api/portfolio/import/batches/:id/rows/investment-override`        | Atomically resolve a review group to one existing or newly created investment                                      | —                 | [[docs/api/portfolio-imports\|Portfolio Imports]] |
| POST   | `/api/portfolio/import/batches/:id/rows/:rowId/investment-override` | Resolve unmatched row: pick existing investment or create new                                                      | —                 | [[docs/api/portfolio-imports\|Portfolio Imports]] |
| POST   | `/api/portfolio/import/batches/:id/commit`                          | Commit reviewed batch; maintained completeness/overlap guard may return 409                                        | importRateLimiter | [[docs/api/portfolio-imports\|Portfolio Imports]] |
| POST   | `/api/portfolio/import/reconciliation/preview`                      | Preview full-history reconciliation of the selected batches (ADR-236)                                              | —                 | [[docs/api/portfolio-imports\|Portfolio Imports]] |
| POST   | `/api/portfolio/import/reconciliation/commit`                       | Commit the reviewed batches atomically against the history as it stands at commit time                            | importRateLimiter | [[docs/api/portfolio-imports\|Portfolio Imports]] |

## Attachments — Phase 5A

| Method | Path                               | Description                                                                     | Rate Limit | Doc                                   |
| ------ | ---------------------------------- | ------------------------------------------------------------------------------- | ---------- | ------------------------------------- |
| POST   | `/api/attachments/transaction/:id` | Upload attachment                                                               | 60 req/min | [[docs/api/attachments\|Attachments]] |
| GET    | `/api/attachments/transaction/:id` | List attachments for transaction (optional `limit`/`offset`; omit both for all) | 60 req/min | [[docs/api/attachments\|Attachments]] |
| GET    | `/api/attachments/:id/download`    | Download attachment file                                                        | 60 req/min | [[docs/api/attachments\|Attachments]] |
| DELETE | `/api/attachments/:id`             | Delete attachment                                                               | 60 req/min | [[docs/api/attachments\|Attachments]] |

## Saved Charts

| Method | Path                    | Description                                             | Rate Limit | Doc                                    |
| ------ | ----------------------- | ------------------------------------------------------- | ---------- | -------------------------------------- |
| GET    | `/api/saved-charts`     | List all (optional `limit`/`offset`; omit both for all) | —          | [[docs/api/savedCharts\|Saved Charts]] |
| POST   | `/api/saved-charts`     | Create                                                  | —          | [[docs/api/savedCharts\|Saved Charts]] |
| PATCH  | `/api/saved-charts/:id` | Update                                                  | —          | [[docs/api/savedCharts\|Saved Charts]] |
| DELETE | `/api/saved-charts/:id` | Delete                                                  | —          | [[docs/api/savedCharts\|Saved Charts]] |

## Settings

| Method | Path                 | Description                                                         | Rate Limit | Doc                             |
| ------ | -------------------- | ------------------------------------------------------------------- | ---------- | ------------------------------- |
| GET    | `/api/settings`      | Get all (includes app, dashboard, theme, backup, widget visibility) | —          | [[docs/api/settings\|Settings]] |
| GET    | `/api/settings/:key` | Get single (with defaults)                                          | —          | [[docs/api/settings\|Settings]] |
| PUT    | `/api/settings/:key` | Conditional replacement; persisted baseline required                | —          | [[docs/api/settings\|Settings]] |
| PUT    | `/api/settings`      | Atomic conditional replacements; per-key baselines required         | —          | [[docs/api/settings\|Settings]] |
| DELETE | `/api/settings/:key` | Conditional delete; persisted baseline required                     | —          | [[docs/api/settings\|Settings]] |

## Recipient Bank Accounts

| Method | Path                                                       | Description                                         | Rate Limit | Doc                                               |
| ------ | ---------------------------------------------------------- | --------------------------------------------------- | ---------- | ------------------------------------------------- |
| GET    | `/api/recipients/:id/bank-accounts`                        | List                                                | —          | [[docs/api/recipientBankAccounts\|Bank Accounts]] |
| POST   | `/api/recipients/:id/bank-accounts`                        | Create or get existing; response includes `created` | —          | [[docs/api/recipientBankAccounts\|Bank Accounts]] |
| PATCH  | `/api/recipients/:id/bank-accounts/:accountId`             | Update                                              | —          | [[docs/api/recipientBankAccounts\|Bank Accounts]] |
| DELETE | `/api/recipients/:id/bank-accounts/:accountId`             | Soft delete                                         | —          | [[docs/api/recipientBankAccounts\|Bank Accounts]] |
| POST   | `/api/recipients/:id/bank-accounts/:accountId/set-primary` | Set primary                                         | —          | [[docs/api/recipientBankAccounts\|Bank Accounts]] |

## Splits

| Method | Path                              | Description                                                               | Rate Limit | Doc                         |
| ------ | --------------------------------- | ------------------------------------------------------------------------- | ---------- | --------------------------- |
| GET    | `/api/splits/owed`                | Owed summary converted to `?currency=` at the latest stored rates, with `summary` total outstanding (optional `limit`/`offset`; omit both for all) | —          | [[docs/api/splits\|Splits]] |
| GET    | `/api/splits/owed/:id`            | Owed by recipient, with `summary` total outstanding in `?currency=` (optional `limit`/`offset`; omit both for all) | —          | [[docs/api/splits\|Splits]] |
| GET    | `/api/splits/owed/:id/export/csv` | Export owed CSV                                                           | —          | [[docs/api/splits\|Splits]] |
| GET    | `/api/splits/transaction/:id`     | Splits for transaction (optional `limit`/`offset`; omit both for all)     | —          | [[docs/api/splits\|Splits]] |
| POST   | `/api/splits`                     | Create split                                                              | —          | [[docs/api/splits\|Splits]] |
| POST   | `/api/splits/batch`               | Create multiple splits                                                    | —          | [[docs/api/splits\|Splits]] |
| POST   | `/api/splits/bulk`                | Bulk split: one payee, preset share (`equal`/`full`) of many transactions | 30/min     | [[docs/api/splits\|Splits]] |
| POST   | `/api/splits/:id/pay`             | Record payment                                                            | —          | [[docs/api/splits\|Splits]] |
| GET    | `/api/splits/:id/payments`        | Get payments (optional `limit`/`offset`; omit both for all)               | —          | [[docs/api/splits\|Splits]] |
| POST   | `/api/splits/:id/settle`          | Mark settled                                                              | —          | [[docs/api/splits\|Splits]] |
| POST   | `/api/splits/owed/:id/settle-all` | Settle all for recipient                                                  | —          | [[docs/api/splits\|Splits]] |
| DELETE | `/api/splits/:id`                 | Delete split                                                              | —          | [[docs/api/splits\|Splits]] |

## Health

| Method | Path               | Description                              | Rate Limit | Doc                         |
| ------ | ------------------ | ---------------------------------------- | ---------- | --------------------------- |
| GET    | `/health`          | Health check (backend ready)             | —          | [[docs/api/health\|Health]] |
| GET    | `/health/detailed` | Detailed health with cache warmup status | —          | [[docs/api/health\|Health]] |
| GET    | `/api`             | Static service identity (no envelope)    | —          | [[docs/api/health\|Health]] |

## Admin

Admin operations have no authentication layer and never return `401`; the `ADMIN_AUTH_TOKEN`
bearer check was removed by [[docs/adr/233-loopback-only-backend|ADR-233]] (non-breaking for the
desktop app, which never set a token).

| Method | Path                                              | Description                                                                                                                                  | Rate Limit         | Doc                       |
| ------ | ------------------------------------------------- | -------------------------------------------------------------------------------------------------------------------------------------------- | ------------------ | ------------------------- |
| GET    | `/api/admin`                                      | Admin status                                                                                                                                 | —                  | [[docs/api/admin\|Admin]] |
| POST   | `/api/admin/database/init`                        | Verify DB connection                                                                                                                         | —                  | [[docs/api/admin\|Admin]] |
| POST   | `/api/admin/database/reset`                       | Reset database; requires exact JSON boolean body `{ "force": true }`                                                                         | —                  | [[docs/api/admin\|Admin]] |
| GET    | `/api/admin/update/check`                         | Check for updates                                                                                                                            | —                  | [[docs/api/admin\|Admin]] |
| POST   | `/api/admin/update/apply`                         | Acknowledge update                                                                                                                           | —                  | [[docs/api/admin\|Admin]] |
| POST   | `/api/admin/update/apply-and-restart`             | Apply and restart                                                                                                                            | —                  | [[docs/api/admin\|Admin]] |
| POST   | `/api/admin/investments/kinesis/sanitize-history` | Sanitize Kinesis spikes                                                                                                                      | —                  | [[docs/api/admin\|Admin]] |
| GET    | `/api/admin/database/stats`                       | Per-table exact row counts, size, and the VACUUM/ANALYZE times of this backend process (Phase 7, ADR-263)                                | admin              | [[docs/api/admin\|Admin]] |
| POST   | `/api/admin/database/vacuum`                      | VACUUM the whole database file, then ANALYZE one or all tables (Phase 7, ADR-263)                                                            | admin              | [[docs/api/admin\|Admin]] |
| GET    | `/api/admin/database/tables/:table/schema`        | Table column schema + primary key discovery; composite-PK aware (ADR-101)                                                                    | adminRateLimiter   | [[docs/api/admin\|Admin]] |
| GET    | `/api/admin/database/tables/:table/rows`          | Keyset-paginated, filtered, sorted table read without an unbounded count; runs on the read-only reader connection (ADR-101, ADR-263)       | adminRateLimiter   | [[docs/api/admin\|Admin]] |
| POST   | `/api/admin/database/tables/:table/mutate`        | Batch insert/update/delete in one write transaction, row-version (`xmin`) conflict check, dry-run preview, change log, summary-table refresh (ADR-101) | adminMutateLimiter | [[docs/api/admin\|Admin]] |
| GET    | `/api/admin/providers/health`                     | List all provider health records                                                                                                             | —                  | [[docs/api/admin\|Admin]] |
| POST   | `/api/admin/providers/:provider/probe`            | Active on-demand probe for one provider                                                                                                      | —                  | [[docs/api/admin\|Admin]] |
| GET    | `/api/admin/metrics/requests`                     | Rolling request metrics per route (in-memory, 15 min)                                                                                        | —                  | [[docs/api/admin\|Admin]] |
| GET    | `/api/admin/endpoints`                            | Static endpoint manifest from Express router                                                                                                 | —                  | [[docs/api/admin\|Admin]] |

## Belgian Tax — Native phase 3 prerequisite

| Method | Path                         | Purpose                                                                                                                                                             | Rate Limit                                 | Docs                                  |
| ------ | ---------------------------- | ------------------------------------------------------------------------------------------------------------------------------------------------------------------- | ------------------------------------------ | ------------------------------------- |
| GET    | `/api/belgian-tax/overview`  | Read normalized live/historical household and frozen figures with original CAS baselines; no writes                                                                 | globalRateLimiter + aggregationRateLimiter | [[docs/api/belgian-tax\|Belgian Tax]] |
| GET    | `/api/belgian-tax/dashboard` | Server-computed chart series, recorded partner income/portfolio taxes, frozen year comparisons, suggestions, and display rows; explicit caller exclusions and dates | globalRateLimiter + aggregationRateLimiter | [[docs/api/belgian-tax\|Belgian Tax]] |
| GET    | `/api/belgian-tax/portfolio-dashboard` | Authoritative Portfolio Tax costs, estimates, frozen-first PIT budget, display rates, and original adjustment/classification CAS records; read-only historical/current-FX web parity | globalRateLimiter + aggregationRateLimiter | [[docs/api/belgian-tax\|Belgian Tax]] |
| POST   | `/api/belgian-tax/compute`   | Stateless computation of a complete v2 household using the shared TypeScript tax engine; household result and compatible PIT calculation                            | globalRateLimiter + aggregationRateLimiter | [[docs/api/belgian-tax\|Belgian Tax]] |

## Reports — Phase 3 / Phase 5 / Phase 7

Server-side report document generation (Phase 3) with PDF printing by the Electron shell's own Chromium ([[docs/adr/234-electron-report-pdf-printing|ADR-234]]). Modular section architecture with theme-aware styling and period filtering. Theme tokens (HSL) and section selections passed in POST body. Phase 5 adds paginated footers. Phase 7 adds filter exclusions with impact comparison. Returns the `ReportDocument` envelope (`filename`, script-free `html`, `footerTemplate`); the backend renders no PDF.

The 2026-10-13 OpenAPI correction declares the existing binary PDF response and shared request
`currency`, `period`, `sections`, `theme`, exclusion IDs and optional tax context. It removes stale
top-level `start_date`/`end_date`/`year` declarations; the route ignored those fields. No backend
behavior or endpoint count changes (309 HTTP operations). Successful responses have
attachment/length headers; invalid fields produce a 400 `VALIDATION_ERROR` JSON envelope. See
[[docs/api/reports|Reports API]] for exact defaults and validation.
Generated consumers of the stale response/date declarations need regeneration; this specification
correction is breaking for them, while runtime-compatible callers retain existing behavior.

| Method | Path                     | Description                                                                                                                                                                                                                                    | Rate Limit | Doc                                                    |
| ------ | ------------------------ | ---------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------- | ---------- | ------------------------------------------------------ |
| POST   | `/api/reports/financial` | Generate financial report document (7 sections: executive summary, cashflow, categories, recipients, bank balances, rolling averages, planned outlook); supports `excludedCategoryIds` and `excludedRecipientIds` for filter impact comparison             | —          | [[docs/features/pdf-report-export\|PDF Report Export]] |
| POST   | `/api/reports/portfolio` | Generate portfolio report document (6 sections: executive summary, allocation, top holdings, performance trend, asset class detail, dividend income); Phase 8 complete                                                                                     | —          | [[docs/features/pdf-report-export\|PDF Report Export]] |
| POST   | `/api/reports/tax`       | Generate tax report document (7 sections: executive summary, type breakdown, by asset class, monthly trend, top investments, fee breakdown, Belgian rules); accepts optional `taxProfile`, `precomputedPIT`, `household`, `precomputedHousehold` (ADR-201) | —          | [[docs/features/pdf-report-export\|PDF Report Export]] |

## Aggregations — Phase 2 / Phase 6 / Phase 7 / Phase 10 / Phase D / Phase E / Phase 9 / Phase C / Phase G

Server-computed aggregations with materialized-view/live/cache distinction. Production path as of Phase 9 (shadow mode validation complete). Cash flow forecast added in Phase 6. Sankey flow added in Phase 7. Multi-method forecast added in Phase 10. Phase C adds dashboard frontend visualization with controls and diagnostics panel. Phase D adds persisted accuracy metrics and trend analysis. Phase E adds 6-hour TTL cache materialization with nightly job precompute. Phase G adds per-category breakdown with hierarchical reconciliation.

| Method | Path                                           | Description                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                    | Rate Limit | Doc                                     |
| ------ | ---------------------------------------------- | ------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------ | ---------- | --------------------------------------- |
| GET    | `/api/aggregations/monthly-summary`            | Monthly income/spending totals                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                 | —          | [[docs/api/aggregations\|Aggregations]] |
| GET    | `/api/aggregations/category-breakdown`         | Spending by category                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                           | —          | [[docs/api/aggregations\|Aggregations]] |
| GET    | `/api/aggregations/recipient-insights`         | Top merchants and month-over-month                                                                                                                                                                                                                                                                                                                                                                                                                                                                                             | —          | [[docs/api/aggregations\|Aggregations]] |
| GET    | `/api/aggregations/cashflow-comparison`        | Current vs. historical daily flow                                                                                                                                                                                                                                                                                                                                                                                                                                                                                              | —          | [[docs/api/aggregations\|Aggregations]] |
| GET    | `/api/aggregations/average-vs-current`         | Average vs. current period metrics                                                                                                                                                                                                                                                                                                                                                                                                                                                                                             | —          | [[docs/api/aggregations\|Aggregations]] |
| GET    | `/api/aggregations/bank-balances`              | Cash-bearing account balances and history; excludes holdings-only wallet/exchange cash; rows expose canonical `account_id` for entity joins                                                                                                                                                                                                                                                                                                                                                                                    | —          | [[docs/api/aggregations\|Aggregations]] |
| GET    | `/api/aggregations/sankey`                     | Balanced income/funding-gap→spending→category flow graph for the Sankey chart, with stable category IDs and localized reserved labels (Phase 7)                                                                                                                                                                                                                                                                                                                                                                                       | —          | [[docs/api/aggregations\|Aggregations]] |
| GET    | `/api/aggregations/cashflow-forecast-methods`  | Multi-method cash flow forecast for current month (8 methods; actual-to-date plus always-applied `scheduled_actual`; optional planned overlay; optional category breakdown)                                                                                                                                                                                                                                                                                                                                                    | —          | [[docs/api/aggregations\|Aggregations]] |
| GET    | `/api/aggregations/cashflow-forecast-rolling`  | Rolling-window forecast: past `days_back` days actuals + next `days_forward` days statistical projection on a date axis (defaults 90/90, max 365 each, sum ≤ 730). Reuses 8-method engine with date-keyed payload, window-relative cumulative anchor; rolling-specific MC defaults (500 paths, P25/P75 percentiles) lower cost for broad horizons; accepts `include_backtest` param for lazy-loaded walk-forward backtest diagnostics (only enabled when user opens diagnostics sheet); uses MC rolling cache with 6-hour TTL. | —          | [[docs/api/aggregations\|Aggregations]] |
| GET    | `/api/aggregations/cashflow-forecast-accuracy` | Persisted monthly backtest accuracy per method, with trend history (Phase D)                                                                                                                                                                                                                                                                                                                                                                                                                                                   | —          | [[docs/api/aggregations\|Aggregations]] |
| GET    | `/api/aggregations/recipient-pivot`            | Per-recipient spending keyed by period (monthly/yearly), supports date-range filter; powers custom saved-chart recipient series                                                                                                                                                                                                                                                                                                                                                                                                | —          | [[docs/api/aggregations\|Aggregations]] |
| GET    | `/api/aggregations/tag-pivot`                  | Per-tag spending keyed by period (monthly/yearly), requires explicit `tag_ids` or `all=true` (dynamic all-tags mode, 2026-06-26); supports date-range filter; powers custom saved-chart tag series (ADR-052, ADR-106)                                                                                                                                                                                                                                                                                                          | —          | [[docs/api/aggregations\|Aggregations]] |
| GET    | `/api/aggregations/category-pivot`             | Spending by category with exclusion filter support; cells carry optional `incomeByOwner` (ADR-201)                                                                                                                                                                                                                                                                                                                                                                                                                             | —          | [[docs/api/aggregations\|Aggregations]] |
| GET    | `/api/aggregations/recipient-by-year`          | Per-recipient spending broken out by calendar year with exclusion filter support                                                                                                                                                                                                                                                                                                                                                                                                                                               | —          | [[docs/api/aggregations\|Aggregations]] |

## Info/Statistics

Aggregation routes removed in Phase 9 as migration to `/api/aggregations/*` is complete. These endpoints remain for non-aggregation queries only: portfolio-performance, portfolio-summary (realtime totals, Phase 14), net-worth, exchange-rates, inflation-rates, and supporting refresh endpoints. Portfolio-summary endpoint added 2026-04-29 as single source of truth for dashboard and performance page headline metrics. 2026-06-11 (ADR-074): both portfolio-performance and portfolio-summary gain FX attribution fields (assetGain, fxGain, nativeCurrentValue, usedFallbackRate); flows now converted at transaction-date FX rates; no new endpoints added. Phase 9 cutover also removed `GET /api/info` (general statistics) and `GET /api/info/transaction-summary` (summary with filters).

| Method | Path                                        | Description                                                                                                                                                                                                                                                                                           | Rate Limit | Doc                                               |
| ------ | ------------------------------------------- | ----------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------- | ---------- | ------------------------------------------------- |
| GET    | `/api/info/banks`                           | List bank accounts                                                                                                                                                                                                                                                                                    | —          | [[docs/api/info\|Info]]                           |
| GET    | `/api/info/supported-adapters`              | List supported banks                                                                                                                                                                                                                                                                                  | —          | [[docs/api/info\|Info]]                           |
| GET    | `/api/info/transaction-count`               | Total count                                                                                                                                                                                                                                                                                           | —          | [[docs/api/info\|Info]]                           |
| GET    | `/api/info/planned-expenses-next-month`     | Next month expenses                                                                                                                                                                                                                                                                                   | —          | [[docs/api/info\|Info]]                           |
| GET    | `/api/info/recurring-patterns`              | Recurring detection                                                                                                                                                                                                                                                                                   | —          | [[docs/api/info\|Info]]                           |
| GET    | `/api/info/insights-digest`                 | Deterministic Smart Insights digest; cash finding is zero-based month-end net cash flow, not an account balance                                                                                                                                                                                       | —          | [[docs/api/info\|Info]]                           |
| GET    | `/api/info/insights-count`                  | Cheap versioned projection of the undismissed finding count; dirty or expired state returns pending without inline detection                                                                                                                                                                          | —          | [[docs/api/info\|Info]]                           |
| GET    | `/api/info/deduction-candidates`            | Transaction-derived Belgian deduction candidates for one year; each type carries an additive `byOwner` split by account owner (ADR-201)                                                                                                                                                               | —          | [[docs/api/info\|Info]]                           |
| PUT    | `/api/info/insight-dismissals`              | Strict idempotent server-side subscription or category-outlier dismissal; outlier deviation is derived by the server                                                                                                                                                                                  | —          | [[docs/api/info\|Info]]                           |
| GET    | `/api/info/net-worth`                       | Net worth; excludes holdings-only wallet/exchange ledger cash (optional `limit`/`offset` paginate snapshots newest-first; omit both for full history)                                                                                                                                                 | 30 req/min | [[docs/api/info\|Info]]                           |
| GET    | `/api/info/net-worth/by-account`            | Current net worth per account: cash at the latest stored rate (unconverted accounts flagged), live holdings partitions, unassigned row and total (ADR-216)                                                                                                                                            | 30 req/min | [[docs/api/info\|Info]]                           |
| GET    | `/api/info/exchange-rates`                  | Exchange rates                                                                                                                                                                                                                                                                                        | 30 req/min | [[docs/api/info\|Info]]                           |
| POST   | `/api/info/exchange-rates/refresh`          | Refresh exchange rates                                                                                                                                                                                                                                                                                | admin      | [[docs/api/info\|Info]]                           |
| GET    | `/api/info/inflation-rates`                 | Inflation rates                                                                                                                                                                                                                                                                                       | 30 req/min | [[docs/api/info\|Info]]                           |
| POST   | `/api/info/inflation-rates/refresh`         | Refresh inflation                                                                                                                                                                                                                                                                                     | admin      | [[docs/api/info\|Info]]                           |
| POST   | `/api/info/refresh-views`                   | Refresh the summary tables (the former materialized views)                                                                                                                                                                                                                                            | —          | [[docs/api/info\|Info]]                           |
| GET    | `/api/info/portfolio-performance`           | Performance snapshots, metrics, heatmap, breakdownSummary. 2026-06-11 (ADR-074): snapshots gain optional `value_fx_neutral`; breakdownSummary entries gain `assetGain`, `fxGain`, `nativeCurrentValue`, `usedFallbackRate`                                                                            | 30 req/min | [[docs/api/info\|Info]]                           |
| GET    | `/api/info/portfolio-performance/by-broker` | Forward-only daily account partitions with frozen names and an explicit unassigned series; no historical backfill (ADR-143)                                                                                                                                                                           | 30 req/min | [[docs/api/info\|Info]]                           |
| GET    | `/api/info/portfolio-summary`               | Realtime portfolio totals and active holdings (eight-decimal units; canonical custody/adjustments). ADR-074: transaction-date FX attribution. ADR-108: partitioned `byAccount` P&L with machine-readable assignment identity and oversold repair state; per-investment `fullyAssigned` and `oversold` | 60 req/min | [[docs/api/portfolio-summary\|Portfolio Summary]] |

The additive `active=false` scope on `portfolio-summary` includes all canonical holdings and
an inactive-only `archivedPresentation` retaining the ordinary-history/current-FX display. Since
2026-10-19 the web portfolio reads archived holdings from the canonical `summaries` of this scope
([[docs/adr/216-server-owned-domain-calculations|ADR-216]]); the Belgian tax dashboard still uses
`archivedPresentation`.
The default active response is unchanged; scope and currency have separate cache entries and
share mutation invalidation. This query scope adds no operation. See [[docs/api/portfolio-summary|the full contract]].

`portfolio-summary` also returns optional additive `brokerageCashFees` (dated source-owned cash costs,
`gainAfterFees` and account subtotals). Existing investment totals and return series keep their scope.

## AI Chat

| Method | Path                        | Description                                                                                                 | Rate Limit | Doc                      |
| ------ | --------------------------- | ----------------------------------------------------------------------------------------------------------- | ---------- | ------------------------ |
| GET    | `/api/ai/status`            | Ollama reachability + default model                                                                         | —          | [[docs/api/ai\|AI Chat]] |
| GET    | `/api/ai/models`            | Installed Ollama models (pass-through)                                                                      | —          | [[docs/api/ai\|AI Chat]] |
| GET    | `/api/ai/model/fit`         | Memory advisor facts for one model (weights, KV per token, max window, RAM)                                 | —          | [[docs/api/ai\|AI Chat]] |
| POST   | `/api/ai/model/warm`        | Preload or keep the chat model loaded; always 204 (ADR-248)                                                 | —          | [[docs/api/ai\|AI Chat]] |
| POST   | `/api/ai/model/release`     | Let the chat model unload; always 204 (ADR-248)                                                             | —          | [[docs/api/ai\|AI Chat]] |
| GET    | `/api/ai/conversations`     | List conversations newest-first; always bounded (`limit=50`, `offset=0` defaults; maximum limit 200)        | —          | [[docs/api/ai\|AI Chat]] |
| POST   | `/api/ai/conversations`     | Create empty conversation (pre-created before streaming to avoid PENDING bookkeeping)                       | —          | [[docs/api/ai\|AI Chat]] |
| GET    | `/api/ai/conversations/:id` | Conversation with messages                                                                                  | —          | [[docs/api/ai\|AI Chat]] |
| PATCH  | `/api/ai/conversations/:id` | Rename                                                                                                      | —          | [[docs/api/ai\|AI Chat]] |
| DELETE | `/api/ai/conversations/:id` | Delete (cascades messages)                                                                                  | —          | [[docs/api/ai\|AI Chat]] |
| POST   | `/api/ai/chat`              | Chat turn (JSON); invokes 30 read-only tools                                                                | 30 req/min | [[docs/api/ai\|AI Chat]] |
| POST   | `/api/ai/chat/stream`       | Chat turn (SSE stream); invokes 30 read-only tools; stream runs in background store and survives navigation | 30 req/min | [[docs/api/ai\|AI Chat]] |

**Tool Categories (30 total):** Expenses (11), Portfolio (6), Planned (4), Belgian Tax (3), Insights (6). See [[docs/features/ai-chat#tool-registry-30-tools-across-6-domains\|AI Chat Feature]] for full reference.

**Streaming Lifecycle:** Frontend pre-creates conversation via POST `/api/ai/conversations`, then streams via POST `/api/ai/chat/stream`. Stream lives in module-level `aiChatStreamStore`; user can navigate away and stream continues. On completion, TanStack Query cache invalidates to hydrate persisted messages. Sidebar shows pulsing indicator for active streams via `useStreamingConversationIds()`.

## IPC Contract — Electron Desktop (24 invoke channels, 6 event channels)

Electron-specific inter-process communication is grouped into six context bridges. The complete
argument and result types are owned by `packaging/electron/electron-api.d.ts` and re-exported as
`@vision/types/electron`.

| Bridge             | Invoke channels | Event channels |
| ------------------ | --------------: | -------------: |
| `electronUpdater`  |               3 |              0 |
| `electronBackup`   |               9 |              0 |
| `electronServices` |               2 |              0 |
| `electronAPI`      |               7 |              4 |
| `electronRecovery` |               2 |              2 |
| `electronReports`  |               1 |              0 |

`report:print-pdf` (`electronReports.printToPdf({ html, footerTemplate })`) prints a report
document from `POST /api/reports/*` in a hidden, sandboxed window with JavaScript disabled, no
preload, denied permissions and no network, on a dedicated in-memory session. Only the
application document may call it. It returns `{ success: true, pdf: Uint8Array }` or
`{ success: false, error }` ([[docs/adr/234-electron-report-pdf-printing|ADR-234]]).

The backup operations remain:

| Handler                        | Arguments                                               | Returns                                                                                                                                                                 | Description                                                                                                                                                                                                                                           |
| ------------------------------ | ------------------------------------------------------- | ----------------------------------------------------------------------------------------------------------------------------------------------------------------------- | ----------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------- |
| `backup:run`                   | `(destDir: string, frontendStateJson?: string \| null)` | `Promise<{ success: boolean; file?: string; encrypted?: boolean; cleanupRemoved?: number; warning?: string; error?: string }>`                                          | Create `.visionbak` bundle; optionally encrypt to `.visionbak.enc`. Includes DB dump, attachments tree, and serialized frontend state (theme, dismissed toasts, etc.).                                                                                |
| `backup:restore`               | `(bundlePath: string, opts?: { passphrase?: string })`  | `Promise<{ success: boolean; file?: string; frontendState?: { keys: Record<string, string> } \| null; warning?: string; error?: string }>`                               | Restore from `.visionbak` or `.visionbak.enc` bundle. Validates schema head, drops DB, loads SQL, atomically swaps attachments, returns frontend state for localStorage hydration. Blocks if bundle schema is newer (user must upgrade Vision first). |
| `backup:select-file`           | `()`                                                    | `Promise<string \| null>`                                                                                                                                               | Show native file picker dialog; returns the selected backup path or null when cancelled.                                                                                                                                                              |
| `backup:select-dir`            | `()`                                                    | `Promise<string \| null>`                                                                                                                                               | Show native folder picker dialog; returns the selected directory or null when cancelled.                                                                                                                                                              |
| `backup:is-encrypted`          | `(bundlePath: string)`                                  | `Promise<boolean>`                                                                                                                                                      | Detect encryption for a path previously selected through the file picker.                                                                                                                                                                             |
| `backup:save-settings`         | `({ backupDir, backupOnQuit })`                         | `Promise<{ success: boolean; error?: string }>`                                                                                                                         | Persist backup settings (directory path, auto-backup-on-quit flag) to `settings.json`.                                                                                                                                                                |
| `backup:load-settings`         | `()`                                                    | `Promise<{ backupDir: string; backupOnQuit: boolean }>`                                                                                                                 | Load backup settings from `settings.json` with fallback to default `~/Vision/backups`.                                                                                                                                                                |
| `backup:get-encryption-status` | `()`                                                    | `Promise<{ success: boolean; secureStorageAvailable: boolean; hasStoredPassphrase: boolean; hasEnvPassphrase: boolean }>`                                               | Check secure-storage availability and stored/environment passphrase presence.                                                                                                                                                                         |
| `backup:set-passphrase`        | `(passphrase: string)`                                  | `Promise<{ success: boolean; available: boolean; error?: string }>`                                                                                                     | Set or update backup encryption passphrase (stored encrypted in `settings.json` via `safeStorage`). Empty string clears passphrase.                                                                                                                   |

`packaging/electron/ipc-contract.test.ts` requires the shared invoke channels to equal both the
main-process registrations and preload invokes. It also requires all shared event channels to
equal the main senders and preload subscriptions.

**Frontend Wrappers:** `apps/frontend/src/lib/api/electron.ts` consumes the shared bridge types and provides async wrappers for all IPC handlers.

**Integration:** `apps/frontend/src/features/settings/sections/BackupSection.tsx` uses these handlers for UI-driven backup/restore, directory/file selection, and passphrase management.

**Documentation:** See [[docs/features/backup-coverage-audit|Backup Coverage Audit]] for bundle format, coverage matrix, and restoration process.

## Inventory authority

`openapi.yaml` owns versioned HTTP method/path pairs. No script compares
it with the tables above any more: the check, and the Electron channel test described below, are
archived ([[docs/adr/287-archive-the-javascript-code|ADR-287]]). Update both in the same change.
Health routes and Electron channels are separate contracts and are not added to an HTTP total.
The native `ipc-contract.test.ts` compares the shared invoke/event definitions with registrations,
senders and preload wrappers. These executable inventories replace manually summed resource totals.

## Phase G Endpoint Consolidation (April 2026)

Six `/api/info/*` endpoints were removed as they are now superseded by `/api/aggregations/*` equivalents. The backend routes no longer handle these paths. Frontend method signatures are preserved through proxy wrappers in `apiClient`.

| Removed Endpoint                            | Replacement                                 | Frontend Method                          | Status            |
| ------------------------------------------- | ------------------------------------------- | ---------------------------------------- | ----------------- |
| `GET /api/info/monthly-summary`             | `GET /api/aggregations/monthly-summary`     | `apiClient.getMonthlyFinancialSummary()` | Unwrapped         |
| `GET /api/info/average-vs-current-spending` | `GET /api/aggregations/average-vs-current`  | _(internal)_                             | Aggregations only |
| `GET /api/info/cashflow-comparison`         | `GET /api/aggregations/cashflow-comparison` | `apiClient.getCashflowComparison()`      | Unwrapped         |
| `GET /api/info/category-breakdown`          | `GET /api/aggregations/category-breakdown`  | _(internal)_                             | Aggregations only |
| `GET /api/info/bank-balances`               | `GET /api/aggregations/bank-balances`       | `apiClient.getBankBalances()`            | Unwrapped         |
| `GET /api/info/recipient-insights`          | `GET /api/aggregations/recipient-insights`  | `apiClient.getRecipientInsights()`       | Unwrapped         |

**Unwrapped methods:** Frontend methods proxy to aggregations and unwrap the [[docs/adr/026-unified-api-response-envelope|unified response envelope]] to preserve backward-compatible signatures for call sites. See [[docs/reference/frontend-api-client|Frontend API Client]].

**Aggregations-only:** Some removed endpoints have no direct frontend method and are consumed only via aggregation API internals (e.g., `average-vs-current`, `category-breakdown`).

See [[docs/api/info.md|Info & Analytics API]] for deprecation notes on the removed routes.

## Related

- [[docs/api/index|API Index]]
- [[docs/api/portfolio-imports|Portfolio Imports API]] — full-history reconciliation contract
- [[docs/reference/error-codes\|Error Codes Reference]]
- [[docs/reference/code-patterns\|Code Patterns Reference]]
- [[docs/security/rate-limiting\|Rate Limiting]]
- [[docs/common-tasks\|Common Tasks Quick Reference]]

The optional Kinesis `record_cash_only` scope requires explicit preservation and source-bound
`cash_funding_policy='own_account_transfer'`. Complete cash chains select together through typed
`cashProof`/`cashValues`, with separate literal withdrawal fee expenses when proved.
`recordedCash` counts newly imported ledger components; action/duplicate counts remain source-event
counts. Brokerage-origin movements and expenses have no invented peer. Other portfolio/income/custody
rows remain pending; repeated proved cash is a no-op. These optional fields are additive with no
operation changes. See [[docs/api/portfolio-imports]] and
[[docs/adr/189-proved-brokerage-cash-history|ADR-189]]. Superseded by [[docs/adr/236-simplify-portfolio-import-reconciliation|ADR-236]].

Native IBKR funding workbooks use the additive `ibkr_funding_history` format on the existing
portfolio upload paths. Its separate source-preferred correction scope preserves cash IDs,
authenticates original/native evidence, and creates no new financial rows. Bank uploads remain
CSV-only. See [[docs/api/portfolio-imports]]. Superseded by [[docs/adr/236-simplify-portfolio-import-reconciliation|ADR-236]].

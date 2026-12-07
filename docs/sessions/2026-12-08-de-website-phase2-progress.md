---
title: "De-website phases 2–6 — execution state and backlog"
type: session
date: 2026-12-08
tags: [session, swift, native-app, de-website, adr-275, adr-276, adr-277, parity, refactor]
description: "2026-12-08 execution state of the de-website refactor (ADR-275): phase 2 in progress on PR #563 with the migration pattern, per-service status, remaining backlog, and the verified gotchas a follow-up agent needs to continue phases 2 through 6."
related_code:
  [
    "apps/native/Sources/VisionBackend/Services/",
    "apps/native/Sources/VisionBackend/Areas/",
    "apps/native/parity/",
  ]
---

# De-website phases 2–6 — execution state and backlog

[[docs/adr/275-de-website-the-native-app|ADR-275]] defines the phases; [[docs/adr/276-native-value-primitives|ADR-276]] is phase 2's decision; [[docs/adr/277-swift-native-engines-and-vocabulary|ADR-277]] adds phase 6 and folds the JS→native renames into phase 5. This note records the execution state so work continues from the repository alone. The owner wants phases 2–6 in **one PR (#563, branch `vibe/de-website-phase2-js-runtime-920814`)**.

## The migration pattern (established in phase 2)

- The area's zod/`JSObject` wire parsers **stay** as the parity-envelope adapters (the corpus records validation messages and JSON bytes; "adapt the harness, never the assertions").
- Each migrated call gets a **typed core**: a new overload that carries the real logic with Swift values in/out; the wire adapter becomes a thin parse → typed call.
- Services build typed inputs **directly** — no `NativeRequest`, no encode→`parseJavaScript` round-trip. `Services/NativeRequest.swift` is deleted when its last consumer is gone.
- Absent/null/value triples are preserved as `T??` where the wire distinguishes them (`CategoryID??`, `String??`), including odd corners (a create body with notes + explicit-null category appends a `.null` column and bumps `updated_at`; the corpus records it).
- `DecimalJS`-style helpers stay (Swift-cored exact decimals; never Foundation.Decimal for stored money; convert service `Decimal` with `NSDecimalNumber(decimal:).doubleValue`). Phase 5 renames them natively.

## Status (phase 2 on PR #563)

Migrated: typed time layer (`Time/AppTimeZone.swift` is `Date`-typed; epoch-ms only at corpus/market/persistence edges via `CalendarDays.utc`/`utcDay`; `FoundationParityTests` converts ms↔Date at the harness edge), categories, recipients + match patterns, shell (notifications/sidebar), accounts (create/update sanitize, opening/statement balance, reconcile), splits (all reads/writes), planned (reads typed; writes through `PlannedArea.createFields(of:)`/`patchFields(of:)`/`update(fields:)`/typed `ExecuteBody` — typed values in, no JSON round-trip), tax (overview/compute/dashboard/deductions/settings without `NativeRequest`), home (typed transactions/planned reads, direct request values for the aggregation query-item cores), recurring patterns (no request value). **`Services/NativeRequest.swift` is deleted**: the seam builds `InProcessRequest` directly (`Services/RequestValue.swift`'s `InProcessRequest.make`, same behavior as the old builder), and `NativeRequest.body` became `APIBody.encode` at its call sites.

Remaining, in order:
1. The query-item parsing cores the big services still feed through `InProcessRequest.make` (the parity envelope's own parsers): `BackendStatisticsService` (11 sites), `BackendHomeService`'s aggregations (monthly/pace/balances/net-worth/forecast/accuracy/count/exclusions), `BackendImportsService` (17; leave `importStream`'s SSE for phase 3), `BackendTransactionsService` (16+2), `BackendPortfolioService` (16+3), `BackendResearchService` (19; `ResearchRequest<Op, Value>` binds both generic parameters), `BackendAnalysisService` (24; `AnalysisRequest<Op, Value>` likewise). Each becomes a typed options/input struct the area takes directly, with the query parse staying on the parity envelope.
2. Accounts leftovers: `closeAccount`, `retagLots` (typed cores for `AccountsArea.close`, `PortfolioTransactionsArea.retag`).
3. The dynamic-document engines still crossed at the seam: the Belgian tax engine, the planned writer's `JSObject` flows, the saved-chart drafts (zod-validated user documents), the analysis execution bodies, and the research/portfolio `parseBody` cores. Their typed rewrites are follow-up work under ADR-276 decision 1; the crossings no longer use JSON text — `JSValue(_ json: JSONValue)` and `JSValue(_ tax: TaxValue)` convert directly (`HTTP/JSValue.swift`).
4. `Nullable` stays only in `Generated/OpenAPIModels.swift` (PATCH explicit-null wire edge) — documented, not deleted.
5. Sweep the lint ratchet (`bun scripts/native-lint.ts --update-baseline`, only lowers); update docs in the same change.

## Phases 3–6 (same PR, after phase 2's backlog is empty)

Per ADR-275 decisions 3–5 and ADR-277:
- **Phase 3**: `ServerSentEvents.swift` → `AsyncThrowingStream` of typed AI-chat events (`ImportUploadsArea.stream` emits typed events; `BackendImportsService.importStream` stops parsing SSE text); `MultipartFormData.swift` → typed upload payload structs; `NativeReportHTMLPrinter` only if PDF parity is byte-for-byte verifiable, else record the blocker.
- **Phase 4**: typed `Destination` enum over `NavigationStack` (superseding ADR for the browser-router decision first); one `Destination ↔ URL` codec for deep links/share links/restore; delete `NodeQueryString` and the per-screen `*Route.swift`/`*URLState.swift` files; `NativeAPIInspector` replaced or deleted.
- **Phase 5**: typed settings model split out of `Shell/NativeRawStateStore.swift` (legacy `backupKeys` mapping stays as the backup-compat codec — old backups must keep restoring); ADR-277 renames of the JS-cored helpers; web-vocabulary sweep in code and docs (`page`, `toast`, `staleTime`, `useQuery`, `shell:route-changed`, `ScreenNotice.__titleSuffix`); lint ratchet.
- **Phase 6**: port `HTTP/JavaScriptRegExp` (JavaScriptCore) to Swift `Regex` with a one-time stored-pattern migration (`recipient_match_patterns` rows re-compiled, behavior-differing rows marked `needs_review`, pattern text never rewritten); drop `JavaScriptCore` from the linked frameworks.

## Verified gotchas

- `JSObject` is `[String: JSValue]`; crossing to the envelope uses `.envelopeValue`. `JSValue` has no `decode` (only `JSONValue`/`TaxValue`); `BelgianTaxArea`/`AnalysisExecutionArea` return `JSValue`, most areas `JSONValue` or `HandlerResult`.
- Backend internal shadows (e.g. `enum PortfolioTaxDashboard` shadows Core's public struct — qualify `VisionNativeCore.`).
- `JSObject`-based area functions are also used by tests (`AstraReportBackendTests`) — keep them as adapters; don't change signatures.
- `TransactionsArea.ymd` has a typed `String` overload next to the `JSValue?` one; schema field order matters (`AccountsArea.Fields` keeps the wire schema's column order).
- The foundations corpus (`parity/plans/foundations.jsonl`, >2000 records) pins the time helpers; the harness's ms↔Date conversion is exact for |ms| < 2^53.
- Verification: `bun run native:generate` (no diff), `bun run native:test-generators` (163 pass), then CI's Swift jobs (~20 min each; no Swift toolchain off-macOS). A push while a run is in flight cancels the older run — batch pushes.

## Related

- [[docs/adr/275-de-website-the-native-app|ADR-275: De-website the native app]]
- [[docs/adr/276-native-value-primitives|ADR-276: Native value primitives]]
- [[docs/adr/277-swift-native-engines-and-vocabulary|ADR-277: Swift-native engines and vocabulary]]
- [[docs/architecture/native-app|Native app architecture]]

---
title: "De-website phases 2–6 — execution state and backlog"
type: session
date: 2026-12-09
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

[[docs/adr/275-de-website-the-native-app|ADR-275]] defines the phases; [[docs/adr/276-native-value-primitives|ADR-276]] is phase 2's decision; [[docs/adr/277-swift-native-engines-and-vocabulary|ADR-277]] adds phase 6 and folds the JS→native renames into phase 5. This note records the execution state so work continues from the repository alone. Phase 2 merged as #563. Phases 3–6 run on **one PR (#564, branch `vibe/de-website-phases3-6-667963`)**, with an owner review after each phase's green CI.

## The migration pattern (established in phase 2)

- The area's zod/`JSObject` wire parsers **stay** as the parity-envelope adapters (the corpus records validation messages and JSON bytes; "adapt the harness, never the assertions").
- Each migrated call gets a **typed core**: a new overload that carries the real logic with Swift values in/out; the wire adapter becomes a thin parse → typed call.
- Services build typed inputs **directly** — no `NativeRequest`, no encode→`parseJavaScript` round-trip. `Services/NativeRequest.swift` is deleted when its last consumer is gone.
- Absent/null/value triples are preserved as `T??` where the wire distinguishes them (`CategoryID??`, `String??`), including odd corners (a create body with notes + explicit-null category appends a `.null` column and bumps `updated_at`; the corpus records it).
- `DecimalJS`-style helpers stay (Swift-cored exact decimals; never Foundation.Decimal for stored money; convert service `Decimal` with `NSDecimalNumber(decimal:).doubleValue`). Phase 5 renames them natively.

## Status (phase 2 on PR #563)

Migrated: typed time layer (`Time/AppTimeZone.swift` is `Date`-typed; epoch-ms only at corpus/market/persistence edges via `CalendarDays.utc`/`utcDay`; `FoundationParityTests` converts ms↔Date at the harness edge), categories, recipients + match patterns, shell (notifications/sidebar), accounts (create/update sanitize, opening/statement balance, reconcile, close), splits (all reads/writes), planned (reads typed; writes through `PlannedArea.createFields(of:)`/`patchFields(of:)`/`update(fields:)`/typed `ExecuteBody` — typed values in, no JSON round-trip), tax (overview/compute/dashboard/deductions/settings without `NativeRequest`), home (typed transactions/planned reads; the aggregation reads call typed cores: monthly/pace/balances/net-worth/forecast methods+rolling/accuracy/count/exclusions), recurring patterns (no request value), statistics (monthly/categories/recipient insights/by-year/sankey/category+recipient+tag pivots over typed options; saved-chart drafts cross as values), imports (adapters/parsers/batches/preview/overrides/commit/export typed; the upload bodies build the route's field objects directly; `importStream`'s SSE text parse stays for phase 3), transactions (list/export selection typed, create/patch/bulk/tag/transfer/attachment bodies cross as values), portfolio (summary/performance/broker/exposure/investments/transactions/bulk/net-worth/price-history typed; editing payloads cross as values), research (watchlist/mappings/dossiers/price-history/forecast typed; `TaxValue` bodies cross via `JSValue(_ tax:)`), analysis (execution/drill/pivot/extension/saved/proposal/monitor bodies cross as values; monitors, saved lists and dossier pages typed). **`InProcessRequest.make` has no service consumer left** (only `importStream` keeps its request value, until phase 3's SSE rewrite); the seam is `Services/RequestValue.swift`.

Remaining under phase 2:
1. The dynamic-document engines still compute over dynamic values — the Belgian tax engine, the planned writer's `JSObject` flows, the saved-chart drafts' zod schemas, the analysis execution bodies, the research/portfolio `parseBody` cores — stay as the parity-shared adapters by design (ADR-276 decision 1); the services now cross them as values (`JSValue(_ json: JSONValue)` / `JSValue(_ tax: TaxValue)`, no JSON text). Their fully typed rewrites are follow-up work.
2. `Nullable` stays only in `Generated/OpenAPIModels.swift` (PATCH explicit-null wire edge) — documented, not deleted.
3. The lint ratchet was swept (`--update-baseline`, only lowers); no count changed.

## Phase 3 status (PR #564)

Done:
- **Streams.** The client has no stream transport. Both stream readers (`ServerSentEvents.swift` and the `APIStreamTransport`/`streamTransport` seam) are deleted.
  - **AI chat.** `AiChatService.Event` is a typed enum. `BackendAIChatTurns` yields `AsyncThrowingStream<AIChatEvent, any Error>`, and `AIChatStreamReader` reads it with the stall watchdog unchanged.
  - **Bank import.** `ImportUploadsArea.StreamEvent` is typed, and the route's SSE text is built from it (`wireFrame`).
- **Uploads.** `MultipartFormData.swift` is deleted. Each upload passes the typed file and setup through a native service: bank, custom, payee and category imports, attachments, onboarding (`BackendOnboardingService`), research documents (`BackendAIResearchDocumentUploads`), and the portfolio probe and run (`BackendPortfolioImportUploads`). `MultipartParts` and the SSE writer stay route-side as the corpus codec.
- **Read-only client wrappers.** APIClient no longer conforms to the chat, investigation, portfolio-import, import, import/export, attachment or onboarding protocols. The reads go through thin `*ClientService` wrappers over the generated client. The print shells use `NativePrintInertServices`.
- **Printer.** `NativeReportHTMLPrinter` is **not ported**. The corpus has no report PDF, and WebKit/PDFKit output is not byte-reproducible (it embeds the creation date, font subsets and producer). So "byte-for-byte against the corpus" cannot be verified. The printer stays as is (WebKit, JavaScript off); porting it needs a frozen-PDF fixture strategy that the owner decides.

Behaviour notes:
- A typed upload passes the real UTF-8 file name.
- Native services bypass the `NativeDataSession` admission fence, as the phase 1–2 services do.

Deleted tests, each covering removed client code:
- SSE parser and JSON-stream tests.
- `MultipartFormData` byte tests and the upload request-descriptor tests.
- The client import-stream tests and the `NativeDataSession` stream-admission tests.

The typed step mapping is covered by `BackendStreamStepTests`.

## Phase 4 status (PR #564)

Done:
- **Typed destinations (ADR-278).** `Destination` holds each screen's state as typed values. `DestinationURL` is the one codec: it decodes legacy spellings and writes one canonical spelling. `NativeNavigationHistory` stores `DestinationURL.Link` entries.
- **Shell and screens.** `NativeShellModel` exposes `destination`, `link` and `path`, and navigates with `navigate(to:)`/`replace(with:)`. Section roots are `NavigationStack` roots; ⌘[/⌘] walk the section history.
- **Deleted.** `NativeRoute` with its query helpers and `TransactionFilters(route:)`. `NativeScreen` now lives in `Navigation/NativeScreen.swift`. The generated sidebar page enum is `NavigationRegistry.Page`, and the command palette navigates to a `Destination`.
- **API Inspector.** The service-call log replaces it.

Behaviour changes:
- Canonical links drop unknown query parameters and default values. Tax and Portfolio-tax canonicalisation keeps only the year.
- An overlay change (settings, report) no longer reloads the screen under it.
- Rebalance applies a saved plan's targets only while the draft still has the default rows. This is a heuristic.

Tests:
- Screens are driven through codec-decoded link fixtures (`LinkFixtures.swift`, `DestinationLinkLiteral.swift`).
- Assertions that unknown parameters are preserved now expect the canonical link.
- `NativeRouteTests` is deleted; its refusal and query-parsing cases moved to `DestinationURLTests`.

Remaining: rename the leftover `*Route.swift`/`*URLState.swift` files, which now hold only domain helpers.

## Phase 5 status (PR #564)

- **5a typed settings** (`a62054d98`): `NativeShellState` (Codable, named fields; flags as `Bool`,
  component documents as their owners' text) persisted by `NativeShellStateStore` as
  `raw-state.json` version 2 `{ version, settings, retainedLegacyValues }`. The owner chose the
  v2 migration over keeping v1. `LegacyLocalStateCodec` holds the legacy names, `backupKeys` in
  their exact order, and the v1 reader; unknown names and non-canonical flag text are retained
  verbatim so backups round-trip byte for byte. A v1 file is rewritten as v2 on the next change; an
  older app then refuses v2 (`unsupportedVersion`) rather than replacing it. Home, Tax, Analysis and
  the shell notifications address settings by `NativeShellState.TextField`, not legacy key strings.
- **5b ADR-277 renames**: `DecimalJS` → `PrecisionDecimal` (`ExactDecimal` already names the stored
  NUMERIC decimal), `JavaScriptNumber` → `NumberText`, `JavaScriptWhitespace` → `TextWhitespace`,
  `JavaScriptInteger` → `IntegralDouble`, `JavaScriptCase` → `UnicodeCase`, `CalendarDays.utc` →
  `carriedEpochMilliseconds`.
- **5c corpus codecs**: `JSValue`/`JSObject` → `WireValue`/`WireObject`, `JavaScriptJSON` →
  `WireJSON`, `Zod*` → `ValidationSchema`/`ValidationIssue`/`ValidationCheck`/`ValidationPayload`/
  `ValidationFailure`; `javaScript*`/`js*` members renamed after their contract behaviour.
  `WireJSON` still runs in JavaScriptCore (malformed-filter message text), so phase 6 must port it too.
- **5d**: `AccountsRoutes` → `AccountsHub`, `CategoriesRoutes` → `CategoriesScreen`,
  `RecipientsRoutes` → `RecipientsScreen`, `TransactionsRoutes` → `TransactionsScreen`,
  `TaxYearRoute` → `TaxYearSelection`, `RebalanceURLState`/`RebalanceURLDraft` →
  `RebalanceDrafts`/`RebalanceDraft`; files follow.
- **5e vocabulary**: toast types → notice types (`ActionNotice`, `NoticeBanner`, `NoticeSurface`, …);
  `ScreenNotice.titleSuffix` replaces the `__titleSuffix` variable; comments speak of screens,
  notices and freshness. Localization keys (`*.toast.*`, `*Page.*`) are a shared contract and stay.
  `shell:route-changed` had no remaining Swift reference.
- **Lint ratchet lowered (owner request)**: the baseline now holds the exact current counts
  (string-literal-compare 714→649, switch-default 378→371, public-sendable 413→412).
  `--update-baseline` used to lower per file only, so hits in renamed files lost their budget and
  the lowered baseline failed. It now takes the exact current per-file counts for any rule within
  its total, and still only lowers a rule that is over it, so no total rises.

## Phase 6 status (PR #564)

- **Regex**: `HTTP/JavaScriptRegExp.swift` is deleted. `Areas/RecipientPatternRegex.swift` parses
  the JavaScript dialect (non-Unicode mode with Annex B) in two passes, as the engine does: the first
  counts groups and names, the second reads `\N` and `\k<…>` against them. It throws Bun's
  messages (the nine recorded in the recipients corpora and the rest of the engine's list). It writes
  Swift syntax: every non-alphanumeric literal as `\x{…}`, JavaScript's own sets for `.`, `\d`,
  `\w` and `\s`, `\A`/`\z` for `^`/`$`, backreferences as `\g{N}`, and lookaheads wrapped so a
  quantifier can follow them. Patterns match by Unicode scalar with simple ASCII word boundaries.
  Swift's engine rejects lookbehind; such a pattern answers
  `Invalid regular expression: not supported by the regex engine`.
- **No engine left**: `WireJSON` reproduces the JSON parser's error names (lexer error first,
  `Unable to parse JSON string` for trailing tokens). `WireDate` decides `new Date` validity.
  The `javascript-engine` lint rule bans `import JavaScriptCore` and `JSContext`.
- **Review** ([[docs/adr/279-recipient-pattern-review-table|ADR-279]], owner's choice): migration
  `0004_recipient_pattern_reviews` (side table plus a `.down.sql`). It was applied only to the
  in-memory codegen database and the recorder's scratch files, never to user data.
  `RecipientPatternReview.run` runs when `BackendDatabase` opens a session. The probe set is
  `import_staging_rows.recipient_raw` per `matched_pattern_id`. The migration fixtures were
  re-recorded with `bun scripts/native-migration-fixtures.ts` (`ts-v3` → `ts-v4`). The pattern list
  carries `needs_review: true` only on flagged rows, and the rule builder shows a badge.
- **Verification without a Swift toolchain**: the generators (164), native lint, typecheck,
  `validate-locales`, and node `tests/database` + dbEditor (3,994) pass locally. The Swift build and
  tests run only in CI.

## Phases 3–6 (same PR, after phase 2's backlog is empty)

Per ADR-275 decisions 3–5 and ADR-277:
- **Phase 3**: `ServerSentEvents.swift` → `AsyncThrowingStream` of typed AI-chat events (`ImportUploadsArea.stream` emits typed events; `BackendImportsService.importStream` stops parsing SSE text); `MultipartFormData.swift` → typed upload payload structs; `NativeReportHTMLPrinter` only if PDF parity is byte-for-byte verifiable, else record the blocker.
- **Phase 4**: typed `Destination` enum over `NavigationStack` (superseding ADR for the browser-router decision first); one `Destination ↔ URL` codec for deep links/share links/restore; delete `NodeQueryString` and the per-screen `*Route.swift`/`*URLState.swift` files; `NativeAPIInspector` replaced or deleted.
- **Phase 5**: typed settings model split out of `Shell/NativeRawStateStore.swift` (legacy `backupKeys` mapping stays as the backup-compat codec — old backups must keep restoring); ADR-277 renames of the JS-cored helpers; web-vocabulary sweep in code and docs (`page`, `toast`, `staleTime`, `useQuery`, `shell:route-changed`, `ScreenNotice.__titleSuffix`); lint ratchet.
- **Phase 6**: port `HTTP/JavaScriptRegExp` (JavaScriptCore) to Swift `Regex` with a one-time stored-pattern migration (`recipient_match_patterns` rows re-compiled, behavior-differing rows marked `needs_review`, pattern text never rewritten); drop `JavaScriptCore` from the linked frameworks.

## Verified gotchas

- `WireObject` (was `JSObject`) is `[String: WireValue]`; crossing to the envelope uses `.envelopeValue`. `JSValue` has no `decode` (only `JSONValue`/`TaxValue`); `BelgianTaxArea`/`AnalysisExecutionArea` return `JSValue`, most areas `JSONValue` or `HandlerResult`.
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

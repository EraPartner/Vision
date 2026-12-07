---
title: "ADR-276: Native value primitives — the ported JavaScript runtime leaves the backend"
type: adr
status: accepted
date: 2026-12-08
tags:
  [
    adr,
    architecture,
    swift,
    backend,
    native-app,
    de-website,
    time,
    validation,
    adr-275,
  ]
description: "Accepted on 2026-12-08. Phase 2 of the de-website refactor (ADR-275): the ported JavaScript runtime primitives — JSValue, Zod, JavaScriptJSON, JavaScriptRegExp, the epoch-millisecond time layer bounded by the JS Date range, and Nullable — are replaced by native value primitives. Typed initializers that throw ValidationError and Codable stand where a real JSON wire exists (backup format, import/export files, parity fixtures); a typed Instant/CalendarDay over Date/Calendar/DateComponents replaces the epoch-millisecond model, with serialized epoch-ms kept only at persistence and JSON edges. Supersedes the JS-runtime record of ADR-275 decision 3."
aliases: [adr-276, native value primitives, js runtime removal, typed time]
related_code:
  [
    "apps/native/Sources/VisionBackend/HTTP/JSValue.swift",
    "apps/native/Sources/VisionBackend/HTTP/Zod.swift",
    "apps/native/Sources/VisionBackend/Time/AppTimeZone.swift",
    "apps/native/Sources/VisionNativeCore/API/Types/Nullable.swift",
    "apps/native/Sources/VisionBackend/Areas/",
    "apps/native/parity/",
  ]
---

# ADR-276: Native value primitives — the ported JavaScript runtime leaves the backend

## Status

Accepted on 2026-12-08. It supersedes the record of decision 3 of
[[docs/adr/275-de-website-the-native-app|ADR-275]] — "JSValue, Zod, JavaScriptJSON,
JavaScriptRegExp and Nullable … remain only inside such compatibility codecs until each codec
is rewritten natively" — by executing that rewrite: the JS-compatibility types are deleted from
the backend's computation path and survive only at the byte-contract edges named below.
ADR-275's other decisions (the typed service seam, the demoted generated client, typed
navigation, the typed settings model) stand unchanged; phases 3–5 of ADR-275 land under their
own changes.

## Date

2026-12-08

## Context

After phase 1, every screen reaches the backend through typed services, but the backend still
*computes* like the TypeScript it was ported from:

- Handler cores parse request bodies into `JSValue` (a port of JavaScript's post-`JSON.parse`
  value: every number a `Double`, object keys in JavaScript insertion order) through `Zod`, a
  port of zod 4's schema API. Coercion helpers (`truthy`, `looseSQL`, `parseInt` semantics)
  reproduce JavaScript's implicit conversions on the way into SQL.
- Time is epoch milliseconds bounded by the JavaScript `Date` range (±8.64e15 ms,
  `CalendarDays.dayLimit`); calendar math is `Date.UTC` carry-over arithmetic, and
  "the app timezone" resolves wall-clock fields by hand-rolled UTC offsets
  (`AppTimeZone.parts(atEpochMilliseconds:)`).
- `Nullable<Value>` models JavaScript's `null` vs `undefined` distinction in the generated
  request models.
- `JavaScriptJSON` reproduces `JSON.stringify` byte-for-byte (number formatting, key order)
  because some stored JSON text is compared as text (settings baselines are compared as jsonb
  text); `JavaScriptRegExp` ports JS regular-expression semantics for the CSV import parser
  rules.

These types are the migration scaffolding of ADR-270: they made the Swift backend byte-equal
to the Bun backend it replaced. With the envelope out of the app runtime (ADR-275 phase 1),
nothing outside the parity harness depends on the *shape* of the in-process pipeline — only
on the wire bytes it produces at real edges.

## Decision

1. **Typed cores everywhere in the backend's computation path.** Area cores take Swift values
   in and return Swift values out (structs/enums with branded ids, exact decimals via the
   BigInt port). Dynamic value plumbing (`JSValue`, `JSObject`, `Zod` schemas and the
   JavaScript coercion helpers) is deleted from the cores area by area. Where a handler still
   serves an operation the parity corpus replays, it decodes the request through typed
   initializers that throw `ValidationError` (a missing/ill-typed field reads as a field-path
   message), not through schema objects.
2. **Codable at the real JSON wires.** The backup format, import/export files, the parity
   fixtures and the persisted-JSON columns go through `Codable` (or the remaining explicit
   codecs below). `openapi.yaml` remains the external contract; the parity replay keeps
   running through the generated client and its fixtures, and the harness is adapted — never
   the assertions.
3. **The JavaScript byte-contracts stay in named edge codecs.** Two behaviors are
   load-bearing *bytes*, not shapes: JavaScript's `JSON.stringify` number formatting and key
   order for stored JSON text (settings baselines, stored JSON arrays), and the JS regex
   semantics of the saved CSV parser rules. They live in explicitly named compatibility
   codecs (`JavaScriptJSON`, the parser-rule regex codec) that exist only to serve those
   contracts, and nowhere else. `JSValue` as a general-purpose value type is deleted.
4. **A typed time layer replaces the epoch-millisecond model.** `Instant` (a `Date` wrapper)
   and `CalendarDay` (a `DateComponents`-backed calendar day) over `Date`/`Calendar`/
   `DateComponents` become the backend's time vocabulary; business math happens in
   `CalendarDay`s and zone-aware `Calendar` arithmetic, not in hand-rolled epoch-ms day
   numbers with the JS `Date` range check. Serialized epoch milliseconds and `YYYY-MM-DD`
   text survive only at the persistence and JSON edges. The `lib/dateFormat.ts` parity tests
   stay green unchanged.
5. **`Nullable` is retired from the app runtime.** The PATCH absent/null/value distinction
   stays a property of the generated wire models (the parity corpus demonstrably sends
   explicit `null`s); the generator and the services use Swift optionals everywhere the
   distinction is not exercised, and the remaining explicit-null fields decode through the
   edge codec only.
6. **The JS regex engine is a named compatibility codec, not a port.** Every remaining
   `JavaScriptRegExp` use evaluates *user-authored* patterns — recipient match patterns (the
   rule builder's compile check, the ReDoS guard, the preview's matches, the import's
   `applyPatterns`) and the saved-chart date check — whose semantics are the stored contract
   the TypeScript evaluated in Bun's JavaScriptCore. Porting them to `Regex`/
   `NSRegularExpression` would change matching for already-stored user patterns, so the codec
   is kept and named; it never enters the general request path.
7. **The lint ratchet only tightens.** `scripts/native-lint.ts --update-baseline` runs at the
   end of the migration; rules that pass after an area's rewrite leave the baseline.

## Consequences

- The backend's internal call graph is typed Swift end to end: request decoding produces typed
  values or a `ValidationError` with the field path; computation never allocates dynamic
  values, and responses are built from typed values at the wire edge.
- The parity corpus becomes the only consumer of the generated envelope, and the only place a
  dynamic JSON shape exists at all. Its fixtures do not change; the harness adapts.
- Stored-JSON byte equality (settings baselines) is preserved by the named codecs; a future
  settings-schema migration (phase 5) may retire the jsonb-text comparison itself.
- Time arithmetic gains the full proleptic Gregorian range of `DateComponents` instead of the
  ±100,000,000-day JS `Date` budget; values beyond it previously threw "Invalid Date" and now
  fail only where the persistence edge's epoch-ms column cannot hold them.
- `JavaScriptCore` remains imported only where the parity harness or a named codec needs JS
  semantics; nothing else links it.
- The migration lands area by area on this ADR's branch; each intermediate state keeps the
  corpus, the Swift tests, the generators and the lint ratchet green.

## Related

- [[docs/adr/275-de-website-the-native-app|ADR-275: De-website the native app]]
- [[docs/adr/270-swift-backend-in-process|ADR-270: Swift backend as an in-process library]]
- [[docs/adr/274-swift-language-safety|ADR-274: Maximal Swift language-level safety]]
- [[docs/architecture/native-app|Native app architecture]]
- [[docs/adr/index|All ADRs]]

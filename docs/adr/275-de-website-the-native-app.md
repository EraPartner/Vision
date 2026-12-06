---
title: "ADR-275: De-website the native app — typed services, typed navigation, native edges"
type: adr
status: accepted
date: 2026-12-06
tags:
  [
    adr,
    architecture,
    swift,
    native-app,
    backend,
    openapi,
    navigation,
    adr-270,
    adr-272,
  ]
description: "Accepted on 2026-12-06. Vision Native's modules still talk like the website it was ported from: screens JSON-encode HTTP envelopes in-process, navigation is a browser router, state persists under localStorage keys, and a JavaScript runtime was ported wholesale. This ADR removes the residual web architecture: screens reach typed area services over Swift values with a typed domain error; navigation becomes a typed destination; URL, JSON, SSE, multipart and JS semantics shrink to explicit edge codecs or are deleted. Supersedes ADR-270 decision 2 and the debug HTTP override of ADR-272 decision 2."
aliases: [adr-275, de-website, typed services, typed navigation]
related_code:
  [
    "apps/native/Sources/VisionNativeCore/API/APIClient.swift",
    "apps/native/Sources/VisionBackend/Routing/RoutingAPITransport.swift",
    "apps/native/Sources/VisionNativeCore/Navigation/NativeRoute.swift",
    "apps/native/Sources/VisionNativeCore/Shell/NativeRawStateStore.swift",
    "apps/native/parity/",
    "openapi.yaml",
  ]
---

# ADR-275: De-website the native app — typed services, typed navigation, native edges

## Status

Accepted on 2026-12-06. It supersedes decision 2 of
[[docs/adr/270-swift-backend-in-process|ADR-270]] ("the generated `APIClient` stays the only way
screens reach the backend") and the debug-loopback clause of decision 2 of
[[docs/adr/272-swift-app-drops-bun|ADR-272]] ("only a Debug build pointed at another backend with
`VISION_NATIVE_BACKEND_URL` still sends requests over HTTP"). Everything else in those ADRs —
the in-process Swift backend, the SQLite contracts, the Bun drop, `vision://` share links —
stands unchanged.

## Date

2026-12-06

## Context

The platform of `apps/native` is native: SwiftUI, an in-process Swift backend
(`Sources/VisionBackend`), system SQLite, no Bun and no HTTP listener (ADR-270, ADR-272). But
the architecture *between* modules is the website's architecture, recompiled into Swift:

- Screens call the backend through the generated `APIClient`, JSON-encoding every call into an
  `APIRequest` (method, path, headers, body) and decoding an `APIResponse` (status, envelope) —
  an HTTP exchange between two functions in one process. `APIClientError` carries HTTP status
  codes and gateway-era web error codes, and a retry policy re-issues "requests" to the same
  process. The routing transport still documents a Bun fallback that ADR-272 removed, and a
  Debug-only loopback HTTP override survives with no remaining purpose.
- Navigation is a browser router: routes are `pathname + search` strings with query items,
  percent-encoding and a 2,048-character cap; screens keep UI state in URL text
  (`route.value("settings")`), and per-screen `*Route.swift`/`*URLState.swift` files re-encode
  model state to query strings.
- Shell state persists as the frontend's `localStorage` JSON under the frontend's key names
  (`NativeRawStateStore`), including a `backupKeys` registry pinned to the deleted
  `localStorage-keys.ts`.
- Ported JavaScript runtime primitives remain in `Sources/VisionBackend/HTTP/` — `JSValue`,
  `Zod`, `JavaScriptJSON`, `JavaScriptRegExp`, a port of Node's `querystring.parse`, and an
  epoch-millisecond time layer bounded by the JavaScript `Date` range — plus `Nullable` (JS
  `null` modeling), a Server-Sent Events parser for in-process AI chat streaming, and
  multipart form-data encoding for uploads.
- Doc comments across screens still describe behaviour as ports of React code
  (`useQuery`, `staleTime`, `toast`, "the page shows").

The per-screen typed `Service` protocols (`ExchangeRatesService`, `AccountsService`, …) already
exist and are the refactor seam: the OpenAPI client is their only current implementation.
`openapi.yaml` stays the external contract, and the parity corpus
(`apps/native/parity/`) with its replay tests is the safety net for every step.

## Decision

1. **Screens reach typed area services, not the envelope.** For each existing screen `Service`
   protocol, a native implementation calls the corresponding `VisionBackend` area directly:
   Swift request values in, Swift response values out, and a typed `DomainError` enum
   (`validation`, `notFound`, `conflict`, `internal`) — the only failure cases with in-process
   meaning. Screens never build `APIRequest`/`APIResponse` or JSON. Areas migrate one by one,
   in the ADR-270 inventory order; each migration keeps the area's parity corpus tests passing
   by adapting the harness, never the assertions.
2. **The generated OpenAPI client is demoted to the parity harness and the external-contract
   check.** It stays generated from `openapi.yaml`, and the parity replay keeps running through
   the `APIRequest`/`APIResponse` envelope, but nothing in the app runtime uses it.
3. **The web platform shrinks to explicit edge codecs.** URL parsing, the JSON envelope, SSE
   text framing, multipart bodies and epoch-millisecond timestamps survive only where a real
   wire or file contract exists: deep links and `vision://` share links, the backup format,
   import/export files, the parity fixtures, and serialized persistence edges. `JSValue`,
   `Zod`, `JavaScriptJSON`, `JavaScriptRegExp` and `Nullable` are deleted from the hot path and
   remain only inside such compatibility codecs until each codec is rewritten natively
   (`Codable`, `Regex`, Swift optionals, typed `Instant`/`CalendarDay` over `Date`/`Calendar`).
   In-process AI chat streaming becomes a typed `AsyncThrowingStream` between the backend area
   and the screen model; uploads become typed payload structs.
4. **Navigation is typed end-to-end.** A `Destination` enum with associated values replaces the
   path-and-query router over `NavigationStack`; screen state is typed state, not query text.
   One `Destination ↔ URL` codec serves deep links, share links (Chart Builder's share payload)
   and cross-session restore; `vision.lastRoute` folds into restoring a typed destination.
5. **Shell state becomes a typed settings model** (theme, sidebar, dismissals, onboarding draft,
   chart layouts) with a schema. The legacy `localStorage` key list survives only as the
   backup-format compatibility codec: restoring old backups keeps working, byte-for-byte.
6. **The transition scaffolding goes first.** The Bun-routing fallback, `URLSessionAPITransport`,
   `BackendLocator` with the `VISION_NATIVE_BACKEND_URL` override, `BackendHealth` probing, and
   the HTTP retry/timeout layer are deleted up front; a request no operation serves throws
   "backend unavailable" in every build, Debug included.

## Consequences

- Calls between screen models and backend areas are ordinary Swift calls: no allocation of
  request/response envelopes, no encode/decode round trips, no status-code mapping. Error
  handling loses retry and gateway taxonomies that had no in-process meaning.
- The Debug build can no longer be pointed at a foreign backend; every build runs the
  in-process backend only. Cross-backend debugging uses the parity harness and the Demo seed.
- The parity corpus, its replay tests, the generated client and `openapi.yaml` remain the
  external contract and the regression net for the whole migration; they outlive the envelope's
  removal from the app.
- Navigation and URL state stop being load-bearing for correctness inside a session; the edge
  codec is the only place percent-encoding and length budgets matter.
- Old backups and legacy `localStorage`-format state keep restoring through the compatibility
  codecs until a later ADR retires them.
- Vocabulary cleanup: doc comments describe native behaviour, not the React code it was ported
  from; the lint ratchet baseline shrinks as rules come to pass.
- Work lands in focused phases, one pull request per phase or area: (0) dead scaffolding,
  (1) the typed service seam, (2) the JS runtime primitives, (3) streaming/uploads/printing,
  (4) typed navigation, (5) typed shell state and vocabulary. Every PR keeps the corpus replay,
  the Swift tests, the generators and the lint ratchet green.

## Related

- [[docs/adr/270-swift-backend-in-process|ADR-270: Swift backend as an in-process library]]
- [[docs/adr/272-swift-app-drops-bun|ADR-272: The Swift app drops Bun]]
- [[docs/adr/252-swift-type-strictness|ADR-252: Swift type strictness]]
- [[docs/adr/274-swift-language-safety|ADR-274: Maximal Swift language-level safety]]
- [[docs/architecture/native-app|Native app architecture]]
- [[docs/adr/index|All ADRs]]

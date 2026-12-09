---
title: "ADR-278: Typed destination navigation over NavigationStack"
type: adr
status: accepted
date: 2026-12-08
tags:
  [
    adr,
    architecture,
    swift,
    native-app,
    de-website,
    navigation,
    deep-links,
    admin,
    adr-275,
  ]
description: "Accepted on 2026-12-08. Phase 4 of the de-website refactor (ADR-275 decision 4). The native app's path-and-query router is replaced by a typed Destination enum. A sidebar section is the root of a NavigationStack in the split view's detail column, drill-downs push onto it, and a typed section history on top keeps Back and Forward across sections. Screen state is typed state, not query text. One Destination↔URL codec serves vision:// links, Chart Builder share links and last-route restore: it decodes every URL form the app has written, and it writes one canonical spelling. The admin API Inspector, a web-devtools port of HTTP request logging, is replaced by a typed log of in-process service calls. Node's querystring port becomes a natively named wire-query codec. Supersedes the route-authority record of ADR-209/ADR-211 as carried in the native architecture doc."
aliases: [adr-278, typed destination, destination navigation, phase 4]
related_code:
  [
    "apps/native/Sources/VisionNativeCore/Navigation/",
    "apps/native/Sources/VisionNativeUI/ShellRootView.swift",
    "apps/native/Sources/VisionNativeCore/API/ServiceCallLog.swift",
    "apps/native/Sources/VisionBackend/Services/BackendDatabaseService.swift",
    "apps/native/Sources/VisionBackend/Routing/RoutingAPITransport.swift",
  ]
---

# ADR-278: Typed destination navigation over NavigationStack

## Status

Accepted on 2026-12-08 by the owner. It executes
[[docs/adr/275-de-website-the-native-app|ADR-275]] decision 4 (phase 4) and records the choices
that decision left open. It supersedes the route-authority design (`NativeRoute`,
`NativeNavigationLocation`, raw-query preservation) that
[[docs/adr/209-vision-native-staged-web-retirement|ADR-209]] staged,
[[docs/adr/211-vision-native-without-web-content|ADR-211]] made the only authority, and
`docs/architecture/native-app.md` still describes. ADR-209 and ADR-211 are already superseded
for other reasons; this ADR retires what survived of their route design.

## Date

2026-12-08

## Context

Navigation in Vision Native is still the web app's router. A location is a `pathname + search`
string (`NativeRoute`), parsed with `URLSearchParams` rules and capped at 2,048 characters
(32,768 for Chart Builder). `NativeNavigationLocation` keeps the raw query spelling, so that
serializing a route never rewrites a saved link. Screens read UI state from query text
(`route.value("settings")`, `"tab"`, `"range"`, `"period"`, `"year"`, filters). Per-screen
`*Route.swift` and `*URLState.swift` files encode model state back into query items. The shell is a
`NavigationSplitView`: its detail column switches on the route's path, and a browser-style
`NativeNavigationHistory` gives Back and Forward (⌘[ and ⌘]) across every visited location.

`NativeScreen` already enumerates the native screens with typed associated values
(`accountDetail(id:)`, `importReview(batchId:)`). A generated `NativeRoute.Destination` already
names the sidebar pages by path. The web part is everything else: the string router, query-text
screen state, the raw-spelling layer, and URL encoding inside the session.

Two smaller web-era pieces remain:

- **The admin API Inspector.** `NativeAPIInspector` and its overlay port `apiEventBus.ts`: they log
  the generated client's HTTP-shaped requests. Phases 1–3 moved most screens onto in-process
  native services the inspector never sees, so it shows a shrinking and misleading fraction of
  the app's work.
- **`NodeQueryString`.** A port of Node's `querystring.parse`. The in-process router uses it to
  read the generated client's query strings, and the parity corpus pins its behaviour.

## Decision

1. **A typed `Destination` replaces the router.**
   - **The enum.** `Destination` names every place the app can show, with typed associated values for the
     screen's own state: ids, tabs, ranges, periods, years, filters, the Chart Builder layout. It
     contains no URL text and no query items.
   - **Screen input.** Screens take their typed state as input, and they report state changes as a new
     `Destination` value. `NativeRoute`, `route.value(_:)`, `replaceQuery`, and the per-screen
     `*Route.swift` and `*URLState.swift` encoders are deleted.
   - **Overlays.** Overlays (Settings section, shortcuts, palette, reports) are typed shell presentation
     state, not destination query parameters.

2. **`NavigationStack` inside the split view.**
   - **Layout.** The sidebar selects a section destination. The detail column is a `NavigationStack`
     whose root is that section and whose path holds typed drill-down destinations: account detail,
     the two import reviews, and the table editor.
   - **Back.** The stack's own back pops a drill-down.
   - **Section history.** A small typed section history sits on top, as in Finder and System
     Settings. It is a list of visited destinations with a cursor. ⌘[ pops a drill-down if there
     is one, else returns to the previous destination. ⌘] re-applies a destination that Back
     undid.
   - **Unchanged behaviour.** Leave guards, admin gating and legacy redirects keep their behaviour and
     move onto `Destination`.
   - **Departures from today.** The detail column is now a stack rather than a path switch. There is
     no URL inside the session.

3. **One `Destination ↔ URL` codec.**
   - **Scope.** The codec is the only place that knows paths, query names, percent-encoding and
     length budgets. It serves `vision://open` links, Chart Builder share links and the
     cross-session restore of the last destination (`vision.lastRoute`).
   - **Decoding.** It decodes every URL form the app has written: today's spellings, legacy
     redirects, case-insensitive paths, trailing slashes, `+` as space, and repeated parameters.
     Old links and saved last routes open the same screen with the same state.
   - **Encoding.** It writes one canonical spelling. A re-encoded link may differ in spelling from
     the one that was decoded, but never in meaning.
   - **Tests.** Codec tests pin the old forms and the canonical encoding. The raw-spelling layer
     (`NativeNavigationLocation`) is deleted.

4. **A typed service-call log replaces the API Inspector.**
   - **What it records.** Each native screen-service call (service, operation, start, duration,
     outcome, typed error kind) is recorded in a bounded in-memory log. It records in every mode,
     because the topbar's refresh cue reads it, as it read the inspector; only the overlay is
     admin-only.
   - **Where.** The backend services' duplicated private `call` helpers fold into one shared helper,
     which is the single instrumentation point.
   - **Remaining client operations.** Operations that still go through the generated client are
     recorded in the same log, by operation id.
   - **No sensitive data.** The log never records arguments, results or financial values, matching
     the inspector's rule of no headers and no bodies.
   - **UI.** The admin overlay shows the log in place of the request table. Query Metrics stays.

5. **`NodeQueryString` becomes a natively named wire-query codec.** Its behaviour is unchanged
   and still pinned by the parity tests: `&` pairs, first `=`, `+` as space, UTF-8 escapes with
   U+FFFD, malformed escapes kept, at most 1,000 pairs. It is documented by what it does, not by
   the Node function it was ported from, as ADR-277 does for the other corpus codecs.

## Consequences

- **No URLs inside a session.** Percent-encoding, query spelling and the length caps matter only
  at the codec. A screen's state is checked by the compiler, not parsed from text on every
  `load`.
- **Re-encoded link spelling.** A restored or re-shared link may be spelled differently from the
  link it came from. Anything that compares link text exactly would see a difference; no such
  consumer is known. Link meaning is pinned by tests.
- **User-visible changes:**
  - The detail column becomes a `NavigationStack`, so drill-downs get the stack's native back
    affordance.
  - Back and Forward across sections behave as before.
  - The admin API Inspector's request table is replaced by the service-call log.
- **Large refactor.** About 90 files reference `NativeRoute` today. The work lands on the phase 4
  branch in reviewable steps: core types and codec, shell and history, screens in batches,
  deletions, the log. Each push must pass the Swift CI jobs.
- **Contracts unchanged.** The parity corpus, `openapi.yaml` and the generated client are
  unchanged. The wire-query codec keeps the corpus replay byte-identical.

## Related

- [[docs/adr/275-de-website-the-native-app|ADR-275: De-website the native app]]
- [[docs/adr/277-swift-native-engines-and-vocabulary|ADR-277: Swift-native engines and vocabulary]]
- [[docs/adr/211-vision-native-without-web-content|ADR-211: Finish phase 4 without web content]]
- [[docs/adr/209-vision-native-staged-web-retirement|ADR-209: Stage native route authority before web retirement]]
- [[docs/architecture/native-app|Native app architecture]]
- [[docs/adr/index|All ADRs]]

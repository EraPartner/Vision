---
title: "ADR-298: One error for the screens"
type: adr
status: accepted
date: 2026-12-24
tags: [adr, swift, architecture, errors, imports]
description: Every screen of the Swift app holds a DomainError and shows its own text. A failed write changed nothing, so the "outcome uncertain" states are gone and the user can simply try again.
related_code: ["apps/native/Sources/VisionNativeCore/API/DomainError.swift", "apps/native/Sources/VisionBackend/Services/ImportRunPanels.swift", "apps/native/Sources/VisionNativeCore/Settings/NativeSettingsService.swift", "apps/native/Sources/VisionNativeCore/Screens/PortfolioImport/PortfolioImportSessionModel.swift"]
---

# ADR-298 · One error for the screens

## Status

Accepted. Swift app only. Extends
[[docs/adr/275-de-website-the-native-app|ADR-275]] (typed failures) and
[[docs/adr/286-one-path-through-the-native-backend|ADR-286]] (error mapping and the log).

## Context

The services throw `DomainError`. The screens still held `APIError`, the error type of the request
client: "network", "client", "server", "contract". Each screen model turned one into the other, and
eight models had their own copy of a function that turned the result into text. An architecture review on 2026-12-23 found what
this cost:

- A message the backend had written for the user was often replaced by a general text about servers and
  connections, which this app does not have.
- An answer that Vision's own code should have made impossible ("contract") was shown, but not logged.
- Five models kept an "outcome uncertain" state for a request that might have been carried out although its
  answer was lost. They stopped the user from trying again until a check had run. In one process a
  call that throws has rolled its transaction back, so the state described something that cannot
  happen, and its text asked the user to look for a problem that was not there.

## Decision

1. **A screen holds `DomainError?`.** What it shows is `error.localizedDescription`, everywhere. There
   is no function per screen that turns an error into text.
2. **The case says who the text is for.** `validation`, `notFound`, `conflict` and `unavailable` carry
   a text for the user. `internal` carries a diagnostic for the log, and the screen shows one general
   text that points to the log.
3. **A diagnostic is logged where it is made.** `DomainError.defect(_:)` writes to the log and returns
   `internal`. `DomainError.wrapping(_:)` turns any other error into a `DomainError`: one with its own
   text keeps it, one without is a defect.
4. **A failed write changed nothing.** The user can try again at once. This relies on one user action
   being one transaction ([[docs/adr/296-screens-follow-the-database|ADR-296]]).
5. **An import reports while it runs.** The transaction import and the portfolio import share
   `ImportRunPanels`, and their failures take the same path as those of any other service call. The
   portfolio import used to send all its progress at the end. The transaction import used to say
   "Import failed" for an unexpected failure without writing it to the log.

## Consequences

- `APIError` belongs to `APIClient` alone and leaves with it.
- A failed save of a setting no longer blocks the next save of the same setting. The next one is
  compared with the last value that was really stored, so a change made elsewhere is still refused.
- The backend writes its texts in English, also in a Dutch interface. This was true before for most
  refusals; it is now true for a few texts that used to have a general Dutch version. The texts that
  the interface itself writes stay translated.
- A few refusals that used to read "The server returned something unexpected" now say what is wrong,
  for example a name that is missing or an SQL parameter that is not valid JSON.

## Rejected alternatives

- **A key per backend message, so that every message can be translated.** The backend has several
  hundred texts and many hold values. This is possible later, per area, without a new error type.
- **A separate error type per area.** The screens would again need a function per area to show it.
- **Keeping the uncertain states for safety.** They hid real failures behind a text about lost
  answers, and each one was a second path through the screen that only tests ever took.

## Related

- [[docs/adr/275-de-website-the-native-app|ADR-275]] (typed services)
- [[docs/adr/286-one-path-through-the-native-backend|ADR-286]] (error mapping and the log)
- [[docs/adr/289-the-app-has-no-request-client|ADR-289]] (no request client)
- [[docs/architecture/native-app|Vision Native App Architecture]]

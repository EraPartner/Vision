---
title: "ADR-286: One path through the native backend"
type: adr
status: accepted
date: 2026-12-23
tags: [adr, swift, architecture, privacy, error-handling, concurrency]
description: Network privacy, shared services, error mapping, logging and the restore fence belong to the path every area uses, not to each area.
related_code: ["apps/native/Sources/VisionBackend/HTTP/ProviderNetwork.swift", "apps/native/Sources/VisionBackend/Services/AppBackend.swift", "apps/native/Sources/VisionBackend/Services/BackendDatabaseService.swift", "apps/native/Sources/VisionBackend/Database/DatabaseEpoch.swift", "apps/native/Sources/VisionBackend/Database/ProviderHealth.swift", "apps/native/Sources/VisionBackend/Startup/BackgroundWork.swift", "apps/native/Sources/VisionNativeCore/Runtime/DiagnosticLog.swift", "apps/native/Tools/Sources/VisionNativeTools/Lint/LintRules.swift"]
---

# ADR-286 · One path through the native backend

## Status

Accepted. Swift app only.

## Context

The port moved the backend area by area. Each area had to add for itself what every area needs: the
privacy gate of [[docs/adr/271-privacy-settings-network-policy|ADR-271]], a shared copy of a stateful
service, the mapping of errors to `DomainError`, a log line, and protection against a restore that
replaces the database file. An architecture review on 2026-12-22 found that the areas which forgot
one of these had bugs, and that nothing showed them:

- Market lookup, portfolio quotes and research requests ignored offline mode and the market-data
  switch, because their fetchers were built without the gate.
- The screens and the AI tools each had their own provider key service, quota counters and caches.
- The launch price refresh had failed on every start since it was ported. The error was dropped.
- A request that waited for a provider during a restore wrote its result into the restored file.

## Decision

1. **One way out to the network.** `ProviderNetwork` keeps the plain fetcher private and hands out
   only fetchers that ask the privacy settings before every request. The shell's own downloads (update
   check, logos, news images) use `NetworkAccess.data(for:)`. The strict lint rule `raw-url-session`
   rejects `URLSession` anywhere else.
2. **One service graph.** `InProcessBackend.AppDependencies` builds every backend service once per
   connection. Envelope routes, native screen services, AI tools and background work take them from
   there.
3. **One service boundary.** Every public operation of a native service
   ([[docs/adr/275-de-website-the-native-app|ADR-275]]) goes through `call`, `read` or `perform` of
   `BackendDatabaseService`. It records the call
   ([[docs/adr/278-typed-destination-navigation|ADR-278]]), refuses it after a restore, and returns only
   errors that have a text for the user. `ServiceFailure.visible` maps the rest to
   `DomainError.internal` and writes the original to the log. `DomainError.unavailable` is new: the
   request is fine, but a privacy setting, the disk or a busy database prevents it.
4. **One log for hidden failures.** `DiagnosticLog` writes to `main.log`. It records the origin, the
   error type and its text, without the query of an address, which can hold an API key. The strict lint
   rule `console-output` rejects `print`, `fputs` and `NSLog` in the app.
5. **Work belongs to one database file.** `DatabaseEpoch` names the connection and the identity of the
   file behind it. Work pinned to an epoch, and every task it starts, gets a `CancellationError` once
   a restore put another file in place. `BackgroundWork` (the warmup, the monitors and the resumed AI
   investigations) starts again on the new file.
6. **One record of a provider.** `ProviderHealth.record` is the only writer of `provider_health`. A
   request that the privacy settings refused is not a success and not a failure of the provider.
   `ResearchStack.ask` is the only call path to a research provider: it checks the quota, asks, and
   records the outcome. A refused request costs no quota.

## Consequences

- A new area gets these properties by using the shared types. Leaving them out needs a visible
  exception: a `lint:allow` comment with a reason, or a service that does not conform to
  `BackendDatabaseService`.
- With offline mode on, or market data off, the portfolio quotes and research screens say so. They
  used to load over the network.
- A provider's record in Administration now shows failures that it used to report as successes.
- The epoch compares file identities, so a restore that is rolled back keeps the running screens
  valid.
- A test builds the services through `AppDependencies` with a fake fetcher, which also runs the gate.
  There is no second construction path for tests.
- The privacy policy is read from the database for every request. That is one indexed read, small
  beside a network request.

## Rejected alternatives

- **A policy check in every client.** That is what failed: a new client compiles without it.
- **A dependency-injection library.** One struct with an initializer covers one process and one
  database.
- **Restarting the app after a restore.** It would remove the need for an epoch, but the restore flow
  reopens the database in place and puts the previous file back when the switch fails.

## Related

- [[docs/adr/271-privacy-settings-network-policy|ADR-271]] (what may leave the Mac)
- [[docs/adr/272-swift-app-drops-bun|ADR-272]] (one process)
- [[docs/adr/274-swift-language-safety|ADR-274]] (the native lint)
- [[docs/adr/275-de-website-the-native-app|ADR-275]] (native services)
- [[docs/architecture/native-app|Vision Native App Architecture]]

---
title: "ADR-289: The app has no request client"
type: adr
status: accepted
date: 2026-12-24
tags: [adr, swift, architecture, services, admin, ai-chat]
description: The running Swift app calls its backend through typed services only. The admin page that listed HTTP endpoints lists backend operations, and an investigation runs beside the screen that started it.
related_code: ["apps/native/Sources/VisionBackend/Services/AppBackend.swift", "apps/native/Sources/VisionBackend/Services/BackendAdminService.swift", "apps/native/Sources/VisionBackend/Services/OperationMetrics.swift", "apps/native/Sources/VisionBackend/Services/BackendAIInvestigationService.swift", "apps/native/Sources/VisionBackend/AI/Chat/AiInvestigationRuns.swift", "apps/native/Sources/VisionNativeCore/Shell/BackupSettings.swift", "apps/native/VisionNative/ShellController.swift"]
---

# ADR-289 · The app has no request client

## Status

Accepted. Swift app only. Completes decision 2 of
[[docs/adr/275-de-website-the-native-app|ADR-275]].

## Context

ADR-275 decided on 2026-12-06 that nothing in the running app uses the generated client. An
architecture review on 2026-12-23 found five parts that still did: AI chat and investigations, the
shared pickers and the command palette, the tax overview of the reports, the portfolio import, and
the admin pages. The shell also kept a second settings writer for its own backup settings. Each of
them turned Swift values into a request and back within one process. Calls on that path also skipped
what [[docs/adr/286-one-path-through-the-native-backend|ADR-286]] gives every service.

Two defects came from that path:

- The request that started an investigation answered only when the investigation had ended. The screen
  could not show its steps, and its Cancel button had no job to cancel.
- The Endpoints page listed the HTTP routes of a web server the app does not have. Most screens call
  services, so nearly every route showed no requests. The error rate was shown 100 times too high: the
  backend stored a percentage and the page multiplied it by 100 again.

## Decision

1. **Every screen gets a service.** `AppBackend.connected` builds all of them from one
   `AppDependencies`. `ShellController` owns no client, no transport and no fence for one. The restore
   fence of the services is `DatabaseEpoch` (ADR-286).
2. **One writer for settings.** The shell's own settings go through `NativeSettingsPersistence`, like
   the Settings screen. `SettingsWriter` and its transport are gone.
3. **The page about endpoints is about operations.** `OperationMetrics` counts each service operation
   where `BackendDatabaseService` already records it: calls, failures and duration in one-minute
   buckets over 15 minutes. It keeps no arguments and no results. A cancelled call is not counted. The
   page keeps its address (`/admin/endpoints`), so a stored last page and shared links keep working.
4. **An investigation belongs to the backend, not to the call that starts it.** Create and resume
   answer at once and the screen reads the job. In return every run must leave its job in a state in
   which the screen stops reading: completed, partial, failed, cancelled or waiting for the user.

## Consequences

- The operations `adminMetricsRequests` and `adminListEndpoints` have no Swift handler. They stay in
  `openapi.yaml` for the TypeScript backend.
- `APIClient`, `RoutingAPITransport` and `InProcessBackend.live` have no caller in the running app. The
  parity replay needs the envelope, and about 40 test files still send through the client. Removing
  them is separate work. Until then the frozen print shells use a client without a backend, which
  answers every call with "unavailable".
- A new screen cannot fall back on the client: the shell has none to give.

## Rejected alternatives

- **Counting operations by their OpenAPI id.** Many service operations have no counterpart in
  `openapi.yaml`, and one screen load can be one operation where the web app sent five requests.
- **Removing the page.** It answers a question that remains useful: which part of the app fails or is
  slow.
- **Keeping the investigation in the call and streaming its steps.** The job would end with the
  screen. A job in the database survives closing the screen and a restart.

## Related

- [[docs/adr/275-de-website-the-native-app|ADR-275]] (typed services)
- [[docs/adr/286-one-path-through-the-native-backend|ADR-286]] (what every service operation gets)
- [[docs/adr/287-screens-follow-the-database|ADR-287]] (how screens learn about writes)
- [[docs/features/admin-observability|Admin Observability Dashboard]]
- [[docs/architecture/native-app|Vision Native App Architecture]]

---
title: "ADR-272: The Swift app drops Bun; the TypeScript backend is deprecated"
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
    sqlite,
    packaging,
    electron,
    deprecation,
    adr-263,
    adr-269,
    adr-270,
  ]
description: "Accepted on 2026-12-06 by Tor (P29 of the Swift backend port, ADR-270 phase 6f). The Swift app serves every operation it calls in-process, runs the migrations and the database-file operations itself, and ships no Bun, compiled backend, Bun tools or frontend build. Electron keeps the TypeScript backend. The TypeScript backend and the Electron app are deprecated: no new features, only security and data-safety fixes, removal in a later ADR. New behaviour is Swift-only."
aliases: [adr-272, drop bun, swift switch, typescript backend deprecated]
related_code:
  [
    "apps/native/Sources/VisionBackend/Routing/RoutingAPITransport.swift",
    "apps/native/Sources/VisionBackend/Persistence/DatabaseFile.swift",
    "apps/native/Sources/VisionNativeCore/Runtime/NativeRuntime.swift",
    "apps/native/Sources/VisionNativeCore/Runtime/RuntimePayload.swift",
    "apps/native/Sources/VisionNativeCore/Navigation/NativeDeepLink.swift",
    "apps/native/VisionNative/ShellController.swift",
    "packaging/electron/scripts/prepare-native-runtime.ts",
    "install-native.sh",
  ]
---

# ADR-272: The Swift app drops Bun; the TypeScript backend is deprecated

## Status

Accepted on 2026-12-06 by Tor, for P29 of the Swift backend port (the last step of decision 6 of
[[docs/adr/270-swift-backend-in-process|ADR-270]]). His decision cards chose: port the remaining
pieces, wire them and drop Bun; prove the migrator by ledger equality with the TypeScript runner;
Electron keeps the TypeScript backend, now deprecated; new behaviour lands in Swift only, with the
TypeScript code frozen except for fixes. Tor's sign-off on his Mac is the last P29 item and is
tracked in [[docs/guides/swift-backend-port-handoff]], not here.

## Date

2026-12-06

## Context

Under ADR-270 the Swift app sent each ported operation to an in-process Swift handler and the rest
to a bundled Bun backend over loopback HTTP. Bun also ran the boot migration and the database tool
`tools/db-file.js` (verify, snapshot, create) that backups, restore and Demo seeding use.

By P29 every operation the generated client and the app's hand-written requests call is ported,
including the portfolio import probe and the report documents. What remained on Bun was the
migration runner, the database-file operations, the background jobs the Bun entry point started
after it listened, and the shell's own loopback calls (settings, the health watchdog, the Chart
Builder share origin).

## Decision

1. **The Swift app runs no Bun.** `NativeRuntime.start` runs the migrations in-process (the same
   `db/migrations`, ledger and checksums, with the verified pre-migration copy), and the
   database-file operations run in-process through `DatabaseFile`. The background work of the Bun
   entry point (warmup, analysis monitor scheduler, resume of recoverable AI investigations) starts
   in the app; the launch waits only for the materialized views to settle.
2. **No loopback HTTP.** The API client's fallback for an unported or unmatched request is
   `UnavailableAPITransport` (no backend), the settings calls go through the in-process transport,
   and the health watchdog is removed. Only a Debug build pointed at another backend with
   `VISION_NATIVE_BACKEND_URL` still sends requests over HTTP. The base URL keeps the persisted
   port so the origin stays stable, but nothing listens on it.
3. **Upgrades stop a leftover Bun backend.** If a process recorded by an older version still runs
   the payload's `vision-backend`, the runtime stops it before the migration; a PID that belongs
   to another program is never signalled.
4. **The payload.** `prepare-native-runtime.ts` gets a payload kind. `electron` (the default) is
   unchanged. `swift` (`VISION_NATIVE_PAYLOAD_KIND=swift`, used by `install-native.sh`) holds
   `db/` and, on macOS, `vision-apple-ai`: no Bun, no compiled `vision-backend`, no `tools/` and
   no `dist/`. The Demo seed is still built with the TypeScript database tool, from a temporary
   Electron-kind payload with the same migrations that is not installed.
5. **Share links.** Chart Builder copies `vision://open/<route>` (`vision-demo://` in the Demo)
   instead of a `http://localhost:<port>` address. The app registers the scheme and opens the
   route through the Go menu's navigation path, so a screen's unsaved-changes guard can hold it.
6. **Keep services after quit** is hidden in the Swift app's Settings: nothing runs after quit.
   The stored `keepServicesOnQuit` value is left as it is.
7. **Deprecation.** The TypeScript backend (`apps/node-backend`) and the Electron app
   (`packaging/electron`) are deprecated. They take no new features, only security and
   data-safety fixes, and a later ADR removes them. New behaviour is implemented in Swift only.
   No TypeScript code is deleted by this ADR; the TypeScript backend remains the parity reference
   for the recorded corpora.

## Consequences

- Persistence contracts are unchanged: the SQLite file and minimum version, the storage types,
  the migration ledger, the backup format and the database directory layout. Both apps can open
  the same file.
- The Swift app's bundle loses the compiled backend and the frontend build. Building the Demo
  seed still needs Bun on the build machine.
- A request no ported operation serves fails as "backend unavailable" instead of reaching Bun.
  The generated client calls none; `RoutingTests` keeps the routing complete.
- Electron's health watchdog and maintenance hooks stay in Electron. The Swift backup service
  keeps its maintenance hooks as seams and the app passes none.
- Electron and the Swift app now differ by design for new features. Documentation marks the
  TypeScript backend and Electron as deprecated wherever it describes them as the product.

## Related

- [[docs/adr/270-swift-backend-in-process|ADR-270]]: the in-process Swift backend this completes.
- [[docs/adr/269-restart-swift-port|ADR-269]]: the Swift port.
- [[docs/adr/263-sqlite-replaces-postgresql|ADR-263]]: the SQLite file both backends open.
- [[docs/guides/swift-backend-port-handoff]]: P29.
- [[docs/adr/index|All ADRs]]

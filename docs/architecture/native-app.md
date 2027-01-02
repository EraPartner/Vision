---
title: Vision Native App Architecture
type: architecture-doc
status: active
date: 2027-01-02
updated: 2027-01-02
tags:
  [
    architecture,
    swift,
    swiftui,
    macos,
    native-app,
    xcodegen,
    ci,
    packaging,
    sqlite,
    runtime,
    menus,
    backup,
    keychain,
    demo,
    adr-204,
    adr-205,
    phase-2,
    openapi,
    design-tokens,
    string-catalog,
    navigation,
  ]
description: "Vision Native is the Swift macOS app under apps/native/, restarted by ADR-269 (first revived by ADR-249) and native-only (no web view). Covers the directory layout, the runtime supervisor that starts the backend over its own SQLite database on synthetic Demo data, payload discovery, the shell (window, launch state, menus, dock and vibrancy, page zoom), backup and restore (bundle format, Keychain passphrase, restore allow-list, pre-migration and quit-time backup), the standard and Demo variants of one build, the Debug-only backend override, the generated OpenAPI client, design tokens, String Catalog and sidebar registry, the native navigation shell and screens, the Swift ports of analysis interchange and research presentation, reports printed from server HTML, the CI swift job, and install-native.sh."
aliases: [vision native, native app, swift app]
---

# Vision Native App Architecture

> [!note] Since [[docs/adr/287-archive-the-javascript-code|ADR-287]] (2026-12-23) this is the only app in the repository. The TypeScript, React and Electron code that passages below refer to is archived in Git history, and the backend is Swift code in the app's process ([[docs/adr/272-swift-app-drops-bun|ADR-272]]).

> [!note] Since [[docs/adr/280-swift-app-free-of-javascript|ADR-280]] (2026-12-09) building, running, testing and maintaining the Swift app needs no Bun, Node, JavaScript or TypeScript. The Demo seed is generated in-process, the former code generators and parity recorders are deleted (their outputs are hand-maintained sources and frozen fixtures), and the lint and data tools are Swift executables in `apps/native/Tools`. Older passages below that mention a generator, a recorder or a bundled seed describe the history.

> [!warning] Restarted on 2026-11-05 by [[docs/adr/269-restart-swift-port|ADR-269]] from `7334283`. The runtime, backup and restore sections describe the SQLite runtime ([[docs/adr/263-sqlite-replaces-postgresql|ADR-263]], catch-up phase 1). The screen sections still describe the TypeScript app of 2026-10-26 and are updated as the later catch-up phases land.

> [!warning] Restored on 2026-10-25 by [[docs/adr/249-revive-swift-app|ADR-249]] and caught up to the TypeScript app. The app is native-only: there is no `WKWebView` shell, JavaScript bridge, audit anchor or Alembic runtime. Phase headings below name the order in which screens were ported; they are not a status. [[docs/adr/204-vision-native-swift-app-target|ADR-204]] and its phase ADRs stay historical.

> [!abstract] Overview
> Vision Native is a separate Swift app, bundle identifier `com.vaultvoyager.vision-native` (and
> `com.vaultvoyager.vision-native-demo` for the Demo variant), that mirrors the
> [[docs/architecture/electron|Electron shell]] with SwiftUI screens
> ([[docs/adr/204-vision-native-swift-app-target|ADR-204]], revived by
> [[docs/adr/249-revive-swift-app|ADR-249]]). It runs the same TypeScript backend over its own
> SQLite database file on synthetic Demo data; every route is a native screen, and the React
> frontend is not loaded. Nothing uses WebKit: reports are drawn by the app
> (see [[docs/architecture/native-app#Shell overlays and reports (phase 3p)|reports]]).
> The Electron app it was ported from is archived
> ([[docs/adr/287-archive-the-javascript-code|ADR-287]]). The phase 1 hand-over is recorded in
> [[docs/adr/205-vision-native-hand-over|ADR-205]], and
> [[docs/reference/native-parity/phase-1-exit|the phase 1 exit checklist]] maps shell and settings
> actions to their Swift code. The TypeScript backend keeps the financial calculations,
> restricted execution and import writers; Swift draws the results and ports only the pure
> presentation helpers the server no longer offers (analysis interchange, research presentation).
> The Swift code is built and tested by the
> [[docs/architecture/native-app#CI|CI swift job]].

## Layout

| Path                                               | Purpose                                                                                                                                                                                                |
| -------------------------------------------------- | ------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------ |
| `apps/native/project.yml`                          | XcodeGen spec: project `VisionNative`, macOS app target "Vision Native", macOS 26.0                                                                                                                    |
| `apps/native/Config/Signing.xcconfig`              | `DEVELOPMENT_TEAM` from `VISION_NATIVE_TEAM_ID`, optional gitignored `Local.xcconfig`                                                                                                                  |
| `apps/native/VisionNative/`                        | AppKit entry point, window, menus, `ShellController` (native shell host) and the SwiftUI launch state                                                                                                  |
| `apps/native/Package.swift`                        | SwiftPM package (Swift 6), libraries `VisionNativeCore`, `VisionNativeUI` and `VisionBackend`, no deps                                                                                                 |
| `apps/native/Sources/VisionNativeCore/`            | Non-UI logic (runtime, health, API, screens), testable without the Xcode UI                                                                                                                            |
| `apps/native/Sources/VisionNativeCore/API/`        | The hand-maintained OpenAPI models and operations (ADR-280), `DomainError` and the call log. The client that sends them is test support, `apps/native/Tests/VisionNativeTestSupport/` ([[docs/adr/289-the-app-has-no-request-client\|ADR-289]])  |
| `apps/native/Sources/VisionNativeCore/Design/`     | Design tokens (hand-maintained), `GlassMaterialSpec` and `ThemeSelection` (variant and appearance)                                                                                                             |
| `apps/native/Sources/VisionNativeCore/Navigation/` | Sidebar registry (hand-maintained), routes, shortcuts and the `NativeShellModel` (phase 2)                                                                                                                     |
| `apps/native/Sources/VisionNativeCore/Screens/`    | View models of native screens (Exchange rates, Admin, Planned, Imports, Transactions, Owes, Accounts, Categories, Recipients, Home/Insights, Tax, Portfolio/wealth tools, Analysis/Monitors, Research) |
| `apps/native/Sources/VisionNativeUI/`              | SwiftUI shell, native screens and the hand-maintained `Resources/Strings/<language>.json` (phase 2)                                                                                                          |
| `apps/native/Sources/VisionBackend/`               | In-process Swift backend (ADR-270): SQLite connection, SQL functions, ledger check, routing, envelope, ported areas                                                                                    |
| `apps/native/Sources/VisionNativeCore/Runtime/`    | Runtime supervisor, backend lifecycle, SQLite database tool and switch, the in-process Demo seed generator (`DemoSeedGenerator`), seams                                                                                                            |
| `apps/native/Sources/VisionNativeCore/Shell/`      | Shell logic without AppKit: menu model, window frame, appearance, raw-state store, notices, settings sync                                                                                              |
| `apps/native/Sources/VisionNativeCore/Backup/`     | Backup bundles, encryption, restore, the quiescent snapshot and `BackupService`                                                                                                                        |
| `apps/native/Tests/VisionNativeCoreTests/`         | Swift Testing tests and fixtures (Electron backup bundle)                                                                                                                                              |
| `apps/native/Tests/VisionNativeUITests/`           | String Catalog completeness (EN and NL) and SwiftUI layout tests                                                                                                                                       |
| `apps/native/Tools/`                               | Separate SwiftPM package of the Swift executables `vision-native-lint` and `vision-native-data` (ADR-280)                                        |
| `install-native.sh`                                | Local Release build and install, by default to `/Applications/Vision Native Demo.app`                                                                                                                  |

The generated `apps/native/VisionNative.xcodeproj`, its `Info.plist`, `apps/native/build/` and
the SwiftPM state are gitignored. The app target uses Swift 6 with complete strict concurrency,
automatic signing, the hardened runtime and no App Sandbox, because the app reads the backup folder and
runs Ollama and the Apple AI helper outside a container. App Transport Security allows only local networking
(`NSAllowsLocalNetworking`).

XcodeGen stays the project-file tool: ADR-204 decision 3 made it the default and the owner has not
objected. The macOS deployment target (`project.yml` and `Package.swift`) and the CI swift job runner label
(`macos-26`) are pinned together and are raised together when GitHub's runner image moves.

## Runtime supervision

Vision Native starts, supervises and stops the compiled backend, which opens one SQLite database
file in-process ([[docs/adr/263-sqlite-replaces-postgresql|ADR-263]]). There is no database
server. The Swift code ports `packaging/electron/runtime/native.ts`, `native-demo.ts` and
`database-stats.ts` and keeps their file layout, journal and manifest semantics. See
[[docs/adr/114-native-deterministic-demo-runtime|ADR-114]] for the Demo seed (generated in-process since [[docs/adr/280-swift-app-free-of-javascript|ADR-280]]). It does not depend
on Vision Demo running.

| Type                 | Role                                                                                          |
| -------------------- | --------------------------------------------------------------------------------------------- |
| `RuntimeSupervisor`  | Actor. Single instance lock, payload, app port, Demo seeding, start, readiness and quit       |
| `NativeRuntime`      | Actor. Backend process, PID records, database tool, database and attachment generation switch |
| `NativeDemo`         | Seed generation and activation, verification after start, finalize and rollback              |
| `DemoSeedGenerator`  | In-process generator of the synthetic Demo SQL (ADR-280)                                      |
| `DatabaseTool`       | Database tool commands (`verify`, `snapshot`, `create`), run in-process by `DatabaseFile`     |
| `DatabaseStatistics` | The SQLite file header (page size, `user_version`, library version) without the backend       |
| `RuntimePayload`     | Payload location, `manifest.json` verification, the compiled backend                          |
| `RuntimeFileSystem`  | Protocol seams for files, processes, signals, ports, HTTP, clock and randomness (tests)       |

### Data directory

Everything lives below `~/Library/Application Support/Vision Native/` (the Demo variant:
`Vision Native Demo/`, see [[docs/architecture/native-app#Variants|Variants]]). Vision
Native refuses any other application-data directory, and a directory that belongs to the other
variant, and never reads, locks or changes the `Vision` or `Vision Demo` directories. The layout
is the Electron native runtime's, so a later phase can switch directories without converting
files.

```text
Vision Native/
  settings.json             the shell's own settings; older versions also left appPort and keepServicesOnQuit there (unused)
  vision-native.lock        single-instance lock (flock)
  demo-reset-request.json   optional request to generate a fresh Demo seed on next launch
  logs/main.log             lifecycle log, rotated once at 2 MB
  database/                 the live generation (0700)
    vision.sqlite3          the database, with its -wal and -shm files
    pre-migration-backups/  the backend's copies before it migrates (ADR-242/263)
  database.previous-<ms-hex8>/  earlier generations, the newest three kept
  database.failed-<ms-hex8>/    a generation a rollback set aside
  native/vision_native/
    runtime.env             the market-data API keys (0600)
    runtime-state.json      runtime marker (activeRuntime, demoSeed, pendingDatabaseSwitch)
    backend.pid.json        backend PID record
    raw-state.json          the typed shell settings, version 2 (ADR-275 §5)
    attachments/, cache/
```

`runtime.env` holds only its header and any market-data keys that the Electron app copied in from
its environment; the Swift app reads them and never adds one. Older files lose the retired settings (the database server's URLs and administrator,
cloud AI keys) on the next layout check, and those keys never reach a child process.

### Payload discovery

The payload is not committed. Since [[docs/adr/272-swift-app-drops-bun|ADR-272]] it holds
`db/migrations`, `vision-apple-ai` and `manifest.json`, and since
[[docs/adr/280-swift-app-free-of-javascript|ADR-280]] `install-native.sh` stages it with shell
tools: it copies `db/`, compiles and ad-hoc signs the helper with `xcrun swiftc`, and writes the
version 1 `manifest.json` (path, size and SHA-256 per file, byte-ordered). The build needs no Bun,
Node, JavaScript or TypeScript. The payload ships no Bun, no compiled `vision-backend`, no
`tools/`, no built frontend and no Demo seed, and there is no database server, no Alembic runtime
and no Chrome Headless Shell. `install-native.sh` refuses an app bundle that still holds
`runtime/vision-backend`, `runtime/tools` or `runtime/dist`. The supervisor looks for it in this
order:

1. `VISION_NATIVE_RUNTIME_DIR`, in Debug builds only: an absolute path to a prepared
   `native-runtime` directory (for example `packaging/electron/native-runtime` or
   `apps/native/build/payload/native-runtime`). A Release build ignores it with a logged warning.
2. `Contents/Resources/runtime/` in the app bundle, which `install-native.sh` stages.

No seed is bundled: the Demo generates its synthetic data in-process (see Demo seeding below). A
missing payload fails with
`NATIVE_RUNTIME_MISSING`, and the window shows the reason, the install command and the Retry
button. Before any process starts, every file must match `manifest.json` (size and SHA-256, no
unlisted, symlinked or special files; hashed in full once per installed payload, ADR-235).

### Database tool

Since P29 (ADR-272) `NativeRuntime` runs the database tool in-process, off the actor:
`DatabaseFile` in VisionBackend ports `apps/node-backend/scripts/db-file.ts` (Electron's
`tools/db-file.js`) and is injected as `DatabaseFileOperations`, because VisionNativeCore cannot
import VisionBackend. It reads the payload's `db/migrations`. `verify <file>` opens the file
read-only and runs `integrity_check`, `foreign_key_check`, the migration plan (no newer or
edited migration) and a schema comparison with a fresh in-memory install at the same version;
`snapshot <source> <destination>` writes a consistent copy with `VACUUM INTO` and verifies it;
`create <file> [seed.sql]` makes a database at the packaged migration head, runs the seed in one
transaction that must leave the ledger and `foreign_key_check` alone, and leaves it in
rollback-journal mode. A refused command removes its partial file. Every command returns a report
with the size, SHA-256, SQLite version, schema version, pending migrations and row counts per
table; a refusal becomes `DATABASE_VERIFY_FAILED`, `DATABASE_SNAPSHOT_FAILED` or
`DATABASE_CREATE_FAILED` with the TypeScript tool's own message. `DatabaseFileTests` replays what
the TypeScript tool recorded in `parity/migrations/ts-migrations.json` (`databaseFile`, a frozen
fixture since ADR-280): the same reports for the same files, every refusal
message, and the cleanup of a refused `create`. A snapshot's and a created file's bytes are
SQLite's own page output, which no Vision document pins; their reports, ledgers and schema
fingerprints are compared instead of their SHA-256.

### Database generation switch

Demo seeding and restore replace the live database the same way
(`activateRestoredDatabase`). The source is copied with `fsync` into a
`database.restore-<nonce>` sibling and verified there, including the expected checksum and
schema version. Only then is the switch plan
`{ version: 2, kind: "sqlite-directory", liveDirectory, previousDirectory, activatedDirectory,
activatedAt }` written to `runtime-state.json` as `pendingDatabaseSwitch`, the backend stopped, and
the directories swapped with two renames. `finalizeDatabaseSwitch` clears the plan and prunes
older previous generations by modification time; pruning never fails the restore.
`rollbackDatabaseSwitch` classifies where an interrupted switch stopped (before the renames,
between them, or after) from whether `database/vision.sqlite3` and the previous generation exist,
puts the previous generation back and keeps the failed one as `database.failed-<nonce>`. When
neither exists it refuses (`DATABASE_SWITCH_UNSAFE`) instead of creating an empty database. A
token whose directories are not this runtime's generation siblings is refused
(`NO_DATABASE_SWITCH`), and a journal written by the PostgreSQL versions is left alone.

### Demo seeding

Since [[docs/adr/280-swift-app-free-of-javascript|ADR-280]] no seed is bundled. `DemoSeedGenerator`
(`Runtime/DemoSeedGenerator.swift`, a Swift port of the TypeScript Demo generator) produces the
synthetic dataset as SQL, dated from the UTC day it runs. `NativeDemo.prepare` writes that SQL to a
private staging directory below the data directory, creates the database at the packaged migration
head with the in-process database tool (`create <file> seed.sql`), checks that nothing is pending
and that the schema version matches, compares the row counts with the generator's summary, and
activates it through the generation switch above (verification, journal, rollback). After the
start, `finalize` verifies the database again and `rollback` restores the previous generation on a
failure. The applied seed is recorded in `runtime-state.json` as `generatorVersion`,
`schemaVersion` and `referenceDate`.

- The Demo is kept while the generator version and the migration head are unchanged, so it is not
  reseeded daily. Its dates therefore move with the day it was created or reset.
- A new migration head, a new `DemoSeedGenerator.version`, a reset request or a marker left by an
  older bundled seed generates a fresh seed. A release that adds a migration regenerates the Demo
  instead of migrating it, so edits made in the Demo are lost at that update.
- Changing generated Demo content means bumping `DemoSeedGenerator.version` and the pinned SQL
  hash in `DemoSeedGeneratorTests`.
- Electron's Vision Demo is unchanged: it still builds and bundles its seed.

### Start sequence

`ShellResolver` calls `RuntimeSupervisor.launch()`. Concurrent calls share one launch, and a call
after a failure retries. A failed launch stops the backend it started, so Retry starts a fresh
backend.

1. Take the exclusive lock on `vision-native.lock`. A second instance fails with
   `NATIVE_ALREADY_RUNNING`. Only the instance that holds the lock rotates `main.log`.
2. Locate the payload. A corrupt `settings.json` is renamed to `settings.json.corrupt-<ms>` when
   the shell first reads it.
3. Create the private directories and `runtime.env`, and verify the payload.
4. Recover an interrupted restore (both journals, attachments then database, ADR-207) and prepare
   the Demo seed (see Demo seeding). A Demo whose recorded `generatorVersion` and `schemaVersion`
   match the current generator and the payload's migration head, with a database file present, is
   kept. Otherwise a freshly generated database is activated as the next generation while the
   previous one is kept for rollback.
5. When the database's header `user_version` is behind the payload's newest migration, log it:
   the start backs the database up before it migrates (ADR-242/263). The phase is then
   `backingUpDatabase` and the splash shows `splash.backingUp`.
6. Start the backend in-process (`NativeRuntime.start`, ADR-272). A Bun backend that an older
   version recorded and that still runs the payload's `vision-backend` is stopped first; a PID
   whose `ps -o command=` shows another program is never signalled. The migration runner then
   applies the pending migrations (a verified pre-migration copy first for a database that holds
   data), the market-data keys of `runtime.env` are exported, and the in-process connection opens
   in `APP_TIMEZONE` (the Mac's zone unless `runtime.env` pins one, ADR-264). When the Mac's
   zone changes while the app is open (`NSSystemTimeZoneDidChange`), the connection opens again in
   the new zone (`RuntimeSupervisor.systemTimeZoneDidChange`), which also drops the cached answers;
   an open screen shows them at its next load. A failed pre-migration copy shows the localized
   `app.preMigrationBackupFailed` text.
7. After a seed switch, verify the database again (the schema must not have moved backwards, and
   the stable tables keep the seed's row counts) and finalize the switch. Any failure rolls the
   switch back.
8. Start `BackgroundWork` (warmup, analysis monitor scheduler, resume of recoverable AI
   investigations), without waiting for it. A restore ends that work and starts it again on the
   restored file
   ([[docs/adr/286-one-path-through-the-native-backend|ADR-286]]). Then `ShellController` opens the raw-state store and
   installs the SwiftUI shell; no page is loaded.

### Stop sequence

On quit the app delegate answers `terminateLater` and calls `RuntimeSupervisor.shutdown()` with
a 45-second hard limit. Like Electron, the quit does not wait for a launch in progress. It cancels
the launch, which ends a running database tool. The runtime then refuses to spawn the backend or
to begin a database switch, and a staging generation without a persisted switch plan is removed.
A persisted plan is rolled back on the next launch. Tools run with `Foundation.Process` get
`SIGTERM` on timeout or cancellation, then `SIGKILL` after 2 seconds, and their output is read for
at most 2 more seconds after exit. The in-process connection closes with the app: no service
outlives it, so `keepServicesOnQuit` has nothing to keep and Settings has no toggle for it
(ADR-272). A legacy Bun backend gets `SIGTERM` and, after 10 seconds, `SIGKILL`; Vision Native
signals a recorded PID only when `ps -o command=` shows its own `vision-backend`, removes stale
records, and treats PIDs of 1 or less as untrusted.

Before the shutdown the shell runs the quit-time backup (see
[[docs/architecture/native-app#Backup and restore|Backup and restore]]); the 45-second limit covers
the backup and the shutdown. There is no health watchdog: nothing runs out of process to lose
(ADR-272).

Since [[docs/adr/275-de-website-the-native-app|ADR-275]] there is no developer override: no
build is pointed at another backend, and every build starts and supervises its own in-process
runtime. (The Debug-only `VISION_NATIVE_BACKEND_URL` override of ADR-272 was removed with it.)

## Shell

The shell is native-only ([[docs/adr/211-vision-native-without-web-content|ADR-211]],
[[docs/adr/249-revive-swift-app|ADR-249]]): no `WKWebView`, no injected script and no
`window.*` bridge. The Electron preload channels have no counterpart; every action is a Swift call
on a native owner. The decisions that do not depend on AppKit live in
`Sources/VisionNativeCore/Shell/` and have Swift Testing tests; the files in `VisionNative/` only
apply them.

| File (`VisionNative/`)  | Role                                                                                         |
| ----------------------- | -------------------------------------------------------------------------------------------- |
| `VisionNativeApp.swift` | `@main` AppKit entry point and `AppDelegate`: reopen, dock menu, CSV open, quit              |
| `ShellController.swift` | Window, frame persistence, launch flow, menus, dock badge, vibrancy, backup and restore glue |
| `ShellController+System.swift` | Reminders, Spotlight, Services, the page as a user activity, the menu bar icon        |
| `ShellController+Pasteboard.swift` | Pasted and scanned files for the open transaction                                 |
| `LaunchStateView.swift` | SwiftUI launch state (splash and error page) and `ShellResolver`                             |
| `MenuBuilder.swift`     | Turns the `ApplicationMenu` model into `NSMenu`s; role items use AppKit's actions            |
| `WindowToolbarController.swift` | The window toolbar over `WindowToolbarItem`                                          |
| `SettingsWindowController.swift` | The Settings window and its buttonless toolbar, which lets the sections run to the top edge |
| `SystemNotifier.swift`  | Payment reminders and the quit-time backup notice through `UNUserNotificationCenter`         |
| `SpotlightIndexer.swift` | Account, payee and category names in Spotlight, while the setting is on                     |
| `VisionIntents.swift`   | Shortcuts and Siri actions (App Intents)                                                     |
| `MenuBarItemController.swift` | The optional icon in the menu bar (`MenuBarMenu`)                                      |
| `PageSwipeView.swift`   | The window's content view: swipes and mouse side buttons turn the page                        |
| `DayWatch.swift`        | Tells the shell when "today" is another day                                                  |
| `DailyBackupScheduler.swift` | A quiet moment for the daily backup                                                     |
| `MacSystemSettings.swift` | The login item and the notification permission, for Settings                              |

### Window and launch state

The app uses no SwiftUI `App` scene, so SwiftUI does not replace the menu bar. One window opens at
1280 x 800 with a minimum of 640 x 600, titled with the app name ("Vision Native" or "Vision
Native Demo"). Below 800 the sidebar folds to its icons (`NarrowWindowSidebar`), so the window can be
tiled to half of a MacBook's screen; opening the sidebar there widens the window. It has a full-size content view, a transparent title bar, a hidden title and a unified
`NSToolbar` ([[docs/adr/294-mac-app-behaviour|ADR-294]]). The toolbar holds Back and Forward beside
the sidebar; holding one lists the pages on its side of the history (`historyItems`). View ›
Customize Toolbar… adds New transaction, Search, Hide Balances, Import, Report, Back Up Now, Refresh
and Print. Each button runs a menu command and is dimmed when that is. The toolbar takes every click in its strip, so dialogs and side panels keep their buttons below it
(`visionToolbarHeight`). `ShellRootView` hosts the SwiftUI shell and draws the scrolled page title
under the toolbar (`NativeTopbar`).

The content view is `PageSwipeView` ([[docs/adr/295-mac-app-second-pass|ADR-295]]): a sideways
two-finger scroll that no scroll view has room for, a three-finger swipe and a mouse's side buttons go
back and forward while the menu's Back and Forward are enabled. The close button shows the
unsaved-work dot while the page's `NativeLeaveGuard` reports changes. `DayWatch` hears midnight, the
first wake after it and a changed clock or time zone, and calls `NativeShellModel.dayDidChange()`.

The frame is saved 500 ms after a move or resize to `windowBounds` in `settings.json`, the key and
top-left screen coordinates Electron uses, and restored clamped to the most overlapping screen's
work area. Closing the window hides it; a dock click shows it again, and only Quit ends the app.

The launch state replaces Electron's data-URL splash and `assets/error.html`. It paints the splash
palette (`deriveSplashPalette`: the persisted `splashTheme`, else a near-black base with the brand
hue) with the Vision mark, a spinner and the localized `splash.*` status for the supervisor phase.
On failure it shows `app.errorPageTitle`, the reason, Open logs and Try again. The SwiftUI shell
stays hidden below the launch view until the raw-state store is open and the graph's document
state is ready, so there is no flash of an unloaded shell. If the store exists but cannot be read,
the launch error page shows instead of starting from an empty store. The launch view is removed once the
shell shows and made again when it is needed.

The native menus and dialogs follow the system appearance, like Electron. The effective appearance
(`NativeSettingsAppearanceResolver`, the Swift counterpart of `resolveTheme` and
`resolveEffectiveTier`) resolves from the `theme_settings` and `app_settings` documents. It
persists the splash palette to `settings.json` for the next launch. An `NSVisualEffectView`
(`underWindowBackground`, behind window, following the window's active state) is shown only on
the effective `enhanced` tier, which is Electron's `setVibrancy("under-window")`; its appearance
follows the shell palette, not macOS. A built-in display is never treated as large
([[docs/adr/244-full-effects-switch|ADR-244]]), so the automatic reduction applies to external
displays above 6,000,000 pixels only, and Settings > Appearance carries the Full effects switch
(`fullEffects`) that restores the effects turned down to save GPU work. The shell publishes the
switch as the `visionFullEffects` environment value, and the aurora, cards, toasts, chrome, dialog
scrim and canvas text halos read it; see [[docs/features/appearance|Appearance]] for the effects
it restores and [[docs/adr/250-swift-design-system-parity|ADR-250]] for the design-system
foundation.

### Local state

`NativeShellStateStore` persists the shell's per-device settings as one typed value,
`NativeShellState` (theme, language, last destination, startup section, palette recents, sidebar
state, the backup-reminder flag, dismissals, chart layouts, Analysis SQL history and the onboarding
draft), to `native/<runtimeId>/raw-state.json`. Flags are booleans; a component's document (a
dismissal list, the onboarding draft, the chart layout library) is stored as the text its owner
wrote and never reinterpreted. Version 2 of the file is `{ version, settings, retainedLegacyValues }`.
A version 1 file (the settings under the web app's `localStorage` names) is read through
`LegacyLocalStateCodec` and rewritten as version 2 on the next change; an earlier app version
then refuses the version 2 file rather than replacing it. The portfolio import checkpoints and the
dashboard-arrival flag are session values that stay in memory. `NativeShellStorage` answers the
shell's reads and writes, each set of screens reaches it through its own `ShellLocalState`, which holds
new writes while a restore or a reload runs, and a file that cannot be read is never replaced by an empty one. A missing file is an empty
store.

`LegacyLocalStateCodec` is the only place the legacy key names live: it is the backup bundle's
`frontend-state.json` format (`{ keys }` over the 15 `backupKeys`, in the order every backup writer
used) and the version 1 reader. A name without a setting, or flag text other than the canonical
form, is retained verbatim, so restoring then exporting a backup gives back every entry byte for
byte.

### Menus and dock

`ApplicationMenu` builds the menu bar as a value that tests read
([[docs/adr/294-mac-app-behaviour|ADR-294]]): the app menu (About, Check for Updates…, Settings… `⌘,`,
Services, Hide, Quit), File (New transaction `⌘N`, Open… `⌘O`, Open Recent, Import CSV… `⇧⌘I`,
Import from iPhone or iPad, Create Report…, Back Up Now, Page Setup…, Print… `⌘P`), Edit (Undo and Redo
from the window's `UndoManager`, Paste and Match Style, Find `⌘F`, and macOS's own spelling,
substitution, transformation and speech submenus), View (Hide Sidebar `⌃⌘S`,
Hide Balances `⇧⌘H`, Customize Toolbar…, Appearance with the four theme modes, Refresh `⌘R`, zoom,
full screen), Go (Back `⌘[`, Forward `⌘]`, every page of the sidebar, `⌘1` to `⌘9` from `goRoutes`),
Transaction (the actions of the selection), Window and Help. `ApplicationMenu.state(of:in:)` dims,
ticks and renames the items each time a menu opens. All titles come from the String Catalog, with
Apple's own Dutch terms. Changing the language persists `nativeLanguage`, rebuilds the menus and the
toolbar, and moves the language to the front of the app's `AppleLanguages`, which macOS uses for the
file panels at the next start.

Menu actions go to `NativeShellModel` through `NativeShellIntentCoordinator`, which holds a cold
CSV or New transaction request until the document, settings and onboarding are ready. Reload
rebuilds the native graph (after the Leave this page? confirmation), Print prints the current
page, and the zoom items scale the native screens and persist the factor in `settings.json`
(`PageZoom`).

The dock menu has New transaction, Import CSV…, Home, Transactions and Net worth. The dock badge
shows the planned-payment count (0 clears it). With `menuBarItem` on, an icon in the menu bar lists
what is due this week and offers New transaction, Hide Balances and Settings (`MenuBarMenu`); while
Vision is locked it only opens the app.

### System notifications

`SystemNotifier.swift` hands `UNUserNotificationCenter` the reminders `PaymentReminders` plans for the
next 45 days, so they appear while Vision is closed. A reminder offers Show and Remind Me Tomorrow.
Permission is asked when there is a first reminder to show; Settings › Behavior says so when macOS
blocks notifications. The quit-time backup posts `backup.done` or `backup.failed` only when permission
was already granted, so quitting never waits on the prompt.

### Files, sharing and other apps

`OpenedFileKind` routes a file from Finder, the Dock, File › Open…, Open Recent or a drop on the
window: a CSV to the import page, a workbook to the portfolio import, a backup to Settings › Backup, a
picture or PDF to a new transaction. Nothing is imported, restored or added before the user confirms it
there. Attachments (`AttachmentIntake`) are dropped, pasted, dragged out, shared, or taken with an iPhone.
With no transaction open they start a new one: `ReceiptTextReader` reads the text on this Mac and
`ReceiptReading` fills in the amount, date and payee ([[docs/adr/295-mac-app-second-pass|ADR-295]]).
Services › Search in Vision searches the transactions for text selected in any app, and Services › New
Transaction in Vision takes the pictures and PDFs selected in Finder. The shortcuts in
`VisionIntents.swift` run in the app and refuse while it is locked; adding a transaction asks first and
warns about a likely duplicate (`ShortcutAnswers`).

### Runtime checks on a Mac

The CI swift job builds and unit-tests the shell but cannot show it. Check these by hand on
the first Mac run:

- The toolbar strip still moves the window.
- The CSV, XLSX and PDF save panels and the backup pickers.

### Left for later phases

Not ported: the renderer-ready watchdog (there is no renderer), the production security headers
of `registerSecurityHeaders` (the Swift app serves no page) and JavaScript `alert`/`confirm` panels.

## Backup and restore

`BackupService` in `Sources/VisionNativeCore/Backup/` follows `packaging/electron/backup/`
(`bundle.ts`, `crypto.ts`, `restore.ts`) and the backup handlers of `main.ts`, uses no third-party
package and has no AppKit dependency. Native Settings > Backup calls it through
`NativeSettingsDesktopService`. The app target adds only the folder and file pickers (`NSOpenPanel`).
A backup returns a `BackupReceipt` and a restore a `RestoredBackup`; both throw `BackupFailure`.

### Format compatibility

A bundle (format 2) is a zip archive named
`vision_backup_<deviceId>_<YYYY-MM-DD_HH-MM-SS>.visionbak` with `metadata.json` (Electron's field
order: `bundleVersion: 2`, `database: "sqlite"`, `schemaVersion`, `sqliteVersion`,
`databaseSha256`, `databaseBytes`, `appVersion`, `deviceId`, `createdAt`, `encrypted`),
`db.sqlite3` (a verified snapshot from the database tool), the `attachments/` tree and an optional
`frontend-state.json`. It is written as `<name>.partial` and renamed when complete; with a
passphrase the plain archive is built in a private work directory and only the encrypted file
reaches the backup folder, again through a `.partial` name. Files read and written by Vision Native and Electron Vision are
interchangeable:

| Piece          | Implementation                                                                                                   |
| -------------- | ---------------------------------------------------------------------------------------------------------------- |
| Zip            | `ZipArchive.swift`: streaming writer and reader, deflate through the Compression framework (JPEG, PNG, WebP and HEIC files are stored), zip64, CRC-32 checks |
| v2 encryption  | `VISIONBAK2`, 16-byte salt, 12-byte nonce, AES-256-GCM, 16-byte tag; key `scrypt(N=2^15, r=8, p=1)`              |
| v1 decryption  | `VISIONBAK1`, 16-byte IV, AES-256-CBC; key `scrypt(N=2^14, r=8, p=1)` with the salt `vision-backup-v1`           |
| Bare databases | `.sqlite3` and `.enc` (`VISIONENC2`) restore as database-only backups; `VISIONENC1` is refused by name           |
| Key derivation | `Scrypt.swift`, checked against the RFC 7914 vectors                                                             |

New bundles are always v2. AES-GCM is streamed (CommonCrypto AES-CTR plus GHASH), so a
large bundle is never held in memory; tests compare it with CryptoKit and with files written by
Node. The test resources carry the Electron Vision 1.0.2 fixture
(`packaging/electron/backup/fixtures/vision-1.0.2-sanitized.visionbak.enc`) byte for byte; it
decrypts, and its format 1 contents (a PostgreSQL dump) are refused with
`BACKUP_FORMAT_UNSUPPORTED`, as in Electron. Extraction refuses absolute and `..` entry names and stops beyond 10 GiB of output
or 100,000 entries. The v1 salt is Electron Vision's (`vision-backup-v1`, from the app name
"Vision"); legacy files written by Vision Demo, whose salt differs, are out of scope.

### Passphrase

`VISION_BACKUP_PASSPHRASE` wins, as in Electron. Otherwise the passphrase is a generic password in
the login Keychain with the service `com.vaultvoyager.vision-native.backup-passphrase` (Demo:
`com.vaultvoyager.vision-native-demo.backup-passphrase`) and the backup device id as the account (`KeychainPassphraseStore` behind the `PassphraseStore` protocol).
Vision Native never writes Electron's `backupPassphraseEncrypted` field. An empty passphrase
removes the item. Without a passphrase a backup is written unencrypted with Electron's warning.
A failed Keychain write answers `available: true` with the error, like a failed `safeStorage`
write. The item belongs to the app's code signature: after an ad-hoc or otherwise unsigned
rebuild, macOS can ask for the login password before the new build may read it.

### Device id, directory and retention

The device id is Electron's (the first 8 hex digits of SHA-1 over `darwin|arch|hostname|userData`),
persisted once as `backupDeviceId` in `settings.json`. Without a configured directory the default
is `~/Library/Mobile Documents/com~apple~CloudDocs/Vision Native/Backups` (Demo: `Vision Native
Demo/Backups`) when iCloud Drive exists, and the quit-time backup is then on. Without a passphrase
Vision asks once whether to encrypt, keep or stop automatic backups, and the first one to this default
waits for the answer ([[docs/adr/306-ask-before-unencrypted-automatic-backups|ADR-306]]). The folder is
deliberately `Vision Native`, not Electron's `Vision`, so the two apps' backups and retention never
mix. With `backupDaily` on, `DailyBackupScheduler` asks macOS for a quiet moment every few hours and
`BackupService.runDailyBackup` backs up when the newest backup in the folder is 20 hours old or more. A
setting without the key follows `backupOnQuit`. Retention keeps the newest seven backups of this device and
removes older ones, and `.partial` leftovers, only when they are more than 10 minutes old.

### Restore

A restore accepts a `.visionbak`, `.visionbak.enc`, `.sqlite3` or `.enc` file (`RestorableFile`); the
picker offers a "Vision Backup" and an "All Files" filter. After the confirmation, the bundle is decrypted and extracted into a private
temporary directory. A bundle without `db.sqlite3` that declares an older format is refused with
`BACKUP_FORMAT_UNSUPPORTED`. `metadata.json` is untrusted: only a positive integer
`schemaVersion` and a well-formed `databaseSha256` become restore expectations. A bundle whose
schema version is newer than the payload's newest migration is refused
(`BackupFailure.Reason.newerVersion`); an older one restores and the backend migrates it at start. A bare file
must be a SQLite database (`BACKUP_UNRECOGNIZED` otherwise), and its header `user_version` gets
the same check. Only one restore runs at a time, and a backup run and the quit-time backup are
refused while it runs. Then the screens pause (`willReplace`), and as in `restoreNativeBundle`:

1. The database switches in as the next generation (see
   [[docs/architecture/native-app#Database generation switch|Database generation switch]]); the
   staged copy must match the metadata's checksum and schema version.
2. The attachment tree is copied next to the live one, verified by fingerprint and swapped in;
   the previous tree is kept and the token persisted as `pendingAttachmentSwitch`.
3. The backend starts and must pass `/health/detailed`; then the database switch is finalized.
4. Removing the previous attachment tree is cleanup; a failure there is a warning in the log.

A failure before step 3 completes rolls back the attachments, then the database, then starts the
backend again without waiting for it (unless the database switch could not be recovered). A failure whose
`reason` is `passphraseRequired` or `passphraseInvalid` makes the screen ask for the passphrase again.

Coordinated recovery and quiescent backups follow
[[docs/adr/207-coordinated-native-recovery|ADR-207: Coordinated native recovery]]. The attachment
journal is persisted before either rename. Startup recovery (`NativeRuntime.recoverInterruptedRestore`)
runs before any write or Demo seed decision and before the backend could open the database.
While `pendingDatabaseSwitch` is persisted, the backend stops, the previous attachment tree returns
and the database switch rolls back. Otherwise the restore committed: the restored tree stays and
the previous one is removed. Rollback is safe to repeat at every rename boundary, and a malformed
journal, a non-object runtime marker or an ambiguous switch fails the launch closed. A bundle
backup stops the backend writer. The database snapshot and the attachment copy run inside that
interval (`QuiescentSnapshot`). The backend then restarts to detailed readiness, also after a
failed capture. The maintenance hooks around the capture are empty in the Swift app, which has
no health watchdog to pause (ADR-272). A restore is refused while a
backup runs, and quit waits for a running backup or restore. A backend that survives `SIGKILL`
fails the stop. The Swift app has no update installer (see "In-app updater"), so the
update-installer changes do not apply. The runtime manifest is already verified off the main thread with streamed hashes.

`RestoreCoordinator` runs a restore as one sequence
([[docs/adr/299-a-restore-is-one-sequence|ADR-299]]). `ShellController` implements `RestorableScreens`:
pause (the Settings drafts and writers and the accepted local writes finish, chat and import streams
stop), resume the same screens after a failure, or replace them. After the switch the coordinator applies
the restored `frontend-state.json` strings, ends the onboarding when the restore started there, and has
the screens replaced; the message about the restore appears on the new ones.

### Pre-migration backup

[[docs/adr/242-backup-before-boot-migrations|ADR-242]] as changed by ADR-263: the backend itself
copies the database into `database/pre-migration-backups` before it applies pending migrations.
The shell only reports it: when the header `user_version` of an existing database (not 0) is
below the payload's newest `NNNN_name.sql` (`NativeRuntime.pendingSchemaUpgrade`), the supervisor
logs `[pre-migration-backup] database at schema N, this build ships M` and enters the
`backingUpDatabase` phase after the start, which the splash shows as `splash.backingUp`. When the
backend's copy fails it exits with `PRE_MIGRATION_BACKUP_FAILED`; the launch fails with that code
and the launch error page shows `app.preMigrationBackupFailed` with the backend's message.

### Quit-time backup

`ShellController.prepareForQuit` first drains pending writes: the debounced and in-flight settings
saves (`NativeSettingsModel.flush()`), a tax profile edit inside its debounce, and the local values a
reload also drains. It then runs the backup before `RuntimeSupervisor.shutdown()` when the
effective settings enable it and the runtime is running. It writes a bundle without frontend state.
A backup already in progress is awaited instead of starting a second one. The app delegate's
45-second hard limit, Electron's will-quit timeout, covers the backup and the shutdown together.
Results are logged to the unified log and, like Electron's `notify`, posted as a system notification
(`backup.done` or `backup.failed`), followed by `app.stopped` once the services stop (see
[[docs/architecture/native-app#System notifications|System notifications]]).

## Audit history (removed)

Native audit history, the audit anchor and the Keychain witness were removed with the TypeScript
feature ([[docs/adr/231-remove-audit-history|ADR-231]]); the Swift `Audit/` sources, the audit
fixtures and the `/api/internal/audit/*` bridge client are gone. The backend no longer takes an
audit bridge token, and `ChildEnvironment` does not pass one. The original port is described in
the superseded ADRs ([[docs/adr/156-forward-only-audit-chain-foundation|ADR-156]] to
[[docs/adr/162-one-year-audit-retention|ADR-162]]) and in [[docs/adr/205-vision-native-hand-over|ADR-205]].

## Variants

One app target builds two variants. The build setting `VISION_NATIVE_VARIANT` (`standard` or
`demo`) picks the product name and bundle identifier in `project.yml` and is copied into
`Info.plist` as `VisionNativeVariant`; `NativeVariant.fromInfoPlist` reads it at launch, and a
missing or unknown value is the standard variant. A second XcodeGen target was rejected: one target
keeps one build, and Electron's `resources/DEMO` marker would need a copy step for the same
result.

| Variant    | App                      | Bundle id                             | Data directory                           | Runtime id           |
| ---------- | ------------------------ | ------------------------------------- | ---------------------------------------- | -------------------- |
| `standard` | `Vision Native.app`      | `com.vaultvoyager.vision-native`      | `Application Support/Vision Native`      | `vision_native`      |
| `demo`     | `Vision Native Demo.app` | `com.vaultvoyager.vision-native-demo` | `Application Support/Vision Native Demo` | `vision_native_demo` |

The Keychain service of the backup passphrase uses the runtime id with
hyphens, for example `com.vaultvoyager.vision-native-demo.backup-passphrase`. The iCloud backup
folder follows the app name (`Vision Native Demo/Backups`). Both variants generate the synthetic Demo
dataset when they have no database yet. The Demo variant generates it again when the generator
version or migration head changes; the standard variant never replaces a database it has, but
migrates it in place after a verified copy (`NativeDemo.holdsUserData`).
`install-native.sh` builds the Demo variant unless `VISION_NATIVE_VARIANT=standard`; a plain Xcode
or CI build is the standard variant.

The Demo reset follows `native-demo.ts`: a regular `demo-reset-request.json` (`version: 1`) in
`Vision Native Demo/` makes the next launch generate a fresh seed. `vision-native-data demo-reset
--execute` (the Swift tool in `apps/native/Tools`, ADR-280) writes that file. Vision
Native has no reset action in the app.

## Native navigation and screens (phase 2)

Forecast groups the horizon with monthly contribution and target, and the return source
with method and path count. On intermediate widths the lead control occupies its own row
while the remaining pair stays side by side. The blend slider stays with the return source.
Forecast, Dossiers, Markets and Watchlist share the Research page insets. Watchlist can use
the full available width.

The dossier editor indicates unsaved changes for new and existing records. Cancelling a
modified new draft asks for confirmation. Discarding it clears validation messages and
the local draft without writing a dossier.

The initial purchase form presents the investment account before the date and amount.
Property, savings and bond purchases start unassigned. Other suggestions follow manual trade history. Explicit selection
or leaving the account unassigned takes precedence. Segmented controls can grow taller
with their labels, and insight card actions stack when the full row no longer fits.

The command palette and shortcut help share keycaps. Palette prices use `ResearchMoney` so
provider units such as GBp retain their meaning. Menus and selectors handle Escape inside
their popover. Searchable pickers follow the trigger width within 280–480 points. Category
results indent the leaf and show the parent path below it.

The transaction inspector offers direct row editing and a single Edit menu. Changing payees
clears the previous rule draft. The planned calendar measures its card to arrange eight dates
in complete rows. The arrow keys move between days or rows. Selecting a day reveals details.

Holdings actions precede the resizable name column. Summary figures reflow from three columns
to one. The ticker omits missing changes and gives displayed zero a neutral tone. Market Lookup
keeps chart history during refresh and retries applicable failed reads. Its small chart uses
actual closing observations in the matching currency.

The Research snapshot distributes five benchmarks across the available width of each row.
Markets shows one quote availability message above the grid. Percentage signs and colors
follow the displayed precision in both views.

Chat, Investigation and Settings use the same Ollama status line. It displays the endpoint
class without revealing the host or provider error. A failed refresh suppresses the previous
ready indication. Investigation shows the selected research scope separately from the model
endpoint and shows the local model explanation only for a recognized loopback host.

Home uses the planned totals response for the remaining dates in the month, display currency
and count of payments excluded for missing exchange rates. A dash indicates missing totals.
Categories by month stacks controls at narrow widths and keeps the selected period visible
between the previous and next buttons. Compact buttons retain their spoken labels.

The account sparkline keeps the ledger date with each plotted balance. Its period covers only
the displayed samples. Planned payment matching shows the absolute tolerance used by the local
filter, including its one-unit minimum. It performs no currency conversion. The comparison lists
equal dates, matching account and payee IDs, and equal signed amounts in the same known currency.
These observations are independent of the suggestion service's ranking.

Privacy summarizes permitted sources, price refresh, update checks and remote AI permission
under the current offline setting. BackupService persists manual and quit backup receipts for
up to eight folders in local settings under `nativeBackupHistory`. Verification compares the
file and recorded digest on request. Restore readiness requires a separate restore test.

FinancialInspector is a shared read-only popover. It connects transactions, accounts, holdings,
payments and totals without changing their underlying calculation or public endpoints. The
planned payment service includes contribution records from the same calculation. Net worth
displays the account breakdown separately from newer supporting records. Replaced statements
are archived by [[docs/adr/281-account-statement-history]].

The compact rail shows destinations even when their groups are folded in the expanded sidebar.
Counted destinations reserve space below the icon for a badge. Both sidebar layouts show
counts up to 99 and use 99+ above that. The compact tooltip and accessibility value retain
the exact count.
It uses `VisionSymbol` for custom glyphs such as Metals. Shared headers align actions and the
page symbol with the title. Segmented controls can stack when their labels exceed the available width.

`VisionFormat` normalizes amounts that round to zero for display. `MoneyText` uses that same
display precision for the neutral color. Stored amounts and calculations retain their precision.
The Insights category donut lists each category's amount and its share of the shown categories
in aligned columns, in the same root-category colors as the trends and the Categories list.
Root colors come from a hash of the root's name over the eight chart colors, so two roots can
share one. In the donut, touching slices never match: a root whose hashed color would touch
another root's slice with the same color moves to the next free color, and consecutive slices
of one root alternate lighter shades (`CategoryColorSlots`). The top category trend lines take
the donut's root colors and stay distinct from one another, with lighter shades for lines of one
root. A moved root can differ from its Categories list color.
The transaction inspector edits the selected payee's default category in place. The transfer form
can swap the two selected accounts. A statement balance with no newer entries shows just the date.

The tax year menu contains filing and export actions. Rebalance shows the selected preset's
weights alongside proportional bars. Research Forecast shades the 10th to 90th and 25th to
75th percentiles from the forecast response. Settings shows formatting examples and groups
Ollama connection details behind a disclosure without printing the endpoint.

When transfer accounts change, the form reads both balances together. It shows the read time
and an estimate after applying the signed change only for active single-currency cash accounts
with a complete balance in the entered currency. The loan editor
labels the schedule from the saved payment separately from unsaved edits. Split confirmations
identify the person when settling all outstanding shares.

Reconciliation displays the date of the selected currency's statement. Selecting a resolution
reveals its confirmation action in the footer. A change to the draft clears the choice.
The investment form identifies the preselected account as a suggestion based on manual
transaction history. Planned payments show likely matches supplied by the service first among
visible candidates. The user still selects a transaction before linking it.

Net worth shares the selected period and chart selection between its compact trend and full
chart. Research comparison and chart creation suggest recently viewed symbols from the current
history branch and active positions from the loaded portfolio summary. Suggestions do not fetch
quotes. Market lookup labels the date of the last chart observation separately from the quote.
At widths of 1280 points or more, Analysis shows results in a separate scrolling pane beside
the editor. Narrower windows keep the results inline.

Phase 2 laid the foundations for native screens: generators turned the existing sources of truth
into Swift (hand-maintained since ADR-280), a native sidebar replaces the web sidebar, and screens are drawn in SwiftUI. Every
route in the sidebar registry now has a native screen (or the native Not found and unavailable
states); no route shows the web app.

### Hand-maintained sources

Since [[docs/adr/280-swift-app-free-of-javascript|ADR-280]] the Swift files that the generators
(`scripts/native-{openapi,fixtures,design-tokens,strings,navigation,tax-tables}.ts`) once wrote are
the sources of truth, marked as such in their headers, and the generators and the allow-lists
`openapi-operations.txt` and `i18n-keys.txt` are deleted. The web app's values may diverge from the
Swift app's; a change to a tax table, string or design token is made in Swift.

| Source                                                           | Holds                                                    |
| ---------------------------------------------------------------- | -------------------------------------------------------- |
| `Sources/VisionNativeCore/API/Generated/`                        | `OpenAPIModels`, `OpenAPIOperations`, `OpenAPIIdentifiers` |
| `Tests/VisionNativeCoreTests/Fixtures/api/`                      | Minimal and maximal JSON decode samples per model        |
| `Sources/VisionNativeCore/Design/Generated/DesignTokens.swift`   | Palettes, `--gain`/`--loss` pairs, radii, motion         |
| `Sources/VisionNativeUI/Resources/Strings/{en,nl}.json`          | The String Catalog source                                |
| `Sources/VisionNativeCore/Navigation/Generated/`                 | Sidebar registry, routes, shortcuts                      |
| `Sources/VisionBackend/Tax/BelgianTaxTables.generated.swift`     | The Belgian year tables                                  |

The directory names `Generated/` and the `.generated.swift` suffix are historical. A Swift test
decodes, re-encodes and compares each decode fixture. `CatalogStringsTests` checks the catalog
itself: the same keys in every language, and every key the registries use present. `openapi.yaml`
(read by `RoutingTests`) stays a shared data file. Models use `Decimal` for numbers, keep dates as
strings and use `JSONValue` for an untyped schema; an operation whose response is a bare envelope
decodes its `data` as `JSONValue`, so typing a response in `openapi.yaml` is only a hint for
hand-written models now.

### Backend services

Every screen talks to the backend through a typed service: a protocol in VisionNativeCore, such as
`TagsService`, that a `Backend…Service` in `Sources/VisionBackend/Services/` serves with Swift values
in and out and a typed `DomainError` (`validation`, `notFound`, `conflict`, `unavailable`,
`internal`). `AppBackend.connected` builds the services from one `AppDependencies` per connection, and
`ShellController` hands them to the screens
([[docs/adr/275-de-website-the-native-app|ADR-275]], completed by
[[docs/adr/289-the-app-has-no-request-client|ADR-289]]). There is no request client in the running
app. `APIClient` (`Tests/VisionNativeTestSupport`) and `RoutingAPITransport`
(`Tests/VisionBackendTests`), which carry the operations of `openapi.yaml` through the ADR-026
envelope, are what the parity replay and older tests send with. No product links them. A frozen print
shell holds `NativePrintInertServices`, which refuses every call, because it must never ask for
anything.

A screen holds that `DomainError` and shows its `localizedDescription`
([[docs/adr/298-one-error-for-the-screens|ADR-298]]). `internal` carries a diagnostic: `DomainError.defect`
writes it to the log and the screen shows one general text. A call that throws has changed nothing, so a
screen has no "outcome uncertain" state and lets the user try again.

Since phase 3 the client has no stream transport, no event-stream reader and no form encoder
(`ServerSentEvents.swift` and `MultipartFormData.swift` are deleted). The AI chat turn is an
`AsyncThrowingStream` of typed `AIChatEvent`s (`AIChatTurnStreaming`, served by
`BackendAIChatService`). The bank import, portfolio import probe and run, research document,
attachment, onboarding and payee/category uploads take the typed file and setup directly
(`BackendImportsService`, `BackendPortfolioImportService`, `BackendAIInvestigationService`,
`BackendTransactionsService`, `BackendOnboardingService`). The areas return typed run events
(`ImportUploadsArea.StreamEvent`, `PortfolioImportUploadsArea.StreamEvent`,
`AiChatService.Event`). The event-stream text and `MultipartParts` stay route-side as the
frozen wire codec the parity corpus replays.
Since phase 4 ([[docs/adr/278-typed-destination-navigation]]) the API inspector and its
transport wrapper are gone. Since
[[docs/adr/286-one-path-through-the-native-backend|ADR-286]] every public operation of a native
service goes through `BackendDatabaseService`: `call` for one database body, `read` for the long
screen reads that stop when their load is cancelled, `perform` for an operation with a provider
request or a file in between. They refuse a service whose database file a restore replaced, turn
every failure into one with a text for the user (the original goes to `main.log` through
`DiagnosticLog`), record the call in `ServiceCallLog` by service and calling method, and count it in
`OperationMetrics` for the Operations page. The admin-mode "Calls" overlay
(`ServiceCallLogModel`) shows the log; the topbar's refresh cue reads it in every mode. No
arguments, results, error messages or financial values are recorded. The services themselves,
with their provider keys, quotas and caches, exist once per connection
(`InProcessBackend.AppDependencies`), and `ProviderNetwork` hands them the only fetchers there are,
which ask Settings › Privacy before every request. Since
[[docs/adr/296-screens-follow-the-database|ADR-296]] `BackendDatabase` records in `DataChanges` which
`DataArea`s each body wrote (`SQLiteConnection` learns the tables from SQLite's authorizer,
`WrittenData.swift` gives each table its area). The shell follows it through `ShellDataFollower`:
opening another screen drops the cached answers of every model that shows changed data
(`NativeShellModel.areas(shownBy:)`, `markStale`), a change by background work also reads the screen
in front again, and the upcoming-payments banner, the sidebar counts and the shared pickers follow
at once. Models do not invalidate each other. `ScreenRead` holds the one rule for a cached answer: one
read of a key at a time, reused for its lifetime, and never fresh when `expire()` came while it was
on its way. The
in-process router's query parser is `WireQueryCodec` (formerly `NodeQueryString`); its
behaviour is unchanged.
The paragraphs below record the port's order, when unported operations still went to Bun.
Areas move in the inventory's order; the ported list today is the tags area's `getTags` and
`createTag` (`updateTag` and `deleteTag` are not in the generated client and stay on Bun) and the
settings area's `getSettings`, `getSetting`, `saveSetting` and `saveSettings` (`DELETE
/api/settings/:key` is not in the client and stays on Bun), and the exchange-rate area's
`getExchangeRates` and `refreshExchangeRates` (the inflation-rate routes stay on Bun), and the
accounts area's `getAccounts`, `createAccount`, `updateAccount`, `deleteAccount` and
`setAccountStatementBalance`. The account operations that write or read other areas' tables move
with those areas: opening balance and reconcile (transactions), close, merge and their previews
(transactions and portfolio lots), and totals (the portfolio summary). The categories area's
`getCategoryTree`, `createCategoryNode`, `updateCategoryNode`, `deleteCategoryNode`,
`mergeCategoryNode`, `getCategories` and `createCategory` follow (the reads and writes of one
category by id and the recipient assignment are not in the client and stay on Bun). The
summary tables `mv_monthly_summary` and `mv_category_totals` are neither filled nor read: the totals
come from the ledger ([[docs/adr/297-totals-come-from-the-ledger|ADR-297]]). The recipients
area's `getRecipients`, `getRecipient`, `createRecipient`, `updateRecipient`, `deleteRecipient`,
`mergeRecipient`, `unmergeRecipient` and the match-pattern operations (`getRecipientPatterns`,
`createRecipientPattern`, `previewRecipientPattern`, `updateRecipientPattern`,
`deleteRecipientPattern`) follow; the clusters, aliases and bank-account routes are not in the client
and stay on Bun. Regex patterns are read in JavaScript's dialect (non-Unicode mode with Annex B) by
`Areas/RecipientPatternRegex.swift`, which reports Bun's `Invalid regular expression: …` messages and
translates the source into Swift `Regex` with JavaScript's meanings for `.`, `\d`, `\w`, `\s`, `^`
and `$` (ADR-277 phase 6, [[docs/adr/279-recipient-pattern-review-table|ADR-279]]). At database
start `Areas/RecipientPatternReview.swift` checks each stored pattern once against the raw names it
assigned in past imports and flags the ones that no longer compile or match
(`recipient_pattern_reviews`); the rule builder shows a "Needs review" badge for them; the recipient name and search filters use the
Unicode ILIKE regular expression of `recipientRepository.ts` (`Areas/RecipientText.swift`). The
transaction reads `getTransactions` and `getTransaction` follow (`Areas/Transactions.swift`): every
list filter of `buildTransactionWhere` (`Areas/TransactionWhere.swift`), the uncategorised queue,
per-account running balances and `normalize_to_eur` at the latest stored rates. The list count is
exact on every request; the TypeScript repository caches it for 2 seconds. The transaction writes follow
(port 11): create (`createTransaction`) mirrors the manual dedup claim chain — the `manual-v3`
sha256 identity, the claim join with its live field fallback, the 409 `Duplicate transaction
detected` with `existing_transaction_id`, and the `allow_duplicate` bypass — update
(`updateTransaction`) resolves `recipient_name` only when `recipient_id` is nulled, rewrites
`date` as `transaction_date`, and refuses a ledger-touching PATCH on a closed account with
`Reopen the account before changing its ledger balance`, and delete (`deleteTransaction`)
refuses a planned-execution link (409) and unlinks the row's attachments on disk; the create
also clears a matching planned payment through the same ±5-day bucket and tolerance match
as the suggestions (idempotent when the pair already exists), reported as `auto_linked`.
The client's transfer mark (`markTransfer`, `Areas/Transfers.swift`) follows: `transferPairBodySchema`'s
strict ids answering any failure with the one combined message, then `markTransfer`'s write
transaction — the graph discovery, re-read and signature recheck, the real-invariant validation
(two existing, active rows on different accounts with opposite signs; cross-currency pairs are
legal), the release of a prior peer back to open and the unconditional manual mark of both legs.
The unmark and suggestion routes of the same module stay on Bun: the client never calls them.
The bulk tag (`bulkTagTransactions`, `Areas/TransactionBulk.swift`) follows: the schema's one
custom `transaction_ids` message for every bad shape with the superRefine joining beside a
length issue but not a type issue, the strict id elements, the active-tag rule of the adds
(removes may name an inactive tag), the unknown-slug refusal and the two junction writes in
one write transaction with their counts. The bulk update and delete follow
(`Areas/TransactionBulk.swift`, `Areas/BulkSelection.swift`): the `{ ids } | { filter }`
selector with its dual-shape filter normalization (camelCase and snake_case are one field;
both at once rejected), unknown-key rejection, the unset convention, the 500-id and 5000-row
caps, `expected_count` required in filter mode, the account-lock refusal
(“Reopen the account before changing its ledger balance”), the update's presence-driven SET
with up-front FK checks, the delete's planned-execution guard and its attachment files removed
best-effort after the commit, both counted through the export joins with the uncategorised
queue predicate. Bulk export stays on Bun until its own phase. The transaction attachments follow
(`Areas/Attachments.swift`): the list (newest first, opt-in pagination under the 1000 cap, the
row id serialised as a string and `created_at` as the timestamp's text), the download as a
raw file answer (`HandlerResult.file`, served with `Content-Type` and the inline
`Content-Disposition` of both the ascii fallback and the `filename*` form; a row without
bytes on disk answers the clean 404), and the delete (row first, file removed best-effort
after). `resume(databasePath:)` now carries the attachments directory (`layout.attachments`)
so both file operations resolve inside it; the multipart upload has no client operation and
stays on Bun. The exports follow (P13, `Areas/TransactionExport.swift`): the filter-shaped
`GET /export/csv` and `/export/json` and the selector-shaped `POST /bulk-export` (format defaulting
to csv, `X-Exported-Count`), all streaming the keyset-paginated chunk query over the export joins
through one file answer — the probe 404, the byte-exact CSV grid (formula-neutralised, quoted
only when a cell demands it, numeric strings safe for the round-trip, the per-account Decimal
running balance of `include_balance`, tag slugs semicolon-joined) and the NDJSON line per row
in `JSON.stringify`'s key order. The recorder holds a streamed answer as its raw text, so the
corpus compares the file bytes exactly. The planned payments follow
(port 10a, `Areas/Planned.swift`): the list (`getPlannedTransactions`) with every filter of
`filterPlannedTransactions` and its batched executions/schedule/tags loads, the totals
(`getPlannedTotals`) that count every recurring occurrence on its own day at the latest stored
rates, the match suggestions (`getPlannedMatchSuggestions`) within the ±5-day, max(1, 5 %)
tolerance of `lib/plannedMatching.ts`, and execute (`executePlannedTransaction`), which runs in
one write transaction and answers a replay of the same pair with `Idempotent-Replay: true`
(`HandlerResult.headers`), and delete (`deletePlannedTransaction`). The writes complete the area
(port 10b): create (`createPlannedTransaction`) reuses `Areas/LoanSchedule.swift` for the loan
branch and mirrors the raw `INSERT` with `ts_date`/`vision_numeric` bindings, and update
(`updatePlannedTransaction`) resolves `recipient_name`/`category_name`, applies the loan patch
defaults and rewrites the installment rows in the same write transaction as the field update, with
the write plugin's canonical decimal/boolean/date conversions in the `SET`. The saved import
parsers follow (P16a, `Areas/ImportParsers.swift`): the shared `registerParserRoutes` CRUD of
`routes/parserConfigRoutes.ts` as `routes/importRoutes.ts` registers it for the transaction kind —
`getCustomParsers` (kind-filtered, name-ordered), `createCustomParser`, `updateCustomParser` and
`deleteCustomParser` over `custom_parser_configs`, with `normalizeParserName`, the strip-mode
`parserConfigSchema` (its normalised defaults are stored through `vision_jsonb`, so the canonical
key order comes from SQLite itself) and the `(name, kind)` unique conflict mapped from the 23505
to the route's wording. The portfolio kind shares the table and lands with P18. The batch history
follows (P16b, `Areas/ImportBatches.swift`): `getImportBatches` — the LEFT JOIN over
`import_batches`/`transactions` with its always-on pagination (default 50, cap 200) and the
BIGINT ids travelling as text — and `deleteImportBatch`, the rollback delete in one write
transaction with the advisory and in-transaction status reads, the account-lifecycle lock and the
planned-execution guard reused from `TransactionBulkArea`, and the orphaned auto-created
recipients cleanup (candidates from the batch's staging rows born during the import window). The
review operations follow (P16c, `Areas/ImportReview.swift`): `previewImportBatch` — the preview
SQL's four LEFT JOINs with the `already_imported` dedup-fingerprint EXISTS, grouped by effective
recipient (`COALESCE(user_override_recipient_id, resolved_recipient_id)`) in insertion order with
each group's identity from its first row, `formatCategoryLabel`'s `": "` join behind the
path-name legacy-compatibility CASE, and the match-source totals — plus `overrideImportRow` and
`overrideImportRowCategory` (`parseOverrideId`-guarded optional FK ids, `categoryExists`, the
`lockBatchUnderReview` `awaiting_review` 409 inside the write transaction, the matched-status
filtered UPDATE and its `Row … not found … or not in matched status` answer). The commit follows
(P16d, `Areas/ImportCommit.swift`): the reviewability gate, the `committing` claim with its 409,
the unresolved-recipient rows decided into `error` up front, the chunked (1000 rows) dedup ledger —
the bulk identity probe and INSERT of `commitFingerprintRows` when every row carries the versioned
fingerprint identity, else the per-row fallback (`findImportFingerprint`, the legacy field-count
probe, `insertImportedRow` with its own `ON CONFLICT DO NOTHING`), each staging row's
committed/duplicate/error flip — the ADR-088 account resolve-or-create (`ON CONFLICT
lower(btrim(name))`) with the reopen conflict, the per-chunk counter checkpoints, the post-commit
`complete` + `completed_at`, and `autoLinkTransactions`' mutually-unambiguous planned-payment
clearing through the execute port's `executeRow` with the expected occurrence. The uploads follow as
their own slice. The recurrence grammar and
its steppers are `Time/Recurrence.swift`, recorded as `parity/plans/planned.jsonl`; the whole
area records under a fixed clock (`ParityArea.now`, `setSystemTime`), so the totals, the
suggestions and the execute default date replay the same on every day. A refresh
fetches the ECB daily feed and open.er-api through `ProviderFetching` (an ephemeral `URLSession`,
5 seconds each), writes the fetched rates dated today in the session's zone, and records provider
health; a stale list without `db_only` starts it in the background, as `warmCache` does.

Handlers live in `VisionBackend/Areas/` and answer the data plane's envelope
(`HTTP/BackendEnvelope.swift`): `meta.requestId` from a safe `X-Request-Id` or a new UUID, a
`BackendHTTPError` as its status, code and message, and any other error as the production-masked 500.
Most areas return an `Answer` (`HTTP/Answer.swift`,
[[docs/adr/292-areas-answer-screen-values|ADR-292]]): the value the screen holds, with a JSON form
that is built only for the parity replay and the AI tools. Stored JSON documents, analysis results
and provider answers stay JSON.
`HTTP/RequestInput.swift` holds the JavaScript semantics the routes depend on: zod 4's issue
messages, `parseInt`, `parseBooleanQueryParam`, opt-in pagination and `slugify`. A malformed JSON
body is a 400 `VALIDATION_ERROR` whose message differs from the JavaScript engine's.
`HTTP/WireValue.swift` holds the wire codec's JSON value (the contract's key order, double
numbers, byte-identical text), for routes that store or compare JSON text, such as the settings
baselines compared as canonical jsonb. `HTTP/ValidationSchema.swift`, the recorded-message codec,
validates it with the 400 messages, issue order, abort rules and outputs the corpus records
(zod 4.6's); `Areas/SettingsSchemas.swift` declares the
settings value schemas with it. A body with invalid UTF-8 or a lone surrogate escape is the one
known difference: JavaScript keeps a lone surrogate, Swift reads U+FFFD. Under ADR-276 these are
JS-compatibility codecs of the parity envelope and the stored-JSON byte contracts only: the
screens' services call the areas' typed cores with typed inputs (the tags, categories, recipients
and match-pattern services build them directly), and the `ValidationSchema`/`WireValue` parse exists so the
corpus replay reproduces the wire's validation messages (ADR-277 renamed these codecs after the
contract they serve).

`BackendDatabase` is one actor over one writer connection, opened lazily after the runtime
resumes it: the in-process migration runner applies pending migrations at start, and the ledger
check refuses the file until then. `NativeRuntime` suspends it whenever the file must be idle
(migration, snapshot, restore, database switch, quit), so no second writer holds the file. The
actor runs on its own serial queue, because SQLite blocks its thread. `run` ignores cancellation;
`read` stops a cancelled body with a `CancellationError`, until the body's first write. A debug build pointed at another backend has no database file, and
its ported operations go to that backend. Bun keeps no cache over `tags` or `user_settings`; the
2-second filtered transaction count cache joins `tags` but the TypeScript tag writes do not clear it
either. Bun's latest-rate and historical-rate-index caches compare `externalWriteVersion()` (the
writer connection's `PRAGMA data_version`, which only another connection's commit changes) and
reload after a Swift write. The `/api/info` response caches (net worth, performance, portfolio
summary, bank balances, statistics) do the same in `resolveCacheWithInflight`, so an account written
in Swift is not hidden behind a cached response.

The account list ports the anchor + delta balance SQL verbatim (`Areas/AccountBalanceSQL.swift`)
and does the conversion, rounding and drift with `PrecisionDecimal` (`VisionNativeCore/Numeric/`, 30
significant digits, half-even), not the NUMERIC rules of `ExactDecimal`.

The accounts hub totals (`getAccountTotals`, ADR-216) run in-process in the same area: every
account's balance partitions converted into one display currency at the latest stored rates,
the cash/portfolio/liabilities/archived group subtotals (ledger balances, except the
holdings-only crypto exchange and wallet types, plus the position value the canonical
portfolio summary assigns to the group's portfolio accounts) and the net-cash line of the
active, in-net-worth, non-portfolio accounts. A partition without a stored rate is left out
and its account answers as unconverted, exactly as `accountTotalsService.ts` counts it; the
holdings leg reuses `PortfolioSummaryResponse.build`, so a summary that cannot be computed
answers `holdings_unavailable` instead of a 500. The Bun `portfolioSummaryCache` the service
reads through only reuses what the same data gives again, so every request computes here.
The corpus is `account-totals-mutations` (220 steps on the 2026-06-15 fixed clock): every
currency query branch (single-value, empty, unknown, lower-cased, repeated) plus seeded
random query strings and hostile currency values.

The first aggregation route runs in-process (`Areas/Aggregations.swift`, opening P20): `GET
/api/aggregations/bank-balances` reproduces `getBankBalances` of
`repositories/infoRepositoryBanks.ts` — the current balance per non-liability, in-net-worth bank
account with ledger activity (holdings-only wallets and crypto exchanges excluded), read from the
same anchor+delta laterals as the accounts hub (`AccountBalanceSQL.balancePartitionsJoin`), plus
the daily balance history of the last 12 months (`LedgerBalances.daily`: one pass over the active
rows in the bank's order, a stamped row setting the balance and every other row adding to it, with
each day's last balance held until the next change). The net-worth history and the running balance
of the transaction list walk the ledger the same way, in place of the SQL window functions of the
TypeScript services: a sum over a window parses and rescales every value once per row. Each currency
partition converts at the rate of the day it represents — the headline at today — through the
stored history with a latest-rate fallback; a partition without a stored rate is left out of the
balances and the history and counted in `unconverted_count`. The drift is the statement reading
minus its own currency's partition (`statementPartition`), the response carries the
`{ data, meta: { computedAt, source } }` aggregation envelope, and the Bun 60 s
`bankBalancesResponseCache` only reuses what the same data gives again, so Swift computes every
request. The corpora are `bank-balances` (11 hand-written steps, the long-history paths: the pre-grid
opening carry, a mid-window stamp, quiet months and a future-dated row) and
`bank-balances-mutations` (220 seeded random queries on a ledger that only reaches back a few
days, keeping the answers small), both on the 2026-06-15 fixed clock with an empty
provider-answer map so a missing historical rate stays missing on both sides.

The remaining P20 aggregation reads run in-process too (`Areas/AggregationMonthly.swift`,
`Areas/AggregationPivots.swift`, `Areas/AggregationQueries.swift`, `Areas/Sankey.swift`): the
dashboard's 6-month history (`GET /api/aggregations/monthly-summary`, always the live
per-(date, currency) path, [[docs/adr/297-totals-come-from-the-ledger|ADR-297]]), the rolling
statistics card
(`average-vs-current`, the observed-month divisor of `countObservedMonths`), the merchant lens
(`recipient-insights`, `recipient-by-year` — transfers always excluded, per-date conversion), the
statistics pivots (`category-pivot` with the ADR-201 owner legs, `recipient-pivot` with its
alias-resolved inclusion narrowing, `tag-pivot`) and the Sankey graph, reconciled in integer
cents. The canonical exclusion clauses (`lib/filterBuilder.ts`) port as `ExclusionClauses`: a
category excludes its subtree through `category_ancestors`, a recipient its whole primary group,
and the query schemas answer the routes' pinned zod messages. The three forecast routes run
in-process (`Areas/ForecastRoutes.swift` over `Forecast/CashflowForecastRoutes.swift`):
the full `computeCashflowForecast` parametrized past the digest's defaults (currency,
exclusions, planned overlay, `history_months`, the MC knobs, `include_backtest`,
`include_breakdown` with the reconciled category breakdown), the rolling window with its
`walkForwardBacktestRolling`, and the accuracy history grouped per method. The stored month
forecast (`cashflow_forecast_mc`) ports with its 6-hour freshness window, the rolling forecast is
kept in memory only ([[docs/adr/302-cached-answers-follow-the-data|ADR-302]]), and the in-process
payload memo skips a repeated simulation
([[docs/adr/273-swift-backend-response-caches|ADR-273]]). The simulation and the backtest need no
database, so `ForecastSimulations` runs them between two reads of the request and other reads go
on meanwhile. The nightly refresh and the warmup of Home's forecast do the same. The corpora are
`aggregations` (39 steps over a two-currency ledger with a missing CHF rate) and `forecast`
(14 steps: the methods route's live and cache-hit answers, its validation 400s, the rolling
window from the 10-day axis to the 60+20-day one, the rolling cache-hit pair and the
accuracy history after the backtests wrote their rows), both on the 2026-06-15 fixed clock with
an empty provider-answer map.

The saved charts of the statistics page run in-process (`Areas/SavedCharts.swift`, opening P21):
the four CRUD routes of `routes/savedCharts.ts` over `saved_charts` and its three membership
tables. The create and update bodies go through the ported zod schemas with their quirks
(`categoryIds` is a required `validateIntArray`, so an absent key answers `categoryIds contains
invalid value: undefined`; null or "" clears a date bound; any value `new Date` cannot parse is
`Invalid date for "dateRangeStart"`, checked by `HTTP/WireDate.swift` (the date-time string format and the legacy month-name
and slash forms), except a date-only text, where Bun trims whitespace and rolls any day 1-31
of a real month that the system engine rejects; the create defaults run before the
`chartType`/`chartVariant` combination rule), a text date bound is written through `ts_date`
as `writePlugin` converts a DATE column (a timestamp keeps its written date, `2025-02-30` is
the 22008 500), the memberships are replaced delete-plus-insert through `json_each` with unique ids
ascending, and a dangling membership id is the service's 400 `One or more selected saved-chart
filters no longer exist.` (`translateMembershipError` matches the mapped foreign-key SQLSTATE,
`database/sqlite/errors.ts`), not the constraint 500 of a later read. The corpora are
`savedCharts` (56 hand-written steps: every validation branch, both combination rules, the
dangling membership, the epoch-number date that reaches the read as a 500, the 404s) and
`savedCharts-mutations` (421 seeded steps over mutated bodies, random ids and random
pagination).

The cross-workspace computes (ADR-098) run in-process (`Areas/CrossWorkspace.swift`, P21):
`POST /api/cross-workspace/rebalance` and `POST /api/cross-workspace/commitment-aware-cash`, the
pure cores of `crossWorkspaceAnalytics.ts` (the deployable-cash clamp, the
shortfall-proportional deployment with its largest-remainder cent reconciliation),
`commitmentAwareCash.ts` (the 90-day end-of-day projection; its `RangeError` is the route's
masked 500) and the rebalance half of `allocationAnalytics.ts` (`CLASSIC_PORTFOLIOS` behind
`Object.hasOwn`, so `toString` stays an unknown model, `foldTargetSleeves`, `normalizeWeights`)
ported as `AllocationAnalytics`/`CrossWorkspaceAnalytics`/`CommitmentAwareCashCore`, over
`crossWorkspaceDataService.ts`'s assembly (the sleeve rollup, the per-currency-partition cash
with unconverted currencies listed, never counted) and `commitmentAwareCashService.ts`'s rate
checks (a missing or stale rate is a masked 500, exactly the messages the service throws). The
wire quirks are pinned by the corpus: a non-string currency means EUR, a truthy non-object
`targetWeights` falls through to `model`, numeric strings coerce as weights, and the
commitment-aware-cash body validates with zod's `path: message` issues
(`reserveFloor: must be a non-negative finite number`). Because both routes are pure computes
with no writes, the `crossWorkspace` corpus (240 steps on the fixed clock — the hand-written
branches plus a seeded fuzz loop over hostile bodies, with fresh, stale and missing rates
seeded side by side) replaces the usual mutations twin, and the plan corpus
`parity/plans/cross-workspace.jsonl` replays the pure helpers directly.

The attachment upload (`uploadAttachment`, the hand-written multipart `POST
/api/attachments/transaction/:id`) runs in-process too: `HTTP/MultipartParts.swift` parses the
recorded multipart form for the parity replay (the app passes the typed file), `AttachmentsArea.upload` answers multer's
own checks in stream order (the file filter, the size limit, an unexpected field, the missing file)
and then the content verification (`fileSniff.ts`'s magic bytes, the extension match) before it
writes the file under `BackendDatabase`'s `attachmentsDirectory` with a random-uuid name and
inserts the row. The corpus carries it as a `multipart` step kind (the recorder's `httpAgent`
sends parts with `.field`/`.attach`), the random uuid of a created `stored_path` as `{{uuid}}`
(compared by form, like a written timestamp; a UUID the request itself sent stays literal), a binary download answer as base64 bytes, and upload
files under the throwaway `ATTACHMENTS_DIR` of a recording; the 10 MB size branch is proven by
`AttachmentUploadTests` (a corpus file may not weigh megabytes).

The Import page's three metadata reads run in-process (`Areas/Info.swift`): the adapter
registry (`getSupportedAdapters`, from `BankAdapters`), the account-label list
(`getInfoBanks`) and the recurring-pattern detector (`getRecurringPatterns`), which is the
full port of `recurringDetectionService.ts` — the compiled Kysely candidate query with the
canonical three-level category resolution, recipient-plus-direction grouping, the interval
grammar (known patterns, then the custom-regular check on the coefficient of variation),
the last-three-pairs amount-change report, the planned-payment coverage probe, and the
stable confidence sort. The area's corpus records on the fixed clock
(`sub_interval(today(), '3 years')`); the service's 3-minute result cache does not port
(the corpus is deterministic without it). The transaction count
(`getTransactionCount`, `P21`) joins them in `Areas/Info.swift`: one `count(*)` over the
active transactions with the optional exact-FK account filter, `assertOptionalId`'s
branches ported verbatim (absent or empty means no filter, a repeated key is Express 5's
array and 400s, and only an ASCII-digit number from 1 to 2147483647 passes), so the
`info` corpus grew the route's 17 hand-written steps over the same seed.

The Belgian deduction-type candidates (`getDeductionCandidates`, P21) run in-process too
(`Areas/DeductionCandidates.swift`): the name-token classifier of
`services/tax/deductionClassifier.ts` (NFD-decomposed, diacritics stripped, split on every
non-alphanumeric, with the group-insurance rule first and the deliberately ambiguous words
answering null) over the year's outflows — the enriched `getAll` projection with the
effective category id and the three-level category-name resolution, rolled up per deduction
type with the contributing categories nested, the owner split (`me` takes the rounding
remainder) and the two-partner attribution. `assertOptionalYear`'s contract is pinned by the
corpus (`2025abc`, `2025.0`, `+2025`, a repeated key and `parseInt` overflow all 400; a spaced
`%202025%20` and the distinct `year[]` key pass), and the route's graceful degradation (empty
candidate list) answers any service failure. The `deductions` corpus (18 steps, its own seed:
one category per deduction type plus deliberate misses, accounts with the three owners,
outflows across 2025/2026 and the inactive/income/out-of-year skips) and the plan corpus
`parity/plans/deductions.jsonl` (73 classifier cases: every word set and phrase, the
precedence overlaps, the tokenizer's punctuation and diacritics) hold the replay.

The insights digest stack (`getInsightsDigest`, `getInsightsCount`, `dismissInsight`, P21)
runs in-process (`Areas/Insights.swift` plus `Forecast/CashflowForecastRoutes.swift`): the digest
answers the subscription-creep findings (the recurring-pattern detector reused through
`InfoArea.detectRecurringPatterns`, filtered by the dismissal records and capped to five
per list by confidence), the category outliers (the day-1..N like-for-like window over six
prior months, median and MAD, modified z 0.6745 with the near-zero-MAD floor, and the
dismissal suppression with the 14-day window, the +0.5 re-alert margin and the
latest-dismissal-wins rule), and the cash forecast insight (the primary method's month-end
projection with the p10/p90 bands, the moved-significantly margin and the `alert` prominence),
all degraded to an empty digest on any failure as the TS route does. The count answers the
singleton `insight_digest_state` row: ready with the persisted count while the dirty version
matches and the 216-hour freshness holds, pending or unavailable otherwise. The forecast
orchestrator behind the insight is the P20 `computeCashflowForecast` port pared to the
digest's defaults: the four grouped queries with the 36-month history window, the per-day
Decimal aggregation through the rate converter, the point methods, the ensemble and the two
Monte Carlo methods, the walk-forward backtest with its per-method accuracy upserts, and
the `cashflow_forecast_mc` cache (6 h TTL, unique on user/month/filter hash) — the accuracy
rows the first digest writes change a recomputation's ensemble weights, so the DB cache is
load-bearing and ports, while the detectors' 3-minute in-process caches cannot expire under
the frozen replay clock and stay out. The corpus (22 steps, its own seed: weekly/monthly
recipients with a mid-year price change, a spiked groceries month against a regular
baseline, salary history for the forecast) keeps every count step behind a digest step
because the route's background-refresh race cannot be recorded deterministically, and
pins the dismissal union's zod messages, the 404 probes and the partial-index upserts.

The four Belgian tax routes run in-process (`Areas/BelgianTax.swift` plus
`Tax/BelgianTaxDashboard.swift`, P22): the stateless household computation
(`computeBelgianTax`: the settings value schema wrapped in a strict object, the shared
engine's result and calculation), the stored-settings overview (`getBelgianTaxOverview`:
one settings read carries the household, snapshots, metadata and CAS baselines, the v1/v2
hydration of `BelgianTaxSettings`, and the frozen-first figures), the recorded-income
dashboard (`getBelgianTaxDashboard`: the overview plus the monthly summary and category
pivot of P20 through their data builders — not their envelopes — the portfolio
transactions restated at their own dates' rates (`transactionDateFx.ts`, the stamped
`fx_rate_to_eur` else the historical index, a row without a dated rate keeping its own
currency), the latest-rate converter for what a dated rate cannot cover, and the pure
`buildTaxDashboard`/`buildDashboardSuggestions` ports: the per-month income by selected
categories, the owner legs, the frozen proration `totalPIT * gross / frozenGross`, the
per-year PIT previews through `householdForRecordedIncome`/`applyProfileV1PatchToHousehold`,
the yearly/monthly chart series with raw-number accumulation as the web chart, the
recorded portfolio taxes through the decimal type, the partner attribution, the frozen
filing year cards, the breakdown rows read from the stored result so a frozen filing keeps
its recorded figures, and the unconverted currencies/figures flags), and the portfolio tax
dashboard (`getBelgianPortfolioTaxDashboard`: the canonical summary built twice with the
new `throughDate` filter for the tax year's realized gain, the first 500 investment
metadata rows without an activity filter as `getAllWithCount({active: false})`, the listed
investments' transactions of the viewed year, the dated restatement, and `PortfolioTaxDashboard`
over the stored adjustments and classifications with their setting records). The routes'
zod shapes — the four-digit year (the plain pattern of the overview, the 1900..2200 bounds
of the dashboards), the three-letter upper-cased currency, the excluded id lists, the
Bun-date then calendar date bounds, the retired `start`/`end` aliases — and the stateless
compute's issues are pinned by the `belgianTax` corpus (33 steps, its own seed: a household
v2 with partner B and an income-source category, a 2024 snapshot with a frozen filing,
USD portfolio rows with a stamped and a dated rate, transactions across the owner accounts
and both tax years). The area records with provider fetches blocked, so the dated rate comes
from the seed rather than a live ECB history. The portfolio dashboard deliberately converts the
euro thresholds, the dividend exemption and the manual taxes and fees into the display currency
(Astra report 1, findings 5 and 34) where the TypeScript route leaves them in euros, so the
corpus has no non-EUR portfolio dashboard case; `AstraReportBackendTests` covers the conversion.

The analysis catalog runs in-process (`Areas/AnalysisCatalog.swift`, the first P23
sub-phase): the approved datasets, their fields, measures and joins, plus the six
financial service datasets of `FINANCIAL_ANALYSIS_DATASETS`. The answer is static —
no request input and no database read — so the empty-seed `analysisCatalog` corpus
(one catalog read) pins the whole shape: the four base datasets with the date buckets
the catalog constructor appends (`day`, `week`, `quarter`, `year` after a dataset's own
fields), the measures' currency markers, the many-to-one account joins, and the
financial fields' column metadata (`unit`, the stock columns' `temporalKind: stock` and
`aggregation: last`, `broker-history`'s `requiredTimeGroups: [account_key]`) with a
`count` measure and the avg/min/max(/sum) measures the `nonAdditive` set shortens. The
execution, drill, pivot and extension routes stay on Bun until the sandbox executor
lands.

The saved-analysis reads and the delete run in-process too
(`Areas/SavedAnalyses.swift`, the second P23 sub-phase): the list
(`updated_at` descending, the optional `workspace` enum query whose zod issue answers
`workspace: Invalid input`, including the array a repeated key builds), the joined read
of one analysis (the current definition version inner-joined, the last successful run's
result left-joined, the stored jsonb documents echoed as `JSON.parse` reads them), the
version history (`version` descending, a legacy version's state null, a missing
analysis answering the empty list) and the delete (204, the 404 without a row, the
version and run rows cascading). The create, update, restore and run routes stay on Bun
until the definition contract sub-phase: they write what these reads echo. The
`analysisSaved` corpus (13 steps, its own seed: three analyses across the workspaces,
one with a failed refresh and a recorded error, one with a successful run's result, two
versions per analysis including a legacy one without state) pins them.

The saved-analysis writes run in-process too (`Areas/SavedAnalyses.swift` with
`Analysis/VisualCompiler.swift`, `Analysis/DefinitionContract.swift` and
`Analysis/ScenarioModel.swift`, the third P23 sub-phase): the create builds the
definition contract document through the compiled plan (`buildDefinition`: the metric
calculations and visual-plan source, the custom SQL source with its visual origin, the
formula calculations and their row-scope result columns, the reporting parameters with
the app-zone today), validates it against the contract (the zod issue array of the
corpus's classes, byte for byte: the identifier pattern, the string size, the value-type
enums, the unit rules, the typed-value defaults and the rounding bound) and writes the
row with its first version and state; the update adds the next version behind the
`expectedVersion` check (the 409 conflict and the 404 of a missing analysis carrying
`INVALID_ANALYSIS_REQUEST`, as `inputError` maps them), and the restore replays a
recorded version's definition and state, refusing the legacy version without state. The
scenario model's join bindings run in full; the schema's own structural issues and the
definition-level superRefines stay with the full contract port, and `runSavedAnalysis`
waits for the executor. The `analysisSavedWrites` corpus (27 steps: five creates across
the query modes, the zod and contract rejections, the update conflicts and the restore
paths) pins them.

The AI edit proposals run in-process too (`Areas/AnalysisProposals.swift`, the fourth P23
sub-phase): `previewAnalysisProposal` and `applyAnalysisProposal` parse the strict
proposal schema (`aiAnalysisEditProposalSchema`), rebuild the saved analysis's editable
shape from its stored definition (`visualPlanFromSource`, `querySpecFromDefinition`), run
the RFC 6902-like pointer walk over a JSON clone of it (own keys only, the forbidden
prototype properties refused, in-range array indices, `-` appending, `replace` needing
the key, `remove` on `-` taking the first element as `splice(NaN)` does), and build the
definition the result would write — validated, with the version checks answering the
409 `ANALYSIS_VERSION_CONFLICT` and a missing analysis the 404. The apply writes through
the update route the saved writes port serves. The `analysisProposals` corpus (12 steps over a
saved analysis the real create service seeded: the pointer errors, the schema
rejections, the version conflicts and the applied version history) pins them.
`generateAnalysisProposal` runs in-process too (P29, `registerGenerate`, registered once the AI
stack exists): the route's body schema, the saved-analysis lookup, one Ollama chat with the
tuner's window, the chat model's residency and `format: "json"`, the strict edit contract the
model's JSON must meet, then the same preview. A failed call or an answer outside the contract is
the 502 `BAD_GATEWAY` whose message the production handler masks. The
`analysisProposalGenerate` corpus and its mutations pin it; a proposal that leaves the
definition unbuildable fails inside the preview's `__buildDefinition` with texts the shared
preview port does not reproduce, so those answers are not pinned.

The monitor CRUD runs in-process too (`Areas/AnalysisMonitors.swift`, the fifth P23
sub-phase): the list with the latest observation embedded as the LATERAL join's
`json_object` built it (the jsonb columns as JSON, `checked_at` as the stored text, the
table rows' as the reader's date), the threshold and dossier creates with their target,
frozen and declared-numeric-column checks, the patch with its condition-change resets
(`next_due_at`, the pending episode fields, `condition_revision`), the observation
history and the notification inbox with its idempotent read and unread count. The
production error handler answers the service's decorated plain errors generically, and
the threshold schema's decimal refine crashes past its failed regex — the 500 the corpus
pins — so the port answers the status's generic message for every service failure.
The check runs in-process too (`Analysis/AnalysisMonitorChecks.swift`): the lease claim
(`add_interval`-bound expiry, the disabled/missing distinction of a failed one), the two
inspections — the saved-analysis run through the ported `runSavedAnalysis` (the run id it
tags a re-thrown failure with, the definition-version and declared-column staleness, the
one-row numeric classification with its `partial` reason codes) and the research dossier's
canonically-keyed, id-sorted sha256 evidence hash — and the observation state machine:
the baseline a first complete observation writes, the threshold crossing with its
episode key and notification (the cooldown that follows, the episode already handled),
the pending signature, and the run row the check leaves behind with its
`next_due_at`/lease bookkeeping. `checkDueAnalysisMonitors` claims at most four overdue
rules per tick; the 60-second interval itself is app-level startup wiring the native app
attaches. The `analysisMonitors` corpus (34 steps: the pagination issues, seven creates,
the patch paths, the history, the inbox, the deletes, and the check — the multi-row
analysis that cannot prove its condition, the crossing trigger with its notification,
the baseline, the dossier evidence hash, and the disabled and missing ids) pins them.

The bounded extension operations run in-process too (`Areas/AnalysisExtensionsArea.swift`
with `Analysis/AnalysisExtensions.swift` and `Analysis/AnalysisWorkbench.swift`, the sixth
P23 sub-phase): the `/extensions/evaluate` route validates its loose schema (the operation
enum, the rows as records, the columns, the unions) and dispatches to the six operations —
`prepare` with its convert (the per-row `scalar`, `onError: "null"` recording the failed cell
as an error), lookup/merge (the key type checks, the duplicate input key, the default
prefixed bindings, the unit scope imports, `requireMatch`), append (the column identity and
unit JSON equality), calculate (one row-scope formula through the ported engine, its unit
column appended), unpivot and pivot (the first-seen categories, the group slots, the missing
contributor errors, the aggregate spellings); `time` with the calendar buckets and JavaScript
`Date` component rollover (`CalendarDate`), the filled periods, previous/yoy/change/
rolling/cumulative series and the stock-measure aggregation checks; `scenarios`, `sensitivity`
and `goal` over the formula model (the identifier and combination limits, the summary-outcome
requirement, the bracketed bisection with its converged, not-bracketed, iteration-limit and
evaluation-error answers); and `formulas`, where the workbench pipeline runs first
(`AnalysisWorkbench.apply`) and the dispatcher shapes the answer's columns, window, coverage
and transformation fields. The engine's own rejections answer as `INVALID_ANALYSIS_EXTENSION`
and its invariant breaks as plain `INVALID_ANALYSIS_REQUEST`; the engine's schema errors
(duplicate formulas, cycles, bad tokens) keep their own codes. The `analysisExtensions`
corpus (53 steps: every step type, the six operations, the workbench path and the route
schema's issue messages) pins them.

The analysis SQL sandbox is ported too (`Analysis/AnalysisSandbox.swift`): a fresh
in-memory SQLite connection with every Vision SQL function registered (the clock seeded
from the request's start), the approved views copied as `vision_analysis.<view>` over
per-row `vision_sandbox_tick` deadline checks, `query_only` on, and exactly one read
statement run through `SQLStatementScan`'s rewrite with the prepare tail refused.
SQLite's progress handler and a long regular expression check the same 5 s deadline and the
cancel, so a statement that reads no copied row stops too. The
result columns' kinds come from the hint a name carries, else the declared type SQLite
reports through the view (the copied column's own kind; a `TEXT_ARRAY` copy of
PostgreSQL `integer[]` is told apart by its name — Apple's SQLite library does not
export the column-origin metadata node:sqlite reads, and the declared type identifies
the same column), else from the page's values. The `analysis-sandbox.jsonl` plan corpus
(32 requests: every column kind, the hint aliases, parameters, paging, the
`Infinity` specials and the read-only rejections with their SQLSTATEs) pins it,
replayed by `AnalysisSandboxParityTests`.

The execution routes run in-process too (`Areas/AnalysisExecutionArea.swift` with
`Analysis/AnalysisExecutor.swift`, `Analysis/AnalysisFinancialDatasets.swift`,
`Analysis/AnalysisPivot.swift` and `Analysis/SavedAnalysisRuns.swift`, the seventh P23
sub-phase): `/execute` compiles the visual plan (`Analysis/VisualCompiler.swift`) or takes
the SQL, runs it through the executor's view copies (`referencedViews` of the declared
datasets, `copyView` with the `::bigint`/`::text` stored-value hints, the in-process
sandbox instead of the child-process slot and its queue) or the canonical financial
service (`strictDatedConversion` over the stored decimal rates, the partitioned
portfolio core behind positions with their FX and quote coverage), applies the
scenario-model and workbench pipeline over the result, and the formula model last;
`/cancel/:requestId` refuses a job the registry does not hold (`not-running`) or marks
one cancelled, which stops it before its sandbox starts or while its statement runs;
`/drill` rebuilds the plan of a result row
(the fixed primary keys, at most eight of the dataset's fields, the `is-null` filters of
absent group slots); `/pivot` re-aggregates the complete filtered source per level, in
SQL (`UNION ALL` over the compiled levels) for the sandbox datasets and in the canonical
service for the financial ones, with the `currency`/`investment_id` partitions the
percentages need; and `/saved/:id/run` bookkeeps the run row, executes the definition
(`runtimeRequest` over the stored definition and parameters), finalizes the stored
result (the workbench and formula model, `sourceResult` when a transformation ran) and
answers the updated analysis. `benchmark-history` reads the chart
`researchAggregator.fetch("chart", …)` answers: the executor runs inside a synchronous
database session, so every entry point (execute, drill, pivot, the saved run, the monitor
check and the monitor scheduler, on the envelope routes and the native service) fetches the
plan's chart first through `AnalysisFinancialDatasets.withBenchmarks` and hands it in as a
task-local value. A scenario model with joined inputs runs `applyAnalysisScenarioModel`
(`Analysis/ScenarioModel.swift`): the strict `analysisScenarioModelSchema` with its
refinements, the binding rules, and the typed left joins, before the workbench on both the
execute route and the saved run (Astra audit-102 #51 and #55). The `analysisExecution` corpus (28 steps: the SQL and visual modes with
the workbench keys over the result, the read-only rejections, the financial datasets
with FX conversion and coverage, the drill, both pivots, the saved run with its stored
result, and the cancel rejections) pins them, replayed by `ParityTests`'s
`analysisExecution`.

The watchlist runs in-process (`Areas/Watchlist.swift`, the first P24 sub-phase): the
list (`getAllWithCount`: the asset-class filter behind `singleQueryValue`'s bare
`asset_class must be a single value`, the clamped `limit`/`offset` of
`parsePagination` with `maxLimit: 5000`, newest first, the window's full count), the
create and patch through the loose body schemas (`nameField`'s empty-name message and the
200-character bound, the `symbol`/`price_provider_id` width bounds, `priceField`'s
`Number()` coercion with the finite/range messages and the zero-target rejection,
`assertCurrency`'s upper-cased ISO code, the `asset_class` enum, the raw-body presence
rule answering `name, asset_class, and target_price are required` before any field rule,
and the patch's explicit `added_price cannot be updated after creation`), the repository's
`|| null` coalescing, the NUMERIC writes through the driver's canonical decimal text
(`vision_numeric(?, 18, 6)`, so `200.1234567` stores as `200.123457` and a loose `name: 123`
bounds as the double's `123.0` text), the patch allow-list with `updated_at` in the
statement, and the 404s of a missing row. The `watchlist` corpus (26 steps: the list
filters and pagination clamps, the create shapes and their rejections, the multi-issue
join, the patch paths, the delete and its 404) pins them.

The market lookup runs in-process too (`Areas/MarketLookup.swift` plus the `search`/`quoteSummary`
additions to `Prices/YahooClient.swift`, the second P24 sub-phase): the four thin routes over
`marketLookupService.ts` — the symbol search (the quotes' `looseString` narrowing with the
`shortname || longname` fallbacks and the `UNKNOWN`/empty defaults), the batch quote (the
union of the string and the array a repeated `symbols` key builds, the trim-and-filter
split, the per-symbol cache with its 60 s TTL and the in-flight coalescing, the
`detail=basic` price-only mode, and the graceful per-symbol drop), the chart (`rangeToDate`'s
calendar boundaries in the app timezone — the day offsets, the month/year arithmetic
`Date.UTC` carries, `max`, and the one-month fallback — over the client's chart call with the
route's interval), and the news feed (the `SPY,QQQ,DIA` default, `parseInt`'s
`nonZeroOr(20)` capped at 50, the first ten symbols' searches, the `providerPublishTime`
date-time coercion ×1000, the `pickBestThumbnail` last-resolution rule with the
`http://`/`//` upgrades, the title dedup, the newest-first sort and the cap). The Yahoo
crumb chase now mirrors the lib exactly: the cookie page must yield a `set-cookie` header
(the lib's `No set-cookie header present` failure) and `getcrumb` lives on `query1`, so a
corpus whose stubs carry no cookies degrades every quote to the dropped symbol on both
sides. The `market` corpus (20 steps over the stubbed provider URLs: the search shapes, the
quote modes and rejections, two chart ranges with the null-close filter and the missing
currency key, the unknown range's fallback, the news dedup/sort/thumbnail paths and the
count fallbacks) pins them; the full quote's summary merge (the module precedence order, the
consensus buckets, the ten analyst actions with their coerced dates) has no crumb-carrying
stub, so it stays covered by the Swift unit tests rather than the corpus.

The research provider keys run in-process too (`Areas/ResearchProviderKeys.swift`, the third
P24 sub-phase): the Settings surface of ADR-079 over `provider_api_keys` — the fixed roster
with its labels and environment variables, the effective key through the Settings override
before the environment, the masked `••••1234` answers that never carry a full key, the
override map hydrated from the table once per backend (the TypeScript startup's `hydrate`),
the upsert behind `researchSetProviderKey` with the route's trim-and-non-empty rule and the
`Unknown keyed provider` refine, and the idempotent 204 delete. The `providerKeys` corpus
(12 steps: the roster, the masked set and clear, the rejections of an unknown provider and
every bad `api_key` shape) pins them.

The research dossiers run in-process too (`Areas/ResearchDossiers.swift`, the fourth P24
sub-phase): the local, versioned dossiers of `services/researchDossierService.ts` — the
strict content schema over the Zod engine (the trimmed non-empty bounds, the calendar-date
pattern-and-refine pair, the offset datetime, the UUID and digest formats, the evidence and
link caps, the strict objects' `Unrecognized key` issues, the defaults, and the
`<path>: <message>` join the 400 `INVALID_DOSSIER` carries), the evidence ids assigned at
`normalizeContent` with the duplicate refusals, the document provenance checks (the
unchanged-snapshot exemption, the unavailable source and the version/digest/passage
mismatches of `DOSSIER_SOURCE_MISMATCH`, and the save-time pinning of a live citation's
version and digest), the live link resolution (`categories`/`investments`/`saved_analyses`
labels, the `INVALID_DOSSIER_LINK` refusal) with the unavailable links kept after the live
ones by their continuing ordinals, the versioned writes with the `expectedVersion`
conflict (409 `DOSSIER_VERSION_CONFLICT`), the restore through its recorded snapshot, and
the two JSON exports under `schemaVersion: 1`. The `researchDossiers` corpus (31 steps: the
coerced list query with its NaN/int/bounds messages, the summaries with the
`content_json->>` projection, both exports, the hydrate with live and deleted link
details, the create shapes — trimmed, full with the pinned citation, and the eight
rejections — the update and its conflict, the restore paths, and the delete) pins them; the
random ids and the written timestamps compare by form, as the tokens do.

The research reads run in-process too (`Areas/ResearchReads.swift` over
`Research/ResearchStack.swift`, the fifth P24 sub-phase, with the scorecard riding it): the
provider-agnostic research surface of ADR-079 — `researchSearch`, `researchChart`,
`researchAnalyst`, `researchNews` and `researchScorecard`, one endpoint per capability-map data
type, each answering the unified envelope with its provenance `meta` (`provider` and `source`
beside the request id, which the envelope now merges as `wrapResponse` does). The stack is the
TypeScript's whole research layer: the type-aware TTL cache (`researchCache.ts` over the wall
clock, its keys and TTLs exact), the quota governor with its in-memory minute buckets and the
`provider_quota`-backed day counters (`tryReserveDay`'s atomic upsert, failing closed), the
static capability chains, and the race-to-first aggregator with its in-flight coalescing, its
field-level fundamentals merge (FMP preferred, nulls and non-finite numbers never clobbering)
and its `provider_health` recording. The five keyed providers (Twelve Data, Finnhub, FMP,
Alpha Vantage, FRED) run their own HTTP calls (`Research/KeyedResearchAdapters.swift`, Astra
audit-102 #70) with the TypeScript method sets, URLs and normalized shapes: without a key
they answer `requireProviderKey`'s own error before any request. A recording cannot carry a
key, so `AstraAudit102PortTests` pins them over stubbed answers instead of a corpus. The Yahoo adapter rides the ported client (the search shaping,
the chart's `rangeToDate` calendar boundaries in the app timezone, the news pipeline with its
publish-time coercions and last-resolution thumbnail rule), and the pure
`fundamentalsScorecard.ts` engine (the sixteen rules with their stable `code`/`reasonKey`, the
penalty score and the worst-first flag order) answers for a live merge. The `research` corpus
(23 steps: the search shapes with the repeated-key first value, the live/cache/unavailable
provenance, three chart ranges with the null-close filter and the null high kept, the missing
currency key and the symbol fallback, the ignored `provider` param, the degraded analyst and
scorecard paths the cookie-less stubs pin, the news pipeline with the raw-wrapped and
unparseable publish times, and the `symbol parameter required` rejections) pins them — the
crumb-dependent quote paths stay degraded on both sides, exactly as the market corpus's do.

The macro routes run in-process too (`Areas/ResearchMacro.swift` over
`Research/MacroCatalog.swift`, the sixth P24 sub-phase): the macro vertical of ADR-082 —
`researchMacroSearch` and `researchMacroSeries`. The search fans out over the keyless macro
providers' curated catalogs and UNIONs them (never a race), each entry matched by the
AND of its terms over the title, region and keywords, and the empty query answering the bare
live shape. The series fetch is provider-pinned (no fallback chain) behind the route's own
provider enum and per-provider seriesId shape guards, and the adapters behind it parse the
Eurostat JSON-stat single-series payload (both the id→position map and the dense array index
forms, `num`'s coercion skipping nulls and `NA`, the period ladder of `macroRange.ts` —
`YYYY`, `YYYY-MM`, `YYYY-Qn`, `YYYY-Sn`, `YYYY-MM-DD` — and the range trim anchored on the
last observation) and the DBnomics envelope (the `period_start_day` dates, the `NA` skips,
the series-name and `@frequency` fallbacks, the `series not found` refusal). The titles fall
back from the catalog entry through the payload's own label to the seriesId, and an
unavailable fetch answers the route's stable `{ provider, seriesId, title, points: [] }`
shape with the provider it was pinned to. The `researchMacro` corpus (18 steps over the
stubbed Eurostat and DBnomics URLs: the catalog searches with their cache hits and multi-term
matches, both JSON-stat index forms, the 1y trim against the 5y default, the dbnomics date
and string-value handling, the not-found series, FRED's key-gated refusal, and the provider
and seriesId rejections) pins them.

The portfolio forecast runs in-process too (`Areas/ResearchForecast.swift`, the seventh P24
sub-phase): ADR-081's `researchPortfolioForecast`, the Monte-Carlo projection of the portfolio's
value, on-demand and never persisted. The pure core (`Forecast/PortfolioProjection.swift`,
the seeded PRNG, both simulators, the flow-adjusted returns and the quantile aggregation) was
already Swift; what the route adds is its own input assembly — the snake_case-only body with
its lenient `Number()` knobs, the effective horizon both cross-field rules read (the schedule
bound and the goal-month/target pair, with their recorded messages), the clamps and fallbacks
the service applies — and the dependencies: the portfolio summary (`totalPortfolioValue`,
`totalInvested` and every holding's identity, symbol, asset class and value), the value
snapshots the drift and volatility come from, today in the app timezone, and the forward view
through the aggregator's quote/analyst/fundamentals fetches for every eligible holding, whose
absence (a cookie-less corpus cannot serve the crumb-dependent adapters) leaves the
projection on its historical drift exactly as the TypeScript's does. The `researchForecast`
corpus (10 steps over a seeded portfolio: both simulators, the goal month with its target
probability, the contribution schedule, the forward blend without a forward signal, the
insufficient history of an unseeded currency, and the cross-field rejections and the
NaN/coercion fallbacks) pins them.

The research mappings run in-process too (`Areas/ResearchMappings.swift`, the eighth P24
sub-phase, pass 3 of the research stack): the cross-provider symbol map of ADR-079 —
`researchListMappings`, `researchSaveMappings`, `researchDeleteMapping`,
`researchResolveMappings` and `researchAuditMappings` — the fool-proof anchor against silent
wrong-instrument merges. The table CRUD mirrors `instrumentProviderMapRepository.ts` (the
provider-ordered list, the upsert behind the `(instrument_key, key_type, provider)` conflict,
the idempotent hard delete, the `verified_at` stamp), with the canonical timestamps the row
schema emits. `resolve` walks the raw search chain with the stored and held providers appended:
a confirmed stored mapping wins, a held provider is pre-seeded confirmed (the investment's
`price_provider`/`price_provider_id`, never re-searched), the unkeyed answer from the store or
`unavailable`, and a live search proposes the first hit with its candidates capped at five — the
`investment_id` guard keeps the exact-id semantics `assertOptionalId` established. `audit`
quotes every mapped, quote-capable keyed provider and flags the currency mismatches and price
outliers beyond five percent of the median; the cookie-less corpus pins the yahoo quote's
recorded fetch-failure text, the crumb chase's own passthrough. The `researchMappings` corpus
(32 steps: the lists of both key types, the resolve shapes — held, stored, live, erroring and
refused — the save with its zod issue texts and upsert shapes, the audits, and the deletes with
their id rejections) pins them.

The AI conversation CRUD runs in-process (`Areas/AiChat.swift` + `AI/AiChatRepository.swift`,
the first P25 sub-phase): the five routes of `routes/ai.ts` over the `ai_conversations` and
`ai_messages` tables — the bounded list (default 50, cap 200, `updated_at` newest first with
the window's full count), the create with its loose title/model schema (an empty title is
allowed, only type and the 200-character cap are checked; an explicit null model is the
schema's own 400), the read with the presented tool rows (`toolResultPresentation` of the
shared utils adds the card inference — rows, columns, axes and the pie sectors — only on the
outgoing paths, never to what the model replays), the rename (trim, collapse, 60-character
cap with an ellipsis) and the delete with its cascading messages. The case-insensitive UUID
check of the router keeps any-case ids, and the `aiConversations` corpus (23 steps: the list
variants, the create shapes, the presented read, the renames and the deletes) pins them. The
chat routes themselves arrive with the chat sub-phase; JSON `POST /api/ai/chat` is not in the
native client's allow-list and stays on Bun.

The AI model routes run in-process too (`Areas/AiModels.swift` over `AI/OllamaClient.swift`,
`AI/ContextTuner.swift` and `AI/AppleFoundation.swift`, the second P25 sub-phase): the Ollama
REST client with its loose response schemas and error normalization (the unreachable, the
HTTP error with Ollama's own `error` detail, the non-JSON and oversized bodies), the context
tuner of ADR-248 (the 4k/8k/16k/32k buckets, the RAM-share ceiling with the weights and the
f16 KV-cache bytes from `/api/show`, the loaded window that never steps down, the 10m/2m
residency with the quarter-of-RAM unload), and the Apple Foundation wrapper of ADR-246 (the
helper that speaks the Ollama chat format over stdin/stdout, with the 4,096-token trimming of
`fitForAppleModel`, and one model session per chat, see
[[docs/adr/291-one-apple-model-session-per-chat|ADR-291]]). `getAiStatus` answers the normalized health probe (never throwing),
`getAiModels` the installed models, and `warm`/`release` the best-effort residency hints that
answer 204 whatever happens — registered before the enabled check, so a disabled chat is a
no-op. `getAiModelFit` reports the machine's total memory, which no corpus can pin across
hosts, so `AiModelTests` pins it (and the tuner's arithmetic) with an injected memory instead;
the `aiModels` corpus (10 steps: the unreachable, the lists, the upstream 502 with its masked
production message and `ollamaCode` detail, and the residency hints) pins the rest. The
corpus stubs the loopback Ollama URL the way a deployment points `OLLAMA_URL` at the real one
(the recorder grew a per-area `env` for it).

The chat turn runs in-process (`Areas/AiChat.swift` over `AI/Chat/`, the third P25 sub-phase):
`POST /api/ai/chat/stream` — the hand-written `AIChatStreamRequest`, an operation the generator
has no route for and the client calls by path — answers the whole SSE text of one turn for the parity replay; the app's chat reads the same
turn as typed events through `BackendAIChatService` (ADR-275 phase 3). The area is
`routes/ai.ts` phase by phase: the chat body schema with its joined 400s before the headers, the
`createSseWriter` frames after them (`user_message`, `token`, `tool_call`, `tool_result`,
`complete`, `error`, with the flush padding first and the service failures riding the `error`
frame). `AI/Chat/AiChatService.swift` is `runChatTurn`: the conversation ensure with its
default-title rename and model override, the per-conversation turn queue that keeps a retry
behind the original append, the retry replay from the history before the interrupted turn, the
ADR-110 \u00a74 server-side pre-call, the tool-call loop with its six-iteration cap and `error`
fallback row, and the NDJSON deltas of `chatStream` as `token` frames. The prompt shaping
(`AI/Chat/AiChatPrompts.swift`), the tuned request plan (`AI/Chat/AiChatPlan.swift` over the
context tuner) and the tool dispatcher (`AI/Chat/AiChatTools.swift` with the expense, planned,
portfolio, research and tax domains of `AI/Chat/AiTools*.swift`) mirror their TypeScript modules
over the same repository. The SSE answer is compared byte-for-byte, so the wire rows
(`AiChatRepository.Message.wire`, the presentation of `AiToolPresentation.js`) keep the
TypeScript objects' own key order, and the recorder masks the server-generated UUIDs of an
event-stream answer exactly like a JSON answer's. The `aiChat` corpus (16 steps: the body
schema's 400s, the unknown-conversation and retry error frames, the retry replay with its
persisted row read back, the plain streamed turn, the default-title rename with the model
override, the pre-call digest, the unreachable Ollama and the iteration-cap tool loop) records
the raw SSE text under the area's fixed clock.

The research AI routes run in-process too: the documents of `Areas/AiResearchDocumentsArea.swift`
(`listAiResearchDocuments`, the multipart `createAiResearchDocument`, `deleteAiResearchDocument`)
over the ingest of `AI/AiResearchDocumentRepository.swift` — the fatal utf-8 decode, the
entity-aware HTML cleaner, the markdown-heading sections, the passage assembly around the
1800-character target, the duplicate and version rules of the single transaction, and the
degradation to unembedded passages when the embedding model is not configured — and the
investigations of `Areas/AiInvestigationsArea.swift` (`createAiInvestigation`, `getAiInvestigation`,
`resumeAiInvestigation`, `cancelAiInvestigation`, `deleteAiInvestigation`) over the plan, the step
execution, the evidence collection and the synthesis of `AI/Chat/AiInvestigationService.swift` with
the job and step rows of `AI/AiInvestigationRepository.swift`. The jobs the create and the resume
start run beside the answered row, exactly as the Bun backend's background task has finished by
the time the next request reads the job; the resume's clarification and scope guards keep the
middleware's forwarded-4xx shape (400 "Bad Request" with `VALIDATION_ERROR`, 409 "Conflict" with
`CONFLICT`), and a synthesis failure falls back to the partial answer with the `NETWORK_ERROR`
detail the corpus pins. The `aiResearchDocuments` corpus (18 steps) and the `aiResearch` corpus
(34 steps) both record under the fixed clock against the stubbed loopback Ollama; a created job's
random id never reaches a later step's path, so the corpus seeds the jobs it resumes with fixed
ids instead. The fuzzing twins cover what the hand-written steps did not choose: the
`aiResearchDocuments-mutations` corpus (380 steps) mutates the multipart fields, the file
names, the content types and the uploaded bytes, and the `aiResearch-mutations` corpus
(380 steps) mutates the strict request, resume and scope bodies over the seeded jobs — the
public research modes stay on their validation errors there, so every job the corpus runs
stays local-only against the stubbed Ollama. GET `/:id` of the documents and
`GET /investigations` are not in the native client's
allow-list and stay on Bun, like JSON `POST /api/ai/chat`.

The investigation screen uses `BackendAIInvestigationService` instead of these routes. Starting or
resuming a job answers at once, and `AI/Chat/AiInvestigationRuns.swift` runs it in the background.
The screen reads the job until it reaches a state in which it stops. Every run therefore leaves such
a state behind, also when it fails or is cancelled. A cancellation stops the running model request, a
resumed job goes back to `queued` before the answer, and deleting a job stops its run.

The admin database routes run in-process (`Areas/AdminDatabase.swift`, the first P26
sub-phase): `adminGetTableSchema`, `adminGetTableRows`, `adminMutateTableRows` over
`services/dbEditor.ts`, and `adminDatabaseVacuum` over the maintenance half of
`routes/admin.ts`. Identifiers resolve against SQLite's catalog before they reach SQL text
(`resolveIdent`), reads accept only the structured parameterized `filters[]` (a raw `where`
answers the removal's 400), and the values are written through the storage functions of
their declared type with PostgreSQL's input coercion (the int ranges, the boolean words,
the uuid and array forms, the date prefix). The rows answer carries the driver's own read
semantics per declared storage (a boolean, a millisecond ISO timestamp, a parsed jsonb, a
bigint as decimal text), the row-version `__xmin` token (sha256 of the
`quote(col) || ','` text), and the base64url cursor the next page replays — byte-identical,
including the cursor context's sha256 `filters` digest, which is why the corpus's cursors
and `__xmin` tokens are hard-coded digests of the seeded rows. Writes run in one
`BEGIN IMMEDIATE` transaction with the loaded `__xmin` compared first (a mismatch is the
409, never a silent overwrite), and the driver's SQLSTATEs map to the same friendly errors. VACUUM runs outside any transaction on the actor's serialized session, then
ANALYZE and `PRAGMA optimize`, and stamps the process's `last_vacuum`/`last_analyze`
bookkeeping. The filters parameter parses through `HTTP/WireJSON.swift`, which names a malformed
one's first error as the engine's JSON parser did, so it answers the same `JSON Parse error: …`
message. `GET /api/admin/database/stats` reports
the host's own database file bytes and its dbstat page accounting, which no corpus can pin
across hosts, so it is exempt from the corpora (like `getAiModelFit`) and pinned by
`AdminDatabaseTests` instead: `prettySize`'s vectors, the catalog's table list, the counts,
the maintenance bookkeeping and the sort order. The `adminDatabase` corpus (62 steps) and
its mutations corpus (523 steps) cover the rest, replayed by `ParityTests`.

The admin provider and observability routes run in-process
(`Areas/AdminMonitoring.swift`, the second P26 sub-phase): the provider health list and
the probe over `providerHealthService.ts`. The
probe looks the provider up in its own table, so an unknown name answers the forwarded
404 the error handler writes, and a known one runs the same probe the TypeScript does:
binance through the stubbed fetch, yahoo through the ported `YahooClient` quote URL,
kinesis through `KINESIS_BASE_URL` (defaulting to the recorded api.kinesis.money URL), and
a keyed provider through its adapter's own call (the quote, or FMP's fundamentals) after the
key gate, so one without its key answers the keyed-adapter message; the answer and the
`provider_health` upserts (the failure counter, the reset, the timestamp) are the TS ones.
The `adminProviders` corpus (15 steps) and its mutations corpus (210 steps) pin the list
and the probe, again with the recorder's fetch stubs.

The admin screens use `BackendAdminService`. The Swift app has no routes to list, so
`adminMetricsRequests` and `adminListEndpoints` exist in the TypeScript backend only
([[docs/adr/289-the-app-has-no-request-client|ADR-289]]). The Operations page (`/admin/endpoints`)
shows what the app has instead: `Services/OperationMetrics.swift` counts every service operation in
`BackendDatabaseService`, with its calls, failures and the 50th and 95th percentile of its
duration over the last 15 minutes. `BackendAdminServiceTests` pins that math.

The background-startup helpers run in-process (`Startup/StartupJobs.swift`, opening P27):
`createDailyJob` over `startup/dailyJobs.ts` and `prepareViewsAfterBackfill` over
`startup/prepareViews.ts`, the two shared rules behind the warmup stack. The daily job
persists its checkpoint in the settings store (an epoch-ms number under
`daily_job_<name>`, the same key the TypeScript writes), coalesces missed periods into
one run, and retries failed or incomplete work after an hour without advancing the
checkpoint; the settings store and clock are injected, so the wiring follows with the
warmup port. The preparation runs one refresh after both the view preparation and the
first-launch backfill settle, where a rejected backfill still reports through
`backfillFailed` and a backfill that rewrote the views' inputs forces the refresh even
when the preparation failed, `readable` fires before it otherwise, and the preparation's
error is rethrown last. The `startup` plan corpus (110 scenarios) pins every branch: the
freshness-window and retry-gate boundaries, invalid checkpoints (strings, booleans,
objects, null, negative, future), failed reads and runs, the overlap guard between a
startup tick and a timer tick, and all six prepare/backfill outcome combinations,
replayed by `StartupPlanParityTests`.

The Belgian inflation parsing rules run in-process too (`Tax/BelgianInflation.swift`,
the second P27 sub-phase): the month-input normalisation, the month-name table, the numeric
leaf parser, the generic provider-row flattening (EN/NL/FR key sets with the percentage
and decimal rate scales), the Statbel facts payload with its global-row CPI chain, the
Eurostat JSON-stat index payload, the database month key of `month_date` and the range
filter of `getInflationRates`. The fetch retries, the network-policy gate, the
provider-health writes and the `belgian_inflation_rates` read/save stay with the warmup
port; the inflation routes are not in the generated client and stay on Bun. A string the
TypeScript would hand to `new Date` after the month forms fail is host-timezone-dependent
there and reads as no month here; the SQLite `month_date` text never takes that path. The
`inflation` plan corpus (284 scenarios: every month form and the falsy gate, the
1900–2100 year range, the percentage boundary at 0.05, both rate scales, duplicate months,
skipped CPI and index pairs, sparse and dense Eurostat series, and seeded mutations over
shuffled provider keys) pins them, replayed by `InflationPlanParityTests`.

The startup import-batch retention sweep runs in-process too
(`Startup/ImportBatchPruning.swift`, the third P27 sub-phase): `pruneOldImportBatches` of
`startup/warmup.ts` over both batch tables, the SQL compiled by its Kysely template — the
thirty-day cutoff through `sub_interval(now(), '30 days')`, the terminal
statuses, and the portfolio sweep's preserve predicates (the reconciliation journal's own
link and its `sourceBindings` containment, the income and repair journals, transfers,
adjustments, adjustment sources, Kinesis cash receipts, the native detail keys and the
account-internal annotation route). Swift only: a broker import that is not undone and has rows
in the ledger is kept too. A table's failed sweep is swallowed, as the TypeScript
logs it and keeps warming; the warmup port owns when it ticks. The `import-prune` plan
corpus (49 scenarios over scratch copies of the migrated schema: the cutoff boundary at the
millisecond, every terminal and non-terminal status, each preservation link alone and in
combination, plus seeded mutations) pins it, replayed by `ImportPruneParityTests` through
the same migrations, seeds and fixed clock.

The rate fetcher's historical half runs in-process too (the extension of
`Areas/ExchangeRates.swift`, the fourth P27 sub-phase): `parseEcbHistoricalXml` splitting
an ECB history document into per-day rate tables over the already-ported `parseEcbXml`,
`normalizeDateInput` (a `Date` is the pg driver's shape and cannot arrive over JSON; the
SQLite driver's text days are what this backend reads), `rateOnOrBeforeFromMap` with its
calendar-day walk (JS `Date.UTC` rollover and year-0–99 carry included, and the NaN date
throwing Bun's `Invalid Date` message), `buildHistoricalRateIndex` over stored
`exchange_rates` rows (an unparseable rate throwing `DecimalError` as `toDecimal` does),
and the `findRateOnOrBeforeInIndex` binary search. The 90-day/full feed fetches, their
caches and the persistence statements stay with the warmup port. The
`exchange-rates-history` plan corpus (192 scenarios: every quote and spacing shape,
rate bounds, duplicate and nested day blocks, the lookback boundary, `Date.UTC` rollover
including far-future dates, index normalisation and invalid rows, and the thrown-message
paths, plus seeded mutations) pins them, replayed by `ExchangeRatesHistoryParityTests`.

The price cache needs no new Swift either: its pure core (`normalizeHistoryPoints`,
`filterPointsByRange`, `needsHistoryRefresh`, `countChangedPointPrices` and the numeric
gates) is `PriceHistory.swift`, the TTL cache is `PriceMemoryCache`, and the
`asset_price_history` read/upsert layer (`loadHistoricalPointsFromDatabase`,
`loadLatestHistoricalPointByInvestmentIds`, `saveHistoricalPointsToDatabase` with its
change-only upsert) is the `Areas/Prices.swift` extension, all wired into the price flows.
The sub-phase's change is on the TypeScript side: `PROVIDERS.binance` in
`priceProviderRegistry.ts` still labelled every non-EUR symbol USD, the bug Astra report 1
finding 37 had already fixed in the Swift port (`binanceQuoteCurrency` there drops a
symbol with no known fiat or dollar-stablecoin quote suffix). The registry now applies the
same rule, and with it the `prices` plan corpus re-records byte-identically to its
committed answers (one Binance scenario had been hand-set to the fixed answer at the
time of that fix while the TypeScript still answered the old way, which is what made the
corpus read as stale).

The warmup scheduler's decision core runs in-process too (`Startup/WarmupScheduler.swift`,
the sixth P27 sub-phase): the pure rules of `startup/warmup.ts` were extracted into
`startup/warmupGates.ts` (its Express-bound imports keep the plan-parity recorder out of the
warmup module, the same split the import-batch sweep took) and answer, per investment,
whether a live-price provider is configured at all (manual never, custom with a URL, Yahoo
with a symbol or id, Kinesis with an id or a configured asset name), whether a stored price is
usable, which configured holdings the launch work refreshes immediately and which Kinesis
holdings defer behind a usable stored price, and which resolved prices rewrite the
investment (a missing, NaN or cached one does not); and, per scheduled tick, what the
Settings network policy allows — the startup outbound gates with their logged skip reason,
the twelve-hour exchange-rate/inflation tick's actions, the hourly quote tick's dispatch, the
launch price dispatch, and the two daily jobs' due checks. The `warmup` plan corpus (331
scenarios: every provider and policy shape, offline variants, duplicate-id and non-boolean
switch edges, plus generated mutations) pins them, replayed by `WarmupPlanParityTests`. The
warmup effects behind the gates — the fetches, cache clears and writes — and the boot
wiring that schedules the intervals and the daily jobs are the app-side work that follows.

The orchestration that owns those effects is ported too (`Startup/WarmupTasks.swift`, the
seventh P27 sub-phase). On the TypeScript side the composition moved out of `warmup.ts`
into `startup/warmupRun.ts` (`runWarmupPlan`): every outbound call an injected effect,
every timer an injected scheduler, every daily job an injected factory over the real
`createDailyJob`, with `warmup.ts` passing the real services so the Bun boot behaviour is
unchanged. In Swift, `WarmupTasks.run` mirrors it over `WarmupEffects` (a closure per
effect, wired to its service as that service's port lands), `WarmupScheduler` (the app's
adapter starts the real repeating tasks; the interval ticks carry the in-flight guard) and
`WarmupDailyJobs` (the real `DailyJob` over the settings store). The `warmup-run` plan corpus
(44 scripted runs: online/offline, every policy shape, every effect's failure, the transfer
backfill's rewrite and skip, the launch dispatch's three outcomes, every tick including the
daily jobs' fresh/stale/absent/rejected checkpoints) pins it, replayed by
`WarmupRunParityTests`. The trace is tagged per chain, so each chain's events answer in
causal order and the corpus pins the orchestration itself — the kickoff order, the status
settles, the catch-up sequencing — without pinning one runtime's cross-chain interleaving.

The Kinesis history sanitize sweep — the warmup effect that repairs isolated spikes in the
persisted series of every Kinesis investment — runs in-process too (the extension of
`Prices/PriceProviders.swift`, the eighth P27 sub-phase): the sweep that `priceProviderService.ts`
owned lives beside the spike detector in `services/prices/priceProviderRegistry.ts` now and takes
an optional Kysely executor, as the `priceCache.ts` load and save do (the load runs its builder on
that executor and validates the rows with `checkRows` itself, so the same statement, connection
and validation run in production); the Swift side composes the already-ported
`PricesArea.storedPoints`, `QuoteBackfill.sanitizeIsolatedSpikes`, `PriceHistory.changedPrices` and
`PricesArea.storePoints`. The `kinesis-sanitize` plan corpus (14 scenarios over scratch migrated
schemas: no or short series, clean series, isolated and double spikes, several investments,
non-kinesis holdings ignored, the written-back source) pins it, replayed by
`KinesisSanitizeParityTests`.

The nightly MC refresh runs in-process too (the extension of
`Forecast/CashflowForecastRoutes.swift`, the ninth P27 sub-phase): `getActiveUserIds`' distinct
forecast users with `anonymous` always included, then `computeMonth` with the default knobs and
`_forceCache` for each — the same cache write the routes read. Bun's three-way concurrency is a
throughput cap, not a result, so the Swift loop runs the users in the statement's order with the
same counts. The info caches (`warmInfoCaches` of `routes/info.ts`) do not port: they are TTL
response caches in front of the Express routes, and the in-process backend has no response plane
to cache — the same ADR-270 decision as the forecast payload memo; the figures themselves
(`Areas/InfoFigures.swift`, `Areas/NetWorthSeries.swift`) are computed on demand.

The Belgian inflation orchestration runs in-process too (`Tax/BelgianInflationService.swift`,
the tenth P27 sub-phase): `getInflationRates`' decision layers — the memory-cache freshness
rule with its full-set caching, the `belgian_inflation_rates` read (the compiled Kysely
statement with its `ts_date` bounds) and its chunked upsert in one transaction
(`vision_numeric` doing the write plugin's decimal canonicalisation), the Statbel and
Eurostat fetches with the per-URL retries and the candidate-URL order, the provider-health
writes (`recordProviderHealth`, the repository's upsert with its kind `inflation`), the
db-only/force-refresh mode splits and the background refresh's single flight — plus
`warmCache`, the warmup chain's `warmInflationCache`. Every outbound call is an injected
collaborator (`Deps`), and the cache and refresh handle live in one `BelgianInflationState`,
mirroring `InflationRunDeps` and the module globals of `belgianInflationService.ts`; on the
TypeScript side the load takes its Kysely executor and validates with `checkRows` itself,
the save takes its executor, and `getInflationRates`/`warmInflationCache` take the injected
deps — the defaults are the production collaborators, so Bun's boot behaviour is unchanged.
The warn throttle only shapes log output and does not port. The `inflation-rates` plan
corpus (23 scenarios over scratch migrated schemas: the fresh and stale cache, the range
bounds, every mode split, the blocked and offline policy, the transport failures, the HTTP
error, the payloads that parse to nothing, the second candidate URL, the Eurostat fallback,
the single flight over a held fetch, and the upsert of a fetched set over seeded rows) pins
them, replayed by `InflationRatesParityTests`.

The portfolio FX backfill runs in-process too (`Areas/FxBackfill.swift`, the eleventh P27
sub-phase), with the rate fetcher's deferred fetch half: `backfillPortfolioHistoricalRates`
(collecting the distinct non-EUR pairs, the one-time `repairHistoricalRatesFromFullHistory`
against the full ECB history with its settings flag and `1e-9` tolerance, the missing-pair
tier walk of `getRateToEurForDate` — exact stored row, 90-day feed, full history, prior stored
row — with its persistence and unresolved accounting, the `stampTransactionFxRates` UPDATE
with its provenance filters and on-or-before window), `getUnindexedRatesToEurForDates`'
set-based resolver, and the memoised `fetchHistoricalFromEcb90d`/`FromEcbFull` feeds with the
full history's idle eviction. Every outbound call is an injected collaborator (`Deps`), and the
fetch caches live in one `FxHistoricalCache`, mirroring `FxBackfillDeps` and the rate
fetcher's module globals; on the TypeScript side the reads take a `QueryRunner` client, the
writes their Kysely executor, and `backfillPortfolioHistoricalRates` its deps — the defaults
are the production collaborators, so Bun's boot behaviour is unchanged. The `fx-backfill`
plan corpus (19 scenarios over scratch migrated schemas: the repair and its tolerance, the
flag's single run, the 7-day lookback, the weekend on-or-before save, the provenance filters
of the stamp, the unreachable feeds, the blocked and offline policy, and the set-based
resolver's persistence) pins them, replayed by `FxBackfillParityTests`. The warmup calls it through
`FxBackfill.bringUpToDate` (`Areas/FxLedgerRates.swift`, Swift only), which first stores and corrects
the daily ECB rates of every currency the ledger uses; see
[[docs/integrations/currency-conversion|Currency conversion]].

The portfolio performance snapshots run in-process too (`Portfolio/SnapshotBuilder.swift` +
`SnapshotWalk.swift` + `SnapshotStore.swift`, the twelfth P27 sub-phase): the daily walk of
`computeDailySnapshots` — the seven compiled query result sets (unit investments, the
three-way union of transactions and transfers with its sells-last-within-day ordering,
non-unit investments, the price history, inflation, the latest and historical FX rates), the
per-day transaction sort, the custody projection over sells and asset transfers/adjustments
(including the consumed-lots FX-neutral stripping and the adjustment legs), the running
invested/value/sleeve accumulators with the FX-neutral cost-weighted series, the non-unit
fixed-income accrual, real-estate appreciation and `current_price` fallback, the inflation
compounding, the spike sanitisation (`sanitizeIsolatedValueSpikes` over the extra fields,
the sum fields and the parallel totals) and the post pass of `gain_loss`/`return_pct`/
`inflation_adjusted_value` — plus `computeAndStoreSnapshots`, which in one transaction
upserts, 500 rows at a time, only the days whose stored values differ and deletes the rows outside
the computed days. A run that changes nothing writes nothing, so it does not drop the response
caches (ADR-273). On the TypeScript side `computeDailySnapshots` takes a
`SnapshotRunDeps` client, `computeAndStoreSnapshots` optional client/executor deps, and
`getRowsForPortfolioMath` an optional client — the defaults are the production
collaborators, so Bun's boot behaviour is unchanged. The `snapshots` plan corpus (16 scenarios
over scratch migrated schemas: the empty database, the forward-filled price history, the
buy/sell/buy round trip, the split and return of capital, the three sleeves, the USD stock
with stored FX and FX history, the savings interest accrual, the bond and real-estate
appreciation, the non-unit `current_price` fallback, the inflation across a month boundary,
the spike sanitisation, the custody transfer, the oversell error, the asset adjustment, and
the USD target currency) pins them, replayed by `SnapshotParityTests`.

The quote backfill's scheduled entry points run in-process too (`Prices/QuoteBackfillJobs.swift`,
the thirteenth P27 sub-phase): the all-investments holding-window loader
(`getInvestmentsWithHoldingWindows`, the same projection the transaction-triggered half reads),
the stored-date read (`getStoredPriceDates`), the pure gap decision
(`holdingWindowsNeedBackfill` with the strict `YYYY-MM-DD` day arithmetic and the
unparseable-boundary skip), and the three jobs over `forEachConcurrent`'s work queue at
`BACKFILL_CONCURRENCY` — the startup full backfill (`backfillHistoricalAssetQuotes`, with the
batched `cleanupStaleQuotes` DELETE over every walked investment's window bounds), the hourly
open-position refresh (`refreshActiveHoldingQuotes`, the 7-day lookback) and the daily
gap-filling backfill (`backfillHoldingGaps`, forced per-provider re-fetches, with the
row-contract violation aborting the job where the TypeScript's `forEachConcurrent` rejects).
The per-provider historical fetches they orchestrate were already ported and corpus-pinned as
`PricesArea.historicalPoints` (the `prices` corpus), which the per-investment core calls; the
`refreshInvestmentPricesOnStartup` live-price half's pieces are likewise ported
(`PricesArea.livePricesDetailed`, `WarmupScheduler.splitStartupPriceRefresh`). The TypeScript
side is untouched in this sub-phase: the jobs compose the pinned pieces over the caller's wall
clock, and the service's `fetchHistoricalPrices` import keeps the plan-parity recorder out of
`quoteBackfillService.ts` (the `priceProviderService.ts` split precedent), so a recorded corpus
for the orchestration itself is the follow-up once that split lands;
`QuoteBackfillTests.scheduledJobsHealGapsBackfillAndRefreshHoldings` exercises the three jobs
end-to-end over a migrated database instead.

The warmup wiring closes the phase (`Startup/WarmupAdapters.swift` + the supervisor hookup,
the fourteenth P27 sub-phase): the real `WarmupEffects` — the transfer matching at every start,
the import prune, the network probe (`getifaddrs` for `hasRoutableNetworkInterface`, the policy
and the synthetic-smoke switch) and the policy JSON the gates read, the exchange-rate warm
and the inflation warm/clear over the shared `BelgianInflationState`, the FX backfill over
the shared `FxHistoricalCache` with its repair flag, the Kinesis sanitize, the portfolio
snapshots, the three quote-backfill jobs, the startup live-price refresh (`getAll` of the
active holdings, the `splitStartupPriceRefresh` deferral, `PricesArea.storeLivePrices`), and
the nightly forecast recompute — plus the Task-backed scheduler, the three daily jobs over
the `user_settings` checkpoint store, and `startWarmup`, the one-call `runWarmupTasks`.
The two recorded non-ports are documented no-ops in the adapters (`warmInfoCaches`, the
response-plane ADR-270 decision, and `clearExchangeRateCache`, the rate cache the Swift
backend keeps none of). The snapshot effect runs `SnapshotBuilder.refreshHistory`
(`Portfolio/SnapshotHistory.swift`): the daily snapshots, then today's broker split of ADR-143.
The hourly quote refresh stores the prices of the active holdings too, and a failed effect goes to
`main.log` (ADR-286). The boot hookup is `BackgroundWork` (`Startup/BackgroundWork.swift`): since
ADR-272 no launch starts a compiled backend, and `SupervisorConfiguration.inProcessWarmup` starts
`startWarmup` over the in-process connection, the analysis monitor scheduler and the resume of
recoverable AI investigations. The launch does not wait for any of it. After a restore all three
start again on the restored file.

P28 closes the port's optimisation and type-strength ledger (ADR-270 phase 6e). The one
TypeScript optimisation the port had silently dropped is now ported: the 400-entry
least-recently-used compiled-statement cache of `connection.ts`'s `prepare` lives in
`SQLiteConnection` (`Persistence/SQLiteConnection.swift`) — each connection keeps its
compiled statements and their column plans, a hit refreshes its LRU position, an insert
past `STATEMENT_CACHE_LIMIT` finalizes the least recently used statement, every run resets
and clears the bindings whether it succeeds or fails, and the cache drops with the
connection at close, as TypeScript's shutdown clear does. The rest of the audit, class by
class:

- **Batched sub-collection loads** (the planned page's executions/loan/tags, transaction
  and split junction reads, the merge repoints, watchlist items, dossier links): ported —
  the SQL was copied from the compiled Kysely queries, so the batching carries.
- **Window counts** (`COUNT(*) OVER()` in the transaction, planned, investment,
  portfolio-transaction, watchlist and account-merge reads): ported verbatim, twelve sites.
- **Single-statement upserts** (`ON CONFLICT DO UPDATE/DO NOTHING/RETURNING` in tags,
  recipients, planned executions, settings, import staging, prices, exposure and the
  snapshot store): ported verbatim.
- **Prepared statements in the analysis sandbox** (the per-copy insert and
  `registerFunctions`' `prepare`): ported — `bindInsert` prepares once per copy and resets
  per row, as the TypeScript reuses its insert statement across the copy's rows.
- **Debounces**: the transfer reconcile (5 s trailing, 10 s max wait) is `LedgerFollowUps` with the
  TypeScript timings. The materialized-view refresh and the forecast-cache clear are gone: the
  totals come from the ledger, and the connection drops a stored forecast with the write that
  outdates it (ADR-297).
- **Table-data caches** (ADR-270 decision 4): the exchange-rate latest/historical caches
  revalidate on `PRAGMA data_version` in Bun and Swift reads fresh
  (`Areas/ExchangeRates.swift` keeps none, the P27 `clearExchangeRateCache` no-op); the
  ECB 90-day and full-history feed memos are `FxBackfill`'s `cacheLifetimeMs` cache; the
  Belgian inflation memory cache is `BelgianInflationState` (P27); the price cache and its
  provider memos are `PricesService`'s `PriceMemoryCache` — TypeScript's 5-minute sweep
  interval does not port, entries expire on read, which keeps the same lifetime without a
  background timer; the market quote cache (60 s) with its single-flight `inFlight` map is
  `MarketLookup`; the research stack's cache and quota governor moved with P24; the
  analysis job registry, the AI chat conversation turn tails (single-flight) and the
  active-investigation map moved with their areas.
- **Response-plane and compute memos, not ported at first** (most came later, with ADR-273 and
  ADR-302; each was left out per the ADR-270 decision that the
  in-process backend has no response plane to cache): the `/api/info` TTL caches (net
  worth, performance, portfolio summary, bank balances, statistics pivots) with their
  inflight de-duplication and the warmup's `warmInfoCaches`; the investments list and bulk
  60 s response caches; the forecast payload memo; the recurring-patterns 3-minute and
  category-outlier 3-minute TTL memos (Swift recomputes per request — strictly fresher
  than the TypeScript's documented eventual consistency); the dbEditor's 60-second
  table-meta memo (P26: no DDL at runtime, every call reads the live catalog); the
  recipient-pattern compiled-regex LRU (512), a pure compile memo whose
  loss is compile time only (the import compiles each active pattern once per run) — the patterns are re-read from the table per request on both
  sides; and the forecast accuracy store's in-memory fallback Map, which guards a
  table-absent edge a migrated database never hits — Swift reads `latestAccuracy` from
  the table.
- **The 2-second list count cache** of the transaction reads stays unported by the recorded
  P10 decision: Swift counts exactly every time.

The type-strength half of the phase (ADR-270 decision 7: no untyped JSON in a handler
where a generated `Codable` type exists) resolved as a per-operation audit, because a
generated type is a contract for what the client sends, while a handler must accept
everything the TypeScript route's own schema accepts — the corpora pin exactly that wider
input:

- **Decoded into the generated type now**: `dismissInsight` (`InsightDismissalRequest`,
  the discriminated union with its two variants), `warmAiModel`/`releaseAiModel`
  (`AiModelResidencyRequest`), `createCategoryNode`/`updateCategoryNode`
  (`CategoryNodeCreate`/`CategoryNodeUpdate`, the explicit-null `Nullable` patches), and
  `createCategory` (`CategoryCreate`, which replaces a hand-written duplicate of it);
  `createTag` already decoded `TagCreate`. The zod-parity validation stays byte-identical —
  the generated type is constructed from the validated fields, never decoded from the
  wire, so the 400 messages and their order do not move.
- **Kept as validated columns or loose objects, with reasons**: `createAccount`/
  `updateAccount` — the route's schema also accepts `is_active` on create and an
  explicit-null `funding_account_id` whose _presence_ drives the funding-graph lock, both
  of which the client types collapse, and the validated body already becomes a typed
  `(column, SQLValue)` list; `createRecipient`/`updateRecipient` — an explicit-null
  `notes` or `default_category_id` writes a NULL column, which `RecipientCreate` collapses
  and only `RecipientUpdate`'s id field models; the transaction create/update and bulk
  routes — `z.looseObject` passthrough with JavaScript truthiness and unchecked `tags`
  items; the planned create/update (loose loan superRefine); the investment and
  portfolio-transaction writes (`z.looseObject` with untyped pass-through fields the
  repository reads); the analysis monitor create/patch (`z.record(z.string(),
z.unknown())`, an open record); `updateResearchDossier` (the content is normalized and
  stored verbatim as the snapshot JSON, so its key order is observable).
- **Already typed at the parse boundary, no untyped JSON to remove**:
  `createAiInvestigation` (a typed `Request` whose `scope` stays a JS value because
  `scope_json` stores it verbatim), the exposure bundle and classification changes
  (`ClassificationInput` over typed ids), the portfolio reconciliation scope
  (`BatchPolicyInput`/`RowChoiceInput` with typed ids feeding the pure planner), and the
  settings, import and admin bodies, whose schemas are arbitrary JSON by contract.

The five upload routes run in-process (`Areas/ImportUploads.swift`): the plain statement
import (`importCsv`), the column-mapped one (`importCsvCustom`), the SSE stream
(`importCsvStream`), and the payee/category CSV imports (`importRecipients`,
`importCategories`). `MultipartParts` is the form; the `csvUpload` filter (extension plus
MIME) and the two `bank_name` messages precede everything else, as multer orders them. The
pipeline is the TS one phase by phase: `createBatch` and the 500-row staging inserts, the
sha256 staging identities of `importIdentity.ts` (source record, budgeting fingerprint,
occurrence ordinal), the validate/match chunk updates through `json_each`, the pattern
phase through the JSC regex of `RecipientText`, the exact/trigram phase over
`SQLText.similarity`, and the new-recipient upsert. All-exact batches auto-commit through
`ImportCommitArea.commitBatch` and the completion stamp; the reconcile, forecast-cache
clear and MV refresh that follow have no answer the corpus observes, so they stay with
`ImportCommitArea.commit`'s tail decision. The simple imports are the set-based resolves of
`dataImportService.ts` (`resolveRecipients`/`resolveCategories` with their alias join and
raced re-select) folded per row: notes, bank accounts, default category in that order. The
stream route answers the full SSE event text (`createSseWriter`'s padding, the percent
banding of `progressToPercent`) from the typed `StreamEvent`s the app's import reads directly;
the recorder holds the raw text, compared byte-for-byte.
The uploads' corpora are `importUploads` (10 steps) plus the seeded
`importUploads-mutations` (516 steps, 590 KB with the batch reads kept to bounded
pages), which mixes mutated multipart fields, file names, content types and CSV contents
with batch list and preview reads between.

The first portfolio reads run in-process (`Areas/Investments.swift`): the investment list
with its ticker-preference join and window count (`getInvestments`), the exact `dec_sum`
breakdown per type and income-recognition role (`getInvestmentSummary`, where a missing
investment is an empty breakdown, not a 404), the per-investment transactions and the
`ROW_NUMBER()`-limited bulk read over `json_each`-bound ids (`getInvestmentTransactions`,
`getBulkPortfolioTransactions`, with `validateIntArray`'s accept set on the ids and the
opt-in outer `LIMIT`), and the static provider list (`listInvestmentProviders`).
`getInvestment` is registered with the exposure reads (`Areas/Exposure.swift`). The writes
follow (P29, `Areas/InvestmentWrites.swift`): `createInvestment` and `updateInvestment` run
the loose body schema (the bounded numbers, the column widths, the currency), the
no-DNS provider-URL check, the repository's name, asset-class and case-insensitive symbol
rules, the create defaults through the write plugin's conversions, and the update's raw
`SET` clauses (only the decimals via `vision_numeric` and `price_updated_at` via `vision_ts`
are converted, so a CHECK refusal is a 500); the ticker preference upserts before the UPDATE,
outside a transaction, as in TypeScript. `deleteInvestment` cascades through the foreign keys.
The `investmentWrites` corpus and its mutations pin them. The two 60 s Bun response caches over these reads are not
ported; Swift reads fresh, so a write is visible immediately. The mutated read queries of
`investments-mutations` (205 steps) replay the same way; the `investments` corpus itself
waits for the exposure reads, which need the portfolio summary core.

The read-only statement probe runs in-process too (P29, `Areas/PortfolioImportProbe.swift`):
`probePortfolioImport` (`POST /api/portfolio/import/probe`) reads the file through the portfolio
upload boundary, checks its `separator`, `encoding` and `skipRows` fields, detects a maintained
statement by its header signature (IBKR, Kinesis, Nexo, Nexo Pro and Saxo, with the account
identities a Kinesis or Saxo file carries; a workbook as a Saxo export or as the IBKR funding
workbook, XLS or XLSX), and previews the first 16 KiB as `parseCsvText` does. `CSVParse` gained
csv-parse's `record_delimiter` list and `bom` options for it. The `portfolioImportProbe` corpus (63
steps) pins the CSV and Saxo answers, and `ibkr-funding-workbooks.jsonl` the funding ones.

The price routes run in-process (`Areas/Prices.swift`, with the pure `VisionBackend/Prices`
core): `POST /refresh-prices` walks the same live-price chain (`refreshPrices` ->
`fetchLivePricesDetailed`): the five-minute in-memory cache, then the provider bucket fetches
(Binance's batched `/ticker/price`, Yahoo's batched quote with the per-symbol chart fallback,
the SSRF-guarded custom JSON fetch with manual redirects, Kinesis), each quote converted to the
holding's currency at the latest stored rate, then the stored `current_price` tier and the `asset_price_history` fallback, and
finally one `json_each` UPDATE of every live price with `price_updated_at = now()`. The
`GET /:id/price-history` route reproduces `fetchHistoricalPrices`: `db_only` (default true)
serves the persisted series, a spanning series skips the provider, Yahoo's chart URL is
composed exactly as yahoo-finance2 composes it (`query2.finance.yahoo.com`, its parameter
order and `Math.floor(ms/1000)` periods), Binance klines paginate past the 1000-row limit, the
custom provider fetch passes `assertPublicHttpUrl` at every redirect hop, and every series converts
per point at the stored rate of its day ([[docs/integrations/price-providers|Price Providers]],
"Currency, Units and Splits"). Yahoo answers
reach the Swift side through the same `fetch` map the recorder stubbed. The provider-health
success writes of the task runners land in `provider_health` as Bun's do. The corpus is
`prices-mutations` (10 steps on the 2026-11-26 fixed clock): the provider list, two refreshes
(the second served from the in-memory cache), Yahoo history served first from the provider
then from the table it persisted into, `db_only` on stored history, a custom provider whose
history URL is its latest URL, and the 404.

Each area's parity corpus (`apps/native/parity/*.json`) was recorded from the TypeScript routers on
a migrated database with a small seed. Since [[docs/adr/280-swift-app-free-of-javascript|ADR-280]]
the corpora are frozen fixtures and the recorders (`native-parity.ts`, `native-plan-parity.ts`,
`native-migration-fixtures.ts`, `lib/nativeParityMutations.ts`) are deleted; a deliberate behaviour
change updates the affected fixture by hand in the same change. The description of how they were
recorded below is historical. `ParityTests` replays it, with each
body sent in the key order the recorder wrote, through
`RoutingAPITransport` on the same database and compares the JSON semantically; timestamps the run
created are compared by form. An area may record provider answers (`fetch`), which the recorder's
`fetch` and the replay's fetcher both serve, and today's date in `APP_TIMEZONE` Europe/Brussels is
recorded as `{{today}}`. A step may replace the provider answers for the steps after it. The
recorder turns the routes' rate limiters off (`VISION_DEV`), since the in-process backend has none.
Each ported area also has a `*-mutations` corpus: a seeded generator
(`nativeParityMutations.ts`, now deleted) changed the hand-written requests and provider answers at
random (dropped, added and retyped fields, edge numbers, Unicode and whitespace text, malformed
provider files), and the TypeScript answers to those are replayed the same way.

`VisionBackend/PortfolioImport/` holds the pure portfolio import reconciliation planner
(`PortfolioImportReconciliation.buildPlan`, a port of `buildPortfolioImportReconciliationPlan`) with
the cross-format rules (`PortfolioImportCrossFormat`), the custody previews and the JavaScript
behaviours they depend on: csv-parse (`CSVRecords`), `Date.parse` day arithmetic and the identity
text rule (`ImportInterop`). No route calls it yet: reconciliation preview and commit stay on Bun
until the portfolio repositories move.

`VisionBackend/Analysis/` holds the analysis formula engine (`AnalysisFormulaEngine.evaluate`, a port
of `evaluateAnalysisFormulas`): the parser, unit inference and the evaluator. No route calls it yet.
A unit field that names an `Object.prototype` member (a `currencyColumn` called `constructor`) reads
as absent there, where the TypeScript reads the inherited function.

`VisionNativeCore/Numeric/` holds the number types the backend and the screens share, at `package`
access: 30-digit half-even decimal arithmetic (`PrecisionDecimal`, with powers, square roots and radix
parsing, over `ExactInteger`, which holds up to 37 digits in one 128-bit integer and longer values in
limbs), JavaScript number text (`JavaScriptNumberText`, which
`SQLArguments.wireText` forwards to) and the loan installment calculator (`LoanRepaymentSchedule`).
The backend's `Areas/LoanSchedule.swift` validates the request and writes the answer around that
calculator; the planned-payment form calls it directly to preview an unsaved schedule.
`VisionBackend/Numeric/` and `VisionBackend/Time/` hold the remaining helpers those ports and later
ones build on: the money helpers (`DecimalMoney`, `MoneyAmount`), number text
(`NumberText.toFixed`, `round`), request-text whitespace and whole numbers
(`TextWhitespace`, `IntegralDouble`), Unicode case mapping (`UnicodeCase`), `lib/math.ts`
(`RobustStatistics`) and `lib/timezone.ts` (`AppTimeZone`, `CalendarDays`). Under ADR-276 the
time layer is typed over `Date`: `AppTimeZone` takes and returns instants as `Date`, and epoch
milliseconds survive only at the persistence and JSON edges (the corpus's recorded epoch-ms, the
market wires' JavaScript `Date` numbers) through the named codec functions.

`VisionBackend/Tax/` holds the Belgian tax engine of `packages/shared-utils/src/belgianTax`: the
household computation (`HouseholdTax.compute`, with assessment, exemptions, marital quotient, own-home
credit, social security and property tax), the flat calculation (`BelgianTaxCalculation.json`), the
version 1 profile and version 2 household conversions (`HouseholdMigration`), the settings loader and
overview (`HouseholdTaxSettings`), recorded-income attribution and the portfolio tax dashboard
(`PortfolioTaxDashboard.build`). It computes in `Double`, as the TypeScript computes in JavaScript
numbers, so `vision-native-lint` exempts the folder from its `double-money` rule. The year tables are
generated once from `constants.ts` and now hand-maintained (ADR-280). The version 1 `computeBelgianPIT`
of `pit.ts` is not ported: only tests call it. No route calls the engine yet; the database-bound
services of `apps/node-backend/src/services/tax/` stay on Bun.

The same folder holds the rules that decide which SQL an analysis may run
(`AnalysisSQLRules`, a port of `checkAnalysisSql`, `maskSql`, `referencedViews`, `columnKind`,
`storedValueHint` and `checkParameters` of `services/analysisExecutor.ts`) and `SQLStatementScan`
(`scanSql` of `database/sqlite/sqlText.ts`, by which the sandbox refuses a write or a second
statement). The TypeScript rules are JavaScript regular expressions over UTF-16 code units; the Swift
writes the same matches out by hand, so no other engine's case folding or word boundaries decide what
is allowed. `analysisExecutor.ts` exports `__analysisSqlRules` for the recorder. The sandbox process
itself, its row copies and its result typing are not ported yet.

`VisionBackend/Forecast/` holds the cash-flow forecast methods of
`services/calculations/forecast` (`PointForecast`: simple and weighted average, EWMA, Holt-Winters,
Prophet-lite; `MonteCarloForecast`: parametric and block bootstrap; `ForecastEnsemble`;
`ForecastBacktest.walkForward`) and the portfolio projection of `services/research/projection`
(`PortfolioProjection.run`). `ForecastRandom` is the seeded xorshift generator of `prng.ts`: the same
seed gives the same draws as the TypeScript, so a forecast repeats across both backends. Dates must
be real `YYYY-MM-DD` days and amounts finite, where the TypeScript would carry `NaN` through. The
forecast orchestration and caches of `forecast/index.ts`, the rolling backtest and the category
breakdown are not ported yet.

`VisionBackend/BankImport/` holds the bank statement adapters of `importPipeline/adapters`
(`BankAdapters`: Belfius, Revolut, ING, BNP Paribas Fortis, KBC, Vision, SABB, Wise and the generic
adapter with a custom column mapping), the format detection of
`packages/shared-utils/src/bankImportDetection.ts` and the helpers the adapters share
(`BankImportText`: decoding, amounts, dates, names). An adapter reads the bytes of a statement into
`ParsedBankTransactions`, with the row contract of `parsedBankTransactionSchema` checked on the way
out. `PortfolioImport/CSVParse.swift` is `csv-parse` for the options the adapters use, with the
literal source text of each record. One difference is deliberate: a date that does not start with
`YYYY-MM-DD` goes to the JavaScript engine's own date parser in the TypeScript, whose answer depends
on the engine and on the machine's time zone; in Swift it is no date, so the row is skipped.

`VisionBackend/PortfolioImport/PortfolioStatementAdapters.swift` and `PortfolioExchangeAdapters.swift`
hold the portfolio statement adapters that read CSV (`PortfolioAdapters.parse`: the generic column
mapping, IBKR transaction history, Kinesis, Nexo, Nexo Pro spot history and the Saxo CSV export),
`PortfolioTypeNormalizer` and the upload checks of `portfolioUpload.ts` that need no workbook
(`PortfolioUpload`). Known differences from the TypeScript: a date the TypeScript hands to the
engine's own date parser is no date in Swift, and Nexo timestamps are read only as
`YYYY-MM-DDTHH:mm:ss[.sss]Z`; a cell that reads as an infinite number fails the import; a Nexo Pro
number beyond 1e±5000 is refused as exceeding the numeric limits; a type mapping looked up under a
name of `Object.prototype` (`constructor`, `toString`) is an unknown transaction type.

`VisionBackend/Workbook/` holds the XLSX reader of `packages/shared-utils/src/xlsx` (`XLSXWorkbook`
over the XML event parser `XLSXMarkup`), a raw DEFLATE decoder in plain Swift (`RawInflate`), SHA-256
through CryptoKit (`SHA256Digest`), and the workbook checks of `portfolioUpload.ts`
(`PortfolioUpload.assertBounded`, `PortfolioUpload.workbook`). `SaxoWorkbook.swift` reads the
detailed Saxo XLSX export, and `IbkrFundingHistory` turns the sheets of an IBKR funding workbook into
rows. The TypeScript reads that funding workbook with SheetJS; `StatementWorkbook` replaces it, over
`XLSWorkbook` (BIFF8 records in the OLE2 container of `CompoundFile`) for an XLS file and the XLSX
parts for the other. It refuses hidden or merged sheets, formulas, macros and error values, as the
TypeScript does, and two things SheetJS lets through: a BIFF5 or older XLS file, and an XLSX formula
cell without a stored value. Its answers are pinned on 38 files recorded with SheetJS (`workbook.jsonl`
and `ibkr-funding-workbooks.jsonl` in `apps/native/parity/plans/`). Known
differences from the TypeScript: a date cell (`t="d"`) whose text is not one of the ISO 8601 forms
of the language standard makes the workbook unreadable, where the TypeScript asks the engine's own
date parser; text holding half a surrogate pair carries U+FFFD instead; a sheet with a row or
column number past 4,000,000 is refused, where the TypeScript would build every row in memory; and a
date cell in a column read as text is written as the engine writes a date in the machine's time
zone, which is compared with the TypeScript under UTC only.

`VisionBackend/Prices/` holds the rules of the price layer that need no network or database:
`PriceHistory` (the history point rules of `services/prices/priceCache.ts`: one valid point per UTC
day, range filter, refresh test, changed-price count), `PriceMemoryCache` (its five minute memory
cache, with the clock passed in) and `PriceProviders` (of `priceProviderRegistry.ts` and
`priceProviderService.ts`: provider settings for Yahoo, custom and Kinesis sources, the custom
history path reader, stale-run removal, the Kinesis spike repair and trendline reader, and the
Binance, Yahoo and Kinesis answers turned into quotes). It computes in `Double`, as the TypeScript
computes in JavaScript numbers, so `vision-native-lint` exempts the folder from its `double-money` rule.
Fetching (the Yahoo client, redirect and size checks, Binance paging), the stored history and its
backfill, and the conversion of a Kinesis price at a stored exchange rate are not ported and stay
on Bun. Known differences from the TypeScript: a custom path naming an inherited member of a
JavaScript object (`constructor`, `toString`) reads nothing; a Kinesis `createdAt` that is not ISO
8601 text is dropped, where the TypeScript asks the engine's date parser; and day keys are ordered
by a fixed rule (`-`, then `+`, then digits) where the TypeScript uses the machine's collation.

`VisionBackend/Persistence/MigrationRules.swift` holds the rules of `database/migrate.ts` that need
no database: which files of `db/migrations` are migrations (`MigrationRules.load`), what a ledger
allows (`pending`), what a run applies and whether it writes a pre-migration copy (`run`), what a
revert undoes (`revert`), the name and folder of a pre-migration copy and which copies are removed
(`backupName`, `backupDirectory`, `copiesToRemove`), the foreign key violation text and the schema
fingerprint, with the TypeScript's messages. `SQLBooleanInput` is the boolean input of
`sqlite/values.ts`. Nothing calls them yet: the Bun backend still applies migrations
([[docs/adr/270-swift-backend-in-process]] decision 3), and the Swift library only checks the
ledger. Known differences from the TypeScript: two copies with one modification time are ordered
by the collation of printable ASCII, where the TypeScript uses the machine's collation for any
text; and of two down files without a migration, the first by name is reported, where the
TypeScript reports the first the directory lists.

`VisionBackend/Reports` makes the reports from data already fetched: `ReportFormat` has the helpers,
`ReportFinancialSections`, `ReportPortfolioSections` and `ReportTaxSections` the twenty sections, and
`ReportDocument` selects them and adds the cover, palette and filename. Texts are `NativeReportText`: a key of
the string tables with its amounts and dates, or a name of the user's. `ReportParityTests` compares what
the reports say, in English, with the HTML the TypeScript renderer recorded (`ReportWords`): every word,
the tone of an amount and the shape of the charts. Known differences: a date that is not ISO 8601 text
prints as a dash, and a chart without data is left out.

`apps/native/parity/plans/*.jsonl` holds frozen recordings (the recorder `native-plan-parity.ts` is deleted, ADR-280): reconciliation plan
inputs captured from the TypeScript unit and database tests, formula requests captured from the
analysis tests, tax engine calls captured from its tests, generated variations of all three,
generated analysis SQL, generated forecast and projection calls, generated bank statements, portfolio statements varied from the test fixtures, generated workbooks, generated price layer calls, generated migration runner calls, generated report data, and
sampled inputs of the shared helpers, each with what the TypeScript answered. `PortfolioImportPlanParityTests`, `AnalysisFormulaParityTests`, `BelgianTaxParityTests`,
`AnalysisSQLRulesParityTests`, `ForecastParityTests`, `BankImportParityTests`, `PortfolioAdapterParityTests`, `WorkbookParityTests`, `PriceParityTests`, `MigrationRulesParityTests`, `ReportParityTests` and
`FoundationParityTests` replay them.
`MigrationRunner` (`VisionBackend/Persistence`, P29) runs the SQL around `MigrationRules`: the
verified `VACUUM INTO` pre-migration copy with the newest three kept, then one `BEGIN IMMEDIATE`
transaction with foreign keys off that creates the `vision_migrations` ledger, applies and records
each pending migration, refuses foreign key violations and sets `user_version`; `revertLatest`
runs the latest `.down.sql` the same way. `apps/native/parity/migrations/` holds what the
TypeScript runner left on disk, frozen (the recorder is deleted, ADR-280; files migrated to version 1
and to the head, stored raw-DEFLATE compressed, with their ledgers, `user_version`, fingerprints,
the revert and two failing runs); `MigrationRunnerTests` runs the Swift runner over them in both
directions.

`ForecastParityTests` compares the random draws exactly and the other numbers to nine digits,
because `Math.log`, `Math.cos` and `Math.exp` need not round alike in every engine.

`VisionDatabase.open` opens the database file with the pragmas of `connection.ts`, registers every
SQL function the schema calls, and refuses a file whose `vision_migrations` ledger differs from
`MigrationLedger.expected`. The SQL functions replay the TypeScript golden fixtures
(`apps/node-backend/tests/database/sqlite/*.golden.json`) in `VisionBackendTests`.

The client sends no credential: the backend answers loopback requests only and reads no admin Bearer
token ([[docs/adr/233-loopback-only-backend|ADR-233]]), so a request carries `Content-Type` and
`X-Request-Id` alone.

### Theme and strings

`ThemeSelection.resolve` recovers the theme from the persisted `theme_settings` and the splash
palette: the resolved mode, and the variant whose `--background` and `--foreground` match.
`VisionNativeUI` exposes it to SwiftUI as the `visionTheme` environment value, together with
`Color(token:)`; the colorblind skin follows `app_settings`. The sidebar and native screens take
the app's appearance; native menus follow the system.

`DesignTokens` also carries the non-colour design system, generated from the CSS
([[docs/adr/250-swift-design-system-parity|ADR-250]]): `Ease`, `Spring`, `Elevation`, `Glass`,
`Atmosphere`, `FocusRing`, `Overlay`, `Hover`, `Press`, `Selection`, `Halo`, `Typography`,
`Control` and the extended `Radius` scale. `GlassMaterialSpec` is the paint of a card. What floats
over the page (dialogs, side sheets, notices, dropdown lists, the icon rail) is Liquid Glass without a tint
(`visionFloatingGlass`,
[[docs/adr/308-floating-liquid-glass-and-the-aurora-off-the-main-thread|ADR-308]]). Vision's dialogs and side sheets are glass
panels inside the window (`.visionDialog`, `.visionSideSheet`), not system sheets. Alerts and
confirmations (`.visionAlert`, `.visionConfirmationDialog`) are `NSAlert` sheets, menus are `Menu`,
pop-up buttons open an `NSMenu` over Vision's field (`VisionSelect`), and help tags are the
system's ([[docs/adr/294-mac-app-behaviour|ADR-294]]). The scrim is
frosted, and the content under it blurred, only under Full effects or the Enhanced tier. Inside
them `\.dismiss` does nothing, so callers pass `onClose` or read `visionDismissDialog`. A page's
panel is placed in the page's own width, never across the leading safe-area inset under the
floating sidebar, and runs up to the window's top edge while the topbar steps aside
(`PageModalTopbarHiding`); the sidebar and the collapsed rail take the scrim
(`PageModalSidebarScrim`). A dialog without a `maxWidth` takes its content's ideal size, capped at
the window less margins and `Overlay.dialogMaxHeightFraction` (`VisionDialogFit`,
`VisionDialogContentFit`), so the card hugs its content; bodies with a preferred height use
`visionDialogFrame(width:height:)` so a short window shrinks their scroll area instead of
clipping them. Controls
take their sizes from `VisionControlMetrics`, and Inter and Fraunces are bundled and registered by
`VisionFonts`.

`CatalogStrings` is the native `t()`: it reads the compiled String Catalog of `VisionNativeUI`
for the app's language, fills every `{name}` placeholder and falls back to the key. `tc(key,
count)` is the web's plural `tc`: it reads the flat `key.one` and `key.other`
entries of the String Catalog for the CLDR category of
the count in English or Dutch, then falls back to `key.other` and `key`. `CatalogStringsTests`
checks that every key exists in both languages.

### Navigation shell

`ShellRootView` is a `NavigationSplitView` hosted in the window. The sidebar is a list built from
`NavigationRegistry`: the sections of `NAV_SECTIONS` with collapsible headers (hidden sections are
stored per Mac in the raw-state store, and a section that holds the active page opens), the admin
section in admin mode only, and the footer entries with Settings. The detail column shows the
native screen for the route.

The open sidebar is the system's own Liquid Glass, which `NavigationSplitView` floats over the page
canvas; only the Reduced tier fills it (`SidebarFill`,
[[docs/adr/308-floating-liquid-glass-and-the-aurora-off-the-main-thread|ADR-308]]). The collapsed icon rail is a
narrow glass panel over the same canvas. In both the active row gets the emerald `--primary` pill (0.12, dark 0.16) and primary icons
instead of the system selection highlight. The sidebar stays a `List(selection:)`, so the arrow
keys move through it; the clear selection tint hides the system highlight and selecting a row goes
through `navigate`, like a click. `SidebarWidthGuard` keeps the sidebar at its minimum width when
SwiftUI resets it; `SidebarHostingView` runs it for the shell and for the Settings window. Native screens sit on a behind-window material tinted with `--background`,
with opaque cards on top, in every theme variant. Every material takes the app theme's light or
dark appearance, not the macOS one.

Native history is the only route authority (`NativeNavigationHistory` over typed
`DestinationURL.Link` entries: a `Destination` with the screen's own state, plus the settings and
report overlays; `DestinationURL` is the one codec for link text, ADR-278). A
sidebar click, menu action, link or shortcut asks the history for a push, replace or traversal; the
history applies the admin and legacy redirects (an admin route needs `app_settings.adminMode`) and
`NativeShellModel.detail` resolves the screen. A native screen with unsaved work registers a
`NativeLeaveGuard` (phase 3b): while it reports changes, `navigate` holds a move to another path
behind the Leave this page? alert (`unsavedChanges.*`), whose Stay on page cancels it and Leave and
discard drops the work and sends it. Sidebar clicks, native links and shortcuts, and the menu
bar's Go items all pass through `navigate`. Quit asks too: while the guard reports changes,
`applicationShouldTerminate` shows the same alert as an `NSAlert` and quits only on Leave and
discard. A screen changes its own state with `NativeShellModel.replace(with:)`, which replaces the
entry and keeps open overlays; a move to another screen or a filter change pushes with
`navigate(to:)`. The canonical link writes no default values and drops unknown parameters. The
last route and the
startup section are kept in the raw-state store (`NativeNavigationStartup` picks the route at
launch).

`app_settings` is read again when the route changes and when the Settings window closes, plus
once more 600 ms after that close, because settings are saved 500 ms after a change. Admin mode,
the default currency and number and date formats follow the settings that way. Every native screen
waits for the first `app_settings` answer and shows the loading state until then; a failed first
read shows the unavailable state with a retry. The native shell never leaves a route unanswered:
unknown paths get the native Not found screen.

The command palette, the shortcuts overlay, Settings, onboarding and the report sheet are native
overlays (`NativeShellOverlayKind`; Settings is a glass dialog in the main window at the
`DashboardSettingsDialog` geometry, not a system sheet; the palette's inline calculator and rate conversion are
`NativePaletteCalculator`). `NativeShortcuts` handles ⌘K (palette), ⌘B (sidebar), `?` (shortcuts
overlay), `g` then a key, `[`, `]` and `N`; the single-key ones stay inert while a text field has
focus. Opening an overlay keeps the screen underneath mounted, and the overlay returns focus to
its opener when it closes (`NativeOverlayFocusReturn`).

### Admin screens (phase 3a)

`/admin`, `/admin/providers` and `/admin/endpoints` are native in admin mode
([[docs/reference/native-parity/admin|admin parity]]); phase 3b adds the database pages (below).
`AdminScreens` holds their models over one `AdminService` (the five admin operations
of the generated client); `ScreenQuery` mirrors one React Query query (data and error kept side by
side, stale time, one request at a time) and `AdminErrorState` the page's title over the humanized
error. The backend is loopback-only and has no admin credentials
([[docs/adr/233-loopback-only-backend|ADR-233]]), so there is no admin token card and no 401/403
authentication alert. The overview's tiles keep the web thresholds and link to their pages. The
overview has no audit history card ([[docs/adr/231-remove-audit-history|ADR-231]]). A probe on Data
sources cancels a provider fetch in flight and fetches again, and marks the overview's provider
query stale.

### Database screens (phase 3b)

`/admin/db` and `/admin/db/:table` are native in admin mode
([[docs/reference/native-parity/admin|admin parity]],
[[docs/adr/101-db-data-editor|ADR-101]]). `NativeScreen.tableEditor` carries the decoded table
name of the route. `DatabaseScreens` holds their models over one `DatabaseAdminService` (the
stats, vacuum, schema, rows and mutate operations of the generated client).
`DatabaseMaintenanceModel` keeps the 30-second stats query, runs one vacuum at a time without a
confirmation and refetches after it; a vacuum or a refresh marks the overview's database tile
stale. `TableDataEditorModel` loads the schema once and pages the rows by cursor (100 per page,
the previous page stays on screen while the next loads), sorts and filters with `contains`
filters, and stages edits, deletions and new rows; Preview SQL runs the dry run (an answer without
`dryRun: true` counts as a failed preview) and the Review pending changes sheet commits exactly the
previewed change list in one transaction, then reloads the rows. While the dry run or the sheet is
open, cell edits, Add row, Discard, the row menus and Refresh are disabled; a list that no longer
matches the preview closes the sheet and asks for a new one. Refresh also waits while changes are
pending, since a reload could move the staged rows' `__xmin`. The
editor registers the shell's leave guard while it has pending changes. When the route changes without
the guard (the command palette), pending changes stay with that table's editor until they are
discarded; without pending changes the editor is dropped with the route, so a table opens fresh.
Unlike the web page, cells of a table without a primary key are not editable, since such edits
never produce a change.

### Exchange rates

`/admin/exchange-rates` is the first native screen
([[docs/reference/native-parity/admin|admin parity]]). `ExchangeRatesModel` mirrors
`useExchangeRatesQuery` (`db_only=true`, 10-minute stale time, one request at a time) and the
refresh mutation (toast, then refetch); `ExchangeRatesPresentation` produces the summary cards and
tables with the web's formats through `VisionFormat` (six and four fraction digits, money with the
`showDecimalPlaces` setting, `Intl`-compatible locales of the four number formats, the five app date
formats and a two-digit local time). The Live/Fallback tab lives in `?tab`.

### Planned payments (phase 3c)

`/planned` is the first native screen outside the admin section and does not need admin mode
([[docs/reference/native-parity/planned-payments|planned payments parity]],
[[docs/adr/183-remaining-screens-redesign|ADR-183]]). `PlannedPaymentsModel` keeps one list per
`show_all` value like the web query key (30-second stale time, one request at a time, a failed
answer is never fresh) and maps rows with `PlannedPayment` (`mapFromAPI`, the default currency from
`app_settings`). The Next 7 days strip (`PlannedStrip`, eight local days) and Estimated monthly
convert to the default currency through the shared `ExchangeRatesModel`, so the screen and Exchange
rates share one rates cache; a payment without a rate is counted, not summed. Money stays
`Decimal`. The table (`LocalDataTable` with `LocalTableQuery`) searches, filters and sorts the raw
row fields like `VirtualDataTable`. Pause and Resume write the server's row into the cached list
and offer Undo for 8 seconds (⌘Z while the toast shows); Delete asks in an alert first. Payment
history looks up every execution's transaction in parallel and offers Retry after a partial
failure. View › Include paused writes `?show_all=true` by replacing the route. Home's planned in and
out figures open the list with a native-only focus (`direction`, `from` and `through` in the
URL, `Destination.PlannedFocus`): the active payments in that direction due in the totals'
window. The list is an approximation: Core has no occurrence expander, so a recurring payment
is listed once and stays listed when its stored date is overdue, even if its next date falls
after the window. A bar above the table names the focus, states this difference from the Home
total, and offers Show all payments. Include paused keeps the focus.

Phase 3c part B adds the rest of the page. Add payment, a strip item and the row menu's Edit open the
planned-payment sheet (`PlannedPaymentFormModel`, `PlannedPaymentFormSheet`). It has every field of
the web form, `parseLocaleNumber` amounts in the app number format and the web's validation:
errors show after a blocked submit, which scrolls to and focuses the first invalid field. Create
sends `POST`; an edit sends a `PATCH` body (`PlannedPaymentPatch`) that can carry the explicit
`null` the web sends for a cleared End date or Max occurrences. While the sheet holds edits, the
model's leave guard makes the shell ask before leaving `/planned`. Mark as paid and the match
suggestions' Review open `PlannedLinkModel`: debounced candidate fetches (the payee's merge-cluster
root when known), the local search and amount match, and `POST …/execute` with the chosen
transaction's date. `PlannedRecurringModel` drives the recurring panel. It keeps the 5-minute
pattern cache and merges the dismissed payees of the `dismissed_recurring_patterns` setting with a
per-device copy in user defaults. A dismissal saves both; the setting is written against the
baseline of its last read. Track creates the planned payment directly. The shared pickers live in
`VisionNativeUI/Components` over `PickerDataModel`: `VisionDateField` (typed date, calendar, Today and optional Clear),
`RecipientPicker`, `CategoryPicker`, `AccountPicker` and `TagField`. Every model that a view's
`.task` loads shares one request in flight, so a second caller waits for the first.

### Import & export (phase 3d)

`/import` and `/import/:batchId/review` are native without admin mode
([[docs/reference/native-parity/imports|imports parity]], [[docs/api/imports|imports API]]): the
commit receipt, the bank import card, Import history, the export card, Setup and reference and the
Review import screen (`ImportRoutes.reviewIsNative`). The export card downloads the raw body through
`ImportExportService` and hands it to `TransactionExportModel.save`, which the app target implements
with an `NSSavePanel`. The review model (`ImportReviewModel`) sends one override request per row
when a group's payee or category changes, then reloads the preview, which alone says what a group
shows afterwards; Commit and Discard replace the
route with `/import` (`NativeShellModel.replace(with:)`) and the commit hands its receipt to
`ImportsModel.showCommitReceipt`. One `ImportNoticeCenter` stacks the toasts of both pages. `ImportsModel` loads the built-in adapters once, the saved
parsers (one-minute stale time) and the history pages (ten per page, 30-second stale time), each
with one request in flight. The Bank source starts on Detect automatically (ADR-268):
`BankImportDetector` ports `bankImportDetection.ts`, reading the file's first 64 KiB against the
built-in signatures and each saved parser's header row, and the card uses a single recognised
source and waits for a choice on none or an ambiguous fit. A built-in bank runs the import
pipeline through `BackendImportsService.importStream`: the typed file and bank name go in, the
panels arrive while it runs (`ImportRunPanels`, shared with the portfolio import), then one outcome or a
thrown `DomainError`, and Cancel cancels the task. A custom or saved parser runs
`importCustom` the same way, Cancel included. A file chosen while an import runs stays in the card
when that import ends. The payee and category imports also take the typed file. The
review's preview, override and commit requests stay hand-written (the override body sends an
explicit `null`).
`CSVPreview` reads the detected columns and sample rows from the first 16 KB of the file on the
Mac, like `useCsvPreview`. A batch that needs review navigates to its review route without the
Leave this page? alert; when the import finishes after the user left `/import`, the shell stays
where it is and an Awaiting review toast offers Resume review instead. A chosen file or an unsaved
parser edit otherwise registers the shell's leave guard. A CSV opened from Finder or the dock or
dropped on a native screen goes to `NativeShellModel.openImportFile`, which pre-fills the native
card within 30 seconds (after a running import ends) and moves to `/import`; a cold launch holds the
file in `NativeShellIntentCoordinator` until the document, settings and onboarding are ready (files
over 25 MiB are refused, `CSVHandoff`; a drop or a pick in the app says so). The import never starts by itself.

### Transactions (phase 3e)

`/transactions` is native without admin mode
([[docs/reference/native-parity/transactions-and-splits|transactions parity]],
[[docs/api/transactions|transactions API]], [[docs/api/attachments|attachments API]]). The
destination is the source of truth: `Destination.Transactions` holds the `TransactionFilters`,
search, sort and one-shot selection; filter controls push a new destination through the shell,
and search and sort replace the current one (`NativeShellModel.replace(with:)`).
`TransactionsModel` loads pages of `defaultPageSize` rows
(`app_settings`, 50 by default) with one request in flight per query and drops answers for an
older query; the next page loads when one of the last rows appears. Column filters stay
client-side over the loaded rows, and column visibility is kept under `transactionsColumns` in the
`widget_visibility` setting against the baseline of its last read. Row edits,
category and payee picks and the Status toggle patch the row first and roll back when the `PATCH`
fails (`TransactionPatch` sends explicit `null`s). Delete asks first, removes the row and offers
Undo for 8 seconds, which puts the same row back, also when a read sent the held delete before
(`deleteTransaction` answers the restore that Undo runs). The inspector (`TransactionInspectorModel`)
docks beside the list from a 1024-point page width and is a sheet below it, which then presents
the Split dialog, the Delete alert and the Add sheet over itself; its tips call the
bulk update for the payee's uncategorised rows (Use for all) and set the payee's default category
(Always use). The Attachments panel (`TransactionAttachmentsModel`) uploads one multipart file,
previews with Quick Look from a temporary file and saves downloads through the export save panel.
`id` in the URL opens the inspector for that row, and `new=1` opens the Add sheet and is removed
with replace. `⌘N`, the dock menu and `N` open the sheet in place on `/transactions`, or move there
without `new=1` and open it on arrival.

Phase 3e part B adds the rest. The Add transaction sheet (`AddTransactionModel`) records an
expense, an income or a transfer; a transfer creates a payee for each account name, the outflow and
inflow legs and the link between them in one database transaction (`createTransfer`, ADR-296). A `409` shows the duplicate prompt with Add
anyway, and the form persists across Cancel until a create succeeds, guarded by the leave guard
while dirty. The payee picker offers "Add {name}" (`POST /api/recipients`). The Split dialog
(`SplitDialogModel`) splits equally, lets others pay all or takes custom amounts, rounding with
`DecimalMoney` (banker's rounding, like `ROUND_HALF_EVEN`); a created split, single or bulk,
reaches the `/owes` summary and person detail through `DataChanges`. The bulk bar (`TransactionsModel+Actions`)
acts on the checked ids or, after "Select all {n} matching filter", on the filter with
`expected_count`; tag and split stay id-only. `/owes` (`OwesModel`, `OwesView`) shows the total
outstanding and the people, and a person's detail records payments, settles, settles all, deletes
splits, exports CSV through the save panel and lists Recent transactions in a local table. Scroll
restore on back and forward stays web-only: the shell gets route reports without a history-entry
key, so it cannot tell a back navigation from a new one.

### Categories and payees (phase 3f part B)

`/categories` and `/recipients` are native without admin mode
([[docs/reference/native-parity/accounts-categories-recipients|accounts, categories and payees parity]],
[[docs/api/categories|categories API]], [[docs/api/recipients|recipients API]]). `CategoriesModel`
builds the tree from `GET /api/categories/tree` (inactive ancestors of active nodes stay as
context) and keeps `show_all` and the repeated `expanded` parameter in the route. The category
dialog sends `parentId: null` and `description: null` explicitly, and a status flip offers Undo for
8 seconds. The spec names the tree response by `$ref` to its envelope, which the generator reads
as the unwrapped data, so `CategoryTreeRequest` decodes `{ items }` by hand; the shared pickers
use it too. `RecipientsModel` pages the payees by `defaultPageSize` with the gated server search
(three characters), the server sort in `sort_key` / `sort_dir`, client-side column filters over the
loaded rows and a load-more Retry. Rows edit inline (double-click or Edit), and the default
category is patched at once (`default_category_id: null` clears it). Merge payees
(`PayeeMergeState`) loads every payee in pages of 1000 and keeps its selection when dismissed;
while a selection exists the leave guard asks first. A merge with a rule suggestion shows one
toast with a Create rule action for 10 seconds. Match rules (`MatchRulesState`) previews a pattern
before saving and drops a preview for a superseded draft. Category and payee writes reach the
other screens and the shared pickers through `DataChanges`.

### Server-owned totals and unconverted flags

Totals that the web app once summed in the browser come from the server
([[docs/adr/216-server-owned-domain-calculations|ADR-216]],
[[docs/adr/217-belgian-tax-figures-on-the-server|ADR-217]]), and the client reads them with
`getAccountTotals`, `getNetWorthByAccount` and `getPlannedTotals` plus the existing portfolio,
Owes and Home responses. Accounts hub, Net worth by account, Home planned totals and account order,
Planned totals, Who owes you and the Portfolio totals, rent and archived holdings are no longer
summed in Swift. A figure that misses a stored exchange rate stays unconverted instead of using a
built-in constant, and the server returns the unconverted currencies or counts; the Swift screens
show them as notes on Statistics, Rebalance, custom charts, Portfolio tax, Planned, Owes, Home and
Net worth. The Belgian tax figures follow the server overview.

## CI

Linux cannot build macOS apps. The `swift` job ("Swift app (macOS)") in `.github/workflows/ci.yml`
compiles the app on the GitHub-hosted `macos-26` runner ([[docs/adr/269-restart-swift-port|ADR-269]]).
`scripts/ci-classify.sh` lists the paths that cannot affect the app; every other diff runs the job,
and `CI Complete` then requires it to pass. It times out after 40 minutes. See
[[docs/guides/cicd-pipelines|CI/CD Pipelines]] for the other jobs.

The job prints `xcodebuild -version`, installs XcodeGen 2.46.0 from its release zip after checking a
pinned SHA-256, generates the project and builds the Debug app with `CODE_SIGNING_ALLOWED=NO`
(without a runtime payload). A failed build prints the unique compiler errors, then target-level
errors that carry no file prefix (a basename used twice in one target, a compiler crash, a link
error), and, when the only prefixed errors are module-resolution errors, the last 80 lines of the
log. It then runs
separate Core and UI test processes: the Core invocation skips
`VisionNativeUITests`, and the UI invocation uses `--skip-build --no-parallel --filter
VisionNativeUITests`, because serial execution keeps process-global AppKit activation, key-window
ownership and display transactions from racing. Both run before the step fails, and the log shows
only errors and failed tests. Last, it runs the tools' tests (`swift test --package-path apps/native/Tools`)
and the lint (`swift run --package-path apps/native/Tools vision-native-lint`); it also fails when two `.swift` files in one Sources or Tests target
share a basename.

The lint also covers the app target, the tests and the tools, reports declarations that nothing uses,
and checks that no target lost its safety settings (ADR-290). Exceptions have
their reason beside them (ADR-303). Only the three rules on weak tests have counted hits, and the lint also limits
the test code to a share of the app code (ADR-307). `apps/native/AGENTS.md` lists the rules and says when a test
is worth writing.
A discarded error (`_ = try?`, a bare `try?`, `catch {}`) and a database read behind `try?` are refused: optional work runs in
`DiagnosticLog.shared.attempt(_:_:)`, which writes the failure to `main.log`. When SQLite ends a whole
transaction by itself, `BackendSession` refuses every later statement of that transaction's body.

The Swift sources are hand-maintained (ADR-280), so no generated-artifact check covers them. Run
`swift run --package-path apps/native/Tools vision-native-lint` locally; the
pre-commit hook runs it too. The old `Native (macOS)` job,
the Electron-reader `native-interop` job and the audit fixtures were retired with the first port
(ADR-214), and the test that wrote bundles for the Electron readers went with ADR-307.

### Home and shared chart foundations (phase 3g part A)

`/` draws with `HomeView` once app settings load. The eleven web widget ids and their defaults
are preserved: summary cards and bank balances start hidden. The native page has the greeting
and date, spending pace hero, Needs attention, net worth, planned payments, accounts, summary
cards, bank balance history, monthly bars, category donut, forecast, and recent transactions.
The UI uses the generated theme tokens and EN/NL String Catalog.

`HomeModel` resolves `dashboard_settings` and hidden categories before requesting filtered
aggregates. Exclusions are repeated query parameters, with a separate unfiltered monthly
summary only when needed. Recent filtered rows scan additional server pages until five survive,
reusing the first transaction page. Each card publishes as its own answer lands, under the same
generation guard; the monthly summary ends the loading state.
The hero keeps the web's unfiltered month-to-date and stored planned-amount behavior. Financial
responses decode directly as `Decimal` through `InsightRequest`, which specializes the generated
OpenAPI operations through typed services. A failed
refetch for the same currency and exclusion set retains successful data; changed exclusions clear old filtered totals; entering Home invalidates its snapshot so edits on other screens
are reflected. A replaced currency request cannot publish an older answer.

`InsightTimelineChart` uses Swift Charts for grouped-bar and stacked-area layouts, and draws its lines as paths over
the plot (`VisionLineChart`, [[docs/adr/313-a-chart-draws-its-own-lines|ADR-313]]). Negative
bank balances use lines instead of a misleading positive stack, as on the web. Hover, arrow keys,
Home/End and Escape display the original decimal values. Range compare (`scrub.ts`) runs on the
charts the web makes scrubbable: bank history, the cash-flow forecast, net worth, the portfolio
value charts and the research price, compare, forecast, chart-builder and watchlist charts.
`ChartScrub` ports the gesture (drag, or click, move, click; a pinned range until the next click,
Escape or focus loss; Shift+arrow from the keyboard; dropped on a new timeline), `ChartScrubView`
the per-series rows, and `ChartRangeCompareLayer` the tinted band, value dots and Δ readout.
The bank history and forecast share the selected date and range. The net sparkline scrubs the
summary amount and returns to the latest month after release. Category slices navigate with
`category_id`, `uncategorised`, or the remaining `category_ids`; recent rows use the native `id`
inspector parameter.

Every native chart follows the web chart primitives through the shared helpers in
[[apps/native/Sources/VisionNativeUI/Components/ChartSupport.swift|ChartSupport]] and
[[apps/native/Sources/VisionNativeUI/Components/ChartAxisTicks.swift|ChartAxisTicks]]: the legend is a
`ChartLegendRow` above the plot (below it for the bank history, Net worth and custom charts, absent for
single-series and Tax charts); lines and areas are monotone-smoothed; line and area charts fit the value
axis to the data (range plus 8 %, niced with d3's rules, never zero-based) while bar charts keep the zero
baseline; the value axis shows about five ticks over a dashed 35 % grid, compact (`6,5k €`, from
`VisionFormat.currencyAxisCompact`) unless the web uses the full currency format; x labels are `MMM yy`
months, the app-format month (`05/2026`) on Home, or day numbers for a month forecast. Unstacked areas
fade from 22 % of the series colour, stacked areas fill at 55 %. While macOS asks to
differentiate without colour,
[[apps/native/Sources/VisionNativeUI/Components/ChartPattern.swift|ChartPattern]] gives the lines of a
chart their own dashes and its bars and stacked areas their own hatching.

Forecast mode and rolling-day controls preserve the URL and call the existing forecast services;
Swift does not calculate forecasts. Scheduled ledger transactions and planned payments are already
included in the server series and are not added again. Cumulative uncertainty bands use only the
server's cumulative bands. Diagnostics loads the rolling backtest on demand, shows MAE/RMSE/MAPE,
persisted accuracy sparklines, and the web's shrunk inverse-MSE weight preview.

Customize preserves other pages and unknown widget ids in `widget_visibility`, saves with the
previous JSON value as `expected`, and rolls back the UI on failure. The shell binds only the
`vision.home.dismissedAccountInactivity` and `dismissed_upcoming_planned_payments` local-state
keys through the raw-state store (`NativeShellStorage`). Add transaction reuses the native sheet and leave
guard; a successful creation navigates to `/transactions?id=…`.

The parity mapping is in [[docs/reference/native-parity/home-and-statistics|Home and Insights]].
The macOS build, SwiftUI runtime behavior, and Demo visual comparison remain unverified locally.
Insights uses the native implementation below, and the shared report sheet is native (phase 3p).

### Insights, saved charts, and the report handoff (phase 3g part B)

`/statistics` draws `StatisticsView` with the six existing tab ids. `StatisticsModel` opens on All
time (ADR-266) or, with `?window=24m`, the local first day 23 months ago through today; it resolves the statistics exclusion
scope, and fetches monthly, category, payee, and payee-by-year aggregates in parallel. Tab changes
reuse the snapshot. Each chart can independently use the filtered or unfiltered snapshot, while
the payee details keep their server-filtered, alias-aware population. A changed currency, window,
or exclusion set cannot display totals from the previous query; failed refreshes of the same query
retain successful data. The shell's settings-read revision refreshes these models after the web
settings dialog's 500 ms persistence debounce, even when date/currency formats did not change.

The monthly rhythm excludes the current month from best/worst comparisons when completed months
exist. Category amounts use the explicit income/expense split, including refunds, and ordered path
segments take precedence over legacy colon-delimited labels. Pivot ancestor rows roll up their
canonical descendant ids without counting transactions twice. Metric, year, expansion, 12-month
column paging, sticky labels, and transaction drill links are native. Payee details reuse the
shared searchable, sortable, filterable table and reveal additional loaded rows on scroll. Yearly
summaries and Sankey flows continue to use the backend's aggregates. Sankey labels and category
colors follow the existing reserved-id and stable-hash rules.

`SavedChartsModel` retains the saved-chart schema, excludes internal `autochart:` records, and
fetches payee/tag pivots for selected sources. The builder preserves all seven type/variant
combinations, monthly/yearly buckets, clearable date bounds, dynamic All sources, searchable
multi-selection, and a debounced live preview. Yearly bounds compare year prefixes, and dynamic
sources retain eight leading entities plus Other. Saving explicitly sends null for cleared bounds.
Historical FX fallback remains visible. Native menus edit and delete charts, with confirmation.
`StatisticsDigestModel` reads existing deterministic findings and persists the same dismissal shapes;
it does not run a new detection or forecast engine.

The header's PDF action opens the native report sheet at `/statistics?export=pdf`, preserving tab
and window parameters. Closing or downloading removes only `export`, with replace, and returns to
the screen. The same sheet handles financial, portfolio, and tax reports (see
[[docs/architecture/native-app#Shell overlays and reports (phase 3p)|phase 3p]]).

### Belgian tax computation prerequisite

`POST /api/belgian-tax/compute` runs the existing PIT/household engine from
`packages/shared-utils/src/belgianTax/`, shared with the frontend through compatibility exports.
The endpoint accepts a complete v2 household, validates the existing settings schema, and returns
both the household result and the compatible PIT calculation. It does not read or write settings
or filing records. Unknown-year approximation and issue codes retain the engine's behavior.

`TaxComputationService` uses the generated `computeBelgianTax` operation. Generated monetary
and rate fields decode as `Decimal`; Swift does not calculate taxes. The existing tax scenarios
and golden parity tests exercise the moved engine, and HTTP/native-adapter tests cover the new
boundary. `GET /api/belgian-tax/overview` now handles read-only v1/v2 hydration and live/historical selection,
returning frozen figures and original CAS baselines. Fully frozen records skip computation; legacy
frozen PIT with no household result retains its PIT while deriving that missing breakdown. Missing
legacy fields stay unavailable. The native `TaxOverviewModel` caches the selected year, clears
amounts on a failed year change, and guards against older requests replacing a newer selection.
Shared schema/migration/default modules keep React's existing behavior and lazy loading.

### Tax overview, profile, and year actions (phase 3h)

`/tax` now renders in SwiftUI. `TaxOverviewView` composes the filing masthead, disclosures,
server-computed income/reserve charts, yearly chart, frozen multi-year trend and comparison,
current inputs, possible deductions, transaction-derived deduction review, and all eight widget
visibility controls. Year selection remains `?year=YYYY`. Loading/read failures replace the
statistics-dependent content; changing the year, currency, or settings invalidates old data and
late responses cannot replace a newer selection. Missing legacy frozen fields display as
unavailable; Swift does not reconstruct them.

`GET /api/belgian-tax/dashboard` supplies chart series, recorded income per partner, recorded
portfolio taxes, year comparison calculations, household presentation rows, rule-key groups,
live-profile suggestions, and the viewed v1 projection for CSV. Native callers resolve the
Statistics exclusions and send the explicit last-24-month calendar window. Owner attribution,
frozen PIT scaling, reserve proration, and all fiscal formulas remain shared TypeScript.
Recorded portfolio taxes retain the web latest-rate conversion; inactive investments are included.
See [[docs/api/belgian-tax|the Tax API]] and [[docs/api/info|deduction candidates]] (`partnerShares`).

The six-step `TaxProfileSheet` edits the v2 household: relationship/events and claimants,
per-partner activities and expense methods, home/residences and regional mortgage inputs,
category sources, deductions/dependents, and region/communal rate. `TaxProfileModel` sends
stateless backend previews after a 300 ms debounce and persists edits after 500 ms through the
existing atomic `saveSettings` operation. CAS baselines come from the overview and advance only
from acknowledged writes. Save configures the profile; closing flushes pending changes. Earlier
edits remain saved when the sheet closes, matching the web's write-through behavior. Filed
profiles stay locked until amendment or unfiling; failures/conflicts preserve the draft and surface
an error rather than silently overwriting another editor.

`TaxActionsModel` creates missing snapshots, freezes/unfreezes calculations, marks/unmarks
filings, and records history through the same atomic settings API. Freeze/file computations run
in the TypeScript backend; metadata retains the frozen household result and calculation.
`TaxYearCSV` exports the existing input/calculation columns through the native save panel, with
Decimal precision, escaped fields, and spreadsheet-formula protection. Deduction confirmations
use server-returned partner shares, include the incomplete-year confirmation, and persist the
structural household patch with CAS. Dismissals keep the `dismissed_deduction_candidates_v1` local state in the raw-state store.

The Tax PDF menu sets `export=pdf` on `/tax`, preserving `year` and other query values. Phase 3p
mounts the shared native report sheet; closing removes only `export` and retains the native Tax
view. File Print/Cmd-P captures the loaded page through `NativeTaxPrintSnapshot`, independently of
PDF export. These implementations do not establish rendered print, visual or keyboard parity;
see [[docs/reference/native-parity/tax|Tax parity]] and the phase-3p validation notes below.

The portable checks cover models, API adapters and generated outputs.
Those phase-3h checks did not include a full macOS app/package run or the owner's Demo visual pass;
subsequent automated build evidence is recorded in [[docs/reference/native-parity/agent-handoff|the handoff]].
See [[docs/reference/native-parity/home-and-statistics|the action mapping]] and
[[docs/features/statistics|Statistics]] for the remaining review surface.

### Portfolio, holdings and wealth tools (phase 3i)

`PortfolioScreens` composes shared read models, retained editor drafts, Rebalance and Net Worth.
`PortfolioScreenView` owns the root detail sheet and the editing presentation. Nested editors
present above the detail without losing its selection; closing a successful archive/delete closes
an active detail. Dirty drafts register the native leave/quit guard. Explicit Cancel resets the
form; Escape or the sheet close keeps applicable edit/trade drafts, matching the web.

With Settings › Appearance › Company and coin logos on (`assetLogos` in `app_settings`, off by
default; Swift app only), the asset pages and the overview's holdings list show a company or coin
logo where one exists (`AssetLogoSource`, `AssetLogo`): Financial Modeling Prep's public `image-stock`
images by ticker for stocks and ETFs, and the pinned `cryptocurrency-icons` 0.18.1 PNGs on jsDelivr
for crypto. Only the ticker is sent. Each address is fetched once per session; a failure, an
unknown ticker or no network keeps the asset-class glyph. Metals use Vision's own gold-bar glyph
(`VisionSymbol.goldBar`) in place of the web's gem on the asset pages and tiles; the sidebar keeps
the generated navigation symbol.

`PortfolioModel` consumes typed Decimal responses for canonical active summaries, performance,
broker partitions, exposure and prices. Currency/period revisions reject late reads. The eleven
widget choices preserve other pages and forward the complete original CAS baseline. Portfolio
transaction histories page until complete; incomplete or oversized histories cannot enable a lot
assignment. Ambiguous retag retries retain their UUID per request fingerprint. Broker defaults
use instrument history, then the latest global manual trade, then an active account.
Initial purchases of property, savings products and bonds skip these defaults.

The additive `portfolio-summary?active=false` scope provides canonical all-holding data and an
explicit `archivedPresentation`. The latter retains the existing web archive's ordinary-history
and current-FX presentation, plus its dated in-kind income bridge. Native archive views consume
that presentation rather than substituting the active canonical calculation. Default active totals
and their cache remain unchanged; scope and currency use separate cache entries. See
[[docs/api/portfolio-summary|the summary contract]]. Raw quote amounts seed edit fields; display
columns retain the canonical response currency. Optional unavailable FX decomposition is shown as
unavailable. The OpenAPI generator keeps snake_case/camelCase compatibility aliases as distinct
Swift members when ordinary camelization would collide.

Ticker queries are restricted to Yahoo-provider identities, including the existing configured-id
or symbol fallback. Polling stops while hidden, inactive or offline; reduced motion and hover stop
animation. News displays six articles and validates external HTTP(S) links. Exposure imports retain
the existing typed server contract and 1 MB limit, and report holdings that kept a classification
set by hand. `PortfolioClassificationModel` drives the Classify holdings sheet (ADR-267) from the
exposure card or a holding's row menu: search, multi-select with bulk sector and country, and one
`savePortfolioExposureClassifications` write of the changed rows. The five asset pages reuse guarded histories,
price disclosures and native forms while retaining their distinct layouts.

`RebalanceModel` sends targets and reserve floor to the existing TypeScript operations. It first
loads commitment-aware candidate cash, applies the custom cap, then asks for the plan. Fiscal,
valuation, FIFO and deployment engines remain in TypeScript. URL drafts, saved plans and CAS
conflicts preserve the web's input behavior. No trades are executed by this screen.

`NetWorthModel` reads the full daily chart series independently of newest-first table pages,
deduplicates table dates and uses raw page counts for offsets. Its period window uses Gregorian
calendar days in the local timezone and anchors to the latest snapshot. Account rows combine
server broker partitions and guarded stored-rate conversions, excluding cash from holdings-only
wallets. Reconciliation remains visible when those totals differ from the headline. Refreshes
cannot leave an older pagination spinner active or restore a period selected before an awaited
price refresh. Cached/historical quote notices retain the refresh metadata.

Completed price refreshes invalidate the other wealth screens through the shared coordinator's
data revision, including when navigation happens during the request. The totals are read
again whatever the providers answered, and a refresh that failed keeps its error on the screen.

Phase 3p mounts the shared native PDF sheet on overview and asset routes. `export=pdf` preserves
all other parameters, and closing removes only that key with replace. The legacy performance redirect
remains owned by the web router, which reports the resulting native Portfolio route. Net worth has
its own loaded-page native print snapshot. Rendered print and synthetic Demo visual/keyboard review
remain open gates; see [[docs/reference/native-parity/portfolio-holdings|Portfolio parity]] and
[[docs/reference/native-parity/portfolio-wealth-tools|Wealth tools parity]]. Portfolio import and
Portfolio Tax were still web surfaces at phase 3i; the following phase ports them.

### Portfolio Import and Portfolio Tax (phase 3j)

`PortfolioImportScreens` coordinates the advanced parser, multi-statement session, paginated history
and batch review models. Native file selection/drop reads security-scoped files with the existing
50 MiB limit. `PortfolioImportService` sends their original bytes to the additive, read-only
`POST /api/portfolio/import/probe`: complete-source CSV/XLS/XLSX detection, source-account identities,
separator and bounded header/sample preview remain in shared TypeScript. The dropzone accepts `.csv`,
`.xlsx` and `.xls` (Saxo XLSX and IBKR funding workbooks included). Probe failures stay explicit;
this endpoint creates no batches or financial records. The Swift controls edit parser configuration
and routing rather than parse financial amounts or infer an ambiguous broker destination.

The advanced parser retains custom mapping, maintained presets, source hints, saved parsers,
progress and the existing custom import behavior. Multi-statement sessions stage sequentially through
the existing SSE operation and require a verified review-required result with zero imported rows.
Stop waits for the active upload so its batch is retained. Session checkpoints contain staged batch
metadata and reviewed routing/policy settings, excluding file bytes. Native reads and serializes
the same two session keys through the shell state store, where they live for the app session only
(they are never written to `raw-state.json`). A staged IBKR batch can be added to the review
scope. Source, routing or policy changes drop the reviewed plan and the owner's row answers.
The reconciliation follows [[docs/adr/236-simplify-portfolio-import-reconciliation|ADR-236]] and
[[docs/adr/239-import-review-owner-choices|ADR-239]]: one full-history reviewed session, with no
scopes, cash funding policy or plan fingerprint.

`PortfolioImportReviewModel` rejects malformed route IDs, resolves complete server-resolvable groups
to an active investment or explicit new holding, and refreshes the authoritative preview after writes.
The investment picker pages and verifies the complete active source. The multi-statement model
sends `{batch_ids, adopt_policy, batch_policies, row_choices}` to the reviewed-session
reconciliation preview and commit (the server rejects the removed `scopes`, `cash_funding_policy`
and `expected_plan_fingerprint`). `row_choices` holds only `keep_both` or `same_transaction`: each
cross-format dedupe blocker (Saxo CSV and XLSX, IBKR CSV and funding workbooks) is settled per row
in the review, the plan must echo the request, and Commit stays disabled while a blocker or a
policy-required action is open. Server proof, lot/custody, correction, income/cash and immutable
receipt logic is reused without a new migration or import writer. The native wallet receipt
preset is gone, as in React. Batch history retains
pagination and guarded rollback. A failed commit, upload or rollback shows its text and can be tried
again; a commit needs a new preview first. Coordinated invalidation refreshes affected wealth screens
and any visible Home, Insights, transaction or account view after cash/ledger writes. See
[[docs/api/portfolio-imports|Portfolio Import API]] and
[[docs/reference/fund-holdings-import-contract|the evidence contract]].

`TaxYearSelection` accepts exactly four ASCII digits, stored snapshot years or the live-year window
from 30 years back through one year ahead. `TaxScreens.loadRoute` reads the authoritative live
profile before adopting or replacing the URL, preserving unrelated parameters and an already
viewed fallback year. It retires prior year reads before awaiting that probe, including when the
new probe fails. Before that probe, and once after the first settings load, the live household
advances to the current calendar year like the web `_advanceLiveYear`: the old live year is
archived as its snapshot when none exists, and a saved profile of the new year becomes live.

`PortfolioTaxView` reuses `TaxScreens` for the shared profile, historical year/status actions and
native CSV, with the seven configurable Portfolio Tax widgets, recorded/manual costs and PIT budget.
`PortfolioTaxModel` uses `getBelgianPortfolioTaxDashboard`, validates the selected year/currency and
rejects late context revisions. Custom DTOs decode financial values directly as `Decimal`; charts
convert coordinates only. All fiscal/FX amounts, cost bucket precedence, null dividend uncertainty,
estimates and rate badges are computed by shared TypeScript. Source parity keeps the first 500
name-ordered investment metadata rows with their transactions of the viewed year, active
canonical values and the explicit archived/current-FX presentation. Historical selections filter
recorded costs, manual keys, dividends/buy legs and annual tables while retaining current all-time
gains/current-value estimates and selected frozen-first PIT. See
[[docs/api/belgian-tax#Read Portfolio Tax widget data|the exact dashboard contract]].

Manual adjustments and tax classifications edit the live household year even when viewing history.
`PortfolioTaxSettingsDraft` preserves other years, archived entries and unknown fields in both maps;
`PortfolioTaxService` sends one existing atomic `saveSettings` CAS request with unchanged original
baselines. Conflicts or failed acknowledgements retain the open form and its submitted baseline;
success requires a fresh authoritative read before opening another editor. Missing settings seed empty
maps without replacing absence baselines. Widget settings preserve other pages. The shared profile
sheet still writes through its retained draft. Portfolio Tax has no PDF action; PDF export on the
earlier Tax/Portfolio routes uses the native report sheet.

Portable Core/API/route and golden estimator checks cover these paths. The full macOS package build
and the owner's synthetic Vision Demo visual/keyboard checks remain pending. Implemented action
mappings are recorded in [[docs/reference/native-parity/portfolio-wealth-tools|Wealth tools parity]];
[[docs/features/portfolio-import|Portfolio Import]] and [[docs/features/portfolio-tax|Portfolio Tax]]
retain the shared processing contracts.

### Analysis workspace and Monitors (phase 3k)

![[docs/diagrams/system-architecture.puml]]

`AnalysisScreens` coordinates `AnalysisModel` and `AnalysisWorkbenchModel` for `/analysis`.
`AnalysisWorkspaceView` composes the catalog-backed visual builder, SQL editor/history, financial
parameters, result table/charts/pivot, refinement workbench and reusable-analysis library. Native
controls send approved dataset/column identifiers, opaque SQL and plans to the existing restricted
TypeScript execution APIs. Financial datasets, FX, formulas, calendar/preparation operations,
scenario evaluation, sensitivity and goal calculations stay server-owned. `AnalysisService` uses
generated operation metadata with custom lossless dynamic DTOs; decimal strings, unsafe identifiers,
JSON cells, units, scope, coverage and provenance survive decoding. Chart coordinates alone use
floating point; labels and tooltips retain original values.

Explicit Run/Cancel, bounded paging and request/signature guards retain the last usable result and
mark it outdated when its inputs change. Pivot cells drill against the current pivot plan independently
of an older main table. Workbench previews debounce and reject superseded input signatures; Apply
runs the complete existing TypeScript transformation pipeline and preserves returned completeness,
lineage and errors. Money-aware presentation requires compatible units and complete source scope.
Leaving the workspace cancels previews and retires read generations, resets per-visit state and keeps
SQL history plus already-started write acknowledgements. See
[[docs/reference/analysis-contract|the Analysis contract]] and
[[docs/features/analysis-workspace|Analysis Workspace]].

Saved definitions, run preferences, version history/restore and generated or JSON edit proposals
reuse the existing versioned APIs. Native selection/draft guards prevent a late response from
replacing another selected source. Restore carries the selected expected version; proposal preview
and Apply require the same saved definition and base version. Server conflict/error responses stay
visible. Names, source references and presentation settings remain metadata edits rather than
unrelated financial-query changes.

`AnalysisInterchangeService` runs in the app: the server interchange endpoints were removed with
the browser-side implementation (#339, [[docs/api/analysis|Analysis API]]), so `AnalysisInterchange`
is a Swift port of `packages/shared-utils/src/analysis/interchange.ts` and `workbook.ts` plus the
size limits, attachment inference and export snapshot validation the Express layer added. It is
pure and deterministic, makes no network or database call and evaluates no formula. CSV imports
retain stable SHA-derived identities and replace the same attachment, while workbooks receive new
identities and append. Removing an attachment removes its `inputId` joins. Original decimal
strings and provenance column IDs survive; workbook formula cells are ignored as null and counted,
imported unit metadata is unavailable, and formulas are never executed. Imports keep the existing
five-attachment, 1000-row and 32-column caller limits; scenario CSV is bounded at 1,000,000 bytes
and XLSX at 10,000,000 bytes. Export writes up to 100,000 XLSX rows without silently truncating.
Any defined, current captured snapshot can export, including a paged/truncated snapshot whose
window is retained; chart completeness gates do not block report export. CSV formula escaping,
stored ZIP/CRC checks, Excel 1900 dates and precision-preserving workbook text match the shared web
implementation (`AnalysisInterchangeTests` compare against it). See
[[docs/api/analysis#CSV and workbook interchange|the Analysis API note]].

`AnalysisMonitorsModel` and `AnalysisMonitorsView` implement the separate `/analysis/monitors`
route: paged rules and dossier targets, exact string thresholds, schedule/cooldown editing,
enable/disable, explicit Check/Delete, observations and inbox read state. The screen polls rules and
inbox while visible; target selection and observation reads have independent generations. Mutations
retire reads both before and after the server action, then refresh authoritative state, preventing
an earlier read from overwriting a completed write. The existing local TypeScript scheduler and
monitor service own comparisons, persisted baselines, episodes and notifications; Swift does not
evaluate conditions or invoke providers. See [[docs/features/analysis-monitors|Analysis Monitors]].

Portable Core/presentation, backend route and browser/Node golden checks cover these paths. The full
macOS package build and synthetic Vision Demo visual/keyboard review remain pending, including
EN/NL layout, focus, query cancellation, chart/pivot interaction, version/proposal dialogs and monitor
errors. [[docs/reference/native-parity/analysis|Analysis parity]] records implemented controls.

### Research Home, Markets, Lookup, Watchlist and Compare (phase 3l)

`ResearchScreens` coordinates exactly five native routes: `/research`, `/research/markets`,
`/research/market`, `/research/watchlist` and `/research/compare`. `ResearchHomeView` and
`ResearchMarketsView` reuse the maintained catalog, paged watchlist/holding metadata, quote batches,
news links and native search. `ResearchMarketLookupView`, `ResearchWatchlistView` and
`ResearchCompareView` retain the source query parameters, dialogs, filters, provenance and explicit
error/unavailable states. Chart Builder and the remaining Research/AI screens
follow in phases 3m and 3n below.

`ResearchService` reuses existing Research/Market/Watchlist/mapping/investment operations with
custom lossless DTOs, which carry the retained metadata, so provider/source/request identity is available to the native provenance controls. Provider price
leaves remain optional/nullable, decimal values decode directly as `Decimal`, and unknown fields
remain in raw values. Missing provenance source stays unavailable rather than inventing live data.
`ResearchReadCache` coalesces current scoped reads, caches successful replies and retains prior usable
model rows with a scoped error on refresh failure. Search debounces and hides old-query hits;
route/symbol/range/selection generations discard late reads. Visible children own delayed polling;
the coordinator propagates online/route changes, resets applicable local controls on entry and
retires departing reads while preserving already-started write acknowledgements. A read in flight that
no screen asks for again within a second of leaving is cancelled (`ResearchReadCache.abandonReads`).
Settings and the other global overlays preserve the current Analysis/Research visit, its drafts and the
Lookup dirty-form guard. `NativeShellModel.routeDidChange` retires those visits on an actual path
exit, including navigation that occurs while an overlay covers the native screen.

Display presentation is computed in the app: the `computeResearchPresentation` operation was removed
with the browser-side helpers (#339, [[docs/api/research|Research API]]), so `ResearchPresentation`
is a Swift port of `packages/shared-utils/src/research/{presentation,compare,indicators,unitMath}.ts`
and of the input schema of the removed route. It computes Compare rebased rows, statistics and
timestamp-aligned correlations, Chart Builder indicators and OHLC fallbacks, Watchlist
list/chart/add target facts, provider-history quotes, analyst verdict/bar fractions and market-add
two-of-three previews from the values the screens already fetched, with no extra provider,
database, settings, FX or quota call. The TypeScript does its arithmetic with IEEE-754 doubles, so
the port uses `Double` in the same operation order and prints numbers as `JSON.stringify` would;
original provider order, duplicate/gapped timestamps, null warmups, percentage conventions and
existing quote/booking currency behavior remain intact. Golden fixtures from the TypeScript
helpers (`ResearchPresentationGolden`) pin the output. Swift also performs structural sorting and
chart geometry.

Lookup retains provider-mode history and regular symbol-mode quote/chart/news/analyst/scorecard
reads, existing mapping operations, Watchlist add and market buy/sell drafts. The server preview
supplies effective/derived unit fields and consistency; the existing trade writer remains
responsible for persistence and validation. Scope/selection guards keep previous-symbol replies
from replacing a new draft. A changed mapping instrument/investment identity resets proposal, audit
and selection state rather than attaching the previous context to a new holding. The quote-native
price seed can differ from the default booking currency; this existing source behavior is retained. A failed write keeps the form and its text, so the user can try
again, and a successful one invalidates the portfolio and the watchlist.

Watchlist batches list metrics after the existing list and quote reads, computes chart/add facts
from their matching source values, and displays the existing item currency without adding FX.
Target edits PATCH only `target_price`; the added-price snapshot is immutable. Mutations retire
reads before and after callbacks and refresh authority on success or failure. A selected chart stays
selected until its actual row is removed. Add requests retain quote/selection scope. Compare preserves repeated-symbol URL normalization,
maximum six symbols, eager chart plus scorecard reads even on the other tab, provider/source notes,
fundamental ordering and first/last available history hints. Its presentation result is accepted
only for the current input/generation; undefined or constant correlations remain unavailable.

Named OpenAPI schema corrections record unchanged Market search `{items}`, quote/news `{items,total}`,
paged Watchlist `{items,total,limit,offset}`, nullable Research leaves and investment history
`{investment_id,provider,points:[{timestampMs,price}]}` with actual `from_ms`/`to_ms`/`db_only` queries.
No migration, fiscal semantics or provider-selection change accompanies these ports. Portable native
model/transport tests and frontend/backend source goldens cover the paths, including an independent
comparison against the pre-extraction source. The full macOS package build and synthetic Vision Demo
visual/keyboard checks remain pending. [[docs/reference/native-parity/research-and-ai-chat|Research
parity]] records action coverage; [[docs/features/research|Research]] retains the shared processing boundaries.

### Research Chart Builder and Forecast (phase 3m)

`ResearchChartBuilderScreenView` mounts `/research/charts`; `ResearchForecastScreenView` mounts
`/research/forecast`. The Life scenario panel was removed ([[docs/adr/230-remove-life-scenario|ADR-230]]), so
Forecast has no scenario panel. These extend the five native Research routes from phase 3l.
Dossiers and AI Chat/Investigation are in phase 3n below.

`ResearchChartBuilderModel` owns series, provider-pinned macro search, indicators/oscillators,
local layouts and clipboard sharing of portable chart URLs. Ticker/macro reads retain
source scopes and provider metadata. `ResearchPresentation` (above) produces aligned
price/volume/OHLC, rebasing, SMA/EMA/Bollinger and raw-close RSI/MACD rows from the fetched
history; native charts convert coordinates and edit structural settings. Late state/range
responses lose their generation authority. Empty/unavailable series and warmups remain explicit.
Presets, axes, log/rebase controls and series/indicator limits retain the source behavior.

`ResearchChartLayoutStore` reads and serializes the same
`vision.research.chartBuilder.layouts.v2` local key through the raw-state store. It restores
the complete library before editing, queues writes, reports storage failures and retains the
portable version/state format. Limits remain 20 layouts, five series, 20 indicators, periods
1..500, 250,000 UTF-8 bytes on save and the source UTF-16 read bound. Shared URLs use the same
versioned base64url state and 20,000-character cap; a valid share is consumed through the existing
route update. Copy Share encodes the current structural state, appends the route to
`vision://open` (`vision-demo://open` in the Demo, `DestinationURL.url(_:scheme:)`, ADR-272; the app registers
the scheme in project.yml and opens such a link through the Go menu's navigation path) and copies
the resulting link to the clipboard, with a visible success or failure notice. No
financial data or simulation result is persisted.

`ResearchForecastScreens` coordinates `ResearchForecastModel`.
Main Forecast keeps its 450 ms debounce, five-minute cache and source defaults, calls the existing
server projection API (a zero target counts as none, as on the web) and rejects stale input/generation/visit results. Invalid or still-pending
main input hides prior output. Custom DTOs retain raw Decimal bands, metadata, absent values and
unavailable extensions. Native rendering uses the six returned percentile/capital series; no
simulation, drift, probability or contribution arithmetic is recreated in Swift. Required numeric
available-result fields retain the canonical client guard even where OpenAPI records nullable
wire overflow. An overflow is an error rather than a zero projection.

Shared/backend tests and immutable frontend goldens verify monetary preparation, comparability,
missing values, overflow/client rejection and unchanged projection behavior. Native Core/UI owners
have separate focused transport/state checks. Full macOS package, responsive drawing, VoiceOver,
keyboard and synthetic Vision Demo review remain pending; code coverage in
[[docs/reference/native-parity/research-and-ai-chat|Research parity]] is not a rendered verification.

### AI Chat, Investigation and Research Dossiers (phase 3n)

`AIChatScreenView` mounts `/ai-chat`; `ResearchDossiersScreenView` mounts `/research/dossiers`.
`AIChatScreens` keeps Chat and Investigation mounted through mode changes. The `mode` and `c`
query parameters retain source selection, and the Ollama banner and conversation rail belong only
to Chat. Same-visit mode/conversation updates do not independently refetch stale page-wide provider
queries. Native overlays retain the screen; a real route exit retires page reads and resets local
drafts. Full macOS package and synthetic Demo review remain pending.

`AIChatModel`, `AIChatService` and `AIChatStreamStore` retain conversation paging, explicit
create/rename/delete, the composer model/tools controls, the JSON operations and the typed turn
stream. Each
conversation’s stream generation protects tokens, tool messages and terminal receipts; the stream
store remains separate from page-read lifetime. Leaving the page does not implicitly stop an
ongoing chat turn. Stop keeps partial output, and Retry Last Turn remains explicit rather than
replaying a failed POST automatically. Typed raw DTOs retain Decimal tool values, usage, message
status and unknown provider/result fields. Existing source completeness and streaming states remain
visible; no new tool, model route or financial engine is introduced.

Outgoing tool messages receive a `toolPresentation` sibling without changing `toolResult`.
Shared `packages/shared-utils/src/ai-chat/toolPresentation.ts` derives ordered first-row columns,
axes and source pie proportions before Swift loses JSON member order. It retains explicit empty
x keys, nested-array rows, ignored legacy axis metadata and Recharts default signed sector
composition, including no sectors for a nonpositive sum. Native charts draw returned geometry and
format retained values; stored results and model prompts stay unchanged. SSE, JSON turns and
historical conversation reads use the same enrichment. See [[docs/api/ai|AI Chat API]].

`AIInvestigationModel` uses the existing jobs, status and documents endpoints. Investigations are
local-only ([[docs/adr/229-remove-cloud-ai-codex-and-agentcloak|ADR-229]]): the route is fixed to the
configured Ollama endpoint, so there is no cloud model, disclosure preview, grant or record state.
Form preferences retain exact currency/benchmark/depth/model fallback rules and EN/NL language.
Public symbols and web queries remain separately authored; selected evidence remains the inspected
text. Native rendering retains capability/reference/preflight metadata, facts, calculations,
interpretations, evidence locators and the existing saved-analysis link.

Status alone follows the source 60-second TanStack freshness and mount/reconnect policy, with
no automatic retry loop. Reads do not wait for an internet connection: the answers come from this Mac
([[docs/adr/295-mac-app-second-pass|ADR-295]]). Successful
status receipts are shared with Settings without another provider request. Documents remain a
mount-only manual read.

While the AI page is open, `AIChatResidency` keeps the selected Ollama model loaded
([[docs/adr/248-ollama-request-tuning|ADR-248]]): it warms the model 2 seconds after it is known
and every 4 minutes while the app is in the foreground (`warmAiModel`), and releases it
(`releaseAiModel`) when the page is left or the model changes. These calls are best-effort hints
that the backend answers with 204 even when it cannot act. It does nothing for the Apple
Foundation model ([[docs/adr/246-apple-foundation-models-helper|ADR-246]]), a missing model or an
unreachable Ollama. The model picker offers the Apple Foundation model, which has no residency or
memory fit; for other models Settings shows the memory fit line from `getAiModelFit`.
The current job uses the source manual 1.2-second polling policy while the page remains mounted,
including hidden mode and background intervals; failed polls are silent. A slow GET does
not postpone later interval ticks; published snapshots restart the interval and retire older read
authority. Polling stops at
completed, failed, cancelled, partial or waiting. Resume uses the current scope and the source
clarification. Cancel leaves local job state to any already-active poll. Document upload passes the original
file bytes and name to the in-process ingest; document deletion retains its confirmation. Job/history deletion keeps its
immediate source action. Visit/write guards prevent late reads restoring deleted
or departed state. No job recovery browser or additional provider request is added. See
[[docs/api/ai-research|AI Research API]] and [[docs/features/ai-chat|AI Chat]].

`ResearchDossiersModel` retains the source 500-row list pages, explicit editor drafts, current links,
evidence/document anchors, immutable versions, conflicts and server JSON exports. Saving sends the
captured expected version; a stale editor gets a conflict rather than overwriting newer content.
Restore creates a new version. New/switch with unsaved edits and delete/restore/reload retain their
source confirmations; selecting the current dossier preserves the draft. Changing a linked document
clears its four citation anchors, and only a literally empty source title is filled automatically.
Deleted links retain their saved labels. Export one/all reads the existing server export operation
and saves its captured JSON; there is no dossier import or financial transformation in Swift.
Selection/visit guards and write acknowledgements protect newer drafts from stale reads. See
[[docs/features/research-dossiers|Research Dossiers]] and [[docs/api/research-dossiers|its API]].

Focused Foundation transport/state tests and TypeScript inference/Recharts tests cover these
contracts. The native parity inventory records code coverage; responsive rendering, VoiceOver,
keyboard behavior and Vision Demo acceptance still require macOS. The architecture/flow catalogue
shows native clients calling existing backend services, with tool presentation staying in shared
TypeScript on the server.

### Settings and global notices (phase 3o)

![[docs/diagrams/frontend-state-management.puml]]
![[docs/diagrams/frontend-data-flow.puml]]

See also [[docs/diagrams/system-architecture.puml|System architecture]].

Settings is a window of its own (`SettingsWindowController`, `SettingsWindowRoot`) with eight panes:
General, Appearance, Insights, Behavior, AI & research, Privacy, Backup, and About & maintenance.
`NativeSettingsWindow.swift` is a `NavigationSplitView` with a source list and a search field that
finds a setting by name. The `NativeSettings*.swift` views under
`apps/native/Sources/VisionNativeUI/Screens/Settings/` use shared section/group/row primitives.
`NativeShellModel.settingsSection` holds the open section. Settings is not part of the page history:
a link with `?settings=<section>` opens the window and leaves the page where it is
([[docs/adr/294-mac-app-behaviour|ADR-294]]). Settings, action notices, onboarding and the
shared report sheet all render natively.

`NativeSettingsModel.swift`, `NativeSettingsDefaults.swift`, and `NativeSettingsService.swift` under
`apps/native/Sources/VisionNativeCore/Settings/` retain the existing settings API and raw first-read
CAS baselines. App and dashboard envelopes are migrated into editable defaults while preserving
unknown fields; optional AI model/depth/benchmark absence stays absent. Initial hydration does not
save. Theme writes retain the source four known fields (`mode`, `schedule`, `variant`,
`systemAccent`). Each preference key has its own 500 ms debounce and serialized write lane. Only
a stored value advances its baseline. A failed save does not stop the next save of the same key, which
is still compared with the last stored value. App/dashboard failures
retain the existing save feedback, while theme persistence retains the source silent-failure policy.
Server-only transfer and cash-category controls keep their existing operations. No new backend
endpoint or financial calculation accompanies this screen port.

One `NativeSettingsPersistence` owns writes for `app_settings`, `dashboard_settings` and
`theme_settings`; the shell's own settings (`BackupSettings`) go through it as well.
There is no second (web) writer, so there are no hydration echoes or cross-writer deltas to
reconcile. The three keys keep their first-read CAS baselines; only a checked server receipt
advances a baseline, and draft mirrors never do. Appearance changes resolve through
`NativeSettingsAppearanceResolver` and update the window palette and vibrancy at once.

`NativeSettingsAIModel.swift` retains the local (Ollama) model, answer depth and benchmark
defaults with source server-default fallbacks and benchmark-on-blur validation, absent
product-default depth, the memory fit line ([[docs/adr/248-ollama-request-tuning|ADR-248]]) and
the research provider keys. Cloud AI, OpenAI, Codex and AgentCloak controls are gone
([[docs/adr/229-remove-cloud-ai-codex-and-agentcloak|ADR-229]]). Secure provider drafts
clear on submission, including failures; Clear appears only for settings-backed keys. Provider
writes invalidate masked key status only. Successful status/model
receipts are shared with Chat and Investigation; only pending typed reads for the same backend
scope coalesce. Ollama keeps healthy/down polling intervals while the app is in the foreground;
`ShellRootView.swift` supplies the scene state to that model.

Appearance keeps the five canonical palettes and source light/dark/system/schedule behavior. A
system accent changes exactly `primary`, `primaryForeground`, `ring`, `sidebarPrimary`,
`sidebarPrimaryForeground`, and `sidebarRing`. Both foreground tokens use the same source contrast
pair; palette swatches and the palette accent remain canonical. Display size uses physical
pixels, with the source cap above 6,000,000 pixels for external displays only (a built-in display
is never large, [[docs/adr/244-full-effects-switch|ADR-244]]): auto-adapt defaults to reduced
effects, and an explicit override stays session-only. The Full effects switch (`fullEffects`)
restores the effects that were turned down. `NativeSettingsAppearanceResolver.swift`,
`Design/ThemeSelection.swift`, `VisionTheme.swift` and the shell host apply the same appearance to
native chrome.

Backup and About call `NativeSettingsDesktopService`, which `ShellController` implements over
`BackupService`: directory and file pickers, encrypted bundle, passphrase, restore and the services
setting; there is no update check. A backup carries the local-state subset of the raw-state store
(`NativeShellStorage.backupState`, without file bytes), and a restore applies those strings without
clearing omitted keys. `NativeSettingsModel.suspendForRestore()` holds the latest
debounced drafts, retires late reads, and waits for Main-accepted requests and writer queues before
the database switch. A failed/cancelled restore resumes those drafts with the same opaque baselines
and sticky failed lanes; it does not reread/rebase them. Successful reload retires callbacks and old
writers and constructs fresh models/baselines.

A confirmed restore has three fences. The preference writers drain first, and chat and import
streams stop. The Backup service then stops the backend, which waits for the database body that is
running, and switches the file. After the switch every service that was built for
the old file refuses its calls (`DatabaseEpoch`, [[docs/adr/286-one-path-through-the-native-backend|ADR-286]]),
so a late answer cannot reach the restored database or a new screen. A failed restore puts the same
file back and the same services go on. A cancelled operation does not assert that its write rolled
back. The same path serves native Settings and native onboarding. Fresh models, services and
preference writers replace the old screens once, in `ShellController.replaceScreens`, which a reload
uses too.

The start of new screens is one task that the next replacement cancels (`ShellController.startScreens`).
Reconstructed screens preserve their route without constructor I/O; seeded detail and Settings/report
presentation activate after readiness and settings. The old screens stay on show, without input, until
the new ones take their place. A late callback of old screens holds a `ShellLocalState` that has ended, so
it reads and writes nothing. About's ordinary restart uses the same accepted-action drains and leave
confirmation as Reload.

AI Settings reconnect/focus handling rechecks each paused lane before forcing its read. An overlapping
resume can claim a later lane while another callback awaits an earlier lane; the earlier callback's
stale pending set must not replay that already-completed read. Controlled receipt tests preserve the
single-read contract without relying on foreground scheduling speed.

`Shell/NativeNoticeCenter.swift`, `Components/NativeNoticeHost.swift`, and `ActionNotice.swift`
provide app-lifetime notices and consume captured actions before awaiting them. Shell construction accepts an optional notice center so tests can control expiry and clock time; normal app construction retains automatic expiry. No deadline runs while the pointer or the keyboard is on the notices, or while another app is in front (`Hold`). `AdminScreens.make` and `PortfolioScreens`
also accept an optional shared cache clock; their app defaults remain wall-clock time. Transactions,
Planned payments, Categories, Recipients, and Chart Builder retain eight-second
Undo actions and the source one-slot shortcut registry. Editor typing keeps its own Undo; route
changes preserve eligible notices. Retry, Create rule, and Import actions remain non-Undo actions
with their source callbacks/routes. No new retry or confirmation workflow is added.

The Swift tests run in the [[docs/architecture/native-app#CI|CI swift job]]; they
do not replace macOS SDK or rendered VoiceOver/Demo verification, which remain recorded gaps. See
[[docs/features/settings|Settings]], [[docs/api/settings|Settings API]], and
[[docs/reference/native-parity/shell-and-settings|Settings parity]].

### Shell overlays and reports (phase 3p)

`NativeCommandPaletteModel` and `NativeCommandPaletteView` own palette selection, recent actions,
navigation and native shortcuts help. Inline answers are native ([[docs/adr/211-vision-native-without-web-content|ADR-211]]):
`NativePaletteCalculator` (`Navigation/NativePaletteCalculator.swift`) ports the source's locale-aware
arithmetic and `<amount> <cur> [in|to|naar <cur>]` conversion, and `NativePaletteRates` serves the
exchange rates from `exchangeRates()` through a shared 10-minute cache. `NativeShellNotificationsModel`
owns the global FX state, Home upcoming-payment reminders and backup reminder. Their dismissal state
goes through `ShellLocalState`, which lets accepted writes finish before a restore.

`NativeOverlayFocusReturn.swift` captures a weak route-window opener before the shared sheet
presents and restores it after final dismissal. Graph, underlying route, window ownership and
reload/restore checks reject stale returns; field editors retain their owning control and valid
selection. Covered overlays are restored separately. Palette Escape is handled
at the container and its Close control has the cancel shortcut. Synthetic window tests are added;
their macOS execution, outside-click behavior and VoiceOver remain unverified.

`NativeOnboardingModel` and `NativeOnboardingView` replace the seven-step Welcome, Overview, Categories,
Bank, Import, Tour and Backup wizard. Draft progress stays in the existing local-state shape (`vision.onboarding.draft.v1`);
completion uses the common settings writer. CSV review and backup restore reuse their existing owners.

`NativeReportModel` and `NativeReportSheet` provide the shared financial, portfolio and tax export form.
The initial period remains rolling twelve months, including exports opened from a historical Tax page.
The source section order, twelve currencies, date/year validation, all-selected empty section array,
financial exclusion scope and submit-time theme are preserved. A financial report resolves its exclusions
at submit as Statistics does (`homeExclusions(scope: "statistics")`: the stored ids plus hidden categories,
de-duplicated), after flushing pending settings writes; the web export sends the stored ids only. A
failed resolution fails the report instead of sending a partial set. Closing and reopening on the same path
retains the draft; leaving the page resets it. Canceling the native save panel keeps the dialog and
produces no success notice. Closing removes only the current route's `export` parameter.

A report is a `NativeReportDocument` of blocks (cards, tables, charts), made in-process by the reports
area and drawn by the app ([[docs/adr/295-mac-app-second-pass|ADR-295]]). `NativeReportLayout` (Core, tested
on its own) writes its texts in the app's language and puts the blocks on A4 pages: a heading stays with
what follows it, a table repeats its head, and every page has its number. `NativeReportPDF`
(`VisionNativeUI`) draws the pages with Core Graphics and the system font, off the main thread, with an
outline of the chapters and tags for VoiceOver. `NativeTaxReportContextService` reads the original selected-year overview and projects the
report's three profile fields natively with `NativeTaxReportProfile` (partner A's primary activity sets
the employment type; region and tax year are the household's), so no shared TypeScript projection runs
([[docs/adr/211-vision-native-without-web-content|ADR-211]]). Frozen PIT/household precedence and legacy
missing-household fields are preserved, including Decimal values and unknown household fields. Every
four-digit report year reads `GET /api/belgian-tax/overview`: the route now accepts years 0000 through
9999, and a year outside the storable 1900–2200 snapshot range gets the year-pinned live estimate the
web report fallback computes ([[docs/api/belgian-tax|Belgian Tax API]]). The former source-context
fallback (`__visionNativeTaxReportContext`) is gone. No report endpoint or fiscal formula changes.

Since P29 the report documents are built in-process (`Areas/Reports.swift`, `Reports/ReportData.swift`):
`generateNativeReportPDF` parses the `reportBodySchema` body (its period union, theme tokens, id lists and
annual tax inputs, with zod's messages), admits two reports at once with eight waiting and answers a 503
beyond that, then fetches only the sources the selected sections render. The financial sources reuse the
monthly summary, recipient insights, bank balance and average-vs-current reads; the category breakdown,
next month's planned outlook, the dividend and tax transaction reads, the report tax tables and the latest
price time are ported for the reports. The period's bounds reach the aggregations unvalidated, as in
TypeScript, so a reversed custom range yields empty sections instead of a 400. Dates without a zone are
shown in the Mac's zone, as Bun showed them in its process zone. The `reports` corpus (32 steps) pins
every type, period kind, section subset and body failure; a waiting report is not cancelled when its
request is.

File → Print is a separate current-page operation. `NativeTaxPrintSnapshot` freezes the already loaded
Tax year, visible widgets, comparison year, disclosure state and deduction state. The inert presentation
and `NativeTaxPrintDocument` reuse section views without query lifecycle hooks or fiscal recalculation.
Printer-only tables remove horizontal viewport clipping; Statistics pivots receive actual printable
width. Each document's `printBlocks(presentation:width:)` factory returns ordinary section views and
`NativePagePrintTableBlock` markers to `VisionNativeUI/Screens/Reports/NativePagePrintPagesView.swift`.
The paginator measures each table's header, ordered variable-height rows and optional final footer.
Rows that fit below a fresh header move whole to the next page when needed, and each continuation
repeats the header. Column widths come from the complete frozen table once per printable width,
so page subsets cannot shift columns. The footer appears once and stays with the final row when
the pair fits. Effective paper or margin changes rebuild the frozen layout, including changes in
the print panel.

Tax adapters preserve expanded PIT/household tables, bracket notes, recorded-income rows and the
captured comparison year. Statistics adapters cover pivot, payee and yearly-summary tables; Net worth
adapters cover account allocations and loaded daily history. They preserve captured formatting,
filters, totals, failures and footer notes without new reads or financial recomputation.
An individual row or footer taller than the space below a fresh header can continue in clipped
slices with repeated headers. If the header consumes the usable paper height, the paginator falls
back to ordinary blocks to preserve the content; that fallback cannot repeat table headers.
Ordinary non-table sections retain section-block pagination.

Focused AppKit/PDF tests are on disk for row bounds, repeated headers, footer placement, long labels,
narrow paper, changed margins/orientation and the three frozen documents. Their macOS execution for
this slice remains pending; source implementation and parsing do not establish rendered or physical
printer parity. The SDK checks route, generation, restore state and overlays again before paginated
`NSPrintOperation` presentation. Statistics and Net worth retain their own immutable snapshots and
inert documents. These additions do not complete the phase-3 exit gate.

Print blocks are hosted in `NativePrintHostingView` (a Tax/Statistics/Net-worth replacement for
`NSHostingView`): `NSPrintOperation` did not capture `NSHostingView` layers and PDFs were blank, so
when not drawing to the screen the view draws the same SwiftUI root via `ImageRenderer`. Because
`ImageRenderer` cannot draw AppKit-backed controls, the three Tax disclosures use `VisionDisclosure`,
which prints as plain SwiftUI (title plus content when expanded) and is a `DisclosureGroup` on screen.
macOS print/PDF test execution for this fix is still pending.

Swift Testing covers the Core graph and the Reports models; these checks do not verify
accessibility, visual layout or real printer output.
See [[docs/reference/native-parity/shell-and-settings|shell parity]],
[[docs/reference/native-parity/tax|Tax parity]], [[docs/features/onboarding|onboarding]],
[[docs/features/pdf-report-export|PDF export]] and [[docs/diagrams/index|structural diagrams]].

### Native route and storage authority (ADR-211)

The route and storage authorities that [[docs/adr/209-vision-native-staged-web-retirement|ADR-209]]
staged are now the only ones. The retained-web presentation, the helper document
([[docs/adr/210-vision-native-helper-document|ADR-210]], retired by
[[docs/adr/212-vision-native-retire-helper-document|ADR-212]]), the one-time browser-storage
capture and the JavaScript bridge were removed when ADR-249 revived the app as native-only; there
is no web view for the shell to fall back to, and no `VISION_NATIVE_WEB_FREE` or
`VISION_NATIVE_HELPER_DOCUMENT` switch. [[docs/adr/211-vision-native-without-web-content|ADR-211]]
describes the design; this is what remains.

- **Route.** `NativeNavigationHistory` over typed `DestinationURL.Link` entries (guarded
  push/replace/back/forward, Settings ownership, admin hydration and legacy redirects).
  `NativeNavigationStartup` selects the source boot mirror or last route without doing I/O or route
  admission, distinguishing a new-session seed from replacement after a graph reload.
  An id in a path is a whole number written in digits; `DestinationURL` refuses any other form.
- **Storage.** `NativeShellStorage` answers the typed settings reads and writes from
  `NativeShellStateStore`, which persists `NativeShellState` to `native/<runtimeId>/raw-state.json`
  version 2 (`RuntimeLayout.rawState`, exposed as `RuntimeSupervisor.rawStatePath`). Atomic commits
  retain unknown legacy entries; session values stay in memory. It exports the existing 15-key backup
  subset and accepts only restore strings that are already normalized. A missing file is the first
  launch and starts empty; an unreadable or incomplete file never silently becomes empty state, and
  the launch shows the unavailable page.
- **Intents.** One `NativeShellIntentCoordinator` keeps cold CSV and New transaction actions and
  native menu commands until the document, settings, onboarding and input gates are ready and the
  destination acknowledges. A graph lease rejects retired consumers; committed history and pending
  actions survive an ordinary graph replacement, registered CSV expiry stays absolute, consumed
  drafts do not replay, and a replacement drops old Leave prompts.
- **Presentation.** `NativeDocumentState` (loading, ready, failed) is set by the shell host once its
  storage is open and the graph is built. `NativeShellModel.detail` maps startup to native loading,
  a failed or missing owner to native unavailable, and unknown routes to native Not Found, and
  `printDisposition` blocks loading and error snapshots. A reload is a graph rebuild; the new
  graph is ready at once.

The sidebar header shows the Vision logo button (`NativeSidebar.brandButton` in
`ShellRootView.swift`), which toggles the sidebar like the web logo.

### Native topbar and delta chips (phase 4)

`NativeTopbar` (`VisionNativeUI/Components/NativeTopbar.swift`) is drawn by `ShellRootView` under the
window's transparent toolbar over native detail screens: the page title once the page scrolls past
96 pt (`PageScrollObserver`, reset on route change). The buttons over it belong to the toolbar, and the
system's scroll edge effect softens what scrolls under them. The page canvas (`DetailGlassBackground`) is not clipped to the page: it
runs under the floating sidebar, so no empty strip shows while the sidebar slides in or out.
`DeltaPill` (`Components/DeltaPill.swift`) is the shared change chip (tinted
capsule with a direction arrow, `invert` for spending); the Portfolio holdings, Research and
Statistics/Tax chart views use it in place of ad hoc chips. The Sankey layout of the Statistics flow
is `SankeyLayout`, a port of the in-repo web layout that replaced d3-sankey
([[docs/adr/245-dependency-supply-chain|ADR-245]]).

### Ported GPU and idle optimisations (port phase 3)

The Swift shell follows the Electron work of [[docs/adr/255-cheaper-full-effects|ADR-255]] to
[[docs/adr/261-ticker-and-settings-material-hosts-and-20-fps-aurora|ADR-261]] where it has a
counterpart:

- **Aurora.** The Metal shader draws at about 20 fps on a clock that only runs while it loops
  (`AuroraShaderClock`). `AuroraRenderer`, an actor on a queue of its own, draws it into a Metal layer, not
  on the main thread ([[docs/adr/308-floating-liquid-glass-and-the-aurora-off-the-main-thread|ADR-308]]). While it is live it also draws the two blobs (`AuroraBlobDrift.circle`),
  and the Core Animation blob layers step aside. On the other tiers the layers drift in
  steps (`AuroraBlobDrift.steps`), held until a pixel would change by a whole colour level: under one step a
  second on average. Only a step makes macOS put the window and its glass together again
  ([[docs/adr/310-background-steps-that-follow-the-colours|ADR-310]]). At rest a
  blob has no transform, as with CSS `animation: none`.
- **Modal pause.** `VisionModalPresenter` counts itself in `VisionModalRegistry` while its panel is
  mounted (`fx-modal-open`). The aurora, the portfolio ticker and the background-query shimmer hold
  until the last panel is gone. System sheets and alerts take key status from the window, which the
  window-liveness pause already covers.
- **Cards.** Cards draw no blurred backdrop, Full effects or not, because the web filters them with
  `saturate()` alone and SwiftUI has no backdrop saturate. On the reduced tier and under Reduce Transparency
  they are an opaque `--card`.
- **AI chat.** `AIChatStreamStore` buffers tokens and publishes them at most once a frame (16 ms).
  `snapshot(id:)` includes the buffered tokens, and any other event publishes them first.
- **Idle work.** The portfolio ticker also holds while the window is not live. The sidebar's
  monitor badge reads every 5 minutes and whenever the app becomes active again. `UserPresence`
  (fed by `UserPresenceMonitor`: input idle time every minute, screen lock and unlock, wake) marks
  the user away after 5 minutes without input or while the screen is locked, and the interval polls
  pause until they are back.
- **Decorative motion.** `UserPresence.permitsDecorativeMotion` is the one gate for the aurora, the
  ticker and the background-query shimmer: window live, no modal, input within 30 s, no Low Power
  Mode and thermal state below `.serious` (`fx-idle-atmosphere`). The monitor arms one check for
  the 30 s mark from the input clock instead of polling; in-app input resumes motion at once and
  leaves the away state to the minute poll. Thermal `.fair` halves the shader's rate.
  The shader source is the resource `Resources/Shaders/Aurora.metal`, compiled asynchronously
  unless the build compiled it into the app: `install-native.sh` sets `VISION_PRECOMPILE_METAL=1`
  for Release builds on a Mac with Xcode's Metal Toolchain. The noise values of the grid points a frame reads are worked out once by a
  compute kernel (`AuroraLattice`) and again only when the drift leaves the grid.
- **Ticker.** The portfolio tape is one layer that Core Animation slides (`TickerStrip`); while it
  holds, the view stands at the held place. VoiceOver and Switch Control get the SwiftUI timeline,
  because they follow view frames.
- **Long admin tables.** `VisionLongTable` builds only the visible rows of a table of more than 60
  rows. Column widths come from the header and a few rows with the widest cells.
- **Printing.** A table of more than 120 rows builds the row views of the page being printed and
  drops them with the next page; the page breaks are measured first.
- **Memory.** The transactions ledger lets its loaded rows go 2 minutes after the page is left
  (`QUERY_GC_TIME_MS.LARGE_LIST`); coming back later shows the loading state. Statistics lets its
  snapshots and flow go 10 minutes after the page is left (`StatisticsModel.releaseAfter`).
- **Halos.** Under Full effects the wide dark-mode halo stays on headings, and the page subtitle
  keeps the single 8 pt halo.

### Swift redraw and layer optimisations

These have no Electron counterpart; they remove work SwiftUI and Core Animation did per pointer
move or per composited frame.

- **Hover state stays with what it draws.** `VisionTable` keeps the hovered row in `VisionTableHover`
  (an `@Observable` object that only `VisionTableHoverBand` reads; the layout records its row
  extents there), so a pointer moving over a table redraws the band and never re-runs the table
  body, its cells or its layout. `LocalDataTable` rows use `RowHoverBand` the same way. On Home,
  `ChartSelectionScope` owns the hovered point of the summary sparkline and the monthly trends
  chart, so a chart hover re-renders its card and not the dashboard.
- **Cached presentations.** The Statistics pivot keeps its groups and column totals per metric,
  year and exclusion until the data changes. The Analysis pivot indexes each level's cells once
  per result, configuration and expansion. A new Statistics scope (metric, year, exclusion) or a
  new Analysis result or configuration builds at once, so headers never sit over the previous
  query's money. A newer snapshot of the same Statistics scope, or an Analysis expansion change,
  rebuilds off the main actor (`StatisticsPivotPresentation`, `AnalysisPivotMatrixInputs`) while
  the previous pivot stays on screen, and a build lands only if its inputs are still current. The Sankey caches stroked link paths and bounds per
  layout and rejects by bounding box before a stroke hit test. Import review is one lazy list of
  headers, controls and rows with stable ids.
- **Bounded memory.** AI chat keeps at most 8 loaded conversations (8 MB encoded), with the
  selected and streaming ones pinned, and the live message renders apart from the history.
  `PreparedImageStore` decodes logos, news and attachment thumbnails at display size off the main
  actor into an 8 MB LRU.
- **Signposts.** `NativePerformance` wraps `OSSignposter` intervals (Home load, aurora
  preparation, Statistics and Analysis presentation, Sankey) for Instruments.
- **Offscreen passes.** The detail column is clipped sideways with a rectangular `clipShape`
  (`ColumnSidewaysClip`), not a mask view. `VisionButtonChrome` casts
  `shadow-sm` from the fill shape and only on the variants that have one. Other elevations are a part of the
  shape's fill (`VisionTheme.fill`), and the halo of a title and the logo's glow are drawn into one picture with what
  casts them (`asOnePicture`): a shadow of text or of several parts took five or more passes each time anything in the
  window moved.
- **Opening animations.** The page's rise, a chart's sweep and the rolling digits are Core Animation animations added
  to a layer that already stands in its final place (`LayerMotion`), so the app lays the page out and draws it once.
  Animated by SwiftUI, the same motions were a third to two thirds of the main thread's work of opening Portfolio, Net
  worth and Statistics.
- **Card chrome.** `VisionCardLayerView` draws a card's shadows, lift and edge highlight from
  nine-slice images shared through `VisionCardChrome`, cached per card style and scale, and per size for a side that
  is too short to stretch. As layers with a mask they cost two passes of the window server per card in every frame.
- **Aurora wash and grain.** The wash is a radial `CAGradientLayer` at the bottom of the blob layer
  host and the grain one 160 px tile repeated by replicator layers, not SwiftUI fills sized to or
  beyond the window. The window server keeps the page colour, the wash, the blobs and the grain as one picture until a
  blob takes its next step (`AuroraBlobLayerView`), so what moves over the page does not fill them anew in every frame.
  On the Enhanced tier the shader lies between the blobs and the grain, and the grain is a view of its own.
- **Chart lines.** `VisionLineChart` draws lines and the areas under them as one picture of paths over the plot. Swift
  Charts laid out every point again for each new width. While VoiceOver runs, the lines are marks
  ([[docs/adr/313-a-chart-draws-its-own-lines|ADR-313]]).
- **Page layout.** A page is asked for its size only at the size it gets (`PageRoom`): the insets around it also asked
  for its smallest size, which laid out the whole page once more. The AppKit views behind cards and the page have no
  size that Auto Layout has to work out (`VisionBackdropView`).
- **Blur of the sidebar.** Under a page's dialog the sidebar is blurred as one picture (`compositingGroup`). SwiftUI's
  `blur` alone blurs each layer of a view apart, 13 here. Not for a view that holds the whole split view: a group takes
  the titlebar's safe area away from it, and the sidebar slides under the window's buttons.
- **Ledger rows.** A resting row of Transactions is one drawing (`TransactionRowPicture`), with its divider. The list
  finds the row under the pointer or a drag by its place, because all rows are equally high (`EvenTransactionRows`), and
  that row alone gets its hover fill, controls and drop frame. The last row in view, not every row that appears, loads
  the next page. While a row is edited, in a narrow window and for assistive technologies each row does this for itself.
- **Chart hover.** The Portfolio and Insight charts draw the hover rule in the chart overlay, not
  as a mark in the `Chart`, so a pointer move does not rebuild the marks.

Chromium-only items have no Swift counterpart: squircle clips, React memoisation, virtualizer
estimates, `material-host` pseudo-elements and `backdrop-filter`
declaration order.

## Install

`install-native.sh` requires `xcodegen` and `xcodebuild` and no Bun, Node, JavaScript or TypeScript
([[docs/adr/280-swift-app-free-of-javascript|ADR-280]]). It stages the payload with shell tools into
`apps/native/build/payload/native-runtime/`: a copy of `db/` (the SQLite migrations), the Apple
Foundation Models helper compiled and ad-hoc signed with `xcrun swiftc`, and the version 1
`manifest.json`. There is no compiled backend, frontend build, `tools/` directory or Demo seed, no
database server, no Alembic and no Chrome Headless Shell. It then generates the project and builds
Release into `apps/native/build/`. A "Stage runtime payload" build phase copies the payload to
`Contents/Resources/runtime/` before code signing. The script checks the staged files and
`codesign --verify --strict`, then replaces `/Applications/Vision Native Demo.app` (with
`VISION_NATIVE_VARIANT=standard`, `/Applications/Vision Native.app`). `VISION_NATIVE_SKIP_PAYLOAD=1`
builds without a payload. `--copy-real-data` (standard variant) runs `vision-native-data copy-real
--execute` after the install. The former `--measure` option is removed.

The Swift developer tools are a separate SwiftPM package so app builds do not compile them:

```bash
swift run --package-path apps/native/Tools vision-native-lint
swift run --package-path apps/native/Tools vision-native-data <copy-real|demo-sync|compare|demo-reset> [--execute]
swift test --package-path apps/native/Tools
```

It signs automatically with the free personal team from `VISION_NATIVE_TEAM_ID`, or from
`VISION_NATIVE_TEAM_ID = <id>` in `apps/native/Config/Local.xcconfig`, so the signature stays
stable between builds. Without either the app is signed ad-hoc and the script warns that the
signature changes on every build. Rerunning the script is the update path.

## In-app updater

`NativeUpdates.swift` ports `packaging/electron/updater.ts` and the web `useUpdateStatus` and
About section (decided by Tor on 2026-11-06, overriding the updater cut of ADR-204 §5). The app
checks the GitHub latest release every five minutes while the window is active and the user is
present, shows the primary dot on the sidebar's Settings button when a newer release exists, and
shows the status, release date, release-notes summary and link, Check for updates and Install
update in Settings > About. The current version is the runtime payload's `appVersion` (the Vision
version), which the About section and backups also report; the Demo variant is always up to date
and does not call GitHub. The app does not install updates
itself: Install update makes the pre-update backup into `<userData>/pre-update-backups`,
then opens the release page and shows `update.manualDownload`.

## Related

- [[docs/adr/204-vision-native-swift-app-target|ADR-204]]
- [[docs/adr/280-swift-app-free-of-javascript|ADR-280: the Swift app and its flows use no JavaScript or TypeScript]]
- [[docs/reference/native-parity/index|Native parity inventory]]
- [[docs/reference/native-parity/shell-and-settings|Native parity: shell, menus, dock and settings]]
- [[docs/adr/249-revive-swift-app|ADR-249]]
- [[docs/reference/native-parity/phase-1-exit|Native parity: phase 1 exit checklist]]
- [[docs/adr/205-vision-native-hand-over|ADR-205]]
- [[docs/architecture/electron|Electron Desktop Architecture]]
- [[docs/reference/scripts|Scripts Reference]]
- [[docs/guides/native-macos-runtime|Native macOS Runtime Guide]]

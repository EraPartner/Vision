# Vision Native

Vision Native is the Swift macOS app that replaces the Electron shell in phases
([ADR-204](../../docs/adr/204-vision-native-swift-app-target.md)). Phase 1 hosts the existing
React frontend in a `WKWebView` (since removed: the app is native-only, see Shell) and runs its own backend over one
SQLite database file (ADR-263) on synthetic Demo data in `~/Library/Application Support/Vision Native Demo/` (or `Vision Native/` for the
standard variant). It never reads or changes the Vision or Vision Demo data directories. The
phase 1 hand-over is recorded in
[ADR-205](../../docs/adr/205-vision-native-hand-over.md) (accepted), and
[the phase 1 exit checklist](../../docs/reference/native-parity/phase-1-exit.md) maps every shell
and settings action to its Swift code. Phase 2 puts a native sidebar around the web view and draws
the first screen, Exchange rates, in SwiftUI.

Requirements: an Apple-silicon Mac, Xcode 26 (macOS 26 deployment target) and XcodeGen. XcodeGen
stays the project-file tool (ADR-204 decision 3). The deployment target and the CI runner label
(`macos-26` in `.github/workflows/ci.yml`) are pinned and raised together.

## Layout

| Path                                   | Purpose                                                                        |
| -------------------------------------- | ------------------------------------------------------------------------------ |
| `project.yml`                          | XcodeGen spec for the "Vision Native" app target                               |
| `Config/Signing.xcconfig`              | Signing team from `VISION_NATIVE_TEAM_ID`                                      |
| `VisionNative/`                        | AppKit app, window, menus and the native shell host                            |
| `Package.swift`                        | SwiftPM package: `VisionNativeCore`, `VisionNativeUI`                          |
| `Sources/VisionNativeCore/`            | Non-UI logic: runtime supervision, health, override                            |
| `Sources/VisionNativeCore/Shell/`      | Shell state store, menus, appearance, CSV handoff                              |
| `Sources/VisionNativeCore/Backup/`     | Backup bundles, encryption and restore (phase 1d)                              |
| `Sources/VisionNativeCore/API/`        | `APIClient` and the OpenAPI client (hand-maintained since ADR-280)             |
| `Sources/VisionNativeCore/Design/`     | Design tokens, `ThemeSelection` (2)                                            |
| `Sources/VisionNativeCore/Navigation/` | Sidebar registry, routes, shell model (2)                                      |
| `Sources/VisionNativeCore/Screens/`    | Screen models: Rates, Admin, Planned, Import, Transactions, Accounts, Insights |
| `Sources/VisionNativeUI/`              | SwiftUI shell and screens, `Resources/Strings/<language>.json` (EN and NL)     |
| `Tools/`                               | Swift developer tools: `vision-native-lint`, `vision-native-data` (ADR-280)    |
| `Tests/VisionNativeCoreTests/`         | Swift Testing tests and `Fixtures/` from Electron                              |
| `Tests/VisionNativeUITests/`           | String Catalog (EN and NL) and SwiftUI layout tests                            |

`VisionNative.xcodeproj`, `VisionNative/Info.plist`, `build/`, `.build/` and
`Config/Local.xcconfig` are generated or local and are gitignored.

## Build and test

Run from the repository root. No Bun, Node, JavaScript or TypeScript is needed (ADR-280):

```bash
brew install xcodegen
xcodegen generate --spec apps/native/project.yml
xcodebuild -project apps/native/VisionNative.xcodeproj -scheme "Vision Native" -configuration Debug CODE_SIGNING_ALLOWED=NO build
swift test --package-path apps/native
swift run --package-path apps/native/Tools vision-native-lint
```

The ban-list lint (ratchet in `apps/native/lint-baseline.txt`, also run by the pre-commit hook and
CI) covers every Swift file: sources, app target, tests and tools. Annotate a justified exception with
`// lint:allow <rule> <reason>`. [AGENTS.md](AGENTS.md) lists the rules for changing this app, enforced or not.
The `any-view` ratchet rule keeps `AnyView` out of the UI: `LocalDataColumn` takes a typed
`@ViewBuilder` cell and erases once inside the table's storage, so the only baseline hits are the
dynamic shadow-layer folds and the tooltip's reusable `NSHostingView<AnyView>` panel.

## Install

`./install-native.sh` prepares the runtime payload with shell tools (the SQLite migrations, the
Apple Foundation Models helper and a `manifest.json` of their sizes and SHA-256 hashes) into
`apps/native/build/payload/`. It then generates the project, builds Release into
`apps/native/build/`, stages the payload into `Contents/Resources/runtime/` before signing, and copies the app to
`/Applications/Vision Native Demo.app`. `VISION_NATIVE_SKIP_PAYLOAD=1 ./install-native.sh` builds
without a payload; the app then shows how to provide one.

### Variants

One target builds two variants, picked by the build setting `VISION_NATIVE_VARIANT` and read at
launch from `VisionNativeVariant` in `Info.plist`:

| Variant                | App                      | Data directory and runtime id               |
| ---------------------- | ------------------------ | ------------------------------------------- |
| `demo` (install)       | `Vision Native Demo.app` | `Vision Native Demo/`, `vision_native_demo` |
| `standard` (Xcode, CI) | `Vision Native.app`      | `Vision Native/`, `vision_native`           |

`./install-native.sh` builds the Demo variant; `VISION_NATIVE_VARIANT=standard ./install-native.sh`
builds the standard one, and `xcodebuild ... VISION_NATIVE_VARIANT=demo` picks the Demo variant in
a manual build. Both run on the synthetic Demo dataset until the phase 4 switch-over (ADR-204). The
bundle id, the Keychain service names and the iCloud backup folder follow the variant (for example
`com.vaultvoyager.vision-native-demo.backup-passphrase` and `Vision Native Demo/Backups`).

`swift run --package-path apps/native/Tools vision-native-data demo-reset --execute` asks Vision
Native Demo to generate a fresh synthetic seed at its next launch (quit it first, then reopen it).
Electron's Vision Demo is reset separately, with `demo:reset-native` in the root package.

Set `VISION_NATIVE_TEAM_ID` to your free personal team id, or put `VISION_NATIVE_TEAM_ID = <id>` in
`apps/native/Config/Local.xcconfig`, for a signature that stays stable between builds. Without
either the build is signed ad-hoc, and the signature changes on every build.

## Runtime

On launch the app takes a single-instance lock, verifies the payload against its `manifest.json`,
recovers an interrupted restore, generates and activates the synthetic Demo database when it is
missing or outdated (see below), starts the backend on a random loopback port (persisted as `appPort`
in `settings.json`) and loads the frontend once `/health/detailed` is ready. The backend opens
`database/vision.sqlite3` in the application-data folder and applies pending migrations itself;
when the database is behind the payload's migrations it first copies it to
`database/pre-migration-backups` (ADR-242/263), and the splash says "backing up" meanwhile. A
failed pre-migration backup stops the launch with the localized explanation. On quit it stops the
backend unless "keep services running on quit" is on. Logs are in
`~/Library/Application Support/Vision Native/logs/main.log` and
`native/vision_native/logs/backend.log` below the same folder.

The database directory is one generation. Demo seeding and restore copy the new file into a
`database.restore-<nonce>` sibling, verify it with the in-process database tool (integrity, foreign
keys, migration ledger, and the expected checksum and schema version), journal the switch in
`runtime-state.json`, then swap the directories with two renames. The previous generation stays as
`database.previous-<nonce>` (the newest three are kept); a failed switch is preserved as
`database.failed-<nonce>`. The database tool is Swift code in `VisionBackend` (`DatabaseFile`); no
Bun runs.

The Demo seed is generated in-process, not bundled (ADR-280). `DemoSeedGenerator` writes the
synthetic SQL, dated from the UTC day of the launch; the in-process database tool creates a database
at the payload's migration head from it, and the generation switch activates it. The applied seed
is recorded in `runtime-state.json` as `generatorVersion`, `schemaVersion` and `referenceDate`. The
Demo is kept while the generator version and the migration head are unchanged, and regenerated
when either changes, when a reset is requested (`vision-native-data demo-reset --execute`) or when
the marker comes from an older bundled seed. A regeneration replaces the Demo's data, including
edits made in it. After changing generated Demo content, bump `DemoSeedGenerator.version` and the
pinned hash in `DemoSeedGeneratorTests`.

The payload is found in this order:

1. `VISION_NATIVE_RUNTIME_DIR`, an absolute path to a prepared `native-runtime` directory, in
   Debug builds only. A Release build ignores it with a logged warning.
2. `Contents/Resources/runtime/` in the app bundle.

Without a payload the window shows the reason and a Retry button. A failed launch stops the
backend it started, so Retry starts a fresh backend.

To run a Debug build against a payload, run `./install-native.sh` once (it leaves `native-runtime/` in
`apps/native/build/payload/`), then set `VISION_NATIVE_RUNTIME_DIR` to
`<repo>/apps/native/build/payload/native-runtime` in the scheme's Run environment (Product > Scheme >
Edit Scheme > Run > Arguments).

## Shell

The app is native-only: there is no web view, no JavaScript bridge and no captured browser
storage. The window hosts SwiftUI screens, and the backend is reached over HTTP.

- Per-device state (theme variant, dismissals, last route, palette recents, chart layouts) lives in
  `raw-state.json` in the runtime directory (`NativeRawStateStore`). A missing file is an empty
  store and the app starts on defaults; nothing is imported from browser storage. A file that
  cannot be read shows the unavailable state and is never overwritten.
- The window frame (`windowBounds` in `settings.json`), hide on close and vibrancy follow
  `packaging/electron/main.ts`. The menu bar, toolbar, Settings window, Undo, notifications,
  Shortcuts, Spotlight and Services follow
  [ADR-294](../../docs/adr/294-mac-app-behaviour.md). Their texts come from the String Catalog.
- The launch screen uses the splash palette and shows the runtime status, or the error with Open
  logs.

## Native navigation and screens (phase 2)

See [the architecture page](../../docs/architecture/native-app.md#native-navigation-and-screens-phase-2).

- The OpenAPI client, its decode fixtures (`Tests/.../Fixtures/api`), the design tokens, the String
  Catalog and the sidebar registry were once generated; since ADR-280 they are hand-maintained Swift.
- The window is a `NavigationSplitView`: a native sidebar from `apps/frontend/src/lib/navigation.ts`
  and a detail column with the web view or a native screen. The page reports its route through
  `electronAPI.routeChanged` (`shell:route-changed`) and hides its own sidebar when
  `electronAPI.nativeNavigation` is set.
- `/` is native once `app_settings` loads (phase 3g part A): the eleven Home widgets, native
  charts with hover and keyboard readouts, balance/forecast range comparisons, exclusion toggles,
  forecast controls and diagnostics, widget customization, inactivity dismissals, and links into
  the native transaction inspector. Add transaction reuses the native sheet and opens its created
  row in Transactions.
- `/statistics` draws all six tabs natively (phase 3g part B): monthly rhythm and charts, category
  metrics and hierarchy pivot with drill links, payee table, yearly totals, Sankey flow, deterministic
  findings, and saved charts with all seven variants and live preview. The PDF menu temporarily
  opens the existing web report dialog with `?export=pdf`; closing restores the native tab/window.
  Financial, portfolio, and tax report options remain available through the shared dialog. This report surface and the Mac review remain phase-3 exit requirements.
- `/tax` is native (phase 3h): the filing masthead, eight configurable widgets, server-computed
  charts and comparisons, household breakdown, deduction review, six-step write-through profile
  sheet, snapshot/freeze/filing/history actions, and CSV export. Tax formulas remain shared
  TypeScript behind the compute/overview/dashboard operations; Swift decodes money as Decimal.
  PDF export opens the shared web dialog with `?export=pdf`, retaining the selected year.
- `/portfolio` and the five asset pages are native (phase 3i): canonical server totals and
  chart data, broker-filtered holdings, ticker/news/exposure, configurable widgets, read-only
  archived details, investment/trade forms, and confirmed lot assignment with complete history.
  Native editors preserve explicit null clears and ambiguous-write retry identities. PDF actions
  retain the shared web dialog on the current route via `?export=pdf`.
- `/portfolio/rebalance` uses the existing TypeScript commitment-aware cash and rebalance
  operations with URL drafts, custom/preset targets, caps, and conditional saved-plan writes.
- `/portfolio/net-worth` renders full daily chart history, account reconciliation and a separate
  newest-first paginated table. Period changes retain the full chart series; stale currency reads
  cannot replace the current values. Full macOS compilation and Demo review remain pending.
- `/portfolio/import` and `/portfolio/import/:batchId/review` are native (phase 3j): maintained
  CSV/XLS/XLSX detection uses a read-only server probe; staging, parser configuration, history,
  mapping, reconciliation and commits retain the existing TypeScript contracts. Native and web
  views share session metadata through the two existing sessionStorage keys, without file bytes.
- `/portfolio/tax` displays authoritative TypeScript costs and fiscal estimates, with the shared
  tax year/profile/snapshot/filing/history/CSV actions and seven widget preferences. Manual costs
  and classifications edit the live year with original CAS baselines, even from historical views.
  Both tax routes validate and mirror the viewed year in the URL after reading the live profile
  and snapshots. Portfolio Tax has no PDF action in the existing app.
- `/analysis` is native (phase 3k): visual and SQL queries, saved versions/proposals, table/chart/
  pivot results, contributing records, and the preparation/formula/scenario workbench use the
  existing TypeScript operations. CSV/XLSX parsing and captured-result exports use shared
  TypeScript interchange operations. Exact values, units, provenance and partial-result metadata
  are retained. Page drafts reset on leaving; the existing ten-entry SQL history stays in the
  web view's `vision.analysis.sqlHistory` localStorage key.
- `/analysis/monitors` is native (phase 3k): saved-analysis/dossier targets, conditions, schedules,
  observations, unread notifications and rule actions retain server-owned evaluation. Neither
  Analysis route requires admin mode. Full macOS build and Demo parity review remain pending.
- `/research`, `/research/markets`, `/research/market`, `/research/watchlist` and `/research/compare`
  are native (phase 3l): search, regional/sector markets, provider-aware instrument details and
  mapping, portfolio/watchlist actions, target charts, and comparative performance/fundamentals.
  Provider/cache metadata and nullable Decimal values survive the HTTP envelope. Comparison,
  indicators, target/return metrics and trade previews use shared TypeScript presentation code;
  the submitted-data endpoint makes no provider requests. Quotes/news retain source polling and
  fresh caches; late replies cannot replace another symbol, range, editor or route. Market lookup's
  retained Add to portfolio drafts use the existing leave guard and broker-history defaults.
  Dossiers and AI chat are ported in phase 3n below. Mac/Demo review is pending.
- `/research/forecast` and `/research/charts` are native (phase 3m). Forecast retains its
  debounced controls and cached authoritative simulations.
  Chart Builder keeps the original v2 localStorage library, presets, series/indicators, dual axes,
  saved layouts and share links. Failed storage reads block writes until authority is restored;
  late provider, storage and presentation replies cannot apply to an obsolete visit. Financial
  schedules, comparison gaps, indicators and chart projection remain shared TypeScript.
  Settings coverage preserves drafts; leaving resets Forecast and retains Chart Builder metadata.
  Full macOS build, native chart interaction and synthetic Demo review remain pending. Cross-route
  Undo availability remains a shared shell parity gap for the later shell/Settings pass.
- `/research/dossiers` and `/ai-chat` are native (phase 3n). Dossiers keeps lists of 500 records,
  linked records, evidence pins, immutable versions, version CAS, confirmations and captured JSON
  exports. Dirty drafts keep their acknowledged version even after a background read; late writes
  cannot retarget another editor. New/selection use the source discard prompt, without a route guard.
- AI chat retains conversation paging, model/tool controls, literal messages and per-conversation
  streams across navigation. JSON SSE uses the shared native HTTP transport, source 120-second
  stall policy, completion/error handling and explicit Stop/retry. Both Chat and Investigation
  remain mounted across mode changes. Investigation runs on the local Ollama route only (ADR-229:
  no OpenAI, Codex, AgentCloak or disclosure grants/records) and keeps documents, evidence answers,
  clarification and manual job polling every 1.2 seconds. Text/Markdown/HTML uploads retain the 5 MiB backend limit.
  Tool tables/charts consume additive TypeScript presentation metadata for original member order,
  axes and pie values; raw tool results and model prompts remain unchanged. Full macOS/VoiceOver/
  Demo verification and the shared global notice/Undo host remain pending.
- `/admin`, `/admin/providers`, `/admin/endpoints` and `/admin/exchange-rates` are native, in
  admin mode only, and so are `/admin/db` and `/admin/db/:table`; the table editor holds
  navigation and Quit behind a native Leave this page? alert while it has pending changes. The admin token card writes the page's
  `sessionStorage`. Native requests carry the page's admin
  token from `sessionStorage`, read from the web view, and nothing else stores it.
- `/planned` is native in every mode once `app_settings` has loaded (phase 3c). Add payment and
  Edit open the native planned-payment sheet, which holds navigation and Quit behind the Leave this
  page? alert while it has unsaved edits. Mark as paid opens the native transaction picker, the
  match suggestions banner's Review opens it for the first suggestion, and the recurring detection
  panel tracks a pattern as a planned payment or dismisses it (kept on this Mac and in the
  `dismissed_recurring_patterns` setting).
- `/import` and `/import/:batchId/review` are native in every mode once `app_settings` has loaded
  (phase 3d): the bank import card (dropzone, bank source, custom CSV setup and saved parsers,
  detected columns, live progress for built-in banks), Import history, the export card (filters,
  Export CSV or JSON through a save panel) and Setup and reference (supported banks, payees and
  categories from CSV). The review page groups the rows by payee, applies a payee or category to
  every row of a group, and commits or discards the batch. A CSV opened from Finder or the dock, or
  dropped on a native screen, pre-fills the card. A chosen file or an unsaved parser edit holds
  navigation and Quit behind the Leave this page? alert.
- `/transactions` is native in every mode once `app_settings` has loaded (phase 3e): the
  filter toolbar (account, category, date, type, Needs category, View), the filter banner with
  Export CSV or JSON, search with its suggestions, server sort, column filters, resizable columns,
  infinite scroll, inline row editing, the Status toggle, the row context menu, delete with an
  8-second Undo toast (`⌘Z`), the inspector (docked from 1024 points, a sheet below) with its
  category tips, details, tags and attachments, Quick Look (Space), the Add transaction sheet
  (expense, income, transfer), the Split dialog, and the bulk bar with its dialogs (category,
  payee, export, tags, split), mark as internal transfer, include, exclude and delete.
- `/owes` is native in every mode: the total outstanding, the people who owe you, and a person's
  splits with Record payment, Mark as settled, Delete split, Settle all, Export CSV through a save
  panel and Recent transactions.
- `/accounts` and `/accounts/:id` are native in every mode (phase 3f): the hub groups accounts
  into cash, portfolio, liabilities and archived with converted subtotals and Net cash, drift
  chips and holdings; the detail shows the balance card with its sparkline, holdings, upcoming
  planned payments, the ledger with running balances and the `since` banner, and the account
  details. Add and Edit account, Reconcile, Opening balance, Merge, Close (with portfolio lots),
  Transfer lots, Reopen and Delete run natively.
- `/categories` and `/recipients` are native in every mode (phase 3f part B): the category tree
  with Show inactive, Expand all and the Add / Edit, Merge, status (with Undo) and Delete actions;
  the payees table with server search and sort, column filters, infinite scroll, inline edit and
  default category, Add payee, Merge payees (with the rule suggestion), Unlink, status with Undo,
  Delete and the Match rules dialog. The tag picker shows a failed tag create inline.
- To add a screen: list its operations and keys, update the hand-maintained OpenAPI models and string tables, add a model in
  `Sources/VisionNativeCore/Screens/`, a view in `Sources/VisionNativeUI/`, and a `NativeScreen`
  case for its route. Pass the model to `NativeShellModel` in `ShellController.makeShellModel` and
  show it in `NativeScreenContainer`.

## Backup and restore

Settings > Backup works as in Electron Vision (see
[the architecture page](../../docs/architecture/native-app.md#backup-and-restore-phase-1d)).
`Sources/VisionNativeCore/Backup/` writes and reads the same `.visionbak` and `.visionbak.enc`
bundles (format 2: `metadata.json`, a verified `db.sqlite3` snapshot, `attachments/` and
`frontend-state.json`), so a backup made by either app restores in the other. It also restores a
bare Vision SQLite database file (`.sqlite3`, optionally encrypted as `.enc`), such as a
pre-migration copy. Format 1 bundles and plain SQL dumps from the PostgreSQL versions are refused
(`BACKUP_FORMAT_UNSUPPORTED`, `BACKUP_UNRECOGNIZED`).

- The backup passphrase is `VISION_BACKUP_PASSPHRASE`, else a login Keychain item with the service
  `com.vaultvoyager.vision-native.backup-passphrase`. It is never written to `settings.json`. An
  unsigned rebuild can make macOS ask for the login password before reading it.
- Without a configured directory, backups go to `Vision Native/Backups` in iCloud Drive (not
  Electron's `Vision/Backups`), and the backup on quit is on.
- Restores accept only files chosen in the restore file picker and ask for confirmation first.
  A restore refuses a backup whose schema version is newer than the payload's newest migration
  (`BUNDLE_SCHEMA_NEWER`), and a database whose checksum or schema version does not match the
  bundle's metadata. Backups in the retired v1 encryption format are refused by name.
- A backup snapshot is taken with the backend stopped (`VACUUM INTO` through the database tool,
  verified), together with the attachments, then the backend restarts.
- The quit-time backup runs before the services stop, within the 45-second quit limit.

The Swift tests keep the Electron Vision 1.0.2 fixture in
`Tests/VisionNativeCoreTests/Fixtures/`, a byte-for-byte copy of
`packaging/electron/backup/fixtures/vision-1.0.2-sanitized.visionbak.enc`; it still decrypts, and
its format 1 contents are refused like Electron refuses them.

With `VISION_NATIVE_INTEROP_DIR` set, the Swift tests write a plain and an encrypted format 2
bundle there for the Electron readers to open.

## Manual checks on a Mac

CI builds and tests the code but cannot run the app. Run these in your own terminal from the
repository root, in order. Each step says what you should see. Use only the Demo apps: none of
these steps touches Electron Vision or its data.

1. **Install.** Run `./install-native.sh`. Expected: the payload is prepared, the build succeeds,
   `codesign --verify --strict` passes and `/Applications/Vision Native Demo.app` is replaced. The
   script prints the Demo reset command at the end.
2. **Launch the Demo.** Run `open "/Applications/Vision Native Demo.app"`. Expected: the splash
   with the Vision mark, then Home with the synthetic Demo data; the menu bar reads "Vision Native
   Demo". `~/Library/Application Support/Vision Native Demo/` exists with
   `native/vision_native_demo/` and `database/vision.sqlite3`, and no database server is
   listening. `~/Library/Application Support/Vision/` is unchanged.
3. **Side by side with Electron Vision Demo.** Open `/Applications/Vision Demo.app` as well.
   Expected: both run, each on its own SQLite file, and neither shows an error.
4. **Backup from Vision Native to Electron.** In Vision Native Demo, Settings > Backup: choose a
   folder, save a passphrase, click Back up now. Expected: a toast with the file name and a
   `vision_backup_<device>_<date>.visionbak.enc` in the folder. In Electron Vision Demo,
   Settings > Backup > Choose backup file, pick that file, Restore now, enter the passphrase.
   Expected: "Restore complete", and the page reloads with the data of the Vision Native backup.
5. **Backup from Electron to Vision Native.** Make a backup in Electron Vision Demo and restore it
   in Vision Native Demo the same way. Expected: the native "Restore this backup?" confirmation, then
   "Restore complete" and the reload. A wrong passphrase reopens the prompt
   with "Incorrect passphrase. Try again."
6. **CSV handoff.** Drag a `.csv` file onto the window, outside the import dropzone. Expected: the
   Import page opens with the file selected. Then run `open -a "Vision Native Demo" file.csv`.
   Expected: the same.
7. **Clipboard.** Press `⌘K`, type `2+2`, press Enter. Expected: "Copied to clipboard", and `4` is
   on the clipboard (exit checklist row #67).
8. **Text context menu.** In any text field, type a misspelled word and right-click it. Expected:
   Cut, Copy and Paste. Note whether spelling guesses, Learn Spelling and Select All appear; this
   settles rows #203 to #205 of the exit checklist.
9. **Quit backup.** In Settings > Backup, turn on "Back up when quitting" and keep "Keep services
   running on quit" off. Quit with `⌘Q`. Expected: the app quits within 45 seconds, a new bundle
   is in the backup folder, and no `vision-backend` process of Vision Native Demo is left.
10. **Demo reset.** Run `swift run --package-path apps/native/Tools vision-native-data demo-reset --execute`, then reopen the app. Expected: the
    canonical Demo data is back.
11. **Native sidebar (phase 2).** Expected: the native sidebar lists the web sections with SF
    Symbols and the page shows no sidebar of its own. Clicking an entry opens that page; Back in
    the page moves the highlight with it. View > Toggle Sidebar (`⌃⌘S`) hides the sidebar and the
    page's topbar moves clear of the traffic lights. Switch the app language to Nederlands: the
    sidebar labels change at once.
12. **Exchange rates (phase 2).** Turn on admin mode in Settings, open Admin > Exchange rates.
    Expected: the native screen with two summary cards (stored rates and latest fetch), the stored
    ECB rates table and the Refresh button, which spins and shows a toast. Amounts in a currency
    without a stored rate are flagged, never converted at built-in constants. `⌘K` opens the command palette over the page. Turn admin mode off: the app goes to Home.
13. **Planned payments (phase 3c).** With admin mode off, open Planned. Expected: the native screen
    with the Next 7 days strip, Estimated monthly and the payments table. View > Include paused adds
    `?show_all=true` to the URL and shows paused rows. Pause a row from its ••• menu: a toast with
    Undo appears for 8 seconds and `⌘Z` undoes it (but not while a text field has focus). Delete
    asks first. More actions > Payment history lists the linked transactions. Add payment opens the
    sheet: fill in a name, amount, due date and bank account and save; the row appears with a
    toast. Edit a row: the sheet shows its values, including the bank account. Change a field and
    click another sidebar entry: the Leave this page? alert asks first. Mark a row as paid: pick a
    transaction and click Link and mark as paid; the dialog closes with a toast and the row
    advances. When the likely-matches banner shows, Review opens Mark as paid for its first
    payment. In the recurring detection panel, Track adds a planned payment and Dismiss hides the
    pattern, also after a relaunch.

14. **Transactions (phase 3e part A).** With admin mode off, open Transactions. Expected: the
    native list with the toolbar chips; scrolling loads more rows. Pick an account and a date
    preset: the URL and the filter banner follow, and Back restores the previous filters. Type in
    search: the suggestions open, and Amount equals applies an amount filter. Click a row: the
    inspector docks beside the list (a sheet in a narrow window); ↑/↓ move it, Space opens Quick
    Look and Escape closes it. Change a category in the inspector, edit a field with its pencil,
    add a tag and upload a PDF. Double-click a row to edit it in place and press Enter to save.
    Delete a row from its context menu: the alert asks, the row leaves, and Undo (or `⌘Z`) brings
    it back.

15. **Home (phase 3g part A).** Open Home with admin mode off. Expected: the native greeting,
    spending hero, Needs attention, net worth, upcoming payments, accounts, monthly bars, category
    donut, forecast, and recent transactions. More actions > Customize shows all eleven widgets;
    enable Summary cards and Account balances, close, and revisit Home to confirm persistence.
    In Settings configure an exclusion, return to Home, and toggle exclusions separately on
    Monthly trends, Category distribution, and Recent transactions. Drill through an income or
    spending total, a category/Other/Uncategorised slice, and a recent row; check the filters or
    selected inspector. Scrub the net sparkline, use arrows/Home/End/Escape, and check the latest
    amount returns after release. Hover and drag bank history and forecast to compare dates and
    values. Switch forecast mode, every rolling window, cumulative/daily, With planned, and
    method choices; reopen Diagnostics and check its table and persisted trend. Dismiss and
    restore an inactivity alert. Add a transaction from Home, exercise the unsaved-changes guard,
    save, and confirm Transactions opens the created row. Repeat in Dutch and a narrow window.
    These Mac checks have not been run in the Linux cloud workspace.

16. **Insights (phase 3g part B).** Open Insights and switch Last 24 months/All time and every
    tab; confirm the URL retains `window` and `tab`. Customize, toggle each chart's exclusions,
    scrub Monthly rhythm, and show the 3-month averages. On Categories choose a year and each
    metric, expand ancestors, page month columns, and drill group/child/Uncategorised/total cells.
    On Payees search, filter, sort, and scroll the details table; check the year picker and full
    names in the chart readout. Check yearly totals. On Flow switch years, hover nodes/links, and
    resize the window. Dismiss a deterministic finding. On Custom charts create/edit all seven
    variants with category/payee/tag sources, All sources, date clearing, and yearly bounds;
    verify live preview, Other, save, and delete confirmation. Export PDF opens the existing web
    dialog; exercise its three report types and cancel/download, then confirm the native tab and
    window return. Repeat in Dutch. These Mac checks remain unperformed in the Linux workspace.

## Developer runtime override

In Debug builds only, `VISION_NATIVE_RUNTIME_DIR` points the app at a prepared `native-runtime`
directory instead of the app bundle's. There is no backend override: since
[[docs/adr/275-de-website-the-native-app|ADR-275]] every build starts its own in-process runtime,
and no request leaves the process.

17. **Taxes (phase 3h, pending Mac review).** Open Tax in EN and NL and choose live, saved,
    frozen, and filed years. Check masthead status, disclosures, chart hover/keyboard readouts,
    partner columns, trend/comparison, all eight widget switches, and no-income/error states.
    Edit each of the six profile steps; verify backend previews and that closing keeps saved
    edits. Check filed locks, amendment/unfiling, incomplete deduction confirmations and
    dismissal. Exercise snapshot/freeze/filing/history actions and native CSV export. Open PDF
    export, then cancel: the selected `year` must survive and the native screen must return.
    A stale response or a failed year/currency change must not relabel prior tax amounts.

Apps launched from Finder or the Dock do not inherit your shell environment. Set the variable in
the Xcode scheme, or pass it with `open`:

```bash
open --env VISION_NATIVE_RUNTIME_DIR="$PWD/apps/native/build/payload/native-runtime" \
  "<DerivedData>/Build/Products/Debug/Vision Native.app"
```

Tax uses `TaxComputationService` and the OpenAPI compute/overview/dashboard operations.
The TypeScript engine is shared with the web app; Swift displays its results as `Decimal`.
Profile and year actions use existing atomic settings writes with original CAS baselines. The
profile sheet previews unsaved inputs through the backend and persists edits as they are made;
closing flushes pending writes. CSV is native; the PDF dialog remains web. Full macOS build and
Demo visual/keyboard checks remain pending.

18. **Portfolio and asset pages (phase 3i, pending Mac review).** Open the overview and all five
    asset pages in EN/NL and each number/date format. Inspect every widget, broker filter,
    disclosure, ticker pause/offline behavior, exposure import, and chart hover/range/keyboard
    interaction. Open active and archived details, edit/add a trade, test Cancel versus Escape,
    assign unassigned lots after complete history loads, and check ambiguous retry recovery.
    PDF must open on the current route and preserve its parameters when closed.
19. **Rebalance and Net Worth (phase 3i, pending Mac review).** Reload custom/preset/saved
    target URLs, verify commitment-aware caps and CAS conflict handling, and inspect Net Worth
    account totals, full daily series, each period and newest-first table pagination. Change
    currency during a read and period during price refresh; old values must not reappear under
    new labels. Verify offline refresh, fallback notices and retained web printing.

20. **Portfolio Import (phase 3j, pending Mac review).** Compare maintained CSV, original IBKR
    funding XLS/XLSX and supported Saxo XLSX detection with the web view on synthetic files.
    Inspect source identity ambiguity, header/sample preview, broker and transfer routing, custom
    parser save/update/delete, session restoration from staged web metadata, and history rollback.
    Review evidence and scope policies, map unresolved groups, create holdings, repair broker
    routing and commit. Cancel during uploads and simulate lost responses: retain receipts, block
    unverified replay and invalidate the other wealth screens. No file bytes may enter storage.
21. **Portfolio Tax (phase 3j, pending Mac review).** Compare all seven widgets, tax and fee
    breakdowns, unknown dividend conventions and inactive investments against the web app.
    Open historical and frozen years, change currency during reads, and test invalid/missing year
    URLs. Edit live-year manual costs/classifications from a historical view, exercise CAS conflicts
    and lost acknowledgements, and confirm unknown settings survive. Test profile/year actions,
    filing history and CSV export in EN/NL and each number/date format.
22. **Analysis (phase 3k, pending Mac review).** Compare visual and SQL queries, templates,
    parameter coercion, joins, ten-entry SQL history, saved versions and proposals in EN/NL.
    Check successful-run focus, cancellation, late replies after editing or leaving, last-result
    retention, table/chart/pivot drill, and exact decimal values and units. Exercise preparation,
    calendar/formulas/assumptions, scenarios, sensitivity and goal seeking. Import synthetic CSV/
    XLSX files and compare captured exports, including paged/truncated result metadata. Leaving
    resets page drafts while SQL history survives a return.
23. **Analysis Monitors (phase 3k, pending Mac review).** Create and edit each target/condition,
    verify interval and cooldown limits, enable/disable a rule during an unsaved edit, and inspect
    observations and unread notifications. Check manual evaluation, delete confirmation, polling,
    error states and late reads after writes or navigation; no stale reply may undo a newer edit.
24. **Research (phase 3l, pending Mac review).** Compare all regions/sectors, archived holding
    markers, search keyboard controls and safe news links in EN/NL. Open Yahoo and held-provider
    instrument URLs; change symbol, range, tab and currency while reads are pending. Inspect
    fundamentals/analyst/news provenance, mapping context changes, the two Add to portfolio steps,
    broker defaults and dirty drafts after dismissal. Simulate repeated Record clicks and lost
    acknowledgements; no ambiguous write may be replayed implicitly. Exercise Watchlist target
    edits, add/remove and chart ranges, including leaving during a write. Compare up to six symbols,
    null/missing history, correlation, sorting and late range replies. Reconnect on another route;
    hidden screens must not start provider reads. Open Settings or the command palette during a
    draft; the draft and its leave guard must survive coverage. Review chart focus/tooltips and
    VoiceOver on Mac.

25. **Forecast and Chart Builder (phase 3m, pending Mac review).** Exercise every horizon, return
    source, method, path count, currency and localized money input. Check stale-input rendering,
    unavailable simulations and calendar months. On Charts, compare presets, price/OHLC and macro data, dual axes,
    logarithmic fallback, indicators and tooltips. Test saved layouts across route changes, failed
    storage reads/writes and retries, malformed/oversized shared charts and preserved URL parameters.
    Verify Settings and palette coverage, text-field Cmd-Z, chart keyboard focus, EN/NL and VoiceOver.

26. **Dossiers and AI chat (phase 3n, pending Mac review).** Exercise dossier paging, dirty selection,
    deleted links, evidence anchors, CAS conflicts, newer writes arriving during reads, restore and
    captured full-history exports. Check both retained AI modes, literal transcripts, model/tool
    states, Enter/Shift-Enter, UTF16 limits, partial Stop/retry, unknown SSE frames, terminal errors
    and active streams through navigation. Compare tool tables/axes/pie against the existing app.
    Test 5 MiB text uploads, selected artifacts, waiting/partial job clarification, cancellation and
    safe evidence links. Confirm EN/NL, focus, VoiceOver and synthetic Demo rendering on Mac.

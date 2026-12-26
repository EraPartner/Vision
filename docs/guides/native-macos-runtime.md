---
title: Native macOS Runtime Guide
type: guide
status: active
date: 2026-12-24
tags:
  [guide, native-runtime, macos, electron, sqlite, backup, restore, demo, transition]
description: Build, operate, diagnose, back up, and restore Vision's bundled native macOS runtime and its SQLite database.
aliases: [native Vision, macOS runtime]
related_code:
  [
    "packaging/electron/runtime/native.ts",
    "packaging/electron/main.ts",
    "apps/native/Tools/Package.swift",
    "apps/native/Sources/VisionNativeCore/Runtime/NativeDemo.swift",
    "install-native.sh",
  ]
---

# Native macOS Runtime Guide

> [!tip] Desktop startup and readiness
> [Open the journey](../flow-visualizer.html#native-startup). See [[docs/guides/visual-learning|Understand Vision Visually]] for the reading paths and conceptual diagrams.

Vision for macOS bundles the compiled Bun backend, the database tool `tools/db-file.js`, the
analysis SQL sandbox `tools/analysis-sandbox.js`, the production frontend and the `db/` migration files. The backend opens one SQLite database file
in-process through the system SQLite library (3.39.0 or later, so macOS 13 or later). There is no
database server, no database port and no database credentials
([[docs/adr/263-sqlite-replaces-postgresql|ADR-263]]). Electron owns the backend's lifecycle and
prints report PDFs with its own Chromium
([[docs/adr/234-electron-report-pdf-printing|ADR-234]]).

## Build inputs

The native payload builder (`packaging/electron/scripts/prepare-native-runtime.ts`) requires:

- Bun, which compiles the backend into `vision-backend`, bundles
  `apps/node-backend/scripts/db-file.ts` into `tools/db-file.js` and
  `apps/node-backend/src/services/analysisSandbox.ts` into `tools/analysis-sandbox.js`; and
- the production frontend (`bun run build`).

It copies the frontend to `dist/` and the whole `db/` folder, builds the `vision-apple-ai` helper on
macOS, and writes `manifest.json` with the size and SHA-256 of every file. That is the default
`electron` payload kind. The Swift app no longer uses this builder: `install-native.sh` stages
its own payload (`db/`, the helper and `manifest.json`) with shell tools and bundles no Demo seed
([[docs/adr/272-swift-app-drops-bun|ADR-272]],
[[docs/adr/280-swift-app-free-of-javascript|ADR-280]]). The builder's `swift` payload kind
(`VISION_NATIVE_PAYLOAD_KIND=swift`) is unused and frozen. No database payload is
downloaded or bundled. The Electron package script `prepare:native` runs it on its own:

```bash
bun run install:electron
bun run build
cd packaging/electron && bun run prepare:native
```

Release CI builds the same payload.

## Runtime data

Each runtime keeps its database and its runtime files under its own application-data directory
(`<userData>`): `~/Library/Application Support/Vision` for Vision,
`~/Library/Application Support/Vision Demo` for the Demo, and
`~/Library/Application Support/Vision Development` for source development
(`VISION_DEV_USER_DATA` overrides it).

| Path | Contents |
| --- | --- |
| `<userData>/database/vision.sqlite3` | The SQLite database, the backend's `VISION_DATABASE_PATH` |
| `<userData>/database/vision.sqlite3-wal`, `-shm` | SQLite's write-ahead log and shared-memory files |
| `<userData>/database/pre-migration-backups/` | `VACUUM INTO` copies the backend writes before it migrates a database that holds data; the newest three are kept |
| `<userData>/database.previous-*` | Earlier database directories kept after a committed restore; the newest three are kept |
| `<userData>/database.failed-*`, `native/<runtime id>/attachments.failed-*` | What a failed restore had put in place. Vision Native keeps the newest of each and removes older ones once the database in use passes its check |
| `<userData>/native/<runtime id>/runtime.env` | Provider API keys and other runtime settings, mode `0600` |
| `<userData>/native/<runtime id>/runtime-state.json` | Runtime state, including the journal of an unfinished database switch |
| `<userData>/native/<runtime id>/attachments/` | Receipt attachments, the backend's `ATTACHMENTS_DIR` |
| `<userData>/native/<runtime id>/logs/backend.log` | Backend log of the Electron app |
| `<userData>/logs/main.log` | Log of the Vision Native app, the file Open logs shows |
| `<userData>/native/<runtime id>/cache/` | Runtime cache |

The runtime id is `vision`, `vision_demo` or `vision_dev`. The whole `database/` directory is one
generation: the database file, its `-wal` and `-shm` files and `pre-migration-backups/` move
together when a restore swaps generations, so a write-ahead log never ends up beside the wrong
database. Directories are created with mode `0700`.

### Vision 2.0 data

Vision 2.0 kept its data in a private PostgreSQL cluster in
`<userData>/native/vision/postgres/data`. This version never reads, changes or deletes that
directory; delete it yourself once you no longer need it. A `runtime.env` written by Vision 2.0
may still hold its PostgreSQL credentials; the next layout check removes them from the file, and
no child process receives them.

## Start development

```bash
bun run electron:dev
```

`bun run electron:dev` opens the Electron shell on the `Vision Development` profile.
`bun run dev` prepares the same `vision_dev` layout without Electron, then runs the watched
backend (which creates and migrates the SQLite database on boot) and the Vite frontend
(`packaging/electron/scripts/native-development.ts`).

Electron startup prepares the layout, finishes or rolls back an interrupted restore, checks for
Vision 2.0 data, starts the backend (which applies pending migrations before it listens) on a
random loopback port when appropriate, and waits for detailed readiness before showing the
application. `runtime-state.json` records an unfinished database switch so a stale or partially
switched database cannot become the live one by accident.

The backend applies migrations in-process with its own runner
(`apps/node-backend/src/database/migrate.ts`); no separate migration process is spawned. A new
database gets `db/migrations/0001_baseline.sql` and every later numbered file in one
`BEGIN IMMEDIATE` transaction, recorded with a SHA-256 in `vision_migrations`. The runner refuses a
database that has tables but no migration ledger, a migration this build does not know (a newer
Vision wrote it) or a migration whose checksum changed, and leaves it unchanged. If the backend
exits during startup, Electron stops waiting and shows the error from `backend.log`. See
[[docs/guides/migrations|Database Migration Guide]].

## Native Vision Demo

```bash
./install-demo.sh
open "/Applications/Vision Demo.app"
```

The Demo seed is synthetic and deterministic. The package carries `vision-demo.sqlite3`, a database
the database tool built from the migrations and loaded with the seed, and a manifest with its
SHA-256, schema version and row count per table. When the seed changes or a reset is requested, the
runtime copies that file into a staged database directory, verifies it (`integrity_check`,
`foreign_key_check`, the migration ledger and the schema), refuses it unless its checksum and schema
version match the manifest, and then swaps database generations.

The previous Demo database remains available until detailed readiness passes and the row counts of
the stable user-data tables still match the manifest. The post-start comparison skips
`user_settings`, which the backend writes on its own after start (daily-job and repair markers).

Reset only the isolated Demo data with:

```bash
bun run demo:reset-native
```

## Comparing the TypeScript and Swift apps

While the Electron apps (`Vision`, `Vision Demo`) and the Swift apps (`Vision Native`,
`Vision Native Demo`, see [[docs/adr/272-swift-app-drops-bun|ADR-272]]) run side by side, each
keeps its own data folder. The Swift tool `vision-native-data` (`apps/native/Tools`, run with
`swift run --package-path apps/native/Tools`, [[docs/adr/280-swift-app-free-of-javascript|ADR-280]];
it replaces the former Bun script `scripts/native-data.ts`) copies data between them and compares it.
Every command is a dry run until it gets `--execute`; `compare` only reads.

```bash
VISION_NATIVE_VARIANT=standard ./install-native.sh --copy-real-data   # install Vision Native.app, then copy
NATIVE_DATA="swift run --package-path apps/native/Tools vision-native-data"
$NATIVE_DATA copy-real --execute                    # copy or refresh Vision -> Vision Native
$NATIVE_DATA demo-sync --from seed --execute        # both Demos start from a fresh seed on next launch
$NATIVE_DATA demo-sync --from electron --execute    # Vision Demo's data -> Vision Native Demo
$NATIVE_DATA demo-sync --from native --execute      # Vision Native Demo's data -> Vision Demo
$NATIVE_DATA compare --real                         # Vision vs Vision Native
$NATIVE_DATA compare --demo --ignore user_settings  # the two Demos
$NATIVE_DATA demo-reset --execute                   # Vision Native Demo generates a fresh seed on next launch
```

- A copy takes a verified `VACUUM INTO` snapshot of the source database, which is safe while the
  source app runs, and copies its `attachments/`. The source is only read. The destination must be
  quit and have no unfinished database or attachment switch; its current `database/` and
  `attachments/` are kept as `.previous-<hex>` siblings. A Demo destination loses a pending
  reset request, which would otherwise replace the copy with a fresh seed. Settings, Keychain keys
  and `runtime.env` are not copied.
- On its next launch the destination applies any pending migration after its verified
  pre-migration copy. A source at a newer schema than the destination app's migrations is not
  supported: build both apps from one commit.
- `--from seed` asks both Demos for a fresh seed on their next launch. Vision Demo restores its
  packaged seed; Vision Native Demo generates one in-process (ADR-280), dated from that day.
- `compare` snapshots both databases into a private temporary directory, compares every table
  by primary key (or rowid) with each value's type and exact text, and deletes the snapshots. It
  prints table, column and row-key names only, never values, and exits 2 when anything differs.
  Tables the backend writes on its own (`user_settings`) or that record when a migration ran
  (`vision_migrations.applied_at`, when each app migrated its own copy) can differ without a
  data difference; `--ignore` skips tables.

## Lifecycle and diagnostics

Electron owns backend start, health, restart, and shutdown. It writes bounded logs under the
application-data directory. Useful checks are:

```bash
bun run native:isolated-smoke
bun run native:smoke
```

`native:smoke` runs its backend with external refreshes disabled. It uses a disposable synthetic
runtime with its own temporary SQLite database and checks package startup, an encrypted backup,
restore (also into a second fresh runtime, as for a device move), and API writes without
contacting data providers.

For an installed app, read the persisted `appPort` from settings and probe `GET /health` and
`GET /health/detailed`. Do not reset the database merely because startup failed; inspect the
native logs, runtime marker, payload manifest, and seed activation state first.

## Backup and restore

The desktop backup path uses the native database transport. To back up, Electron stops the
backend, writes a verified `VACUUM INTO` copy of the database with the database tool, copies the
attachments, and starts the backend again, so both halves describe the same moment. A
`.visionbak` bundle contains `metadata.json` (bundle format, schema version, app version, device id,
timestamps and the database SHA-256), `db.sqlite3`, `attachments/` and `frontend-state.json`.

Restore extracts into staging and validates paths and checksums. It copies `db.sqlite3` into a
staged database directory, verifies it with the database tool (`integrity_check`,
`foreign_key_check`, a ledger this build can open, and a schema equal to a fresh install at the same
version), and refuses it unless its SHA-256 and schema version match the metadata. Only then does
it journal the switch in `runtime-state.json`, stop the backend and swap the database directories.
The schema version a backup records is the latest version in the database's `vision_migrations`
ledger.

A bundle of an older format (Vision 2.0 and earlier wrote format 1, with a PostgreSQL dump instead
of `db.sqlite3`) is refused with `BACKUP_FORMAT_UNSUPPORTED`.

`bun run native:isolated-smoke` exercises the complete encrypted-bundle journey in a temporary
application-data directory with its own SQLite database. It verifies exact synthetic account,
transaction, setting, and attachment values plus schema, frontend-state, API-readiness, and
packaged-frontend restoration without reading or writing the user's Vision instance.

Encrypted backup primitives live in `packaging/electron/backup/encrypted-file.ts`. Restore reads
only AES-256-GCM files (`VISIONENC2` and `VISIONBAK2`), the format new encrypted files use. Retired
AES-256-CBC files (`VISIONENC1` and `VISIONBAK1`) are refused by name before decryption
([[docs/adr/219-minimal-electron-shell-hardening|ADR-219]]). The macOS Keychain-backed `safeStorage` protects the
passphrase at rest, while the backup key itself is derived with scrypt.

## Payload verification

The first launch of each installed payload hashes every file listed in
`Contents/Resources/native-runtime/manifest.json` and records the result in
`~/Library/Application Support/Vision/native/vision/runtime-verification.json`. Later launches
with the same manifest only check the file set and sizes and re-hash on any mismatch
([[docs/adr/235-launch-runtime-verification-marker|ADR-235]]). Delete that file to force a full
check on the next launch. The `[startup]` log shows `runtime_manifest_full` or
`runtime_manifest_cached` with the time taken.

## Updates and reports

Native updates create a backup in `~/Library/Application Support/Vision/pre-update-backups`,
verify the selected release artifact and checksum, install it, and retain rollback state until the
updated app opens successfully. Independently of how the app was updated, a backend that finds
pending migrations for a database that holds data first writes a `VACUUM INTO` copy to
`<userData>/database/pre-migration-backups/`. If that copy fails, nothing is migrated, the backend
does not start, and the launch dialog says that Vision could not back up the data before updating
the database (`PRE_MIGRATION_BACKUP_FAILED`). Report PDFs print in a hidden, sandboxed,
script-free Electron window with no network access (ADR-234). Ollama remains an optional host
integration and defaults to its loopback endpoint; see
[[docs/integrations/ollama|Ollama Integration]].

## Recovery boundary

Normal startup and Demo seed preparation share `recoverInterruptedRestore` in
`packaging/electron/runtime/native.ts`. They resolve interrupted database and attachment switches
before ordinary startup or checking whether the Demo seed is current. An unfinished database
switch restores the previous attachment tree first; a committed database leaves an attachment-only
journal for cleanup. Demo startup must not roll back only the database generation. A switch journal
written by Vision 2.0 names PostgreSQL databases; only Vision 2.0 can resolve it, so neither
generation is touched.

Do not hand-edit `runtime-state.json` to select another database, and do not delete the previous
database directory during a failed switch. Recovery must preserve one writer and verify a staged
restore before activation. Reintroducing another runtime requires a new architecture decision.

## Related

- [[docs/adr/263-sqlite-replaces-postgresql|ADR-263: SQLite replaces PostgreSQL]]
- [[docs/adr/133-native-only-runtime-and-delivery|ADR-133: Native-only runtime and delivery]]
- [[docs/adr/113-native-macos-runtime|ADR-113: Native macOS runtime]]
- [[docs/adr/114-native-deterministic-demo-runtime|ADR-114: Native deterministic Demo runtime]]
- [[docs/architecture/electron|Electron Desktop Architecture]]
- [[docs/features/backup-coverage-audit|Backup Coverage Audit]]
- [[docs/guides/deployment|Deployment Guide]]

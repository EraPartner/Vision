---
title: Native macOS Runtime Guide
type: guide
status: active
date: 2026-12-27
tags: [guide, native-runtime, macos, swift, sqlite, backup, restore, demo]
description: Where the Swift app keeps its data, how it starts, how to diagnose it, and how to copy data from the archived Electron app.
aliases: [native Vision, macOS runtime]
related_code: ["apps/native/Sources/VisionNativeCore/Runtime/NativeRuntime.swift", "apps/native/Sources/VisionNativeCore/Runtime/NativeDemo.swift", "apps/native/Tools/Package.swift", "install-native.sh"]
---

# Native macOS Runtime Guide

Vision Native is one process. Its backend opens one SQLite file through the system library; there is
no database server, no port and no credential
([[docs/adr/263-sqlite-replaces-postgresql|ADR-263]], [[docs/adr/272-swift-app-drops-bun|ADR-272]]).
The runtime of the archived Electron app is described in this page at the archive commit ([[docs/adr/287-archive-the-javascript-code|ADR-287]]).

## Runtime data

Everything is below `~/Library/Application Support/Vision Native/` (`<userData>`), or
`Vision Native Demo/` for the Demo. The runtime id is `vision_native` or `vision_native_demo`.

| Path | Contents |
| --- | --- |
| `<userData>/database/vision.sqlite3` | The SQLite database |
| `<userData>/database/vision.sqlite3-wal`, `-shm` | SQLite's write-ahead log and shared-memory files |
| `<userData>/database/pre-migration-backups/` | Copies written before a migration of a database that holds data; the newest three are kept |
| `<userData>/database.previous-*` | Earlier database directories kept after a restore; the newest three are kept |
| `<userData>/database.failed-*`, `native/<runtime id>/attachments.failed-*` | What a failed restore had put in place. The app keeps the newest of each and removes older ones once the database in use passes its check |
| `<userData>/pre-update-backups/` | Backups made by **Install update** |
| `<userData>/logs/main.log` | App log |
| `<userData>/native/<runtime id>/runtime.env` | Provider keys and settings, mode `0600` |
| `<userData>/native/<runtime id>/runtime-state.json` | Runtime state, including the journal of an unfinished database switch |
| `<userData>/native/<runtime id>/attachments/` | Receipt attachments |
| `<userData>/native/<runtime id>/logs/backend.log` | Backend log of the archived Electron app |

The whole `database/` directory is one generation: its files move together when a restore swaps
generations, so a write-ahead log never ends up beside the wrong database.

## Launch

The app takes a single-instance lock, verifies its payload, finishes or rolls back an interrupted
restore, applies pending migrations and opens the window. In the Demo it first generates the synthetic
data when that is missing or outdated ([[docs/adr/280-swift-app-free-of-javascript|ADR-280]]). See
[[docs/architecture/native-app#Runtime supervision|Runtime supervision]] for each step.

The first launch of an installed payload hashes every file in `Contents/Resources/runtime/manifest.json`
and records the result in `runtime-verification.json`. Later launches check the file set and sizes
([[docs/adr/235-launch-runtime-verification-marker|ADR-235]]). Delete that file to force a full check.

The migration runner refuses a database that has tables but no migration ledger, one with a migration
this build does not know, and one whose applied migration changed. It leaves such a database unchanged.
See [[docs/guides/migrations|Database Migration Guide]].

## Demo

```bash
./install-native.sh
open "/Applications/Vision Native Demo.app"
swift run --package-path apps/native/Tools vision-native-data demo-reset --execute   # fresh data at the next launch
```

## Copying and comparing data

The Swift apps never open the folders of the Electron apps (`Vision`, `Vision Demo`). The tool
`vision-native-data` copies data between them and compares it. Every command is a dry run until it
gets `--execute`; `compare` only reads.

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

## Diagnosing a failed launch

The window shows the reason and an **Open logs** button. Read `logs/main.log`. Do not
reset the database because a launch failed: look at the logs, `runtime-state.json` and the payload first.
See [[docs/troubleshooting|Troubleshooting]].

## Backup and restore

A `.visionbak` bundle contains `metadata.json` (format, schema version, app version, device id,
timestamps and the database's SHA-256), `db.sqlite3`, `attachments/` and `frontend-state.json`. The
archived Electron app reads and writes the same format.

Restore extracts into a staging folder and checks paths and checksums. It opens the staged database,
checks its integrity, foreign keys, ledger and schema, and refuses it unless its hash and schema version
match the metadata. Only then does it journal the switch in `runtime-state.json` and swap the directories.
A bundle of an older format (Vision 2.0 and earlier) is refused with `BACKUP_FORMAT_UNSUPPORTED`.
Encrypted backups use AES-256-GCM; the passphrase is in the Keychain. See
[[docs/architecture/native-app#Backup and restore|Backup and restore]].

Do not edit `runtime-state.json` to select another database, and do not delete the previous database
directory during a failed switch.

## Related

- [[docs/adr/263-sqlite-replaces-postgresql|ADR-263: SQLite replaces PostgreSQL]]
- [[docs/adr/287-archive-the-javascript-code|ADR-287: The archived JavaScript code]]
- [[docs/features/application-updates|Application Updates]]
- [[docs/features/backup-coverage-audit|Backup Coverage Audit]]
- [[docs/guides/deployment|Deployment Guide]]

---
title: Troubleshooting & FAQ
type: reference
status: active
date: 2026-12-27
tags: [troubleshooting, faq, native-runtime, swift, sqlite, migrations, backup, keychain]
description: Recovery steps for startup, database, migration, data and Keychain problems of the Swift app.
aliases: [troubleshooting, FAQ, common issues, errors, debugging, problems]
---

# Troubleshooting & FAQ

## Native startup

### The database does not open

Vision has no database server. The backend opens `<userData>/database/vision.sqlite3` itself
([[docs/adr/263-sqlite-replaces-postgresql|ADR-263]]).

1. Open logs from the recovery screen and inspect `main.log`
   (`<userData>/logs/main.log`).
2. If payload verification fails, reinstall the same Vision release. Runtime data and attachments
   live outside the app and must not be deleted.

Do not reset the database merely to make startup succeed.

## Migrations

### Upgrade fails

All pending migrations run in one `BEGIN IMMEDIATE` transaction, so a failure rolls the whole run
back and the log says "Nothing was changed". Read the first failing migration and database error
and fix it in a new or corrected unapplied file. The runner also refuses, without changing
anything, a database that holds tables but no migration ledger, a database a newer Vision migrated,
and a migration whose checksum changed after it was applied. Before it migrates a database that
holds data, the app writes a copy to `database/pre-migration-backups/`; if that copy fails,
the launch dialog shows `PRE_MIGRATION_BACKUP_FAILED` and nothing is migrated. If the app
stays on "Almost ready…" or shows "Failed to start Vision.", read `main.log`.
See [[docs/guides/migrations|Database Migration Guide]].

## Data

### Import fails on a large file

Look at the import batch and `main.log`. Check the adapter, delimiter and encoding. Do not log account
numbers or transaction contents.

### Price data is stale

Check provider configuration and provider-health state, then use the relevant admin probe or update
operation. Do not edit stored prices directly.

## macOS

### Repeated Keychain prompt

An ad-hoc signed build has another signature after each build, so macOS asks again. Options are:

1. choose **Always Allow** for the expected Vision entry;
2. use `VISION_BACKUP_PASSPHRASE` for an automation-only launch; or
3. clear the stored backup passphrase in Settings when encryption is not wanted.

Never print the passphrase. A build signed with a team id (`VISION_NATIVE_TEAM_ID`) keeps its identity.

## Common error messages

| Error                               | Meaning                                           | Action                                                                                                                                        |
| ----------------------------------- | ------------------------------------------------- | --------------------------------------------------------------------------------------------------------------------------------------------- |
| `INVALID_PASSPHRASE`                | Encrypted backup authentication failed            | Re-enter the passphrase; do not modify the bundle                                                                                             |
| `BUNDLE_SCHEMA_NEWER`               | Backup was created by a newer schema              | Upgrade Vision before restoring                                                                                                               |
| `BACKUP_FORMAT_UNSUPPORTED`         | Backup uses an older backup format                | Vision 2.0 backups: convert with the transition script at commit `dd4cc71` (`--to-backup <new.visionbak>`)                                    |
| `BACKUP_DATABASE_IN_USE`            | The database file has changes beside it (`-wal` or `-journal`) that are not saved into it yet | Open the app it belongs to, create a backup there and restore that backup |
| `PRE_MIGRATION_BACKUP_FAILED`       | The copy before a migration could not be written or failed its integrity check | Free disk space or fix permissions in `database/`, then start Vision again; if the message names `integrity_check` or foreign key violations, restore a verified backup. Nothing was migrated |
| `APP_ERROR`                         | Sanitized backend failure                         | Correlate the request ID with structured logs                                                                                                 |

## Related

- [[docs/guides/native-macos-runtime|Native macOS Runtime Guide]]
- [[docs/guides/debugging|Debugging Guide]]
- [[docs/guides/migrations|Migration Guide]]
- [[docs/reference/environment-variables|Environment Variables]]
- [[docs/features/backup-coverage-audit|Backup Coverage Audit]]

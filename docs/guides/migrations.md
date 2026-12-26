---
title: Database Migration Guide
type: guide
status: active
date: 2026-12-23
updated: 2026-12-23
tags: [guide, database, migrations, sqlite, destructive-ddl, ci]
description: How to create, check and roll back Vision's SQLite migrations, including the table-rebuild procedure for changes ALTER TABLE cannot make
aliases: [migration-guide, database-schema, schema-changes]
related_code: ["db/migrations/", "apps/native/Sources/VisionBackend/Persistence/MigrationRunner.swift", "apps/native/Tests/VisionBackendTests/MigrationFilesTests.swift", "apps/native/Tests/VisionBackendTests/MigrationRunnerTests.swift"]
---

# Database Migration Guide

Vision's schema lives in numbered SQL files in `db/migrations/`. The app applies pending files at
launch, before a screen reads the database
([[docs/adr/263-sqlite-replaces-postgresql|ADR-263]], [[docs/adr/272-swift-app-drops-bun|ADR-272]]).
The SQL is SQLite in the dialect described in
[[docs/reference/sqlite-sql-dialect|SQLite SQL dialect]].

There is no migration command. Launching the app migrates its database, and the tests migrate
databases in temporary folders. The archived `db:*` commands are listed in
[[docs/adr/287-archive-the-javascript-code|ADR-287]].

## How migrations work

- `db/migrations/0001_baseline.sql` is the full SQLite schema at Vision 2.0.0. Never edit an
  applied migration: the ledger stores each file's SHA-256 and the runner refuses a database whose
  recorded checksum differs.
- Every later `NNNN_name.sql` is one migration, numbered without gaps. An optional
  `NNNN_name.down.sql` holds the SQL that reverts it; without one, recovery is a backup restore.
- The runner runs all pending files in one `BEGIN IMMEDIATE` transaction with foreign keys
  switched off for the run. Before `COMMIT` it runs `PRAGMA foreign_key_check`; any violation, or
  any error, rolls the whole run back and the database is unchanged.
- The ledger is the `vision_migrations` table (version, name, SHA-256, applied time), and
  `PRAGMA user_version` holds the latest version. The latest version is the schema version that
  backups record.
- Before migrating a database that holds data, the runner writes a `VACUUM INTO` copy to
  `pre-migration-backups/` next to the database, named
  `<file>-v<from>-to-v<to>-<time>.sqlite3`, and keeps the newest three. The copy must pass
  `PRAGMA integrity_check` and `PRAGMA foreign_key_check` on a read-only handle; a copy that fails
  is removed and start-up stops with `PRE_MIGRATION_BACKUP_FAILED`, before anything is migrated.

The runner refuses, and changes nothing, when the database:

- holds application tables but no ledger (not a Vision database, or one from before the ledger);
- lists a migration this build does not know (a newer Vision wrote it);
- lists a migration whose file changed after it was applied.

## Creating a migration

1. Create `db/migrations/NNNN_add_recipient_notes.sql` with the next number.
2. Write plain SQLite SQL in the Vision dialect: money columns are `DECIMAL_TEXT(p,s)` with their
   `<table>_<column>__vtype` CHECK, timestamps `TIMESTAMPTZ_TEXT`, dates `DATE_TEXT`, and so on
   ([[docs/reference/sqlite-sql-dialect|storage types]]). Do not add `BEGIN`, `COMMIT`, `PRAGMA`,
   `VACUUM`, `ATTACH` or `DETACH`: the runner owns the transaction and the connection.
3. Add `NNNN_add_recipient_notes.down.sql` with the rollback.
4. Run the migration tests:

```bash
swift test --package-path apps/native --filter 'MigrationFilesTests|MigrationRunnerTests'
```

`MigrationFilesTests` upgrades a database at each earlier version and requires the same schema as a
fresh install, runs every down file and requires the schema before it, requires an index on every
foreign key, and refuses the statements below.

## Rolling back

Restore a backup or the copy in `pre-migration-backups/`. No tool runs a down file on a real
database: it exists so that a revert is written and tested with the migration. An older build
refuses a database with a migration it does not know.

## What ALTER TABLE can and cannot do

SQLite's `ALTER TABLE` can rename a table, rename a column, add a column and drop a column. It
cannot change a column's type, default, `NOT NULL` or CHECK, and cannot add or drop a constraint or
foreign key. Those changes rebuild the table:

1. `CREATE TABLE new_x (...)` with the new definition, including every CHECK and foreign key.
2. `INSERT INTO new_x (cols) SELECT cols FROM x;`
3. `-- destructive-ok: x is rebuilt as new_x with its rows copied` and `DROP TABLE x;`
4. `ALTER TABLE new_x RENAME TO x;`
5. Recreate the indexes, triggers and views that belonged to `x`.

Foreign keys are off during the run, so step 3 does not cascade. The `foreign_key_check` before
`COMMIT` refuses the run if the rebuild lost a row that another table references.

`ADD COLUMN` is cheap, with limits: a `NOT NULL` column needs a non-NULL default, the default
must be a constant (not an expression such as `(now())` or `(nextval(...))`), and the column cannot
be `PRIMARY KEY` or `UNIQUE`. Use a rebuild for anything else.

## Destructive statements

Migrations apply automatically on the next start of the app. `MigrationFilesTests` refuses
`DROP TABLE`, `DROP VIEW`, `DROP INDEX`, `DROP TRIGGER`, `ALTER TABLE ... DROP COLUMN` and
`DELETE` without `WHERE` in every migration after the baseline, unless the line directly above
carries `-- destructive-ok: <reason>`. `.down.sql` files are exempt. When a drop is genuinely
safe, ask first: the code that stops reading the object must ship before the migration runs on
Tor's machine. If it cannot, the drop does not belong in a migration yet.

## Cost: migrations run inside the start-up window

The window waits for the migrations, so a slow one shows as a long launch. The expensive shapes:

- **Table rebuilds** copy every row. They are fine for Vision's tables, but rebuild each table
  once per migration and build indexes after the copy.
- **Backfills.** One `UPDATE` of a large table holds the write lock for the whole run. Keep
  backfills small or move them to application code that runs after start-up.
- **Indexes** scan the table while the write lock is held.

## Related

- [[docs/adr/263-sqlite-replaces-postgresql|ADR-263]]: SQLite replaces PostgreSQL
- [[docs/reference/sqlite-sql-dialect|SQLite SQL dialect]]
- [[docs/adr/222-typescript-migrations-kysely-baseline|ADR-222]]: the earlier Kysely migrator and squashed baseline
- [[docs/guides/setup|Setup Guide]]: local development setup
- [[docs/reference/data-model|Data Model Reference]]

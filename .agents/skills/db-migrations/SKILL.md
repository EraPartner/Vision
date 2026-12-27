---
name: db-migrations
description: Create, review, apply, or roll back Vision SQLite schema changes with the versioned migration runner. Use for data-model changes, schema work, db/migrations files, migration requests, or database upgrade and downgrade operations.
---

# Vision database migrations

Read `docs/guides/migrations.md`, `docs/reference/sqlite-sql-dialect.md`, the data-model
reference under `docs/reference/` and ADR-263 before changing the schema. Migrations are numbered
SQLite files in `db/migrations/`; `0001_baseline.sql` is the 2.0.0 schema and is never edited,
nor is any other applied migration (the ledger checks each file's SHA-256). The app applies
pending files at launch in one transaction with foreign keys off, then runs `foreign_key_check`.

- Create the next `NNNN_describe_the_change.sql`, a tested `NNNN_describe_the_change.down.sql`
  rollback, and a blast-radius note together. Numbers have no gaps.
- Use Vision's storage types (`DECIMAL_TEXT(p,s)` for money with its `__vtype` CHECK, and so on)
  and only SQLite 3.39 or Vision functions. No `BEGIN`, `COMMIT`, `PRAGMA`, `VACUUM`, `ATTACH`.
- Changes `ALTER TABLE` cannot make (type, default, NOT NULL, CHECK, foreign key) use the
  table-rebuild procedure in the migration guide.
- A destructive statement needs `-- destructive-ok: <reason>` directly above it and Tor's OK.
- Do not open user data with a build that carries the new migration without explicit approval:
  launching the app applies it.
- Run the migration tests, which upgrade every earlier version and run every down file:

```bash
swift test --package-path apps/native --filter 'MigrationFilesTests|MigrationRunnerTests'
```

- Record significant data-model decisions in a new append-only ADR.
- Report whether upgrade and rollback were executed or only reviewed.

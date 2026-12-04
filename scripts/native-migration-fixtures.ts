/**
 * Records what the TypeScript migration runner (`apps/node-backend/src/database/migrate.ts`)
 * leaves on disk, for the Swift migrator's parity tests (P29, ADR-272):
 *
 * - `ts-v1.sqlite3.deflate` and `ts-v3.sqlite3.deflate`: database files `runMigrations`
 *   migrated to version 1 and to the head, under a fixed clock, as single vacuumed files
 *   (rollback journal), stored raw-DEFLATE compressed (the schema's ~380 near-empty root
 *   pages are 1.5 MB as is; Apple's `NSData.decompressed(using: .zlib)` reads raw DEFLATE).
 * - `ts-migrations.json`: the migrations `loadMigrations` reads, each file's ledger rows,
 *   `user_version` and `schemaFingerprint`, the fingerprint of a run stopped at each version,
 *   the state `revertLatestMigration` leaves, and the messages of a failing migration and of
 *   a run that leaves foreign key violations (with the tables left behind).
 *
 * The Swift tests run the Swift migrator over copies of these files and compare. Re-record
 * with `bun scripts/native-migration-fixtures.ts`; never edit the outputs by hand.
 */
import fs from "node:fs";
import os from "node:os";
import path from "node:path";
import { DatabaseSync } from "node:sqlite";
import { fileURLToPath } from "node:url";
import { deflateRawSync } from "node:zlib";
import { openDatabase } from "../apps/node-backend/src/database/connection.ts";
import {
  loadMigrations,
  readLedger,
  revertLatestMigration,
  runMigrations,
  schemaFingerprint,
} from "../apps/node-backend/src/database/migrate.ts";

const OUT = path.join(
  path.dirname(fileURLToPath(import.meta.url)),
  "..",
  "apps",
  "native",
  "parity",
  "migrations",
);
/** The instant `new Date()` answers while a run writes `applied_at`. */
const RECORDED_AT = Date.UTC(2026, 0, 1, 9, 0, 0);

/** Runs `run` with `new Date()` (no arguments) answering `RECORDED_AT`. */
async function atRecordedInstant<T>(run: () => Promise<T>): Promise<T> {
  const RealDate = Date;
  globalThis.Date = new Proxy(RealDate, {
    construct: (target, args: unknown[]) =>
      Reflect.construct(target, args.length === 0 ? [RECORDED_AT] : args) as Date,
  });
  try {
    return await run();
  } finally {
    globalThis.Date = RealDate;
  }
}

/** The ledger, `user_version`, fingerprint and tables of a database file. */
function describe(file: string) {
  const db = new DatabaseSync(file, { readOnly: true });
  try {
    const userVersion = (db.prepare("PRAGMA user_version").get() as { user_version: number })
      .user_version;
    const tables = (
      db
        .prepare(
          "SELECT name FROM sqlite_schema WHERE type = 'table' AND name NOT LIKE 'sqlite_%' ORDER BY name",
        )
        .all() as Array<{ name: string }>
    ).map((row) => row.name);
    return {
      ledger: readLedger(db),
      userVersion,
      fingerprint: schemaFingerprint(db),
      tableCount: tables.length,
    };
  } finally {
    db.close();
  }
}

/** Leaves `file` as one compact file: the WAL folded in, the rollback journal mode stored, vacuumed. */
function asSingleFile(file: string): void {
  // The backend's own connection: VACUUM re-checks the schema's CHECKs, which call Vision's
  // SQL functions.
  const db = openDatabase(file, "writer");
  try {
    db.exec("PRAGMA wal_checkpoint(TRUNCATE)");
    db.exec("PRAGMA journal_mode = DELETE");
    db.exec("VACUUM");
  } finally {
    db.close();
  }
}

/** The error message a run over `files` (a migrations directory) throws, and what it leaves. */
async function failure(scratch: string, label: string, files: Record<string, string>) {
  const dir = path.join(scratch, `${label}-migrations`);
  fs.mkdirSync(dir);
  for (const [name, text] of Object.entries(files)) fs.writeFileSync(path.join(dir, name), text);
  const file = path.join(scratch, `${label}.sqlite3`);
  let message: string | undefined;
  try {
    await atRecordedInstant(() => runMigrations(file, { dir, skipBackup: true }));
  } catch (error) {
    message = error instanceof Error ? error.message : String(error);
  }
  if (message === undefined) throw new Error(`${label}: the run did not fail`);
  const after = describe(file);
  return { label, files, message, ledger: after.ledger, userVersion: after.userVersion, tableCount: after.tableCount };
}

const scratch = fs.mkdtempSync(path.join(os.tmpdir(), "vision-migration-fixtures-"));
try {
  fs.mkdirSync(OUT, { recursive: true });
  const migrations = loadMigrations();
  const head = migrations.at(-1)?.version ?? 0;

  const fingerprints: Record<string, string> = {};
  for (const migration of migrations) {
    const file = path.join(scratch, `target-${migration.version}.sqlite3`);
    await atRecordedInstant(() =>
      runMigrations(file, { targetVersion: migration.version, skipBackup: true }),
    );
    fingerprints[String(migration.version)] = describe(file).fingerprint;
  }

  const files: Record<string, unknown> = {};
  for (const version of [1, head]) {
    const name = `ts-v${version}.sqlite3`;
    const file = path.join(scratch, name);
    await atRecordedInstant(() => runMigrations(file, { targetVersion: version, skipBackup: true }));
    asSingleFile(file);
    fs.writeFileSync(path.join(OUT, `${name}.deflate`), deflateRawSync(fs.readFileSync(file), { level: 9 }));
    files[String(version)] = { file: `${name}.deflate`, bytes: fs.statSync(file).size, ...describe(file) };
  }

  const reverted = path.join(scratch, "reverted.sqlite3");
  fs.copyFileSync(path.join(scratch, `ts-v${head}.sqlite3`), reverted);
  const revision = await revertLatestMigration(reverted);
  const revert = { revision: revision ?? null, ...describe(reverted) };

  const failures = [
    await failure(scratch, "failing-sql", {
      "0001_first.sql": "CREATE TABLE first_table (id INTEGER PRIMARY KEY);",
      "0002_broken.sql": "CREATE TABLE second_table (x);\nSELECT * FROM missing_table;",
    }),
    await failure(scratch, "foreign-keys", {
      "0001_parents.sql":
        "CREATE TABLE parents (id INTEGER PRIMARY KEY);\nCREATE TABLE children (id INTEGER PRIMARY KEY, parent_id INTEGER REFERENCES parents (id));\nINSERT INTO children VALUES (1, 9);",
    }),
  ];

  const record = {
    generatedBy: "scripts/native-migration-fixtures.ts",
    recordedAt: new Date(RECORDED_AT).toISOString(),
    migrations: migrations.map(({ version, name, sha256, downSql }) => ({
      version,
      name,
      sha256,
      hasDown: downSql !== undefined,
    })),
    fingerprints,
    files,
    revert,
    failures,
  };
  fs.writeFileSync(path.join(OUT, "ts-migrations.json"), `${JSON.stringify(record, null, 2)}\n`);
  console.log(`migration fixtures: ${migrations.length} migrations, head ${head}`);
} finally {
  fs.rmSync(scratch, { recursive: true, force: true });
}

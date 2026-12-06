import assert from "node:assert/strict";
import fs from "node:fs";
import os from "node:os";
import path from "node:path";
import test from "node:test";

import { openDatabase } from "../../apps/node-backend/src/database/connection.ts";
import { runMigrations } from "../../apps/node-backend/src/database/migrate.ts";
import {
  APPS,
  compareDatabases,
  copyAppData,
  dataPaths,
  formatComparison,
  requestDemoReset,
} from "../native-data.ts";

function home(): string {
  return fs.mkdtempSync(path.join(os.tmpdir(), "native-data-test-"));
}

/**
 * A migrated Vision database in WAL mode with one account, as each app keeps
 * it. Not createDatabase: leaving WAL needs exclusive access, which the macOS
 * runner refused while the migration connection still held the file.
 */
async function vision(file: string, accountName = "Checking"): Promise<void> {
  fs.mkdirSync(path.dirname(file), { recursive: true });
  await runMigrations(file, { skipBackup: true });
  const db = openDatabase(file, "writer");
  try {
    db.prepare(
      "INSERT INTO accounts (id, name, currency, type) VALUES (1, ?, 'EUR', 'checking')",
    ).run(accountName);
  } finally {
    db.close();
  }
}

/**
 * A rollback-journal copy to compare, as compareApps makes: a read-only
 * connection cannot open a WAL file whose -shm is gone (macOS refuses it).
 */
function snapshot(file: string): string {
  const copy = path.join(home(), "snapshot.sqlite3");
  const db = openDatabase(file, "writer");
  try {
    db.prepare("VACUUM INTO ?").run(copy);
  } finally {
    db.close();
  }
  return copy;
}

const notRunning = () => false;

void test("copy-real copies the database and attachments and keeps the previous generation", async () => {
  const root = home();
  const source = dataPaths(APPS.vision, root);
  const destination = dataPaths(APPS.native, root);
  await vision(source.databaseFile, "Real");
  fs.mkdirSync(source.attachments, { recursive: true });
  fs.writeFileSync(path.join(source.attachments, "receipt.pdf"), "pdf");
  await vision(destination.databaseFile, "Old");
  fs.mkdirSync(destination.attachments, { recursive: true });
  fs.writeFileSync(path.join(destination.attachments, "old.pdf"), "old");

  const result = await copyAppData(
    { from: APPS.vision, to: APPS.native, source, destination },
    { now: 0x1234, isRunning: notRunning },
  );

  assert.ok(result.schemaVersion > 0);
  assert.equal(
    result.previousDatabase,
    `${destination.database}.previous-00001234`,
  );
  assert.equal(
    compareDatabases(
      snapshot(source.databaseFile),
      snapshot(destination.databaseFile),
    ).differences.length,
    0,
  );
  assert.equal(
    fs.readFileSync(path.join(destination.attachments, "receipt.pdf"), "utf8"),
    "pdf",
  );
  assert.ok(
    fs.existsSync(
      path.join(`${destination.attachments}.previous-00001234`, "old.pdf"),
    ),
  );
  assert.ok(
    fs.existsSync(
      path.join(`${destination.database}.previous-00001234`, "vision.sqlite3"),
    ),
  );
  // The source is untouched.
  assert.equal(
    fs.readFileSync(path.join(source.attachments, "receipt.pdf"), "utf8"),
    "pdf",
  );
});

void test("copy refuses a running destination and an unfinished switch", async () => {
  const root = home();
  const source = dataPaths(APPS.vision, root);
  const destination = dataPaths(APPS.native, root);
  await vision(source.databaseFile);
  const plan = { from: APPS.vision, to: APPS.native, source, destination };

  await assert.rejects(
    copyAppData(plan, { isRunning: () => true }),
    /Vision Native is running/,
  );

  fs.mkdirSync(path.dirname(destination.state), { recursive: true });
  fs.writeFileSync(
    destination.state,
    JSON.stringify({ pendingDatabaseSwitch: { version: 2 } }),
  );
  await assert.rejects(
    copyAppData(plan, { isRunning: notRunning }),
    /unfinished pendingDatabaseSwitch/,
  );
  assert.equal(fs.existsSync(destination.database), false);
});

void test("a Demo copy removes the destination's reset request", async () => {
  const root = home();
  const source = dataPaths(APPS.visionDemo, root);
  const destination = dataPaths(APPS.nativeDemo, root);
  await vision(source.databaseFile);
  requestDemoReset(destination);
  assert.ok(fs.existsSync(destination.resetRequest));

  await copyAppData(
    { from: APPS.visionDemo, to: APPS.nativeDemo, source, destination },
    { isRunning: notRunning },
  );

  assert.equal(fs.existsSync(destination.resetRequest), false);
});

void test("the reset request is the format both runtimes read", () => {
  const paths = dataPaths(APPS.nativeDemo, home());
  requestDemoReset(paths, new Date("2026-12-06T00:00:00.000Z"));
  assert.deepEqual(JSON.parse(fs.readFileSync(paths.resetRequest, "utf8")), {
    version: 1,
    requestedAt: "2026-12-06T00:00:00.000Z",
  });
});

void test("compare reports tables, row keys and columns, never values", async () => {
  const root = home();
  const left = path.join(root, "left.sqlite3");
  const right = path.join(root, "right.sqlite3");
  await vision(left, "Secret Bank A");
  await vision(right, "Secret Bank B");
  const db = openDatabase(right, "writer");
  db.prepare(
    "INSERT INTO accounts (id, name, currency, type) VALUES (2, 'Other', 'EUR', 'checking')",
  ).run();
  db.exec("CREATE TABLE only_right (id INTEGER PRIMARY KEY)");
  db.close();
  const a = snapshot(left);
  const b = snapshot(right);

  const comparison = compareDatabases(a, b);
  const accounts = comparison.differences.find((d) => d.table === "accounts");
  assert.ok(accounts);
  // The two inserts also stamp their own times and derive import_identity from the name.
  assert.deepEqual(
    accounts.changed.map((c) => c.key),
    ["1"],
  );
  assert.ok(accounts.changed[0]?.columns.includes("name"));
  assert.deepEqual(accounts.missingLeft, ["2"]);
  assert.equal(
    comparison.differences.find((d) => d.table === "only_right")?.onlyIn,
    "right",
  );

  const text = formatComparison(comparison, "Vision", "Vision Native");
  assert.match(text, /accounts: 1 rows in Vision, 2 in Vision Native/);
  assert.match(text, /in columns: .*\bname\b/);
  assert.doesNotMatch(text, /Secret Bank/);

  assert.equal(compareDatabases(a, a).differences.length, 0);
  // Two databases migrated apart differ in the ledger's applied_at; a copy keeps it.
  assert.equal(
    compareDatabases(
      a,
      b,
      new Set(["accounts", "only_right", "vision_migrations"]),
    ).differences.length,
    0,
  );
});

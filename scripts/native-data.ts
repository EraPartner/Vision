#!/usr/bin/env bun
/**
 * Data parity between the TypeScript apps (Vision, Vision Demo) and the Swift apps
 * (Vision Native, Vision Native Demo). Every command is a dry run unless it gets --execute;
 * `compare` only reads.
 *
 *   copy-real [--execute]
 *       Copy Vision's database (a verified VACUUM INTO snapshot, safe while Vision runs) and
 *       attachments into Vision Native. Vision is only read. Vision Native must be quit; its
 *       current database and attachments are kept as `.previous-<hex>` generations.
 *   demo-sync --from seed|electron|native [--execute]
 *       Give Vision Demo and Vision Native Demo the same data: both restore their packaged
 *       synthetic seed on next launch (seed), or one Demo's data is copied into the other.
 *   demo-reset [--execute]
 *       Vision Native Demo restores its packaged synthetic seed on its next launch
 *       (`demo:reset-vision-native`, beside Electron's `demo:reset-native`).
 *   compare --real|--demo [--ignore <table>[,<table>…]]
 *       Snapshot both databases into a private temporary directory and compare them table by
 *       table and row by row. Prints table, column and row-key names only, never values.
 *
 * Runs on the Mac that has the apps installed. VISION_DATA_HOME overrides the home directory
 * (tests).
 */
import { spawnSync } from "node:child_process";
import fs from "node:fs";
import os from "node:os";
import path from "node:path";
import { DatabaseSync } from "node:sqlite";

import { snapshotDatabase } from "../apps/node-backend/scripts/db-file";

export interface AppData {
  /** The app's name in /Applications and its Application Support folder. */
  name: string;
  /** The runtime id under `native/`, where attachments live. */
  runtimeId: string;
  /** The Swift apps keep a seed marker and request file like the TypeScript Demo. */
  demo: boolean;
}

export const APPS = {
  vision: { name: "Vision", runtimeId: "vision", demo: false },
  visionDemo: { name: "Vision Demo", runtimeId: "vision_demo", demo: true },
  native: { name: "Vision Native", runtimeId: "vision_native", demo: false },
  nativeDemo: {
    name: "Vision Native Demo",
    runtimeId: "vision_native_demo",
    demo: true,
  },
} as const satisfies Record<string, AppData>;

export interface DataPaths {
  root: string;
  database: string;
  databaseFile: string;
  attachments: string;
  state: string;
  resetRequest: string;
}

export function dataPaths(app: AppData, home: string): DataPaths {
  const root = path.join(home, "Library", "Application Support", app.name);
  const database = path.join(root, "database");
  return {
    root,
    database,
    databaseFile: path.join(database, "vision.sqlite3"),
    attachments: path.join(root, "native", app.runtimeId, "attachments"),
    state: path.join(root, "native", app.runtimeId, "runtime-state.json"),
    resetRequest: path.join(root, "demo-reset-request.json"),
  };
}

/** The generation suffix both runtimes use: the time in milliseconds as hex, 8 digits. */
function generationSuffix(now: number): string {
  return (now % 0x1_0000_0000).toString(16).padStart(8, "0");
}

export function isAppRunning(app: AppData): boolean {
  const result = spawnSync(
    "pgrep",
    ["-f", `/${app.name}.app/Contents/MacOS/`],
    { encoding: "utf8" },
  );
  return result.status === 0;
}

/** A pending database or attachment switch: the app must start once to finish or roll it back. */
export function pendingSwitch(paths: DataPaths): string | undefined {
  for (const file of [
    paths.state,
    path.join(paths.root, "native", "runtime-state.json"),
  ]) {
    if (!fs.existsSync(file)) continue;
    const state: unknown = JSON.parse(fs.readFileSync(file, "utf8"));
    if (typeof state !== "object" || state === null) continue;
    for (const key of ["pendingDatabaseSwitch", "pendingAttachmentSwitch"]) {
      if (key in state && (state as Record<string, unknown>)[key]) return key;
    }
  }
  return undefined;
}

function schemaVersion(file: string): number {
  const db = new DatabaseSync(file, { readOnly: true });
  try {
    return (db.prepare("PRAGMA user_version").get() as { user_version: number })
      .user_version;
  } finally {
    db.close();
  }
}

export interface CopyPlan {
  from: AppData;
  to: AppData;
  source: DataPaths;
  destination: DataPaths;
}

export interface CopyResult {
  schemaVersion: number;
  previousDatabase: string | undefined;
  previousAttachments: string | undefined;
  attachmentsCopied: boolean;
}

/**
 * Copy one app's database and attachments into another's data folder. The destination must
 * not be running and must have no pending switch. The source is only read.
 */
export async function copyAppData(
  plan: CopyPlan,
  options: { now?: number; isRunning?: (app: AppData) => boolean } = {},
): Promise<CopyResult> {
  const { source, destination } = plan;
  const running = options.isRunning ?? isAppRunning;
  if (running(plan.to))
    throw new Error(`${plan.to.name} is running. Quit it first.`);
  if (!fs.existsSync(source.databaseFile)) {
    throw new Error(
      `${plan.from.name} has no database at ${source.databaseFile}.`,
    );
  }
  const pending = pendingSwitch(destination);
  if (pending) {
    throw new Error(
      `${plan.to.name} has an unfinished ${pending}. Open and quit it once, then retry.`,
    );
  }
  const suffix = generationSuffix(options.now ?? Date.now());
  fs.mkdirSync(destination.root, { recursive: true, mode: 0o700 });

  // The database: snapshot into a staging sibling, then swap it in with two renames.
  const staging = `${destination.database}.import-${suffix}`;
  fs.mkdirSync(staging, { mode: 0o700 });
  let version: number;
  try {
    await snapshotDatabase(
      source.databaseFile,
      path.join(staging, "vision.sqlite3"),
    );
    version = schemaVersion(path.join(staging, "vision.sqlite3"));
  } catch (error) {
    fs.rmSync(staging, { recursive: true, force: true });
    throw error;
  }
  let previousDatabase: string | undefined;
  if (fs.existsSync(destination.database)) {
    previousDatabase = `${destination.database}.previous-${suffix}`;
    fs.renameSync(destination.database, previousDatabase);
  }
  fs.renameSync(staging, destination.database);
  fs.chmodSync(destination.database, 0o700);

  // The attachments: the same, when the source has any.
  let previousAttachments: string | undefined;
  let attachmentsCopied = false;
  if (fs.existsSync(source.attachments)) {
    const stagingAttachments = `${destination.attachments}.import-${suffix}`;
    fs.mkdirSync(path.dirname(destination.attachments), {
      recursive: true,
      mode: 0o700,
    });
    fs.cpSync(source.attachments, stagingAttachments, {
      recursive: true,
      errorOnExist: true,
    });
    if (fs.existsSync(destination.attachments)) {
      previousAttachments = `${destination.attachments}.previous-${suffix}`;
      fs.renameSync(destination.attachments, previousAttachments);
    }
    fs.renameSync(stagingAttachments, destination.attachments);
    attachmentsCopied = true;
  }

  // A Demo would restore its seed over the copy on the next launch.
  if (plan.to.demo) fs.rmSync(destination.resetRequest, { force: true });
  return {
    schemaVersion: version,
    previousDatabase,
    previousAttachments,
    attachmentsCopied,
  };
}

/** `requestNativeDemoReset`: both runtimes restore their packaged seed on the next launch. */
export function requestDemoReset(
  paths: DataPaths,
  now: Date = new Date(),
): void {
  fs.mkdirSync(paths.root, { recursive: true, mode: 0o700 });
  const temporary = `${paths.resetRequest}.tmp-${process.pid}-${now.getTime()}`;
  fs.writeFileSync(
    temporary,
    `${JSON.stringify({ version: 1, requestedAt: now.toISOString() })}\n`,
    {
      mode: 0o600,
    },
  );
  fs.renameSync(temporary, paths.resetRequest);
}

/** The `logicalSha256` of an installed app's packaged Demo seed, when it has one. */
export function packagedSeedHash(
  app: AppData,
  applications = "/Applications",
): string | undefined {
  const manifest = path.join(
    applications,
    `${app.name}.app`,
    "Contents",
    "Resources",
    "demo-seed",
    "manifest.json",
  );
  if (!fs.existsSync(manifest)) return undefined;
  const parsed: unknown = JSON.parse(fs.readFileSync(manifest, "utf8"));
  if (
    typeof parsed === "object" &&
    parsed !== null &&
    "logicalSha256" in parsed
  ) {
    const hash = parsed.logicalSha256;
    if (typeof hash === "string") return hash;
  }
  return undefined;
}

// MARK: - Compare

export interface TableDifference {
  table: string;
  /** Only in one database. */
  onlyIn?: "left" | "right";
  columnsOnlyLeft: string[];
  columnsOnlyRight: string[];
  rowsLeft: number;
  rowsRight: number;
  /** Row keys (primary key or rowid) only in one side, or present in both with other values. */
  missingRight: string[];
  missingLeft: string[];
  changed: { key: string; columns: string[] }[];
}

export interface Comparison {
  tables: number;
  identical: number;
  differences: TableDifference[];
}

function tables(db: DatabaseSync): string[] {
  return (
    db
      .prepare(
        "SELECT name FROM sqlite_schema WHERE type = 'table' AND name NOT LIKE 'sqlite_%' ORDER BY name",
      )
      .all() as { name: string }[]
  ).map((row) => row.name);
}

function quote(identifier: string): string {
  return `"${identifier.replaceAll('"', '""')}"`;
}

interface TableShape {
  columns: string[];
  key: string[];
}

function shape(db: DatabaseSync, table: string): TableShape {
  const info = db.prepare(`PRAGMA table_info(${quote(table)})`).all() as {
    name: string;
    pk: number;
  }[];
  const key = info
    .filter((column) => column.pk > 0)
    .sort((a, b) => a.pk - b.pk)
    .map((column) => column.name);
  return { columns: info.map((column) => column.name), key };
}

/** Each row's key and a typed rendering of every shared column (`typeof` plus exact text). */
function rowsByKey(
  db: DatabaseSync,
  table: string,
  key: string[],
  columns: string[],
): Map<string, string[]> {
  const keyExpression =
    key.length > 0
      ? key.map((k) => `quote(${quote(k)})`).join(" || ',' || ")
      : "rowid";
  const cells = columns
    .map((c, i) => `typeof(${quote(c)}) || ':' || quote(${quote(c)}) AS c${i}`)
    .join(", ");
  const rows = db
    .prepare(
      `SELECT ${keyExpression} AS __key${cells ? `, ${cells}` : ""} FROM ${quote(table)}`,
    )
    .all() as Record<string, unknown>[];
  const byKey = new Map<string, string[]>();
  for (const row of rows)
    byKey.set(
      String(row.__key),
      columns.map((_, i) => String(row[`c${i}`])),
    );
  return byKey;
}

const LISTED = 20;

/** Compare two database files, read-only. */
export function compareDatabases(
  left: string,
  right: string,
  ignore: ReadonlySet<string> = new Set(),
): Comparison {
  const a = new DatabaseSync(left, { readOnly: true });
  const b = new DatabaseSync(right, { readOnly: true });
  try {
    const leftTables = tables(a).filter((t) => !ignore.has(t));
    const rightTables = new Set(tables(b).filter((t) => !ignore.has(t)));
    const all = [...new Set([...leftTables, ...rightTables])].sort();
    const differences: TableDifference[] = [];
    for (const table of all) {
      const inLeft = leftTables.includes(table);
      const inRight = rightTables.has(table);
      if (!inLeft || !inRight) {
        differences.push({
          table,
          onlyIn: inLeft ? "left" : "right",
          columnsOnlyLeft: [],
          columnsOnlyRight: [],
          rowsLeft: 0,
          rowsRight: 0,
          missingLeft: [],
          missingRight: [],
          changed: [],
        });
        continue;
      }
      const sa = shape(a, table);
      const sb = shape(b, table);
      const shared = sa.columns.filter((c) => sb.columns.includes(c));
      const key = sa.key.join() === sb.key.join() ? sa.key : [];
      const ra = rowsByKey(a, table, key, shared);
      const rb = rowsByKey(b, table, key, shared);
      const difference: TableDifference = {
        table,
        columnsOnlyLeft: sa.columns.filter((c) => !sb.columns.includes(c)),
        columnsOnlyRight: sb.columns.filter((c) => !sa.columns.includes(c)),
        rowsLeft: ra.size,
        rowsRight: rb.size,
        missingRight: [],
        missingLeft: [],
        changed: [],
      };
      for (const [rowKey, cells] of ra) {
        const other = rb.get(rowKey);
        if (!other) {
          difference.missingRight.push(rowKey);
          continue;
        }
        const columns = shared.filter((_, i) => cells[i] !== other[i]);
        if (columns.length > 0)
          difference.changed.push({ key: rowKey, columns });
      }
      for (const rowKey of rb.keys())
        if (!ra.has(rowKey)) difference.missingLeft.push(rowKey);
      const same =
        difference.columnsOnlyLeft.length === 0 &&
        difference.columnsOnlyRight.length === 0 &&
        difference.missingLeft.length === 0 &&
        difference.missingRight.length === 0 &&
        difference.changed.length === 0;
      if (!same) differences.push(difference);
    }
    return {
      tables: all.length,
      identical: all.length - differences.length,
      differences,
    };
  } finally {
    a.close();
    b.close();
  }
}

/** The report: names, counts and row keys only. */
export function formatComparison(
  comparison: Comparison,
  leftName: string,
  rightName: string,
): string {
  const lines = [
    `${comparison.tables} tables: ${comparison.identical} identical, ${comparison.differences.length} different.`,
  ];
  const list = (keys: string[]) =>
    keys.slice(0, LISTED).join(" ") +
    (keys.length > LISTED ? ` … (+${keys.length - LISTED})` : "");
  for (const d of comparison.differences) {
    if (d.onlyIn) {
      lines.push(
        `- ${d.table}: only in ${d.onlyIn === "left" ? leftName : rightName}`,
      );
      continue;
    }
    lines.push(
      `- ${d.table}: ${d.rowsLeft} rows in ${leftName}, ${d.rowsRight} in ${rightName}`,
    );
    if (d.columnsOnlyLeft.length > 0)
      lines.push(
        `    columns only in ${leftName}: ${d.columnsOnlyLeft.join(", ")}`,
      );
    if (d.columnsOnlyRight.length > 0)
      lines.push(
        `    columns only in ${rightName}: ${d.columnsOnlyRight.join(", ")}`,
      );
    if (d.missingRight.length > 0)
      lines.push(
        `    rows only in ${leftName} (${d.missingRight.length}): ${list(d.missingRight)}`,
      );
    if (d.missingLeft.length > 0)
      lines.push(
        `    rows only in ${rightName} (${d.missingLeft.length}): ${list(d.missingLeft)}`,
      );
    if (d.changed.length > 0) {
      const columns = [...new Set(d.changed.flatMap((c) => c.columns))].sort();
      lines.push(
        `    rows that differ (${d.changed.length}): ${list(d.changed.map((c) => c.key))}`,
      );
      lines.push(`    in columns: ${columns.join(", ")}`);
    }
  }
  return lines.join("\n");
}

/** Snapshot both live databases into a private temporary directory, compare, remove it. */
export async function compareApps(
  left: DataPaths,
  right: DataPaths,
  ignore: ReadonlySet<string>,
): Promise<Comparison> {
  const directory = fs.mkdtempSync(path.join(os.tmpdir(), "vision-compare-"));
  fs.chmodSync(directory, 0o700);
  try {
    const a = path.join(directory, "left.sqlite3");
    const b = path.join(directory, "right.sqlite3");
    await snapshotDatabase(left.databaseFile, a);
    await snapshotDatabase(right.databaseFile, b);
    return compareDatabases(a, b, ignore);
  } finally {
    fs.rmSync(directory, { recursive: true, force: true });
  }
}

// MARK: - CLI

function usage(): never {
  throw new Error(
    "usage: native-data.ts copy-real [--execute] | demo-reset [--execute] | demo-sync --from seed|electron|native [--execute] | compare --real|--demo [--ignore <tables>]",
  );
}

async function main(argv: string[]): Promise<number> {
  const home = process.env.VISION_DATA_HOME || os.homedir();
  const [command, ...rest] = argv;
  const execute = rest.includes("--execute");
  const option = (name: string) => {
    const index = rest.indexOf(name);
    return index >= 0 ? rest[index + 1] : undefined;
  };

  if (command === "copy-real") {
    const plan = {
      from: APPS.vision,
      to: APPS.native,
      source: dataPaths(APPS.vision, home),
      destination: dataPaths(APPS.native, home),
    };
    console.log(`Copy ${plan.source.root}\n  -> ${plan.destination.root}`);
    if (!execute) {
      console.log(
        "Dry run. Add --execute to copy. Vision is only read; Vision Native's current data is kept.",
      );
      return 0;
    }
    const result = await copyAppData(plan);
    report(result, plan.to);
    return 0;
  }

  if (command === "demo-reset") {
    if (!execute) {
      console.log(
        "Dry run. Add --execute to make Vision Native Demo restore its seed on next launch.",
      );
      return 0;
    }
    requestDemoReset(dataPaths(APPS.nativeDemo, home));
    console.log(
      "Requested. Quit and reopen Vision Native Demo to restore the canonical synthetic dataset.",
    );
    return 0;
  }

  if (command === "demo-sync") {
    const from = option("--from");
    const electron = dataPaths(APPS.visionDemo, home);
    const native = dataPaths(APPS.nativeDemo, home);
    if (from === "seed") {
      const a = packagedSeedHash(APPS.visionDemo);
      const b = packagedSeedHash(APPS.nativeDemo);
      if (a && b && a !== b) {
        console.log(
          "WARNING: the two installed apps package different seeds; rebuild both from one commit.",
        );
      }
      if (!execute) {
        console.log(
          "Dry run. Add --execute to make both Demos restore their seed on next launch.",
        );
        return 0;
      }
      requestDemoReset(electron);
      requestDemoReset(native);
      console.log(
        "Requested. Quit and reopen Vision Demo and Vision Native Demo.",
      );
      return 0;
    }
    if (from !== "electron" && from !== "native") usage();
    const plan =
      from === "electron"
        ? {
            from: APPS.visionDemo,
            to: APPS.nativeDemo,
            source: electron,
            destination: native,
          }
        : {
            from: APPS.nativeDemo,
            to: APPS.visionDemo,
            source: native,
            destination: electron,
          };
    console.log(`Copy ${plan.source.root}\n  -> ${plan.destination.root}`);
    if (!execute) {
      console.log("Dry run. Add --execute to copy.");
      return 0;
    }
    report(await copyAppData(plan), plan.to);
    return 0;
  }

  if (command === "compare") {
    const real = rest.includes("--real");
    const demo = rest.includes("--demo");
    if (real === demo) usage();
    const ignore = new Set(
      (option("--ignore") ?? "").split(",").filter(Boolean),
    );
    const [left, right] = real
      ? [APPS.vision, APPS.native]
      : [APPS.visionDemo, APPS.nativeDemo];
    const comparison = await compareApps(
      dataPaths(left, home),
      dataPaths(right, home),
      ignore,
    );
    console.log(formatComparison(comparison, left.name, right.name));
    return comparison.differences.length === 0 ? 0 : 2;
  }

  usage();
}

function report(result: CopyResult, to: AppData): void {
  console.log(`Copied (schema version ${result.schemaVersion}).`);
  if (result.previousDatabase)
    console.log(`  previous database kept at ${result.previousDatabase}`);
  if (result.previousAttachments)
    console.log(`  previous attachments kept at ${result.previousAttachments}`);
  if (!result.attachmentsCopied)
    console.log("  the source has no attachments folder");
  console.log(
    `Open ${to.name}: it applies any pending migration (after a verified copy) on launch.`,
  );
}

if (import.meta.main) {
  main(process.argv.slice(2)).then(
    (code) => process.exit(code),
    (error: unknown) => {
      console.error(error instanceof Error ? error.message : String(error));
      process.exit(1);
    },
  );
}

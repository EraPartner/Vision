import crypto from "node:crypto";
import fs from "node:fs";
import os from "node:os";
import path from "node:path";
import { spawnSync } from "node:child_process";

import { appRoot } from "../paths";
import {
  PACKAGED_ANALYSIS_SANDBOX,
  PACKAGED_DATABASE_TOOL,
} from "../runtime/native";
import { replaceGeneratedDirectory } from "./replace-generated-directory";

export interface ManifestEntry {
  path: string;
  bytes: number;
  sha256: string;
}

const electronRoot = appRoot;
const repoRoot = path.resolve(electronRoot, "..", "..");
const defaultOutputRoot = path.join(electronRoot, "native-runtime");
const frontendRoot = process.env.VISION_FRONTEND_DIST
  ? path.resolve(process.env.VISION_FRONTEND_DIST)
  : path.join(repoRoot, "dist");

export function assertSafeNativeDestination(candidate: string): string {
  const destination = path.resolve(candidate);
  if (
    path.basename(destination) !== "native-runtime" ||
    path.dirname(destination) === destination
  ) {
    throw new Error("Native runtime destination must end in native-runtime");
  }
  return destination;
}

function replaceOutputContents(stagingRoot: string, outputRoot: string): void {
  const replacement = replaceGeneratedDirectory(stagingRoot, outputRoot);
  if (replacement.retainedPrevious) {
    console.warn(
      `Previous generated native runtime retained at ${replacement.retainedPrevious}`,
    );
  }
}

function findExecutable(
  candidates: readonly (string | undefined)[],
): string | undefined {
  return candidates.find((candidate): candidate is string => {
    if (!candidate) return false;
    try {
      fs.accessSync(candidate, fs.constants.X_OK);
      return true;
    } catch {
      return false;
    }
  });
}

export function signCompiledBackend(binary: string): void {
  if (process.platform !== "darwin") return;
  const sign = spawnSync(
    "/usr/bin/codesign",
    ["--force", "--sign", "-", binary],
    { encoding: "utf8" },
  );
  if (sign.error) throw sign.error;
  if (sign.status !== 0) {
    throw new Error(
      `Native backend signing failed: ${(sign.stderr || "").trim()}`,
    );
  }
  const verify = spawnSync(
    "/usr/bin/codesign",
    ["--verify", "--strict", binary],
    { encoding: "utf8" },
  );
  if (verify.error) throw verify.error;
  if (verify.status !== 0) {
    throw new Error(
      `Native backend signature verification failed: ${(verify.stderr || "").trim()}`,
    );
  }
}

// Bun writes `.<hash>-00000000.bun-build` scratch executables into its
// working directory and renames them to --outfile only on success. The
// working directory stays the repository root because Bun names the bundled
// modules relative to it, so remove the scratch files this run created.
const bunScratchFile = /^\.[0-9a-f]+-[0-9]+\.bun-build$/;

function bunScratchFiles(directory: string): Set<string> {
  return new Set(
    fs.readdirSync(directory).filter((name) => bunScratchFile.test(name)),
  );
}

export function compileBackend(
  bun: string,
  entry: string,
  outfile: string,
  cwd: string = repoRoot,
): void {
  const existingScratch = bunScratchFiles(cwd);
  try {
    const compile = spawnSync(
      bun,
      [
        "build",
        "--compile",
        // Precompiled bytecode skips parsing ~1,500 bundled modules on every
        // launch: the backend answers /health ~0.35 s sooner.
        "--bytecode",
        entry,
        "--outfile",
        outfile,
      ],
      { cwd, stdio: "inherit" },
    );
    if (compile.error) throw compile.error;
    if (compile.status !== 0)
      throw new Error(`Native backend compilation exited ${compile.status}`);
  } finally {
    for (const name of bunScratchFiles(cwd)) {
      if (!existingScratch.has(name))
        fs.rmSync(path.join(cwd, name), { force: true });
    }
  }
}

/**
 * Bundle a backend tool for Bun. The packaged backend executable runs it as
 * Bun (BUN_BE_BUN=1), so the tool uses the same Bun and SQLite as the backend
 * itself: `scripts/db-file.ts` for backups, restore verification and Demo
 * seeding, and `src/services/analysisSandbox.ts` for custom analysis SQL,
 * which the backend runs as a child process it can kill (ADR-263).
 */
export function bundleBunTool(
  bun: string,
  entry: string,
  outfile: string,
  cwd: string = repoRoot,
): void {
  const bundle = spawnSync(
    bun,
    ["build", "--target=bun", entry, "--outfile", outfile],
    { cwd, stdio: "inherit" },
  );
  if (bundle.error) throw bundle.error;
  if (bundle.status !== 0)
    throw new Error(`Bun tool bundling exited ${bundle.status}`);
  if (!fs.existsSync(outfile))
    throw new Error("Bun tool bundling produced no output");
}

/**
 * Build the Apple Foundation Models helper. FoundationModels needs the macOS 26
 * SDK (Xcode 26); the helper only runs on macOS 26, and the backend treats a
 * helper that cannot start as "Apple model unavailable".
 */
export function compileAppleAiHelper(source: string, outfile: string): void {
  const compile = spawnSync(
    "/usr/bin/xcrun",
    [
      "swiftc",
      "-O",
      "-parse-as-library",
      "-target",
      "arm64-apple-macos26.0",
      source,
      "-o",
      outfile,
    ],
    { stdio: "inherit" },
  );
  if (compile.error) throw compile.error;
  if (compile.status !== 0)
    throw new Error(`Apple AI helper compilation exited ${compile.status}`);
}

function copyTree(source: string, destination: string): void {
  fs.cpSync(source, destination, {
    recursive: true,
    filter: (entry) => {
      const name = path.basename(entry);
      return name !== ".DS_Store";
    },
  });
}

function hashFile(filePath: string): string {
  return crypto
    .createHash("sha256")
    .update(fs.readFileSync(filePath))
    .digest("hex");
}

export function manifestEntries(root: string): ManifestEntry[] {
  const entries: ManifestEntry[] = [];
  function visit(current: string): void {
    const children = fs.readdirSync(current, { withFileTypes: true });
    children.sort((a, b) => a.name.localeCompare(b.name));
    for (const child of children) {
      const absolute = path.join(current, child.name);
      if (child.isDirectory()) visit(absolute);
      else if (child.isFile()) {
        entries.push({
          path: path.relative(root, absolute).split(path.sep).join("/"),
          bytes: fs.statSync(absolute).size,
          sha256: hashFile(absolute),
        });
      } else {
        throw new Error(
          `Native runtime payload contains an unsupported entry: ${path.relative(root, absolute)}`,
        );
      }
    }
  }
  visit(root);
  return entries;
}

function readPackageVersion(): string | undefined {
  const packageJson: unknown = JSON.parse(
    fs.readFileSync(path.join(electronRoot, "package.json"), "utf8"),
  );
  if (
    typeof packageJson === "object" &&
    packageJson !== null &&
    "version" in packageJson &&
    typeof packageJson.version === "string"
  )
    return packageJson.version;
  return undefined;
}

/**
 * Which app the payload is for. `electron` (the default) is Electron's: the
 * compiled TypeScript backend, its Bun tools and the frontend build. `swift`
 * is the Swift app's (ADR-272): it runs the backend, the migration runner, the
 * database-file operations and the analysis sandbox in its own process and
 * draws its own screens, so it ships only the migrations and the Apple
 * Foundation Models helper, and no Bun.
 */
export type NativePayloadKind = "electron" | "swift";

export function parsePayloadKind(value: string | undefined): NativePayloadKind {
  if (value === undefined || value === "" || value === "electron")
    return "electron";
  if (value === "swift") return "swift";
  throw new Error(
    `VISION_NATIVE_PAYLOAD_KIND must be electron or swift (got: ${value})`,
  );
}

export interface RunOptions {
  kind?: NativePayloadKind;
  destination?: string;
}

export function run({
  kind = parsePayloadKind(process.env.VISION_NATIVE_PAYLOAD_KIND),
  destination = process.env.VISION_NATIVE_RUNTIME_DESTINATION ||
    defaultOutputRoot,
}: RunOptions = {}): void {
  const outputRoot = assertSafeNativeDestination(destination);
  const withBun = kind === "electron";
  const frontendIndex = path.join(frontendRoot, "index.html");
  if (withBun && !fs.existsSync(frontendIndex)) {
    throw new Error(
      "Production frontend is missing. Run `bun run build` before preparing the native runtime or set VISION_FRONTEND_DIST to a verified build directory.",
    );
  }
  const bun = withBun
    ? findExecutable([
        process.env.VISION_BUN_BIN,
        "/opt/homebrew/bin/bun",
        "/usr/local/bin/bun",
      ])
    : undefined;
  if (withBun && !bun)
    throw new Error("Bun is required to compile the native backend payload");

  const stagingRoot = fs.mkdtempSync(
    path.join(os.tmpdir(), "vision-native-runtime-"),
  );

  try {
    if (bun) {
      compileBackend(
        bun,
        path.join(repoRoot, "apps", "node-backend", "src", "main.ts"),
        path.join(stagingRoot, "vision-backend"),
      );
      fs.chmodSync(path.join(stagingRoot, "vision-backend"), 0o755);
      signCompiledBackend(path.join(stagingRoot, "vision-backend"));
    }
    if (process.platform === "darwin") {
      compileAppleAiHelper(
        path.join(electronRoot, "apple-ai", "main.swift"),
        path.join(stagingRoot, "vision-apple-ai"),
      );
      signCompiledBackend(path.join(stagingRoot, "vision-apple-ai"));
    }

    if (bun) {
      for (const [packaged, source] of [
        [PACKAGED_DATABASE_TOOL, "scripts/db-file.ts"],
        [PACKAGED_ANALYSIS_SANDBOX, "src/services/analysisSandbox.ts"],
      ] as const) {
        const outfile = path.join(stagingRoot, ...packaged.split("/"));
        fs.mkdirSync(path.dirname(outfile), { recursive: true });
        bundleBunTool(
          bun,
          path.join(repoRoot, "apps", "node-backend", ...source.split("/")),
          outfile,
        );
      }
      copyTree(frontendRoot, path.join(stagingRoot, "dist"));
    }
    // The backend applies db/migrations in-process to the SQLite database
    // (ADR-263): the compiled backend and its database tool, or the Swift app.
    copyTree(path.join(repoRoot, "db"), path.join(stagingRoot, "db"));

    const appVersion = readPackageVersion();
    const entries = manifestEntries(stagingRoot);
    const manifest = {
      version: 1,
      appVersion,
      platform: process.platform,
      architecture: process.arch,
      entries,
    };
    fs.writeFileSync(
      path.join(stagingRoot, "manifest.json"),
      `${JSON.stringify(manifest, null, 2)}\n`,
      { mode: 0o644 },
    );
    replaceOutputContents(stagingRoot, outputRoot);
    console.log(
      `Prepared ${kind} native runtime ${appVersion}: ${entries.length} files`,
    );
  } catch (error) {
    try {
      fs.rmSync(stagingRoot, { recursive: true, force: true });
    } catch {
      console.warn(`Incomplete native payload retained at ${stagingRoot}`);
    }
    throw error;
  } finally {
    fs.rmSync(stagingRoot, { recursive: true, force: true });
  }
}

if (require.main === module) run();

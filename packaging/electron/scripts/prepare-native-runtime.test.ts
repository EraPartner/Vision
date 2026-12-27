import assert from "node:assert/strict";
import fs from "node:fs";
import os from "node:os";
import path from "node:path";
import test from "node:test";

import { appRoot } from "../paths";
import { PACKAGED_ANALYSIS_SANDBOX } from "../runtime/native";
import {
  assertSafeNativeDestination,
  bundleBunTool,
  compileBackend,
  manifestEntries,
  parsePayloadKind,
  run,
  signCompiledBackend,
} from "./prepare-native-runtime";

const repoRoot = path.resolve(appRoot, "..", "..");

void test("native payload replacement is restricted to a native-runtime directory", () => {
  assert.equal(
    assertSafeNativeDestination("/private/tmp/vision-build/native-runtime"),
    path.resolve("/private/tmp/vision-build/native-runtime"),
  );
  assert.throws(
    () => assertSafeNativeDestination("/private/tmp/vision-build"),
    /must end in native-runtime/,
  );
  assert.throws(
    () => assertSafeNativeDestination("/"),
    /must end in native-runtime/,
  );
});

void test("native payload manifests reject symbolic links", async () => {
  const root = await fs.promises.mkdtemp(
    path.join(os.tmpdir(), "vision-manifest-links-"),
  );
  try {
    const target = path.join(root, "target.txt");
    await fs.promises.writeFile(target, "payload");
    await fs.promises.symlink(target, path.join(root, "link.txt"));
    assert.throws(() => manifestEntries(root), /unsupported entry/);
  } finally {
    await fs.promises.rm(root, { recursive: true, force: true });
  }
});

void test(
  "compiled backend is re-signed after Bun embeds the application",
  { skip: process.platform !== "darwin" },
  () => {
    const root = fs.mkdtempSync(path.join(os.tmpdir(), "vision-sign-test-"));
    const binary = path.join(root, "vision-backend");
    try {
      fs.copyFileSync(process.execPath, binary);
      fs.chmodSync(binary, 0o755);
      assert.doesNotThrow(() => signCompiledBackend(binary));
    } finally {
      fs.rmSync(root, { recursive: true, force: true });
    }
  },
);

for (const exitCode of [0, 1]) {
  void test(`backend compile removes Bun scratch files it created (exit ${exitCode})`, () => {
    const root = fs.mkdtempSync(path.join(os.tmpdir(), "vision-compile-test-"));
    try {
      const earlier = ".1111111111111111-00000000.bun-build";
      fs.writeFileSync(path.join(root, earlier), "");
      // Stands in for `bun build --compile`: leaves a scratch file in its
      // working directory, as Bun does when a compile does not finish.
      const fakeBun = path.join(root, "fake-bun");
      fs.writeFileSync(
        fakeBun,
        `#!/bin/sh\ntouch .2222222222222222-00000000.bun-build\nexit ${exitCode}\n`,
        { mode: 0o755 },
      );
      const compile = () =>
        compileBackend(fakeBun, "main.ts", path.join(root, "out"), root);
      if (exitCode === 0) compile();
      else assert.throws(compile, /compilation exited 1/);
      assert.deepEqual(
        fs.readdirSync(root).filter((name) => name.endsWith(".bun-build")),
        [earlier],
      );
    } finally {
      fs.rmSync(root, { recursive: true, force: true });
    }
  });
}

void test("the backend and the packaging name the same analysis sandbox path", () => {
  const executor = fs.readFileSync(
    path.join(repoRoot, "apps", "node-backend", "src", "services", "analysisExecutor.ts"),
    "utf8",
  );
  assert.ok(
    executor.includes(`PACKAGED_ANALYSIS_SANDBOX = "${PACKAGED_ANALYSIS_SANDBOX}"`),
    "analysisExecutor.ts must start the sandbox the payload ships",
  );
  assert.ok(fs.statSync(path.join(repoRoot, "apps", "node-backend", "src", "services", "analysisSandbox.ts")).isFile());
});

void test("the database tool is bundled for Bun at the packaged path", () => {
  const root = fs.mkdtempSync(path.join(os.tmpdir(), "vision-db-tool-test-"));
  try {
    // Stands in for `bun build`: records its arguments and writes --outfile.
    const fakeBun = path.join(root, "fake-bun");
    fs.writeFileSync(
      fakeBun,
      `#!/bin/sh\nprintf '%s\\n' "$@" > args.txt\nwhile [ "$#" -gt 0 ]; do\n  if [ "$1" = "--outfile" ]; then echo bundled > "$2"; fi\n  shift\ndone\n`,
      { mode: 0o755 },
    );
    const outfile = path.join(root, "tools", "db-file.js");
    fs.mkdirSync(path.dirname(outfile));
    bundleBunTool(fakeBun, "apps/node-backend/scripts/db-file.ts", outfile, root);
    assert.equal(fs.readFileSync(outfile, "utf8"), "bundled\n");
    assert.deepEqual(
      fs.readFileSync(path.join(root, "args.txt"), "utf8").trim().split("\n"),
      ["build", "--target=bun", "apps/node-backend/scripts/db-file.ts", "--outfile", outfile],
    );
  } finally {
    fs.rmSync(root, { recursive: true, force: true });
  }
});

void test("database tool bundling fails when Bun fails or writes nothing", () => {
  const root = fs.mkdtempSync(path.join(os.tmpdir(), "vision-db-tool-test-"));
  try {
    const failing = path.join(root, "failing-bun");
    fs.writeFileSync(failing, "#!/bin/sh\nexit 3\n", { mode: 0o755 });
    const silent = path.join(root, "silent-bun");
    fs.writeFileSync(silent, "#!/bin/sh\nexit 0\n", { mode: 0o755 });
    const outfile = path.join(root, "db-file.js");
    assert.throws(
      () => bundleBunTool(failing, "db-file.ts", outfile, root),
      /bundling exited 3/,
    );
    assert.throws(
      () => bundleBunTool(silent, "db-file.ts", outfile, root),
      /produced no output/,
    );
  } finally {
    fs.rmSync(root, { recursive: true, force: true });
  }
});

void test("the payload kind is electron unless swift is asked for", () => {
  assert.equal(parsePayloadKind(undefined), "electron");
  assert.equal(parsePayloadKind(""), "electron");
  assert.equal(parsePayloadKind("electron"), "electron");
  assert.equal(parsePayloadKind("swift"), "swift");
  assert.throws(() => parsePayloadKind("bun"), /electron or swift/);
});

void test(
  "the Swift app's payload ships the migrations and no Bun, backend, tools or frontend",
  // The macOS build also compiles the Apple Foundation Models helper with Xcode 26.
  { skip: process.platform === "darwin" },
  () => {
    const root = fs.mkdtempSync(path.join(os.tmpdir(), "vision-swift-payload-"));
    const previousBun = process.env.VISION_BUN_BIN;
    const previousFrontend = process.env.VISION_FRONTEND_DIST;
    try {
      // Neither Bun nor a frontend build is needed: both point at nothing.
      process.env.VISION_BUN_BIN = path.join(root, "no-bun");
      process.env.VISION_FRONTEND_DIST = path.join(root, "no-dist");
      const destination = path.join(root, "native-runtime");
      run({ kind: "swift", destination });
      const manifest: unknown = JSON.parse(
        fs.readFileSync(path.join(destination, "manifest.json"), "utf8"),
      );
      assert.ok(typeof manifest === "object" && manifest !== null && "entries" in manifest);
      const entries = manifest.entries;
      assert.ok(Array.isArray(entries));
      const paths = entries.map((entry: { path: string }) => entry.path);
      assert.ok(paths.includes("db/migrations/0001_baseline.sql"));
      assert.deepEqual(
        paths.filter((entry: string) => !entry.startsWith("db/")),
        [],
      );
      assert.deepEqual(manifestEntries(destination).filter((e) => e.path !== "manifest.json"), entries);
    } finally {
      if (previousBun === undefined) delete process.env.VISION_BUN_BIN;
      else process.env.VISION_BUN_BIN = previousBun;
      if (previousFrontend === undefined) delete process.env.VISION_FRONTEND_DIST;
      else process.env.VISION_FRONTEND_DIST = previousFrontend;
      fs.rmSync(root, { recursive: true, force: true });
    }
  },
);

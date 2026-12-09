---
title: "ADR-280: The Swift app and its flows use no JavaScript or TypeScript"
type: adr
status: accepted
date: 2026-12-09
tags: [adr, architecture, swift, native-app, packaging, demo, parity, tooling, adr-272]
description: "Accepted on 2026-12-09. Building, running, testing and maintaining the Swift app needs no Bun, Node, JavaScript or TypeScript. install-native.sh stages the runtime payload with shell tools; the Demo generates its synthetic seed in-process; the Swift files the code generators wrote become hand-maintained sources of truth and the generators are deleted; the recorded parity corpora are frozen and their TypeScript recorders deleted; the Swift lint and the data copy and compare tools are Swift executables in apps/native/Tools. Supersedes the parity-reference clause of ADR-272 decision 7 and its decision 4 Demo-seed sentence."
aliases: [adr-280, no javascript in native, swift-only flows]
related_code:
  [
    "install-native.sh",
    "apps/native/project.yml",
    "apps/native/Tools/Package.swift",
    "apps/native/Sources/VisionNativeCore/Runtime/NativeDemo.swift",
    "apps/native/parity/",
    ".github/workflows/ci.yml",
  ]
---

# ADR-280: The Swift app and its flows use no JavaScript or TypeScript

## Status

Accepted on 2026-12-09 by the owner, who asked that every remaining use of JavaScript or
TypeScript in the Swift app and its flows be removed, and chose each option below. It
supersedes two parts of [[docs/adr/272-swift-app-drops-bun|ADR-272]]: the sentence of decision 4
that builds the Demo seed with the TypeScript database tool, and the clause of decision 7 that
keeps the TypeScript backend as the parity reference. ADR-272 stays accepted otherwise.

## Date

2026-12-09

## Context

After ADR-272 the shipped Swift app ran no JavaScript, but its flows still did:

- `install-native.sh` ran `bun install`, a Vite frontend build, `bun build.ts` and the Electron
  `prepare-native-runtime` script, only to copy `db/` and build the Apple AI helper. It then
  built a temporary Electron payload to run the TypeScript Demo seed generator
  (`packaging/electron/demo-db/generate.mts`).
- Six Bun generators (`scripts/native-*.ts`) wrote the OpenAPI models and fixtures, design
  tokens, string tables, sidebar registry and Belgian tax tables from TypeScript, CSS, YAML and
  JSON sources.
- Three Bun recorders ran the TypeScript backend to record the parity corpora in
  `apps/native/parity/`.
- The Swift ban-list lint and the Vision ↔ Vision Native data tools were Bun scripts, run by the
  pre-commit hook, CI and `install-native.sh`.

The TypeScript backend and Electron are deprecated (ADR-272 decision 7), so these dependencies
tie the product to code that is being retired.

## Decision

1. **Payload.** `install-native.sh` stages the runtime payload with shell tools: it copies
   `db/`, compiles and ad-hoc signs `vision-apple-ai` with `xcrun swiftc`, and writes the
   version 1 `manifest.json` (path, size and SHA-256 per file, byte-ordered) that
   `RuntimePayload.swift` verifies. The build needs Xcode and XcodeGen only. The broken
   `--measure` option, whose smoke script and retained web mode no longer exist, is removed.
2. **Demo seed.** The Demo seed generator is ported to Swift (`DemoSeedGenerator.swift`; its
   SQL was byte-identical to `generate.mts` for every reference date compared) and runs
   in-process when the Demo first launches or is reset, dated from that UTC day. No seed is
   bundled. `prepare` writes the SQL to a private staging directory, creates the database at the
   packaged migration head with the in-process database tool, checks its schema and its row
   counts against the generator's summary, and activates it through the existing generation
   switch, verification and rollback. The applied seed is recorded as `generatorVersion`,
   `schemaVersion` and `referenceDate`. The Demo is kept while the generator version and the
   migration head are unchanged, so it is not reseeded daily. A new migration head or generator
   version, or a reset request, generates a fresh seed; a marker from a bundled seed reseeds once.
   This replaces, for the Swift app, the packaged seed of
   [[docs/adr/114-native-deterministic-demo-runtime|ADR-114]]; Electron's Demo is unchanged.
3. **Generators.** The generators are deleted. The Swift files they wrote are now
   hand-maintained sources of truth, marked as such in their headers:
   `OpenAPIModels/Operations/Identifiers.swift` and the decode fixtures, `DesignTokens.swift`,
   `NativeTextKey.swift`, `NavigationRegistry.swift`, `BelgianTaxTables.generated.swift` and
   `Resources/Strings/<language>.json`. The allow-lists `openapi-operations.txt` and
   `i18n-keys.txt` are deleted; `CatalogStringsTests` now checks the catalog itself (same keys
   in every language, every key the registries use present). The web app's values may diverge
   from the Swift app's from now on; changes to tax tables, strings or tokens are made in Swift.
4. **Parity.** The recorded corpora in `apps/native/parity/` and `parity/migrations/` are frozen
   test fixtures. The recorders (`native-parity.ts`, `native-plan-parity.ts`,
   `native-migration-fixtures.ts`) are deleted. A deliberate behaviour change updates the
   affected fixture by hand in the same change, with the reason in the commit.
5. **Tools.** The lint (`vision-native-lint`) and the data tools (`vision-native-data`:
   `copy-real`, `demo-sync`, `compare`, `demo-reset`) are Swift executables in a separate
   package, `apps/native/Tools`, so app builds do not compile them. The pre-commit hook, CI's
   Swift job and `install-native.sh` run them with `swift run --package-path apps/native/Tools`.
   The lint now covers the formerly generated files too.

Out of scope: the shared `openapi.yaml` (read by `RoutingTests`) and `i18n/source/*.json`
(copied for the shell's menu labels) are YAML and JSON data, not code, and stay shared. The
repository-wide CI change classifier (`scripts/ci-classify.ts`) stays TypeScript; it serves every
job, not the Swift app. Electron's own scripts, including the now-unused `swift` payload kind of
`prepare-native-runtime.ts`, are left as they are under ADR-272's freeze.

## Consequences

- A machine with Xcode and XcodeGen can build, test, lint and install the Swift app without Bun
  or Node.
- The Swift app no longer follows web-side changes automatically. Drift between the two apps is
  expected and accepted, as ADR-272 already allows for new features.
- The parity tests no longer prove agreement with a running TypeScript backend; they pin the
  behaviour recorded when the port was verified.
- Demo data dates move with the day the Demo is created or reset. A release that adds a
  migration regenerates the Demo's data instead of migrating it, so edits made in the Demo are
  lost at that update.
- Changing generated Demo content means bumping `DemoSeedGenerator.version` and the pinned SQL
  hash in `DemoSeedGeneratorTests`.
- The `native:*` package scripts for generators, parity, data tools and the Swift Demo reset are
  removed; Electron's `native:smoke`, `native:isolated-smoke` and `demo:reset-native` remain.

## Related

- [[docs/adr/272-swift-app-drops-bun|ADR-272]]: the Swift app drops Bun; partly superseded here.
- [[docs/adr/275-de-website-the-native-app|ADR-275]]: the de-website refactor this completes for
  the build and tooling.
- [[docs/adr/274-swift-language-safety|ADR-274]]: the safety settings the tools package shares.

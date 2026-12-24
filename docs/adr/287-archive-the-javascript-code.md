---
title: "ADR-287: The JavaScript and TypeScript code is archived in Git history"
type: adr
status: accepted
date: 2026-12-23
tags: [adr, architecture, deprecation, electron, swift, ci-cd, release, archive, adr-272, adr-280]
description: "Accepted on 2026-12-23. The Electron app, the React frontend, the Express backend, the shared TypeScript packages and the Bun tooling leave the working tree, CI and the release workflow. Git history keeps them; the last main commit that holds them is 911ae69. Lists what existed only there and how to bring it back. Carries out the later-removal clause of ADR-272 decision 7."
aliases: [adr-287, archive javascript, retire typescript, retire electron]
related_code:
  [
    "apps/native/",
    "install-native.sh",
    "scripts/check-repository.sh",
    ".github/workflows/ci.yml",
    ".github/workflows/release.yml",
  ]
---

# ADR-287: The JavaScript and TypeScript code is archived in Git history

## Status

Accepted on 2026-12-23 by the owner, who asked that the JavaScript code leave the main code and CI
and stay recoverable from the repository or its history: archived, not removed for good. It carries
out the later-removal clause of decision 7 of [[docs/adr/272-swift-app-drops-bun|ADR-272]]. The
out-of-scope list of [[docs/adr/280-swift-app-free-of-javascript|ADR-280]] (the TypeScript change
classifier and Electron's own scripts) no longer applies.

## Date

2026-12-23

## Context

Since ADR-272 and ADR-280 the Swift app neither ships nor builds with JavaScript. The Electron app
and its backend stayed in the tree, frozen except for fixes. They still cost dependency updates,
four CI jobs, a Bun install in the Git hooks, and a reader's time to tell the two apps apart. The
Swift app still took several things from that side: the source of the Apple AI helper, the version
number, the SQL golden vectors its tests replay, one test that read a TypeScript file,
`openapi.yaml`, and the migrations' reversibility check, which
only the backend suite ran.

## Decision

1. **The code leaves the tree.** `apps/frontend`, `apps/node-backend`, `packages/`,
   `packaging/electron`, the Bun workspace files, every `.ts` script, the Electron installers, the
   edit-time agent hooks and MCP servers, and `docs/flow-visualizer.html` are deleted. So is `i18n/`,
   which nothing reads since [[docs/adr/294-mac-app-behaviour|ADR-294]].
   `scripts/check-repository.sh` refuses a tracked JavaScript or TypeScript file.
2. **Git history is the archive.** No archive folder, branch or second repository. The last commit
   on `main` that holds everything is `911ae69b20db09666737ba9c7e01726321d1bf15`. The signed tag
   `archive/javascript` names it once the owner has pushed it.
3. **The Swift app owns what it used.** The Apple AI helper moved to `apps/native/AppleAI/`, the
   golden vectors to `apps/native/parity/sql/`, the version is `MARKETING_VERSION` in
   `apps/native/project.yml`, and `MigrationFilesTests` upgrades
   every earlier schema version and runs every down file. `openapi.yaml` and `db/migrations/` stay: they are data the Swift app reads.
4. **CI keeps its gates without Bun.** The change classifier, the commit-message check and the
   structure check are shell scripts, and the aggregate check stays `CI Complete`. The Bun lint,
   type-check and test jobs are gone with the code they covered. CodeQL scans the workflows
   on every change. The Swift app takes the place of the TypeScript there with a weekly scan
   (`codeql-swift.yml`), because the traced macOS build is too slow for every pull request.
5. **A release builds the Swift app.** `release.yml` runs `install-native.sh --package` and
   publishes `Vision-Native-<version>-arm64.dmg` and `.zip`. The installed Electron app updates
   itself from an asset named `Vision-*-arm64-mac.zip`. No such asset may be published again: it
   would replace that app with another one that has a different data folder. With the new names it
   offers the release page instead.
6. **Documentation keeps its history.** ADRs and session notes are unchanged. A page that only
   describes archived code says so at the top. A path under the deleted folders, in a page or in a
   Swift comment, refers to the archive.

## What existed only in the archived code

The Swift app does not have the following. Nothing here was removed from the Swift app.

- **A released product.** Every release up to v2.1.0 is the Electron app. It runs on macOS 13 and
  later; the Swift app needs macOS 26. The Electron app gets no further fixes, security fixes
  included, and no release of the Swift app exists yet.
- **Installing an update in the app.** The Swift app checks for a new version, makes a backup and
  opens the release page.
- **Public web search in AI investigations.** The Swift app says that it has none.
- **Services that keep running after quit** (intended, ADR-272 decision 6).
- **The local HTTP API.** Nothing listens on a port any more, so scripts cannot call it. 45 of the
  291 operations in `openapi.yaml` have no Swift handler. No screen of the web app called them,
  except where the Swift app reaches the same result through another operation. Among them: the
  transfer suggestion and unmark operations, recipient clusters and aliases, inflation rates,
  and the database reset.
- **Environment settings from `.env` files.** The Swift app reads the five market-data keys and
  `APP_TIMEZONE` from `runtime.env`. The `OLLAMA_*` and `AI_*` settings work only when they are in
  the environment the app is started with.
- **Developer tools:** the migration commands (`db:new`, `db:migrate`, `db:migrate:down`,
  `db:status`), SQL dialect and decimal-arithmetic checks over SQL strings in code, the endpoint
  matrix check, locale synchronization, the local AI evaluation and benchmark scripts, category
  outlier calibration, quote densification, index statistics, the Mac baseline measurements, the
  SQLite and TypeScript MCP servers, the edit-time agent hooks, and the interactive flow visualizer.
- **CodeQL results on each pull request.** The TypeScript was scanned before a merge; the Swift code
  is scanned weekly, after it.

## Bringing it back

To read or run the archived app beside the current tree:

```bash
git worktree add ../vision-javascript 911ae69b20db09666737ba9c7e01726321d1bf15
cd ../vision-javascript
bun install --frozen-lockfile
```

On 2026-12-23 this was tried with Bun 1.4.5 on Linux: the frozen install, the locale generation,
the frontend, backend and package type checks and the production frontend build passed. The test
suites and the Electron packaging were not run again.

To put a part back into `main`, restore its paths and relax the rule that keeps them out:

```bash
git checkout 911ae69b20db09666737ba9c7e01726321d1bf15 -- apps/node-backend packages package.json bun.lock
```

Reverting the commit that removed the code restores everything, with conflicts where later work
touched the same files. In both cases remove rule 1 from `scripts/check-repository.sh` and take the
old CI jobs from `.github/workflows/ci.yml` of the archive commit. Without the tag or this page,
`git log --diff-filter=D -- apps/frontend/package.json` finds the removal; its parent holds the code.

Expect three problems, which grow with time:

- The archived migration runner refuses a database that a newer Swift build has migrated, because it
  does not know those migrations. Copy the newer files from `db/migrations/` first. The code may
  also need changes for the new schema.
- Dependencies and Electron get no security updates while archived. Update them before real use.
- Fixes made in Swift after the archive date are not in the TypeScript code.

## Consequences

- A contributor needs Xcode, XcodeGen and a shell. A cloud container without Swift can still run
  the repository checks.
- Dependabot has only the workflow actions to update.
- There is no reference implementation in the tree. The recorded parity corpora stay the pinned
  behaviour (ADR-280); a question about the old behaviour is answered from the archive.
- The coming release introduces an app with another name and data folder. Existing users move with a
  backup. Whether the Swift app takes over the name "Vision" is not decided here.

## Related

- [[docs/adr/272-swift-app-drops-bun|ADR-272]]: the deprecation this completes
- [[docs/adr/280-swift-app-free-of-javascript|ADR-280]]: the Swift app free of JavaScript
- [[docs/adr/221-proportional-ci|ADR-221]]: the CI layout this reduces
- [[docs/adr/219-minimal-electron-shell-hardening|ADR-219]]: the last shape of the Electron shell
- [[docs/guides/cicd-pipelines|CI/CD Pipelines]]
- [[docs/adr/index|All ADRs]]

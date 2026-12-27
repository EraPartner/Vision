---
title: CI/CD Pipelines
type: guide
status: active
date: 2026-12-23
updated: 2026-12-23
tags: [guide, ci-cd, github-actions, testing, security, release, swift]
description: The GitHub Actions layout: what each CI job proves, workflow admission rules, and the release of the Swift app.
aliases: [CI, CD, GitHub Actions, release pipeline]
related_code: [".github/workflows/ci.yml", ".github/workflows/release.yml"]
---

# CI/CD Pipelines

CI builds and tests the Swift app on macOS and checks the repository on Linux. It installs no
JavaScript runtime; the TypeScript jobs are archived with their code ([[docs/adr/287-archive-the-javascript-code|ADR-287]]).

## Pull-request and push CI

`.github/workflows/ci.yml` runs five jobs:

| Job                  | Runs on                    | Evidence                                                                                          |
| -------------------- | -------------------------- | ------------------------------------------------------------------------------------------------- |
| `Detect Changes`     | every diff                 | Whether the diff can affect the app (`scripts/ci-classify.sh`)                                    |
| `Repo Checks`        | every diff                 | Dependency review, gitleaks, structure and workflow rules with their tests, commit messages, branch protection |
| `Swift app (macOS)`  | diffs that can affect the app | Debug build, core, backend and UI tests, tool tests, Swift lint                                 |
| `Swift TSan (macOS)` | diffs that can affect the app | The core and backend tests under the ThreadSanitizer                                            |
| `CI Complete`        | every diff                 | Aggregate result; the only required status check                                                  |

`scripts/ci-classify.sh` lists the paths that cannot affect the app, such as `docs/`. Any other path
runs the macOS jobs, and so does a commit range it cannot resolve. `CI Complete` then requires both
to succeed; a skipped or failed job is fatal. A cancelled job is tolerated only when the pull
request head has moved on.

The workflow triggers on pushes to `main` and on `opened`, `synchronize` and `reopened` pull request
events, drafts included, so marking a pull request ready does not start a second run. Superseded
pull request runs are cancelled; pushes to `main` are not. A manual run (Actions → CI → Run
workflow) has no commit range and runs everything.

A macOS job can be cancelled with "The job was not acquired by Runner of type hosted". That is
missing capacity at GitHub, not a failure of the change: re-run the failed jobs.

The Swift test step fills new and freed memory (`MallocScribble`, `MallocPreScribble`), so that a
read of memory that is not initialized or already freed fails a test instead of passing by luck.

### Workflow admission

`scripts/check-repository.sh` requires a full commit SHA for every external action and external
checkout, `persist-credentials: false` on every checkout, and no cache in the release workflow. It
also refuses tracked JavaScript and TypeScript files. `scripts/tests/run.sh` tests it with files that
break each rule. Dependency review rejects a pull request that adds a dependency with a known high
or critical vulnerability. The Swift packages have no external dependencies.

Dependabot checks the GitHub Actions weekly, in one grouped pull request, with a seven-day delay for
routine updates.

### Security scanning

gitleaks and dependency review run in `ci.yml`. `.github/workflows/codeql.yml` scans the workflows
and is gated by the branch ruleset's `code_scanning` rule.
`.github/workflows/codeql-swift.yml` scans the Swift app every Monday at 03:00 UTC and when started by
hand. The traced macOS build makes it take about 80 minutes, so it does not run on pull requests. Its
alerts appear on the Security tab.

## Release workflow

`.github/workflows/release.yml` runs for version tags and manual releases:

1. **Verify Release** checks the tag format, that the tag's commit is on `main`, that `CI Complete`
   passed on that commit, and that the tag equals `MARKETING_VERSION` in `apps/native/project.yml`.
   It scans the whole tree with gitleaks. It does not run the tests again.
2. **Build the app** runs `VISION_NATIVE_VARIANT=standard ./install-native.sh --package dist/release`
   on macOS, adds `packaging/release/README.md` and checksums, and attests the DMG and the ZIP. The
   app is signed ad-hoc: there is no Apple Developer ID and no notarization.
3. **Create GitHub Release** verifies the attestations, adds every asset to a draft, checks names,
   sizes and digests, rechecks the tag's commit and publishes. The `release` environment asks the
   maintainer for approval first. The job reads back whether the release is immutable; if it is
   not, it tries to return the release to draft and fails.

The assets are `Vision-Native-<version>-arm64.dmg`, `Vision-Native-<version>-arm64.zip`, `README.md`
and a `.sha256` file for each. The names must not match `Vision-*-arm64-mac.zip`, which the archived
Electron app installs over itself ([[docs/adr/287-archive-the-javascript-code|ADR-287]]). To check a download, run
`gh attestation verify FILE --repo EraPartner/Vision --signer-workflow EraPartner/Vision/.github/workflows/release.yml`.

### GitHub settings required before the first protected release

These settings live on GitHub; the workflow file cannot enable them.

1. In **Settings → Rules → Rulesets**, make an active branch ruleset targeting `main`. Require a
   pull request and the `CI Complete` status check, and block force pushes and deletion.
2. Make an active tag ruleset targeting `v*`. Restrict tag updates and deletion. Keep release tag
   creation available to the maintainer.
3. In **Settings → Environments**, create `release`. Add the sole maintainer as a required reviewer
   and leave **Prevent self-review** off, so a release they trigger can be approved. Limit deployment
   branches/tags to version tags if that option is available in the repository settings. Before
   approving each release job, confirm step 4 is still enabled; the workflow token cannot read
   this administration setting.
4. In **Settings → General → Releases**, enable release immutability before publishing a new
   version. It applies to future releases, not releases already published.

Record the sole maintainer's confirmation that these settings are enabled. This confirmation does
not independently prove ruleset enforcement or detect later settings changes. After a release,
verify the published release's immutable state, its tag commit and the release asset list; download
an artifact and run the attestation command above. A failed hosted build or missing setting blocks
release acceptance until the cause is fixed.

## Local verification

```bash
swift test --package-path apps/native
swift test --package-path apps/native/Tools
swift run --package-path apps/native/Tools vision-native-lint
scripts/check-repository.sh
scripts/tests/run.sh
scripts/commitlint.sh --from origin/main --to HEAD
```

There is no pre-push gate. The Git hooks check staged changes and the commit message only. A
successful push does not mean that CI passes.

## Pull-request completion and merge

Do not infer remote success from local checks. Read the GitHub Actions results of the pull request
and confirm `CI Complete`, required reviews and the code-scanning state. Auto-merge may be enabled
only when the maintainer asked for it and the repository rules allow it; no admin bypass is
permitted.

## Related

- [[docs/adr/221-proportional-ci|ADR-221: Proportional CI]]
- [[docs/adr/274-swift-language-safety|ADR-274: Swift language safety]]
- [[docs/adr/287-archive-the-javascript-code|ADR-287: The archived JavaScript code]]
- [[docs/guides/deployment|Deployment Guide]]
- [[docs/security/index|Security Documentation]]
- [[docs/reference/scripts|Scripts Reference]]

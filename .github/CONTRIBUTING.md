# Contributing to Vision

Thanks for your interest in Vision, a self-hosted personal finance app for macOS
(AGPL-3.0-only). This file is the quick start; the full guide is
[`docs/guides/contributing.md`](../docs/guides/contributing.md).

## Quick start

You need an Apple silicon Mac with macOS 26, Xcode 26 and XcodeGen (`brew install xcodegen`).

```bash
swift test --package-path apps/native                            # app and backend tests
swift run --package-path apps/native/Tools vision-native-lint    # Swift lint
./install-native.sh                                              # build and install the Demo app
```

Turn on the Git hooks before your first commit. They scan for secrets, lint Swift sources and
check the commit message:

```bash
git config core.hooksPath .githooks
brew install gitleaks   # the hook skips the scan if gitleaks is absent
```

## Ground rules

- **Read the docs first.** Start at [`docs/index.md`](../docs/index.md). Check
  [`docs/adr/`](../docs/adr/) before an architectural change (ADRs are append-only: supersede,
  never rewrite) and
  [`docs/reference/api-endpoint-matrix.md`](../docs/reference/api-endpoint-matrix.md) before you
  add or change a backend operation.
- **Swift only.** The earlier Electron and TypeScript app is archived in Git history
  ([ADR-287](../docs/adr/287-archive-the-javascript-code.md)). CI refuses JavaScript and
  TypeScript files. Swift rules are in [`apps/native/AGENTS.md`](../apps/native/AGENTS.md).
- **Conventional Commits.** `type(scope): subject`, with `feat`, `fix`, `perf`, `docs`, `style`,
  `refactor`, `test`, `chore`, `ci` or `build`.
- **Keep scope tight.** Log follow-ups in [`TODO.md`](../TODO.md) instead of folding them in.
- **Update docs with code.** See [`docs/AGENTS.md`](../docs/AGENTS.md) for the rules.
- **Database changes** ship a `db/migrations/` migration and a rollback plan. Pending migrations
  run at the next app launch. See
  [`.agents/skills/db-migrations`](../.agents/skills/db-migrations/).

## Reporting bugs and requesting features

Use the GitHub issue templates. For **security vulnerabilities, do not open a public issue**;
follow [`SECURITY.md`](SECURITY.md).

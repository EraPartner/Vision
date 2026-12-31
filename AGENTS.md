# AGENTS.md — Vision

Canonical guidance for coding agents working in this repository. Tool-specific adapters may add
integration details, but must not duplicate or override the shared project contract here. If
`AGENTS.local.md` exists, read it before work because it contains host-only setup.

The global working agreement applies (signing, publication, safety); this file lists
project-specific rules only.

## Project

Vision is a self-hosted financial transaction manager. It supports transaction CRUD,
categorization, multi-bank CSV imports, portfolios, Belgian tax, planned and recurring
transactions, and English/Dutch localization. License: AGPL-3.0-only.

Vision is one native macOS app in Swift 6 with SwiftUI (`apps/native/`). Its backend runs in the
app's process and keeps its data in one SQLite file (ADR-263, ADR-272).
[`apps/native/AGENTS.md`](apps/native/AGENTS.md) holds the rules for Swift code.

The earlier Electron app, React frontend, Express backend and shared TypeScript packages are
archived in Git history (ADR-287). Docs and Swift comments that name paths under `apps/frontend/`,
`apps/node-backend/`, `packages/`, `packaging/electron/` or a `.ts` file mean the archive. Do not
add JavaScript or TypeScript to this repository; `scripts/check-repository.sh` refuses it. To read
an archived file, use `git show <archive commit>:<path>`; ADR-287 names the commit.

## Start with project knowledge

Before changing code, search `docs/` for the relevant architecture decision, contract, feature,
and convention. Treat docs as intent and code as current behavior; resolve conflicts explicitly.

- Architectural change: read `docs/adr/`. ADRs are append-only; supersede with a new ADR.
- Backend operation change: read `docs/reference/api-endpoint-matrix.md`. `openapi.yaml` defines
  the operation set.
- Entry points: `docs/index.md`, `docs/common-tasks.md`, `docs/architecture/native-app.md`, and
  `docs/reference/scripts.md`.

## Commands

```bash
swift test --package-path apps/native                          # app and backend tests
swift test --package-path apps/native --filter <SuiteOrTest>   # targeted tests
swift test --package-path apps/native/Tools                    # developer tool tests
swift run --package-path apps/native/Tools vision-native-lint  # Swift lint
./install-native.sh                                            # build and install Vision Native Demo
scripts/check-repository.sh                                    # structure, workflow and agent-file rules
scripts/tests/run.sh                                           # tests of the shell scripts
scripts/commitlint.sh --from origin/main --to HEAD             # commit messages
```

Use the repository skills in `.agents/skills/` for database migrations, localization, releases,
porting to Blood, and documentation synchronization.

## Provider and host behavior

These obligations are tracked here because Codex does not auto-load `AGENTS.local.md` when this
root file exists. `AGENTS.local.md` may add machine-specific convenience, but it cannot weaken or
replace these rules.

- On the EraPartner macOS host, visual review uses the Vision Native Demo app and synthetic data,
  never real financial data. Rebuild it with `./install-native.sh` after relevant code changes and
  launch it with `open "/Applications/Vision Native Demo.app"`. Its data is isolated below
  `~/Library/Application Support/Vision Native Demo/`.
- Do not wipe or mutate the Demo database merely to make it boot. Inspect the Demo logs and seed
  activation state first. When a synthetic reset is intended, quit the Demo and run
  `swift run --package-path apps/native/Tools vision-native-data demo-reset --execute`. Never apply
  that workflow to real data.
- Charts render lazily. Scroll a chart into view before capturing an in-viewport screenshot.
- For every agent, the compiler, `vision-native-lint` and the relevant tests are authoritative.
  Do not skip them because editor or Language Server Protocol diagnostics appear clean.

## Auto-mode context

- Vision is a personal-finance app that holds sensitive financial data. Never read or print `.env`
  files such as `.env` or `.env.local`, or an app's `runtime.env`.
- Running a `.down.sql` rollback on a real database can destroy data. Ask before doing it.

## Conventions

- Swift: follow `apps/native/AGENTS.md`.
- Never commit or print secrets or personal financial information.
- Validate input at the backend boundary, and audit new dependencies.
- Keep changes focused. Do not mix unrelated cleanup into a task.

## Required synchronization

Use this documentation sequence:

1. Before implementation, find the relevant intent, contract, and architecture docs.
2. After the implementation diff is stable, but before final verification and commit, evaluate its
   documentation impact. Use the `update-vision-docs` skill whenever a documented surface may have
   changed. Read `docs/AGENTS.md` before editing anything under `docs/`.
3. Update affected docs in the same change. If no update is required, state why in the completion
   report instead of creating a placeholder note.

Documentation is required when a change alters user-visible behavior, an API or schema contract,
configuration or environment behavior, architecture or ownership, an integration, a security
property, packaging or operations, or a documented public interface or code location. It is
usually not required for tests-only changes, formatting, comments, generated-output refreshes, or
internal refactors that preserve behavior, contracts, architecture, and documented paths.

- Operation change: update `openapi.yaml`, the operation's documentation, the endpoint matrix and
  the Swift client, and state whether the change is breaking.
- Localization change: use the `i18n` skill and finish with the string tests it names.
- Schema change: use the `db-migrations` skill; create a migration and rollback plan, but do not
  apply it to user data without approval.
- Packaging change: follow the nested `packaging/AGENTS.md` rules.

## Verification

Scale checks to risk:

- Isolated edit: targeted test and lint.
- Cross-module change: targeted tests and lint.
- Security, persistence, migration, or destructive change: the full test suite, lint, an app build,
  and focused safety checks.

Finish with changed files, checks run, skipped checks, residual risk, and follow-ups.

When and where to write a test is in the "Tests" section of `apps/native/AGENTS.md` (ADR-307).
Tests are evidence, not an unquestionable specification of the internals (ADR-215). Agents may
restructure code freely: move, split, merge or inline modules and change internal signatures to
reach a better design. Tests belong at stable boundaries: backend operations, real SQLite
database state, pure domain functions through their public module (money, FX, tax, parsers, recurrence),
file and backup formats, and rendered UI. A test that asserts structure
instead of behaviour (source text, file layout, private helpers exposed for tests, mock call
order, SQL strings sent to a mocked client) may be deleted when a
change breaks it, with a one-line reason per file in the PR description. Do not add new tests of
that kind. If the deleted test was the only check of a real behaviour, replace it with a
boundary test in the same change. Keep independently justified financial outcomes, persistence,
recovery and public contracts. Never change expected financial values solely because the
implementation returns different values, delete a domain failure to make a redesign pass, delete
a source assertion that is the only enforcement of a security or data-safety invariant without a
boundary replacement.
Distinguish tests with a stubbed transport, real SQLite database tests and checks in the running
app in verification reports.

## Key paths

| Path                                   | Purpose                                    |
| -------------------------------------- | ------------------------------------------ |
| `apps/native/VisionNative/`            | AppKit app target, window, menus           |
| `apps/native/Sources/VisionNativeUI/`  | SwiftUI screens and string tables          |
| `apps/native/Sources/VisionNativeCore/`| Screen models, runtime, backup, API client |
| `apps/native/Sources/VisionBackend/`   | In-process backend                         |
| `apps/native/Tools/`                   | Lint and data tools                        |
| `apps/native/parity/`                  | Frozen test fixtures (ADR-280)             |
| `db/migrations/`                       | Database migrations                        |
| `scripts/`                             | Repository checks                          |
| `docs/`                                | Obsidian knowledge base                    |
| `docs/guides/devcontainer.md`          | Built-in agent sandbox workflow            |

When the task authorizes a local commit, commit directly to `main` unless the user asks for a branch.

Create a session note only when a substantial session produces durable context not already captured
in an ADR, feature, reference, or guide. Examples include a multi-stage investigation, a cross-module
delivery, or operational findings needed for later work. Do not create session notes for review-only
work, routine fixes or refactors, formatting, generated-output refreshes, or documentation-only
maintenance unless the user asks for one.

## Claude Code notes

- Claude-specific project skills are exposed under `.claude/skills/`. Their required outcomes must
  stay aligned with the portable skills under `.agents/skills/`.
- `.claude/rules/` holds symlinks to the canonical nested guidance in `docs/AGENTS.md` and
  `packaging/AGENTS.md`. They have no `paths:` scope, so Claude loads them in every session.
- Host-specific Claude setup belongs in the gitignored `CLAUDE.local.md`.
- Use Claude Code's built-in sandbox for agent execution. See `docs/guides/devcontainer.md` for the
  shared agent workflow.

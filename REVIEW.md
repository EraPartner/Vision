# REVIEW.md — pre-change checklist for Vision

Run before proposing, committing, or pushing a change. Encodes the review knowledge that
otherwise lives in the maintainer's head so review catches issues automatically — the _why_
behind each item is in `AGENTS.md` (Conventions, Verification, Security) and `docs/`.

## Secrets & safety

- [ ] No real secrets staged: `.env`, `.env.local`, `.env.production` stay gitignored.
      No tokens/PII in code or logs.
- [ ] gitleaks passes on the staged diff (`gitleaks git --staged -c config/gitleaks.toml .`);
      the `Repo Checks` CI job and the `.githooks/pre-commit` hook both gate on it.
- [ ] No files >1 MB staged (pre-commit blocks them; `ALLOW_BIG_FILES=1` only if truly intended)
      and no leftover merge-conflict markers.

## Correctness & invariants

- [ ] Swift code follows [`apps/native/AGENTS.md`](apps/native/AGENTS.md).
- [ ] No JavaScript or TypeScript file is added (ADR-287); `scripts/check-repository.sh` passes.
- [ ] ADRs in `docs/adr/` are **append-only** — supersede with a new ADR, never rewrite.
- [ ] DB schema change → a numbered `db/migrations/NNNN_name.sql` in the SQLite dialect
      (`docs/reference/sqlite-sql-dialect.md`), with a `.down.sql` rollback when it can be
      reverted (`MigrationFilesTests` upgrades every earlier version and runs every down file);
      pending migrations run at the next app launch.
- [ ] Backend operation change → `openapi.yaml`, `docs/reference/api-endpoint-matrix.md` and the
      `docs/api/` page updated. Note breaking vs non-breaking.
- [ ] String change → the key exists in both `en.json` and `nl.json` of
      `apps/native/Sources/VisionNativeUI/Resources/Strings/`; `CatalogStringsTests` passes.
- [ ] Packaging or persistence edit → the SQLite database and attachment paths stay inside the
      application data directory, and backup/restore coverage passes.

## Tests & validation

- [ ] `swift run --package-path apps/native/Tools vision-native-lint` clean.
- [ ] `swift test --package-path apps/native`, scaled to risk per AGENTS.md.
- [ ] High-risk (security / migration / destructive) also: the full suite and an app build
      (`./install-native.sh`).
- [ ] CI (workflow **CI**, required check **CI Complete**) expected green; run the relevant local
      checks explicitly before publication because pushes do not run a local gate.

## Hygiene

- [ ] Signed commit (SSH Secure Enclave key; `commit.gpgsign`/`tag.gpgsign` on) — don't bypass hooks.
- [ ] Conventional Commit message `type(scope): subject` (enforced by `.githooks/commit-msg`);
      commit to `main` directly (no feature branch).
- [ ] Documentation impact evaluated after implementation; affected pages updated via
      `update-vision-docs`, or the completion report explains why no update was required.

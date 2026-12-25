<!--
Thanks for contributing to Vision! Keep PRs focused — one logical change per PR.
See CONTRIBUTING.md and docs/guides/contributing.md.
-->

## Summary

<!-- What does this PR do, and why? Link related issues with "Closes #123". -->

## Type of change

- [ ] `fix` — bug fix
- [ ] `feat` — new feature
- [ ] `refactor` — no behavior change
- [ ] `perf` — performance
- [ ] `docs` — documentation only
- [ ] `chore` / `ci` / `test` — tooling, build, or tests

## Checklist

- [ ] Tests pass (`swift test --package-path apps/native`)
- [ ] Lint is clean (`swift run --package-path apps/native/Tools vision-native-lint`)
- [ ] Conventional Commit title (`type(scope): subject`)
- [ ] No leftover debug code
- [ ] Swift code follows [`apps/native/AGENTS.md`](../apps/native/AGENTS.md)
- [ ] Affected `docs/` pages updated (feature docs, `docs/api/`, endpoint matrix)
- [ ] New strings exist in English and Dutch (`Resources/Strings/en.json` and `nl.json`)

## Architecture & data

- [ ] No architectural change — **or** a new ADR is added under `docs/adr/` (append-only)
- [ ] No backend operation change — **or** `openapi.yaml`, `docs/api/` + `docs/reference/api-endpoint-matrix.md` updated
      (note breaking vs. non-breaking)
- [ ] No schema change — **or** a `db/migrations/` migration **and rollback plan** are included
      (pending migrations run at the next app launch)

## Verification

<!-- How did you test this? Commands run, manual steps, screenshots for UI changes. -->

## Residual risk & follow-ups

<!-- Known limitations, anything deferred, blast radius. -->

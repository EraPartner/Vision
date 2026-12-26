---
title: "ADR-290: Keeping the Swift code rules"
type: adr
status: accepted
date: 2026-12-24
tags: [adr, swift, lint, testing, conventions]
description: The Swift lint covers the app target and the tests, refuses discarded errors, counts unused code, and guards the safety settings themselves.
related_code: ["apps/native/AGENTS.md", "apps/native/Tools/Sources/VisionNativeTools/Lint/LintRules.swift", "apps/native/Tools/Sources/VisionNativeTools/Lint/DeadDeclarations.swift", "apps/native/Tools/Sources/VisionNativeTools/Lint/RepositoryChecks.swift", "apps/native/lint-baseline.txt"]
---

# ADR-290 · Keeping the Swift code rules

## Status

Accepted. Swift app only. Extends [[docs/adr/274-swift-language-safety|ADR-274]].

## Context

ADR-274 made the compiler strict and gave the lint its ban list and ratchets. A review on 2026-12-23
looked for what those rules do not reach, and compared them with the bugs of the December audits:

- The lint read `Sources/` only. The app target (`VisionNative/`), the tests and the tools had no rules.
- `fire-and-forget-task` did not match `Task(priority:) {` or `Task.detached {`.
- Nothing looked at discarded errors. The launch price refresh failed on every start behind a
  discarded error (pull request #583). The same form occurred at 107 places.
- `Calendar.current` was used for calendar days at 32 lines. With a Buddhist or Japanese system calendar
  its year is not the Gregorian year, so the live tax year would move to the wrong one.
- Of the `lint:allow` comments, 180 excused nothing.
- The compiler reports unused locals, but no unused functions, properties or types.
- A target could lose `safetySettings`, and two branches could take the same ADR number, without
  any check failing. Two open pull requests, #583 and #586, both take number 286.
- No file told a contributor or a coding agent what the Swift rules are.

## Decision

1. **The lint reads all Swift code**: `Sources`, `VisionNative`, `Tests` and `Tools`. A rule has a
   scope, app or tests.
2. **New strict rules**: `system-calendar` (all sites now use `PlannedDates.local`), `disabled-test`
   and `discarded-error`. Optional work runs in `DiagnosticLog.shared.attempt`, which logs a failure.
   `hidden-read-failure` refuses `try?` on a database read and `(try? await …) ?? []`: the portfolio
   summary ignored the chosen cost basis because a misread setting counted as "not set".
3. **New ratchet rules**: `raw-lock`, `dead-declaration`, `unused-allow` and
   `test-sleep`. `fire-and-forget-task` counts every form of an unstructured task.
4. **`dead-declaration` compares names over the whole tree.** It reports a name that occurs once. It
   misses overloads and code that only tests use, and in exchange needs no index build. Generated API
   types are left out, because the contract is complete by design.
5. **`RepositoryChecks` guards the guards**: the safety settings of both packages and of the Xcode
   project, and unique ADR numbers.
6. **`apps/native/AGENTS.md` holds the rules for people and agents.** It separates what is enforced
   from what a reviewer has to check.
7. **A mistake found twice becomes a rule.** The checks run in the existing lint step. They add no CI job.

## Consequences

- The baseline was written again, because the lint now reads more files. The totals of the older rules
  rose by the hits in files that were not read before, and `fire-and-forget-task` also by the wider pattern.
- A discarded error needs either handling or a written reason. The review of all sites found writes that
  failed halfway in silence: a transfer was three requests, now it is one transaction.
- `duplicate-adr` runs only when a change touches `apps/native`, like the rest of the lint.

## Rejected alternatives

- **SwiftLint or Periphery.** Each is a downloaded binary in CI. SwiftLint would repeat most existing
  rules. Periphery finds more unused code, but needs a full index build on macOS.
- **A formatter gate (`swift format`).** It would rewrite most files at once, against several open
  branches, and prevents no bug.
- **A limit on file length.** Large files are a real cost, but a limit fails the next small fix in an
  already large file. Splitting them is a refactoring decision, not a lint rule.
- **Strict memory safety and `NonisolatedNonsendingByDefault`.** Still deferred for the reasons in ADR-274.

## Related

- [[docs/adr/274-swift-language-safety|ADR-274]] (compiler settings and the first ratchets)
- [[docs/adr/264-desktop-calendar-days-in-system-zone|ADR-264]] (calendar days in the Mac's zone)
- [[docs/adr/280-swift-app-free-of-javascript|ADR-280]] (the lint in Swift)
- [[docs/architecture/native-app|Vision Native App Architecture]]

---
title: "ADR-307: Few tests that each earn their place"
type: adr
status: accepted
date: 2026-12-29
tags: [adr, swift, testing, lint, conventions]
description: "Accepted 2026-12-29. A test of the Swift app belongs in the suite when it names a failure the user would notice, survives a rewrite of the code inside, catches what nothing else catches and is quick. Three counted lint rules and a limit on the share of test code hold the line. A first clean-up removes 68 tests with the owner's approval."
aliases: [adr-307, test suite rule]
related_code:
  [
    "apps/native/AGENTS.md",
    "apps/native/lint-baseline.txt",
    "apps/native/Tools/Sources/VisionNativeTools/Lint/LintRules.swift",
    "apps/native/Tools/Sources/VisionNativeTools/Lint/DeadDeclarations.swift",
    "apps/native/Tools/Sources/VisionNativeTools/Lint/RepositoryChecks.swift",
  ]
---

# ADR-307 · Few tests that each earn their place

## Status

Accepted. Swift app only. Extends [[docs/adr/215-behaviour-boundary-tests|ADR-215]], whose
rules on deleting a test stay in force.

## Date

2026-12-29

## Context

The owner wants a test suite that is useful and not bloated: only good tests, not tied to the inside of
the app, and not a very large number. ADR-215 says where a test belongs. It does not say when a test is
worth writing, and nothing checked it.

From 13 to 28 December 2026 the suite grew from 2,367 to 3,305 test functions and from 63,637 to 91,024
lines, 43% more, while the app grew by about 7%. Most of the new tests check real behaviour. An audit
of the suite on 2026-12-29 found these weak kinds:

- Tests of the request client. The app has none since
  [[docs/adr/289-the-app-has-no-request-client|ADR-289]]; the client lives in the test support only.
- App code that only tests use: counters of how often a cache was built, waits, accessors, and whole functions
  kept from the TypeScript app that no Swift code calls.
- Checks that a view has a width above zero, which show only that it did not crash.
- Tests of one feature spread over a file per bug report, so that the next author does not see them.

## Decision

- `apps/native/AGENTS.md` has a "Tests" section with four conditions for a test, the place to test each
  kind of failure, how many tests a change needs, what not to write, and when a test may go.
- The lint checks what it can see. Three new rules count their hits in `lint-baseline.txt`, and the counts may
  only fall: `test-only-declaration` (37), `request-client-test` (48) and `empty-layout-check` (132).
- The lint fails when the tests have more than 35 lines of code per 100 lines of app code. Blank lines,
  comments and generated files do not count. The share was 34.1 before the clean-up below and is
  33.5 after it. The number is in `RepositoryChecks.testLinesPer100AppLines`; it goes down after a clean-up
  and up only with a reason in the pull request.
- The checks run inside the existing lint step, so CI gets no new job.
- A first clean-up, approved by the owner, removes 68 tests: 51 of the retired request client, 8 of
  JavaScript number forms in links, 6 that a screen "is native", and 3 duplicates or leftovers. The app code
  that only those tests used goes with them. Later clean-ups of this kind need the owner's approval too.

## Consequences

- An id in a link is a whole number written in digits. `/accounts/0x10` and `/import/1e2/review`, which the web
  router understood, no longer open.
- The recorded launch price rules are replayed against the code the app runs. Before, two of them tested a
  copy that nothing else used.
- A change that adds many tests has to merge or replace weaker ones once the limit is near.
- A change that removes much app code can reach the limit too. Its own tests should go with that code.
- `test-only-declaration` compares names, like `dead-declaration`. It misses a declaration whose name
  the app uses for something else.
- The lint cannot judge whether a test is useful. The four conditions are for the author and the reviewer.

## Rejected alternatives

- **A coverage target.** It rewards tests that run code without checking it. In a trial run on Linux, 52
  tests of the request client could be left out, and the core tests covered 227 of 45,068 lines less, 200
  of them in generated request code.
- **Mutation testing in CI.** It measures usefulness better, but every changed line of the app needs its own
  build and test run, and CI may not get longer.
- **A fixed number of tests.** It punishes a growing app and rewards packing many checks into one test.
- **A limit per file or per test.** The long tests of the suite are mostly tables of real cases.

## Related

- [[docs/adr/215-behaviour-boundary-tests|ADR-215]] (where tests belong)
- [[docs/adr/289-the-app-has-no-request-client|ADR-289]] (why the request client is only in the tests)
- [[docs/adr/290-keeping-the-swift-code-rules|ADR-290]] (the lint and its counted rules)
- [[docs/architecture/native-app|Vision Native App Architecture]]

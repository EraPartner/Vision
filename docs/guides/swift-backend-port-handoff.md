---
title: Swift backend port handoff
type: guide
status: active
date: 2026-12-23
tags: [guide, swift, native, backend, parity, handoff]
description: State, method and next steps of the ADR-270 Swift backend port, for the agent that continues it on branch claude/project-thread-8yvcm0.
---

# Swift backend port handoff

This page lets the next agent continue the Swift backend port the same way it was done so far.
Read [[docs/adr/270-swift-backend-in-process|ADR-270]] first, then
[[docs/architecture/native-app]] (section on the in-process backend), then this page.

> [!warning] Recorder workflow retired by ADR-280
> [[docs/adr/280-swift-app-free-of-javascript|ADR-280]] (2026-12-09) deleted the TypeScript parity
> recorders (`scripts/native-parity.ts`, `native-plan-parity.ts`, `native-migration-fixtures.ts` and
> `scripts/lib/nativeParityMutations.ts`) and the `native:parity*`, `native:migration-fixtures` and
> `native:generate*` package scripts. The corpora in `apps/native/parity/` and
> `apps/native/parity/migrations/` are frozen fixtures: a deliberate behaviour change edits the
> affected fixture by hand in the same change, with the reason in the commit. New areas are not
> recorded from a running TypeScript backend any more. The steps below that say "record" or run a
> `bun` script describe how the existing corpora were made and are kept for history. The lint is
> `swift run --package-path apps/native/Tools vision-native-lint`, and the Swift OpenAPI, token,
> string, navigation and tax files are hand-maintained.

## 0. Start here

1. Merge `origin/main` into `claude/project-thread-8yvcm0` (the branch is behind main).
2. Finish phase P10a (section 8) on top of the WIP commit 53b88d1. Open a draft PR and let macOS CI
   compile it, because the WIP itself has never been built.
3. Then work through section 7 top to bottom. Every PR must meet sections 6 and 6b (fuzzing is required).

## 1. Goal and rules (from the owner, Tor)

- **Goal.** The SwiftUI app reaches full functional, behavioural and optimisation parity with the
  TypeScript backend, with an in-process Swift backend (ADR-270). Electron keeps the TypeScript
  backend and stays the product until the switch.
- **In-process library.** No HTTP and no new package dependencies. Only the SDK and system SQLite.
  Operations that are not ported yet keep going to Bun through `RoutingAPITransport`.
- **Parity is proven, not claimed.** Every ported area has a corpus recorded from TypeScript and
  replayed by Swift tests. It also has a `*-mutations` corpus with seeded random inputs.
- **Work sequentially.** Use one PR per area, or per sub-phase when an area is large. Start the next
  area as soon as the previous one is merged. Stop only for a real blocker that needs Tor.
- **Never cut functionality** unless Tor asks. Keep the TypeScript quirks, including error messages,
  key order where it matters, and 400/404/409 wording.
- **CI.** The `swift` job in `.github/workflows/ci.yml` (macOS) builds the app and runs
  `swift test`. It is the authority. Never add CI jobs or CI time.
- **Types (ADR-252).** Use per-entity ID types (`AccountID`, `TransactionID`,
  `PlannedTransactionID`, …) and typed rows. `vision-native-lint` (`apps/native/Tools`, ADR-280) flags raw ids (`raw-id`) and raw
  currency strings (`raw-currency`). Suppress a flag only with a `// lint:allow <rule> <reason>`
  comment that gives a real reason.
- **Persistence contracts stay unchanged** (packaging/AGENTS.md). These are the SQLite format,
  canonical value forms, migration ledger and directory layout.
- **Docs.** When an area lands, add a paragraph to `docs/architecture/native-app.md`, keep the vault
  frontmatter, and bump the page `date`.
- **Commits.** Use lowercase conventional subjects. Check each message with
  `git log -1 --format=%B | bun scripts/commitlint.ts`.

## 2. Where things are

| What                                                  | Where                                                                                                                                                         |
| ----------------------------------------------------- | ------------------------------------------------------------------------------------------------------------------------------------------------------------- |
| Swift backend library                                 | `apps/native/Sources/VisionBackend/`                                                                                                                          |
| Ported areas                                          | `apps/native/Sources/VisionBackend/Areas/*.swift`                                                                                                             |
| Ported operation ids + registration                   | `apps/native/Sources/VisionBackend/Routing/RoutingAPITransport.swift` (`PortedOperations.ids`, `InProcessBackend.live`)                                       |
| DB connection, clock, transactions                    | `Database/BackendDatabase.swift` (`BackendDatabase` actor, `BackendSession`)                                                                                  |
| SQL functions (byte-identical to `functions.ts`)      | `Persistence/*SQLFunctions.swift`                                                                                                                             |
| 30-digit decimal arithmetic                           | `Numeric/PrecisionDecimal.swift`, `Numeric/PrecisionDecimalMath.swift`                                                                                        |
| recorded-message and wire codecs                      | `HTTP/ValidationSchema.swift`, `HTTP/WireValue.swift`, `HTTP/BackendEnvelope.swift`, `HTTP/RequestInput.swift`                                                |
| Parity recorder (TS side)                             | Retired by ADR-280: `scripts/native-parity.ts` and `scripts/lib/nativeParityMutations.ts` are deleted; the corpora are frozen fixtures edited by hand         |
| Parity corpora                                        | `apps/native/parity/<area>.json`, `<area>-mutations.json`                                                                                                     |
| Parity replay (Swift side)                            | `apps/native/Tests/VisionBackendTests/ParityTests.swift`                                                                                                      |
| Pure-core ports with recorded vectors (#432, on main) | `VisionBackend/PortfolioImport`, `BankImport`, `Workbook`, `Analysis`, `Time`, `Tax`, `Forecast`, `Prices`, `Reports`; recorder retired (ADR-280), frozen fixtures |
| TS source of truth                                    | `apps/node-backend/src/{routes,services,repositories,lib}`                                                                                                    |

## 3. Method for one area

1. **Read the TS fully.** Read the route file, service, repository, row schemas
   (`database/rowSchemas.ts`) and any `lib` helpers. Note every validation message and the order
   checks run in, because the first thrown error wins.
2. **Check what the client calls.** `OpenAPIOperations.operationIds` in
   `VisionNativeCore/API/Generated/OpenAPIOperations.swift` lists them. Port only those operations.
   A route that is not in the client stays on Bun.
3. **List Bun caches over the area's tables** (ADR-270 decision 4). Each one must re-validate on
   `PRAGMA data_version`, or the Swift writes must not touch its tables.
4. **Write `Areas/<Area>.swift`.**
   - Add `static func register(_ backend: inout InProcessBackend, database: BackendDatabase)`. Then
     add its ids to `PortedOperations.ids` and call it in `InProcessBackend.live`.
   - Copy the SQL verbatim from the Kysely query. Use the same joins, the same `ORDER BY` and the
     same bound arguments. Ties are then broken the same way, because both sides run the same
     SQLite.
   - Use `session.transaction { }` wherever TS uses `withTransaction`.
5. **Add the parity area** (retired by ADR-280: the recorder no longer exists, so a new corpus is
   written by hand or left to boundary tests; the list shows how the existing corpora were made):
   - The `seed` is SQL. Give every row an explicit `created_at`/`updated_at` of `SEED_TIME`, so the
     replay can tell a seeded timestamp from a written one.
   - The `steps` are requests with the client's `operationId`.
   - Add a `<area>-mutations` entry with a seeded `Random`.
   - Formerly recorded with `bun run native:parity -- <area>` and `<area>-mutations`; removed.
6. **Add the tests** in `ParityTests.swift`: `@Test func <area>()` plus the mutations argument,
   following the existing pattern.
7. **Run the local checks.** Run `swift run --package-path apps/native/Tools vision-native-lint`
   and `swift test --package-path apps/native/Tools` (ADR-280). The former eslint run on
   `scripts/native-parity.ts` is gone with the script.
8. **Open the PR and finish it.**
   - Open a draft PR. Use the repo template sections: Summary, Type of change, Checklist,
     Architecture & data, Verification, Residual risk & follow-ups.
   - Wait for the macOS `swift` job to go green, then mark the PR ready and squash-merge it.
   - Append one dated line to `/mnt/project-files/swift-restart/plan.md` (if you have that folder).
   - Then start the next area.

Swift cannot be built in a Linux cloud container except as a pure-logic scratch package in Docker
(`swift:6.2-noble`; scripts in `/mnt/project-files/swift-restart/linux-scratch-build/`). Anything
touching SQLite3 or SwiftUI is verified only by macOS CI.

## 4. Parity harness facts that cost time before

- **Timestamps.** A timestamp that the run wrote is compared by form only, and it must not equal a
  seed timestamp. `{{today}}` in a corpus stands for the recorder's today (Europe/Brussels).
- **Query strings follow Node `querystring` rules.** A repeated key becomes an array, and the
  routes read it comma-joined (`InProcessRequest.query`, `TransactionsArea.raw`). The replay
  encodes paths the way `fetch` does (`ParityTests.fetchEncoded`).
- **Rate limiters** are off during recording (`VISION_DEV=true`) and are not ported.
- **User regex** (recipient patterns) ran in JavaScriptCore until ADR-277 phase 6. It now runs
  in Swift `Regex` through `RecipientPatternRegex`, which keeps Bun's syntax errors and
  JavaScript's matching meanings; stored patterns whose matching may differ are flagged once for
  review (ADR-279).
- **`assertYmd`.** A wrong shape answers "must be in YYYY-MM-DD format". A month outside 1–12 or a
  day outside 1–31 answers "is not a valid date". Feb 30 passes.
- **The TS list count cache (2 s)** is not ported. Swift counts exactly every time.
- **Debounced jobs** (transfer reconcile, materialized-view refresh: 5 s debounce, 10 s max wait)
  never fire during a corpus recording.
- **Seed traps.**
  - An auto-created parent category takes the next free id. Pick seed ids that leave room (the
    transactions seed uses id 10).
  - A NULL `updated_at` becomes `now()`.

## 5. Status (2026-11-24)

### Merged to main (Swift serves these operations)

| PR         | Area                                                                        |
| ---------- | --------------------------------------------------------------------------- |
| #427       | Persistence: SQL functions, ledger check, typed rows, routing transport     |
| #428       | Tags (`getTags`, `createTag`), envelope, `BackendDatabase`, parity recorder |
| #429       | Settings                                                                    |
| #431       | Exchange rates (Bun rate caches revalidate on `data_version`)               |
| #433       | Parity audit: mutation corpora, repeated-query fix                          |
| #434, #435 | Accounts (list, create, update, delete, statement balance)                  |
| #436       | Categories (tree, node CRUD and merge, legacy list) + Swift MV refresh      |
| #437       | Recipients (CRUD, merge/unmerge, match patterns, JSC regex)                 |
| #438       | Transaction reads (`getTransactions` with every filter, `getTransaction`)   |
| #432       | Pure cores with recorded vectors (not wired to routes)                      |

### On this branch, not on main

- **Commit 53b88d1** (WIP) has groundwork for the planned-payments area:
  - **Fixed replay clock.** `SQLConnectionClock(wall:)` and `BackendDatabase(path:time:wall:)`.
    `BackendSession.currentInstant()` replaces the static clocks.
  - **Nested `session.transaction`.** It now nests with savepoints, as `withTransaction` does in
    `connection.ts`.
  - **Route headers.** `HandlerResult.headers` lets a route set headers, for `Idempotent-Replay`.
- **The branch is behind main.** Main has #432 and many frontend PRs (#441–#455). Merge
  `origin/main` into the branch before continuing.
- **The WIP commit is not compiled yet.** CI has not run it.

## 6. Quality requirements (definition of done for every PR)

A PR is done only when every line below holds. Report each one exactly as it was run.
Never write "should pass".

**Behaviour**

1. Every operation in the PR answers like TypeScript. Check:
   - status, envelope, body shape and key names;
   - number forms (`toNumber(toDecimal(x))`) and null versus absent;
   - error code and message wording, and which of several errors wins (the first thrown in TS
     order);
   - pagination clamps and query-array handling;
   - timestamps written with `now()`.
2. Writes leave the database in the same state TS leaves it in. That covers rows, `updated_at`,
   junction tables, side tables, `ON CONFLICT` behaviour and transaction boundaries (the same
   rollback on a failure). Debounced follow-ups (MV refresh, transfer reconcile) are ported with
   the same timing.
3. No Bun cache goes stale. Every module-level cache in TS over the area's tables either
   re-validates on `PRAGMA data_version` (see the exchange-rate and `/api/info` caches) or moves to
   Swift with the area. List them in the PR body. To find them, run
   `grep -rn "new Map\|cache" apps/node-backend/src/services` and filter to the area's tables.
4. Nothing is cut or simplified. If TS has a quirk or a bug, Swift keeps it and the PR lists it
   under "Residual risk". Fixing it needs Tor's yes, and then lands in both backends.

**Proof**

5. The area corpus (`<area>.json`) has hand-written steps for:
   - every operation and every validation branch, including a bad id, a repeated key, an empty
     value, wrong types and out-of-range values;
   - every 404 and 409;
   - one happy path per write, with reads after each write that show the new state.
6. The mutations corpus (`<area>-mutations.json`) follows section 6b: at least 200 seeded random steps (400 with writes), a tenfold stress run in CI before merge, and Layer B vectors for every non-trivial pure helper. They mix
   mutated bodies, random queries (`randomQuery` over all the route's keys) and writes aimed at
   random ids, with reads in between.
7. A today-dependent answer uses the fixed clock (section 8), never a corpus that only passes on
   the recording day.
8. The macOS `swift` CI job is green: build plus `swift test`, with both corpora replayed and 0
   differences. The former TS-side checks on recorder files (prettier, eslint, `typecheck:scripts`)
   are retired with the recorder; run `vision-native-lint` instead.

**Code**

9. Types follow ADR-252: entity ID types, typed rows, no raw `[String: Any]`. `// lint:allow`
   appears only with a reason.
10. SQL is copied from the compiled Kysely query, with the same joins, order and arguments. Shared
    SQL lives in one place (see `TransactionWhere.swift` and `AccountBalanceSQL.swift`).
11. Each type or function names its TS counterpart in its doc comment (`/// \`formatTransaction\``),
    so a reviewer can diff the two.
12. Nothing new in CI. No new package dependency. Persistence contracts are unchanged.

**Paperwork**

13. `docs/architecture/native-app.md` gets a paragraph on the area, and the page `date` is bumped.
14. The PR body follows the template. Verification lists the corpora with their step counts and
    the CI run. Residual risk lists the known differences and the parts not ported.
15. After the merge, add one dated line to `/mnt/project-files/swift-restart/plan.md`, or to
    section 5 of this page.

## 6b. Differential fuzzing and working technique (required)

Every area is proven equal to TypeScript in two ways. The first is hand-written cases, which cover
what you thought of. The second is differential fuzzing: seeded random inputs run through
TypeScript and Swift, with the answers compared exactly, which covers what you did not think of.
Both are required. A PR without fuzzing is not done.

### Layer A: route-level fuzzing (every area, committed, replayed in macOS CI)

- **Where (historical, ADR-280).** The `<area>-mutations` entries were built in
  `scripts/native-parity.ts` with the tools of `scripts/lib/nativeParityMutations.ts`; both are
  deleted and the committed corpora are frozen. The tools were:

  | Tool                                  | What it does                                                               |
  | ------------------------------------- | -------------------------------------------------------------------------- |
  | `Random(seed)`                        | seeded generator: `next`, `int`, `chance`, `pick`                          |
  | `mutate`, `mutateSome`                | replace, drop, add, retype or nudge one to three fields of a body          |
  | `mutatedSteps(random, steps, copies)` | mutants of every hand-written step that has a body                         |
  | `randomQuery(random, keys)`           | random query strings over the route's keys, with repeats                   |
  | `randomText`, `randomValue`           | hostile strings and values (Unicode, whitespace, numbers as text, nesting) |

- **Seed.** Give each area a fixed hexadecimal seed of its own (for example `0x7a11` for
  transactions). Never change it in a later PR, or the corpus churns.
- **Size.** Use at least 200 steps for a read-only area and at least 400 for an area with writes.
  Steps include:
  - mutated copies of every hand-written body (3 copies each);
  - random list queries over every key the route reads, including keys that are not filters;
  - writes aimed at random ids: existing, deleted, `0`, `-1`, `abc`, `1e3`, huge numbers;
  - after every few writes, a list and a single read, so a wrong stored state shows up as a
    difference;
  - a delete or merge now and then, so later steps run against changed data.
- **Record (retired, ADR-280).** Both corpora used to be recorded with `bun run native:parity`.
  Edit a frozen corpus by hand when behaviour changes on purpose, and add the test arguments in
  `ParityTests.swift`.
- **Stress run before the PR.** Temporarily raise the step count tenfold (for example 2,000 to
  4,000 steps) with a second seed. Push it to the draft PR and let macOS CI replay it. Once it is
  green, drop back to the committed size, and report both runs in the PR body ("stress run: N
  steps, seed S, 0 differences, CI run <link>"). This adds no CI job and no lasting CI time.

### Layer B: pure-function fuzzing (any non-trivial pure helper)

Use this layer for date stepping, recurrence grammar, loan schedules, money rounding, tolerance
checks, number and text parsing, CSV quoting, sorting and hashing.

- Keep the helper pure (no database), so it can be called directly.
- Add a JSONL vector file under `apps/native/parity/plans/`. It was recorded by
  `scripts/native-plan-parity.ts`, which ADR-280 deleted; the files are frozen and edited by hand.
- Each line is one input and the TS answer (or the message TS threw). Use three kinds of input:
  - cases lifted from the TS unit tests;
  - hand-written edges: the empty string, whitespace, Unicode case, month ends, leap days, DST
    days, years 0001 and 9999, ±0, NaN, huge numbers, a rounding tie at .5;
  - generated random inputs.
- Add a Swift test that replays the file and expects 0 differences.
- Committed files stay small. The plan corpora were kept under 1 MB each by thinning them while
  keeping every distinct kind of outcome.
- **Large run.** Run at least 10,000 generated cases (50,000 or more for arithmetic or date code)
  through the Linux Docker scratch package:
  - start the daemon: `nohup dockerd > /tmp/dockerd.log 2>&1 &`;
  - pull the image: `docker pull swift:6.2-noble`;
  - build and test with the scripts in `/mnt/project-files/swift-restart/linux-scratch-build/`
    (`assemble.sh`, `build.sh`).

  Report the result as "Linux container", never as CI. #432 did 12,601 to 80,000 cases per part
  this way.

### Rules when a difference shows up

1. **A difference is a Swift bug** until the TS code proves otherwise. Fix the root cause in Swift.
2. **Never edit a recorded corpus by hand.** Never loosen the comparison in `ParityTests.swift`,
   and never drop a failing step. If TS answers differently on another run (time, tie order,
   randomness), make the input deterministic: fixed clock, unique sort keys in the seed, seeded
   randomness. Leave the comparison as it is.
3. **If TS itself is wrong,** Swift still copies it. List it under "Residual risk" and ask Tor
   whether to fix it in both backends.
4. **Every difference found goes in the PR body** under "Verification": the step, the cause and
   the fix. #433 found the repeated-query difference this way.

### Working technique (how the earlier areas were done)

1. **Read before writing.** Read the whole route, service, repository, row schema and helper
   chain. Write a short notes list:
   - every error message, and the order its check runs in;
   - every default;
   - every coercion (`Number()`, `parseInt`, `||` versus `??`, `String()`, `.trim()`,
     `.toUpperCase()`, `.slice` on UTF-16);
   - every SQL statement, and the transaction boundaries.
2. **Record the TS corpus first** and read the answers before writing Swift. The recorded
   answers are the spec. Anything surprising in them is a quirk Swift must copy.
3. **Know the JavaScript traps.**
   - Truthiness: `0`, `""` and `NaN` are falsy.
   - `Number("")` is `0`. `parseInt` takes leading digits.
   - JSON number output: `-0` prints as `0`; `1e21` switches to exponent form. Use
     `WireValue.number(...).envelopeValue`.
   - decimal.js runs at precision 30 with ROUND_HALF_EVEN (`PrecisionDecimal`).
   - Express query arrays.
   - zod issue order follows the schema shape. Loose objects pass unknown keys through, strict
     objects reject them.
   - `Date` accepts Feb 30.
4. **Reuse before writing.** Check the existing helpers first:
   - `TransactionsArea` query helpers: `raw`, `optionalId`, `ymd`, `single`, `idList`, `flag`;
   - `IntegralDouble`, `TextWhitespace`, `NumberText`;
   - `Zod`, `RequestID`, `AccountsArea.latestRatesToEur` and `convert`;
   - `SQLTimestamps`, `TransactionWhere`, `AccountBalanceSQL`.
5. **Copy SQL from the compiled Kysely query,** never from memory. Bind the arguments in the same
   order.
6. **Review before pushing.** Put the Swift file and the TS file side by side and walk every
   branch. Then run `vision-native-lint` and prettier.
7. **Read CI failures from the first differing step label** in the `swift` job log
   (`<area> step N: METHOD path: response.x: want != got`). Fix that cause, push, and repeat.
8. **Report exactly what was run.** "macOS CI green, run <link>, 2 corpora, 0 differences" is a
   report. "Should pass" is not.

## 7. Everything left, in order

There are 197 generated client operations to go (231 in the client, 34 ported). There are also
the hand-written multipart and SSE operations, the background jobs and the final switch.

The order follows dependencies: an area moves only after the areas it calls. Each phase is one PR,
or a few PRs where marked. Tick the boxes as PRs merge.

### P10 Planned payments (7). Details in section 8.

- [x] 10a `getPlannedTransactions`, `getPlannedTotals`, `getPlannedMatchSuggestions`,
      `executePlannedTransaction`, `deletePlannedTransaction`
- [x] 10b `createPlannedTransaction`, `updatePlannedTransaction` (loan schedule)

### P11 Transaction writes and attachments

TS: `routes/transactions.ts`, `transactionService.ts`, `transactionRepository.ts`,
`deduplication.ts`, `plannedMatchService.autoLinkTransactions`, `accountLifecycleLock.ts`,
`plannedExecutionGuard.ts`, `routes/attachments.ts`, `attachmentService`.

- [x] `createTransaction`. Covers the manual-v3 dedup hash and claims (`manualAmountIdentity`
      ROUND_HALF_UP to 4 dp), auto-link to planned payments (setting `autoClearPlannedOnMatch`), and
      the 409 with conflict details.
- [x] `updateTransaction`. Covers the hand-written explicit-null PATCH, recipient and category name
      resolution, `sanitizeUpdateFields`, the account lock "Reopen the account before changing its
      ledger balance", and tags.
- [x] `deleteTransaction`. Covers the planned guard 409 and best-effort attachment file unlink. Pass
      the attachments directory into `BackendDatabase` next to `resume(databasePath:)`; the app knows
      it as `layout.attachments`.
- [x] The debounced transfer reconcile (`transferReconciliationService.scheduleReconcile`: 5 s
      debounce, 10 s max wait), in `Areas/TransferReconciliation.swift` (`LedgerFollowUps`). It
      then runs the aggregation refresh: the MV refresh and the 1 s debounced forecast-cache clear.
- [x] `getTransactionAttachments`, `downloadAttachment` (binary), `deleteAttachment` (#460).
- [x] The hand-written multipart `uploadAttachment` (P11, `MultipartParts` parses the form; the
      recorder's `multipart` step and `{{uuid}}` token carry the corpus; a UUID the request sent
      is recorded as it is).

### P12 Transfers and bulk

- [x] `markTransfer` (mark and unmark), and transfer suggestions if the client reads them
- [x] `bulkUpdateTransactions`, `bulkDeleteTransactions`, `bulkTagTransactions`
      (`transactionBulkService.ts`)

### P13 Exports

- [x] `exportTransactionsCsv`, `exportTransactionsJson`, and `bulkExportTransactions` (file
      answer plus `x-exported-count`). The byte-exact CSV quoting is compared in the corpus.

### P14 Account operations that wait on transactions

- [x] `setAccountOpeningBalance`, `reconcileAccount`, `closeAccount`, `previewAccountMerge`,
      `mergeAccounts`. Merge repoints transactions, planned rows and recipients with
      `repointAccount`.

### P15 Splits (10)

- [x] `getSplitsByTransaction`, `createSplitBatch`, `createBulkSplits`, `getSplitsOwed`,
      `getSplitOwedByRecipient`, `exportSplitsOwedCsv`, `paySplit`, `settleSplit`,
      `settleAllSplitsForRecipient`, `deleteSplit` (`routes/splits.ts`)

### P16 Bank imports

The pure cores for these are already on main (`BankImport`, `Workbook`, from #432).

- [x] Parsers: `getCustomParsers`, `createCustomParser`, `updateCustomParser`,
      `deleteCustomParser` (`parserConfigRoutes.ts`)
- [x] Batches: `getImportBatches`, `deleteImportBatch`, `previewImportBatch`, `overrideImportRow`,
      `overrideImportRowCategory`, `commitImportBatch` (`importBatchRoutes.ts`)
- [x] Uploads: `importCsv`, `importCsvCustom`, `importCsvStream`, `importRecipients`,
      `importCategories` (`Areas/ImportUploads.swift`, the corpora `importUploads` +
      `importUploads-mutations`; `RoutingAPITransport.stream` feeds a ported SSE stream to the
      reader in one chunk). `runImportPipeline`'s commit tail (reconcileTransfers,
      forecast-cache clears, MV refresh) and the rollback tail run through
      `LedgerFollowUps.afterImportCommit` and `afterImportRollback`.
- [x] `getSupportedAdapters`, `getInfoBanks`, `getRecurringPatterns` (`Areas/Info.swift`;
      the corpus area is `info`, recorded on the fixed clock because `recurring-patterns` reads
      `sub_interval(today(), '3 years')`)

### P17 Portfolio core and prices

- [x] Investments: `getInvestments`, `createInvestment`, `updateInvestment`, `deleteInvestment`,
      `getInvestment`, `getInvestmentSummary`
      (the reads are ported in `Areas/Investments.swift` with the corpus
      `investments-mutations`; `getInvestment` landed with the exposure reads in
      `Areas/Exposure.swift`. The three writes were ticked here before they were ported; they
      landed in P29, `Areas/InvestmentWrites.swift`, with the `investmentWrites` (84 steps) and
      `investmentWrites-mutations` (484 steps, seed `0x1e57`) corpora)
- [x] Portfolio transactions: `getInvestmentTransactions`, `createInvestmentTransaction`,
      `updatePortfolioTransaction`, `deletePortfolioTransaction`, `getBulkPortfolioTransactions`,
      `bulkRetagPortfolioTransactions`
- [x] Prices: `refreshInvestmentPrices`, `listInvestmentProviders`, `getInvestmentPriceHistory`
      (Yahoo client, price cache, provider registry, backfill; the pure `Prices` core is on main).
      The transaction-triggered quote refresh (`refreshQuotesForInvestment` of
      `quoteBackfillService.ts`) is `Prices/QuoteBackfill.swift`: the portfolio transaction
      create, update and delete routes start it without waiting. The service's scheduled
      backfills belong to `startup/warmup.ts` below.
      Provider answers are stubbed with the corpus `fetch` map.
- [x] Exposure: `getPortfolioExposure`, `upsertPortfolioExposureSources`,
      `getPortfolioExposureClassifications`, `savePortfolioExposureClassifications` (ADR-267: manual
      edits win over re-imports)

### P18 Portfolio imports (13 plus 2 uploads)

The reconciliation planner is on main (#432).

- [x] Parsers: `getPortfolioParsers`, `createPortfolioParser`, `updatePortfolioParser`,
      `deletePortfolioParser`
- [x] Batches: `getPortfolioImportBatches`, `getPortfolioImportBatch`,
      `deletePortfolioImportBatch`, `previewPortfolioImportBatch`,
      `portfolioImportRowInvestmentOverride`, `portfolioImportRowsInvestmentOverride`,
      `commitPortfolioImportBatch`
- [x] Reconciliation: `previewPortfolioImportReconciliation`, `commitReviewedPortfolioImports`
- [x] Uploads: `portfolioImportCsvCustom`, `portfolioImportCsvStream` (hand-written)
- [x] Probe: `probePortfolioImport` (hand-written; ported in P29,
      `Areas/PortfolioImportProbe.swift`, `portfolioImportProbe` corpus; the IBKR funding workbook,
      XLS or XLSX, since 2026-12-22 through `Workbook/StatementWorkbook.swift`)

### P19 Portfolio-dependent figures

- [x] `previewAccountPortfolioLots`, `getAccountTotals`, `getPortfolioSummary`,
      `getPortfolioPerformance`, `getPortfolioPerformanceByBroker`, `getNetWorth`,
      `getNetWorthByAccount` (`routes/info/*`, ADR-216/217 server-owned totals)

### P20 Aggregations (12) and the forecast

- [x] `getMonthlySummary`, `getAverageVsCurrent`, `getBankBalances`, `getCategoryPivot`,
      `getRecipientPivot`, `getTagPivot`, `getRecipientInsights`, `getRecipientByYear`, `getSankey`
- [x] `getCashflowForecastMethods`, `getCashflowForecastRolling`, `getCashflowForecastAccuracy`.
      These include the Monte Carlo job `jobs/refreshCashflowForecastMc.ts`. The pure `Forecast` core
      is on main. Seeded randomness must match TS exactly.

### P21 Info, insights and small areas

- [x] `getTransactionCount`, `getInsightsDigest`, `getInsightsCount`, `dismissInsight`,
      `getDeductionCandidates`
- [x] Saved charts: `getSavedCharts`, `createSavedChart`, `updateSavedChart`, `deleteSavedChart`
- [x] Cross-workspace: `computeRebalance`, `computeCommitmentAwareCash`
- [x] Reports: `generateNativeReportPDF` (`POST /api/reports/{type}`; ported in P29,
      `Areas/Reports.swift` and `Reports/ReportData.swift`, `reports` corpus)

### P22 Belgian tax

The pure `Tax` core is on main.

- [x] `computeBelgianTax`, `getBelgianTaxOverview`, `getBelgianTaxDashboard`,
      `getBelgianPortfolioTaxDashboard` (`belgianTax*.ts`, `belgianPortfolioTax.ts`)
      (P22, `Areas/BelgianTax.swift` + `Tax/BelgianTaxDashboard.swift`; the inflation service
      stays with the P27 background work)

### P23 Analysis (25)

The pure `Analysis` core (formulas, SQL rules) is on main.

- [x] Run: `executeAnalysis`, `cancelAnalysis`, `drillAnalysis`,
      `executeAnalysisPivot` (P23, `Areas/AnalysisExecutionArea.swift` +
      `Analysis/AnalysisExecutor.swift`, `Analysis/AnalysisFinancialDatasets.swift`,
      `Analysis/AnalysisPivot.swift`, `Analysis/SavedAnalysisRuns.swift`; the
      `analysisExecution` corpus. The SQL sandbox stays synchronized with
      `tools/analysis-sandbox.js` (packaging/AGENTS.md); its execution core is ported
      (`Analysis/AnalysisSandbox.swift`, pinned by the `analysis-sandbox.jsonl` plan
      corpus), and the executor now copies the named views in-process — the
      child-process slot and its queue do not arise. `benchmark-history` (chart fetched
      before the session) and scenario-model joins are ported (Astra audit-102 #51, #55,
      2026-12-14).
- [x] Extensions: `evaluateAnalysisExtension` (P23, `Areas/AnalysisExtensionsArea.swift` +
      `Analysis/AnalysisExtensions.swift`, `Analysis/AnalysisWorkbench.swift`; the
      `analysisExtensions` corpus: the six operations — the preparation steps, the calendar
      comparison, scenarios, sensitivity, goal seek and the formula model — each through the
      route's own schema and error surface. The formula engine itself was already ported with
      the pure cores; the workbench pipeline applies for the formula-model operations, and the
      dispatcher shapes the `formulas` answer's columns, window and coverage)
- [x] `getAnalysisCatalog` (P23, `Areas/AnalysisCatalog.swift`; the static catalog answer,
      recorded as the `analysisCatalog` corpus).
- [x] Saved: `runSavedAnalysis` (P23, `Analysis/SavedAnalysisRuns.swift`: the run
      bookkeeping, `runtimeRequest` over the stored definition, the workbench and
      formula-model finalization of the stored result; the `analysisExecution` corpus's
      saved-run steps)
- [x] Saved reads: `listSavedAnalyses`, `getSavedAnalysis`, `deleteSavedAnalysis`,
      `listSavedAnalysisVersions` (P23, `Areas/SavedAnalyses.swift`; the `analysisSaved`
      corpus)
- [x] Saved writes: `createSavedAnalysis`, `updateSavedAnalysis`, `restoreSavedAnalysisVersion`
      (P23, `Areas/SavedAnalyses.swift` + `Analysis/VisualCompiler.swift`,
      `Analysis/DefinitionContract.swift`, `Analysis/ScenarioModel.swift`; the
      `analysisSavedWrites` corpus. The definition contract validation covers the corpus's
      issue classes; the definition-level superRefines (duplicates/references) and the
      scenario schema's structural issues stay with the full contract port)
- [x] AI proposals: `generateAnalysisProposal` (ported in P29, `Areas/AnalysisProposals.swift`
      `registerGenerate`, over the P25 Ollama client with `format: "json"`; the
      `analysisProposalGenerate` (40 steps) and `analysisProposalGenerate-mutations` (248 steps,
      seed `0x9e0a`) corpora. A proposal that leaves the definition unbuildable fails in the
      preview's `__buildDefinition` with a ZodError dump or an engine TypeError text that the
      shared preview port does not reproduce; those answers are not pinned)
- [x] AI proposals: `previewAnalysisProposal`, `applyAnalysisProposal` (P23,
      `Areas/AnalysisProposals.swift`; the `analysisProposals` corpus over a saved analysis the
      real create service seeded: the pointer walk, the version checks and the schema rejections)
- [x] Monitors: `checkAnalysisMonitor` (P23, `Analysis/AnalysisMonitorChecks.swift`:
      the lease claim, the saved-analysis inspection through the ported run, the
      threshold classification and the dossier evidence hash, the observation state
      machine with its notification; the `analysisMonitors` corpus's check steps).
      The scheduler's 60-second tick of `startup/analysisMonitorScheduler.ts` is
      app-level startup wiring that starts one catch-up then bounded local checks
      (`checkDueAnalysisMonitors` is ported for it); the interval attaches with the
      native startup loop sub-phase.
- [x] Monitors: `listAnalysisMonitors`, `createAnalysisMonitor`, `patchAnalysisMonitor`,
      `deleteAnalysisMonitor`, `listAnalysisMonitorObservations`,
      `listAnalysisMonitorNotifications`, `readAnalysisMonitorNotification` (P23,
      `Areas/AnalysisMonitors.swift`; the `analysisMonitors` corpus. The production error
      handler answers the service's decorated plain errors generically — Bad Request /
      Not Found / the threshold pattern's 500 — which the corpus pins)

### P24 Research and markets

Complete on the P24 branch: all eight sub-phases (watchlist, market lookup, provider keys,
dossiers, research reads + scorecard, macro routes, portfolio forecast and mappings) are
ported and corpus-pinned, every operation in-process and replayed by `ParityTests`.

Notes for that stack, from the P24 branch's pass over it:

- All eight adapters are wired in `providerRegistry.ADAPTERS`, but the five keyed ones
  (twelve_data, finnhub, fmp, alpha_vantage, fred) are dropped from every chain while no
  key is configured, and a parity corpus cannot carry a key (the recorder's stubs pass no
  cookies and the Swift replay reads `ProcessInfo`), so the corpora can pin the keyless
  paths only: Yahoo for search/chart/analyst/news (and the scorecard's fundamentals merge,
  which reduces to Yahoo alone keyless), Eurostat and DBnomics for the macro routes.
- The pure `PortfolioProjection` core of `researchPortfolioForecast` is already Swift
  (`Forecast/PortfolioProjection.swift`); what the route adds is its own input assembly
  (ADR-081's risk/drift decoupling over the portfolio core and the forward analyst
  inputs) and the on-demand, unpersisted response.
- The quota governor writes `provider_quota` rows and `provider_health` records, so its
  corpus steps need the same fixed-clock discipline the insights area uses for its
  caches.

- [x] Market: `marketQuote`, `marketNews`, `marketChart`, `marketSearch`
      (`Areas/MarketLookup.swift` + the Yahoo client's `search`/`quoteSummary`)
- [x] Research: `researchSearch`, `researchChart`, `researchScorecard`, `researchAnalyst`,
      `researchNews` (the fifth P24 sub-phase: `Areas/ResearchReads.swift` over
      `Research/ResearchStack.swift` — the cache, the quota governor over `provider_quota`,
      the capability map, the adapter registry (the five keyed providers ported 2026-12-14 in
      `Research/KeyedResearchAdapters.swift`, Astra audit-102 #70), the race-to-first aggregator, and the pure scorecard
      engine; the `research` corpus, 23 steps). The crumb-dependent analyst and scorecard
      merges stay degraded on both sides, as the market corpus's quotes do.
  - [x] `researchMacroSearch`, `researchMacroSeries` (P24, `Areas/ResearchMacro.swift` over
        `Research/MacroCatalog.swift`: the curated catalog search union, the provider-pinned
        series fetch, the JSON-stat and DBnomics parsers with their range trim; the
        `researchMacro` corpus, 18 steps over the stubbed Eurostat/DBnomics URLs)
  - [x] `researchPortfolioForecast` (P24, `Areas/ResearchForecast.swift`: the route's input
        assembly over the already-ported `Forecast/PortfolioProjection.swift` core — the
        cross-field schedule and goal rules, the portfolio summary, the snapshots and the
        forward view through the aggregator; the `researchForecast` corpus, 10 steps over a
        seeded portfolio)
- [x] Mappings: `researchListMappings`, `researchResolveMappings`, `researchSaveMappings`,
      `researchDeleteMapping`, `researchAuditMappings` (P24, `Areas/ResearchMappings.swift`:
      the table CRUD over `instrument_provider_map`, the resolve walk with its held and stored
      pre-seeds and live proposals, and the audit's quote comparison; the `researchMappings`
      corpus, 32 steps)
- [x] Mappings: `researchListMappings`, `researchResolveMappings`, `researchSaveMappings`,
      `researchDeleteMapping`, `researchAuditMappings` (P24, `Areas/ResearchMappings.swift`:
      the table CRUD over `instrument_provider_map`, the resolve walk with its held and stored
      pre-seeds and live proposals, and the audit's quote comparison; the `researchMappings`
      corpus, 32 steps)
- [x] Provider keys: `researchListProviderKeys`, `researchSetProviderKey`,
      `researchClearProviderKey` (`Areas/ResearchProviderKeys.swift`). Never log or record
      real keys.
- [x] Watchlist: `getWatchlist`, `addToWatchlist`, `updateWatchlistItem`, `deleteWatchlistItem`
      (`Areas/Watchlist.swift`; `getWatchlistItem` is not in the native client's allow-list)
- [x] Dossiers: `listResearchDossiers`, `createResearchDossier`, `getResearchDossier`,
      `updateResearchDossier`, `deleteResearchDossier`, `listResearchDossierVersions`,
      `restoreResearchDossier`, `exportResearchDossiers`, `exportResearchDossier`
      (`Areas/ResearchDossiers.swift`)

### P25 AI

The backend is Ollama (ADR-229). The Apple Foundation Models helper `vision-apple-ai` is already
Swift (ADR-246).

- [x] Model: `getAiStatus`, `getAiModels`, `getAiModelFit`, `warmAiModel`, `releaseAiModel`
      (P25, `Areas/AiModels.swift` over `AI/OllamaClient.swift` + `AI/ContextTuner.swift` +
      `AI/AppleFoundation.swift`; `getAiModelFit`'s machine-dependent answer is pinned by
      `AiModelTests`, the `aiModels` corpus pins the rest. JSON `POST /api/ai/chat` is not in
      the native client's allow-list and stays on Bun, like `getWatchlistItem`.)
- [x] Conversations: `getAiConversations`, `createAiConversation`, `getAiConversation`,
      `updateAiConversation`, `deleteAiConversation`, and the SSE `aiChatStream`
      (P25: the conversation CRUD — `Areas/AiChat.swift` + `AI/AiChatRepository.swift`, the
      `aiConversations` corpus; the chat sub-phase adds `AI/Chat/` — the turn orchestrator, the
      prompt shaping, the tuned request plan and the tool dispatcher over the already-ported
      area engines — with the `aiChat` corpus recording the raw SSE text under a fixed clock.
      The P25 fuzzing task added the `aiConversations-mutations` (466 steps), the
      `aiModels-mutations` (230 steps) and the `aiChat-mutations` (465 steps) corpora over
      these three areas; the research sub-phase's fuzzing pass added the
      `aiResearchDocuments-mutations` (380 steps, mutated multipart fields, file names,
      content types and bytes) and the `aiResearch-mutations` (380 steps, mutated request,
      resume and scope bodies over the seeded jobs) corpora — the public research modes
      stay on their validation errors there, so no job the corpus runs calls an unstubbed
      provider.)
- [x] Research AI: `listAiResearchDocuments`, `createAiResearchDocument` (multipart),
      `deleteAiResearchDocument`, `createAiInvestigation`, `getAiInvestigation`,
      `deleteAiInvestigation`, `resumeAiInvestigation`, `cancelAiInvestigation`
      (P25: `Areas/AiResearchDocumentsArea.swift` over `AI/AiResearchDocumentRepository.swift`
      and `Areas/AiInvestigationsArea.swift` over `AI/Chat/AiInvestigationService.swift` +
      `AI/AiInvestigationRepository.swift`; the `aiResearchDocuments` corpus (18 steps) and the
      `aiResearch` corpus (34 steps) record under the fixed clock against the stubbed loopback
      Ollama, the seeded jobs carry fixed ids because a created job's masked id never reaches a
      later step's path, and the jobs the routes start run beside the answered row the way the
      Bun background task does by the time the next request reads the job.)

### P26 Admin

- [x] `adminDatabaseVacuum`, `adminGetTableSchema`, `adminGetTableRows`,
      `adminMutateTableRows` landed (`Areas/AdminDatabase.swift`, the dbEditor port; the
      `adminDatabase` corpus, 62 steps, and its mutations corpus, 523 steps).
      `adminDatabaseStats` is ported in the same file but corpus-exempt, like
      `getAiModelFit`: it reports the host's own file and dbstat bytes, so
      `AdminDatabaseTests` pins it instead (prettySize, the counts, the bookkeeping, the
      sort). The dbEditor's 60 s table-meta memo is not ported (no DDL at runtime; every
      call reads the live catalog, so the allowlist is only fresher); `withReadSnapshot`'s
      query_only connection is the actor's serialized session; `lockAccountFundingGraph`
      is the batch's own `BEGIN IMMEDIATE`, as in TypeScript.
- [x] `adminListEndpoints`, `adminMetricsRequests`, `adminProvidersHealth`,
      `adminProviderProbe` (`Areas/AdminMonitoring.swift`, the provider list and probe over
      `providerHealthService.ts`, the request metrics, the manifest). The `adminProviders`
      corpus (15 steps) and its mutations corpus (210 steps) pin the health list and the
      probe; `adminMetricsRequests` and `adminListEndpoints` are corpus-exempt, like
      `adminDatabaseStats`: the metrics carry wall-clock latencies and the manifest reports
      the mounted app, so `AdminMonitoringTests` pins their math and shape instead. The
      probe of a keyed provider with its key configured runs the adapter's own call
      (audit-102 #70); the metrics and manifest report the in-process backend's own plane, not
      Bun's.

### P27 Background work owned by Bun today

Port each item with the area that owns its tables, and tick it here. Each one must run exactly once
when both runtimes are alive.

First sub-phase done: the two shared helpers are in Swift with recorded vectors
(`Startup/StartupJobs.swift` + `parity/plans/startup.jsonl`, 110 scenarios,
`StartupPlanParityTests`). `createDailyJob` keeps the settings-store checkpoint
(`daily_job_<name>`) and injects the store and clock; `prepareViewsAfterBackfill` keeps
the prepare/backfill/refresh ordering. The warmup wiring and the items below pick them
up. Note: the retired `native:parity-plans -- --check` reported four older corpora as stale
(analysis-formulas, bank-import, belgian-tax, forecast); that staleness already exists at
the P26 branch head without any P27 change. (The `prices` corpus was stale the same way;
its fix is the fifth sub-phase below, not a re-record.)

Sixth sub-phase done: the warmup scheduler's decision core is in Swift with recorded
vectors (`Startup/WarmupScheduler.swift` + `parity/plans/warmup.jsonl`, 331 scenarios,
`WarmupPlanParityTests`). The pure rules were extracted from `startup/warmup.ts` into
`startup/warmupGates.ts` (the warmup module's Express-bound imports keep the recorder
out of it, the same split the import-prune sweep took): the per-investment live-config rule,
the stored-price gate, the launch immediate/deferred-Kinesis split, the persist filter, and
every scheduled tick's policy gate — the startup outbound gates with their skip reason, the
twelve-hour FX/inflation tick, the hourly quote tick, the launch price dispatch, and the two
daily jobs' due checks. The warmup effects (the fetches, cache clears and writes behind the
on-duty gates) and the boot wiring that schedules the intervals and the `DailyJob`s are the
app-side work that follows; nothing that ran a fetch changed behaviour on the Bun side.

Ninth sub-phase done: the nightly cashflow-forecast MC refresh is in Swift (the extension of
`Forecast/CashflowForecastRoutes.swift`: `activeUserIds` and `refreshNightlyMc` over the
already-ported `computeMonth` with `_forceCache`; the compute is pinned by the forecast corpus
and its route tests, the warmup's call of the job by the `warmup-run` corpus). The info caches
resolve as a non-port: `warmInfoCaches` warms TTL response caches in front of the Express
routes, and the in-process backend has no response plane to cache — the same ADR-270 decision as
the forecast payload memo; the `WarmupEffects.warmInfoCaches` adapter will be a documented no-op.
The research-key hydrate was already done (the Swift `Areas/ResearchProviderKeys.swift`
hydrates from the table when the backend is built).

Tenth sub-phase done: the Belgian inflation orchestration is in Swift with recorded runs
(`Tax/BelgianInflationService.swift` + `parity/plans/inflation-rates.jsonl`, 23 scratch-database
scenarios, `InflationRatesParityTests`): `getInflationRates`' decision layers (the memory-cache
freshness rule, the `belgian_inflation_rates` load/save, the mode splits, the single-flight
background refresh), the Statbel/Eurostat fetch with its retries and the provider-health
events, and `warmInflationCache` (`warmCache`), all over injected collaborators and the
`BelgianInflationState` cache. The TypeScript side takes them as `InflationRunDeps` (an
optional defaulted second parameter of `getInflationRates`/`warmInflationCache` with the
production collaborators as defaults, `loadFromDatabase`/`saveToDatabase` taking the executor,
the load validating with `checkRows` itself), and the recorder's scratch executor now runs the
`VisionWritePlugin`, so a bound number reaches a DECIMAL_TEXT column as canonical text exactly
as in production. The warn throttle only shapes log output and does not port. The real
`WarmupEffects.warmInflationCache` adapter and the boot hookup land with the warmup wiring
sub-phase at the end of the stack.

Fourteenth sub-phase done: the warmup wiring is in Swift (`Startup/WarmupAdapters.swift` +
the `RuntimeSupervisor` hookup). The real `WarmupEffects` bind every now-ported service —
the materialized-view preparation and refresh, the one-time transfer backfill, the import
prune, the network probe and the policy JSON, the exchange-rate warm, the inflation warm and
clear, the FX backfill with its repair flag, the Kinesis sanitize, the portfolio snapshots,
the three quote-backfill jobs, the startup live-price refresh, and the nightly forecast
recompute — over the Task-backed scheduler, the three daily jobs on the `user_settings`
checkpoint store, and `WarmupAdapters.startWarmup`, the one-call `runWarmupTasks`. The two
recorded non-ports are documented no-ops (`warmInfoCaches`, the ADR-270 response-plane
decision; `clearExchangeRateCache`, the rate cache the Swift backend keeps none of). The
broker-split snapshot wrapper followed on 2026-12-23. The boot hookup runs the warmup
exactly once: `SupervisorConfiguration.inProcessWarmup` fires once per process, and the app
wires it to `startWarmup` over its in-process connection. Since P29 (ADR-272) no launch starts a
compiled backend, so the Swift app always owns the warmup. P27 is done.

Thirteenth sub-phase done: the quote backfill entry points are in Swift
(`Prices/QuoteBackfillJobs.swift` — `backfillHistoricalAssetQuotes`,
`refreshActiveHoldingQuotes` and `backfillHoldingGaps` over the all-investments holding-window
loader, the stored-date read, the pure gap decision and `forEachConcurrent`'s work queue, plus
the batched `cleanupStaleQuotes`; the per-investment core's `backfillInvestmentQuotes` gained
the `force` option the gap walk needs). The TypeScript side is untouched, as directed: the
provider fetch half these jobs orchestrate was already ported and corpus-pinned as
`PricesArea.historicalPoints` (the `prices` corpus), the live-price startup half's pieces are
likewise ported (`PricesArea.livePricesDetailed`, `WarmupScheduler.splitStartupPriceRefresh`),
and `quoteBackfillService.ts`'s `priceProviderService.ts` import keeps the recorder out of it
anyway — so no new corpus was recorded; `QuoteBackfillTests.scheduledJobsHealGapsBackfillAnd-
RefreshHoldings` exercises the three jobs end-to-end over a migrated database instead, and a
recorded quote-backfill corpus is the follow-up once the service is recorder-safe (the
registry-split precedent). The real `WarmupEffects` adapters and the runtime-supervisor boot
hookup land with the warmup wiring sub-phase at the end of the stack.

Twelfth sub-phase done: the portfolio performance snapshots are in Swift with recorded runs
(`Portfolio/SnapshotBuilder.swift` + `SnapshotWalk.swift` + `SnapshotStore.swift` +
`parity/plans/snapshots.jsonl`, 16 scratch-database scenarios, `SnapshotParityTests`): the
full `computeDailySnapshots` day walk — the seven compiled query result sets, the per-day
transaction ordering, the custody projection over sells and asset transfers/adjustments
with the consumed-lots FX-neutral stripping, the running invested/value/sleeve accumulators,
the non-unit fixed-income accrual and real-estate appreciation, the inflation compounding,
the spike sanitisation and the post pass — plus `computeAndStoreSnapshots`' atomic replace
(the delete and the 500-row batched upserts in one transaction). The TypeScript side takes
its collaborators as injected options (a `SnapshotRunDeps` client on
`computeDailySnapshots`, optional client/executor deps on `computeAndStoreSnapshots`, an
optional client on `getRowsForPortfolioMath`, the defaults the production ones). The
`portfolioPerformanceSnapshotService.ts` wrapper (the broker-split aggregation and today's
`portfolio_broker_snapshots` row over the summary) followed on 2026-12-23 in
`Portfolio/SnapshotHistory.swift`; the real
`WarmupEffects.portfolioPerformanceSnapshots` adapter and the boot hookup land with the
warmup wiring sub-phase at the end of the stack.

Eleventh sub-phase done: the portfolio FX backfill is in Swift with recorded runs
(`Areas/FxBackfill.swift` + `parity/plans/fx-backfill.jsonl`, 19 scratch-database scenarios,
`FxBackfillParityTests`): `backfillPortfolioHistoricalRates` with the one-time
`repairHistoricalRatesFromFullHistory` (its settings flag and tolerance), the
`getRateToEurForDate` tier walk and persistence, the stamp UPDATE with its provenance
filters, `getUnindexedRatesToEurForDates`' set-based resolver, and the rate fetcher's
deferred fetch half — the memoised 90-day and full ECB feeds with the full history's idle
eviction. The TypeScript side takes its collaborators as injected options (a `QueryRunner`
client for the reads, a Kysely executor for the writes, `FxBackfillDeps` for the backfill,
the defaults the production ones), and the recorder's scratch executor now binds its
parameters through `toSqlParams`, so a boolean reaches SQLite as 0/1 exactly as the
connection layer does. The real `WarmupEffects.backfillPortfolioHistoricalRates` adapter and
the boot hookup land with the warmup wiring sub-phase at the end of the stack.

The remaining warmup work was the wiring sub-phase, now done above: the app-side
`WarmupEffects` adapters and the runtime-supervisor boot hookup bind the now-ported effects
(inflation, FX backfill, snapshots, quote backfill, live prices), with documented no-ops
only where this guide records a non-port (info caches, hydrate at backend build, the Bun
rate cache).

Eighth sub-phase done: the first still-missing warmup effect is in Swift with recorded runs —
the Kinesis history sanitize sweep (`PriceProviders.sanitizePersistedKinesisHistory`, an
extension over the already-ported load/spike-detector/upsert pieces, +
`parity/plans/kinesis-sanitize.jsonl`, 14 scratch-database scenarios,
`KinesisSanitizeParityTests`). On the TypeScript side the sweep moved from
`priceProviderService.ts` to `priceProviderRegistry.ts` (the service's Express-bound imports
keep the recorder out of it, the same split as before) and takes an optional Kysely executor,
as `loadHistoricalPointsFromDatabase` and `saveHistoricalPointsToDatabase` now do; the
load also runs its builder on that executor and validates the rows with `checkRows` itself,
so the same statement, connection and validation run in production. The recorder's scratch
executor now decodes statement columns exactly as the connection layer does (the row
contracts read the driver shapes, dates included).

Seventh sub-phase done: the warmup orchestration itself is in Swift with recorded runs
(`Startup/WarmupTasks.swift` + `parity/plans/warmup-run.jsonl`, 44 scripted runs,
`WarmupRunParityTests`). The composition moved out of `startup/warmup.ts` into
`startup/warmupRun.ts` (`runWarmupPlan`): every outbound call is an injected effect, every
timer an injected scheduler, every daily job an injected factory over the real
`createDailyJob`; `warmup.ts` passes the real services, so the Bun boot behaviour is
unchanged. The corpus records each run's event trace tagged per chain (startup, the MV
lifecycle's three chains, prune, rates, inflation, fx, kinesis, portfolio, price, dailyPrice,
quotes, forecast, gaps) — each chain answers in causal order, so the trace pins the
orchestration (the kickoff order, the status settles, the launch dispatch, the interval
registrations, every tick's actions, the daily checkpoint reads and writes) without pinning
one runtime's cross-chain interleaving. The Swift `WarmupTasks.run` mirrors it over
`WarmupEffects`/`WarmupScheduler`/`WarmupDailyJobs`; the app-side wiring — real effect
adapters for the still-unported services and the boot hookup in the runtime supervisor —
follows those ports.

Fifth sub-phase done: the price cache item needs no new Swift — its pure core
(`PriceHistory.swift`), the TTL cache (`PriceMemoryCache`) and the `asset_price_history`
persistence (`Areas/Prices.swift`) were already ported and wired. What it needed was the
missing TypeScript counterpart of Astra report 1 finding 37: `PROVIDERS.binance` still
gave every non-EUR symbol a USD currency, while the Swift port (introduced with the fix)
drops a symbol with no known fiat or dollar-stablecoin quote suffix. The registry now
applies the same `binanceQuoteCurrency` rule, and with it the `prices` plan corpus
re-records byte-identically to the committed answers (the #495 recording had hand-set one
Binance scenario to the fixed Swift answer while the TypeScript still answered the old
way, which is why the corpus read as stale).

Fourth sub-phase done: the rate fetcher's historical half is in Swift with recorded
vectors (the `ExchangeRates.swift` extension + `parity/plans/exchange-rates-history.jsonl`,
192 scenarios, `ExchangeRatesHistoryParityTests`; `parseEcbHistoricalXml` is exported to
the recorder). The 90-day/full ECB feed fetches, their caches and the persistence
statements of `rateFetcher.ts` stay with the warmup port.

Third sub-phase done: the startup import-batch retention sweep is in Swift with recorded
vectors (`Startup/ImportBatchPruning.swift` + `parity/plans/import-prune.jsonl`, 49
scenarios over scratch migrated schemas, `ImportPruneParityTests`; `pruneOldImportBatches`
takes its Kysely executor as a parameter now, defaulting to `db`, so the recorder can run it
against a scratch database). The warmup scheduler that ticks it lands with the warmup port.

Second sub-phase done: the inflation parsing rules are in Swift with recorded vectors
(`Tax/BelgianInflation.swift` + `parity/plans/inflation.jsonl`, 284 scenarios,
`InflationPlanParityTests`; the service's parsing helpers are exported to the recorder).
The fetch retries, the network-policy gate, the provider-health writes and the
`belgian_inflation_rates` read/save of `belgianInflationService.ts` stay with the warmup
port; the inflation routes are not in the generated client and stay on Bun.

- [x] `startup/dailyJobs.ts` (daily checkpoint in settings)
- [x] `startup/warmup.ts` (startup price refresh, import batch pruning, …)
- [x] `startup/prepareViews.ts`
- [x] Rate fetcher (`services/currency/rateFetcher.ts`; the parse half was the fourth
      sub-phase, the fetch half — the memoised 90-day/full ECB feeds, the
      `getRateToEurForDate` tier walk, the set-based resolver — the eleventh, recorded by the
      `fx-backfill` corpus)
- [x] Price cache refresh (`services/prices/priceCache.ts`; the pure core is
      `PriceHistory.swift`, the TTL cache `PriceMemoryCache` and the persistence
      `Areas/Prices.swift` — all already ported and wired. The sub-phase's change is the
      TypeScript registry fix above, which makes the `prices` corpus truthful again)
- [x] Inflation (`services/belgianInflationService.ts`; the parsing rules were the second
      sub-phase, the orchestration — the cache rule, the DB read/save, the fetch retries,
      the provider-health writes and the background refresh — the tenth, recorded by the
      `inflation-rates` corpus)
- [x] Aggregation and MV refresh (`aggregationRefresh.ts`; the debounce, the MV refill and
      the forecast MC cache clears are `LedgerFollowUps` + `MaterializedViewRefresher`, wired
      where the ported writes land — Accounts, AdminDatabase, the import commits and the
      transfer reconcile — and `refreshAggregations`' callers are all covered)

### P28 Optimisations and type strength (ADR-270 phase 6e)

- [x] Audit each ported area for every TS optimisation and record each one as ported or not
      needed (with a reason) in `native-app.md` (the P28 paragraph of the API-client section,
      class by class: batched sub-collection loads, window counts and single-statement upserts
      are ported verbatim with the SQL; the MV-refresh and reconcile debounces carry the
      TypeScript timings; every table-data cache is ported, revalidated or recorded — the one
      optimisation the port had dropped, the 400-entry LRU compiled-statement cache of
      `connection.ts`, is now `SQLiteConnection`'s; the response-plane and compute memos are
      the recorded non-ports).
- [x] No untyped JSON left in handlers where a generated `Codable` type exists (ADR-270
      decision 7) (the per-operation audit with the same paragraph: `dismissInsight`,
      `warmAiModel`/`releaseAiModel`, `createCategoryNode`/`updateCategoryNode` and
      `createCategory` now decode into their generated types over the byte-identical zod
      validation; every other body either is already typed at the parse boundary or its
      route schema is looser than the client type — explicit nulls, `z.record`, `z.looseObject`
      passthrough — each with its reason recorded).

### P29 Switch (ADR-270 phase 6f and the last step of decision 6)

- [x] Migrator in Swift (applies `db/migrations`, the same ledger and checksums).
      `Persistence/MigrationRunner.swift` (fc9a43c); the ledger and schema it leaves equal what the
      TypeScript runner leaves on the same files (`parity/migrations/ts-migrations.json`).
- [x] Backups and restore, the backup transport and `tools/db-file.js` behaviour (packaging/AGENTS.md).
      `Persistence/DatabaseFile.swift` (2028209, 83c5e77): verify, snapshot and create in-process,
      replayed against the TypeScript tool's recorded reports and refusals.
- [x] A new ADR that drops Bun from the Swift app's payload. Electron keeps the TS backend.
      [[docs/adr/272-swift-app-drops-bun|ADR-272]]: no Bun, no loopback HTTP, `vision://` share
      links, the `swift` payload kind; the TypeScript backend and Electron are deprecated.
- [ ] Tor runs the Swift app on the Swift backend on his Mac and signs it off.

## 8. Phase P10 in detail: planned payments

This area comes before the transaction writes, because creating a transaction auto-clears a
matching planned payment through `executePlanned`.

**Client operations:** `getPlannedTransactions`, `createPlannedTransaction`,
`updatePlannedTransaction`, `deletePlannedTransaction`, `executePlannedTransaction`,
`getPlannedMatchSuggestions`, `getPlannedTotals`. The routes `GET /:id` and `/due-soon` are not in
the client.

Suggested split:

- **10a:** list, totals, match suggestions, execute, delete.
- **10b:** create and update, which carry the loan schedule.

**TS sources:**

- `routes/plannedTransactions.ts`
- `services/plannedTransactionService.ts`
- `repositories/plannedTransactionRepository.ts`
- `services/plannedExecutionService.ts`
- `services/plannedMatchService.ts`
- `lib/plannedMatching.ts`
- `services/plannedTotalsService.ts`
- `lib/calculations/recurrence.ts`
- `services/calculations/loanSchedule.ts`
- `services/currency/latestRateConversion.ts`

Notes from reading them:

- **Today-dependent output needs a fixed clock.** Totals, match suggestions and the execute
  default date all depend on today, so a corpus recorded one day fails the next.
  - Add an optional `now` (ISO instant) to `ParityArea` and the corpus.
  - The recorder calls `setSystemTime(new Date(now))` from `"bun:test"`. This works in a plain Bun
    script (checked). The TS SQL `now()`/`today()` follow it.
  - `ParityTests.replay` passes `wall: { fixed instant }` to `BackendDatabase` and computes
    `{{today}}` from it.
  - The Swift side of this is in 53b88d1.
- **List (`GET /`).** Checks throw in this order:
  1. `bank_account`, then `search` (each "must be a single value").
  2. `start_date`, `end_date` (`assertYmd`).
  3. `account_id`, `category_id`, `recipient_id` (`assertOptionalId`).

  Other rules:
  - `is_recurring`/`is_executed`: present means `parseBooleanQueryParam(value)` with default
    false, so `?is_recurring=` filters on false.
  - `active` defaults to `"true"`.
  - `search` is sliced to 200 UTF-16 units.
  - Pagination is `parsePagination` with max 5000.
  - The body is `{items, total, limit, offset, links: []}`. `total` is `COUNT(*) OVER()`, or a
    count query when the page is empty.
  - The SQL is `selectPlannedFields(filterPlannedTransactions(...))` ORDER BY
    `pt.planned_date DESC` LIMIT/OFFSET.
  - Executions, loan schedule and tags are attached with three batched queries (the repository's
    `getAll`).

- **`formatPlannedTransaction`** (end of the route file). It uses `|| null` on `recipient_name`,
  `category_name`, `url`, `loan_type` and the loan dates. Its money fields are
  `toNumber(toDecimal(text))`. `executed_transaction_id` comes from the newest execution
  (`execution_date DESC`). It ends with `links: []`.
- **Totals.**
  - Reads `getForCommitmentProjection("9999-12-31")` and the latest stored rates (Swift already has
    `AccountsArea.latestRatesToEur` and `convert`).
  - `expandOccurrences` is calendar stepping. Day steps use `addDays`. Month steps clamp and
    compound (Jan 31 → Feb 28 → Mar 28).
  - Expansion is capped at 500 occurrences, or at `max_occurrences - execution_count`.
  - Rounding is decimal.js half-even to 2 places.
  - The pattern grammar is daily, weekly, biweekly, monthly, quarterly, yearly, and
    `every N days` with N ≥ 1. Matching is case- and whitespace-insensitive.
- **Match suggestions.**
  - Candidates come from `listActiveUnexecuted` (non-loan rows only). Transactions come from
    `transactionRepository.listRecentUnlinked` since today − 45 days.
  - The tolerance check (`matchesTolerance`) requires the same recipient cluster and currency and
    the same sign. The amount must be within max(1, 5 %). The dates must be within ±5 days.
- **Execute.**
  - The body is `z.object` with a transform. The missing-id error is "Missing required field:
    executed_transaction_id", then `validateId`, then `validateDateString`.
  - `executePlanned` runs in one transaction:
    1. Read the state (duplicate check).
    2. Return 409 "Planned transaction is inactive or complete" when that applies.
    3. Return 404 "Transaction not found", or 409 when the transaction is inactive or the
       currency differs.
    4. Return 409 when `max_occurrences` is reached.
    5. Advance with `nextOccurrenceYmd`, or complete on max or end date.
    6. Insert the execution with ON CONFLICT DO NOTHING, inherit the tags into
       `transaction_tags`, and set `updated_at = now()`.
  - A duplicate replay answers 200 with the header `Idempotent-Replay: true`.
- **Delete.** Answers 204, or 404 "Planned transaction N not found".
- **Create and update (10b).**
  - Zod loose schemas with superRefine. Loan generation (`generateLoanRepaymentSchedule`) uses JS
    doubles plus `roundMoney`; `Math.pow` is `std::pow` for negative exponents.
  - `applyLoanPatchDefaults` and `resolveLoanScheduleDirective` decide the PATCH changes.
  - `sanitizeUpdateFields("planned_transactions")` is the column allow-list.
  - `stampAccountIdForUpdate` resolves the account.
  - Name resolvers: `resolveRecipientIdByName`, `resolveCategoryIdByName`.

## 9. Open questions left with Tor

- A TS bug in recipients: a SYSTEM recipient name answers 500. Should it be fixed in both backends?
  No answer yet. Swift currently matches TS.
- None of the phases above is optional. Ask Tor before skipping or merging any of them.

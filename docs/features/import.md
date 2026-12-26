---
title: Feature - CSV Import, Export, Attachments & Deduplication
type: feature
status: active
date: 2026-12-24
updated: 2026-12-24
last_modified: 2026-12-24
tags:
  [
    feature,
    import,
    export,
    csv,
    json,
    deduplication,
    phase-5a,
    attachments,
    phase-c,
    phase-e,
    phase-1,
    phase-12,
    phase-13,
    performance,
    concurrency,
    import-pipeline,
    component-split,
    error-handling,
    recipient-clusters,
    multi-select,
    export-filters,
    adr-046,
    category-review,
    bigserial-fix,
    staging-rows,
    import-fingerprint,
    race-safe-dedup,
    decimal-precision,
    ing,
    bnp,
    saved-custom-parsers,
    custom-parser-configs,
    named-parsers,
    adr-066,
    electron-native,
    csv-open-with,
    import-handoff,
    drag-drop,
    june-2026,
    file-headers-panel,
    csv-separator,
    adr-078,
    auto-link,
    planned-match,
    account-disclosure,
    wp-b6,
    july-2026,
    adr-268,
    format-detection,
  ]
aliases:
  [
    csv-import,
    bank-import,
    bank-statement,
    deduplication,
    data-import,
    streaming-import,
  ]
description: Import transactions from bank CSV files with versioned occurrence-aware deduplication, exact source-record provenance, fuzzy/pattern recipient matching, per-row category review, and saved named custom CSV parsers.
related_code:
  [
    "apps/node-backend/src/services/importPipeline/index.ts",
    "apps/node-backend/src/services/importPipeline/stage.ts",
    "apps/node-backend/src/services/importPipeline/validate.ts",
    "apps/node-backend/src/services/importPipeline/match.ts",
    "apps/node-backend/src/services/importPipeline/commit.ts",
    "apps/node-backend/src/services/importIdentity.ts",
    "apps/node-backend/src/services/importBatchService.ts",
    "apps/node-backend/src/services/dataImportService.ts",
    "apps/node-backend/src/services/deduplication.ts",
    "apps/node-backend/src/lib/textNormalization.ts",
    "apps/node-backend/src/routes/importRoutes.ts",
    "apps/node-backend/src/routes/importBatchRoutes.ts",
    "apps/node-backend/src/lib/sse.ts",
    "apps/node-backend/src/repositories/importBatchRepository.ts",
    "apps/node-backend/src/repositories/customParserConfigRepository.ts",
    "apps/frontend/src/features/imports/TransactionImportCard.tsx",
    "apps/frontend/src/features/imports/FileHeadersPanel.tsx",
    "apps/frontend/src/features/imports/RecipientsImportCard.tsx",
    "apps/frontend/src/features/imports/CategoriesImportCard.tsx",
    "apps/frontend/src/features/imports/ExportCard.tsx",
    "apps/frontend/src/features/imports/SupportedBanksCard.tsx",
    "apps/frontend/src/features/imports/useAdapters.ts",
    "apps/frontend/src/features/imports/useImportReviewData.tsx",
    "apps/frontend/src/features/imports/csvSeparator.ts",
    "apps/frontend/src/hooks/useCustomParserConfigs.ts",
    "apps/frontend/src/lib/importHandoff.ts",
    "apps/frontend/src/pages/ImportPage.tsx",
    "apps/frontend/src/pages/ImportReviewPage.tsx",
  ]
---

# Feature: CSV Import & Deduplication

## Review edits and commit ordering

Transaction import review serializes recipient and category edits. The UI disables conflicting
editors while a save or commit is active. Commit waits for queued writes and cannot proceed after
an unresolved edit failure. Multi-row changes settle every request and refresh the saved preview;
a partial failure reports the problem and offers **Review saved edits** before proceeding.
Optimistic category labels are cleared after settlement so they cannot mask persisted failures.
Groups containing different effective row categories display a mixed state rather than choosing
one row's category for the whole group.

The frontend queue protects one review session; it is not a substitute for backend batch locks
against another tab or concurrent commit. See [[docs/testing/testing]] for the test boundaries;
there is no browser journey for the import review flow.


> [!tip] Import and review
> [Open the journey](../flow-visualizer.html#csv-import) or [the companion flow](../flow-visualizer.html#import-commit). See [[docs/guides/visual-learning|Understand Vision Visually]] for the reading paths and conceptual diagrams.

## Overview

Vision provides comprehensive CSV import capabilities with support for multiple bank formats, automatic deduplication, and category detection.

Custom bank mappings save a number format independently of the CSV delimiter: automatic,
decimal point, or decimal comma. Automatic parsing rejects cells such as `1,234` or `1.234`
when both decimal and grouping interpretations are valid and differ. Choose an explicit format
and retry; the complete file fails before staging with a data-row and column diagnostic, without
echoing the numeric value. Existing saved mappings default to automatic. Amount and mapped balance
use this choice; maintained bank adapters keep their own format rules.

Leading rows means physical lines before the header, including metadata and blank lines.
The encoding choices UTF-8, Latin-1, ISO-8859-1, and Windows-1252 work across custom, recipient,
and category imports. Windows-1252 decodes its euro and punctuation bytes correctly.
Unsupported encodings return 400. UTF-8 retains the existing Latin-1 fallback for invalid bytes.
See [[docs/api/imports]] for the multipart and saved-config contract.

The header preview and mapping dropdowns apply the chosen encoding and physical line offset.
Changing either option refreshes the detected header and sample rows.

## Phase E — Frontend Component Decomposition (April 2026)

**Status:** Complete  
**Impact:** 1019-line `ImportPage.tsx` refactored into 6 self-contained feature components with a thin page orchestrator.

### Component Breakdown

The monolithic `ImportPage.tsx` was decomposed into `apps/frontend/src/features/imports/`:

| Component                   | Responsibility                                                          |
| --------------------------- | ----------------------------------------------------------------------- |
| `TransactionImportCard.tsx` | CSV transaction import with SSE progress, column mapper, export buttons |
| `RecipientsImportCard.tsx`  | Bulk recipients CSV import with file upload and status                  |
| `CategoriesImportCard.tsx`  | Categories CSV import with category format validation                   |
| `ExportCard.tsx`            | Dual export UI (CSV + JSON) with multi-select filter pickers (Phase 13) |
| `SupportedBanksCard.tsx`    | Read-only chip list of supported bank adapters                          |
| `useAdapters.ts`            | Shared hook for fetching bank adapters (prevents duplicate API calls)   |

**Orchestrator**  
`apps/frontend/src/pages/ImportPage.tsx`:

- Imports all sub-components
- Manages `historyKey` state (passed to `ImportHistoryCard` via `onImportSuccess` callback from `TransactionImportCard`)
- Renders the task hierarchy with `PageHeader` and the feature cards
- Keeps a `max-w-7xl` two-column workspace on desktop: Transaction Import is the primary task, followed by Import History; Export and the default-collapsed "Setup and reference" card (one-time recipient/category imports, supported banks) sit in the sidebar column

### Import on the design system (October 2026, ADR-183)

- The page is titled "Import" (the navigation label is unchanged) and keeps the `PageShell`/`PageHeader` shell.
- `TransactionImportCard` asks for the file first: dropzone → bank source `Select` → the custom-parser setup (saved-parser summary with Edit/Delete, or the column-mapping editor) only when the chosen source needs it. The Import button is enabled only once a file and a bank are chosen (and, for a custom source, the date, payee and amount columns are mapped); a `aria-live` footer hint names the missing piece (`importPage.hint.*`) and reads "Ready to import." once everything is in place. Cancel is a ghost button that only appears while an import runs.
- The bank source starts on "Detect automatically" ([[docs/adr/268-budget-import-format-detection|ADR-268]]). Once a file is chosen, [[apps/frontend/src/features/imports/bankImportDetection.ts]] reads its first 64 KiB and the card shows "Recognised as {name}.", lists the candidates when the file fits a built-in format and a saved parser (or several saved parsers), or says it did not recognise the file. Only a single result is used; otherwise the footer asks for the bank. Picking any source by hand turns detection off for that import.
- The post-commit receipt card gains a "Show {n} imported transactions" link (`importPage.showImported`, `tc` plural) that opens `/transactions` narrowed to the imported rows' date span via `start_date`/`end_date` and a `filter_label` of "Imported from CSV". There is no per-batch filter on the Transactions page, so the date span is the closest available narrowing; `ImportReviewPage` computes the span from the staged rows and passes it to `commit(range)` in `useImportReviewData`, which stores it on the transient history receipt.
- `ImportReviewPage` opens with a legend card (`importReview.legend.*`) that explains the five match badges — exact, fuzzy with its similarity, pattern, new payee, unresolved — next to this file's counts, then the accounts disclosure and the payee groups as cards; group rows use the `Accordion` with the recipient combobox as `trailing` and signed `Money`. The footer offers "Discard" (outline, confirmed through `useConfirmDialog` with a destructive "Discard import" action) beside the primary "Import {n} rows". Discard calls the existing `DELETE /api/import/batches/:id` rollback (`apiClient.rollbackImportBatch`), invalidates the batch list and returns to `/import`; no new backend route was added.

### Architecture Decisions

**Self-Contained State:**

- Each import card owns its own form state, upload progress, and error handling
- No prop-drilling; each card is independent except for shared hooks

**Shared Adapter Hook:**

- `useAdapters.ts` exported hook prevents duplicate API calls in both `TransactionImportCard` and `SupportedBanksCard`
- Both components call `useAdapters()` independently; hook deduplicates requests via React Query

**History Refresh Pattern:**

- `historyKey` state lives in `ImportPage` (only orchestrator needs it)
- `TransactionImportCard` calls `onImportSuccess()` callback after successful import
- Callback increments `historyKey`, forcing `ImportHistoryCard` to refetch history
- Avoids exposing `setHistoryKey` to child components

**Existing Imports (June 2026 update):**

- `ImportHistoryCard` and `CsvColumnMapper` have been moved from `@/components/import/` to `apps/frontend/src/features/imports/` to co-locate all import-related UI within the feature module.
- `ImportPage` imports both from `@/features/imports/`.
- `components/import/` no longer exists as a source directory.
- `ImportHistoryCard` lists batches as `ListRow`s with a status `Badge` using translated labels (`importHistory.status.*`, for example _Awaiting review_, _Importing_, _Complete_), a remaining-count line for parked batches, and Resume review and Roll back (confirmed) actions ([[docs/adr/187-completeness-sweep|ADR-187]]).

### Benefits

1. **Maintainability:** Each card is 30–400 lines with focused responsibility
2. **Reusability:** Components can be imported independently in other contexts
3. **Testability:** Each card can be tested in isolation without mocking the entire page
4. **Scalability:** New import card types can be added without growing page size

## Electron CSV Import Handoff (V12, June 2026 — ADR-072)

> [!info] Added in ADR-072
> Two new paths for opening a CSV file directly from the OS into the import UI without requiring the user to navigate to `/import` first.

### Path 1 — Window-Wide Drag-and-Drop (renderer)

`ElectronBridge` (`apps/frontend/src/components/layout/ElectronBridge.tsx`) attaches a `dragover`/`drop` listener to `window`. Any file dropped anywhere on the application window is intercepted:

- **Non-CSV files** are silently discarded.
- **CSV files** are read as text via the `File` API (no filesystem permission required in the sandboxed renderer) and pushed into `lib/importHandoff.ts`. The app then navigates to `/import`.
- **`[data-dropzone]` ancestors** are exempted: the in-card dropzone on `TransactionImportCard` has `data-dropzone` on its root element, so drops inside the card still reach the card's own handler normally.
- This also closes the Chromium default behavior of _navigating to_ a dropped file, which would have produced a blank page.

### Path 2 — Finder "Open With" / Dock Drop (main process)

When the OS fires `app.on('open-file')` (macOS Finder "Open With" or dock drop):

1. Main process validates the file extension (`.csv` only) and size (≤ 25 MB).
2. Main reads the file itself — the renderer is sandboxed and **never receives the filesystem path**.
3. Main forwards `{name: string, content: string}` over IPC channel `app:csv-opened`.
4. `ElectronBridge` receives the payload, reconstructs a `File` object, and pushes it into `lib/importHandoff.ts`. The app navigates to `/import`.

### `lib/importHandoff.ts` — One-Slot TTL Registry

**File:** `apps/frontend/src/lib/importHandoff.ts`

Provides two functions:

| Function                                        | Description                                                                                        |
| ----------------------------------------------- | -------------------------------------------------------------------------------------------------- |
| `registerPendingImportFile(file: File)`         | Stores the file in a module-level slot with a 30-second TTL. Overwrites any previous pending slot. |
| `consumePendingImportFile(): File \| undefined` | Returns and clears the pending slot. Returns `undefined` if empty or expired.                      |

Pattern mirrors `lib/undo.ts` (same one-slot, TTL design). `TransactionImportCard` calls `consumePendingImportFile()` on mount; if a slot is waiting, the card pre-fills its dropzone with that file and begins the import flow automatically.

The 30-second TTL prevents a stale file from being auto-applied if the user navigates to `/import` later for a different reason.

### `data-dropzone` Convention

The root element of the dropzone region in `TransactionImportCard` carries the attribute `data-dropzone`. `ElectronBridge`'s window-level drop handler walks `event.target` ancestors and skips interception when a `[data-dropzone]` ancestor is found, so in-card drops are not double-handled.

---

## Recipient Match Patterns and Cluster Analysis

After merging recipients via the `POST /api/recipients/:id/merge` endpoint, the frontend may receive a `patternSuggestion` in the response. This suggestion identifies common prefixes and categorization patterns among related recipients.

### Pattern Suggestion Toast (Frontend)

When a merge response includes a `patternSuggestion`, the `useMergeRecipients` hook displays a second toast notification (duration 10 seconds with action button):

- **Title:** `recipients.createRuleSuggestion` (i18n key)
- **Action Button:** `recipients.createRule` (i18n key)
- **Purpose:** Suggest pattern-based rules for automating future merges

### Recipient Clusters Endpoint

**Route:** `GET /api/recipients/clusters` (Phase H — April 2026)  
**Backend Service:** [[apps/node-backend/src/services/recipientClusterService.ts]]

Analyzes active primary recipients and identifies clusters with:

- Longest common prefix (LCP) of 8+ characters
- Shared or similar categories
- Confidence scoring (0.0–1.0)
- Suggested pattern kind (`"prefix"` for `LCCPREFIX%` matching)

**Response Example:**

```json
{
  "items": [
    {
      "lcp": "SUPER",
      "confidence": 0.95,
      "recipientIds": [1, 5, 7],
      "recipientNames": [
        "Supermarket ABC",
        "Supermarket XYZ",
        "Super Convenience"
      ],
      "categoryId": 5,
      "suggestedPattern": "super%",
      "suggestedKind": "prefix"
    }
  ],
  "total": 1
}
```

### Use Cases

1. **Post-Merge Suggestion:** After manually merging two similar recipients, the frontend offers to create a reusable pattern rule
2. **Bulk Cleanup:** Shows a "Cleanup Card" that lists all identified clusters, allowing batch rule creation
3. **Conflict Prevention:** Rules prevent future mistaken splits by auto-merging lookalike recipients

## Supported Banks

### Pre-configured Bank Adapters

**9 Supported Banks (May 2026):**

| Bank               | Format                                     | Columns                                                  | Detection                                             |
| ------------------ | ------------------------------------------ | -------------------------------------------------------- | ----------------------------------------------------- |
| Belfius            | Belgian format, semicolon-delimited        | Date, amount, recipient, balance                         | `Laatste saldo;` or a `BE..` row with 12+ fields in the first 15 lines |
| Revolut            | Multi-currency, ISO 8601 dates             | Completed date, amount, fee, currency                    | First line starts `Type,` and has `Completed Date` + `State` |
| ING                | Dutch-language export, semicolon-delimited | Booking date, counterparty IBAN, description             | `Omzetnummer` + `Detail van de omzet`                 |
| BNP Paribas Fortis | Dutch-language export, semicolon-delimited | Sequence, execution date, transaction type, counterparty | `Volgnummer` + `Uitvoeringsdatum` + `Valuta rekening` |
| KBC                | Belgian corporate, semicolon-delimited     | Counterparty, structured communication                   | A line starting `Rekeningnummer`, or `Vrije Mededeling` |
| Vision             | Internal format                            | Standard transaction fields                              | Exact `Date,Bank Account,Recipient,Memo,Amount,Currency` prefix |
| SABB               | Saudi bank export                          | Transaction date, description, amount                    | `Transaction Date` + `Amount(SAR)`                    |
| Wise               | Multi-currency transfers, ISO 8601         | Finished date, exchange rate, fee                        | `Direction` + `Target amount` + `Source amount`       |
| Custom             | User-defined via mapper                    | Configurable column mapping                              | A saved parser fits when all its mapped columns are in the header |

Rows are in registry order, which is also the detection precedence: an ING header also satisfies
KBC's signature and resolves to ING. Signatures live in
[[packages/shared-utils/src/bankImportDetection.ts]] and every adapter's `detect` delegates to them
([[docs/adr/268-budget-import-format-detection|ADR-268]]).

The Swift app ([[apps/native/Sources/VisionBackend/BankImport/BankAdapters.swift]]) differs from the
TypeScript adapters in these cases:

- **Row order:** where the file holds a balance per row (KBC, Revolut, Vision, custom) or a closing
  balance (Belfius), the rows are read oldest first, per account and currency. The ledger orders the
  rows of one day by insertion, so a newest-first file would end each day on the balance after its
  first transaction. The direction follows from the balances (each one is the previous balance plus
  the row's amount), then from the days; Revolut rows sort on the full completion time. A file that
  tells neither keeps its order. Rows imported earlier keep the order they have.
- **Missing column names:** a file without the bank's own header row is refused with that reason. A
  French or English ING or BNP export, or the file of another bank, no longer counts as an import of
  0 transactions. A file with only the header row is an empty statement.
- **Belfius:** a `BE..` row does not make a file Belfius when the file has KBC's signature. The
  running balance is walked back per numbering round, because statement numbers restart each year.
  The rows start after the header row, wherever that is. They get no balance when the export filters
  in the first lines leave movements out: an end date before the date of `Laatste saldo`, or any
  filter besides the start date.
- **KBC:** only a real header or filler line is passed over. A row whose text mentions
  `Vrije Mededeling` is imported, or counted as skipped when it cannot be read.
- **Wise:** the amount and the currency come from the same side of the transfer. A row that would
  mix the two sides is counted as skipped. The source fee is part of an outgoing amount when it is in
  the booked currency, because the export writes the source amount without it. A conversion between two
  own balances (`NEUTRAL`, two currencies) books both sides. A transfer that an earlier version booked
  without its fee is still recognised as a duplicate, and is not corrected.
- **Vision:** column names are read in any letter case, as detection already does.
- **Custom:** a custom setup is read with its own columns, also when it is named like a bank. Spaces
  around the column names do not matter.

## Import Service Architecture (Phase C Refactor)

Phase C (April 2026) unified import processing into a **single orchestrator pipeline** that manages staging, validation, matching, and commit phases. The pipeline replaces the three separate services (`importService`, `streamingImportService`, `rawTransactionImportService`) with a modular, idempotent architecture.

### Import Pipeline Orchestrator

**File:** [[apps/node-backend/src/services/importPipeline/index.ts]]

**Main export:** `runImportPipeline({ filePath, adapterName, customConfig?, filename?, sizeBytes?, onProgress? })`

Runs the full import pipeline end-to-end:

```
createBatch → stageBatch → validateBatch → matchBatch → commitBatch → scheduleRefresh
```

Each phase is idempotent at its boundary. On error, the batch is marked `failed` and the error is propagated. Progress callbacks are async and propagate SSE backpressure all the way into the batch loop.

**Return value:**

```typescript
{
  batchId: number,
  total: number,         // total rows parsed
  imported: number,      // rows committed
  duplicates: number,    // rows skipped (existing)
  errors: number         // rows failed during validation/commit
}
```

### Pipeline Phases

#### 1. **Staging** (`stageBatch`)

- Parse CSV via bank adapter (Belfius, Revolut, KBC, SABB, Wise, Vision, or custom)
- The Belfius, KBC, ING, BNP, Revolut, Vision, and generic adapters normalize ISO-shaped currency
  cells to uppercase. Blank or malformed free text becomes `EUR` immediately for Vision; the other
  six stage `NULL`, which the commit phase defaults to `EUR` (in the Swift app: to the account's
  currency), instead of reaching the database
  currency constraint as a raw error.
- Reject the entire file if any data row cannot be parsed, before inserting staging rows or matching recipients. Explicitly excluded non-settled payments do not trigger rejection.
- Store parsed rows in `import_staging_rows`. `raw_data` retains the exact logical CSV record,
  including source quoting, escaped quotes, and embedded newlines. The parser removes only the
  terminal record delimiter.
- Emit progress events: `{ phase: 'staging', current, total }`

The transaction and portfolio pipelines share `importStageLifecycle.ts` for the staging status
transition, BIGSERIAL batch-id normalization, 500-row chunk loop, persisted total, and progress
sequence. Their adapters and staging INSERT schemas remain domain-specific.

#### 2. **Validation** (`validateBatch`)

- Check required fields (date, recipient, amount)
- Parse amounts and dates to canonical form
- Compute separate provenance and duplicate identities through `importIdentity.ts`:
  `source_record_hash` hashes literal `raw_data`, while the versioned `dedup_fingerprint` prefers an
  immutable source transaction ID and otherwise uses normalized financial fields plus an
  occurrence ordinal. Identical legitimate rows therefore remain distinct.
- Mark invalid rows with error details
- Emit progress events: `{ phase: 'validating', current, total, errors }`

#### 3. **Matching** (`matchBatch`)

- Look up or create recipients
- Look up or create categories (via recipient default or explicit mapping)
- Resolve recipient aliases
- Persist the automatic recipient match as a nullable foreign key. Deleting the referenced recipient clears the stored resolution instead of leaving a dangling id; clearing the recipient match returns the row to review unless a user override still resolves it. Migration 0104 removes the never-used bank-account resolution field after a locked empty-state preflight.
- **Unresolved rows stay `'matched'` (2026-08-09):** a row whose `recipient_raw` is blank or unnormalizable gets `status='matched'` with a NULL `resolved_recipient_id` — deliberately, because `'matched'` is the only staging status the review preview (`getPreviewRows`) and the recipient/category override endpoints accept, so it is what keeps the row visible and fixable on `ImportReviewPage`. `prepareImport` forces `awaiting_review` whenever `unresolved > 0`; commit decides any row still lacking a recipient into `'error'` (see phase 4).
- Emit progress events: `{ phase: 'matching', current, total }`

#### 4. **Commit** (`commitBatch`)

- Insert canonical transactions with per-row SAVEPOINT protection (if insert fails, transaction stays usable for remaining rows)
- **BIGSERIAL Validation (2026-05-12):** [[apps/node-backend/src/services/importPipeline/commit.ts]] (lines 101–105) validates staging row IDs via regex `/^\d+$/` instead of `Number.isInteger()`. Root cause: `import_staging_rows.id` is BIGSERIAL; the database driver returns BIGINT values as strings to preserve int64 precision (node-postgres then, the SQLite driver now). The old `Number.isInteger("123")` check failed silently, counting all rows as errors before any INSERT. New regex accepts string-form bigints and is injection-safe for SAVEPOINT identifiers.
- **Versioned import identity (2026-09-09):** migration 0103 adds a partial unique index over
  `(dedup_fingerprint_version, dedup_fingerprint)`. Commit treats that index as the race guard.
  Since the maintained-installation cutover on 2026-09-13, the active import path uses only this
  versioned identity and canonical-field duplicate checks; it no longer reads or writes legacy
  `tx_hash` columns.
- **Deleted batch metadata (2026-08-31):** deleting an `import_batches` row sets its committed transactions' `import_batch_id` to NULL but does not delete the transactions. Those orphaned rows remain eligible for field dedup even when the incoming source hash differs, so deleting history metadata cannot make an existing transaction silently re-importable. The differing-hash exemption applies only to two rows still owned by the same batch.
- **Poison-row fallback (decision 2026-08-31):** a failed speculative bulk INSERT rolls its chunk back and replays that chunk through per-row savepoints. Vision retains this bounded amplification because it preserves valid siblings and exact per-row error reporting. The chunk cap is 1,000 rows; optimize by subdivision only if production import profiles show this exceptional path is material.
- Errors are captured and logged per row (the current pipeline does **not** write per-bank raw
  tables — the original CSV line stays in `import_staging_rows.raw_data`)
- **Unresolved-recipient decision (2026-08-09):** before any chunk is planned, `commitBatch` marks every drained row whose effective recipient (`user_override_recipient_id ?? resolved_recipient_id`) is missing as `status='error'` with `error_message` `"unresolved recipient — no recipient was matched or assigned in review"`, and counts it into `rows_error`. Previously such rows were attempted against `transactions.recipient_id NOT NULL`, surfacing as a 23502 constraint error — and, post-batching (#142), demoting the row's whole chunk from the bulk-INSERT path to the per-row replay.
- Return final counts: `{ imported, duplicates, errors }`
- Emit progress events: `{ phase: 'committing', current, total, imported, duplicates, errors }`
- **Post-commit navigation (Aug 2026):** on success, `ImportReviewPage` navigates to `/import` with `{ replace: true }` instead of a normal push — the reviewed batch is consumed, so Back now skips the review URL entirely rather than re-inviting a commit of an already-committed batch. The replacement history entry carries a validated, transient receipt. `ImportPage` presents the imported count with the success-bounce and number reel, plus duplicate/error counts, then consumes the history state so a reload does not replay it. Since October 2026 the receipt also links to the imported rows on the Transactions page (see "Import on the design system" above). Same routing fix applies to `PortfolioImportReviewPage` → `/portfolio` (see [[docs/features/portfolio-import#5-commit|Portfolio CSV Import: Commit]]).
- **Resume a parked review (Sep 2026):** an `awaiting_review` batch remains visible in Import
  history. Its **Resume review** action reopens `/import/:batchId/review`, so a review interrupted by
  an app restart can be completed without re-uploading the CSV.

#### 5. **Aggregation Refresh** (post-pipeline)

- After canonical rows are durable and transfer reconciliation has been attempted, the pipeline awaits invalidation of both six-hour forecast Monte Carlo caches.
- It then schedules one coalesced refresh of the two summary tables (the former materialized views). The import response does not wait for those full-table scans.
- The materialized-view scheduler uses a five-second trailing delay with a ten-second maximum wait for a continuous mutation burst. Refresh duration and any wait behind an in-flight refresh are additional.
- Canonical transaction reads are immediately consistent. MV-backed monthly and category projections are eventually consistent and may return the previous snapshot until the scheduled refresh completes.
- Refresh failures remain non-fatal to the durable import and are logged. A later mutation, explicit maintenance refresh, or startup warmup provides another refresh opportunity.

#### 6. **Auto-Link Planned Payments** (post-commit, June 2026)

After committed rows are inserted, `commit.ts` calls `autoLinkTransactions(insertedRows)` from [[apps/node-backend/src/services/plannedMatchService.ts]]. Transfer reconciliation and the asynchronous materialized-view refresh follow at the orchestrator boundary:

- Runs only when `app_settings.autoClearPlannedOnMatch` is `true` (default).
- Checks each newly committed transaction against active, unexecuted planned payments using the moderate tolerance rule (same recipient cluster, same sign, ±5 % amount, ±5 calendar days; in the Swift app also the plan's own account, when it has one). See [[docs/features/plannedTransactions#auto-link--auto-clear-on-ingest-june-2026|Auto-Link on Ingest]] for the full matching spec.
- **Never fails the import**: any error in the auto-link step is caught and logged; the import result is still returned as successful.
- **Mutually-unambiguous rule**: if two imported rows match the same planned payment, or one row matches two planned payments, neither is auto-linked. The Swift app repeats the matching while it links something, so one file can clear several due dates of a repeating plan.
- The commit result and the upload summary both include `auto_linked_count` (integer, 0 when none matched or when the setting is off).
- `ImportReviewPage` shows a toast when `auto_linked_count > 0` (i18n key `importReview.toast.autoLinked`) and invalidates the `["plannedMatchSuggestions"]` React Query cache so the suggestions banner on `PlannedPaymentsPage` refreshes.

### Where the Swift import differs

- **Merged payees:** a staged row whose payee was merged into another one is reviewed and booked under
  that primary payee, with its default category. This also holds for a merge made while the batch waits
  for review (`ImportCommitArea.effectiveRecipientJoins`, shared by the preview and the commit).
- **Currency:** a row without a currency takes the currency of the account it is booked on. An account
  the import creates takes the currency its rows share, else `EUR`. The duplicate fingerprint still
  counts a blank currency as `EUR`, so an earlier import is recognised.
- **Closed accounts:** all accounts of the batch are checked before its first chunk is booked, and the
  message says that the account must be reopened.
- **Messages:** a refusal of the file parser (an ambiguous number with its row and column, a broken
  quotation mark, a missing header) is a validation error with that text, for bank and portfolio files.
- **Cancel:** the import stops until it starts booking. The batch is then discarded together with the
  payees it created. A run that was already booking ends normally, and the screen reports its result.
- **Clearing a review choice** removes the override. The card then shows the payee the import found and
  that payee's default category, which are what the commit books.
- **Roll back and discard** delete a payee the import created only when nothing else uses it: no
  transaction, planned payment, split, match rule, saved chart, dismissed insight, merged payee or other
  waiting import, and no default category or note. The files attached to the deleted transactions are
  removed. The transfer reconciliation then runs, so the other half of a transfer counts again. An
  import that failed after booking a part of its rows can be rolled back too.
- **Cut-off imports:** at the next start, a bank or portfolio batch that a crash or force quit left while
  booking returns to review with its open rows (or is complete when none are left). One left in an
  earlier phase is marked failed (`Startup/InterruptedImports.swift`).

### Legacy Services (Removed)

> [!warning] Deleted (2026-05-29)
> The following services were removed from the codebase (zero importers after Phase C consolidation):
>
> - `streamingImportService.js` — deleted
> - `rawTransactionImportService.js` — deleted
>
> `importService.js` was superseded by routes calling `runImportPipeline()` directly.

### Data Import Service (Recipients & Categories)

**File:** [[apps/node-backend/src/services/dataImportService.ts]]

Handles bulk CSV import for **recipients** and **categories** (not transactions).

**Recipient CSV format:**

| Column       | Required | Notes                    |
| ------------ | -------- | ------------------------ |
| name         | Yes      | Recipient name           |
| bank_account | No       | IBAN or account number   |
| address      | No       | Stored in `notes` field  |
| category     | No       | Format: `GENERAL:DETAIL` |

**Category CSV format:**

| Column   | Required | Notes                                                 |
| -------- | -------- | ----------------------------------------------------- |
| category | Yes      | Format: `GENERAL:DETAIL` (falls back to first column) |

Both use `createOrGet` pattern — existing records are skipped, not overwritten.

---

## Supporting Services

### `lib/textNormalization.ts`

**File:** [[apps/node-backend/src/lib/textNormalization.ts]]

Text processing utilities for import and recipient matching:

| Function                  | Purpose                                                                                                                                     |
| ------------------------- | ------------------------------------------------------------------------------------------------------------------------------------------- |
| `cleanRecipientName()`    | Strips common prefixes ("Payment from", "Transfer to", etc.)                                                                                |
| `cleanKbcRecipientName()` | KBC-specific parsing (handles Dutch/French transaction types and separators)                                                                |
| `normalizeToUppercase()`  | Uppercase + trim validation                                                                                                                 |
| `normalizeForMatching()`  | Canonical form for recipient matching — filters initials, sorts tokens alphabetically, removes punctuation. E.g., "John F Doe" → "DOE JOHN". The Swift app keeps names of single letters apart, see [[docs/features/recipients#Normalization & Matching (Phase 6)\|Recipients]] |
| `formatAmountString()`    | Handles European decimal formats (comma as decimal separator)                                                                               |
| `extractCurrencyCode()`   | Extracts 3-letter currency code from strings                                                                                                |

### `deduplication.ts`

**File:** [[apps/node-backend/src/services/deduplication.ts]]

Field-based deduplication for transactions. Uses SHA-256 hash of `date|amount|recipient|memo|bank_account` for raw table dedup, and direct field matching for the legacy path.

**Memo inclusion (2026-04-28; whitespace aligned 2026-08-31):** All deduplication checks now include trimmed `memo` field:

- `isDuplicate()` — Hash-based check includes memo
- `isDuplicateByFields()` — Field-based check includes memo
- `isManualDuplicate()` — Field-fallback path includes `COALESCE(TRIM(memo), '')` matching
- **Impact:** Two same-day same-amount same-recipient purchases with different memos are no longer falsely deduped. Example: "SUPERMARKET ABC" on 2026-04-28 for €50 + memo "Groceries" vs. the same transaction with memo "Household" are now distinct.
- **Database:** Stored memos use `BTRIM` over the ASCII whitespace set and incoming memos use JavaScript `trim()`. Spaces, tabs, and line whitespace at either edge therefore do not create a false distinction.

---

## Import Process

### 1. File Upload

- Maximum file size: 50MB
- Supported format: CSV
- Encoding: UTF-8 (configurable)

### 2. Parsing & Normalization

- CSV parsed with configurable separator
- **UTF-8 BOM stripping (Bug-Hunt Sweep 2026-05-08):** `splitCsvLines()` in [[apps/node-backend/src/services/importPipeline/adapters/_shared.ts]] strips the UTF-8 BOM character (U+FEFF) that Excel and Windows tools prepend to CSV exports. Without stripping, the first header field becomes `﻿field_name` (invalid key), breaking the column mapping. Implementation: Regex `^﻿` applied before line split.
- Date formats converted to YYYY-MM-DD
- Amounts normalized (handle different decimal separators)
- Text normalized (trimming, encoding)
- Currency cells from Belfius, KBC, ING, BNP, Revolut, Vision, and generic imports are normalized
  through the shared `normalizeIsoCurrency()` boundary: ISO-shaped values are uppercased. Blank or
  malformed values use `EUR`; Vision applies that default in its adapter, while the other six stage
  `NULL` for the commit boundary to default (the Swift app uses the account's currency). SABB derives a fixed or embedded code. Wise keeps its
  source/target currency choice (falling back to `USD` when both cells are blank) and passes the
  result through `normalizeIsoCurrency()`; a row whose currency is not an ISO-4217-shaped code is
  counted as an invalid row and causes the uploaded file to be rejected before staging.
- Temporary upload-file cleanup in import routes now uses non-blocking async unlink to avoid request-path synchronous filesystem blocking while keeping ignore-on-missing behavior ([[apps/node-backend/src/routes/importRoutes.ts]]).

### 3. Deduplication

Duplicate identity is independent from exact source provenance. See
[[docs/adr/134-versioned-import-identity-and-exact-provenance|ADR-134]].

- `source_record_hash`: byte-sensitive SHA-256 of the literal logical CSV record; non-unique.
- `dedup_fingerprint`: SHA-256 of a canonical, versioned tuple. The tuple includes domain,
  account identity, currency, and either an immutable source transaction ID or normalized date,
  amount, recipient, recipient account, and memo. Validation leaves the recipient account empty for
  bank rows (it never selected the column), so the fingerprints in the ledger are computed without
  it. The Swift importer first filled it in; commit and preview therefore also look a row up under
  that earlier form (`ImportIdentity.earlierFingerprints`), and write only the current one.
- `dedup_occurrence`: one-based position among rows with the same fallback field identity. This
  preserves two legitimate identical purchases while making a complete re-import a no-op.

Duplicate detection checks:

1. Exact versioned fingerprint lookup during commit.
2. A legacy-only occurrence count for canonical rows that predate migration 0103. The count is the
   union of exact historical source-hash matches and canonical-field matches, and each incoming
   occurrence consumes at most one existing legacy row.
3. The partial unique fingerprint index during insert, which closes concurrent import races.

### 4. Category Detection (ADR-046)

- At review time, each group surfaces its `recipient_default_category_id` plus any per-row `override_category_id`.
- The user can change the category in the review accordion. Changes apply to all rows in the group via `POST /api/import/batches/:id/rows/:rowId/category-override`.
- **Recipient picker as `trailing` (Aug 2026):** the per-group recipient-override combobox on the review accordion is a real `<button>`-based combobox, so it renders via `AccordionTrigger`'s `trailing` prop — a sibling of the trigger button — rather than nested inside it with a `stopPropagation()` click guard (invalid HTML previously; unreachable for assistive tech). Its accessible name is `t('importReview.recipientPickerLabel', { name })`. See [[docs/components/ui-components#trailing--headerclassname-props-aug-2026|UI Components: Accordion trailing]].
- A "Save as recipient default" checkbox (defaults `true` when the recipient has no current default) persists the chosen category to `recipients.default_category_id` via `PATCH /api/recipients/:id`.
- At commit, the category written into `transactions.category_id` is `COALESCE(staging.override_category_id, recipient.default_category_id, NULL)`.
- The runtime fallback `COALESCE(t.category_id, r.default_category_id)` in `transactionRepository` is preserved for backwards compatibility with rows committed before ADR-046 (which carry `category_id = NULL`).
- See [[docs/adr/046-import-review-category-assignment|ADR-046]] for full decision context.

### Account Disclosure (WP-B6, July 2026)

The review page (`ImportReviewPage`) discloses, before commit, which accounts the batch will write to:

- The preview endpoint (`GET /api/import/batches/:id/preview`) now returns each staged row's `bank_account` label (the account label parsed from the CSV; already stored by `stage.ts`, previously not exposed).
- The page groups staged rows by that label and renders a per-account summary line — "{n} transactions → **{account}**" — near the match-source totals. Rows without a label are bucketed under a muted "unspecified account" line.
- Each distinct label is cross-referenced against the existing accounts list (`GET /api/accounts?active=all`) under the D1 normalized identity (`lower(btrim(name))`). A label matching no existing account gets a "new account will be created" badge — committing such rows auto-creates the account via the DB trigger from migration `0056`.
- The Swift app also knows the labels of merged and renamed accounts ([[docs/adr/288-merged-and-closed-accounts-keep-their-past|ADR-288]]). The preview lists the ones in the file as `known_account_labels`, they get no badge, and the commit books their rows on the account they became.
- **Read-only**: the disclosure has no account override/picker; it only states where the batch will land.
- **Post-commit nudge**: when the committed batch created ≥1 new account, a follow-up success toast ("This import created {n} new account(s)") carries a "Review accounts" action that navigates to the accounts hub (`/accounts`) so the user can classify/name the new accounts. Account-derived query caches are invalidated so the hub shows them immediately.
- i18n keys: `importReview.accounts.*` (line, newBadge, unspecified) and `importReview.toast.newAccounts` / `importReview.toast.reviewAccounts` (en + nl).

### 5. Transaction Creation

- Creates transactions in main table
- Links to raw source for audit trail
- **Phase 0+**: Triggers fire-and-forget summary-table refresh (post-commit) to keep aggregations warm

## Deduplication Strategies

### Versioned Fingerprint (Canonical Table, September 2026)

New imports are deduplicated through migration 0103 metadata:

```sql
CREATE UNIQUE INDEX uq_transactions_dedup_fingerprint
  ON transactions (dedup_fingerprint_version, dedup_fingerprint)
  WHERE dedup_fingerprint IS NOT NULL;
```

The canonical input is owned by `importIdentity.ts`, not by individual adapters. Legacy
`transactions.tx_hash` values are deliberately not rewritten or backfilled because older adapters
mixed literal and reconstructed inputs. The maintained import runtime no longer depends on that
column; the versioned fingerprint index is authoritative.

**Conflict handling:**

- `INSERT ... ON CONFLICT DO NOTHING RETURNING id` is race-safe under the fingerprint index.
- A conflict returns no inserted row, so the staged row is marked as a duplicate; it does not return
  the existing transaction's ID.
- The pre-insert legacy-only occurrence count preserves idempotence for historical canonical rows
  without letting one legacy source-hash match suppress every repeated incoming occurrence.

### Bank-Specific Raw Table Hashes (Legacy — write-orphaned)

The per-bank `*_raw_transactions` tables each carry a `deduplication_hash` column and historically
provided bank-specific duplicate detection:

- `belfius_raw_transactions.deduplication_hash`
- `revolut_raw_transactions.deduplication_hash`
- `kbc_raw_transactions.deduplication_hash`
- `sabb_raw_transactions.deduplication_hash`
- `wise_raw_transactions.deduplication_hash`
- `vision_raw_transactions.deduplication_hash`
- `manual_raw_transactions.deduplication_hash`

> [!warning] These tables are no longer written by the import pipeline
> The current pipeline stages into `import_staging_rows` and dedups via the canonical
> versioned fingerprint fields (above); it never inserts into the `*_raw_transactions` tables. Their
> repository (`repositories/rawTransactionRepository`, since removed) had **zero importers** in `src/`, and only
> historical rows remain in the tables that still exist. `custom_raw_transactions` was dropped by
> the historical Alembic migration `0008_drop_custom_raw_transactions.py` (now folded into
> `db/migrations/0001_baseline.sql`).

### Field-based Matching

For manual transactions, checks:

```sql
SELECT id FROM transactions
WHERE date = $1 AND amount = $2 AND recipient_id = $3
AND is_active = true
```

### Duplicate Handling

- **Skipped**: Duplicate transactions are counted but not imported
- **Status**: Import result includes `duplicates_skipped` count

## Saved Named Custom CSV Parsers (ADR-066)

**Status:** Complete (June 2026)

Users can now save a custom CSV column-mapping configuration under a unique name and reuse it across import sessions without re-entering the column mapping each time. Saved parsers appear in the bank-source dropdown alongside pre-configured bank adapters, marked with a Bookmark icon.

### Database Storage

Saved parsers are persisted in the `custom_parser_configs` table (migration `0037_add_custom_parser_configs`):

| Column        | Type           | Notes                                                                                                                                 |
| ------------- | -------------- | ------------------------------------------------------------------------------------------------------------------------------------- |
| `id`          | SERIAL PK      |                                                                                                                                       |
| `name`        | TEXT NOT NULL  | Unique (index `uq_custom_parser_configs_name`); also used as `bank_account` label on imported transactions                            |
| `config_json` | JSONB NOT NULL | Column mapping: `{ dateColumn, dateFormat, recipientColumn, amountColumn, memoColumn, separator, encoding, skipRows, number_format }` |
| `created_at`  | TIMESTAMPTZ    |                                                                                                                                       |
| `updated_at`  | TIMESTAMPTZ    | Maintained by the shared `update_updated_at_column()` trigger                                                                         |

**Repository**: [[apps/node-backend/src/repositories/customParserConfigRepository.ts]] — `getAll`, `getById`, `getByName`, `create`, `update`, `delete`; maps `config_json` → `config` for callers. On every read it re-checks the stored config against the save-path schema of its `kind` (`storedParserConfigSchema` in `lib/parserConfigSchema.ts`, shared with the POST/PATCH request schemas). A stored config the save path would reject is a data-contract violation: it throws in tests and development and is logged elsewhere (issue paths only), and the row is still returned unchanged. See [[docs/adr/193-zod-runtime-contracts|ADR-193]].

**Backup**: `custom_parser_configs` is included in the whole-database copy (`db.sqlite3`) and travels with `.visionbak` exports.

### CRUD Endpoints

Four new endpoints under `/api/import/parsers` (see [[docs/api/imports|Imports API]] for full contracts):

| Method | Path                      | Description                                                     |
| ------ | ------------------------- | --------------------------------------------------------------- |
| GET    | `/api/import/parsers`     | List all saved parsers                                          |
| POST   | `/api/import/parsers`     | Create; 409 on duplicate name; 400 if required columns missing  |
| PATCH  | `/api/import/parsers/:id` | Update name and/or config; 404 if missing; 409 on name conflict |
| DELETE | `/api/import/parsers/:id` | Delete; 204 on success; 404 if missing                          |

### Parser Name as Bank/Account Label

The name the user assigns (e.g. `"My Savings Bank"`) is used as `adapterName` in the import pipeline. It is stored as the `bank_account` field on every imported transaction, providing the same stable label that a pre-configured adapter (e.g. `"belfius"`) provides. This ensures consistent grouping in Analytics, filters, and exports.

> [!warning] Rename impact
> Renaming a saved parser via PATCH does not retroactively update `bank_account` on existing transactions. Users who rename a parser will see a split in bank-account groupings between old and new imports.

### Frontend UX

- **Dropdown**: Saved parsers appear in the bank-source dropdown with a Bookmark icon; selecting one loads its config automatically. Under "Detect automatically" a saved parser whose mapped columns are all in the file's header is chosen when it is the only fit (ADR-268).
- **Read-only summary**: Shows the loaded parser's name and config with Edit and "Delete this parser" (confirmation dialog) buttons.
- **Create**: In custom-config mode a name field and "Save parser" button create a new saved parser.
- **Edit**: Editing a saved parser shows "Save changes" / "Cancel".
- **Hook**: [[apps/frontend/src/hooks/useCustomParserConfigs.ts]] — React Query list + mutations under cache key `['custom-parser-configs']`.
- **API client**: [[apps/frontend/src/lib/api/imports.ts]] — `listCustomParserConfigs`, `createCustomParserConfig`, `updateCustomParserConfig`, `deleteCustomParserConfig`; types `SavedParserConfig`, `CustomParserConfigPayload`.
- **i18n**: `importPage.customParser.*` keys added to `en.json` / `nl.json`.

### `stageBatch` Generic-Adapter Fallback (Latent Bug Fix)

`apps/node-backend/src/services/importPipeline/stage.ts` previously threw `Unknown adapter` when `adapterName` was not in the static adapter registry, even when a `customConfig` was present. The fix mirrors `createAdapter()` in `adapters/index.ts`: if `getAdapter(adapterName)` returns `null` and `customConfig` is present, fall back to `getAdapter("generic")`, the registry's generic adapter with its output contract ([[docs/integrations/bank-adapters#Output contract (ADR-193)|Output contract]]). Callers with an unrecognised name but no `customConfig` still receive the error (intentional — a missing mapping is a programming error).

This fix applies to all callers, not only the saved-parser path, and closes a latent failure mode for any typed free-form bank name passed with a custom config.

See [[docs/adr/066-saved-named-custom-csv-parsers|ADR-066]] for full decision context.

---

## Custom CSV Configuration (Ad-hoc, Non-Saved)

For a one-off import from an unsupported bank without saving the configuration:

```
POST /api/import/csv/custom
```

**Storage**: Custom imports use the generic import path with field-based deduplication (no dedicated raw table since migration `0008`).

Parameters:

- `bank_name`: Custom identifier
- `date_format`: e.g., "DD/MM/YYYY", "MM/DD/YYYY"
- `date_column`: Column name containing date
- `recipient_column`: Column name for recipient
- `amount_column`: Column name for amount
- `memo_column`: Optional memo/description column

## Visual CSV Column Mapper (Phase 5A)

The Import Page now features an interactive visual CSV column mapper for flexible bank format support.

### Features

- **Client-side header detection**: Reads first 16 KB of CSV via FileReader to extract headers automatically
- **Preview table**: Shows up to 5 rows of data with mapped columns highlighted
- **Configurable separators**: Auto-detect or manually select `;`, `,`, `\t`
- **Dropdown mapping**: Each required field (date, recipient, amount) maps to a CSV column via dropdown
- **Text input fallback**: For unmapped fields, optional text input for defaults or overrides
- **Validation**: Prevents import until required fields are mapped

### Implementation

- **Hook**: [[apps/frontend/src/hooks/useCsvPreview.ts]] — handles CSV parsing, header extraction, preview row generation
- **Component**: [[apps/frontend/src/features/imports/CsvColumnMapper.tsx]] — UI for dropdown mapping and preview display (moved from `components/import/` in June 2026)
- **Integration**: Replaces 4 inline text inputs in [[apps/frontend/src/pages/ImportPage.tsx]]; separator field moved above mapper
- **i18n**: New keys: `csvParsing`, `csvParseError`, `csvPreviewTitle`, `noMapping` (en + nl translations)

### Usage

1. Select CSV file or drag-and-drop
2. Choose separator (auto-detected by default)
3. Preview table shows detected headers and sample data
4. Map each required field using dropdown
5. Click import when ready

## File Headers Preview Panel (June 2026) {#file-headers-preview-panel}

**Component:** [[apps/frontend/src/features/imports/FileHeadersPanel.tsx]]  
**Helper:** [[apps/frontend/src/features/imports/csvSeparator.ts]] — `detectSeparator(rawText: string): string`

The `FileHeadersPanel` is a shared component that renders a column-name chip row and a collapsible sample-rows table as soon as a file is selected, regardless of which bank adapter is chosen. It is independent of the column-mapper UI and appears under the dropzone in both the budgeting and portfolio import paths.

### Behaviour

- **Triggers on file selection**: The panel renders immediately when the user selects (or drops) a CSV file, before any import action.
- **Separator auto-detection**: `detectSeparator` scans the first line of the raw file text for common delimiters (`;`, `,`, `\t`) and picks the one that produces the most fields. Falls back to `,`.
- **Header chips**: Each detected column name is shown as a chip. Non-CSV files produce no chips (graceful degradation).
- **Sample rows table**: Up to 5 data rows displayed in a collapsible `<details>` element, matching the column order from the header chip row.
- **Built on `useCsvPreview`**: Reuses the existing hook ([[apps/frontend/src/hooks/useCsvPreview.ts]]) — no new CSV-parsing logic.

### Retrofit into TransactionImportCard

Before this change, column-name previews appeared only in the custom-parser path (inside `CsvColumnMapper`). The `FileHeadersPanel` is now placed under the dropzone in [[apps/frontend/src/features/imports/TransactionImportCard.tsx]], so all adapter imports (Belfius, Revolut, ING, KBC, BNP, SABB, Wise, Vision, Custom) show a header preview as soon as a file is chosen.

### i18n

New `csvHeaders.*` keys added to `i18n/source/en.json` and `i18n/source/nl.json`.

### Also used in Portfolio Import

`PortfolioCsvColumnMapper` embeds the same `FileHeadersPanel`. See [[docs/features/portfolio-import#fileheaderspanel-integration|Portfolio Import — FileHeadersPanel Integration]].

---

## Streaming Import with Server-Sent Events (SSE)

For large files, use streaming import with real-time progress:

```
POST /api/import/csv/stream
Content-Type: multipart/form-data

file: <CSV file>
bank_name: belfius
```

Returns Server-Sent Events with progress updates keyed on phase:

```
event: progress
data: {"phase":"staging","current":50,"total":150}

event: progress
data: {"phase":"validating","current":50,"total":150,"errors":0}

event: progress
data: {"phase":"matching","current":50,"total":150}

event: progress
data: {"phase":"committing","current":50,"total":150,"imported":48,"duplicates":2,"errors":0}

event: complete
data: {"batchId":42,"total_processed":150,"imported":148,"duplicates":2,"errors":0}
```

### Backpressure & Resource Management (Phase C)

The streaming endpoint uses `createSseWriter(req, res)` ([[apps/node-backend/src/lib/sse.ts]]) to propagate backpressure from the HTTP client into the import pipeline:

- **SSE Write Promises:** Progress callbacks in the pipeline are `async` and `await` the SSE writer's `write()` call
- **Drain Pausing:** When client consumes events slower than the server produces them, `drainIfNeeded()` pauses the write buffer, preventing unbounded memory growth in Node.js TCP buffers
- **Connection Monitoring:** Server detects client disconnection and stops processing to conserve resources
- **Error Handling (2026-04-26):** `emitProgress` callback errors are caught and logged via `logger.warn('onProgress callback failed', { error: err?.message })` instead of being silently swallowed, ensuring visibility into callback failures while not blocking the import pipeline

### Frontend SSE Integration

[[apps/frontend/src/lib/api.ts]] handles streaming:

- **Blank-line delimited:** Parses event blocks separated by blank lines
- **Multi-line data:** Supports `data:` fields spanning multiple lines
- **Defensive parsing:** Tolerates malformed/partial SSE payloads with sanitized fallback errors
- **Error propagation:** Explicit error handling without async Promise executor anti-pattern

### Error Handling

Import routes sanitize error details to prevent exposure of internal exception messages:

- JSON responses return generic `"Import failed"` message
- SSE error events also sanitized (see [[apps/node-backend/src/routes/importRoutes.ts]])
- Batch status marked as `'failed'` with truncated error summary (2000 chars max) stored in database

## Raw Transaction Storage

The active pipeline stores source records in its existing staging tables, not in the legacy
bank-specific raw tables:

- `import_staging_rows.raw_data` preserves the exact logical CSV record.
- `source_record_hash` supports provenance integrity checks without being unique.
- `dedup_fingerprint` and its version provide canonical import identity.
- `import_batch_id` links the committed ledger row back to its batch.

This allows:

- Re-import without duplicates
- Audit trail of original data
- Multiple bank account management

Deleting a batch clears canonical `import_batch_id` through its foreign key but leaves the ledger
row and its fingerprint in place. Rollback deletes rows created by that batch. Backup and restore
include both staging and canonical identity columns. Ordinary list, preview, and export APIs do not
expose raw records or internal hashes.

The startup retention sweep deletes terminal import batches older than 30 days. Their staging rows
and exact source records cascade with the batch; canonical ledger rows and fingerprints remain.
The Swift app keeps a broker import as long as its rows are in the ledger, because the broker cash
fees and later imports read them.

## Export Formats

Vision supports transaction export in two formats:

### CSV Export

- Streaming CSV with columns: Date, Bank Account, Recipient, Memo, Amount, Currency, Balance, Category, Comment
- Optional running balance computation via JavaScript accumulator
- Formula-injection protection (neutralizes `=`, `+`, `-`, `@` prefixes)
- Endpoint: `GET /api/transactions/export/csv` (30 req/min rate limit)

### JSON Export (Phase 5A)

- Streaming NDJSON (newline-delimited JSON) format for programmatic processing
- One complete JSON object per line with fields: id, date, bank_account, recipient, memo, amount, currency, balance, category, comment
- No balance computation (direct field passthrough)
- Endpoint: `GET /api/transactions/export/json` (30 req/min rate limit)
- See [[docs/api/transactions#get-apitransactionsexportjson|Transactions API]] for full spec

### Frontend Support

- [[apps/frontend/src/pages/ImportPage.tsx]]: Dual export buttons (CSV + JSON) with `exportingFormat` state management
- i18n: `importPage.exportBtn` ("Export CSV") and `importPage.exportJsonBtn` ("Export JSON")
- Download helper: [[apps/frontend/src/lib/downloadBlob.ts]] (shared utility centralizing createObjectURL → anchor.click → revokeObjectURL pattern, used by `ExportCard` and `OwesPage`)

## Multi-Select Export Filters (Phase 13)

**Status:** Complete (April 2026)

The `ExportCard` component now provides multi-select pickers for bank accounts and categories, enabling bulk export filtering without manual comma-separated input.

### Frontend Components

#### CategoryMultiCombobox

**Path:** `[[apps/frontend/src/components/shared/CategoryMultiCombobox.tsx]]`

- **Purpose:** Select multiple categories for export filtering
- **Display:** "{n} categories" when multiple selected, "All categories" when none
- **Integration:** Replaces raw text input in `ExportCard`

#### BankAccountMultiCombobox

**Path:** `[[apps/frontend/src/components/shared/BankAccountMultiCombobox.tsx]]`

- **Purpose:** Select multiple bank accounts (real IBANs) for export filtering
- **Data source:** `useBankAccounts` hook (calls `GET /api/info/banks`)
- **Display:** "{n} accounts" when multiple selected, "All accounts" when none
- **Note:** Returns real bank account IBANs, not legacy adapter keys

#### useBankAccounts Hook

**Path:** `[[apps/frontend/src/hooks/useBankAccounts.ts]]`

- **Purpose:** React Query hook wrapping `apiClient.getDistinctBankAccounts()`
- **Cache:** 2-minute staleTime
- **Deduplication:** Shared across BankAccountMultiCombobox usage sites

### Backend Filter Building

#### buildExportFilters

**File:** `[[apps/node-backend/src/routes/transactions.ts]]`

- **Purpose:** Construct precise SQL filters for `bank_accounts` and `category_ids` query params
- **Precedence:** Plural params (`bank_accounts`, `category_ids`) take precedence over singular params (`bank_account`, `category_id`)
- **Parsing:** Comma-separated values trimmed for whitespace
- **Capping:** Both filters capped at 50 entries; excess silently ignored
- **Validation:** `category_ids` throws `ValidationError` if any value is not an integer

#### filterBuilder.buildTransactionWhere

**File:** `[[apps/node-backend/src/lib/filterBuilder.ts]]`

- **Purpose:** Build WHERE clause for transaction queries
- **Support:** Now accepts `bankAccounts` (plural, exact IN clause) and `categoryIds` (plural, IN clause)
- **Precedence:** `bankAccount` (singular, case-insensitive `ilike()` match) still takes precedence when set, but plural `bankAccounts` is preferred by routes
- **Whitespace handling:** Bank account IBANs trimmed; blank entries filtered out

### Query Parameter Contracts

#### CSV Export

```
GET /api/transactions/export/csv?bank_accounts=BE12...,BE34...&category_ids=5,7,12
```

#### JSON Export

```
GET /api/transactions/export/json?bank_accounts=BE12...,BE34...&category_ids=5,7,12
```

Both endpoints use `buildExportFilters()` to convert comma-separated strings into precise SQL IN clauses.

### i18n Keys

New keys added in Phase 13:

- `combobox.bankAccount.label` - "Bank Account"
- `combobox.bankAccount.placeholder` - "Select account..."
- `combobox.bankAccount.searchPlaceholder` - "Search accounts..."
- `combobox.bankAccount.empty` - "No accounts found"
- `combobox.categoryMulti.label` - "Categories"
- `combobox.categoryMulti.placeholder` - "Select categories..."
- `combobox.categoryMulti.searchPlaceholder` - "Search categories..."
- `importPage.bankAccounts` - "Bank Accounts"
- `importPage.categories` - "Categories"

## Attachments (Phase 5A)

Vision supports receipt and document attachments for transactions via the attachment service.

### Features

- **File upload**: Attach receipts, invoices, and supporting documents to transactions
- **Image preview**: Automatic thumbnail generation for image attachments
- **File management**: Upload, download, and delete attachments
- **Storage**: Files stored in `{ATTACHMENTS_DIR}/{txId}/{uuid}.ext` structure with relative path tracking in database
- **Size limits**: Configurable via `ATTACHMENT_MAX_SIZE_MB` environment variable (default 10 MB)
- **MIME types**: Supports PDF, JPEG, PNG, and other standard document formats

### Backend Services

- [[apps/node-backend/src/middleware/attachmentUpload.ts]]: Multipart memory buffering, declared MIME prefilter, and upload-size limit
- [[apps/node-backend/src/services/attachmentService.ts]]: Content verification, file storage, path resolution, and removal
- [[apps/node-backend/src/repositories/attachmentRepository.ts]]: Database operations (CRUD)
- [[apps/node-backend/src/routes/attachments.ts]]: Four REST endpoints for attachment management
- Historical Alembic migration `0004_attachments.py` (now part of `db/migrations/0001_baseline.sql`): Schema with transaction FK, stored_path, mime_type, size_bytes

### Frontend Components

- [[apps/frontend/src/components/shared/AttachmentPanel.tsx]]: React Query-integrated upload/list/delete UI with thumbnail preview and hover-reveal delete button
- [[apps/frontend/src/lib/api/attachments.ts]]: Typed API client for attachment operations
- [[apps/frontend/src/features/transactions/components/TransactionInspector.tsx]]: AttachmentPanel integrated into the transaction inspector

### API

See [[docs/api/attachments|Attachments API]] for endpoint contracts and examples.

## Related

- [[docs/api/imports|API: Imports]]
- [[docs/api/transactions|API: Transactions]]
- [[docs/api/recipients|API: Recipients]]
- [[docs/api/attachments|API: Attachments]]
- [[docs/adr/066-saved-named-custom-csv-parsers|ADR-066: Saved Named Custom CSV Parsers]]
- [[docs/adr/046-import-review-category-assignment|ADR-046: Import Review Category Assignment]]

## Testing References

### Phase C (April 2026)

- [[apps/node-backend/tests/routes/import.test.ts]]: Updated to mock `runImportPipeline` from the new orchestrator. Covers SSE stream behavior, recipients/categories route handling, multer middleware error paths, and backpressure scenarios.
- Removed: `importService.test`, `streamingImportService.test`, `rawTransactionImportService.test` (deleted) — superseded by pipeline integration tests.

### Phase 5A (April 2026)

- CSV column mapper integration in [[apps/frontend/src/hooks/useCsvPreview.ts]]
- Dual export (CSV + JSON) in [[apps/frontend/src/pages/ImportPage.tsx]]
- Streaming import progress tracking via SSE in [[apps/frontend/src/lib/api.ts]]

### Phase F (April 2026)

Admin observability for aggregation shadow divergences added. See [[docs/adr/016-aggregation-shadow-mode|ADR-016: Aggregation Shadow Mode]] for decision context and [[docs/api/admin|Admin API]] for monitoring endpoints.

Related testing docs: [[docs/testing/testing|Testing Documentation]], [[docs/testing/test-inventory|Test Inventory]].


## Recipient match labels

Import review labels match sources as Exact match, Suggested match, Rule match, New recipient, and Needs review. The labels are localized; match rules, similarity percentages, and review decisions are unchanged.

### Invalid source rows

Bank CSV staging now rejects a file containing unparseable transaction rows before inserting any
staging rows or committing any transactions. The error reports the rejected count and asks the user
to correct dates, amounts or CSV structure and upload again. Vision-format imports additionally
report up to ten data-row ordinals and field reasons, without echoing source values. For example,
a file with one valid row and two invalid rows now fails with two rejected rows; it cannot report
one imported transaction and zero errors.

Wise and Revolut non-completed rows, BNP refused or cancelled rows, and SABB non-settled rows keep
their intentional exclusion behavior. Their `excluded` adapter count is a subset of `skipped`;
only `skipped - excluded` blocks bank staging. Headers, configured preambles and blank lines retain
their existing handling. Portfolio staging is unchanged.

This deliberately changes previous partial-acceptance behavior for malformed bank files. Existing
parked batches cannot recover records discarded by an older parser: discard the batch and upload
the corrected original file. The failed batch retains its error summary. See [[docs/api/imports]].

## Review ordering, batched writes and chronology

Review edits are serialized in the client and commit waits for successful completion. After any
failed override, the review reloads persisted staging state; mixed group categories are represented
as mixed instead of keeping a misleading optimistic label. Unresolved failures block commit until
review/retry succeeds. On the server, overrides lock the batch and require `awaiting_review`.
Commit atomically claims a committable batch before reading rows; an override arriving afterward
returns a conflict.

Eligible rows use grouped modern/legacy duplicate lookups, bulk canonical inserts and batched
staging status writes. Bulk failures fall back to isolated per-row savepoints. Occurrence-aware
fingerprints, source hashes and chunk commit boundaries are retained. Accounts are revalidated as
active inside each chunk's `BEGIN IMMEDIATE` write transaction, which holds the single writer, so
no other writer can close them before the chunk commits. Query-count and elapsed-time measurements
on a real database remain pending; reduced source-level round trips are not a measured speedup.

Belfius sequence metadata survives staging and commit for same-day balance selection; see
[[docs/adr/206-bank-chronology]]. Rollback rejects planned-execution links and requires reopening
closed accounts before removing their ledger rows. It locks and rechecks the batch before
discovering those rows, so a stale route status cannot let rollback race a commit or review
override. The lock order is batch, accounts, then ledger rows; deletion uses only the guarded
IDs. Neither guard silently changes a plan or account.


## Feature index

- [[docs/features/index]]

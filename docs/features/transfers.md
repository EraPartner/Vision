---
title: Feature - Internal Transfers
type: feature
status: active
date: 2026-12-24
updated: 2026-12-24
tags: [feature, transfers, internal-transfer, cash-flow, reconciliation, detection, statistics, aggregations, adr-083, migration-0044, migration-0045, mark-transfer-validation, release-orphans-manual]
description: "Automatic detection of transfers between a user's own accounts via a windowed cross-batch reconciliation pass, persisted as a transfer_peer_id pairing, and excluded from cash-flow aggregates by default with a global includeTransfers toggle. 2026-06-25: markTransfer() now validates both rows exist, are active, are on different accounts, and have opposite signs; releaseOrphans() now covers MANUAL transfers."
aliases: [internal transfers, transfer detection, transfer exclusion]
---

# Feature: Internal Transfers

> [!tip] Internal transfer reconciliation
> [Open the journey](../flow-visualizer.html#internal-transfer-reconciliation). See [[docs/guides/visual-learning|Understand Vision Visually]] for the reading paths and conceptual diagrams.

> [!abstract] Overview
> Money moved between a user's own accounts (e.g. checking → savings) is recorded as two
> equal-and-opposite transactions. Counted naively they **inflate both gross income and gross
> spending** while netting to zero. Vision detects these pairs and excludes them from cash-flow
> figures by default. See [[docs/adr/083-internal-transfer-detection|ADR-083]].

## Data model

Three columns on `transactions` (migration `0044_add_transfer_pairing`):

| Field              | Type                                  | Meaning                                                         |
| ------------------ | ------------------------------------- | --------------------------------------------------------------- |
| `is_transfer`      | BOOLEAN, default false                | Excluded from cash-flow aggregates when true                    |
| `transfer_peer_id` | INTEGER, self-FK `ON DELETE SET NULL` | The matched leg                                                 |
| `transfer_source`  | TEXT `auto` \| `manual` \| `opening` \| `adjustment` \| `brokerage` | Pair, system-anchor or source-owned brokerage origin |

Storing the peer link (not just a flag) makes matches explicit, reversible, and re-evaluable when a
leg is edited or deleted.

## Proved source-owned brokerage cash

Migration 0125 adds `transfer_source='brokerage'` for the bounded complete Kinesis cash-only import.
Trade cash and confirmed own-account funding have `is_transfer=true`; card spending and separately
quoted funding-withdrawal fees have `is_transfer=false`. All components retain a null peer and real
signed amount. Source ownership prevents automatic candidate matching and auto/manual orphan
cleanup from changing their classification. No opposite bank transaction or system balance anchor
is generated. A separate fee component preserves spending while the net funding movement stays
excluded from ordinary income/expenses; card gross spending includes its fee once.

Complete immutable source and component after-images are required for repeat/rollback, and changing
an owned image blocks restoration. See [[docs/adr/189-proved-brokerage-cash-history|ADR-189]],
[[docs/features/portfolio-import]] and [[docs/api/portfolio-imports]].

## Detection — windowed, cross-batch

`transferReconciliationService.reconcileTransfers()` matches **across the whole recent corpus, not
per import batch**, so the cross-bank case works: the two legs can arrive in separate imports days
apart, and the late-arriving leg pairs with the still-open earlier one.

A candidate pair is: opposite sign, **equal amount, same currency**, on **two different own
`bank_account`s**, within **±3 days**. The pure matcher
([[apps/node-backend/src/services/calculations/transfers.ts]]) classifies candidates:

- **Single unambiguous candidate on each side → auto-marked** (`transfer_source = 'auto'`).
- **Contended (multiple candidates) → suggestion only** — surfaced via the API, never auto-picked.

Reconcile is **idempotent and self-correcting**: it releases pairs invalidated by an edit and
orphans left by a deletion before re-matching.

**Triggers:** after every import commit (before the MV refresh), after manual transaction
mutations (the transactions route uses `scheduleReconcile`), after an account merge (Swift app), and
in the startup task `backfillTransfersOnce`. The Swift app reconciles once at every start, before the
views refresh, so a pass that a quit cut off is made up for. The setting `transfers_backfilled`
records there that the first pass ran, which lets later starts show the stored summaries until the
refresh is done. In the TypeScript backend it makes the task run only once.

## Exclusion

Marked transfers are excluded from income/spending **everywhere by default**:

- Materialized views `mv_monthly_summary` and `mv_category_totals`
  (`AND t.is_transfer = false`). Account balances are computed live and still reflect the real money movement of a transfer.
- The `agg_recipient_totals` trigger (migration `0045_exclude_transfers_from_aggregations`) — a row counts only when `is_active AND NOT is_transfer`.
- The base monthly / statistics / recipient queries.
- The cash-flow forecast is **net-based**, so same-day transfer legs already net to zero — no change needed.

### `includeTransfers` toggle

The `includeTransfers` user setting (default `false`) re-includes transfers. When on, the monthly
summary and statistics reads **bypass the transfer-excluding MVs** and drop the predicate
(`getIncludeTransfers()` in `infoRepositoryHelpers`). Recipient insights and the MV-backed category
breakdown remain exclude-only.

## API

| Method | Path                                     | Purpose                                 |
| ------ | ---------------------------------------- | --------------------------------------- |
| GET    | `/api/transactions/transfer-suggestions` | Ambiguous matches awaiting confirmation |
| POST   | `/api/transactions/transfers`            | Manually confirm a pair `{ aId, bId }`  |
| DELETE | `/api/transactions/transfers/:id`        | Clear a transfer mark (and its peer)    |

The toggle is read/written through the generic settings API (`includeTransfers` key).

## Manual `markTransfer()` — Pre-flight Validation (2026-06-25)

`transferReconciliationService.markTransfer(aId, bId)` now enforces the following before
stamping either row:

| Guard                                           | Error if violated |
| ----------------------------------------------- | ----------------- |
| Both rows exist                                 | 404               |
| Both rows are active (`is_active = true`)       | 422               |
| Rows are on **different** accounts              | 422               |
| Rows have **opposite signs** (one ≥ 0, one < 0) | 422               |

Note that equal/opposite amounts and matching currencies are **not** required for manual marks.
Cross-currency and FX-fee transfers (which auto-detection rejects because it requires exact
amount matching) are the primary use case for manual marking. The validation guards only
structural sanity.

**Related code:** [[apps/node-backend/src/services/transferReconciliationService.ts]]

### Creating a transfer from the UI (ADR-181)

The **Transfer** kind of the Add Transaction sheet ([[docs/components/form-dialogs#AddTransactionSheet]]) records a move between two own accounts without a dedicated endpoint. `useCreateTransfer` creates or reuses a recipient named after the counterpart account for each leg (`POST /api/recipients`), posts the outflow (negative, sending account) and the inflow (positive, receiving account) with `POST /api/transactions`, then calls `POST /api/transactions/transfers` with the two ids, so the guards above apply (different accounts, opposite signs). If the mark fails after both rows exist, the rows are kept; reconciliation links equal-and-opposite rows on its own and either leg can be marked by hand. No API contract changed.

The Swift app writes both legs and their link as one operation, `BackendTransactionsService.createTransfer`, in one database transaction: when a leg or the link is refused, no row stays.

## `releaseOrphans()` — Now Covers MANUAL Transfers (2026-06-25)

`releaseOrphans()` previously cleared only peerless `transfer_source = 'auto'` rows. A peerless
MANUAL transfer (where the peer was deleted or deactivated) remained permanently excluded from
income/spending — a silent aggregate error.

The fix clears peerless `auto` and `manual` transfers when `is_transfer = true AND transfer_peer_id
IS NULL`. System origins and source-owned `brokerage` origins are outside this cleanup; a proved
one-sided broker movement does not require an invented bank peer. The clearing runs on every reconcile pass (after each import commit and after manual
transaction mutations).

> [!info] Existing peerless manual transfers
> Any existing peerless MANUAL transfer rows will be released (re-included in cash-flow
> aggregates) the next time `releaseOrphans()` runs. If the intention was a single-sided manual
> mark (the escape hatch for a never-imported counterpart), re-mark the row after ensuring a
> counterpart exists.

## Out of scope

- **Cross-currency** transfers (amounts differ) — manual marking only (now validated to require opposite signs but not equal amounts or same currency). In the Swift app this includes both sides of a Wise conversion.
- **Transfers with a fee** — the leg that left holds the fee (Revolut, and Wise in the Swift app), so the amounts differ: manual marking only.
- **Never-imported counterpart** (only one bank tracked) — stays counted; manual marking requires a peer to avoid being released as an orphan.

## Related

- [[docs/adr/083-internal-transfer-detection|ADR-083]] (including 2026-06-25 addendum)
- [[docs/reference/data-model|Data Model Reference]]
- [[docs/features/import|Import Feature]]
- [[docs/adr/010-phase1-aggregation-strategy|ADR-010: Aggregation Strategy]]
- [[docs/components/form-dialogs#AddTransactionSheet|AddTransactionSheet]] (creates both legs from the Transfer kind, ADR-181)

## Ownership and structural validity

Manual marking and unmarking are restricted to ordinary or reconciler-owned rows. Opening
balances, adjustments and brokerage-origin rows must be corrected through their owning workflow;
they cannot be overwritten by a bulk transfer action.

Manual pairs must remain active, reciprocal, on different non-null accounts and opposite in sign.
Reconciliation releases invalid manual pairs after structural edits or deactivation. It deliberately
retains legitimate unequal amounts and cross-currency manual pairs. Automatic pairs additionally
require equal amounts, matching currency and the configured date window. See
[[docs/api/transactions]].

Marking locks the selected rows and their discovered incoming/outgoing peer graph in ID order.
Unmarking locks both known legs in the same order. Both operations recheck membership, ownership
and pointers after acquiring the locks; a changed graph returns `409 CONFLICT` for reload and
retry. Protected origins are checked on every affected row, including old peers.

Automatic reconciliation uses bounded directional uniqueness probes rather than returning every
ambiguous edge. Suggestions are a separate paginated edge list: `limit` defaults to 200 and is
capped at 200, with `items`, `nextCursor` and `hasMore`. A row can occur on more than one page when
it has several possible peers. Confirmation still revalidates the selected pair.

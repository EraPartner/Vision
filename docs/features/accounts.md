---
title: Accounts
type: feature
status: active
date: 2026-12-26
updated: 2026-12-23
tags:
  [
    feature,
    accounts,
    adr-088,
    adr-094,
    adr-105,
    adr-107,
    balances,
    reconciliation,
    ledger,
    running-balance,
    portfolio-accounts,
    broker-holdings,
    provenance,
    wp-b2,
    wp-b3,
    wp-b4,
  ]
aliases: [accounts-feature, account-hub, account-ledger, bank-accounts]
description: The budgeting accounts surface — grouped hub, per-account ledger route with running balance, balance provenance, drift reconciliation, and account lifecycle (open/edit/merge/close/archive/delete). Rebuilt under ADR-107 as a Glance → Overview → Ledger architecture with one balance definition everywhere.
related_code:
  [
    "apps/frontend/src/pages/AccountsPage.tsx",
    "apps/frontend/src/pages/AccountDetailPage.tsx",
    "apps/frontend/src/features/accounts/",
    "apps/frontend/src/hooks/useAccounts.ts",
    "apps/node-backend/src/routes/accounts.ts",
    "apps/node-backend/src/services/accountTotalsService.ts",
    "apps/node-backend/src/routes/transactions.ts",
    "apps/node-backend/src/repositories/transactionRepository.ts",
    "apps/node-backend/src/repositories/accountBalanceSql.ts",
  ]
---

# Accounts

> [!note] ADR-088 contract phase
> Transaction and planned-transaction write identity is now `account_id` only. Responses still
> return `bank_account` as a display label resolved through `accounts.name`.
> The out-of-band column removal was applied to the maintained live database on 2026-09-08. The
> `0001` migration baseline already has the contracted shape, so fresh installations have no
> `bank_account` columns ([[docs/adr/222-typescript-migrations-kysely-baseline|ADR-222]]).

> [!note] Dormant compatibility field
> `has_cash_sleeve` remains stored and exposed by the Accounts API. Account-type defaults derive
> it, and forms continue to serialize and hydrate it for compatibility, but it has no active UI
> control or business-rule consumer. ADR-108 retains it indefinitely to avoid an otherwise
> unnecessary breaking contract change. A future removal requires a separately versioned API and
> schema decision.

> [!note] ADR-088 contract boundary
> Transaction and planned-payment APIs require `account_id` on create and accept only
> `account_id` for account changes. Responses derive their `bank_account` display label from
> `accounts.name`; the canonical transaction tables no longer need their legacy string columns.
> Free-text transaction account creation is no longer supported; create the account through the
> Accounts surface first. The maintained live database completed the out-of-band drop on
> 2026-09-08; the manual contract scripts were deleted with the Alembic tree.

The budgeting accounts surface: every bank/cash/liability entity ([[docs/adr/088-account-entity|ADR-088]]), its computed balance, and the workflows for keeping those balances trustworthy. Rebuilt under [[docs/adr/107-accounts-budgeting-ux-remake|ADR-107]] around three questions — _what do I have_ (hub), _is it right_ (ledger + provenance), _how do I fix it_ (reconcile).

## Ledger ordering and lifecycle

Same-day imported anchors use retained bank sequence where available, independently of import
arrival order. Unsequenced rows follow sequenced rows and use ID order; unknown historical
chronology is not guessed. See [[docs/adr/206-bank-chronology]].

Ledger creation, import, edits, deletions, import rollback and account closing each run in one
`BEGIN IMMEDIATE` transaction on the single writer connection
([[docs/adr/263-sqlite-replaces-postgresql|ADR-263]]). That transaction replaces the former row
locks: no other writer can run between the closed-state check and the ledger write. Closing reads
the active state and the balance, writes the adjustments and closes the account in one
transaction. A writer that runs after the close sees the closed state and asks the user to reopen
the account; it cannot add a new balance after closing. In the Swift app the same rule holds for an
opening balance, a reconcile adjustment and a merge into a closed account; its merge dialog offers
only open accounts. Metadata-only edits do not require reopening. `tests/accountLifecycleConcurrency.db.test.ts` runs an edit and a create against a
concurrent close on a real SQLite database.

## Architecture: Glance → Overview → Ledger

| Level    | Surface                                                                   | Route           |
| -------- | ------------------------------------------------------------------------- | --------------- |
| Glance   | Dashboard `BankBalancesWidget` — same numbers/names/population as the hub | `/`             |
| Overview | Grouped accounts hub                                                      | `/accounts`     |
| Ledger   | Per-account detail with running-balance ledger                            | `/accounts/:id` |

All three render the **same balance definition** for cash-bearing accounts: the ADR-094 anchor+delta computed balance (most recent stamped statement balance + active entries after it; plain sum when unstamped). Numeric balances come from `accountBalanceSql.ts`'s per-currency lateral helpers; `BALANCE_PROVENANCE_LATERAL` separately supplies the shared statement anchor and post-anchor row count (ADR-118). Holdings-only `crypto_exchange` and `wallet` accounts retain imported ledger history but do not enter Dashboard cash cards, bank balance totals, or balance history. Their portfolio holdings remain visible in Accounts and Net Worth (ADR-108).

The definition is also date-bounded ([[docs/adr/123-effective-date-current-balances|ADR-123]]).
A future-dated transaction stays visible in the ledger, but it does not affect the current balance,
provenance, drift, merge preview, or cross-workspace cash until its `APP_TIMEZONE` date. An account
or currency with only future rows remains visible with a zero current balance.

## The hub (`/accounts`)

- **Groups** (WP-B3, fixed order): _Cash & Savings_ (checking · savings · pension) → _Portfolio accounts_ (brokerage · crypto_exchange · wallet) → _Liabilities_ → _Archived_ (collapsed; any `is_active=false` account regardless of type). Accounts render as `List` rows (one list per group) sorted by display label within a group (`groupAccounts.ts`, unit-tested).
- **Per-group subtotals** and the grand **Net cash** line are computed on the server by [[docs/api/accounts#GET /api/accounts/totals|GET /api/accounts/totals]] (`services/accountTotalsService.ts`, read through `useAccountTotals(currency)`; [[docs/adr/216-server-owned-domain-calculations|ADR-216]]). Each cash-bearing account's balance partitions convert to the display currency at the latest stored rates; a partition without a stored rate is left out and the subtotal is marked incomplete. The Portfolio subtotal adds the already partitioned current holdings from the portfolio summary; holdings-only wallet and crypto-exchange accounts contribute no stale ledger cash. The **Net cash** line sums active, `in_net_worth` non-portfolio accounts — the same population as the net-worth Liquid + Liabilities figures. The browser helpers `sumConvertedBalances` and `computeNetCash` were removed from `groupAccounts.ts`, which now only groups and orders rows.
- **Portfolio-type rows** use the portfolio summary's account partition to show current holdings value and broker profit/loss. Brokerage rows compose that with their real ledger cash and balance provenance; wallet and crypto-exchange accounts are holdings-only and omit transaction, cash-drift, and Reconcile affordances. An account with no assigned position says **No assigned holdings** instead of displaying a misleading ledger zero.
- **Row interactions** (WP-B4, rebuilt on `List`/`ListRow` by [[docs/adr/187-completeness-sweep|ADR-187]]): the row and the ••• menu's **View details** item are real links to `/accounts/:id`. The drift chip and the row menu stop row activation so they do not create nested interaction. The menu also keeps **View transactions** (account-filtered Transactions page) and **Reconcile balance** (only while drift is non-zero). Everything lifecycle-shaped moved to the detail route's header menu.
- The **drift badge** on a row (statement vs computed disagreement, ADR-094) opens the Reconcile dialog directly.
- **Add account** stays in the page header (and is the one action of the empty state). It opens a right-hand `Sheet`; the component keeps its `AddAccountDialog` export name. The Advanced switches and opening balance live in that sheet.
- Account detail links use `/accounts/<id>`. The retired `/accounts?account=<id>` query form opens
  the hub and does not forward.

Account creation, opening balances, and reconciliation use the shared themed date picker. Dates display in the selected app format and save as `YYYY-MM-DD` without timezone conversion. Clearing the date blocks saving an opening balance or a fresh statement reading until a valid date is selected. The Add account calendar stays inside the sheet portal so keyboard focus remains usable.

## The ledger route (`/accounts/:id`) — WP-B4

Lazy-loaded like every page (`routePreload.ts` → `App.tsx`). Content:

- **Header**: display name; type · currency · institution subline; archived badge when inactive; a header **actions menu** with _Edit_, _Set opening balance_, _View transactions_, _Merge into…_, _Transfer portfolio lots_, _Close account_, _Archive/Restore_, _Delete_ (moved here from the hub cards). Transfer is available only for active portfolio accounts. Holdings-only wallet and crypto-exchange accounts omit _Set opening balance_ and _View transactions_. Delete on a still-referenced account (409) routes into the close flow, same as the hub used to.
- **Balance card**: the computed balance with its provenance subline (below), the **drift chip** (click → Reconcile dialog), and a **sparkline** of the running-balance series drawn from the ledger rows themselves (most recent ≤100 rows, chronological; green/red/neutral by trend) — no extra endpoint.
- **Holdings section** (portfolio-type accounts only): the portfolio summary's account partition supplies current holdings value, broker profit/loss, and oversold state above the ledger. Brokerage accounts keep their separate cash balance and provenance. Wallet and crypto-exchange accounts stop at holdings and details: they do not query or render a running cash ledger, sparkline, drift, or Reconcile control.
- **Running-balance ledger**: the account's full transaction list, newest first, in a table with Date · Description (recipient + memo) · Category · Amount · **Balance**. Loads 100 rows at a time ("Load more" grows the window).
- **Details card**: type, currency, owner, liquidity, tax wrapper, institution, spendable, in-net-worth.
- Accounts with `has_transactions=false` (portfolio shells) explain that their activity lives in the portfolio, not the ledger.

### Running balance semantics

The ledger queries `GET /api/transactions?account_id=<id>&include_balance=true&sort_by=date&sort_dir=desc`.
`include_balance=true` starts with cumulative amounts and carries the latest preceding statement
stamp's offset: `running_balance = cumulative + (stamped balance - cumulative at that stamp)`.
A zero-amount opening balance therefore resets the ledger to its recorded balance; subsequent
unstamped entries advance it. With no preceding stamp, the balance is the cumulative amount.

- The window is **partitioned by account and currency**. Unlike currencies are never added. A NULL legacy currency belongs to the EUR partition. It is **always ordered chronologically**, independent of display sort — each row's `running_balance` is the balance _after_ that transaction.
- It is evaluated over the full filtered set **before** LIMIT/OFFSET, so values stay correct across pages.
- The Swift app computes the window over every active row of the account and currency, whatever the list filters. In the Electron app the window only sees WHERE-filtered rows, so the route never applies a server-side date filter to the ledger. Excluding preceding stamps or entries would change its opening context. The `?since=` narrowing (below) is client-side for exactly this reason.
- The wire field is `running_balance` (present only under `include_balance=true`); it is distinct from the row's stored `balance` statement stamp, which supplies the reset (see [[docs/features/transactions|Transactions]]).
- The header sparkline uses only rows in the account's declared currency because one line cannot compare distinct currency balances. The ledger still exposes every row with its own currency and balance.

The full-prefix window and OFFSET pagination are retained deliberately. A
page-local or simple keyset query cannot calculate the same balance without a
separate opening-prefix aggregate, and current ledger latency does not justify
that extra protocol. The repository also retains `SELECT t.*` because
`transactionRepository.getAll()` is a shared enriched-row primitive used by the
HTTP list, tax deduction candidates, and AI expense, insight, and tax tools.
Narrowing it safely requires a consumer audit or a dedicated list projection,
not an assumption based only on the route formatter. Revisit both the
pagination/window shape and full-row projection when production query telemetry
shows a sustained ledger-list p95 above 250 ms, plans spill the running window
to disk, or profiling attributes at least 10% of response time or payload bytes
to unused transaction columns. The replacement must prove byte-equivalent
balances at every page boundary and preserve every internal consumer's required
fields.

### `?since=YYYY-MM-DD` deep-link

`/accounts/:id?since=2026-06-03` narrows the ledger to rows dated on/after the given day (a dismissible banner shows the active narrowing). This is the landing target for the Reconcile dialog's _"Show transactions since {statement date}"_ exit (wired since WP-B1's completion). Rows are compared as plain `YYYY-MM-DD` strings (no local-midnight shift), and Load-more stops once rows older than the cut-off are loaded.

## Balance provenance (WP-B2)

Every rendered current balance carries a muted subline (`useBalanceProvenance`):

- stamped: _"as of {date} bank statement + {n} entries since"_
- unstamped: _"sum of {n} entries"_

fed by `anchor_date` / `post_anchor_count` from the accounts list endpoint. The list also returns `anchored_currencies`, the currencies with a stamped balance, which the Swift Reconcile dialog uses to offer a per-currency opening balance. Shown on hub rows, the detail header, the Reconcile dialog's computed row and the dashboard widget.

## Reconcile

The drift badge/chip (`selected statement reading − reconcilable_balance`, ADR-094) opens the Reconcile dialog. `computed_balance` is the FX-converted reporting total; `reconcilable_balance` is one native currency partition. The declared `accounts.currency` partition wins whenever it exists, including at exactly zero. Only when it is absent can a sole funded foreign partition act as the compatibility fallback for a mislabelled single-currency account. The badge itself carries the statement's as-of date (_"Drift +€15,50 · statement 03/06/2026"_) and switches from destructive to **warning (amber) tone when the reading is older than 45 days** — an old anchor is age, not breakage (shared `useDriftBadge` helper; same text + tone on the hub rows, the detail header, and the dashboard `BankBalancesWidget` chips, so the surfaces cannot disagree).

If a current exchange rate is missing, `computed_balance` is a partial converted total: the
unsupported partition is excluded, its native amount remains visible on the account row, and the
account, group, and net-cash totals are marked incomplete. Merge previews use the same rule. In the
Swift app a partition of exactly zero misses nothing and marks no total incomplete. Vision never
treats an unavailable rate as 1:1 for these account surfaces
([[docs/adr/127-no-synthetic-fx-for-account-totals|ADR-127]]).

The dialog:

- **Fresh statement reading** — an amount + as-of-date input (defaults to today) with a **live drift preview** (`entered − reconcilable balance`, rounded to cents half-away-from-zero for display while each reading stores `NUMERIC(18,4)`). _Save reading_ PUTs the selected currency to `/api/accounts/:id/statement-balances/:currency`; the legacy scalar account fields remain an atomic compatibility projection of the declared-currency row. Raw input is shape-validated before parsing so typos (`12,,3`, `1234..56`) and calendar-invalid ISO dates can never reach the database. A reading dated **before today** renders an amber warning — activity after that date is already in the computed balance, so an adjustment would double-count it — with the ledger exit emphasized as the recommended path. On an unanchored account, _Record as opening balance_ also follows a valid fresh amount/date; the stored statement remains the fallback only while no reading draft exists, so an invalid or date-less draft can never silently backfill a different figure.
- **Accept computed balance** — rewrite the stored statement figure to the native reconciliation base (`reconcilable_balance`; no transaction created).
- **Add adjustment transaction** — keep the statement as truth; the server stamps one balancing ledger row.
- **Show transactions since {date}** — deep-links to `/accounts/:id?since={statement date}` (the fresh reading's date when one is entered, else the stored anchor's).

When a fresh reading is entered, both resolutions PUT that currency's reading first so the resolved drift equals the preview; a reading that already matches the ledger (inside the server's half-cent epsilon) is saved without a reconcile call. Resolutions go through `POST /api/accounts/:id/reconcile` and collapse the selected currency's drift to 0. Multi-currency accounts expose Reconcile even when the declared-currency drift is zero, so another currency's reading remains reachable. On new accounts the statement fields no longer appear in the create dialog — a starting figure is recorded via the opening-balance field; invalid non-empty amounts block account creation with localized feedback instead of silently dropping the opening entry. Later statements arrive through Reconcile (edit-Advanced keeps the raw compatibility fields).

## Lifecycle: edit · opening balance · merge · close · archive · delete

All from the detail route's header menu (WP-B4):

- **Edit** — the account form in edit mode (PATCH; emptied fields sent as explicit null to clear).
- **Set opening balance** — seeds/updates the statement anchor so manual/cash accounts get meaningful balances and drift. In the Swift app the dialog opens with the stored anchor when there is one, and saving it again makes the balance of that day exactly the typed amount, also when the day has other entries. The entry also shows in Transactions: its amount, currency and account cannot be changed there, only through this dialog; its date, payee, category and note can.
- **Merge into…** — repoints transactions/planned/holdings/funding onto a surviving account and deletes the source (irreversible; per-tree cache invalidation via `invalidateAccountRepoint`). The Swift app's preview warns when both accounts have a bank balance, because only the newest one is kept. The Swift app keeps the source's name and import identity, so its later bank and broker files land on the surviving account ([[docs/adr/288-merged-and-closed-accounts-keep-their-past|ADR-288]]). The merge is rejected before any write when the projected funding links would make the survivor self-funding or close a longer cycle. Create, edit, hard delete, and merge serialize funding-edge validation and mutation with one transaction-scoped graph lock, so a concurrent edit cannot invalidate that decision before the repoint commits. Hard delete participates because its `ON DELETE SET NULL` action removes dependent funding edges.

The account detail page shows active, unexecuted planned transactions in a separate **Upcoming planned transactions** forecast section above the posted ledger. These rows are filtered by the account's canonical `name`. They never enter the posted ledger, running balance, sparkline, load-more count, reconciliation drift, or `?since=` reconciliation view.

- **Close account** — archives the account (`is_active=false`). It leaves every current figure, and the net worth history keeps it for the days before the close; reopening brings it back as it was ([[docs/adr/288-merged-and-closed-accounts-keep-their-past|ADR-288]]). For a portfolio account, an exact server preview counts every assigned `buy`, `gift`, and `sell` row. The dialog can keep those rows on the closed account, move the complete set to another active portfolio account, or move it to Unassigned through the broker re-tag endpoint. It never splits a selection above the 500-row atomic limit. Under the configured weighted-average, FIFO, or LIFO method, the server compares the production partitioned totals before and after and rejects a move that would change global units, invested basis, or realized profit/loss. Re-tag runs before close; a re-tag failure leaves the account open, while a later close failure is reported as a partial state and retries reuse the same idempotency key, and the repeated re-tag returns a no-write replay receipt. The cash choice remains separate: the dialog defaults to requesting that the server zero the canonical account balance with one visible, dated adjustment per non-zero currency partition before closing. The server recalculates those partitions, so a stale or zero cached UI balance cannot suppress the adjustment request. When a residual is shown, the user may opt out and preserve it instead. The close and adjustments are atomic and retry-safe; adjustments do not count as income or spending. Holdings-only wallet and crypto-exchange accounts send `preserve` and never show the cash option. Ledger history is preserved. **Archive/Restore** toggles listing without the close workflow.
- **Delete** — hard delete; a 409 (still referenced) routes to the close flow instead of dead-ending.

## Transactions-page account filter

The Transactions page's actions bar has an **Account** combobox (`AccountFilterCombobox`) that sets the `account_id` query filter (FK-exact, ADR-088) plus a human-readable `filter_label` for the filter banner; "All accounts" clears it. Archived accounts are listed (their history stays reachable). The page requests `include_balance=true` and shows explicit **Currency** and **Running balance** columns. Balances stay independent per account and currency even in an all-account list.

## Testing

- `apps/frontend/src/pages/__tests__/AccountDetailPage.integration.test.tsx` — header/balance/provenance, running-balance column, header menu verbs, drift chip → Reconcile, live broker holdings/P&L states, holdings-only suppression, `?since=` narrowing + clear, not-found state.
- `apps/frontend/src/pages/__tests__/AccountsPage.integration.test.tsx` — grouped hub, current broker holdings/P&L/cash composition and subtotal states, row→route navigation, reduced row menu, and retired `?account=` query behavior.
- `apps/frontend/src/pages/__tests__/TransactionsPage.integration.test.tsx` — Account filter sets/clears `account_id`.
- `apps/node-backend/tests/routes/transactions.test.ts` — `include_balance` threading + `running_balance` on/off the wire.
- `apps/frontend/src/features/accounts/__tests__/groupAccounts.test.ts` — group assignment and ordering.
- `apps/node-backend/tests/accountTotals.db.test.ts` — real-SQLite group subtotals, Net cash population, and unconverted-currency handling for `GET /api/accounts/totals`.
- `apps/frontend/src/features/accounts/__tests__/brokerAccountMetrics.test.ts` — position-only holdings value, complete broker P&L, and oversold aggregation from the portfolio-summary partition.

### Opening-balance correction

An invalid opening balance in Add account keeps the entered text and shows a linked inline error with focus on that field. Correcting the amount clears the error. Optional blank balances, explicit zero, and signed balances keep their existing behavior.

### Merge preview and confirmation

Account merging requires a successfully loaded preview for the selected source and destination. Loading or a failed preview disables confirmation; failures offer Retry. Changing either account requires a fresh acknowledgement before merging. The backend merge rules are unchanged.

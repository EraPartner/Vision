---
title: API - Accounts
type: endpoint
method: GET, POST, PATCH, DELETE
path: /api/accounts
description: Account entity management (ADR-088) — the user's own accounts spanning budgeting cash, portfolio holdings, and liabilities
date: 2026-12-23
updated: 2026-12-23
tags: [api, accounts, account-entity, adr-088, net-worth, cash-sleeve, rename-propagation, lifecycle, normalized-identity]
status: active
aliases: [accounts-api, account-management, account-entity]
related_code: [[apps/node-backend/src/routes/accounts.ts]], [[apps/node-backend/src/services/accountService.ts]], [[apps/node-backend/src/services/accountCloseService.ts]], [[apps/node-backend/src/services/accountMergeService.ts]], [[apps/node-backend/src/services/accountTotalsService.ts]], [[apps/node-backend/src/repositories/accountRepository.ts]]
---

# Accounts API

## Overview

Accounts (ADR-088) replace the implicit free-text `bank_account` string with a real entity that
is the spine across all three workspaces — budgeting cash (the transactions ledger), portfolio
holdings, and liabilities. An account is the user's _own_ account; this is distinct from
`recipient_bank_accounts` (counterparty IBANs).

Canonical transaction and planned-transaction writes require `account_id`; their response
`bank_account` label is projected from `accounts.name`. The orthogonal flag columns
(`type` / `liquidity_class` / `spendable` / `in_net_worth` / `tax_wrapper` / `owner` /
`multi_currency_cash` / `has_cash_sleeve`) exist from migration 0050. Revolut imports now set
`multi_currency_cash` as a sticky capability, and migration 0098 stores statement readings in
`account_statement_balances`, keyed by account and currency (ADR-089 D2).

## Endpoints

### GET /api/accounts

List accounts.

**Query Parameters:**

| Parameter | Type                       | Default       | Description               |
| --------- | -------------------------- | ------------- | ------------------------- |
| active    | `true` \| `false` \| `all` | `true`        | Filter by active status   |
| limit     | integer                    | — (unbounded) | Page size, capped at 1000 |
| offset    | integer                    | `0`           | Rows to skip              |

Returns `{ items: Account[], total, links }`. Pagination is **opt-in**: send neither
`limit` nor `offset` and the response holds every matching account (`total` = that
count, no `limit`/`offset` keys). Send either and the body adds `limit` + `offset`
while `total` stays the full match count.

`computed_balance` converts each currency partition into the account currency at the latest
**stored** exchange rate (`services/currency/latestRateConversion.ts`), the same rates
`GET /api/accounts/totals` uses. Since 2026-10-19 a partition whose currency has no stored rate is
left out and listed in `unconverted_currencies` (`balance_incomplete: true`); before, an empty or
partial rate table fell back to the hard-coded `FALLBACK_RATES` constants. Covered against a real
SQLite database by [[apps/node-backend/tests/accountTotals.db.test.ts]].

### GET /api/accounts/totals

> [!info] Added 2026-10-19 (non-breaking, additive). Registered before `/:id` in the router.

Server-computed hub totals in one display currency
([[docs/adr/216-server-owned-domain-calculations|ADR-216]]), implemented by
[[apps/node-backend/src/services/accountTotalsService.ts]]. Read by `AccountsPage` (group
subtotals and the "Net cash" line) and the dashboard `AccountsList` (largest-balance ordering)
through `useAccountTotals(currency)` in `apps/frontend/src/hooks/useAccounts.ts`.

| Parameter  | Type   | Default | Description                                                     |
| ---------- | ------ | ------- | --------------------------------------------------------------- |
| `currency` | string | `EUR`   | 3-letter ISO code; anything else returns `400 VALIDATION_ERROR` |

**Response:** `{ currency, net_cash, groups: { cash, portfolio, liabilities, archived }, accounts[] }`
(OpenAPI schema `AccountTotals`, contract `AccountTotalsSchema` in
`packages/types/src/contracts/accounts.ts`).

- Every account (active and archived) converts each `balance_parts` partition on its own at the
  latest **stored** exchange rate (`services/currency/latestRateConversion.ts`). A partition whose
  currency has no stored rate is left out, never added 1:1 or at a hard-coded fallback constant;
  the account lists it in `unconverted_currencies`.
- Groups: `cash` (checking, savings, pension), `portfolio` (brokerage, crypto_exchange, wallet),
  `liabilities`, and `archived` (any inactive account). Each group returns `cash` (converted
  ledger balances, excluding the holdings-only `crypto_exchange` and `wallet` types), `holdings`
  (portfolio-summary `position` value of its portfolio-type accounts, shared summary cache),
  `total = cash + holdings`, `holdings_unavailable` (summary could not be computed), and
  `unconverted_count` / `unconverted_currencies`.
- `net_cash` sums active, `in_net_worth`, non-portfolio accounts (Cash & Savings plus
  Liabilities) with the same unconverted counters.
- `accounts[]` carries `{ id, group, converted_balance, unconverted_currencies }` per account.

Covered against a real SQLite database by [[apps/node-backend/tests/accountTotals.db.test.ts]].

### GET /api/accounts/:id

Fetch a single account (404 if not found).

### POST /api/accounts

Create an account. Body: `AccountCreate` (`name` required; all flags optional, falling back to
DB defaults — `type='checking'`, `owner='me'`, `in_net_worth=true`, `has_cash_sleeve=true`).
`currency` is validated as ISO-4217 and uppercased. Returns `201` with the created account, or
`409` if an account with that name already exists. Identity is case/whitespace-insensitive
(`lower(btrim(name))`, migration 0066 — [[docs/adr/088-account-entity|ADR-088 addendum]], D1):
"Checking" collides with "CHECKING"; the stored name keeps the creator's casing for display.
Statement readings are created through the currency-scoped endpoint below, not account creation.
Legacy scalar statement fields are rejected.

`funding_account_id`, if provided, must be a positive integer referencing an existing account
(400 `funding_account_id must be a positive integer` / 400 `funding_account_id N does not
reference an existing account` otherwise). On create there is no self id yet, so the
self-reference and funding-cycle checks below don't apply — a brand-new account can't be
anyone's ancestor.

### PATCH /api/accounts/:id

Partial update (`AccountUpdate`). `404` if not found, `409` on (normalized) name collision.

Explicit `null` **clears** a nullable metadata field (`display_name`, `institution`, or
`funding_account_id`); an omitted key leaves the field untouched. Legacy scalar statement fields
are rejected. Use the per-currency statement-balance endpoints below.

### PUT /api/accounts/:id/statement-balances/:currency

Create or replace one authoritative statement reading. The body is
`{ balance: number, date: "YYYY-MM-DD" }`; `currency` must be an uppercase ISO code. The account's
reading is stored only in `account_statement_balances`. The response is the stored reading,
`{ account_id, currency, balance, balance_date, links }`, with `balance` as a JSON number.

### DELETE /api/accounts/:id/statement-balances/:currency

Delete one currency's statement reading. This does not delete ledger entries or another
currency's reading.

**`funding_account_id` validation** (`assertFundingAccountValid`,
`apps/node-backend/src/services/accountService.ts`), all 400:

- Not a positive integer (and not `null`): `funding_account_id must be a positive integer`. The
  shape rule is `validateId`'s — a plain base-10 integer in 1..2,147,483,647 (changed 2026-08-11,
  breaking for malformed ids). It was `Number.isInteger(Number(value))`, which rejects `12abc` but
  reads `1e3` as 1000 and `0x10` as 16, so the existence check below saw a real, _different_
  account and passed it.
- Equal to the account's own id (self-funding): `funding_account_id cannot reference the account
itself`.
- Doesn't reference an existing account: `funding_account_id N does not reference an existing
account`.
- Would close a funding cycle: walking the funding chain upward from the proposed parent reaches
  the account being edited (A→B→A, or a longer chain A→B→C→A) →
  `funding_account_id N would create a funding cycle`. This check is effectively **PATCH-only**:
  on `POST /api/accounts` there is no self id yet, so a not-yet-existing account can't be anyone's
  ancestor and the walk is skipped entirely.
- A same-request FK violation (23503, e.g. the referenced account is deleted in a race) is mapped
  to 400 `funding_account_id does not reference an existing account` rather than surfacing as a
  raw 500.

Create, PATCH, delete, and merge operations that can change a funding edge validate and write
inside one `BEGIN IMMEDIATE` write transaction on the single database writer
(`withFundingGraphTransaction` in `lib/accountFundingGraphLock.ts`,
[[docs/adr/263-sqlite-replaces-postgresql|ADR-263]]). Validation and mutation therefore observe
one serialized funding graph; a concurrent PATCH cannot apply a stale, previously valid edge after
a merge repoints one of its ancestors. The raw admin database editor writes `accounts` rows in a
write transaction too. It still bypasses the validation rules above by design, so an administrator
can create an invalid edge, but it cannot race an API mutation outside the shared write order. If
the wait for the write lock times out (SQLSTATE `55P03` after `VISION_DB_LOCK_TIMEOUT_MS`, default
60000 ms), the API returns retryable `503 SERVICE_UNAVAILABLE` instead of a generic internal error.

Lifecycle ([[docs/adr/088-account-entity|ADR-088 addendum]], D5): `{ is_active: false }` stamps
`closed_at` server-side (kept on redundant re-archives); `{ is_active: true }` clears it.
`closed_at` is never accepted from the request body.

**Net worth on close ([[docs/adr/288-merged-and-closed-accounts-keep-their-past|ADR-288]]):**
`in_net_worth` is the user's choice, and closing an account does not change it. `is_active` takes a
closed account out of every current figure (net worth, the by-account table, the bank balances),
whatever `in_net_worth` says. The net worth and balance histories still count the account for the days before
`closed_at`, so closing it changes no past day. Reactivating clears `closed_at`, and the account
counts as it did before the close. (The deprecated TypeScript backend still sets
`in_net_worth = false` on close and leaves it off on reopen.)

> [!info] Account rename is identity-safe
> Transaction and planned-transaction responses project the label from `accounts.name` through
> `account_id`. Renaming an account therefore updates its displayed label without rewriting owned
> ledger rows. See [[docs/adr/088-account-entity|ADR-088 addendum]]. The Swift app stores the old
> name as an import label, so bank files that still use it keep landing on this account.

### GET /api/accounts/:id/portfolio-lot-retag-preview

Returns the exact count of `buy`, `gift`, and `sell` rows assigned to the account. When the whole
selection fits the 500-row broker re-tag limit, `transaction_ids` contains every ID in
ascending order. Above that limit the array is empty, never truncated. The close and standalone
broker-transfer dialogs use this read-only contract so investment-list pagination cannot hide
assigned lots.

### POST /api/accounts/:id/close

`CloseAccountDialog` sends an explicit balance outcome:

```json
{ "balance_handling": "adjustment" }
```

`adjustment` (the UI default when cash remains) atomically writes one dated, visible
`transfer_source='adjustment'` row per non-zero currency partition and then closes the account.
These rows do not count as income or spending. `preserve` closes without changing the ledger.
Repeating a completed close is safe and does not create duplicate adjustments. Before closing a
portfolio account, the dialog can submit the complete previewed lot selection to the bulk
broker re-tag endpoint, moving it to another active portfolio account or Unassigned. It never
chunks an over-limit selection. The re-tag transaction rejects a move that would change global
units, invested basis, or realized profit/loss under the configured cost-basis method. A failed
re-tag prevents close; if close fails after a successful
re-tag, the UI reports that partial state and reuses the idempotency key on retry; the repeated
re-tag finds the lots already on the destination and returns a no-write replay receipt. Choosing to keep
the lots preserves them on the closed account. Planned transactions and ledger history are always
preserved.

The adjustment is based on the native currency partitions as of the close date, not the
FX-converted headline total, so offsetting or temporarily unconvertible currencies are still
zeroed. Existing statement readings and future-dated ledger rows are not rewritten. Reopening can
therefore surface a stale-statement drift or later future-dated activity for explicit review.

No current total contains a closed account, so the Swift app gives it no new balance. An opening
balance, a reconcile adjustment and a merge into a closed account answer
`400 Reopen the account before changing its ledger balance`. A closed account can still be merged
into an open one, and accepting a statement reading stays possible because it adds no ledger row.

### POST /api/accounts/:id/opening-balance

Body `{ balance, date, currency? }`. Stores the one opening anchor of the account and currency; a
second call replaces it. After either call the balance on `date` is exactly the `balance` sent: when
other entries of that day already follow the stored anchor, the Swift app stores the anchor again
after them, with its comment, category, tags, splits and attachments, instead of adding those
entries on top.

### DELETE /api/accounts/:id

Returns `204 No Content` with an empty body on success. Delete is only possible with zero referencing rows (the `account_id` FKs are
`ON DELETE RESTRICT`): an account that still has transactions, planned transactions, or portfolio
lots returns `409` with a message routing the caller to **close** the account instead (lifecycle
D5: active → closed → only-if-empty deleted). SQLite reports the `RESTRICT` refusal as SQLSTATE
`23001`; the service maps it, and `23503`, to the 409. The UI opens `CloseAccountDialog` on that
409.
`404` if not found.

### POST /api/accounts/:id/merge

Merge one or more **source** accounts into this **survivor** (`:id`). Body
`{ source_ids: number[] }`. Supply 1–500 source ids; every entry must be a plain base-10 integer in
1..2,147,483,647 and none may equal the survivor `:id`. An oversized, self-referencing, or malformed
request rejects the whole operation with a `400` — no accounts are merged. (Changed
2026-08-11, breaking for malformed ids: the entries were parsed with `parseInt` and guarded by
`Number.isInteger`, which catches an unparseable entry but not a partially-parsed one, so `'12abc'`
became the integer 12 and **merged and deleted account 12** — an irreversible write to a record the
caller never named.) In one transaction (`accountMergeService`), every reference to a
source is repointed to the survivor — `transactions.account_id`, `planned_transactions.account_id`, portfolio lots
(`portfolio_transactions.account_id`), pending or retryable `portfolio_import_batches` (so their
reviewed broker destination survives), and any
`accounts.funding_account_id` — then the sources are deleted. Returns
`{ into, merged, reassigned: { transactions, planned, portfolio, funding }, stampsInterleaved }`.
`404` if the survivor or any source is missing. Irreversible (the source rows are gone; identity
lives on `account_id`). The Swift app also keeps each source's name and import identity in
`account_import_labels`, so later files of the merged account land on the survivor and an overlapping
broker file does not book its cash rows again
([[docs/adr/288-merged-and-closed-accounts-keep-their-past|ADR-288]]). Used to unify e.g. an old literal `'KBC'` account into its IBAN account
after the ADR-088 adapter change.

Before any repoint, the service evaluates the survivor's projected funding chain with every source
reference replaced by the survivor. A direct self-reference or longer cycle rejects the whole merge
with `400 Merging these accounts would create a funding-account cycle`; no references move and no
source is deleted. This validation and every repoint run in the same write transaction. In the Swift
app a merge is followed by the same transfer matching and summary refresh as an edit of a
transaction, because it releases transfers between the merged accounts. A pre-existing cycle that the merge does not create remains outside this
guard.

**Overlapping-stamp guard (WP-A3, §1 F2):** per-row `balance` stamps are per-source-bank running
balances, so merging two accounts that were both being stamped over the same period interleaves
their stamp histories — the anchor+delta computed balance would then anchor on whichever source's
latest stamp is most recent, silently dropping the other bank's balance. The merge detects
overlapping stamped-date ranges across the original accounts (`stampsInterleaved: true` in the
response) and clears the survivor's now-invalidated statement-reading collection (reversible —
re-reconcile with a fresh statement). Historical
per-row stamps are never rewritten. Sequential merges (the old account's stamps end before the
new one's begin — the label-dedup use case) are unaffected.

### GET /api/accounts/:id/merge-preview

Read-only dry-run of merging **this** account (`:id`, the source) **into**
`?into=<targetId>` (the survivor). No mutation, no locks. Returns:

```json
{
  "into": 2,
  "source": 1,
  "reassigned": {
    "transactions": 120,
    "planned": 2,
    "portfolio": 0,
    "funding": 1
  },
  "projectedBalance": 1234.5,
  "projectedBalanceCurrency": "EUR",
  "balanceParts": [{ "currency": "EUR", "balance": 1234.5 }],
  "projectedBalanceIncomplete": false,
  "unconvertedCurrencies": [],
  "stampsInterleaved": true
}
```

- `reassigned.*` — row counts that WOULD move (the same categories `POST /merge` repoints).
- `projectedBalance` — the post-merge **computed** balance: the anchor+delta definition
  ([[docs/adr/094-balance-reconciliation-drift|ADR-094]]) evaluated **per currency**
  (`computedBalanceByCurrencyAggLateral`, the same builder the accounts hub uses) over the
  **union** of survivor + source active rows as if they were already one account, each currency
  partition then converted at the latest stored rate into the survivor's native currency
  (`projectedBalanceCurrency`). It therefore equals the `computed_balance` the hub reports for
  the survivor once the merge lands.
- `balanceParts` preserves every native partition. When a required source or target exchange rate
  is unavailable, that partition is excluded from `projectedBalance`, its code appears in
  `unconvertedCurrencies`, and `projectedBalanceIncomplete` is true. No 1:1 rate is invented. In the
  Swift app a partition of exactly zero needs no rate, here and in `balance_incomplete` of the list.
- `stampsInterleaved` — the same detection the merge guard uses: would the merge interleave
  stamped balance histories (and therefore clear the survivor's statement anchor)?
- `custodyHistory` (Swift backend only, added 2026-12-14, additive) —
  `{ adjustments, transfers, records }`: the imported custody history (asset adjustments and
  asset transfers) that references the source. The Swift `POST /merge` refuses with a `400` while
  either count is above zero, because those rows restrict the source delete and a transfer between
  two merged accounts cannot be repointed (Astra consolidated C3). `records` lists at most 50 of
  them, newest first: `kind` (`adjustment` or `transfer`), `id`, `date`, `units` (decimal text),
  `investmentId`, `investmentName`, `investmentSymbol`, for a transfer `direction` (`out` or `in`)
  and `otherAccountId`, and the `importBatchId` and `importFilename` of the import that created
  it. The Swift merge dialog shows them and keeps Merge disabled.

`400` if `into` is missing or not a strict positive integer id (changed 2026-08-11: it was parsed
with `Number(...)`, so `?into=1e3` arrived as a well-formed **1000** and previewed a merge into an
account nobody named; `12abc`, `12.5`, `0x10`, `5`, `0` and `-4` are now 400s too) or equals `:id`; `404` if either account does
not exist. Intended for the merge dialog (WP-B5) to show a confirmation summary and warn before
an interleaving merge.

## UI Behaviors (AccountsPage)

### Account cards — balance display

Each account card in `AccountsPage` (`apps/frontend/src/pages/AccountsPage.tsx`) now shows
`computed_balance` (the account's ledger balance) formatted in the account's native currency when
the field is present in the API response. The balance label carries a `title` tooltip
(i18n key `accounts.balanceTooltip`).

The list response also carries `balance_parts`, `balance_incomplete`, and
`unconverted_currencies`. A missing exchange rate excludes that native partition from
`computed_balance` instead of applying a synthetic 1:1 conversion. The card shows the excluded
native amount, and the card, group subtotal, and net-cash total are marked incomplete
([[docs/adr/127-no-synthetic-fx-for-account-totals|ADR-127]]).
Since 2026-10-19 the group subtotals and net-cash total come from
[[docs/api/accounts#GET /api/accounts/totals|GET /api/accounts/totals]] and are marked incomplete from its
`unconverted_count`; the browser no longer sums converted balances.

### Drift badge — signed, currency-formatted, dated, age-aware

The list response exposes `statement_balances` as the authoritative per-currency series and
derives `drift` from the selected reading. When that statement is set and `drift` is non-zero,
the drift badge on the account card
displays a signed, currency-formatted amount with the statement's as-of date -- for example
"Drift +€15,50 · statement 03/06/2026". A reading **older than 45 days** renders the badge in
warning (amber) tone rather than destructive, with its own tooltip (i18n key
`accounts.driftStaleTooltip`); a fresh reading keeps the destructive tone and the
`accounts.driftTooltip` tooltip. The label/tone logic is shared (`useDriftBadge`,
`apps/frontend/src/features/accounts/driftBadge.ts`) across the hub cards, the account detail
header, and the dashboard `BankBalancesWidget` chips. See
[[docs/adr/094-balance-reconciliation-drift|ADR-094]] for the drift semantics.

The API defines `drift` as `selected statement reading − reconcilable_balance`, not against the
FX-converted reporting `computed_balance`. The reconciliation base uses the declared account
currency partition whenever it exists, including at exactly zero. Zero and sub-cent partitions
are filtered only for the fallback when the declared partition is absent: one remaining funded
foreign partition is treated as a mislabelled single-currency account; otherwise the base is zero
in the declared currency. `POST /api/accounts/:id/reconcile` accepts an optional `currency`, then
accepts that exact partition or creates an adjustment in it, leaving every other native currency
partition and statement reading unchanged. Its response carries `mode`, `drift`, `currency`,
`statement_balance`, `computed_balance` and `transaction` (the adjustment row
`{ id, amount, transfer_source }`, or `null` for `accept`); every money field is a JSON number.
The Reconcile dialog shows a currency selector for accounts marked `multi_currency_cash`.

### AddAccountDialog — name-required guard

The Create/Save button in `AddAccountDialog`
(`apps/frontend/src/features/accounts/AddAccountDialog.tsx`) is now `disabled` while the Name
field is blank. Previously submitting with a blank name was a silent no-op; the guard makes the
required-field constraint visible at the button level.

### MergeAccountDialog — type-mismatch note

When the user selects a merge target whose `type` differs from the source account's `type`, an
amber non-blocking note appears in `MergeAccountDialog`
(`apps/frontend/src/features/accounts/MergeAccountDialog.tsx`) using i18n key
`accounts.mergeTypeMismatch` (params: `{sourceType}`, `{targetType}`). The merge is still
allowed -- the note is informational only.

### i18n keys (2026-06-21)

| Key                          | Purpose                                                               |
| ---------------------------- | --------------------------------------------------------------------- |
| `accounts.balanceTooltip`    | Tooltip on the balance figure in the account card                     |
| `accounts.driftTooltip`      | Tooltip on a fresh drift badge                                        |
| `accounts.mergeTypeMismatch` | Amber note in MergeAccountDialog when target type differs from source |

Later additions (drift badge rework, WP-B1 completion): `accounts.driftBadge` ("Drift {amount}"),
`accounts.driftBadgeStatement` ("statement {date}"), `accounts.driftStaleTooltip` (stale-reading
tooltip); the bare `accounts.drift` key was removed with its last consumer. The Reconcile dialog's
strings live under `accounts.reconcile.*` (fresh-reading input, live preview, backdated warning,
"show transactions since" exit).

## Data model

See [[docs/reference/data-model#Account|Account]] and [[docs/adr/088-account-entity|ADR-088]].

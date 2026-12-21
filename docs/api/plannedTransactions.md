---
title: API - Planned Transactions
type: endpoint
method: GET, POST, PATCH, DELETE
path: /api/planned-transactions
description: Scheduled and recurring payment management
date: 2026-11-03
updated: 2026-11-03
tags: [api, planned, recurring, schedule, phase-3, idempotency, phase-9, decimal, money, auto-link, planned-match, june-2026]
status: active
aliases: [planned-transactions-api, planned-payments, scheduled-payments, recurring-payments, bills, subscriptions, loans]
related_code: [[apps/node-backend/src/routes/plannedTransactions.ts]], [[apps/node-backend/src/services/plannedTransactionService.ts]], [[apps/node-backend/src/repositories/plannedTransactionRepository.ts]], [[apps/node-backend/src/services/plannedMatchService.ts]], [[apps/node-backend/src/services/plannedExecutionService.ts]], [[apps/node-backend/src/services/plannedTotalsService.ts]]
---

# Planned Transactions API

## Overview

Planned Transactions manage scheduled and recurring payments. They can be simple one-time scheduled transactions or complex recurring payments with loan amortization schedules.

> [!info] Monetary Precision (Phase 9)
> All monetary values in responses (amounts, calculated payments) use **Decimal.js** for precision. Values are serialized as JSON `number` type, safe to 2 decimal places (cents). See [[docs/adr/021-decimal-arithmetic-for-monetary-values|ADR-021]] for details.

## Endpoints

### GET /api/planned-transactions

Retrieve planned transactions.

**Query Parameters:**

| Parameter    | Type    | Default | Description                                                   |
| ------------ | ------- | ------- | ------------------------------------------------------------- |
| limit        | integer | 50      | Max items (max 5000)                                          |
| offset       | integer | 0       | Items to skip                                                 |
| start_date   | string  | null    | Filter start date                                             |
| end_date     | string  | null    | Filter end date                                               |
| bank_account | string  | null    | Filter by bank account                                        |
| account_id   | integer | null    | Exact account ID filter; takes precedence over `bank_account` |
| category_id  | integer | null    | Filter by category                                            |
| recipient_id | integer | null    | Filter by recipient                                           |
| is_recurring | boolean | null    | Filter recurring                                              |
| is_executed  | boolean | null    | Filter executed                                               |
| active       | boolean | true    | Filter active                                                 |
| search       | string  | null    | Search in memo                                                |

> [!warning] `category_id` / `recipient_id` are strict ids (changed 2026-08-11, breaking for malformed ids)
> Both accept only a plain base-10 integer in 1..2,147,483,647; anything else — `12abc`, `12.5`,
> `1e3`, `0x10`, `-4`, `0`, ` 5`, `NaN` — returns `400 VALIDATION_ERROR`. Absent and empty
> (`?category_id=`) still mean _no filter_ and answer `200`. These were `parseInt`, verbatim the
> pattern removed from the transactions list endpoint: `?category_id=12abc` listed the planned
> transactions of category **12**, and a `NaN` reached Postgres as a `22P02` 500. See
> [[docs/security/input-validation#Optional id query params on the remaining list endpoints|Input Validation]].

**Response:**

```json
{
  "items": [
    {
      "id": 1,
      "planned_date": "2026-02-01",
      "account_id": 1,
      "bank_account": "BE12 3456...",
      "recipient_id": 1,
      "recipient_name": "Electric Company",
      "memo": "Monthly electricity",
      "amount": -85.0,
      "currency": "EUR",
      "category_id": 10,
      "category_name": "UTILITIES:ELECTRICITY",
      "comment": null,
      "url": "https://pay.electriccompany.be",
      "is_recurring": true,
      "recurrence_pattern": "monthly",
      "is_executed": false,
      "last_executed_date": null,
      "is_loan": false,
      "loan_type": null,
      "loan_principal": null,
      "loan_annual_interest_rate": null,
      "loan_term_months": null,
      "loan_start_date": null,
      "loan_payment_day": null,
      "loan_regular_payment_amount": null,
      "loan_first_payment_date": null,
      "loan_schedule": [],
      "executed_transaction_id": null,
      "execution_count": 0,
      "executions": [],
      "is_active": true,
      "created_at": "2026-01-01T00:00:00Z",
      "updated_at": "2026-01-01T00:00:00Z",
      "links": []
    }
  ],
  "total": 25,
  "limit": 50,
  "offset": 0,
  "links": []
}
```

### POST /api/planned-transactions

Create a planned transaction.

**Simple Transaction Request:**

```json
{
  "planned_date": "2026-02-01",
  "account_id": 1,
  "recipient_id": 1,
  "amount": -85.0,
  "memo": "Monthly electricity",
  "currency": "EUR",
  "category_id": 10,
  "is_recurring": true,
  "recurrence_pattern": "monthly",
  "url": "https://pay.electriccompany.be"
}
```

**Loan Transaction Request:**

```json
{
  "account_id": 1,
  "recipient_id": 2,
  "memo": "Car loan",
  "is_loan": true,
  "loan_type": "fixed_rate",
  "loan_principal": 25000.0,
  "loan_annual_interest_rate": 4.5,
  "loan_term_months": 60,
  "loan_start_date": "2026-02-01",
  "loan_payment_day": 1
}
```

**Required Fields:**

- account_id
- planned_date (non-loan)
- amount (non-loan)

`bank_account` is a response and list-filter field. POST and PATCH bodies use the canonical
`account_id`; the write routes reject `bank_account`. Every planned-transaction response also
returns `account_id` (null when no account is linked), so an edit form can prefill the account.

`memo` must be a string or `null` on POST, and `tags` must be an array of tag-slug strings on POST
and PATCH; anything else returns `400 VALIDATION_ERROR`.

**Loan Fields:**

- `is_loan`: true
- `loan_type`: fixed_rate, variable_rate
- `loan_principal`: Principal amount
- `loan_annual_interest_rate`: Annual interest rate
- `loan_term_months`: Term in months (1-600)
- `loan_start_date`: Start date
- `loan_payment_day`: Day of month for payment

**Recurrence Patterns:** daily, weekly, biweekly, monthly, quarterly, yearly

### GET /api/planned-transactions/:id

Get a single planned transaction.

### PATCH /api/planned-transactions/:id

Update a planned transaction.

**Supports name resolution:**

- `recipient_name`: Resolves to recipient_id
- `category_name`: Resolves to category_id (format: "GENERAL:DETAIL")

**Loan Updates:** Changing loan fields regenerates amortization schedule.

**Rate Limited:** 30 requests per minute

Implementation notes:

- Internal route refactor extracted shared helpers for PATCH flow (`parseRouteId`, `removePatchOnlyReadOnlyFields`, `resolveRecipientIdFromName`, `resolveCategoryIdFromName`, `applyLoanPatchDefaults`).
- Refactor preserves existing behavior: unresolved `recipient_name` / `category_name` does not introduce new validation errors, and loan schedule regeneration/clearing semantics remain unchanged ([[apps/node-backend/src/routes/plannedTransactions.ts]]).
- Follow-up refactor extracted shared write-path error handling (`handlePlannedTransactionWriteError`) for POST/PATCH and isolated PATCH loan schedule persistence branching in `updateLoanScheduleForPatch`; response shapes and status-code behavior remain unchanged ([[apps/node-backend/src/routes/plannedTransactions.ts]]).
- List-path optimization now computes `total` from the main paginated query via `COUNT(*) OVER()` and only runs a fallback count query when the returned page is empty; list response semantics are preserved while reducing round-trips for non-empty pages. The list also removes a redundant `exec_counts` join and derives `execution_count` from the already batched executions fetch ([[apps/node-backend/src/repositories/plannedTransactionRepository.ts]]).
- Update-path optimization now returns the enriched updated row via single CTE query (`WITH updated ... SELECT ...`) before attaching executions/loan schedule, removing update+base-refetch overhead while preserving response fields and null/not-found behavior ([[apps/node-backend/src/repositories/plannedTransactionRepository.ts]]).
- Loan PATCHes delegate to `plannedTransactionService.updateWithLoanSchedule()`, which applies the parent update, optional tag replacement, and loan-schedule replacement through client-aware repository primitives in one transaction.
- Name-resolution helpers and recurring execute-date calculation now use module-scoped imports (`dbQuery`, `calculateNextDate`) rather than per-request dynamic imports; endpoint behavior is unchanged ([[apps/node-backend/src/routes/plannedTransactions.ts]]).
- PATCH name-resolution lookups for `recipient_name` and `category_name` now run concurrently via `Promise.all`, preserving current unresolved-name behavior while reducing avoidable sequential latency when both are provided ([[apps/node-backend/src/routes/plannedTransactions.ts]]).

### POST /api/planned-transactions/:id/execute

Mark a planned transaction as executed. **Atomic and idempotent as of Phase 3.**

**Request Body:**

```json
{
  "executed_transaction_id": 123,
  "execution_date": "2026-02-01"
}
```

`executed_transaction_id` is required and must be a positive int4 id. `execution_date` is optional
and must be a `YYYY-MM-DD` date. A missing body returns `400` with
`Missing required field: executed_transaction_id` instead of a `500`; a missing `PATCH` body is
also a `400`.

**Behavior:**

- For recurring: Advances one occurrence, or completes the series at its maximum count or end date. A new execution of a completed bounded series returns `409 CONFLICT`.
- For one-time: Sets `is_executed = true`; a different new transaction cannot execute an already completed one-off.
- Records execution in `planned_transaction_executions` table
- **Idempotency:** Database UNIQUE constraint on `(planned_transaction_id, executed_transaction_id)` prevents duplicate execution rows. A duplicate execution request (same planned ID + transaction ID) returns 200 OK with the current planned state + `Idempotent-Replay: true` header instead of creating a duplicate row or error.

**Response Headers (Phase 3):**

| Header              | Value  | Meaning                                                                                                                   |
| ------------------- | ------ | ------------------------------------------------------------------------------------------------------------------------- |
| `Idempotent-Replay` | `true` | This response is a replay of an already-executed execution (unique violation caught). Safe to ignore; row already exists. |

**Response Status Codes:**

| Code | Condition                                   |
| ---- | ------------------------------------------- |
| 200  | Execution recorded or replayed (idempotent) |
| 400  | Missing `executed_transaction_id`           |
| 404  | Planned transaction not found               |
| 409  | New execution on a completed plan, inactive ledger row, stale automatic occurrence, or currency mismatch |
| 500  | Database or calculation error               |

**Idempotency Guarantee:**
The endpoint is safe to retry without risk of creating duplicate rows. Multiple requests with the same `(planned_id, executed_transaction_id)` pair always return the same result.

Implementation:

- Service method `executeAndAdvance(plannedTransactionId, executedTransactionId, executionDate, updateFields = {}, tagIdsToInherit = null)` wraps the insert-execution, parent advance, and inherited-tag writes in one transaction using client-aware repository primitives.
- The shared `executePlanned` service locks the parent before reading recurrence state and calculating the next date. This outer transaction includes the nested execute-and-advance call and final read. Automatic callers include their expected occurrence and revalidate it after locking, so two candidates for the same occurrence cannot advance successive months. Explicit manual execution retains its existing selection contract.
- New manual and automatic executions require an active ledger row and matching normalized currencies. Suggestions and automatic matching use the same currency restriction.
- Existing execution pairs are replayed before eligibility guards, so the final permitted payment can still be retried safely even if its ledger row was later deactivated.
- Automatic callers read narrow locked state and skip expanded execution/tag history hydration; normal endpoint responses retain expanded state.
- The optional `updateFields` advances recurring state in the same atomic call; optional tag IDs are copied to the executed transaction before commit.
- The execution insert uses `ON CONFLICT DO NOTHING`; an existing pair returns `{ duplicate: true }` without advancing the parent or copying tags.
- Route checks for `duplicate` flag and sets the `Idempotent-Replay` header before responding.
- `todayAppDateString()` supplies a missing execution date in the shared service.
- Mocked service and route tests cover bounds and response behavior. [[apps/node-backend/tests/plannedExecutionConcurrency.db.test.ts]] verifies persisted concurrent advancement on its own copy of the migrated SQLite template; its live run remains pending in [[projects/TODO]].

### DELETE /api/planned-transactions/:id

Permanently delete a planned transaction.

**Response:** `204 No Content` — empty body, no envelope. `404` if not found.

### GET /api/planned-transactions/totals

> [!info] Added 2026-10-19 (non-breaking). Registered before `/:id` in the router.

Server-computed planned totals in one display currency, read by the Home hero ("planned in" and
"planned out"), the planned page's "Est. monthly" figure and the window total of the planned
page's next-days strip (`next_days_total`, passed to `features/planned/NextSevenDaysStrip.tsx`)
through `features/planned/usePlannedTotals.ts`. The web app does not read the per-day `next_days`
entries yet; the strip still buckets its rows client-side for display. Implemented by
[[apps/node-backend/src/services/plannedTotalsService.ts]].

**Query Parameters:**

| Parameter  | Type   | Default | Description                                         |
| ---------- | ------ | ------- | --------------------------------------------------- |
| `currency` | string | `EUR`   | 3-letter ISO code; anything else returns `400 VALIDATION_ERROR` |

**Response:** `{ currency, today, month_end, rest_of_month, monthly_equivalent, next_days, next_days_total }` (OpenAPI schema
`PlannedTotals`, contract `PlannedTotalsSchema` in `packages/types/src/contracts/planned.ts`).

```json
{
  "currency": "EUR",
  "today": "2026-10-19",
  "month_end": "2026-10-31",
  "rest_of_month": { "incoming": 1200.0, "outgoing": -845.5, "unconverted_count": 0 },
  "monthly_equivalent": { "total": -312.4, "unconverted_count": 1 },
  "next_days": [
    { "date": "2026-10-19", "incoming": 0, "outgoing": -45.0, "unconverted_count": 0 }
  ],
  "next_days_total": {
    "from": "2026-10-19",
    "to": "2026-10-26",
    "incoming": 1200.0,
    "outgoing": -320.5,
    "net": 879.5,
    "unconverted_count": 0
  }
}
```

**Behavior:**

- Source rows are active, unexecuted planned transactions.
- `rest_of_month` counts every occurrence due from `today` to `month_end`: a recurring row
  contributes once per occurrence, bounded by `recurrence_end_date` and the occurrences left under
  `max_occurrences`. Totals are split by sign; `outgoing` is negative or zero.
- `monthly_equivalent.total` is the signed net monthly amount of recurring rows that still have
  occurrences left. The factor comes from `monthlyOccurrenceFactor` in
  `apps/node-backend/src/lib/calculations/recurrence.ts`: month cadences use `1/n` months
  (monthly 1, quarterly 1/3, yearly 1/12), day cadences use `30.4375/n` days (daily 30.4375,
  weekly 30.4375/7, biweekly 30.4375/14, `every N days` 30.4375/N). Rows with an unrecognised
  pattern are skipped.
- `next_days` (added 2026-10-19, additive) has one entry per day for `today` and the seven days
  after it (8 entries). Every recurring occurrence counts on its own day, split by sign into
  `incoming` and `outgoing`; a row without a rate is counted in that day's `unconverted_count`.
  `next_days_total` covers the same window (`from`..`to`) with `incoming`, `outgoing`, `net`, and an
  `unconverted_count` that counts rows once, not occurrences.
- Amounts are converted with the latest stored `exchange_rates` through EUR. A row whose source
  or target rate is missing is left out and counted in `unconverted_count`.
  The conversion helper is the shared `services/currency/latestRateConversion.ts`; hard-coded
  fallback constants are never used.

Covered against a real SQLite database by [[apps/node-backend/tests/plannedTotals.db.test.ts]].

### GET /api/planned-transactions/match-suggestions

> [!info] Registered before `/:id` in the router to prevent route-parameter capture.

Returns active, unexecuted planned payments that have at least one recent unlinked transaction that meets the moderate-tolerance match criteria **but** cannot be auto-linked because the match is ambiguous (0 candidates, or ≥2 planned payments matching the same transaction, or ≥2 transactions matching the same planned payment in a batch).

This endpoint is read-only and never mutates any state. The caller (frontend `MatchSuggestionsBanner`) uses it to surface candidates that the user can then confirm via the existing `POST /:id/execute` flow (opened through `LinkTransactionDialog`).

**Query Parameters:** none

**Response:** canonical collection body `{ items, total }` (unpaginated — `total` is the row count).

```json
{
  "items": [
    {
      "planned": {
        "id": 42,
        "memo": "Rent",
        "amount": -950.0,
        "planned_date": "2026-06-01",
        "recipient_id": 7,
        "recipient_name": "Landlord BV"
      },
      "candidates": [
        {
          "transaction_id": 1234,
          "amount": -940.5,
          "date": "2026-06-03",
          "recipient_name": "Landlord BV"
        }
      ]
    }
  ]
}
```

**Behavior:**

- Only active, unexecuted planned payments are considered.
- Transaction lookback is 45 days (sourced from `transactionRepository.listRecentUnlinked({ sinceDate })`).
- Loan-type planned payments (`is_loan = true`) are excluded.
- Returns an empty `items` array when `autoClearPlannedOnMatch` is `false`.
- Recipient cluster roots are resolved via `recipientRepository.getClusterRootMap` so clustered aliases are compared correctly.

**Response Status Codes:**

| Code | Condition                    |
| ---- | ---------------------------- |
| 200  | Success (may be empty array) |
| 500  | Database error               |

See [[docs/features/plannedTransactions#auto-link--auto-clear-on-ingest-june-2026|Feature: Auto-Link on Ingest]] for the full matching spec and tolerance rules.

## Loan Schedule

When creating/updating a loan, the system generates an amortization schedule:

```json
{
  "loan_schedule": [
    {
      "installment_number": 1,
      "due_date": "2026-02-01",
      "payment_amount": 466.5,
      "principal_amount": 373.25,
      "interest_amount": 93.25,
      "remaining_principal": 24626.75
    }
  ]
}
```

## Related

- [[docs/api/transactions|Transactions API]]
- [[docs/api/recipients|Recipients API]]

## Testing Coverage Note (2026-04-16 Phase 5)

Recent coverage in [[apps/node-backend/tests/routes/plannedTransactions.test.ts]] verifies:

- execute endpoint atomic idempotent behavior via `executeAndAdvance()` with duplicate detection (UNIQUE constraint on `(planned_transaction_id, executed_transaction_id)`)
- loan term bounds validation
- patch `recipient_name`/`category_name` name-to-id resolution
- loan toggle-off behavior clearing schedule and loan-specific fields
- `Idempotent-Replay` header on duplicate execution replays
- response envelope construction from `getById` calls before and after execution

Golden-fixture test suites added in Phase 3:

- [[apps/node-backend/tests/services/loanSchedule.golden.test.ts]] — Loan amortization schedule generation (amortizing, fixed_principal, interest_only types with edge cases)
- [[apps/node-backend/tests/services/recurrence.golden.test.ts]] — Recurring payment date calculation (all built-in patterns + edge cases like Jan 31 clamping, Feb 29 leap-year rollover)

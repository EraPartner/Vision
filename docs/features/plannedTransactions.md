---
title: Planned Transactions
type: feature
status: active
date: 2026-12-26
updated: 2026-12-26
tags: [feature, planned, recurring, bills, loans, phase-3, phase-12, calculations, immutability, error-handling, toast, atomic-patch, virtual-data-table, i18n-toasts, upcoming-payments-hook, occurrence-key-dismissal, june-2026, auto-link, planned-match, exchange-rates, fx]
aliases: [planned-payments, scheduled-payments, recurring-payments, bills, subscriptions, loan-amortization]
description: "Scheduled and recurring payment tracking - manage bills, subscriptions, and future expenses. June 2026: auto-link & auto-clear planned payments on match — ingested transactions are automatically linked to matching planned payments (same recipient cluster, same sign, ±5% amount, ±5 days); ambiguous matches surface as confirmable suggestions. PlannedPaymentsPage migrated from DataTable to VirtualDataTable; native alert() replaced with toast.error (new i18n keys plannedPage.toggleFailed/deleteFailed). V11: useUpcomingPlannedPayments shared hook (single fetch + shared dismissed-ID store); UpcomingPaymentsNotification renders its dashboard reminder without duplicating the planned-payments page, while native badge synchronization remains active throughout AppLayout. June 2026 (B1 fix): dismissals now keyed per occurrence (id:YYYY-MM-DD) so recurring reminders re-surface each cycle; past-dated keys pruned on load; legacy id-only entries silently dropped on next load. August 2026: Planned aggregates omit payments whose exchange rate is unavailable and visibly report the omission instead of blending currencies."
related_code: ["apps/node-backend/src/routes/plannedTransactions.ts", "apps/node-backend/src/services/plannedTransactionService.ts", "apps/node-backend/src/repositories/plannedTransactionRepository.ts", "apps/node-backend/src/services/plannedExecutionService.ts", "apps/node-backend/src/services/plannedMatchService.ts", "apps/node-backend/src/services/calculations/loanSchedule.ts", "apps/node-backend/src/lib/calculations/recurrence.ts", "apps/node-backend/src/services/recurringDetectionService.ts", "apps/frontend/src/pages/PlannedPaymentsPage.tsx", "apps/frontend/src/features/planned/PlannedPaymentsTable.tsx", "apps/frontend/src/features/planned/PlannedDueBadge.tsx", "apps/frontend/src/features/planned/plannedDueDate.ts", "apps/frontend/src/features/planned/NextSevenDaysStrip.tsx", "apps/frontend/src/features/planned/nextSevenDays.ts", "apps/frontend/src/features/planned/usePlannedTotals.ts", "apps/node-backend/src/services/plannedTotalsService.ts", "apps/frontend/src/features/planned/PlannedPaymentForm.tsx", "apps/frontend/src/features/planned/LinkTransactionDialog.tsx", "apps/frontend/src/features/planned/MatchSuggestionsBanner.tsx", "apps/frontend/src/features/planned/ExecutionHistoryDialog.tsx", "apps/frontend/src/components/notifications/UpcomingPaymentsNotification.tsx", "apps/frontend/src/components/shared/DatePicker.tsx", "apps/frontend/src/lib/dateUtils.ts", "apps/frontend/src/hooks/useUpcomingPlannedPayments.ts", "apps/frontend/src/hooks/usePlannedMatchSuggestions.ts", "apps/frontend/src/components/layout/AppLayout.tsx"]
---

# Planned Transactions

> [!tip] Recurring suggestions and posted-payment matching
> [Open the journey](../flow-visualizer.html#recurring-detection) or [the companion flow](../flow-visualizer.html#planned-payment-completion). See [[docs/guides/visual-learning|Understand Vision Visually]] for the reading paths and conceptual diagrams.

Account detail pages expose active, unexecuted plans in a separate forecast section. The section is informational: planned amounts do not affect the account's current balance, posted ledger, running-balance calculation, or reconciliation when a real posted transaction is linked to the plan. Execution does not create a new ledger row.

## List URL state

The page stores the non-default `show_all=true` list toggle in the URL. Missing or invalid values use the active-only default. Updates preserve unrelated query parameters and replace the current history entry. Since October 2026 the toggle is the "Include paused" checkbox item in the page's View menu (the same pattern as the Transactions page), and the filtered empty state offers an "Include paused" button that turns it on.

Vision's planned transaction system helps track upcoming payments, recurring bills, subscriptions, and loan repayments.

## Overview

Planned transactions represent expected financial activities that haven't occurred yet. They can be one-time or recurring. Create a plan manually or accept a detected pattern with Track; complete it by linking a real posted transaction, manually or through unambiguous auto-linking.

## Transaction Types

### One-Time Payments

Single future payments with a specific date:

- **Rent payment** - Due on the 1st of each month
- **Annual insurance** - Due once per year
- **Planned purchase** - Saving for future expense

---

### Recurring Payments

Regular payments following a recurrence pattern:

```javascript
{
  "is_recurring": true,
  "recurrence_pattern": {
    "interval": "monthly",  // daily, weekly, biweekly, monthly, quarterly, yearly
    "day_of_month": 15,    // for monthly
    "day_of_week": 1,       // for weekly (0=Sunday)
  }
}
```

**Supported Intervals:**

- Daily
- Weekly
- Biweekly
- Monthly
- Quarterly
- Yearly

---

### Loan Payments

Special handling for loans with amortization:

```javascript
{
  "is_loan": true,
  "loan_type": "mortgage",          // mortgage, personal, car, other
  "loan_principal": 200000,         // Original loan amount
  "loan_annual_interest_rate": 3.5, // Interest rate %
  "loan_term_months": 360,          // Term in months
  "loan_start_date": "2020-01-15",
  "loan_payment_day": 15,           // Day of month for payment
  "loan_regular_payment_amount": 898,
  "loan_first_payment_date": "2020-02-15"
}
```

**Loan Types:**

- Mortgage
- Personal loan
- Car loan
- Other

**Interest convention (whole-month):** the schedule charges interest per whole
month on the remaining principal — installment 1 carries a full month of
interest even when the loan starts mid-month (e.g. start on the 5th, payment
day on the 20th). There is no day-count proration; this is the standard
simplification used by `loanSchedule.ts` and matches how most consumer loan
tables are quoted.

**Repayment preview (native app, December 2026):** while the loan fields are valid,
the planned-payment form shows the monthly payment, the first due date, the total
interest and the full installment list before saving. It uses the same calculator
as the save path (`LoanRepaymentSchedule` in `VisionNativeCore`), so the preview and
the stored schedule agree. The form keeps an existing loan's original start date.

---

## Features

### Recipient Display Resolution

Planned-payment responses display the primary recipient name for rows stored
under a recipient alias, matching ordinary transaction lists and dashboard
aggregates. The stored `recipient_id` remains unchanged for editing and matching.
Search accepts both the displayed primary name and the stored alias name.

### Form UX and Date Handling

Planned payment forms now use shared input components for consistency across dialogs:

- `DatePicker` (Popover + Calendar) for due date and optional end date
- `RecipientCombobox` for recipient selection
- `CategoryCombobox` for category selection
- Shared local-date helpers in `dateUtils` (`parseLocalDateFromYmd`, `toYmd`) to avoid timezone shifts when reading/writing `YYYY-MM-DD`
- `formatDistanceToNow` now accepts a `locale` option in its options parameter and passes it to `Intl.RelativeTimeFormat`, ensuring relative date labels respect the user's locale setting (en or nl) instead of hardcoding English
- **Locale-aware date formatting (2026-04-25):** Portfolio news feed (`PortfolioNewsFeed.tsx`) now explicitly passes the `language` prop from `useLanguage()` context to all `NewsItem` components; `NewsItem` receives `locale` and forwards it to `formatDistanceToNow` options, ensuring relative timestamps display in the correct language rather than defaulting to hardcoded English

This keeps planned-payment date selection aligned with other forms and avoids native date-input overlay/stacking issues in modal contexts. Relative date labels now correctly display in the user's configured language.

Planned payment form currency defaults are now sourced from app settings consistently:

- New planned payment form defaults `currency` to `appSettings.defaultCurrency`
- Form reset after create/edit reuses `appSettings.defaultCurrency`
- Planned payment API mapping fallback currency uses configured defaults rather than hardcoded values

Code links: [[apps/frontend/src/features/planned/PlannedPaymentForm.tsx]], [[apps/frontend/src/hooks/usePlannedPayments.ts]], [[apps/frontend/src/stores/hydration/AppSettingsHydration.tsx]]

### Execution Tracking

Track when planned transactions become real transactions:

- Mark as **executed** when paid (manual tick via `POST /:id/execute`, or automatic via auto-link on ingest — see [[#auto-link--auto-clear-on-ingest-june-2026|Auto-Link on Ingest]])
- Track **last executed date**

> [!warning] No scheduler — no auto-create on due date
> There is no background scheduler and no mechanism that automatically creates a transaction when a planned payment's due date arrives. The only automated path is **auto-link on ingest** (below), which links an already-ingested real transaction back to its matching planned payment. Planned payments that are not matched by an incoming transaction must be executed manually.

---

### Due Date Notifications

Vision can alert users about upcoming payments:

- Upcoming this week
- Overdue payments
- Monthly bill summary

#### Shared hook and dismissed-occurrence store (V11 + June 2026 fix)

The app-level `UpcomingPaymentsNotification` uses the shared `useUpcomingPlannedPayments` hook. Its visible reminder is limited to the dashboard so it does not consume three rows on every route or duplicate the primary planned-payments page. The component remains mounted in `AppLayout`, so native dock/taskbar badge synchronization continues on every route.

- **Single network fetch**: One React Query instance keyed on `"upcomingPlannedPayments"`.
- **Consistent dismissal**: A module-level dismissed-occurrence `Set` backed by `useSyncExternalStore` persists to `LOCAL_STORAGE_KEYS.DISMISSED_UPCOMING_PAYMENTS`.

#### Dismissal key format (June 2026 fix — F1)

Dismissals are keyed by **occurrence**, not by row id:

```
key = `${pt.id}:${pt.planned_date.slice(0, 10)}`
// e.g. "42:2026-07-01"
```

**Why this matters for recurring payments:** Recurring planned transactions keep their `id` while `planned_date` advances each cycle. Under the previous id-only scheme, dismissing one month's rent reminder would silence every future occurrence permanently. With occurrence keys, only the specific `id:date` pair is suppressed — the next cycle surfaces as a new occurrence.

**Pruning and migration:**

- On load, entries whose date portion is strictly before today are dropped (bounds growth and removes stale dismissals).
- Legacy entries that are purely numeric (e.g. `"42"`, the old id-only format) do not match `DISMISS_KEY_RE = /^\d+:\d{4}-\d{2}-\d{2}$/` and are silently dropped. This causes a one-time re-surfacing of previously dismissed reminders — intentional, because the prior data was semantically wrong.

**`dismiss()` signature change:** The function now takes `DismissTarget | DismissTarget[]` (objects with `id` and `planned_date`), not bare ids. The banner passes the planned-transaction object(s) directly.

#### Desktop badge

The badge count is driven by `UpcomingPaymentsNotification` (non-dismissed due items count) and cleared on unmount. Electron presents it as the macOS Dock badge; the shell is macOS-only.

The top-level upcoming-planned-payments notification is dismissible with persistence:

- Dismissal state is stored in browser local storage keyed by `id:YYYY-MM-DD` (occurrence key — see above)
- Dismissing an occurrence hides it for that cycle only; recurring reminders re-surface when `planned_date` advances
- Dismissing the banner hides all currently visible upcoming planned payments for their respective occurrences

### Recurring review presentation

Recurring patterns and amount changes start as compact rows with their title, count and a visible Review action. Opening a row reveals its explanation and existing review actions. Amount changes retain warning styling; the empty state is a quiet status line.

### Recurring Detection Dismissals

Dismissals in the recurring-pattern detection panel are persistent and do not reappear after reload:

- Uses setting key `dismissed_recurring_patterns`
- Persists to backend settings (`/api/settings/:key`) so state survives sessions/devices
- Keeps a localStorage fallback (`dismissed_recurring_patterns`) when settings API is unavailable
- Users can reset these dismissals from Settings → App via “Reset dismissed recurring suggestions”
- Pattern date labels in `RecurringDetectionPanel` follow app `dateFormat` + locale settings
- Backend settings persistence now stores dismissal arrays as canonical jsonb text (`JSON.stringify` + `vision_jsonb(?)`) to prevent invalid JSON writes when dismissing suggestions

Code links: [[apps/frontend/src/features/planned/RecurringDetectionPanel.tsx]], [[apps/frontend/src/lib/dateUtils.ts]], [[apps/node-backend/src/repositories/settingsRepository.ts]]

---

---

## Auto-Link & Auto-Clear on Ingest (June 2026)

When a real transaction enters the system — either via CSV import commit or manual `POST /api/transactions` — the backend automatically checks it against active, unexecuted planned payments and links/executes any unambiguous match.

### Trigger surfaces

| Trigger                                                   | Auto-link behavior                                                                                                                     |
| --------------------------------------------------------- | -------------------------------------------------------------------------------------------------------------------------------------- |
| CSV import commit (`POST /api/import/batches/:id/commit`) | Runs after all rows are committed; never fails the import if matching errors. Returns `auto_linked_count` in the commit/upload result. |
| Manual transaction create (`POST /api/transactions`)      | Runs immediately after create; response includes `auto_linked` (cleared planned payment id, or `null`).                                |

### Match tolerance (moderate)

A planned payment matches a transaction when **all four criteria** are met:

| Criterion         | Rule                                                                                                                    |
| ----------------- | ----------------------------------------------------------------------------------------------------------------------- |
| Recipient cluster | `primary_recipient_id ?? id` must be the same cluster root on both sides (`getClusterRootMap` in `recipientRepository`) |
| Sign              | Amount signs must match (both income or both expense)                                                                   |
| Amount            | Within ±5 % of the larger amount; minimum floor of ±1 (mirrors `LinkTransactionDialog` tolerance)                       |
| Date              | Transaction date within ±5 calendar days of `planned_date`                                                              |

In the Swift app a planned payment that is assigned to an account is cleared only by a transaction of
that same account, for manual entries and imports alike (`PlannedMatching.accountAllows`, checked again
when the plan is executed). A planned payment without an account matches any account.

Loan-type planned payments (`is_loan = true`) are **excluded** from auto-match; their amortization semantics require explicit execution.

### Unambiguous-only rule

Auto-link only fires when exactly one planned payment matches exactly one transaction in the same batch (or create call). Any of the following blocks auto-link and instead surfaces the candidate as a suggestion:

- Zero planned payments match the transaction
- Two or more planned payments match the same transaction
- Two transactions in the same import batch match the same planned payment

This prevents incorrect auto-execution and leaves the user in control for any ambiguous case.

The Swift app matches an import in rounds: a repeating planned payment that was cleared moves to its next
due date and is compared again with the rows not linked yet, until a round links nothing. One statement
with three monthly rents clears three due dates. The unambiguous-only rule applies within each round.

### Auto-link execution path

A successful auto-link follows the same execution path as a manual tick:

1. Calls `plannedExecutionService.executePlanned({ id, executedTransactionId, executionDate })` (extracted from `POST /:id/execute`)
2. Records a row in `planned_transaction_executions`
3. Inherits tags from the planned payment
4. For recurring rows: advances `planned_date` one recurrence cycle

### Setting: `autoClearPlannedOnMatch`

Auto-link is gated by the `autoClearPlannedOnMatch` field in the `app_settings` JSONB blob. Default: `true` (on).

| Value            | Effect                                                               |
| ---------------- | -------------------------------------------------------------------- |
| `true` (default) | Auto-link runs on ingest and import commit                           |
| `false`          | Auto-link is skipped; matches are not surfaced as suggestions either |

Users control this toggle via **Settings → General → Auto-clear planned payments** (Switch in `GeneralTab.tsx`).

### Service files

| File                                                                   | Purpose                                                                                                                        |
| ---------------------------------------------------------------------- | ------------------------------------------------------------------------------------------------------------------------------ |
| [[apps/node-backend/src/services/plannedExecutionService.ts]]          | `executePlanned({id, executedTransactionId, executionDate})` — shared execution logic extracted from `POST /:id/execute` route |
| [[apps/node-backend/src/services/plannedMatchService.ts]]              | `matchesTolerance`, `findAutoLinkTarget`, `autoLinkTransactions` (batch + mutual-unambiguity rule), `getMatchSuggestions`      |
| [[apps/node-backend/src/repositories/plannedTransactionRepository.ts]] | New `listActiveUnexecuted()` method                                                                                            |
| [[apps/node-backend/src/repositories/transactionRepository.ts]]        | New `listRecentUnlinked({ sinceDate })` (45-day lookback, NOT EXISTS against executions table)                                 |
| [[apps/node-backend/src/repositories/recipientRepository.ts]]          | New `getClusterRootMap(ids)`                                                                                                   |

### Match Suggestions surface

When auto-link is on but a match is ambiguous, the backend exposes candidates via `GET /api/planned-transactions/match-suggestions`. The frontend surfaces these in `MatchSuggestionsBanner` on `PlannedPaymentsPage`. Each entry opens the existing `LinkTransactionDialog` so the user can confirm the link.

After the user confirms, `PlannedPaymentsPage` invalidates the `["plannedMatchSuggestions"]` React Query cache key.

**Frontend files:**

- [[apps/frontend/src/lib/api/planned.ts]] — `getPlannedMatchSuggestions()` + types `PlannedMatchSuggestion`, `PlannedMatchCandidate`
- [[apps/frontend/src/hooks/usePlannedMatchSuggestions.ts]] — React Query hook, cache key `["plannedMatchSuggestions"]`
- [[apps/frontend/src/features/planned/MatchSuggestionsBanner.tsx]] — UI banner on PlannedPaymentsPage

**i18n keys added:**

- `settings.general.autoClearPlanned` — toggle label
- `settings.general.autoClearPlannedHint` — toggle hint
- `plannedPage.suggestions.*` — suggestions banner strings
- `importReview.toast.autoLinked` — toast shown on ImportReviewPage when `auto_linked_count > 0`

---

### URL Support

Link recurring payments to their source:

```javascript
{
  "url": "https://provider.com/account/billing"
}
```

Useful for:

- Subscription management
- Online bill pay links
- Account portals

---

## Atomic Loan PATCH (2026-05-29)

`PATCH /api/planned-transactions/:id` for loan-type planned transactions applies the field update and the loan-schedule replacement in a **single database transaction** via `plannedTransactionService.updateWithLoanSchedule(id, fields, scheduleEntries)`.

**Before:** the route issued two separate calls — `repository.update()` followed by `repository.replaceLoanSchedule()`. A failure between the two left the row's header fields updated but the schedule stale (or vice versa), producing inconsistent amortization data.

**After:** the service wraps the repository's client-aware field, tag, and schedule primitives in `withTransaction(client => …)`. The same service owns create-with-tags/schedule, update-with-tags, standalone schedule replacement, and execute-and-advance transactions; the repository supplies parameterized persistence primitives:

1. `UPDATE planned_transactions SET … WHERE id = $n RETURNING id`
2. `DELETE FROM planned_transaction_loan_schedule WHERE planned_transaction_id = $1`
3. Batch `INSERT` of the new schedule rows

All three steps commit or roll back together. If the row no longer exists, `null` is returned and no schedule mutation occurs.

**Scope:** Only the PATCH path for loan-bearing rows uses this method. Non-loan PATCHes continue through `plannedTransactionService.update()`. The service's standalone `replaceLoanSchedule()` method remains for direct schedule-reset calls.

## Execution Atomicity and Idempotency

The execute endpoint is now **atomic and idempotent**:

- **Database:** A unique index on `planned_transaction_executions (planned_transaction_id, executed_transaction_id)` prevents duplicate execution pairs. The insert uses `ON CONFLICT DO NOTHING`.
- **Service:** `executePlanned` locks the planned parent row before reading its date, execution count, bounds, and tags. The read, advance calculation, execution insert, inherited tags, and final read share one transaction. Distinct concurrent executions therefore advance from successive states.
- **Calendar dates:** Execution normalizes `DATE` column values (the driver reads them as local-midnight `Date` objects) with local calendar getters and advances them with `nextOccurrenceYmd`. It does not interpret host-local midnight as an instant in `APP_TIMEZONE`; a July 1 monthly plan advances to August 1 even when the host and application timezones differ. Month-end clamping remains sequential (January 31, February 28, March 28) in the TypeScript backend; the Swift app returns to March 31 ([[docs/adr/284-planned-recurrence-day|ADR-284]]).
- **Bounds:** A new execution after maximum-count or end-date completion returns `409 CONFLICT` without inserting an execution or copying tags. Replaying an existing pair remains a `200` response with `Idempotent-Replay: true`, even after the series completes.
- **Result:** Double-clicks, retries, and network replays return the same result without creating duplicate execution rows.

See [[docs/adr/012-planned-execution-idempotency|ADR-012]] for design rationale.

[[apps/node-backend/tests/plannedExecutionConcurrency.db.test.ts]] covers concurrent distinct
payments, duplicate replay, the final bounded occurrence, and end-date completion on its own copy
of the migrated SQLite template. Live verification of these new cases is pending in [[projects/TODO]].

## Supporting Services

## Backend Route Implementation Notes

Recent backend route refactoring consolidated duplicated logic in [[apps/node-backend/src/routes/plannedTransactions.ts]] while preserving endpoint behavior:

- Shared route-id parsing via `parseRouteId(req)` across `GET /:id`, `PATCH /:id`, `POST /:id/execute`, and `DELETE /:id`
- Shared PATCH sanitization via `withoutPatchOnlyReadOnlyFields(fields)` — returns new object via destructured rest pattern, eliminating in-place mutations
- Shared name→id resolution helpers for recipient/category updates (`resolveRecipientIdFromName`, `resolveCategoryIdFromName`)
- Shared loan recalculation/defaulting helper for PATCH updates (`applyLoanPatchDefaults`)
- Shared execution-date fallback helper (`getCurrentDateString`)
- Shared write-path error handling helper for POST/PATCH (`handlePlannedTransactionWriteError`)
- Shared PATCH loan-schedule persistence branch helper (`updateLoanScheduleForPatch`)

Performance/efficiency follow-ups (behavior-preserving):

- List repository now computes `total` from `COUNT(*) OVER()` in the paginated query and only executes a fallback count query when the page is empty.
- List query removed redundant pre-aggregated execution-count join and now derives `execution_count` from the already batched executions fetch.
- Update repository path now returns enriched updated row via single CTE query (`WITH updated ... SELECT ...`) before attaching executions/schedule.
- Route-level recipient/category name resolution and recurring execute-date calculation now use module-scoped imports (`dbQuery`, `calculateNextDate`) instead of per-request dynamic imports.
- PATCH recipient/category name-resolution now executes in parallel via `Promise.all`, preserving unresolved-name behavior while reducing sequential lookup latency when both fields are present.
- **Execution history loading optimization (2026-04-25):** `PlannedPaymentsPage.tsx` now wraps `loadExecutionHistory` in `useCallback([payments])` to prevent function recreation on every render, reducing unnecessary dependency array churn and improving efficiency when the history modal is opened.

These changes preserve API payloads/status semantics while reducing hot-path overhead.

This refactor reduced handler duplication and improved maintainability without changing API contracts, response payload shapes, or status-code behavior.

### Calculation Services (Phase 3 — Canonical Paths)

**Note:** Calculation services have been relocated to `apps/node-backend/src/services/calculations/` as part of Phase 3 of the non-portfolio refactor. The old `loanRepaymentService` and `recurrenceService` paths no longer exist; use the canonical paths below.

### `lib/calculations/recurrence.ts`

**File:** [[apps/node-backend/src/lib/calculations/recurrence.ts]]

Calculates next occurrence dates for recurring planned transactions. Pure calculation function with no I/O side effects.

**Supported Patterns:** `daily`, `weekly`, `biweekly`, `monthly`, `quarterly`, `yearly`, and custom `every N days`.

| Function                                  | Purpose                                       |
| ----------------------------------------- | --------------------------------------------- |
| `calculateNextDate(currentDate, pattern)` | Returns next date based on recurrence pattern |
| `isValidPattern(pattern)`                 | Validates pattern string                      |
| `getSupportedPatterns()`                  | Returns array of supported pattern names      |

**Implementation Details (2026-04-25):** Month-end clamping uses a double-modulo pattern `((targetMonthIndex % 12) + 12) % 12` to normalize negative month indices to their zero-based month equivalents (e.g., `-1` → `11` for December). This ensures that month arithmetic in TZ-aware contexts correctly handles month overflow/underflow before converting back to UTC.

Day-based recurrence also advances on the `APP_TIMEZONE` wall-clock calendar rather than by a fixed 24-hour UTC duration. Daily and weekly schedules therefore keep their calendar dates across the autumn daylight-saving transition; daily expansion neither repeats the fall-back day nor drops an inclusive horizon date.

#### Recurrence advancement: sticky month-end clamp (2026-06-11)

> [!important] The Swift app no longer does this (2026-12-22)
> The Swift app stores the original day in `planned_transactions.recurrence_day` and returns to it: January 31, February 28, March 31. See [[docs/adr/284-planned-recurrence-day|ADR-284]]. The rest of this section describes the deprecated TypeScript backend.

When `POST /:id/execute` advances a recurring planned transaction it calls `calculateNextDate(baseDate, recurrence_pattern)` where `baseDate` is the row's current `planned_date`. The next date is then stored via `toAppDateString(nextDate)`.

`addMonthsClampedInAppTz` clamps the day-of-month to the last valid day of the _target_ month:

```
Jan 31  --[+1 month]--> Feb 28   (28 stored; Feb has no 31st)
Feb 28  --[+1 month]--> Mar 28   (advance chains from 28, not from the original 31)
Mar 28  --[+1 month]--> Apr 28   (stays at 28 forever)
```

**This "sticky clamp" is intentional, documented behavior.** The alternative — storing the user's original day-of-month as a `preferred_day` anchor and restoring it each cycle (the pattern used in `loanSchedule.ts#addMonthsAtDay`) — was considered and deliberately not implemented. Reasons:

- Planned transactions are created with a single `planned_date` field; there is no separate anchor column.
- The sticky behavior is transparent and deterministic: the stored `planned_date` is always the actual next due date, with no hidden state.
- Adding a `preferred_day` column is a possible future enhancement but requires a migration and a UI affordance for users to understand the gap.

> [!info] Scope of this note
> The 2026-04-25 note above this section describes the _double-modulo math_ for normalizing month indices (a low-level arithmetic detail). This section describes the _anchor semantics_: that after a clamp the chain advances from the clamped date, not from a remembered original day-of-month. These are separate concerns.

The code comment in `routes/plannedTransactions.ts` at the `updateFields.planned_date` assignment points to this section: `(Day-of-month anchor is intentionally sticky-clamped — see docs/features planned-transactions.)`

### `services/calculations/loanSchedule.ts`

**File:** [[apps/node-backend/src/services/calculations/loanSchedule.ts]]

Generates amortization schedules for loan-type planned transactions. Pure calculation function with no I/O side effects.

**Supported Loan Types:**

- `amortizing` — Fixed monthly payment (principal + interest), calculated using standard annuity formula
- `fixed_principal` — Equal principal payments + declining interest
- `interest_only` — Interest-only payments, full principal due at final installment

**Key Functions:**

| Function                       | Purpose                                                                                                     |
| ------------------------------ | ----------------------------------------------------------------------------------------------------------- |
| `validateLoanConfig(config)`   | Validates loan parameters (principal, rate, term, payment day, start date). Max term: 600 months (50 years) |
| `generateLoanSchedule(config)` | Generates full amortization schedule with per-installment breakdown (principal, interest, remaining)        |

**Schedule Output:** Each installment includes `installment_number`, `due_date`, `payment_amount`, `principal_amount`, `interest_amount`, `remaining_principal`.

**Testing:** Covered by golden-fixture test suites in [[apps/node-backend/tests/services/loanSchedule.golden.test.ts]] and [[apps/node-backend/tests/services/recurrence.golden.test.ts]]. See [[docs/reference/code-patterns#golden-fixture-pattern|Code Patterns: Golden-Fixture Pattern]] for workflow.

> [!info] Locked contracts (Phase 8)
> Amortization and recurrence invariants are pinned by property tests in [[apps/node-backend/tests/property/loanSchedule.property.test.ts]] and [[apps/node-backend/tests/property/recurrence.property.test.ts]]. Locked invariants include: sum of principal rows = original principal (amortizing), remaining principal monotonically decreases, recurrence `calculateNextDate` is strictly forward-moving and cadence-consistent. See [[docs/testing/testing#property-test-pattern-phase-8|Property Test Pattern]] and [[apps/node-backend/tests/golden/INVENTORY.md|Calculation Inventory]].

### `recurringDetectionService.ts`

**File:** [[apps/node-backend/src/services/recurringDetectionService.ts]]

Analyzes transaction history to detect recurring payment patterns and suggests planned transactions.

**Detection Algorithm:**

1. Groups transactions by canonical recipient and flow direction. Transactions recorded under aliases roll up to the primary recipient and use its name; planned-payment matching uses the same recipient-cluster root.
2. Calculates intervals between consecutive transactions
3. Computes interval statistics: mean, **median (true median, averaging two middle values for even-length arrays)**, standard deviation
4. Matches against known patterns (weekly, biweekly, monthly, quarterly, yearly) with tolerance
5. Detects custom regular intervals using coefficient of variation (< 25%)
6. For each of the three most recent charges, compares it with the immediately preceding
   chronological charge and flags an absolute amount change greater than 5%
7. Computes confidence score (0-100) based on consistency, occurrence count, and amount stability

**Minimum Requirements:** 3 occurrences to consider a pattern.

**Swift app only:**

- Each currency of a payee is its own series, so a payee that changed its currency shows no price
  change.
- Transfers between own accounts are left out, unless Settings counts transfers as income and
  spending.
- A series is dropped once two intervals plus five days have passed since its last payment.
- A monthly, quarterly or yearly payment is expected on its usual day of the month; Track plans it
  on that date.
- "Already planned" looks at open planned payments only, not at one that was paid.

**Output per Pattern:**

- `detectedPattern` — Pattern name (weekly, monthly, custom, etc.)
- `medianDays` — True median interval in days (for even-length samples, average of two middle values)
- `customIntervalDays` — Custom interval value (for non-standard patterns)
- `consistency` — Percentage match (0-100)
- `confidence` — Overall confidence score
- `predictedNext` — Predicted next occurrence date
- `amountChanges` — Recent amount deviations
- `isAlreadyPlanned` — Whether recipient already has a planned transaction

**Correctness Note (2026-04-25):** The median calculation now correctly computes the true median for even-length interval arrays by averaging the two middle values. This affects pattern classification for samples with even occurrence counts, especially near tolerance boundaries where the choice between two candidate patterns depends on precise median computation.

---

## Bill Reminders (Phase 6)

New endpoint to fetch upcoming bills within a specified number of days, useful for dashboard notifications and quick checks.

**Endpoint:** `GET /api/planned-transactions/due-soon?days=N`

**Query Parameters:**

| Parameter | Type    | Default | Max | Description               |
| --------- | ------- | ------- | --- | ------------------------- |
| `days`    | integer | 7       | 90  | Look-ahead window in days |

**Response:** List of active, unexecuted planned transactions with planned dates within the next N days, sorted by date.

**Example:**

```http
GET /api/planned-transactions/due-soon?days=14
```

Returns bills due in the next 14 days (common use: dashboard notification banner, weekly bill checklist).

**i18n Keys (Phase 6):**

- `planned.dueSoon` — "Due Soon"
- `planned.dueSoonEmpty` — "No bills due in the next N days"
- `planned.dueSoonTitle` — "Upcoming Bills"
- `planned.dueInDays` — "Due in X days"
- `planned.overdueBy` — "X days overdue"

---

## API Endpoints

| Method | Endpoint                                      | Description                                                      |
| ------ | --------------------------------------------- | ---------------------------------------------------------------- |
| GET    | `/api/planned-transactions`                   | List planned transactions                                        |
| POST   | `/api/planned-transactions`                   | Create planned transaction                                       |
| GET    | `/api/planned-transactions/:id`               | Get single planned transaction                                   |
| PATCH  | `/api/planned-transactions/:id`               | Update planned transaction                                       |
| DELETE | `/api/planned-transactions/:id`               | Delete planned transaction                                       |
| POST   | `/api/planned-transactions/:id/execute`       | Execute as transaction                                           |
| GET    | `/api/planned-transactions/due-soon`          | Upcoming bills within N days (Phase 6)                           |
| GET    | `/api/planned-transactions/match-suggestions` | Ambiguous auto-link candidates for user confirmation (June 2026) |

---

## Use Cases

### Personal Finance

- **Rent/Mortgage** - Regular housing payments
- **Utilities** - Recurring bills
- **Subscriptions** - Netflix, Spotify, software
- **Insurance** - Health, car, home insurance

### Business Finance

- **Vendor payments** - Regular supplier payments
- **Payroll** - Salary schedules
- **Tax estimates** - Quarterly tax payments

### Debt Management

- **Loan tracking** - Monitor payoff progress
- **Extra payments** - Track additional principal payments
- **Refinancing** - Compare loan terms

---

## Integration with Transactions

When a planned transaction is executed:

1. Creates a new transaction
2. Links to the planned transaction
3. Updates execution history
4. Triggers analytics recalculation

---

## Best Practices

1. **Review regularly** - Check upcoming payments weekly
2. **Set reminders** - Enable notifications for due dates
3. **Categorize** - Assign categories to automate
4. **Track loans** - Use loan features for accurate amortization

---

## Frontend Components

### Planned page on the design system (October 2026, ADR-183)

- The page is titled "Planned". Header actions are a View menu (checkbox item "Include paused"), a ••• menu (`plannedPage.menu`) holding "Payment history", and the primary "Add payment" button.
- `PlannedPaymentsTable` has no status column. Each row carries a worded "Mark as paid" button (disabled for paused rows; replaced by a "Paid" badge that links to `/transactions?transaction_id=…` once executed), a "Paused" badge when `is_active` is false, and a row ••• menu (`plannedPage.rowMenu`, "Actions for {name}") with Edit, Pause or Resume, and Delete.
- Add to Calendar… in the Swift app's row menu, or a drag of the payment's name, hands the payment to the Mac's calendar app as an all-day event
  (`PaymentCalendarFile`): it repeats and ends as the payment does and leaves out the amount ([[docs/adr/295-mac-app-second-pass|ADR-295]]).
- Pause and Resume act immediately and confirm with an undo toast ("Payment paused" / "Payment resumed" with the payment name and an Undo action that flips the row back). Delete keeps its destructive confirm dialog because the backend has no restore endpoint for a deleted planned transaction.
- "Mark as paid" opens `LinkTransactionDialog`, titled "Mark {name} as paid", whose description explains in one sentence that the chosen transaction is linked and the payment recorded on the transaction's date. The backend `POST /api/planned-transactions/:id/execute` still requires `executed_transaction_id`, so marking as paid always goes through the link dialog.
- The empty state ("Nothing planned yet") offers one "Add payment" action; with the active-only filter hiding every row it offers "Include paused" instead. The old empty-state key no longer reads "New payment".
- `NextSevenDaysStrip`, `MatchSuggestionsBanner`, `RecurringDetectionPanel` and `ExecutionHistoryDialog` were restyled with the type ramp, label colours, `rounded-card corner-continuous` surfaces and the `List` primitive; their behaviour, roles and accessible names are unchanged (the recurring disclosures still default to collapsed, the banner still reviews the first suggestion).

### PlannedPaymentForm

Right-hand sheet (`Sheet`, `side="right"`, the `AddTransactionSheet` pattern) for creating and editing planned transactions. Supports both one-time payments and recurring payments with optional loan configuration. The title is "New payment" or "Edit payment"; the footer carries a live hint naming the first missing required field ("Enter a name.", "Enter an amount.", "Choose a bank account.") or the keyboard affordance, a ghost Cancel and the primary "Add payment" / "Save changes" button. The direction (expense/income) is a `SegmentedControl`, locked to expense for loans.

**Props:**

| Prop           | Type              | Description                                |
| -------------- | ----------------- | ------------------------------------------ |
| `open`         | `boolean`         | Sheet open state                           |
| `onOpenChange` | `(open) => void`  | Open state change handler                  |
| `onSubmit`     | `(data) => void`  | Submit handler with PlannedPayment payload |
| `initial`      | `PlannedPayment?` | Pre-fill values for editing mode           |

**Form Fields:**

- Name, amount, currency, due date
- Recurring toggle with frequency selector (daily, weekly, biweekly, monthly, quarterly, yearly, custom)
- Loan toggle with loan type (amortizing, fixed_principal, interest_only)
- Loan fields: principal, annual interest rate, term months, payment day
- Recurring limits: end date, max occurrences
- Recipient, category, bank account, notes, URL

**Validation:**

- Name and due date always required
- Amount required for non-loan payments; the Swift app refuses zero
- Loan requires principal, rate, and term (1-600 months)
- When loan is enabled, recurrence inputs are cleared before submission
- A blocked submit shows an inline error beside each invalid field, links the message through
  `aria-describedby`, and focuses the first invalid field. The form does not use native `alert()`
  dialogs for validation.

**Code**: [[apps/frontend/src/features/planned/PlannedPaymentForm.tsx]]

### LinkTransactionDialog (2026-04-26)

Extracted dialog component that manages linking a transaction execution to a planned payment. Owns all state for transaction search, filtering, and linking UI.

**Props:**

| Prop           | Type                                                                         | Description                            |
| -------------- | ---------------------------------------------------------------------------- | -------------------------------------- |
| `open`         | `boolean`                                                                    | Dialog open state                      |
| `onOpenChange` | `(open: boolean) => void`                                                    | Open state change handler              |
| `payment`      | `PlannedPayment \| null`                                                     | Planned payment to link transaction to |
| `onExecute`    | `(paymentId: number, txId: number, executionDate?: string) => Promise<void>` | Called when user confirms link         |

**Internal State:**

- `txSearchQuery` — Transaction search input
- `candidateTxs` — Matching transactions from API
- `txLoading` — Search in progress
- `actionLoading` — Execution in progress
- `selectedTxId` — Selected transaction ID
- `txFilters` — Filter object with recipient, dates, bank account, amount matching

**Behavior:**

- Initializes filters from the planned payment's recipient, bank_account, and a **search window that opens ~14 days before the due date** (upper bound stays open). The pre-window ensures direct debits that post a few days early are included; the open upper bound catches late postings. The `start_date` filter is therefore `due_date − 14 days`; `end_date` is not sent.
- Dialog title is `plannedPage.link.title` ("Mark {name} as paid"); the description (`DialogDescription`) explains the link in one sentence (`plannedPage.link.intro`) followed by the planned payment's due date using i18n key `plannedPage.link.dueOn` ("Due {date}") (2026-06-25, retitled October 2026).
- Filters sit in a labelled "Narrow the list" group; candidates render as a `RadioGroup` inside a `List` (one labelled radio per row with memo or payee, payee · date, and signed `Money`). Rows no longer print the raw transaction id.
- **Recipient Resolution (2026-04-26):** When the planned payment has a `recipient_id`, the dialog:
  1. Fetches the recipient object to resolve the cluster root
  2. Uses `primary_recipient_id` if present (indicating the recipient is an alias in a cluster), otherwise uses the recipient's own ID
  3. Sets `txFilters.recipient_id` to the resolved cluster root ID
  4. Passes this to the API, which applies the filter `(t.recipient_id = $X OR r.primary_recipient_id = $X)` to include both the primary recipient's transactions and all alias transactions
  5. Shows helper text "Includes transactions from linked recipients" when in linked-recipient mode
- When user manually edits the recipient text input, `recipient_id` is cleared and search falls back to text-based matching
- Debounced transaction fetch on filter changes
- Shows matching transactions with amount, date, recipient
- **Execution date = linked transaction's date (2026-06-25):** When the user confirms a link, the `execution_date` passed to `POST /:id/execute` is always the selected transaction's own `transaction_date` (i.e. when the money actually moved). There is no separate editable execution-date field — the `DatePicker` for execution date was removed. This makes the manual-link path consistent with the auto-match path in `plannedMatchService.ts`, which already used `toYmd(tx.transaction_date)`. The backend still falls back to `todayAppDateString()` when `execution_date` is absent, but the dialog always supplies it.
- When a transaction is selected, a "Recorded as paid on {date}" read-out is shown below the list (i18n key `plannedPage.link.recordedOn`). This is read-only; it reflects the transaction's `transaction_date`.
- **Error feedback (2026-04-26):** Uses `toast.error(...)` from sonner instead of native `alert()` for consistent project convention
- **i18n (2026-04-26):** New key `plannedPage.link.includesLinked` for linked-recipient helper text
- **i18n (2026-06-25):** Added `plannedPage.link.dueOn` ("Due {date}") for the header description and `plannedPage.link.recordedOn` ("Recorded as paid on {date}") for the selection readout. Removed key `plannedPage.link.txDate` (was the old "Transaction date:" caption).

**Code**: [[apps/frontend/src/features/planned/LinkTransactionDialog.tsx]]

### ExecutionHistoryDialog (2026-04-26)

Extracted dialog component that displays the execution history for selected planned payments. Fetches linked transaction details on dialog open.

**Props:**

| Prop           | Type                      | Description                          |
| -------------- | ------------------------- | ------------------------------------ |
| `open`         | `boolean`                 | Dialog open state                    |
| `onOpenChange` | `(open: boolean) => void` | Open state change handler            |
| `payments`     | `PlannedPayment[]`        | Planned payments to load history for |

**Internal State:**

- `historyLoading` — History fetch in progress
- `executionHistory` — Array of `ExecutionHistoryItem` (internally defined type with plannedPaymentId, name, executionDate, transactionId, transactionDate, recipient, category, amount, currency, memo)

**Behavior:**

- `loadExecutionHistory` callback wrapped in `useCallback([payments])` to avoid unnecessary function recreation
- Loads when dialog opens
- Batches transaction fetches for all planned payments' executions

**Code**: [[apps/frontend/src/features/planned/ExecutionHistoryDialog.tsx]]

### RecurringDetectionPanel

Panel that displays detected recurring payment patterns from the backend. Allows users to review patterns, dismiss false positives, and convert patterns into planned transactions.

**Props:**

| Prop              | Type                | Description                                       |
| ----------------- | ------------------- | ------------------------------------------------- |
| `onCreatePlanned` | `(pattern) => void` | Called when user creates a planned from a pattern |

**Features:**

- Fetches patterns via `apiClient.getRecurringPatterns()`
- Displays pattern details: frequency, amount, recipient, date range, occurrence count
- Shows confidence indicators (amount stability, interval consistency)
- Dismiss patterns (persisted to localStorage + backend settings)
- Create planned transactions from detected patterns
- Expandable/collapsible pattern lists (`List` rows inside a card)
- Pattern and amount-change disclosures default collapsed so the payments table remains the primary page content
- Match suggestions render as one compact count-and-review summary instead of an expanded list

**Dismissal Storage:** Uses dual storage — localStorage for immediate persistence and backend settings API for cross-device sync. Storage key: `dismissed_recurring_patterns`.

**Code**: [[apps/frontend/src/features/planned/RecurringDetectionPanel.tsx]]

### PlannedPaymentsPage Refactoring (2026-04-26)

The `PlannedPaymentsPage` was refactored from 914 lines to 503 lines by extracting two dialog components:

- Dialog state management and logic moved to respective dialog components
- Main page now focuses on list display, form submission, and deletions
- Performance improvement: `loadExecutionHistory` wrapped in `useCallback` to prevent function recreation

### PlannedPaymentsPage — VirtualDataTable + Toast Errors (June 2026)

- **DataTable → VirtualDataTable:** `PlannedPaymentsPage` now uses `VirtualDataTable` for row rendering. This enables consistent virtualized list behavior with the rest of the app and handles large planned-payment lists without DOM bloat.
- **alert() → toast.error:** Native `window.alert()` calls for toggle and delete failures have been replaced with `toast.error(t('plannedPage.toggleFailed'))` and `toast.error(t('plannedPage.deleteFailed'))`. These are new i18n keys added to `en.json` and `nl.json` in June 2026. See [[docs/i18n/translations|Translations]] for key values.

**Column sizing (follow-up polish, June 2026):**

After the VirtualDataTable migration the column widths were adjusted so the table fills its container correctly without overflow:

| Column        | `defaultWidth`    | `minWidth` | Notes                                                                                                                                                                                                                           |
| ------------- | ----------------- | ---------- | ------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------- |
| `is_executed` | 52 (fixed)        | —          | Icon column; fixed so it does not expand as a flex column                                                                                                                                                                       |
| `category`    | _none_ (auto-fit) | 140        | **Flexible column** — no `defaultWidth`; absorbs all remaining table width after fixed/semi-fixed columns are placed. Category labels are typically the longest cells. Previously had a fixed 120px width that caused overflow. |
| `status`      | 130               | —          | Widened from 100 to fit status badge + toggle                                                                                                                                                                                   |
| `actions`     | 96 (fixed)        | —          | Action buttons column; fixed to prevent greedy flex growth                                                                                                                                                                      |

The category column's absence of `defaultWidth` is intentional — VirtualDataTable treats columns without a `defaultWidth` as the auto-fill column.

As of 2026-08-26, the eight column definitions and their cell presentation live
in `features/planned/PlannedPaymentsTable.tsx`. The page retains query and
mutation orchestration, confirmation, logging, toast handling, dialog state,
and the active-only filter. The table receives those actions as callbacks and
memoizes its column definitions. Execution, edit, pause/resume, and delete controls identify the
payment in their accessible names and focus tooltips. The status toggle exposes whether the
payment is active through its pressed state.

### PlannedPaymentsPage — the next-7-days strip (August 2026)

The page opens with `features/planned/NextSevenDaysStrip.tsx`: eight day columns —
today through today+7 — with every active payment due in that window sitting on
the day it falls (name + signed amount). Clicking an item opens it for editing,
the same target as the row's pencil action. Payment names wrap inside each day tile, with the signed amount on a separate line.

It replaced a four-tile stat row (`Pending` / `Executed` / `Est. Monthly` /
`Due this week`). Three of those were row counts a bills page has no use for;
the fourth, **Est. Monthly**, survives as the strip's single side figure.

**Window semantics** live in `features/planned/nextSevenDays.ts`
(`bucketNextSevenDays`, unit-tested in `features/planned/__tests__/nextSevenDays.test.ts`)
and are lifted verbatim from the "Due this week" tile they replaced:

- only `is_active` rows count (executed rows stay in, marked with a check);
- the due date is parsed by `features/planned/plannedDueDate.ts` into a **local** midnight
  `Date` — never `new Date(str)`, which is UTC midnight and shifts the calendar
  day east of UTC;
- the window is `0 <= differenceInDays(due, today) <= 7`, i.e. eight columns.

The Swift app draws the due occurrences that the server's window total adds up: a weekly payment due
today stands on both of its days, and an executed payment stays visible but is not in the due count.

The same parser backs `PlannedDueBadge`, so table badges and the next-seven-days
strip agree on missing, invalid, ISO-timestamp, and local-calendar date handling.

The header also shows the window's net total. Since 2026-10-19 it is
`next_days_total.net` from
[[docs/api/plannedTransactions#GET /api/planned-transactions/totals|GET /api/planned-transactions/totals]],
passed to the strip as `windowTotal` ([[docs/adr/216-server-owned-domain-calculations|ADR-216]]).
The server counts every recurring occurrence in the eight-day window and converts at the
latest stored rates. A payment whose source or target rate is unavailable is omitted from
that total instead of being added in its original currency, and the strip shows a localized
count of omitted payments (`next_days_total.unconverted_count`). Until the totals request
resolves, the window total and Est. Monthly (see below) remain skeletons; an unresolved
request is never presented as a missing rate. The former browser helper
`features/planned/plannedCurrencyTotals.ts` was deleted. Individual day items still show their original amount and currency. When
nothing is due, the day rail still renders (the eight days are visibly clear)
with an explicit "Nothing due in the next 7 days" note beneath it.

The `Pending` and `Executed` counts are gone on purpose: the table below is the
list of pending items, each row carries its own executed state, and the
Execution History dialog is the place to read execution counts.

#### "Est. Monthly" (June 2026; server-computed since 2026-10-19)

The value and unconverted-row count come from `monthly_equivalent` of
[[docs/api/plannedTransactions#GET /api/planned-transactions/totals|GET /api/planned-transactions/totals]],
read through `usePlannedTotals(currency)` in
[[apps/frontend/src/features/planned/usePlannedTotals.ts]] by
[[apps/frontend/src/pages/PlannedPaymentsPage.tsx]] and passed to the strip as
`estimatedMonthly` and `estimatedMonthlyUnavailableCount`. The calculation runs in
[[apps/node-backend/src/services/plannedTotalsService.ts]]
([[docs/adr/216-server-owned-domain-calculations|ADR-216]]).

**Semantics: net monthly figure (since 2026-06-17).** The card shows the **net** monthly
impact of active, unexecuted recurring planned payments that still have occurrences left.
Incoming (positive `amount`) and outgoing (negative `amount`) keep their sign, so the result
can be positive (net inflow), negative (net outflow), or zero.

> [!info] Previous behavior
> Before 2026-06-17 "Est. Monthly" summed only outgoing recurring rows with `Math.abs`.
> From 2026-06-17 until 2026-10-19 the browser computed the net figure in the
> since-deleted `features/planned/plannedCurrencyTotals.ts` with hard-coded multipliers (daily 30,
> weekly 4.33, biweekly 2.17, custom 30/N) keyed on the `frequency` field.

**Calculation:**

```
monthlyTotal = Σ convert(p.amount, p.currency → currency) × monthlyOccurrenceFactor(p.recurrence_pattern)
               for each active, unexecuted recurring p with occurrences left
               and both exchange rates stored
```

`monthlyOccurrenceFactor` in `apps/node-backend/src/lib/calculations/recurrence.ts` derives
the factor from the shared recurrence grammar (average month = 365.25/12 = 30.4375 days):

| Pattern        | Factor per month |
| -------------- | ---------------- |
| daily          | 30.4375          |
| weekly         | 30.4375 / 7      |
| biweekly       | 30.4375 / 14     |
| monthly        | 1                |
| quarterly      | 1/3              |
| yearly         | 1/12             |
| `every N days` | 30.4375 / N      |

Conversion uses the latest stored `exchange_rates`. A row whose source or target rate is
missing is excluded and counted in `unconverted_count`; the card shows how many payments
were not included.

**Display:** The `<Money>` component for this card is rendered with the `signed` prop, so a net inflow displays an explicit leading `+` and a net outflow displays `−`. One-time (non-recurring) planned payments are excluded entirely.

---

### Dates and amounts of a plan (Swift app, December 2026)

Every projection of the Swift app takes a plan's dates and amounts from one rule in
[[apps/native/Sources/VisionBackend/Areas/Planned.swift]] (`PlannedArea.occurrencesBetween`): the
totals above, the forecast overlay, the report outlook, the commitment-aware cash estimate and the
assistant's planned tools.

- A repeating plan contributes its amount on every date in the window, bounded by its end date and
  the occurrences left.
- A loan contributes the dates and payments of its own installment table, so the falling payments
  of a fixed-principal loan and the final repayment of an interest-only loan have their real
  amounts. A due date the user moved counts as the installment it belongs to, once.
- Est. Monthly uses the amount of a loan's next installment.

---

## Related Documentation

- [[docs/api/plannedTransactions]] - Planned Transactions API
- [[docs/api/transactions]] - Transactions API
- [[docs/api/recipients]] - Recipients API

## Migrations

Historical Alembic revisions, kept as history. Their combined result is `db/migrations/0001_baseline.sql`
([[docs/adr/222-typescript-migrations-kysely-baseline|ADR-222]]); the `.py` files exist only in Git history.

- `0002_add_url_to_planned_transactions.py` — Added `url` field for linking to billing portals
- `0011_planned_loans.py` — Added loan support fields (`is_loan`, `loan_type`, `loan_principal`, `loan_annual_interest_rate`, `loan_term_months`, `loan_start_date`, `loan_payment_day`, `loan_regular_payment_amount`, `loan_first_payment_date`) and `planned_transaction_loan_schedule` table

## List visibility filters

Include paused is a labeled switch with a stable label and an explicit on/off state. Recipients also uses an Uncategorized only switch. These controls retain the existing filtering and URL behavior.

## Clarity and recovery feedback

The visibility switch is labeled Include paused to match the Paused row status. It retains the show_all URL and query behavior.

Since 2026-10-05, successful actions are confirmed with a success toast that names the payment: create, update, delete, pause and resume on the page (`plannedPage.toast.*`), and execution through `LinkTransactionDialog` (`plannedPage.toast.executed`). The toasts offer no Undo, because planned payments have no restore path. The table's loan cell uses the plural-aware `plannedPage.loanTerm` label, for example "Loan (24 months)", and the amount field's zero placeholder follows the number format setting.

Execution history reports failed or partial transaction loads and offers Retry without claiming that failed history is empty. Request versioning prevents an obsolete response from replacing reopened history. The history grid scrolls inside a keyboard-focusable region at narrow widths, with a dedicated amount column. Closing the dialog restores focus to its connected opener.

## Execution integrity and matching

Manual clearing requires the posted transaction currency to match the plan. Suggestions and
automatic matching use normalized currency together with recipient cluster and direction.
Automatic matching buckets candidates by recipient, currency, direction and validated calendar-day
ordinal before comparison and preserves ambiguity across the batch;
it does not greedily select the first nominal amount match.

Automatic callers carry the expected occurrence into the locked execution. If another payment
has advanced it, the stale match is rejected rather than clearing the following month. A completed
one-off rejects a different payment, while the same plan/transaction pair remains an idempotent
replay. Automatic paths read narrow recurrence/replay state and omit expanded history hydration.

Deleting a posted transaction linked to an execution now returns a conflict. Explicitly deleting
its planned record is a separate action; transaction deletion and import rollback never rewrite
recurrence counts or remove execution history implicitly. See [[docs/api/plannedTransactions]]
and [[docs/api/transactions]].

## Edits and completion (Swift app, December 2026)

Whether a plan is finished follows from its limits after an edit too, not only after a payment:

- More occurrences or a later end date make a finished plan due again on the date after the one it
  last paid. A longer loan term makes a paid loan due on its next installment.
- Fewer occurrences than already paid, or an end date before the next date, finish the plan. It then
  stands on its last paid date, so undoing the edit brings the same date back.
- A paid one-time payment moved to a later date is due again. A move to an earlier date is a
  correction and leaves it paid.
- Edits of other fields never change the state.

A plan that becomes a loan ends with its installment table: its maximum count and end date are
removed, and the payments made before are no installments. `planned_transaction_loan_schedule` then
numbers its rows after those payments; every answer still numbers them from 1.

A due date moved onto another installment takes that installment's payment, unless the same edit
sets another amount.

The app refuses an amount of zero and a custom interval above 3650 days, in the form and in the
backend. The form's upcoming dates use the rule of [[docs/adr/284-planned-recurrence-day|ADR-284]],
so January 31 is followed by February 28 and March 31. A plan that already stands on a shortened date
sends its own day as `recurrence_day`, so its upcoming dates count from that day too.

A payment that was linked by mistake can be taken back in the Swift app, with Undo in the confirmation
or later with Unlink in the payment history
(`DELETE /api/planned-transactions/{id}/executions/{transaction_id}`). The transaction stays. Without
its newest payment the plan is due on that date again, and a finished plan is open again. An older
payment leaves the date as it is.

A loan whose date is moved past installments counts them as paid
(`planned_transactions.loan_installments_before`, [[docs/adr/301-exact-prices-and-stored-choices|ADR-301]]),
so it ends after its last installment.

## Matching performance evidence

`apps/node-backend/tests/plannedMatchPerformance.test.ts` runs the actual
`autoLinkTransactions` function against an independent exhaustive matcher. The reference uses
integer cents, UTC calendar-day differences and mutual uniqueness in both directions. Synthetic
fixtures vary recipient clusters, three currencies, signs, dates and amounts. They include both
ambiguity directions, non-matching rows and 760 unique links; this is not an empty-match benchmark.
Repository reads and execution writes are mocked, while the real imported `matchesTolerance`
predicate is spied on to count candidate evaluations. No production helper exports are added.

The local 2026-10-11 Node/Vitest run used 2,430 plans and 860 transactions. Each of three measured
samples evaluated 840 production candidates, versus 2,089,800 exhaustive pair comparisons, and
returned exactly the same 760 links. A second baseline reconstructs the previous exhaustive
`plans.filter` traversal with the **same production predicate**, both ambiguity maps and mocked
execution calls. Both traversal paths receive one warm-up before collecting three samples.

| Local CPU path | Trial times (ms) | Median (ms) |
| --- | --- | --- |
| Actual bucketed service (integer day keys) | 12.44, 11.91, 11.69 | 11.91 |
| Previous exhaustive traversal, same predicate | 23.01, 23.43, 22.68 | 23.01 |
| Independent requirement oracle | 13.29, 6.49, 20.17 | 13.29 |

The initial string-date bucket implementation measured a 24.80 ms median against 24.04 ms for
its same-predicate exhaustive baseline, so candidate pruning alone did not improve elapsed time.
The final implementation normalizes each plan/transaction date once for the bucket key, converts
that validated calendar day to an integer UTC-day ordinal, and uses integer offsets within the
five-day window. The complete tolerance predicate still validates each candidate.

The final local sample supports lower CPU time on this fixture, as well as candidate pruning
and exact output parity. It does not establish database or end-to-end latency improvement.
The actual service includes repository mocks and predicate spy bookkeeping; the reconstructed
baseline is a local reference traversal, not a separate historical checkout or full database run.
The independent oracle deliberately performs simpler integer/date checks and is used for correctness,
not as the previous implementation's timing. All data and execution calls are synthetic.

The targeted suite passed 26 tests in each of `Europe/Brussels` and `America/Los_Angeles`.
Calendar-window checks include daylight-saving changes, leap day, year boundaries, the Unix epoch,
six-day exclusion and malformed dates. Local-midnight database `Date` objects are normalized with
the existing local-calendar helper before UTC-day arithmetic, preserving their calendar day.

The test gates semantic equivalence and a bounded candidate count, never wall-clock duration.
Repeat measurements under the intended workload before making latency claims. Database execution
and recurrence-history hydration timings remain unmeasured here: disposable PostgreSQL startup
was blocked by the host's shared-memory restriction. This does not replace real database or
end-to-end performance acceptance.

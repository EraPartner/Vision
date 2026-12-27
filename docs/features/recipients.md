---
title: Recipients
type: feature
status: active
date: 2026-12-24
tags: [feature, recipients, transactions, payees, payers, merge, atomic]
description: Recipient (payee/payer) management with atomic merge, normalization-based fuzzy matching, and UNIQUE constraints
aliases:
  [recipients-feature, payees, payers, counterparties, recipient-management]
related_code:
  - apps/node-backend/src/routes/recipients.ts
  - apps/node-backend/src/repositories/recipientRepository.ts
  - apps/node-backend/src/services/recipientMergeService.ts
  - apps/node-backend/src/services/calculations/normalization.ts
  - apps/frontend/src/features/recipients/
---

# Recipients

Recipients are payees (for expenses) or payers (for income) associated with transactions. Each recipient can have a default category, bank account links, and be merged with other recipients.

## Overview

Recipients represent counterparties in financial transactions. They can be grouped via merge operations (e.g., "Supermarket ABC" and "ABC Supermarket" → unified recipient). The system now maintains atomic merge semantics, ensuring all related data (transactions, splits, planned transactions, bank accounts) is reassigned in a single database transaction.

## Features

### Recipient Model

| Field                  | Type      | Description                                        |
| ---------------------- | --------- | -------------------------------------------------- |
| `id`                   | integer   | Unique identifier                                  |
| `name`                 | text      | Display name (user-facing)                         |
| `normalized_name`      | text      | Canonical lowercase form (UNIQUE, for matching)    |
| `default_category_id`  | integer   | FK to categories; optional default category        |
| `primary_recipient_id` | integer   | FK to self; set when merged into another recipient |
| `notes`                | text      | User-provided notes                                |
| `is_active`            | boolean   | Soft-delete flag                                   |
| `created_at`           | timestamp | Creation time (UTC)                                |
| `updated_at`           | timestamp | Last modification time (UTC)                       |

### Normalization & Matching (Phase 6)

Recipients are matched using a two-tier strategy:

1. **Exact match** — Normalized names compared directly (O(1) via UNIQUE constraint on `normalized_name`).
2. **Fuzzy match** — Vision's registered `similarity()` SQL function, which computes `pg_trgm` trigram similarity on `normalized_name`. SQLite has no trigram index, so one statement compares each candidate with every recipient and keeps scores at or above 0.3 (`pg_trgm`'s `%` floor) and the caller's threshold ([[docs/adr/263-sqlite-replaces-postgresql|ADR-263]]).

The `normalizeForMatching` function canonicalizes names: lowercase, trim, remove punctuation, deduplicate whitespace, preserve digits.

#### Example Normalization

```javascript
normalizeForMatching("SUPERMARKET  ABC!") → "supermarket abc"
normalizeForMatching("ABC Supermarket") → "abc supermarket"
// Both match the same recipient via fuzzy similarity (threshold: 0.7)
```

**Service:** [[apps/node-backend/src/services/calculations/normalization.ts|normalization.ts]]

> [!note] Swift app ([[apps/native/Sources/VisionBackend/Areas/RecipientText.swift]])
> The form is upper case with sorted words, and single letters are dropped as initials
> ("John F Doe" → "DOE JOHN"). Two cases differ from the TypeScript: letters around an ampersand are
> one name ("C & A" → "C&A", "H & M" → "H&M"; before, both were "&"), and single letters stay when
> nothing longer is left ("Q 8" → "8 Q"). The payees stored by earlier versions get the new form
> once, at the first start (`recipient_names_paired` in `user_settings`). A payee whose new form
> belongs to another payee keeps its old one, so the two stay apart.

### Atomic Merge (Phase 6)

Merging recipients is now transactional and atomic. When recipient A is merged into primary recipient P:

1. All transactions referencing A are reassigned to P.
2. All transaction splits referencing A are reassigned to P.
3. All planned transactions referencing A are reassigned to P.
4. All bank accounts referencing A are deduplicated and reassigned to P (race-safe via `INSERT ... ON CONFLICT DO NOTHING`).
5. Recipient A's `primary_recipient_id` is stamped with P's ID for historical traceability.

If any step fails, the entire merge rolls back.

In the Swift app a merge changes no category. Before step 1, P takes the default category of the
first merged recipient that has one, when P has none and no transaction or planned payment of P is
without a category (a default would give them one). The transactions and planned payments of A that
have no category of their own get the default of A as their category when that is not the default of P.

A merge keeps no list of what it moved, so it cannot be undone. **Unmerge** (in the Swift app
**Unlink**) only clears `primary_recipient_id`: A is a payee of its own again for later imports, and
everything the merge moved stays with P. The merge dialog and the notice of the Swift app say so.

**Guarantees:**

- Merges run in one `BEGIN IMMEDIATE` write transaction on the single database writer and read
  the complete primary/alias set in ascending ID order.
- Overlapping merges serialize on the writer and recheck the primary's root status. A target that
  became an alias returns 409 before any reference writes; a removed primary returns 404.
  This prevents a waiting merge from recreating a two-level alias chain.
- Bank account deduplication is race-safe via `INSERT ... ON CONFLICT` and `RETURNING id` for exact-one semantics.

**Service:** [[apps/node-backend/src/services/recipientMergeService.ts|recipientMergeService.ts]]

### Default Category Assignment (ADR-046)

Recipients can have an optional `default_category_id` which is used to auto-categorize transactions:

- During import review, users can override the category per staging row
- The "Save as recipient default" checkbox persists the category to `recipients.default_category_id` for future imports
- Committed transactions have category written explicitly: `COALESCE(override_category_id, recipient_default_category_id, NULL)`

See [[docs/adr/046-import-review-category-assignment|ADR-046]] for implementation details.

### Editing recipients

Inline edit fields identify both the column and recipient, including the default-category
picker. Starting an edit focuses the recipient name. The Cancel button returns focus to that row's
actions menu, so keyboard navigation can continue from the same recipient. The single visible row menu includes Edit and the existing recipient actions; Save and Cancel replace it during inline editing. Repeated Active badges and empty Notes values are not shown in read-only rows.

### Frontend Reorganization (Phase 6)

Dialog components have been moved into feature folders:

| Old Path                                          | New Path                                        |
| ------------------------------------------------- | ----------------------------------------------- |
| `components/forms/AddRecipientDialog.tsx`         | `features/recipients/AddRecipientDialog.tsx`    |
| `components/recipients/MergeRecipientsDialog.tsx` | `features/recipients/MergeRecipientsDialog.tsx` |

Pages (`RecipientsPage.tsx`) have been updated to import from the new feature paths.

## API Endpoints

All recipient endpoints are documented in [[docs/api/recipients|Recipients API]].

Key transactional guarantees:

- **POST /api/recipients/:id/merge** — Atomic merge (single DB transaction, row-locked).
- **POST /api/recipients** — Create-or-get pattern with normalized name UNIQUE constraint.

## Data Integrity Constraints

As of migration 0029:

- **recipients.normalized_name** — UNIQUE (exactly one row per canonical name)
- **recipient_bank_accounts.account_number** — UNIQUE (exactly one account per number per workspace)
- **categories(general, detail)** — UNIQUE (exactly one row per GENERAL:DETAIL pair)

These constraints are enforced at the database level and handled gracefully in application code.

## Related Features

- [[docs/features/categories|Categories]] — Recipient categorization
- [[docs/features/transactions|Transactions]] — Transaction recipient links
- [[docs/features/splits|Splits & Owes]] — Debt tracking by recipient
- [[docs/features/recipient-insights|Recipient Insights]] — Spending analytics by merchant

## Related ADRs

- [[docs/adr/046-import-review-category-assignment|ADR-046]] — Import review category assignment with persist-as-default flow
- [[docs/adr/014-atomic-merge-transactional-safety|ADR-014]] — Atomic merge design and row-locking strategy
- [[docs/adr/015-recipient-bank-account-uniqueness|ADR-015]] — UNIQUE constraint migration for bank accounts and recipients

## List visibility filters

_Include inactive_ and _Uncategorized only_ are checkbox items in the page header's **View** menu, each with an explicit on/off state, and keep the existing filtering and URL behavior. _Merge payees_ is in the header ••• menu and _Add_ is the primary action. Each row shows a status badge and a ••• menu with Match rules, Unmerge (for merged aliases), Mark active or inactive (undoable) and Delete ([[docs/adr/187-completeness-sweep|ADR-187]]).

## Clarity and recovery feedback

Whitespace-only recipient names receive a field-linked error and focus returns to the name. Validation resets for a fresh opening and after successful creation. Pattern preview uses a visible action label rather than an icon explained only by a native title.

### Loading recovery

Initial list failures offer Retry. If loading the next page fails, already loaded recipients remain visible with a retry message below the table. Retry requests the same offset; it does not clear the current rows or restart the list. A new successful list query clears that page error.

### Merge and pattern preview feedback

Recipient merge loading failures display Retry instead of an empty results message. Existing selections remain available after recovery; merging is disabled while the list is unavailable.

Pattern preview counts belong to the current text, pattern type, and case-sensitivity setting. Changing those fields, switching drafts, or closing the dialog invalidates pending and completed previews. Late responses cannot replace a newer preview. Preview trims surrounding whitespace in the same way as Save, and match counts are announced as status updates.

### Unicode search and table headings

The payee list matches accented case equivalents, such as `Café` and `CAFÉ`, in both the name
filter and general search. Bun's `ilike()` folds ASCII only (the Swift app's folds every alphabet), so the repository turns the
search pattern into a `REGEXP` that matches the same values PostgreSQL 18's `pg_unicode_fast`
ILIKE matched, with Unicode case mapping. Two context-dependent cases differ: the three Greek
sigmas count as one letter, and `İ` (U+0130) stays one character. This changes neither stored
names nor sorting and needs no migration. It is
case-insensitive matching, not accent removal; sorting remains unchanged. See
[[docs/api/recipients]] for the search contract.

Shared virtual-table headings truncate within their columns, retaining the full heading as a
title. Narrow payee columns no longer paint their headings over neighboring columns.

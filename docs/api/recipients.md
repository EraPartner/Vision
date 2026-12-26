---
title: API - Recipients
type: endpoint
method: GET, POST, PATCH, DELETE
path: /api/recipients
description: Recipient (payee/payer) management with atomic merge and normalization-based matching
date: 2026-12-23
updated: 2026-12-23
tags: [api, recipients, payees, merge, atomic, phase-6, recipient-clusters]
status: active
aliases: [recipients-api, payee, payer, counterparty, recipient-management]
related_code: [[apps/node-backend/src/routes/recipients.ts]], [[apps/node-backend/src/repositories/recipientRepository.ts]], [[apps/node-backend/src/services/recipientMergeService.ts]], [[apps/node-backend/src/services/recipientClusterService.ts]]
---

# Recipients API

## Overview

Recipients represent payees (for expenses) or payers (for income) associated with transactions. Each recipient can have a default category and can be linked to bank accounts.

## Endpoints

### GET /api/recipients

Retrieve a list of recipients.

**Query Parameters:**

| Parameter           | Type    | Default | Description                                |
| ------------------- | ------- | ------- | ------------------------------------------ |
| limit               | integer | 50      | Max items (clamped: 1–1000)                |
| offset              | integer | 0       | Items to skip (clamped: ≥0)                |
| search              | string  | null    | Search in name                             |
| active              | boolean | true    | Show active/inactive                       |
| name                | string  | null    | Filter by exact name match                 |
| default_category_id | integer | null    | Filter by default category                 |
| uncategorized       | boolean | null    | Filter recipients without default category |
| sort_by             | string  | name    | Sort field (name, created_at, updated_at)  |
| sort_dir            | string  | asc     | Sort direction (asc, desc)                 |

An unknown `sort_dir` uses the default order. A repeated `name`, `search`, or `sort_by` key returns
`400 VALIDATION_ERROR`. `active` and `uncategorized` accept `true`/`false`/`1`/`0`; other values
use the default.

> [!warning] `default_category_id` is a strict id (changed 2026-08-11, breaking for malformed ids)
> It accepts only a plain base-10 integer in 1..2,147,483,647; anything else — `12abc`, `12.5`,
> `1e3`, `0x10`, `-4`, `0`, ` 5`, `NaN` — returns `400 VALIDATION_ERROR`. Absent and empty
> (`?default_category_id=`) still mean _no filter_ and answer `200`. This was `parseInt`, which
> takes the leading digits of anything, so `?default_category_id=12abc` listed the recipients
> defaulting to category **12** — a filter the caller never asked for — and a `NaN` reached
> Postgres as a `22P02` 500. See
> [[docs/security/input-validation#Optional id query params on the remaining list endpoints|Input Validation]].

**Response:**

```json
{
  "items": [
    {
      "id": 1,
      "name": "Supermarket ABC",
      "normalized_name": "supermarket abc",
      "default_category_id": 5,
      "primary_recipient_id": null,
      "notes": "Main grocery store",
      "is_active": true,
      "created_at": "2026-01-01T00:00:00Z",
      "updated_at": "2026-01-15T00:00:00Z",
      "links": []
    }
  ],
  "total": 100,
  "limit": 50,
  "offset": 0,
  "links": []
}
```

`name` and `search` use Unicode case-insensitive matching, including accented upper/lowercase
pairs. Vision's `ilike()` folds ASCII only, so the repository turns the pattern into a `REGEXP` that
matches what PostgreSQL 18's `pg_unicode_fast` ILIKE matched; the three Greek sigmas and `İ`
(U+0130) are the known differences. Accents are not removed. Response shape, stored names and sorting are
unchanged; no schema migration is required.

Implementation note:

- Recipient list route now fetches `items` and `total` via `Promise.all` because both repository calls are independent; response payload and filtering behavior are unchanged ([[apps/node-backend/src/routes/recipients.ts]]).
- Recipient repository list query now computes `primary_bank_account` via `LEFT JOIN LATERAL` and alias totals via a pre-aggregated join instead of per-row correlated subqueries, preserving sortable fields and response shape while improving scalability on larger recipient sets ([[apps/node-backend/src/repositories/recipientRepository.ts]]).
- Recipient `getById` now uses the same lateral/pre-aggregated enrichment pattern as list queries (instead of correlated subqueries), and recipient update now returns enriched fields via a single CTE update-and-select query instead of update + follow-up read; API payloads and not-found behavior are unchanged ([[apps/node-backend/src/repositories/recipientRepository.ts]]).

### POST /api/recipients

Create a new recipient or return the existing normalized-name match. This is an idempotent
create-or-get endpoint: it returns `201` with `created: true` for a new row and `200` with
`created: false` for an existing row.

**Request Body:**

```json
{
  "name": "Supermarket ABC",
  "default_category_id": 5,
  "notes": "Main grocery store"
}
```

**Required Fields:** name

`name` must be a non-empty string. `default_category_id` is a positive int4 id or `null`; `notes` is
a string or `null`. A wrong type returns `400 VALIDATION_ERROR` naming the field, for example
`name: must be a string`; an empty or missing name returns `name: Missing required field`.

**Behavior:** Automatically normalizes the name for matching (lowercase, trimmed).

`SYSTEM` is reserved for server-generated opening and reconciliation rows. A public create or
rename whose normalized name is `system` returns `400 VALIDATION_ERROR`; it cannot adopt or reactivate the
inactive system recipient. Concurrent create-or-get misses use a conflict-safe upsert that returns
the winning row, so a committed conflict cannot be followed by a transient “not found” response.

Server flows that need the system recipient run in one `BEGIN IMMEDIATE` transaction on the single
writer connection. Write transactions never interleave, so these flows need no lock order and
cannot form a deadlock cycle ([[docs/adr/263-sqlite-replaces-postgresql|ADR-263]]).

The response data includes the recipient fields plus `created` and `links`.

### GET /api/recipients/:id

Retrieve a single recipient by ID.

**Response:**

```json
{
  "id": 1,
  "name": "Supermarket ABC",
  "normalized_name": "supermarket abc",
  "default_category_id": 5,
  "primary_recipient_id": null,
  "notes": "Main grocery store",
  "is_active": true,
  "created_at": "2026-01-01T00:00:00Z",
  "updated_at": "2026-01-15T00:00:00Z",
  "links": []
}
```

**Error Response (404):**

```json
{
  "ok": false,
  "error": { "code": "NOT_FOUND", "message": "Recipient not found" }
}
```

### PATCH /api/recipients/:id

Update a recipient.

**Request Body:**

```json
{
  "name": "Updated Name",
  "default_category_id": 6,
  "notes": "New notes"
}
```

`name` and `notes` must be strings or `null`. `default_category_id` must be a positive int4 id or
`null` (clear). `is_active` must be a JSON boolean or `null`. `null` for `name` or `is_active` leaves
that field unchanged. A wrong type, such as `"is_active": "false"`, or a missing body returns
`400 VALIDATION_ERROR` instead of a `500`.

### DELETE /api/recipients/:id

Permanently delete a recipient (hard delete).

**Response:** `204 No Content` — empty body, no envelope. `404` if not found.

Swift app: `409 CONFLICT` while transactions, splits, planned payments or bank accounts still use the
recipient. The schema would delete its splits, and with them what that person owes.

### POST /api/recipients/:id/merge

Merge multiple recipients into one (the recipient identified by `:id` becomes the primary). **Phase 6: Atomic merge with transactional guarantees.**

**Request Body:**

```json
{
  "alias_ids": [2, 3]
}
```

Merges all transactions, splits, planned transactions, and bank accounts from alias recipients to the primary recipient. Sets `primary_recipient_id` on aliases.

`alias_ids` is required, must be a non-empty array, and each element must be a plain base-10
integer in 1..2,147,483,647. Digit strings are normalized to numbers. One malformed element
(`12abc`, `1e3`, `0x10`, a fraction, zero, or a negative id) rejects the whole request with
`400 VALIDATION_ERROR`; no recipient lookup or merge write runs for a partial subset.

**Atomic Guarantees (Phase 6):**

- All FK reassignments execute within a single database transaction.
- If any step fails, the entire merge rolls back (no partial state).
- All primary and alias participants are locked in ascending ID order before writes.
  Overlapping merges serialize, and the freshly locked primary must still be a root recipient.
  If it became an alias while waiting, the request returns `409 CONFLICT` before reassigning any
  reference. A removed primary returns 404. Use the surviving primary and retry. The earlier
  route-level rejection of an already-known alias remains 400.
- Bank account deduplication is race-safe (INSERT ... ON CONFLICT).

**Response:**

```json
{
  "primary": { "id": 1, "name": "Primary Recipient" },
  "merged_ids": [2, 3],
  "reassigned": {
    "transactions": 7,
    "splits": 0,
    "planned": 0,
    "bankAccounts": 1
  },
  "aliases": [
    { "id": 2, "name": "Alias One" },
    { "id": 3, "name": "Alias Two" }
  ],
  "patternSuggestion": null
}
```

`patternSuggestion` is `null` when no common prefix can be derived from the merged names, or `{ pattern, kind, matchCount, confidence }` when a `literal_prefix` suggestion is available.`

### POST /api/recipients/:id/unmerge

Remove a recipient from its primary merge group (clears `primary_recipient_id`).

**Response:**

```json
{
  "id": 2,
  "name": "Unmerged Recipient",
  "primary_recipient_id": null
}
```

### GET /api/recipients/:id/aliases

Get all alias recipients for a primary recipient.

**Response:**

```json
{
  "items": [
    { "id": 2, "name": "Alias One", "primary_recipient_id": 1 },
    { "id": 3, "name": "Alias Two", "primary_recipient_id": 1 }
  ],
  "total": 2
}
```

### GET /api/recipients/clusters

Identify recipient clusters for bulk merge operations. The service scans at most the first 10,000 active primary recipients in name order and returns at most 50 meaningful pattern suggestions. On larger datasets, recipients after that deterministic scan window are not considered.

**Query Parameters:**

| Parameter | Type    | Default | Description                                |
| --------- | ------- | ------- | ------------------------------------------ |
| min_count | integer | 2       | Minimum recipients per cluster (minimum 2) |

**Response:**

```json
{
  "items": [
    {
      "lcp": "SUPERMARKET",
      "confidence": "medium",
      "recipientIds": [1, 5, 7],
      "recipientNames": [
        "Supermarket ABC",
        "Supermarket XYZ",
        "Supermarket City"
      ],
      "categoryId": 5,
      "suggestedPattern": "SUPERMARKET",
      "suggestedKind": "literal_prefix"
    }
  ],
  "total": 1
}
```

**Response Fields:**

- `lcp` (string): Longest common prefix of recipient names in the cluster
- `confidence` (string): `"high"` when the common prefix is at least 16 characters; otherwise `"medium"`
- `recipientIds` (array): IDs of recipients in the cluster
- `recipientNames` (array): Names of recipients in the cluster
- `categoryId` (integer or null): Category shared by every recipient in the cluster
- `suggestedPattern` (string): Recommended literal common-prefix pattern
- `suggestedKind` (string): Pattern type, currently `"literal_prefix"`

**Implementation:**

- Queries active primary recipients only (excludes aliases and inactive)
- Buckets by first-4-character prefix + category for initial grouping
- Analyzes longest common prefix (LCP) with minimum length of 8 characters
- Scans up to 10,000 recipients in name and ID order, then returns the first 50 qualifying clusters in that order
- Used by the frontend to suggest pattern-based merge opportunities after manual merge actions

## Recipient Patterns

Recipients can have matching patterns used for automatic categorization during CSV import. These endpoints are handled inline in `recipients.ts`.

### GET /api/recipients/:id/patterns

List all matching patterns for a recipient.

**Path Parameters:**

| Parameter | Description  |
| --------- | ------------ |
| `id`      | Recipient ID |

**Response:**

```json
{
  "items": [
    {
      "id": 1,
      "pattern": "SUPERMARKET",
      "pattern_kind": "literal_prefix",
      "case_sensitive": false,
      "priority": 100,
      "is_active": true,
      "source": "user",
      "notes": null,
      "created_at": "2026-10-01T09:00:00.000Z",
      "updated_at": "2026-10-01T09:00:00.000Z"
    }
  ],
  "total": 1
}
```

Rules come in priority order, then by id.

In the native app, a rule the one-time regex engine review flagged also carries
`"needs_review": true` (ADR-279): it no longer compiles, or no longer matches a name it matched in
a past import, under Swift `Regex`. The field is absent otherwise, and editing the rule's pattern,
kind or case flag clears it. This is an additive, non-breaking field.

### POST /api/recipients/:id/patterns

Create a new matching pattern for a recipient.

**Path Parameters:**

| Parameter | Description  |
| --------- | ------------ |
| `id`      | Recipient ID |

**Request Body:**

```json
{
  "pattern": "SUPERMARKET",
  "pattern_kind": "literal_prefix",
  "case_sensitive": false,
  "priority": 0,
  "notes": "Matches all supermarket transactions"
}
```

**Required Fields:** `pattern`

**Response:** `201 Created`, with the new pattern's id:

```json
{ "id": 1 }
```

An omitted `pattern_kind` is stored and validated as `literal_prefix`. A `regex` pattern that does not
compile, or that risks catastrophic backtracking, is rejected with `400 VALIDATION_ERROR`.

Field types are checked before the service runs. `pattern` must be a non-empty string.
`pattern_kind` must be `literal_prefix`, `glob`, or `regex`. `case_sensitive` must be a JSON boolean,
`priority` a 32-bit integer, and `notes` a string or `null`. On create and preview, `null` for
`pattern_kind`, `case_sensitive` or `priority` means the default, as an omitted field does. A wrong
type returns `400 VALIDATION_ERROR` naming the field.

**Error Response (400):**

```json
{
  "ok": false,
  "error": {
    "code": "VALIDATION_ERROR",
    "message": "pattern: Missing required field"
  }
}
```

### POST /api/recipients/:id/patterns/preview

Preview which existing payees would match a given pattern before saving it.

**Path Parameters:**

| Parameter | Description  |
| --------- | ------------ |
| `id`      | Recipient ID |

**Request Body:**

```json
{
  "pattern": "SUPERMARKET",
  "pattern_kind": "literal_prefix",
  "case_sensitive": false
}
```

**Required Fields:** `pattern`

**Defaults:** `pattern_kind` defaults to `literal_prefix`; `case_sensitive` defaults to `false`.

**Response:** `200 OK`

```json
{
  "matchCount": 2,
  "recipientIds": [12, 40],
  "truncated": false
}
```

Only active payees are counted. `truncated` comes only with a `regex` preview, which scans at most
10,000 payees; `true` means it stopped at that cap and `matchCount` counts only the payees scanned.

### PATCH /api/recipients/:id/patterns/:patternId

Update an existing pattern.

**Path Parameters:**

| Parameter   | Description  |
| ----------- | ------------ |
| `id`        | Recipient ID |
| `patternId` | Pattern ID   |

**Request Body:** Any subset of `pattern`, `pattern_kind`, `case_sensitive`, `priority`, `notes`,
and `is_active`. The types match the create route; `is_active` must be a JSON boolean.
`notes: null` clears the note. A non-string, non-null `notes` (for example `7`) returns
`400 VALIDATION_ERROR`, as does a missing body.

**Response:** `200 OK`

```json
{ "patternId": 1 }
```

**Error Response (400):**

```json
{
  "ok": false,
  "error": {
    "code": "VALIDATION_ERROR",
    "message": "patternId: must be a positive integer"
  }
}
```

### DELETE /api/recipients/:id/patterns/:patternId

Delete a pattern.

**Path Parameters:**

| Parameter   | Description  |
| ----------- | ------------ |
| `id`        | Recipient ID |
| `patternId` | Pattern ID   |

**Response:** `204 No Content` — empty body, no envelope (see [[docs/reference/code-patterns#DELETE Response Pattern|DELETE Response Pattern]]).

**Error Response (400):**

```json
{
  "ok": false,
  "error": {
    "code": "VALIDATION_ERROR",
    "message": "patternId: must be a positive integer"
  }
}
```

## Recipient Bank Accounts

Recipients can have associated bank accounts. These endpoints are handled by `recipientBankAccounts.ts`.

### GET /api/recipients/:id/bank-accounts

Get bank accounts for a recipient.

**Query Parameters:**

| Parameter | Type    | Default | Description                 |
| --------- | ------- | ------- | --------------------------- |
| `active`  | boolean | `true`  | Filter active-only accounts |

**Response:** canonical collection body `{ items: [...bank accounts], total }` (unpaginated).

### POST /api/recipients/:id/bank-accounts

Add or get an existing bank account for a recipient (create-or-get pattern).

The response data includes `created: true` with status `201`, or `created: false` with status
`200` when the account already exists.

**Request Body:**

```json
{
  "account_number": "BE12345678901234",
  "bank_name": "KBC",
  "account_label": "Main Account",
  "address": "Some Address",
  "set_as_primary": true
}
```

Field types are strict; see [[docs/api/recipientBankAccounts|Recipient Bank Accounts API]].

### PATCH /api/recipients/:id/bank-accounts/:accountId

Update a bank account's details.

**Request Body:**

```json
{
  "bank_name": "Updated Bank",
  "address": "New Address",
  "account_label": "New Label"
}
```

### DELETE /api/recipients/:id/bank-accounts/:accountId

Soft delete a bank account (sets `is_active = false`). Returns `200` with the deactivated account
— see [[docs/api/recipientBankAccounts#DELETE /api/recipients/:recipientId/bank-accounts/:accountId|Recipient Bank Accounts API]].

### POST /api/recipients/:id/bank-accounts/:accountId/set-primary

Set a bank account as the primary account for the recipient.

## Examples

### List Recipients

**curl:**

```bash
curl "http://localhost:3002/api/recipients?limit=20&active=true"
```

**apiClient:**

```ts
const { data } = await apiClient.getRecipients({ limit: 20, active: true });
```

### Create Recipient

**curl:**

```bash
curl -X POST http://localhost:3002/api/recipients \
  -H "Content-Type: application/json" \
  -d '{ "name": "Supermarket ABC" }'
```

**apiClient:**

```ts
const recipient = await apiClient.createRecipient({ name: "Supermarket ABC" });
```

### Merge Recipients

**curl:**

```bash
curl -X POST http://localhost:3002/api/recipients/1/merge \
  -H "Content-Type: application/json" \
  -d '{ "alias_ids": [2, 3] }'
```

**apiClient:**

```ts
const merged = await apiClient.mergeRecipients(1, [2, 3]);
```

## Related

- [[docs/api/transactions|Transactions API]]
- [[docs/api/categories|Categories API]]

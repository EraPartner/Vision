---
title: TypeScript Types Reference
type: reference
status: active
date: 2026-12-23
updated: 2026-12-23
tags:
  [
    reference,
    typescript,
    types,
    interfaces,
    frontend,
    contract-guard,
    openapi,
    generated-types,
    type-safety,
  ]
description: Complete reference of Vision frontend TypeScript types. generated.ts is load-bearing through contract-guard.ts, including nullable portfolio transaction PATCH payloads.
aliases: [typescript types, type definitions, interfaces, type reference]
related_code:
  [
    "apps/frontend/src/types/api.ts",
    "apps/frontend/src/types/generated.ts",
    "apps/frontend/src/types/contract-guard.ts",
    "apps/frontend/src/types/portfolio.ts",
    "apps/frontend/src/types/watchlist.ts",
    "apps/frontend/src/lib/api/splits.ts",
    "packaging/electron/electron-api.d.ts",
    "packages/types/src/electron.ts",
    "packages/types/src/analysis.ts",
  ]
---

# TypeScript Types Reference

> [!warning] Archived code
> This page describes the Electron and TypeScript app, which is archived in Git history
> ([[docs/adr/287-archive-the-javascript-code|ADR-287]]). Its paths and commands do not exist in
> the current tree. The app in this repository is the Swift app:
> [[docs/architecture/native-app|Vision Native App Architecture]].

> [!abstract] Purpose
> Complete reference of all TypeScript types and interfaces in the Vision frontend. Use this for understanding data shapes, API contracts, and type-safe development.

---

## Contract Architecture (June 2026)

The shared package also exposes `@vision/types/analysis`. Unlike generated HTTP types, it provides
strict Zod runtime schemas, written in TypeScript beside their types, for versioned analysis
definitions and immutable execution results. The contract records scope, dataset and metric versions, exact decimal
values, coverage, pagination or truncation, and row lineage. Its compatibility checker fails closed
without mutating a saved definition or prior result. See
[[docs/reference/analysis-contract|Analysis Contract Reference]] and
[[docs/adr/137-shared-analysis-definition-and-result-contract|ADR-137]].

Both shared packages, `@vision/types` and `@vision/shared-utils`, are strict TypeScript source
with no hand-written declaration files. Their `package.json` exports point at the `.ts` files, so
Bun, Vite and the backend's checkJs program read the implementation's own types.
`bun run typecheck:packages` checks them with their own strict configuration. See
[[docs/adr/185-shared-packages-typescript|ADR-185]].

Electron inter-process communication has a separate shared contract because it is not HTTP or
OpenAPI. `packaging/electron/electron-api.d.ts`, beside the preload, owns all 29 invoke channels,
6 event channels, their payloads and results, and the five optional `Window` bridges. The
`@vision/types/electron` entry point is a thin type re-export used by the frontend. The
TypeScript preload (with type-only imports) and main-process channel registration import the
canonical declaration directly, `bun run typecheck:electron` checks both against it
([[docs/adr/196-electron-shell-typescript|ADR-196]]), and
`packaging/electron/ipc-contract.test.ts` enforces channel-set parity. Types are not checked at
runtime, so each invoke channel also has an argument validator in
`packaging/electron/runtime/ipc-schemas.ts`; `registerHandler` refuses a channel without one
([[docs/architecture/electron#Context Isolation & Preload|Electron preload]]).

`@vision/types/contracts` (`packages/types/src/contracts/`) holds zod response schemas
([[docs/adr/193-zod-runtime-contracts|ADR-193]]). Strict fixture schemas (`z.strictObject`) back
the frontend MSW contract tests. Wire schemas (`z.looseObject`) are what `apiRequest`'s `schema`
option checks at runtime: every field the backend always sends is required, `.optional()` marks a
key some responses omit, and added fields pass
([[docs/adr/194-runtime-contracts-completion|ADR-194]]). See
[[docs/reference/frontend-api-client#Response contracts|Response contracts]].

On the backend, raw row types are `z.output<typeof …Schema>` of zod row schemas. The `pg*`
primitives and the transaction, planned-transaction, account and split schemas live in
`apps/node-backend/src/database/rowSchemas.ts`; every other area has its own module in
`apps/node-backend/src/database/rows/<area>.ts` (`admin`, `ai`, `analysis`, `audit`, `catalog`,
`imports`, `info`, `ledger`, `portfolio`, `portfolioImport`), which exports its row types.
`apps/node-backend/src/types/rows.ts` derives or re-exports the raw row types; the hand-written
types left there describe mapped or formatted shapes (for example `InvestmentRow` after
`mapInvestmentRow`, `FormattedSplit`), not what the database driver returns. The repositories and services check their rows against the same schemas, so the
type and the runtime shape cannot drift. Field documentation for these rows lives on the schemas.

`query<R>()` (`src/database/connection.ts`) and `QueryRunner` (`src/types/rows.ts`) default to
`unknown` rows; a type argument on `query<R>()` is an unchecked claim. No explicit `any` remains
in backend source. Backend `tsconfig.json` and `tsconfig.tests.json` turn on
`noUncheckedIndexedAccess`, so indexed access is `T | undefined`. See
[[docs/adr/194-runtime-contracts-completion|ADR-194]].

The frontend (`apps/frontend/tsconfig.json`, inherited by `tsconfig.app.json` and
`tsconfig.node.json`) adds `noUncheckedIndexedAccess`, `noImplicitOverride`, `noImplicitReturns`,
`erasableSyntaxOnly` and `verbatimModuleSyntax` to `strict`, so source and tests follow the same
indexed-access rule as the backend and type-only imports use `import type`. The bundle-size guard
`apps/frontend/scripts/check-bundle-size.ts` is TypeScript run with Bun and checked by
`tsconfig.node.json`. See [[docs/adr/197-stricter-frontend-compiler-flags|ADR-197]].

Every TypeScript project (frontend, backend source, tests and scripts, both shared packages, the
Electron shell and `scripts/`) also turns on `exactOptionalPropertyTypes`: `prop?: T` accepts
omission only, so an optional property that callers may pass as `undefined` is declared
`prop?: T | undefined`, and a field is cleared by sending `null` where the API allows it. No
explicit `any` remains in source or tests; backend tests read HTTP test-agent bodies (`tests/helpers/httpAgent.ts`, typed `unknown`)
through `tests/helpers/responseBody.ts`, and the backend lint rule
`@typescript-eslint/no-explicit-any` is an error. See
[[docs/adr/198-exact-optional-property-types|ADR-198]].

> [!info] generated.ts is now load-bearing
> The authoritative contract is `openapi.yaml`. From it, `bun run generate:types` produces [[apps/frontend/src/types/generated.ts|generated.ts]] (CI drift-checked). The hand-written, ergonomic types consumed by the ~36 app modules live in [[apps/frontend/src/types/api.ts|api.ts]]. Prior to June 2026, `generated.ts` was imported by **zero** modules — so drift between the two sources was invisible.

**[[apps/frontend/src/types/contract-guard.ts|contract-guard.ts]]** closes that gap with compile-time assertions:

- Imports `components['schemas']` from `generated.ts` and the hand-written types from `api.ts` (plus the per-feature type modules for splits, watchlist, attachments and AI chat)
- **Key coverage check:** every field the app consumes (`Transaction`, `Category`, `Account`, `Recipient`, `Tag`, `PlannedTransaction`, `Investment`, `PortfolioTransaction`, `SplitItem`, `SplitPayment`, `OwedSummaryItem`, `WatchlistItem`, `Attachment`, `ConversationSummary`, `ChatMessage`, `TokenUsage`, `OllamaModel`) must exist as a key in the corresponding generated schema — `bun run typecheck` fails if a field is renamed or removed in the contract
- **Enum check ([[docs/adr/251-exhaustive-api-enums-in-typescript|ADR-251]]):** `Matches<A, B>` also requires every contract string enum (or array of one) to stay a subset of that literal union in the consumed type, and names the offending keys when one is widened to `string`. The domain-client types in `src/lib/api/` are pinned the same way. Frontend switches over a union must list every member even with a `default` arm (`considerDefaultExhaustiveForUnions: false`)
- **Money/quantity check:** money fields (`amount`, `balance`, `amount_eur`, `loan_principal`, `current_price`, `units`, `price_per_unit`, `fees`, `taxes`, `amount_paid`, `total_owed`, `total_paid`, `remaining`, `target_price`, `added_price`) must remain `number` (or `number | null`) in the contract — fails if the OpenAPI spec re-types an amount as a string
- **Portfolio PATCH type:** `PortfolioTransactionUpdate` is derived directly from the generated `updatePortfolioTransaction` request body, so generated optional fields and nullable clear semantics cannot drift from a handwritten copy
- **One-directional and optionality-tolerant:** additive contract changes (new fields) and `required`/`| null` nuances do not cause failures — only consumed-field removals/renames, enums widened to `string` and money-type regressions are caught

> [!note] Money coercion is a separate concern
> `api.ts` types money fields as `number`, but the SQLite driver returns decimal columns as strings, as node-postgres did before [[docs/adr/263-sqlite-replaces-postgresql|ADR-263]]. The repository layer coerces them on emit via `numericColumn` / `coerceNumericFields` (see [[docs/reference/repository-layer|Repository Layer]] and [[docs/reference/code-patterns#money-utility-pattern-phase-9--june-2026|Money Utility Pattern]]). `contract-guard.ts` does not address this runtime conversion — it only enforces that the OpenAPI schema declares them as numeric.

---

## API Types

**Source:** [[apps/frontend/src/types/api.ts]]

> [!info] Branded ids and currencies (ADR-220)
> Entity ids and currency codes are branded types from `@vision/types/brands`
> (`TransactionId`, `CategoryId`, `RecipientId`, `PlannedTransactionId`, `InvestmentId`,
> `PortfolioTransactionId`, `AccountId`, `CurrencyCode`, …), not bare `number` / `string`.
> Use the `as*` constructors only for unchecked input. See
> [[docs/adr/220-branded-ids-currency-codes-and-money|ADR-220]]. The snippets below abbreviate
> the interfaces; `api.ts` is authoritative.

### Transaction

```typescript
interface Transaction {
  id: TransactionId;
  transaction_date: string; // ISO date (YYYY-MM-DD)
  amount: number; // Negative = expense, Positive = income
  currency?: CurrencyCode; // ISO 4217
  balance: number | null;
  memo: string | null;
  comment: string | null;
  bank_account: string | null;
  account_id?: AccountId | null;
  recipient_id?: RecipientId | null;
  recipient_bank_account_id: number | null;
  category_id?: CategoryId | null;
  is_active: boolean;
  created_at: string;
  updated_at: string | null;
}
```

### Category

```typescript
interface Category {
  id: CategoryId;
  general: string; // e.g., "FOOD"
  detail: string; // e.g., "GROCERIES"
  description: string | null;
  is_active: boolean;
  created_at: string;
  updated_at: string | null;
}
```

### Recipient

```typescript
interface Recipient {
  id: RecipientId;
  name: string;
  normalized_name: string;
  default_category_id?: CategoryId;
  primary_recipient_id?: RecipientId | null;
  notes: string | null;
  is_active: boolean;
  created_at: string;
  updated_at: string | null;
}
```

### PlannedTransaction

```typescript
interface PlannedTransaction {
  id: PlannedTransactionId;
  planned_date: string;
  amount: number;
  currency?: CurrencyCode;
  memo: string | null;
  comment: string | null;
  url: string | null;
  bank_account: string | null;
  recipient_id?: RecipientId;
  category_id?: CategoryId;
  is_recurring: boolean;
  recurrence_pattern: string | null;
  is_loan: boolean;
  loan_type: string | null;
  loan_principal: number | null;
  loan_annual_interest_rate: number | null;
  loan_term_months: number | null;
  is_executed: boolean;
  last_executed_date: string | null;
  is_active: boolean;
  created_at: string;
  updated_at: string | null;
}
```

### PaginatedResponse

```typescript
interface PaginatedResponse<T> {
  items: T[];
  total: number;
  limit: number;
  offset: number;
  links: string[];
}
```

---

## Portfolio Types

**Source:** [[apps/frontend/src/types/portfolio.ts]]

### Investment

```typescript
interface Investment {
  id: InvestmentId;
  name: string;
  symbol: string | null;
  asset_class: AssetClass;
  currency: CurrencyCode;
  current_price: number | null;
  interest_rate: number | null;
  maturity_date: string | null;
  location: string | null; // Real estate
  municipality: string | null; // Belgian
  cadastral_income: number | null;
  municipality_tax_rate: number | null;
  notes: string | null;
  is_active: boolean;
  price_provider: PriceProvider;
  price_provider_id: string | null;
  price_provider_url: string | null;
  price_updated_at: string | null;
  created_at: string;
  updated_at: string;
}
```

### AssetClass

```typescript
type AssetClass =
  "stock" | "etf" | "crypto" | "metals" | "real_estate" | "savings" | "bond";
```

### PriceProvider

```typescript
type PriceProvider = "manual" | "binance" | "yahoo" | "kinesis" | "custom";
```

### PortfolioTransaction

```typescript
interface PortfolioTransaction {
  id: PortfolioTransactionId;
  investment_id: InvestmentId;
  type: PortfolioTxnType;
  date: string;
  amount: number;
  units: number | null;
  price_per_unit: number | null;
  fees: number;
  taxes: number;
  dividend_amount_convention: "gross" | "net" | "unknown";
  currency: string;
  note: string | null;
  is_recurring: boolean;
  recurrence_interval: RecurrenceInterval | null;
  recurrence_end_date: string | null;
  fx_rate_to_eur: number | null;
  created_at: string;
  updated_at: string;
}
```

`PortfolioTransactionUpdate` is the PATCH payload type. It permits explicit `null` for `fx_rate_to_eur`, `account_id`, `note`, `recurrence_interval`, and `recurrence_end_date`. The edit dialog sends those nulls when a user clears a stored value; `undefined` would omit the key and leave the old backend value unchanged. `dividend_amount_convention` is `gross`, `net`, or `unknown`; legacy rows use `unknown` (ADR-126).

### PortfolioTxnType

```typescript
type PortfolioTxnType =
  | "buy"
  | "sell"
  | "dividend"
  | "fee"
  | "tax"
  | "interest"
  | "rent_income"
  | "appreciation"
  | "gift";
```

### RecurrenceInterval

```typescript
type RecurrenceInterval =
  "daily" | "weekly" | "biweekly" | "monthly" | "quarterly" | "yearly";
```

### InvestmentSummary

```typescript
interface InvestmentSummary {
  investment: Investment;
  total_units: number;
  average_cost: number;
  current_value: number;
  total_dividends: number;
  total_fees: number;
  realized_gain: number;
  unrealized_gain: number;
  total_gain: number;
  total_gain_percentage: number;
}
```

---

## Watchlist Types

**Source:** [[apps/frontend/src/types/watchlist.ts]]

### WatchlistItem

```typescript
interface WatchlistItem {
  id: number;
  name: string;
  symbol: string | null;
  asset_class: AssetClass;
  target_price: number;
  currency: string;
  notes: string | null;
  price_provider_id: string | null;
  created_at: string;
  updated_at: string;
  current_price?: number; // Populated by API
  price_change?: number; // Populated by API
}
```

---

## Split Types

**Source:** [[apps/frontend/src/lib/api/splits.ts]]

Guarded against `components['schemas']['Split'] / ['SplitPayment'] / ['SplitOwed']`
in [[apps/frontend/src/types/contract-guard.ts]].

### SplitItem

```typescript
interface SplitItem {
  id: number;
  transaction_id: number;
  recipient_id: number;
  recipient_name: string | null;
  amount: number;
  amount_paid: number;
  note: string | null;
  is_settled: boolean;
  created_at: string;
  updated_at: string;
}
```

### SplitPayment

```typescript
interface SplitPayment {
  id: number;
  split_id: number;
  amount: number;
  paid_at: string;
  note: string | null;
  created_at: string;
}
```

### OwedSummaryItem

One row per recipient from `GET /api/splits/owed` — a flat list, not a nested tree.

```typescript
interface OwedSummaryItem {
  recipient_id: number;
  recipient_name: string;
  total_owed: number;
  total_paid: number;
  remaining: number;
  split_count: number;
}
```

---

## Settings Types

### AppSettings

```typescript
interface AppSettings {
  language: "en" | "nl";
  defaultCurrency: string;
  numberFormat: string;
  dateFormat: string;
  startOfWeek: number;
  showDecimalPlaces: boolean;
  defaultPageSize: number;
}
```

### WidgetVisibility

```typescript
interface WidgetVisibility {
  [page: string]: {
    [widget: string]: boolean;
  };
}
```

---

## API Request/Response Types

### CreateTransactionRequest

```typescript
interface CreateTransactionRequest {
  date: string;
  amount: number;
  recipient_id: number;
  category_id?: number;
  memo?: string;
  comment?: string;
  currency?: string;
  bank_account?: string;
}
```

### CreateInvestmentRequest

```typescript
interface CreateInvestmentRequest {
  name: string;
  symbol?: string;
  asset_class: AssetClass;
  currency?: string;
  current_price?: number;
  price_provider?: PriceProvider;
  price_provider_id?: string;
  price_provider_url?: string;
  // Real estate specific
  municipality?: string;
  cadastral_income?: number;
  municipality_tax_rate?: number;
  // Savings/Bonds specific
  interest_rate?: number;
  maturity_date?: string;
}
```

---

## Related

- [[docs/reference/code-patterns]] — Code patterns (Money Utility Pattern)
- [[docs/reference/repository-layer]] — Repository layer (NUMERIC coercion on emit)
- [[docs/api/index]] — API documentation
- [[docs/reference/react-query-keys]] — React Query keys

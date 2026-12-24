---
title: Integration - Bank Adapters
type: integration
description: Bank API integrations for CSV imports
date: 2026-12-23
updated: 2026-12-23
tags: [integration, bank, csv, import, ing, bnp]
status: active
related_code:
  [[apps/node-backend/src/services/importPipeline/adapters/index.ts]]
---

# Integration: Bank Adapters

## Overview

Bank adapters parse CSV files from various banks into a normalized transaction format.

## Architecture

Each bank adapter:

1. Parses bank-specific CSV format
2. Normalizes to common transaction structure
3. Generates deduplication hash
4. Returns standardized transaction data

## Supported Banks

The Swift app reads some files differently (row order, missing header rows, Belfius export filters,
Wise fees and conversions): see [[docs/features/import#Pre-configured Bank Adapters|CSV Import]].

### Belfius

- **Fields**: own_account (col 0, IBAN), transaction_date, amount, recipient_name, recipient_account, balance
- **Date Format**: DD/MM/YYYY
- **Separator**: ;
- **Features**: Full transaction details including BIC and location; account = own IBAN (col 0), canonicalized (ADR-088)

### Revolut

- **Fields**: completed_date, amount, fee, currency, state
- **Date Format**: ISO 8601
- **States**: COMPLETED, PENDING, REVERTED, DECLINED
- **Features**: Multi-currency support, fees tracking

### ING

- **Fields**: booking_date, amount, counterparty_account, transaction_number, description, detail, message
- **Date Format**: DD/MM/YYYY
- **Separator**: ;
- **Columns**: Rekeningnummer, Naam van de rekening, Rekening tegenpartij, Omzetnummer, Boekingsdatum, Valutadatum, Bedrag, Munteenheid, Omschrijving, Detail van de omzet, Bericht
- **Detection**: Header contains `Omzetnummer` + `Detail van de omzet`
- **Features**: Counterparty IBAN, transaction reference, free-text message field

### KBC

- **Fields**: own_account (col 0, `Rekeningnummer`, IBAN), transaction_date, amount, counterparty_name, structured_communication
- **Date Format**: DD/MM/YYYY
- **Separator**: ;
- **Features**: Belgian structured communications (OCR); account = own IBAN (col 0), canonicalized (ADR-088)

### BNP Paribas Fortis

- **Fields**: sequence_number, execution_date, amount, transaction_type, counterparty_iban, counterparty_name, memo, details, status
- **Date Format**: DD/MM/YYYY
- **Separator**: ;
- **Columns**: Volgnummer, Uitvoeringsdatum, Valutadatum, Bedrag, Valuta rekening, Rekeningnummer, Type verrichting, Tegenpartij, Naam van de tegenpartij, Mededeling, Details, Status, Reden van weigering
- **Detection**: Header contains `Volgnummer` + `Uitvoeringsdatum` + `Valuta rekening`
- **Features**: Dutch-language export; supports comma and dot decimal formats (via `parseAmountField`); counterparty IBAN parsing

### SABB

- **Fields**: transaction_date, posting_date, description, amount
- **Date Format**: DD/MM/YYYY
- **Features**: Posting date vs transaction date

### Wise

- **Fields**: finished_on, source_amount, target_amount, exchange_rate, fee
- **Date Format**: ISO 8601
- **Features**: Multi-currency with exchange rates
- **Currency**: The booked-side currency (`USD` when both currency cells are blank) is normalized
  with `normalizeIsoCurrency()`. A row with a malformed code is skipped like any other unparseable
  row, so it cannot break the adapter output contract and fail the import
  ([[docs/adr/194-runtime-contracts-completion|ADR-194]]).

### Vision (Internal)

- **Fields**: date, recipient, memo, amount
- **Purpose**: Internal format for manual entry

### Custom

- **Purpose**: User-defined column mapping
- **Configuration**: Date format, column names, separator
- **Date Parsing (2026-04-25)**: Generic adapter now uses `Date.UTC()` with explicit numeric components for all date formats, eliminating timezone-dependent parsing of unpadded dates (e.g., `5/1/2025`). This ensures dates are parsed consistently regardless of the server's local timezone, preventing off-by-one date shifts during import.
- **CRLF Safety (2026-04-28)**: All adapters (Belfius, KBC, Custom, Generic) now use `splitCsvLines()` helper which splits on `\r\n|\r|\n` for cross-platform compatibility. CSV files exported from Windows (CRLF line endings) no longer corrupt column indices.
- **EU Decimal Format (2026-04-28)**: `parseAmountField()` rewritten to handle both EU (`1.234,56`) and US (`1,234.56`) decimal formats correctly, including parens-for-negative with internal whitespace. Legacy version stripped ALL commas, breaking European amounts by a factor of 1000.

## Adding New Banks

The adapter registry in `apps/node-backend/src/services/importPipeline/adapters/index.ts` lists
every adapter module, so adding a bank is two touchpoints:

1. Create `apps/node-backend/src/services/importPipeline/adapters/<bank>.js` whose **default export**
   is `{ name, bankName, detect, parse }` (see `adapters/wise.ts` for a full example; shared CSV
   helpers — line splitting, amount/date parsing — live in `adapters/_shared.ts`). Handle the
   edge cases here: missing fields, date formats, decimal separators. Every row `parse` returns
   must satisfy `parsedBankTransactionSchema` ([[#Output contract (ADR-193)|Output contract]]);
   count a row you cannot read as `skipped` instead of emitting a partial one.
2. Register it in `adapters/index.ts`: add the `import` and add the module to the list that is
   mapped through `withOutputContract` into the `ADAPTERS` array. Do not hand out an unwrapped
   adapter; `stageBatch` and `createAdapter` both resolve adapters through the registry.

Everything downstream is derived from the registry — `getSupportedBanks()`, the detection order,
the UI catalog (`listAdapters()` → the import-statistics endpoint → the frontend picker), and
hash/dedup — so no other files (and no i18n keys) need editing.

> [!note] Canonical registry
> The former `services/bankAdapters.js` compatibility entrypoint has been removed. New adapters
> live in `importPipeline/adapters/` and are registered in `adapters/index.ts` as described above.

## Field Mapping

Each adapter maps every row to a `ParsedBankTransaction` (`adapters/_shared.ts`):

```javascript
{
  date: Date,                // UTC midnight
  bankAccount: String,       // non-empty; the OWN account identifier — see "Account Identification" below
  recipient: String,
  memo: String,
  amount: Number,            // finite
  currency: String | null,   // three uppercase letters when present
  balance: Number | null,
  recipientAccount: String | null,
  recipientAddress: String | null,
  recipientBankName: String | null,
  comment: String | null,
  rawData: String,
  sourceId?: String | null,  // non-empty when present
}
```

### Output contract (ADR-193)

`parsedBankTransactionSchema` in `adapters/_shared.ts` is the runtime contract for that shape. It
is strict: an unknown key fails, so the internal `_seq` field must already be stripped.
`parsedBankTransactionsSchema` covers the whole result: the rows plus the optional non-negative
integer `skipped` counter.

The registry wraps every adapter, including `generic`, with `withOutputContract`, so each
`parse`/`parseWithConfig` result is checked once through `checkDataContract`
(`lib/dataContract.ts`). Adapters already turn unreadable rows into `skipped`, so a row that breaks
the contract is an adapter bug, not a malformed file. It never becomes a user-facing row error or a
400. It throws in every environment: `PRODUCTION_DATA_CONTRACT_MODE` is `"throw"` (the owner chose to
block, 2026-10-09), so the import fails with a server error. Messages carry issue paths and codes,
never the values.
`validateBatch` still applies its own row checks. `tests/bankAdapterContract.test.ts` pins the
schema and the registry seam. See [[docs/adr/193-zod-runtime-contracts|ADR-193]].

## Account Identification (ADR-088)

`bankAccount` is the parsed string that becomes the transaction's **owning account**: at import,
`importPipeline/commit.ts` writes it to `transactions.bank_account`, and the dual-write trigger
(migration 0051) resolves it to `account_id` (resolve-or-create an `accounts` row whose `name` is
the trimmed string). So the value each adapter emits _is_ the account identity.

**Per-adapter identifier:**

| Adapter            | `bankAccount` source                                  | Example            |
| ------------------ | ----------------------------------------------------- | ------------------ |
| Belfius            | own IBAN — column 0 (`Rekening`), canonicalized       | `BE81063756944024` |
| KBC                | own IBAN — column 0 (`Rekeningnummer`), canonicalized | `BE61734041478017` |
| BNP Paribas Fortis | own IBAN — `Rekeningnummer` column, canonicalized     | `BE…`              |
| ING                | own IBAN — `Rekeningnummer` column, canonicalized     | `BE…`/`NL…`        |
| Revolut            | `REVOLUT <PRODUCT>` (per product)                     | `REVOLUT CURRENT`  |
| Wise               | `WISE <CURRENCY>` (per currency)                      | `WISE EUR`         |
| Vision             | the `Bank Account` column, UPPER+trim                 | `MAIN`             |
| Generic/Custom     | `bank_name` (+ ` <ACCOUNT_TYPE>`), UPPER+trim         | `MYBANK CHECKING`  |

**IBAN canonicalization (`canonicalIban` in `adapters/_shared.ts`):** IBAN-based adapters (Belfius,
KBC, BNP, ING) strip all whitespace and uppercase the account number, so a Belgian IBAN exported
space-grouped (`BE81 0637 5694 4024`) and one entered without spaces resolve to the **same** account
— no duplicate accounts from spacing/case. A CSV that spans multiple of your own accounts therefore
splits correctly into one account per IBAN. Non-IBAN adapters use `normalizeToUppercase` (UPPER+trim,
spaces preserved), matching the manual-entry path (`transactionRepository.create` uppercases too).

> [!note] Account labels changed 2026-06-18 (ADR-088)
> Belfius/KBC previously emitted the literals `'BELFIUS'`/`'KBC'`; they now emit the own IBAN.
> Transactions imported under the old literals keep their `'BELFIUS'`/`'KBC'` account; **merge** the
> old literal account into the IBAN account in the Accounts hub to unify history (see
> [[docs/api/accounts|Accounts API]] — `POST /api/accounts/:id/merge`).

## Related

- [[docs/api/imports|API: Imports]]
- [[docs/features/import|Feature: Import & Deduplication]]

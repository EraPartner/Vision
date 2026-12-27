---
title: AI Agent Codebase Navigation Map
type: reference
status: active
date: 2026-12-23
updated: 2026-12-23
tags:
  [
    ai-agent,
    navigation,
    codebase-map,
    developer-tool,
    phase-1,
    phase-c,
    phase-e,
    bulk-actions,
  ]
description: Navigation map for AI agents and developers to quickly find code by feature, layer, or task. Updated for Phase C import pipeline consolidation, Phase E component decomposition, and bulk transaction actions.
aliases: [agent navigation, codebase map, file map, navigation guide]
---

# AI Agent Codebase Navigation Map

> [!warning] Archived code
> This page describes the Electron and TypeScript app, which is archived in Git history
> ([[docs/adr/287-archive-the-javascript-code|ADR-287]]). Its paths and commands do not exist in
> the current tree. The app in this repository is the Swift app:
> [[docs/architecture/native-app|Vision Native App Architecture]].

> [!abstract] Purpose
> This document provides a structured navigation map for AI agents and developers to quickly locate relevant files by feature, layer, or task. Designed to minimize exploration time and maximize accuracy.

---

## By Feature

### Transactions

| Layer              | Files                                                                                          |
| ------------------ | ---------------------------------------------------------------------------------------------- |
| Frontend Page      | [[apps/frontend/src/pages/TransactionsPage.tsx]]                                               |
| Components         | [[apps/frontend/src/features/transactions/components/TransactionsToolbar.tsx]], [[apps/frontend/src/features/transactions/components/TransactionsTable.tsx]], [[apps/frontend/src/features/transactions/components/TransactionInspector.tsx]], [[apps/frontend/src/features/transactions/components/AddTransactionSheet.tsx]] |
| Hook               | [[apps/frontend/src/hooks/useTransactions.ts]], [[apps/frontend/src/features/transactions/hooks/useCreateTransfer.ts]] |
| API Client         | `apiClient.getTransactions()`, `createTransaction()`, etc. in [[apps/frontend/src/lib/api.ts]] |
| Backend Route      | [[apps/node-backend/src/routes/transactions.ts]]                                               |
| Backend Service    | None (direct repository calls)                                                                 |
| Backend Repository | [[apps/node-backend/src/repositories/transactionRepository.ts]]                                |
| API Doc            | [[docs/api/transactions]]                                                                      |
| Feature Doc        | [[docs/features/transactions]]                                                                 |

### Bulk Actions

| Layer            | Files                                                                                                                                                                                                                                                                                                                                        |
| ---------------- | -------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------- |
| Frontend Toolbar | [[apps/frontend/src/features/transactions/components/bulk/BulkActionsBar.tsx]]                                                                                                                                                                                                                                                               |
| Action Dialogs   | [[apps/frontend/src/features/transactions/components/bulk/BulkRecategorizeDialog.tsx]], [[apps/frontend/src/features/transactions/components/bulk/BulkRecipientDialog.tsx]], [[apps/frontend/src/features/transactions/components/bulk/BulkExportDialog.tsx]], [[apps/frontend/src/features/transactions/components/bulk/BulkTagDialog.tsx]] |
| Hook             | `useBulkDeleteTransactions`, `useBulkUpdateTransactions`, `useBulkExportTransactions` in [[apps/frontend/src/hooks/useTransactions.ts]]                                                                                                                                                                                                      |
| API Client       | `bulkDeleteTransactions()`, `bulkUpdateTransactions()`, `bulkExportTransactions()` in [[apps/frontend/src/lib/api/transactions.ts]]                                                                                                                                                                                                          |
| Backend Service  | [[apps/node-backend/src/services/bulkSelection.ts]] (id/filter resolver), [[apps/node-backend/src/services/transactionExport.ts]] (streaming export)                                                                                                                                                                                         |
| Backend Route    | [[apps/node-backend/src/routes/transactions.ts]] (`/bulk-delete`, `/bulk-update`, `/bulk-export`)                                                                                                                                                                                                                                            |
| API Doc          | [[docs/api/transactions#post-apitransactionsbulk-delete                                                                                                                                                                                                                                                                                      | Bulk Delete]], [[docs/api/transactions#post-apitransactionsbulk-update | Bulk Update]], [[docs/api/transactions#post-apitransactionsbulk-export | Bulk Export]] |
| Feature Doc      | [[docs/features/bulk-actions]]                                                                                                                                                                                                                                                                                                               |

### Categories

| Layer              | Files                                                        |
| ------------------ | ------------------------------------------------------------ |
| Frontend Page      | [[apps/frontend/src/pages/CategoriesPage.tsx]]               |
| Hook               | [[apps/frontend/src/hooks/useCategories.ts]]                 |
| Backend Route      | [[apps/node-backend/src/routes/categories.ts]]               |
| Backend Repository | [[apps/node-backend/src/repositories/categoryRepository.ts]] |
| API Doc            | [[docs/api/categories]]                                      |

### Recipients

| Layer              | Files                                                               |
| ------------------ | ------------------------------------------------------------------- |
| Frontend Page      | [[apps/frontend/src/pages/RecipientsPage.tsx]]                      |
| Hook               | [[apps/frontend/src/hooks/useRecipients.ts]]                        |
| Merge Dialog       | [[apps/frontend/src/features/recipients/MergeRecipientsDialog.tsx]] |
| Backend Route      | [[apps/node-backend/src/routes/recipients.ts]]                      |
| Backend Repository | [[apps/node-backend/src/repositories/recipientRepository.ts]]       |
| API Doc            | [[docs/api/recipients]]                                             |

### Planned Transactions

| Layer               | Files                                                                                                                          |
| ------------------- | ------------------------------------------------------------------------------------------------------------------------------ |
| Frontend Page       | [[apps/frontend/src/pages/PlannedPaymentsPage.tsx]]                                                                            |
| Hook                | [[apps/frontend/src/hooks/usePlannedPayments.ts]]                                                                              |
| Form                | [[apps/frontend/src/features/planned/PlannedPaymentForm.tsx]]                                                                  |
| Recurring Detection | [[apps/frontend/src/features/planned/RecurringDetectionPanel.tsx]]                                                             |
| Backend Route       | [[apps/node-backend/src/routes/plannedTransactions.ts]]                                                                        |
| Backend Repository  | [[apps/node-backend/src/repositories/plannedTransactionRepository.ts]]                                                         |
| Backend Service     | [[apps/node-backend/src/lib/calculations/recurrence.ts]], [[apps/node-backend/src/services/recurringDetectionService.ts]] |
| API Doc             | [[docs/api/plannedTransactions]]                                                                                               |
| Feature Doc         | [[docs/features/plannedTransactions]]                                                                                          |

### Portfolio / Investments

| Layer              | Files                                                                                                                                                                                                    |
| ------------------ | -------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------- |
| Portfolio Page     | [[apps/frontend/src/pages/portfolio/PortfolioPage.tsx]] (overview + performance)                                                                                                                 |
| Stocks Page        | [[apps/frontend/src/pages/portfolio/StocksPage.tsx]]                                                                                                                                                     |
| Crypto Page        | [[apps/frontend/src/pages/portfolio/CryptoPage.tsx]]                                                                                                                                                     |
| Metals Page        | [[apps/frontend/src/pages/portfolio/MetalsPage.tsx]]                                                                                                                                                     |
| Real Estate Page   | [[apps/frontend/src/pages/portfolio/RealEstatePage.tsx]]                                                                                                                                                 |
| Savings Page       | [[apps/frontend/src/pages/portfolio/SavingsPage.tsx]]                                                                                                                                                    |
| Net Worth Page     | [[apps/frontend/src/pages/portfolio/net-worth/NetWorthPage.tsx]]                                                                                                                                         |
| Watchlist Page     | [[apps/frontend/src/pages/research/WatchlistPage.tsx]]                                                                                                                                                   |
| Hook               | [[apps/frontend/src/hooks/usePortfolio.ts]]                                                                                                                                                              |
| Dialogs            | [[apps/frontend/src/features/portfolio/AddInvestmentDialog.tsx]], [[apps/frontend/src/features/portfolio/EditInvestmentDialog.tsx]], [[apps/frontend/src/features/portfolio/InvestmentDetailDialog.tsx]] |
| Backend Route      | [[apps/node-backend/src/routes/investments.ts]]                                                                                                                                                          |
| Backend Repository | [[apps/node-backend/src/repositories/investmentRepository.ts]], [[apps/node-backend/src/repositories/portfolioTransactionRepository.ts]], [[apps/node-backend/src/repositories/watchlistRepository.ts]]  |
| Backend Services   | [[apps/node-backend/src/services/priceProviderService.ts]], [[apps/node-backend/src/services/portfolioPerformanceSnapshotService.ts]]                                                                    |
| API Doc            | [[docs/api/investments]], [[docs/api/watchlist]], [[docs/api/marketLookup]]                                                                                                                              |
| Feature Doc        | [[docs/features/portfolio]]                                                                                                                                                                              |

### Splits & Owes

| Layer              | Files                                                            |
| ------------------ | ---------------------------------------------------------------- |
| Frontend Page      | [[apps/frontend/src/pages/OwesPage.tsx]]                         |
| Dialog             | [[apps/frontend/src/features/splits/SplitTransactionDialog.tsx]] |
| Hook               | [[apps/frontend/src/hooks/useSplits.ts]]                         |
| Backend Route      | [[apps/node-backend/src/routes/splits.ts]]                       |
| Backend Repository | [[apps/node-backend/src/repositories/splitRepository.ts]]        |
| API Doc            | [[docs/api/splits]]                                              |
| Feature Doc        | [[docs/features/splits]]                                         |

### Import (Phase E — Component Decomposition)

**Orchestrator Page:** [[apps/frontend/src/pages/ImportPage.tsx]] (35 lines, manages history refresh)

**Feature Components** (apps/frontend/src/features/imports/):

| Component                                                        | Lines | Responsibility                                                      |
| ---------------------------------------------------------------- | ----- | ------------------------------------------------------------------- |
| [[apps/frontend/src/features/imports/TransactionImportCard.tsx]] | 394   | Transaction CSV import, SSE progress, column mapper, export buttons |
| [[apps/frontend/src/features/imports/RecipientsImportCard.tsx]]  | 155   | Bulk recipients CSV import                                          |
| [[apps/frontend/src/features/imports/CategoriesImportCard.tsx]]  | 140   | Categories CSV import                                               |
| [[apps/frontend/src/features/imports/ExportCard.tsx]]            | 159   | CSV/JSON export UI                                                  |
| [[apps/frontend/src/features/imports/SupportedBanksCard.tsx]]    | 38    | Supported banks chip list (read-only)                               |
| [[apps/frontend/src/features/imports/useAdapters.ts]]            | 28    | Shared hook: fetch bank adapters (prevents duplicate API calls)     |

**Related Components:**

| Component                                                    | Purpose                                               |
| ------------------------------------------------------------ | ----------------------------------------------------- |
| [[apps/frontend/src/features/imports/ImportHistoryCard.tsx]] | Import history view (composed in ImportPage)          |
| [[apps/frontend/src/features/imports/CsvColumnMapper.tsx]]   | CSV column mapping UI (used by TransactionImportCard) |

**Backend Route** | [[apps/node-backend/src/routes/importRoutes.ts]] |
**Backend Services** | [[apps/node-backend/src/services/importPipeline/index.ts|importPipeline]] (orchestrator), [[apps/node-backend/src/services/importPipeline/adapters/index.ts|adapter registry]], [[apps/node-backend/src/services/deduplication.ts]], [[apps/node-backend/src/lib/textNormalization.ts]] |
| API Doc | [[docs/api/imports]] |
| Feature Doc | [[docs/features/import]] |

### Belgian Tax

| Layer               | Files                                                                                                                          |
| ------------------- | ------------------------------------------------------------------------------------------------------------------------------ |
| Frontend Page       | [[apps/frontend/src/pages/TaxOverviewPage.tsx]]                                                                                |
| Components          | [[apps/frontend/src/features/tax/TaxProfileDialog.tsx]], [[apps/frontend/src/features/tax/SuggestedDeductionsCard.tsx]]        |
| State and hydration | [[apps/frontend/src/stores/belgianTaxStore.ts]], [[apps/frontend/src/contexts/BelgianTaxProfileContext.tsx]]                   |
| Backend Route       | [[apps/node-backend/src/routes/belgianTax.ts]] (`/api/belgian-tax/overview`, `/compute`)                                       |
| Tax Engine          | `packages/shared-utils/src/belgianTax/` (server-run, ADR-217; tests `bun run test:packages`)                                   |
| Backend Service     | [[apps/node-backend/src/services/belgianInflationService.ts]], [[apps/node-backend/src/services/calculations/loanSchedule.ts]] |
| Feature Doc         | [[docs/features/belgian-tax]]                                                                                                  |
| Integration Doc     | [[docs/integrations/belgian-inflation]], [[docs/integrations/loan-repayment-service]]                                          |

### Dashboard

| Layer           | Files                                                                                                                                                                                                                                                                                                                     |
| --------------- | ------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------- |
| Frontend Page   | [[apps/frontend/src/pages/DashboardPage.tsx]]                                                                                                                                                                                                                                                                             |
| Components      | [[apps/frontend/src/components/shared/StatCard.tsx]], [[apps/frontend/src/features/dashboard/MonthlyTrendsChart.tsx]], [[apps/frontend/src/features/dashboard/CategoryPieChart.tsx]], [[apps/frontend/src/features/dashboard/CashFlowForecastChart.tsx]], [[apps/frontend/src/features/dashboard/BankBalancesWidget.tsx]], [[apps/frontend/src/features/dashboard/MonthToDateHero.tsx]], [[apps/frontend/src/features/dashboard/NeedsAttentionList.tsx]], [[apps/frontend/src/features/dashboard/NetWorthCard.tsx]], [[apps/frontend/src/features/dashboard/UpcomingPaymentsList.tsx]], [[apps/frontend/src/features/dashboard/AccountsList.tsx]], [[apps/frontend/src/features/dashboard/RecentTransactionsList.tsx]] |
| Settings Dialog | [[apps/frontend/src/features/settings/DashboardSettingsDialog.tsx]]                                                                                                                                                                                                                                                       |
| Hook            | [[apps/frontend/src/hooks/useFilteredDashboardStats.ts]]                                                                                                                                                                                                                                                                  |
| Backend Service | [[apps/node-backend/src/services/materializedViewService.ts]]                                                                                                                                                                                                                                                             |

### Onboarding

| Layer       | Files                                                          |
| ----------- | -------------------------------------------------------------- |
| Component   | [[apps/frontend/src/features/onboarding/OnboardingWizard.tsx]] |
| Feature Doc | [[docs/features/onboarding]]                                   |

---

## By Layer

### Frontend Entry Points

| File                                 | Purpose                                              |
| ------------------------------------ | ---------------------------------------------------- |
| [[apps/frontend/src/main.tsx]]       | Application entry point (ReactDOM render)            |
| [[apps/frontend/src/App.tsx]]        | Root component: providers, router, lazy-loaded pages |
| [[apps/frontend/src/index.css]]      | Global styles, Tailwind imports                      |
| [[apps/frontend/src/theme-flash.ts]] | Theme flash prevention                               |

### Frontend Pages (23 total)

| Route                    | File                                                             |
| ------------------------ | ---------------------------------------------------------------- |
| `/`                      | [[apps/frontend/src/pages/DashboardPage.tsx]]                    |
| `/transactions`          | [[apps/frontend/src/pages/TransactionsPage.tsx]]                 |
| `/categories`            | [[apps/frontend/src/pages/CategoriesPage.tsx]]                   |
| `/recipients`            | [[apps/frontend/src/pages/RecipientsPage.tsx]]                   |
| `/planned`               | [[apps/frontend/src/pages/PlannedPaymentsPage.tsx]]              |
| `/statistics`            | [[apps/frontend/src/pages/StatisticsPage.tsx]]                   |
| `/import`                | [[apps/frontend/src/pages/ImportPage.tsx]]                       |
| `/owes`                  | [[apps/frontend/src/pages/OwesPage.tsx]]                         |
| `/tax`                   | [[apps/frontend/src/pages/TaxOverviewPage.tsx]]                  |
| `/portfolio`             | [[apps/frontend/src/pages/portfolio/PortfolioPage.tsx]]  |
| `/portfolio/stocks`      | [[apps/frontend/src/pages/portfolio/StocksPage.tsx]]             |
| `/portfolio/crypto`      | [[apps/frontend/src/pages/portfolio/CryptoPage.tsx]]             |
| `/portfolio/metals`      | [[apps/frontend/src/pages/portfolio/MetalsPage.tsx]]             |
| `/portfolio/real-estate` | [[apps/frontend/src/pages/portfolio/RealEstatePage.tsx]]         |
| `/portfolio/savings`     | [[apps/frontend/src/pages/portfolio/SavingsPage.tsx]]            |
| `/portfolio/performance` | redirect to `/portfolio` ([[apps/frontend/src/lib/routePreload.ts]] `legacyRouteRedirects`) |
| `/portfolio/net-worth`   | [[apps/frontend/src/pages/portfolio/net-worth/NetWorthPage.tsx]] |
| `/admin/exchange-rates`  | [[apps/frontend/src/pages/admin/ExchangeRatesPage.tsx]]          |
| `/research/watchlist`    | [[apps/frontend/src/pages/research/WatchlistPage.tsx]]           |
| `/portfolio/tax`         | [[apps/frontend/src/pages/portfolio/tax/PortfolioTaxPage.tsx]]   |
| `/research/market`       | [[apps/frontend/src/pages/research/MarketLookupPage.tsx]]        |
| `*` (404)                | [[apps/frontend/src/pages/NotFound.tsx]]                         |

### Frontend global-state entry points

| Owner               | Kind                               | File                                                                                                         |
| ------------------- | ---------------------------------- | ------------------------------------------------------------------------------------------------------------ |
| App settings        | Zustand hydration bridge           | [[apps/frontend/src/stores/hydration/AppSettingsHydration.tsx]]                                              |
| Dashboard settings  | Zustand hydration bridge           | [[apps/frontend/src/stores/hydration/SettingsHydration.tsx]]                                                 |
| Settings preload    | React context                      | [[apps/frontend/src/contexts/SettingsPreloadContext.tsx]]                                                    |
| Theme               | Zustand hydration bridge           | [[apps/frontend/src/stores/hydration/ThemeHydration.tsx]]                                                    |
| Language            | Zustand selector/hydration bridge  | [[apps/frontend/src/stores/hydration/LanguageHydration.tsx]]                                                 |
| Belgian tax profile | Zustand slice and hydration bridge | [[apps/frontend/src/stores/belgianTaxStore.ts]], [[apps/frontend/src/contexts/BelgianTaxProfileContext.tsx]] |
| Page title          | React context                      | [[apps/frontend/src/contexts/PageTitleContext.tsx]]                                                          |
| Unsaved changes     | React context                      | [[apps/frontend/src/contexts/UnsavedChangesContext.tsx]]                                                     |
| Sidebar preferences | `localStorage` external store      | [[apps/frontend/src/hooks/useSidebarPreferences.ts]]                                                         |
| Update status       | React Query                        | [[apps/frontend/src/hooks/useUpdateStatus.ts]]                                                               |

### Frontend Types (4 files)

| File                                     | Contents                                       |
| ---------------------------------------- | ---------------------------------------------- |
| [[apps/frontend/src/types/api.ts]]       | API request/response types                     |
| [[apps/frontend/src/types/portfolio.ts]] | Portfolio/investment types                     |
| [[apps/frontend/src/types/watchlist.ts]] | Watchlist types                                |
| [[apps/frontend/src/lib/api/splits.ts]]  | Split transaction types (client + wire shapes) |

### Backend Entry Point

| File                              | Purpose                                               |
| --------------------------------- | ----------------------------------------------------- |
| [[apps/node-backend/src/main.ts]] | Express server setup, middleware, routes, CSP headers |

### Backend Routes (14 files)

| Route                          | File                                                      |
| ------------------------------ | --------------------------------------------------------- |
| `/api/transactions`            | [[apps/node-backend/src/routes/transactions.ts]]          |
| `/api/categories`              | [[apps/node-backend/src/routes/categories.ts]]            |
| `/api/recipients`              | [[apps/node-backend/src/routes/recipients.ts]]            |
| `/api/planned-transactions`    | [[apps/node-backend/src/routes/plannedTransactions.ts]]   |
| `/api/investments`             | [[apps/node-backend/src/routes/investments.ts]]           |
| `/api/watchlist`               | [[apps/node-backend/src/routes/watchlist.ts]]             |
| `/api/market`                  | [[apps/node-backend/src/routes/marketLookup.ts]]          |
| `/api/import`                  | [[apps/node-backend/src/routes/importRoutes.ts]]          |
| `/api/settings`                | [[apps/node-backend/src/routes/settings.ts]]              |
| `/api/saved-charts`            | [[apps/node-backend/src/routes/savedCharts.ts]]           |
| `/api/splits`                  | [[apps/node-backend/src/routes/splits.ts]]                |
| `/api/info`                    | [[apps/node-backend/src/routes/info.ts]]                  |
| `/api/admin`                   | [[apps/node-backend/src/routes/admin.ts]]                 |
| `/api/recipient-bank-accounts` | [[apps/node-backend/src/routes/recipientBankAccounts.ts]] |

### Backend Repositories (13 files)

| Repository             | File                                                                     |
| ---------------------- | ------------------------------------------------------------------------ |
| Transaction            | [[apps/node-backend/src/repositories/transactionRepository.ts]]          |
| Category               | [[apps/node-backend/src/repositories/categoryRepository.ts]]             |
| Recipient              | [[apps/node-backend/src/repositories/recipientRepository.ts]]            |
| Planned Transaction    | [[apps/node-backend/src/repositories/plannedTransactionRepository.ts]]   |
| Investment             | [[apps/node-backend/src/repositories/investmentRepository.ts]]           |
| Portfolio Transaction  | [[apps/node-backend/src/repositories/portfolioTransactionRepository.ts]] |
| Watchlist              | [[apps/node-backend/src/repositories/watchlistRepository.ts]]            |
| Split                  | [[apps/node-backend/src/repositories/splitRepository.ts]]                |
| Raw Transaction        | ~~`apps/node-backend/src/repositories/rawTransactionRepository.js`~~ (removed) |
| Recipient Bank Account | [[apps/node-backend/src/repositories/recipientBankAccountRepository.ts]] |
| Saved Charts           | [[apps/node-backend/src/repositories/savedChartsRepository.ts]]          |
| Settings               | [[apps/node-backend/src/repositories/settingsRepository.ts]]             |
| Info                   | [[apps/node-backend/src/repositories/infoRepository.ts]]                 |

### Backend Services (18 files)

Full reference: [[docs/reference/service-layer|Service Layer Reference]]

| Service               | File                                                                                       |
| --------------------- | ------------------------------------------------------------------------------------------ |
| AI Chat               | [[apps/node-backend/src/services/aiChatService.ts]]                                        |
| Bank Adapters         | [[apps/node-backend/src/services/importPipeline/adapters/index.ts]]                        |
| Belgian Inflation     | [[apps/node-backend/src/services/belgianInflationService.ts]]                              |
| Currency Conversion   | [[apps/node-backend/src/services/currency/currencyConversionService.ts]]                   |
| Data Import           | [[apps/node-backend/src/services/dataImportService.ts]]                                    |
| Deduplication         | [[apps/node-backend/src/services/deduplication.ts]]                                        |
| IBAN                  | ~~`apps/node-backend/src/services/iban.js`~~ (deleted 2026-05-29; validation now inline) |
| Import Pipeline       | [[apps/node-backend/src/services/importPipeline/index.ts]] (Phase C)                       |
| Loan Repayment        | [[apps/node-backend/src/services/calculations/loanSchedule.ts]]                            |
| Materialized Views    | [[apps/node-backend/src/services/materializedViewService.ts]]                              |
| Portfolio Performance | [[apps/node-backend/src/services/portfolioPerformanceSnapshotService.ts]]                  |
| Price Provider        | [[apps/node-backend/src/services/priceProviderService.ts]]                                 |
| Quote Backfill        | [[apps/node-backend/src/services/quoteBackfillService.ts]]                                 |
| Recurrence            | [[apps/node-backend/src/lib/calculations/recurrence.ts]]                              |
| Recurring Detection   | [[apps/node-backend/src/services/recurringDetectionService.ts]]                            |
| Text Normalization    | [[apps/node-backend/src/lib/textNormalization.ts]]                                         |

### Database

| File                                             | Purpose                                    |
| ------------------------------------------------ | ------------------------------------------ |
| [[apps/node-backend/src/database/connection.ts]] | SQLite writer and reader, `query()`, `withTransaction()` |
| [[apps/node-backend/src/database/db.ts]]         | Kysely query builder over SQLite (ADR-226, ADR-263) |
| [[apps/node-backend/src/main.ts]]                | Migrations, one database check, server startup |
| [[apps/node-backend/src/database/migrate.ts]]    | SQLite migration runner and `vision_migrations` ledger |

### Migrations

Workflow: [[docs/guides/migrations|Migration Guide]]

Applied and pending migrations: `bun run db:status`

Directory: `db/migrations/` — `0001_baseline.sql` (full schema) plus numbered `NNNN_name.sql`
files and optional `.down.sql` rollbacks, applied in name order. Generated types:
[[apps/node-backend/src/database/schema.generated.ts]] (`bun run db:codegen`).

---

## By Task

### "I want to add a new API endpoint"

1. Read [[docs/guides/how-to-add-api-endpoint|How to Add an API Endpoint]]
2. Add route file in `apps/node-backend/src/routes/`
3. Add repository method in `apps/node-backend/src/repositories/`
4. Register route in [[apps/node-backend/src/main.ts]]
5. Add API client method in [[apps/frontend/src/lib/api.ts]]
6. Create/update API doc in `docs/api/`

### "I want to add a new page"

1. Read [[docs/guides/how-to-add-new-page|How to Add a New Page]]
2. Create page component in `apps/frontend/src/pages/`
3. Add route in [[apps/frontend/src/App.tsx]]
4. Add sidebar link in [[apps/frontend/src/components/layout/AppSidebar.tsx]]
5. Add i18n keys in `i18n/locales/en.ts` and `nl.ts`

### "I want to add a new React component"

1. Read [[docs/guides/how-to-add-react-component|How to Add a React Component]]
2. Create component in appropriate `apps/frontend/src/components/` subdirectory
3. Use shadcn/radix primitives from `components/ui/`
4. Follow Tailwind CSS styling conventions

### "I need to add a database column"

1. Read [[docs/guides/migrations|Migration Guide]]
2. Create migration: `bun run db:new -- add_column_to_table`, plus a `.down.sql`
3. Run migration: `bun run db:migrate`, then `bun run db:codegen`. The backend tests
   `tests/database/migrations.test.ts` and `tests/database/sqlDialect.test.ts` check the migration
4. Update repository queries
5. Update [[docs/adr/002-database-schema|Database Schema ADR]]

### "I want to understand how imports work"

1. Read [[docs/features/import|Import Feature]]
2. Read [[docs/integrations/bank-adapters|Bank Adapters]]
3. Trace: `importRoutes.ts` → `importPipeline/index.ts` (orchestrator) → stages: stage/validate/match/commit → `importPipeline/adapters/index.ts` → `deduplication.ts`
4. See [[docs/api/imports|Imports API]] for endpoint contracts (standard, custom, streaming)

### "I want to understand how prices are fetched"

1. Read [[docs/integrations/price-providers|Price Providers]]
2. Trace: `investments.ts` route → `priceProviderService.ts` → Yahoo/Binance/Kinesis APIs
3. Read [[docs/integrations/kinesis-price-provider|Kinesis Price Provider]] for metals

---

## Related Documentation

- [[docs/index|Knowledge Base Home]]
- [[docs/reference/service-layer|Service Layer Reference]]
- [[docs/reference/typescript-types|TypeScript Types Reference]]
- [[docs/reference/algorithms|Algorithms Reference]]
- [[docs/reference/react-query-keys|React Query Keys]]
- [[docs/reference/database-query-patterns|Database Query Patterns]]
- [[docs/guides/debugging|Debugging Guide]]

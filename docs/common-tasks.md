---
title: Common Tasks Quick Reference
type: map-of-content
status: active
date: 2026-12-23
updated: 2026-12-23
tags: [moc, tasks, quick-reference, navigation, how-to, deployment, cicd, updates, testing, bulk-actions, belgian-tax]
description: "Task-oriented navigation: find the right page for what you want to do in the Swift app."
aliases:
  [common tasks, quick reference, i want to, task navigation, cheat sheet]
---

# Common Tasks Quick Reference

> [!abstract] Purpose
> Find the right page for your task. A page marked "Archived code" describes the TypeScript app
> ([[docs/adr/287-archive-the-javascript-code|ADR-287]]).

## App Tasks

| I want to...                       | Start here                                                                                  | Also check                                                                      |
| ---------------------------------- | ------------------------------------------------------------------------------------------- | ------------------------------------------------------------------------------- |
| Set up the project                 | [[docs/guides/setup\|Setup Guide]]                                                          | [[docs/reference/scripts\|Scripts Reference]]                                   |
| Understand the app's structure     | [[docs/architecture/native-app\|Native App Architecture]]                                   | [[docs/adr/index\|ADRs]]                                                        |
| Follow the Swift rules             | `apps/native/AGENTS.md`                                                                     | [[docs/adr/274-swift-language-safety\|ADR-274]]                                 |
| Add or change a backend operation  | [[docs/reference/api-endpoint-matrix\|API Endpoint Matrix]] and `openapi.yaml`              | [[docs/api/index\|API Index]], [[docs/reference/error-codes\|Error Codes]]      |
| Create a database migration        | [[docs/guides/migrations\|Migration Guide]]                                                 | [[docs/reference/sqlite-sql-dialect\|SQLite SQL dialect]]                       |
| Add a bank adapter                 | [[docs/integrations/bank-adapters\|Bank Adapters]]                                          | [[docs/features/import\|Import Feature]]                                        |
| Add a price provider               | [[docs/integrations/price-providers\|Price Providers]]                                      | [[docs/features/portfolio\|Portfolio]]                                          |
| Add or change a string             | [[docs/i18n/index\|Localization]]                                                           | [[docs/glossary\|Glossary]]                                                     |
| Set a provider key or setting      | [[docs/reference/environment-variables\|Environment Variables]]                             | [[docs/integrations/ollama\|Ollama]]                                            |
| Compare or copy app data           | [[docs/guides/native-macos-runtime#Copying and comparing data\|Copying and comparing data]] | [[docs/features/backup-coverage-audit\|Backup Coverage]]                        |

## Portfolio & Tax Tasks

| I want to...                                          | Start here                                                                                             | Also check                                                                                                      |
| ----------------------------------------------------- | ------------------------------------------------------------------------------------------------------ | --------------------------------------------------------------------------------------------------------------- |
| Add a new investment                                  | [[docs/features/portfolio\|Portfolio Feature]]                                                         | [[docs/api/investments\|Investments API]]                                                                       |
| Check portfolio performance                           | [[docs/features/portfolio\|Portfolio Performance]]                                                     | [[docs/api/portfolio-summary\|Portfolio Summary API]]|
| Understand inflation adjustment                       | [[docs/features/portfolio\|Portfolio]]                                                                 | [[docs/api/info\|Info API]]                                                                                     |
| Update investment prices                              | [[docs/integrations/price-providers\|Price Providers]]                                                 | [[docs/api/investments\|Investments API]]                                                                       |
| View a past tax year without changing my live profile | [[docs/features/belgian-tax#historical-year-viewer-adr-058\|Belgian Tax Historical Year Viewer]]       | [[docs/adr/058-belgian-tax-historical-year-snapshots\|ADR-058]], [[docs/features/portfolio-tax\|Portfolio Tax]] |
| Create a profile snapshot for a historical year       | [[docs/features/belgian-tax#historical-year-viewer-adr-058\|Historical Year Viewer]]                   | [[docs/architecture/native-app#Tax overview, profile, and year actions (phase 3h)\|Tax screens]]|
| Freeze a tax year calculation to prevent engine drift | [[docs/features/belgian-tax#historical-year-extensions-adr-059\|Historical Year Extensions (ADR-059)]] | [[docs/adr/059-belgian-tax-historical-year-extensions\|ADR-059]] |
| Mark a tax year as filed with a reference number      | [[docs/features/belgian-tax#historical-year-extensions-adr-059\|Historical Year Extensions (ADR-059)]] | [[docs/adr/059-belgian-tax-historical-year-extensions\|ADR-059]] |
| Export a tax year as CSV for backup                   | [[docs/features/belgian-tax#historical-year-extensions-adr-059\|Historical Year Extensions (ADR-059)]] | [[docs/adr/059-belgian-tax-historical-year-extensions\|ADR-059]] |
| View amendment history for a tax year                 | [[docs/features/belgian-tax#historical-year-extensions-adr-059\|Historical Year Extensions (ADR-059)]] | [[docs/adr/059-belgian-tax-historical-year-extensions\|ADR-059]] |

## Transaction Tasks

| I want to...                               | Start here                                                  | Also check                                                                 |
| ------------------------------------------ | ----------------------------------------------------------- | -------------------------------------------------------------------------- |
| Import bank statements                     | [[docs/features/import\|Import Feature]]                    | [[docs/integrations/bank-adapters\|Bank Adapters]]                         |
| Delete many transactions at once           | [[docs/features/bulk-actions\|Bulk Actions]]                | [[docs/api/transactions#post-apitransactionsbulk-delete\|Bulk Delete API]] |
| Recategorize or reassign many transactions | [[docs/features/bulk-actions\|Bulk Actions]]                | [[docs/api/transactions#post-apitransactionsbulk-update\|Bulk Update API]] |
| Export a filtered transaction set          | [[docs/features/bulk-actions\|Bulk Actions]]                | [[docs/api/transactions#post-apitransactionsbulk-export\|Bulk Export API]] |
| Split a transaction                        | [[docs/api/splits\|Splits API]]                             | [[docs/features/views\|Owes Page]]                                         |
| Create a planned payment                   | [[docs/features/plannedTransactions\|Planned Transactions]] | [[docs/api/plannedTransactions\|Planned Transactions API]]                 |
| Detect recurring payments                  | [[docs/features/plannedTransactions\|Recurring Detection]]  | [[docs/diagrams/recurring-detection-flow.puml\|Recurring Detection Flow]]  |

## Release & Deployment Tasks

| I want to...                   | Start here                                                             | Also check                                                        |
| ------------------------------ | ---------------------------------------------------------------------- | ----------------------------------------------------------------- |
| Release a new version          | [[docs/guides/cicd-pipelines#Release workflow\|Release Workflow]]      | [[docs/guides/deployment\|Deployment Guide]]                      |
| Check why a release is blocked | `CI Complete` on the tagged `main` commit                              | [[docs/adr/221-proportional-ci\|ADR-221]]                         |
| Understand updates             | [[docs/features/application-updates\|Application Updates]]             | [[docs/adr/287-archive-the-javascript-code\|ADR-287]]             |
| Fix a failed CI job            | [[docs/guides/cicd-pipelines#Pull-request and push CI\|CI job layout]] | [[docs/troubleshooting\|Troubleshooting]]                         |

## Archive Tasks

| I want to...                         | Start here                                                                                   |
| ------------------------------------ | -------------------------------------------------------------------------------------------- |
| Read or run the archived app         | [[docs/adr/287-archive-the-javascript-code#Bringing it back\|ADR-287: Bringing it back]]     |
| Find what only the archive can do    | [[docs/adr/287-archive-the-javascript-code\|ADR-287]]                                        |

## KB Tasks

| I want to...                    | Start here                                           | Also check                                           |
| ------------------------------- | ---------------------------------------------------- | ---------------------------------------------------- |
| Update docs after a code change | [[docs/guides/kb-maintenance\|KB Maintenance Guide]] | [[docs/guides/ai-agent-kb-usage\|AI Agent KB Usage]] |
| Find docs by tag                | [[docs/tag-taxonomy\|Tag Taxonomy]]                  | [[docs/glossary\|Glossary]]                          |

## Related

- [[docs/getting-started\|Getting Started MOC]] - Entry point for new developers
- [[docs/index\|Knowledge Base Home]] - Main entry point
- [[docs/reference/scripts\|Scripts Reference]] - All available commands

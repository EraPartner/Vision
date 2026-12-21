---
title: "ADR-281: Retain superseded statement readings"
type: adr
status: accepted
date: 2026-12-20
tags: [adr, sqlite, accounts, reconciliation]
description: Keep previous statement readings by account and currency when the current reading changes.
related_code: ["db/migrations/0005_account_statement_history.sql", "apps/native/Sources/VisionBackend/Services/BackendAccountsService.swift"]
---

# ADR-281 · Retain superseded statement readings

## Context

Reconciliation replaces a current balance and statement date. A person reviewing the difference needs to see prior readings for the same currency, including corrections for the same date.

## Decision

Migration 0005 adds an indexed history table to the shared SQLite database described in [[docs/adr/263-sqlite-replaces-postgresql]]. An update trigger copies the old amount and date when either changes. The current row remains authoritative. Writes and their history commit or roll back together. Readers order by replacement sequence because a later correction can have an earlier statement date. Native reconciliation shows up to 20 replacements for the selected currency.

## Consequences

Both native and Node writers use the same trigger. The upgrade creates an empty archive. It cannot reconstruct values overwritten before the upgrade. Deleting the parent statement removes its history. Each changed reading adds a row and an index entry. Backups now contain this additional financial history.

The down migration removes the trigger and archive, including all previous readings, while preserving the current statement. Back up before downgrading. Older native builds refuse the newer ledger. The frozen TypeScript fixtures remain at version 4, with a separate native upgrade and rollback test from that version.

See [[docs/reference/data-model]] and [[docs/guides/migrations]].

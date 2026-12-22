---
title: "ADR-284: Monthly plans keep their day of the month"
type: adr
status: accepted
date: 2026-12-22
tags: [adr, sqlite, planned-payments, recurrence]
description: Store the day a monthly plan belongs on, so it returns to the 31st after February.
related_code: ["db/migrations/0006_planned_recurrence_day.sql", "apps/native/Sources/VisionBackend/Time/Recurrence.swift", "apps/native/Sources/VisionBackend/Areas/Planned.swift"]
---

# ADR-284 · Monthly plans keep their day of the month

## Status

Accepted. Swift app only. Replaces the "sticky month-end clamp" described in
[[docs/features/plannedTransactions]] since 2026-06-11.

## Context

Executing a monthly plan moved it from January 31 to February 28 and then to March 28, because only
the shortened date was stored. A bill due on the last days of the month stayed on the 28th for good.
The earlier decision kept that behaviour because there was no column for the original day.

## Decision

Migration 0006 adds the nullable `planned_transactions.recurrence_day` (29, 30 or 31). The Swift app
writes it only when executing a plan shortens its date, and clears it when a later date is no longer
shortened or when the user changes the date or the pattern. A month step lands on that day, or on the
last day of a shorter month. The forecast, the totals, reports and the AI tools use the same rule.

The stored day counts only while the plan's date is that day shortened to the end of its month. Any
other value is stale, for example after another writer moved the date, and is ignored.

The user needs no new control. The date shown is still the next due date.

## Consequences

Plans that had already moved to the 28th before the upgrade stay there, because their original day
was never stored. Setting the date once to the 29th, 30th or 31st fixes such a plan.

The deprecated TypeScript backend keeps the old rule and leaves the column alone. Five recorded
answers in `apps/native/parity/plans/planned.jsonl` carry a `swift_divergence` note.

Migration plan: the runner writes a verified copy of the database before it applies 0006. The
statement adds one nullable column and rewrites no rows. The down migration drops the column, which
loses only the remembered days. Older builds refuse the newer ledger, so roll back before a downgrade.

See [[docs/reference/data-model]] and [[docs/guides/migrations]].

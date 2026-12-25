---
title: "ADR-288: Merged and closed accounts keep their past"
type: adr
status: accepted
date: 2026-12-23
tags: [adr, sqlite, accounts, import, net-worth]
description: Store the import labels of merged and renamed accounts, and stop using in_net_worth as the mark of a closed account.
related_code: ["db/migrations/0007_account_import_labels.sql", "apps/native/Sources/VisionBackend/Areas/AccountImportLabels.swift", "apps/native/Sources/VisionBackend/Areas/Accounts.swift", "apps/native/Sources/VisionBackend/Areas/NetWorthSeries.swift"]
---

# ADR-288 · Merged and closed accounts keep their past

## Status

Accepted. Swift app only. Amends [[docs/adr/088-account-entity]] (the merge) and
[[docs/adr/093-net-worth-sum-of-accounts]] (which accounts the history counts).

## Context

Two account operations threw away something a later step needed.

- **Merge.** A bank file names its account by a label, and an import finds the account by
  `accounts.name`. Merging deleted the source with its name, so the next file created the merged
  account again with only the new rows, and both balances counted in net worth. A broker file without
  account numbers is fingerprinted with `accounts.import_identity`. The merge lost that too, so an
  overlapping file booked its deposits, withdrawals and fees a second time.
- **Close.** Closing wrote `in_net_worth = 0`. The net worth history reads that flag for every day,
  so the closed account disappeared from its own past and the month showed a gain that never
  happened. Reopening could not restore the flag.

## Decision

Migration 0007 adds `account_import_labels`: a label, its kind (`bank_label` or `import_identity`)
and the account it now belongs to. One label belongs to one account, compared the way account names
are (`lower(btrim())`). Deleting the account deletes its labels.

- A merge stores the name and the import identity of every source on the survivor and moves the
  labels the sources already had. A rename stores the old name.
- A bank import looks for an account with the label as its name, then for a stored label, and creates
  an account only when both miss. The import review uses the same rule for its "new account" badge.
- A broker row without its own account number that the ledger already holds under a merged identity
  keeps that fingerprint, so the commit settles it as a duplicate.

`in_net_worth` now records only the user's choice. Closing leaves it alone. `is_active` takes a closed
account out of every current figure, and the history counts the account for the days before
`closed_at`. Reopening clears `closed_at`, which brings the account back as it was.

The same migration sets `in_net_worth` back to 1 for accounts closed before it, because the old close
always overwrote the flag.

## Consequences

An account that was excluded from net worth by hand and then closed before the upgrade counts in the
history again, because nothing recorded the difference. Switching off "Include in net worth" in its
Edit sheet removes it.

A closed account can no longer count in the current net worth. The old API allowed that with
`in_net_worth: true` beside `is_active: false`.

Accounts merged before the upgrade stay unknown to their files. The next import creates them once
more, and merging them again stores the label.

The deprecated TypeScript backend reads only `in_net_worth` for its totals, so an Electron database
that applies this migration counts the preserved balance of a closed account again.

Migration plan: the runner writes a verified copy of the database before it applies 0007. The
statements add an empty table with two indexes and update the closed accounts. The down migration
drops the table and writes `in_net_worth = 0` for closed accounts. Older builds refuse the newer
ledger, so roll back before a downgrade.

See [[docs/reference/data-model]] and [[docs/guides/migrations]].

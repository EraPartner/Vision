# TODO

Open work on Vision is planned in the owner's vault notes, under `projects/vision`. On
2026-12-27 the list is `projects/vision/queries/2026-12-26-open-follow-ups.md`; a newer note may
replace it. The vault is private and not part of this repository.

This file queues only findings recorded in the repository itself, so an empty list below does not
mean that nothing is open. Completed findings and earlier planning remain in Git history and the
relevant project docs.

## Queue contract

- `- [ ]` means open. Revalidate the current code before implementing it.
- Remove completed findings after implementation and required checks; this file is not an archive.
- Record user-waived optional checks in the delivery record without describing them as passed.
- Put evidence or a blocker on an indented `Tracking:` line. Do not put history in the title.
- Every finding has one owner-sized outcome.
- `🔎 verified-present YYYY-MM-DD` means the issue was reproduced on that date.
- `🔎 partial YYYY-MM-DD` means only the stated remainder is open.
- `🔎 decision-needed YYYY-MM-DD` means implementation waits for a product or data decision.
- `🔎 runtime-unverified YYYY-MM-DD` means source work is complete but a live environment check is
  still required.
- `🔎 needs-GitHub-check YYYY-MM-DD` means the current platform state must be read from GitHub.

## Findings

No finding is queued here now. See the vault notes for open work.

The October codebase audit, walkthrough remediation and selective test cleanup implementation
are delivered under the user's explicit waiver of further optional verification. Implementation
results and unexecuted acceptance checks are preserved in
[the implementation delivery ledger](docs/testing/codebase-audit-delivery.md). The original native
audit warning's cause was never confirmed; the audit-history feature that raised it was removed on 2026-10-20
([ADR-231](docs/adr/231-remove-audit-history.md)). No unexecuted live check is recorded as passed.

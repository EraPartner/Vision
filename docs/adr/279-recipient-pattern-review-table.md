---
title: "ADR-279: Recipient pattern review flags in a side table"
type: adr
status: accepted
date: 2026-12-09
tags: [adr, architecture, swift, native-app, de-website, regex, migration, recipients, adr-277]
description: "Accepted on 2026-12-09. Executes ADR-277 phase 6 and amends its decision 3. The one-time stored-pattern review records its needs_review flag in a new recipient_pattern_reviews table (migration 0004), not in a recipient_match_patterns column: updating a pattern row fires its updated_at trigger, which would mark every pattern as edited on the first launch and change the recorded parity corpus. The probe set is the raw names each pattern assigned in past imports. The JavaScript-dialect pattern reader, the JSON error codec and the date-validity codec replace the last JavaScriptCore uses."
aliases: [adr-279, recipient pattern review, needs_review, phase 6 migration]
related_code:
  [
    "db/migrations/0004_recipient_pattern_reviews.sql",
    "apps/native/Sources/VisionBackend/Areas/RecipientPatternRegex.swift",
    "apps/native/Sources/VisionBackend/Areas/RecipientPatternReview.swift",
    "apps/native/Sources/VisionBackend/HTTP/WireJSON.swift",
    "apps/native/Sources/VisionBackend/HTTP/WireDate.swift",
    "apps/native/Sources/VisionNativeUI/RecipientsView.swift",
  ]
---

# ADR-279: Recipient pattern review flags in a side table

## Status

Accepted on 2026-12-09 by the owner, who chose the side table over a column. It executes
[[docs/adr/277-swift-native-engines-and-vocabulary|ADR-277]] phase 6 and amends one detail of
its decision 3: the flag's storage. ADR-277 stays accepted otherwise.

## Date

2026-12-09

## Context

ADR-277 decision 3 asks for a one-time check at database start. Every stored recipient match
pattern is compiled under Swift `Regex` and matched against a probe set; one that fails is
"marked `needs_review` (a new column)" and shown in the rule builder.

`recipient_match_patterns` has an `AFTER UPDATE` trigger that sets `updated_at = now()`. Writing
the flag into a column of that table would therefore change every pattern's `updated_at` on the
first launch. The rule builder would then show every rule as just edited. The recipients parity
corpora, which compare seeded `updated_at` values byte for byte, would also fail. Skipping the
trigger would mean replacing it, a destructive DDL statement under the migration rules.

ADR-277 also left two points open:

- what the probe set is;
- how JavaScriptCore's recorded messages survive the engine change: regex `SyntaxError` text and
  `JSON Parse error` text, both part of the frozen corpus.

## Decision

1. **The flag lives in `recipient_pattern_reviews`** (migration 0004).
   - Columns: `pattern_id` (primary key, references the pattern, `ON DELETE CASCADE`),
     `needs_review`, and `checked_at`.
   - A pattern without a row is unchecked. Recording a check never touches the pattern row.
   - The rollback drops the table.
2. **The probe set is the evidence the old engine left.** These are the
   `import_staging_rows.recipient_raw` values whose `matched_pattern_id` is the pattern: names
   JavaScriptCore matched. Each is trimmed and upper-cased as the import matches it.
   - A pattern is flagged when it does not compile, or when it misses any of those names.
   - Without past imports, only compilation is checked.
   - Creating a pattern, or editing its text, kind or case flag, records 0.
3. **The API adds an optional field.** `needs_review: true` appears on a flagged pattern in
   `GET /api/recipients/:id/patterns` and is absent otherwise. The change is additive and not
   breaking, and the recorded corpus bytes are unchanged. The rule builder shows a "Needs review"
   badge.
4. **Named codecs replace the engine shells**, as allowed by ADR-277 decision 5.
   - `RecipientPatternRegex` reads the JavaScript dialect itself: non-Unicode mode with the Annex
     B grammar.
     - It reports Bun's `Invalid regular expression: …` messages.
     - It rewrites the source into Swift `Regex` with JavaScript's meanings for `.`, `\d`, `\w`,
       `\s`, `^`, `$` and word boundaries.
     - Matching is by Unicode scalar.
     - Lookbehind is valid JavaScript but Swift's engine does not run it. Such a pattern fails
       with `Invalid regular expression: not supported by the regex engine`, and the review flags
       it.
   - `WireJSON` names a malformed JSON text's first error as JavaScriptCore's JSON parser did.
   - `WireDate` decides `new Date(value)` validity.
   - A `javascript-engine` lint rule now forbids `import JavaScriptCore` and `JSContext` in the
     native sources.

## Consequences

- The native app links no JavaScript engine.
- Users see a review badge only where matching may really have changed: a compile failure, or a
  recorded name the pattern no longer matches. No pattern text is rewritten.
- Known residual differences: matching by UTF-16 code unit on astral characters, lone surrogates,
  and backreferences to a group that did not participate. A pattern that assigned names in a past
  import is protected by the probe. One that never matched anything is checked for compilation
  only.
- The legacy date fallback accepts month-name and slash dates with an optional time and zone. It
  is narrower than JavaScriptCore's full legacy parser. The corpus cases pass.
- The TypeScript backend applies the same migration and ignores the table.

## Related

- [[docs/adr/277-swift-native-engines-and-vocabulary|ADR-277]]
- [[docs/reference/data-model|Data model]] (`recipient_pattern_reviews`)
- [[docs/api/recipients|Recipients API]]
- [[docs/architecture/native-app|Native app architecture]]
- [[docs/adr/index|All ADRs]]

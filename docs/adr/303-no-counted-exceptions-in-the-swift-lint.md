---
title: "ADR-303: No counted exceptions in the Swift lint"
type: adr
status: accepted
date: 2026-12-27
tags: [adr, swift, lint, testing, conventions]
description: "Accepted 2026-12-27. The ten counted rules of the Swift lint went from 2,577 hits to none and are strict now. A compared word is an enum case, a task that nobody keeps is started by EventTask, a text chosen by a value names its NativeTextFamily, and every exception has its reason beside it."
aliases: [adr-303, lint counts at zero]
related_code:
  [
    "apps/native/lint-baseline.txt",
    "apps/native/Tools/Sources/VisionNativeTools/Lint/LintRules.swift",
    "apps/native/Tools/Sources/VisionNativeTools/Lint/SwitchDefaults.swift",
    "apps/native/Tools/Sources/VisionNativeTools/Lint/WordLiterals.swift",
    "apps/native/Sources/VisionNativeCore/Shell/EventTask.swift",
    "apps/native/Sources/VisionNativeCore/Localization/NativeTextFamily.swift",
    "apps/native/Tests/VisionNativeTestSupport/Waiting.swift",
  ]
---

# ADR-303 · No counted exceptions in the Swift lint

## Status

Accepted. Swift app only. Extends [[docs/adr/290-keeping-the-swift-code-rules|ADR-290]].

## Date

2026-12-27

## Context

ADR-274 and ADR-290 gave the lint ten rules that count their hits. The count could only go down, but
nothing made it go down, and a counted hit does not say whether it is a mistake or is meant. The
baseline held 2,577 of them: 664 public types that do not state whether they are `Sendable`, 648
compared words, 620 tasks, 359 `default:` clauses, 231 raw text keys, 46 waits in tests, 5 locks and 4
`AnyView`.

A part of them was no mistake at all. The compiler demands a `default:` in a switch over text or
numbers. A parser compares characters, and `"/"` has no better name. A task that is stored or awaited
is the opposite of one that is forgotten.

## Decision

1. **The ten rules are strict and the baseline is empty.** A hit is fixed or has a
   `// lint:allow <rule> <reason>`. The baseline mechanism stays for a new rule with too many hits to
   fix at once.
2. **The rules count what they are about.**
   - `switch-default` leaves out a switch over an open set of values (`SwitchDefaults`): text,
     numbers, ranges, types and constants.
   - `string-literal-compare` leaves out a literal of one character (`WordLiterals`).
   - `fire-and-forget-task` leaves out a task that is stored, passed on, returned or awaited. `_ = Task`
     is still a hit.
3. **A task that an event starts is written `EventTask.start { … }`.** A click or a notification has no
   caller that could wait for it. `EventTask` runs the work on the main actor to its end, as the
   `Task { … }` in its place did, and holds the one reason. Work that has to stop with its owner keeps its
   handle or uses `.task`.
4. **A text that a value chooses names its family.** `strings.t(.portfolioAssetClass, of: value)` takes
   the key `portfolio.assetClass.<value>` from `NativeTextFamily`. A test checks that both languages have
   the same texts for each family. A search for unused texts can read the families.
5. **A test waits with `becomesTrue`**, or `polled` when it needs the value. A fixed wait stays only where the
   test checks that something does not happen, or where a stand-in has to take time, with that reason.

## Consequences

- A new hit fails the lint at once, with its file and line.
- A stored or received word gets its enum or constant at the edge, so a misspelled one does not compile.
  Texts that come from outside (a provider's status, a column of a file) keep a reason where they are compared.
- An enum used as text needs `.rawValue`. The recorded forecasts found one place where the case name went
  into a seed instead of the stored word.
- `EventTask` does not make a lost task better. It says that nobody waits on purpose, and shows all such
  places in one search.

## Rejected alternatives

- **Leave the hits in the baseline.** It gives no reason per place and hides a new mistake behind an old
  one that was fixed.
- **A reason beside each task.** About 450 comments would say the same.
- **Remove the baseline mechanism.** ADR-290 turns a mistake found twice into a rule, and such a rule may
  start with many hits.

## Related

- [[docs/adr/274-swift-language-safety|ADR-274]] (compiler settings and the first counted rules)
- [[docs/adr/290-keeping-the-swift-code-rules|ADR-290]] (the lint reads all Swift code)
- [[docs/architecture/native-app|Vision Native App Architecture]]

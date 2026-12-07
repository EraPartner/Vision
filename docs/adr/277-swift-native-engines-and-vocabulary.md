---
title: "ADR-277: Swift-native engines and vocabulary — no JavaScript left in the native app"
type: adr
status: accepted
date: 2026-12-08
tags:
  [
    adr,
    architecture,
    swift,
    native-app,
    de-website,
    regex,
    parity,
    adr-275,
    adr-276,
  ]
description: "Accepted on 2026-12-08. After the de-website phases, every value engine in the native app is Swift-native in name and implementation: the decimal-arithmetic, number-rendering and calendar helpers drop their JavaScript names and ported-from doc comments (folded into phase 5's vocabulary sweep), and the one remaining JavaScript interpreter — the JavaScriptCore-backed regex engine for user-authored recipient patterns — is replaced by Swift Regex (phase 6), behind a one-time stored-pattern migration that re-compiles every saved pattern and flags behavior differences. The parity corpus stays the frozen golden wire contract, replayed through codecs with native names."
aliases: [adr-277, swift native engines, regex port, phase 6]
related_code:
  [
    "apps/native/Sources/VisionBackend/HTTP/JavaScriptRegExp.swift",
    "apps/native/Sources/VisionBackend/Numeric/",
    "apps/native/parity/",
    "apps/native/Sources/VisionBackend/HTTP/JSValue.swift",
  ]
---

# ADR-277: Swift-native engines and vocabulary — no JavaScript left in the native app

## Status

Accepted on 2026-12-08. It extends the de-website refactor of
[[docs/adr/275-de-website-the-native-app|ADR-275]] and the native value primitives of
[[docs/adr/276-native-value-primitives|ADR-276]]: phase 5 folds the JS-named-but-Swift-cored
helpers into its vocabulary sweep, and phase 6 replaces the last JavaScript engine with
Swift's own. Nothing in either ADR's contract stance changes: `openapi.yaml` and the parity
corpus stay the external contract; the user explicitly wants only Swift-native features and
patterns in the app.

## Date

2026-12-08

## Context

After ADR-276's phase 2, what remains of "JavaScript" in the native app is of three kinds:

- **Swift-cored, JS-named helpers.** `DecimalJS` (a Swift BigInt implementation of decimal
  semantics), `JavaScriptNumber` (`toFixed`/`toPrecision` text), `JavaScriptWhitespace`,
  `JavaScriptInteger`, `JavaScriptCase`, `CalendarDays`'s `Date.UTC` codec. The *name* and the
  doc comments' "ported from" framing are the only JavaScript in them.
- **One real JavaScript runtime.** `JavaScriptRegExp` shells into `JavaScriptCore` to compile,
  ReDoS-check and match *user-authored* recipient match patterns (the rule builder, the
  preview, and the import's `applyPatterns`), because the stored patterns were authored
  against Bun's JavaScriptCore semantics.
- **The parity corpus.** Recorded Bun bytes: JSON key order, 400 message text, epoch-ms
  encodings. The JS-compatibility codecs exist to replay it.

The owner wants no JavaScript anywhere in the native app — only Swift-native features and
Swift patterns.

## Decision

1. **Phase 5 (vocabulary) also renames the JS-cored helpers.** `DecimalJS` and its money
   layer, `JavaScriptNumber`, `JavaScriptWhitespace`, `JavaScriptInteger`, `JavaScriptCase`
   get native names (for example `ExactDecimal`, `NumberText`) and behavior-first doc
   comments, in the same change that sweeps the remaining web vocabulary out of code and
   docs. Pure renames: no arithmetic, formatting or comparison behavior changes, and the
   parity corpus keeps passing unchanged.
2. **Phase 6 ports the regex engine to Swift `Regex`.** `JavaScriptRegExp`
   (JavaScriptCore) is deleted. Stored recipient patterns compile under Swift `Regex` with
   the case-insensitivity flag mapped to the Swift option; the rule builder, the preview and
   the import matcher use it. `JavaScriptCore` leaves the linked frameworks.
3. **A one-time stored-pattern migration guards the port.** At database start, every stored
   `recipient_match_patterns` row is re-compiled under the Swift engine and matched against
   a probe set of the recipient names it rules; a pattern that fails to compile, or whose
   probe matches differ, is marked `needs_review` (a new column) and surfaced in the rule
   builder, so no user silently loses a rule. The migration never rewrites the pattern text.
4. **The corpus stays, under native names.** The JS-shaped codecs that serve the corpus
   (wire JSON bytes, validation message text, epoch-millisecond encodings) are renamed to
   describe the contract they serve (the wire codec, the recorded-message codec), not the
   engine they were ported from. The corpus itself is frozen as the Vision 2.x wire contract;
   changing any recorded byte is a contract decision in its own ADR, never a cleanup.
5. **Foundation-only going forward.** New code uses Swift-native features and patterns only:
   `Regex` literals and `RegexBuilder`, `Codable`, typed errors; no engine shells, no
   JS-semantics re-implementations outside the named codecs.

## Consequences

- After phase 6, the app links no JavaScript engine and contains no JavaScript source; every
  remaining "JS-shaped" behavior is a named codec serving a recorded or stored contract.
- Users with patterns whose semantics differ between JavaScriptCore and Swift Regex get an
  explicit review prompt instead of a silent behavior change; most literal/glob rules are
  unaffected (they are escaped and matched as text or SQL AREs already).
- The corpus replay remains the regression net for all five earlier phases; the renames are
  mechanical and the port is guarded by the probe migration plus the corpus tests.
- Risk accepted: a pattern authored with JS-only regex features (e.g. `$` before a trailing
  newline difference, lookbehind edge cases) may need a manual edit; the migration surfaces
  exactly those rows.

## Related

- [[docs/adr/275-de-website-the-native-app|ADR-275: De-website the native app]]
- [[docs/adr/276-native-value-primitives|ADR-276: Native value primitives]]
- [[docs/adr/272-swift-app-drops-bun|ADR-272: The Swift app drops Bun]]
- [[docs/adr/index|All ADRs]]

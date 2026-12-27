---
title: "ADR-305: Backend messages in the language of the app"
type: adr
status: accepted
date: 2026-12-27
tags: [adr, swift, i18n, dutch, errors, backend]
description: "Accepted 2026-12-27. The code keeps its messages in English and the Dutch app translates them where they are shown, from authored.nl.json. A test requires a Dutch text for every message. Supersedes the rejected alternative of ADR-298 that left them in English."
aliases: [adr-305, authored texts, Dutch backend messages]
related_code:
  [
    "apps/native/Sources/VisionNativeCore/Localization/AuthoredTexts.swift",
    "apps/native/Sources/VisionNativeUI/Resources/Strings/authored.nl.json",
    "apps/native/Sources/VisionNativeUI/CatalogStrings.swift",
    "apps/native/Sources/VisionNativeCore/API/DomainError.swift",
    "apps/native/Tests/VisionNativeCoreTests/AuthoredTextsTests.swift",
  ]
---

# ADR-305 · Backend messages in the language of the app

## Status

Accepted. Swift app only. Extends [[docs/adr/298-one-error-for-the-screens|ADR-298]] and supersedes its
consequence that backend texts stay English in a Dutch interface.

## Date

2026-12-27

## Context

The screens have every text in English and Dutch. The messages that the backend, the backup code and
the imports write were English only, about a thousand of them. A Dutch user read "Account not found"
between Dutch labels.

Many of these messages also have a second use. They are stored with an import row, an analysis or a
chat message, they go to the log, the parity tests compare them, and some code reads them.

## Decision

1. **A message stays English in the code, in the database and in the log.** It is translated at the
   moment it is shown. A stored message follows the language when the user changes it.
2. **`authored.nl.json` holds the Dutch text of each message.** The key is the message itself, with
   `{name}` where the code fills in a value. `AuthoredTexts` finds the exact message first, then the
   pattern with the most fixed text. `{field}` stands for one word, `{reason}` for another message, which
   is translated too. A message without a Dutch text is shown in English.
3. **An error translates itself.** `errorDescription` of the app's error types goes through
   `AuthoredTexts.shown`. A view that shows a stored message calls `strings.authored(_:)`.
4. **Text of the user is never passed through it**, because it could look like a message.
5. **A test keeps it complete.** `AuthoredTextsTests` reads the messages from the source and fails when one
   has no Dutch text. A message that no user can see is listed there with the reason.

## Consequences

- A new backend message needs one line in `authored.nl.json`. A changed message needs its key changed.
- The test finds messages in the calls it knows: the errors, the lists of issues and the backup and
  analysis failures. A message built in another way can be missed and then shows in English.
- These stay English: what an AI tool answers to the model, details from SQLite or an XML parser, the
  column names of the tax CSV file and sector names that are stored as data.

## Rejected alternatives

- **A code per message, translated by key.** This is safer to rename, but changes about a thousand
  calls and every place that stores or compares a message.
- **Writing the message in the chosen language.** Stored messages would keep the language of the day they
  were written, and comparisons would depend on a setting.

## References

- [[docs/adr/298-one-error-for-the-screens|ADR-298]]
- [[docs/adr/182-ui-copy-plain-words|ADR-182]]
- [[docs/i18n/index|Localization]]

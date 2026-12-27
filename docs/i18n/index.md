---
title: Localization Documentation Index
type: i18n-index
status: active
date: 2026-12-27
updated: 2026-12-27
tags: [i18n, index, localization, translations, phase-6, phase-f, admin, observability, splits, settlement, chart-aria, screen-reader, accessibility, aria-label, plural, tc, intl-plural-rules, validate-locales, source-key-usage]
description: Internationalization system including supported languages, translation workflow, and usage patterns. Phase 6 adds 32 export keys for PDF report export dialog. Phase F adds 60 admin observability keys. 2026-05-29 adds 16 chart.aria.* keys (localized chart screen-reader summaries) and 21 aria.* keys (localized icon-button aria-labels). June 2026 adds plural-aware tc(key, count, vars?) using Intl.PluralRules. 2026-06-26 — validate-locales now scans frontend source for key-existence, dropped-vars, and value-shape errors; i18n bug fixes close 10 missing keys and placeholder mismatches.
aliases: [i18n, localization, translations, languages]
related_code: ["apps/native/Sources/VisionNativeUI/Resources/Strings/", "apps/native/Sources/VisionNativeCore/Localization/Generated/NativeTextKey.swift", "apps/native/VisionNative/en.lproj/", "apps/native/VisionNative/nl.lproj/"]
---

# Localization Documentation

> [!abstract] Overview
> Vision is in English and Dutch. Every string exists in both languages.

## Where strings live

| File | Holds |
| --- | --- |
| `apps/native/Sources/VisionNativeUI/Resources/Strings/en.json`, `nl.json` | Every string the screens and menus use |
| `authored.nl.json` in the same folder | The Dutch text of each message that the code writes in English ([[docs/adr/305-backend-messages-in-the-language-of-the-app\|ADR-305]]) |
| `apps/native/Sources/VisionNativeCore/Localization/Generated/NativeTextKey.swift` | One case per key. Maintained by hand, despite the folder name ([[docs/adr/280-swift-app-free-of-javascript\|ADR-280]]) |
| `apps/native/VisionNative/en.lproj/`, `nl.lproj/` | Texts that macOS reads itself: Shortcuts, Services and Info.plist |

## Add or change a string

1. Add the key to both language files, with a real Dutch translation.
2. Add its case to `NativeTextKey.swift`.
3. Run `swift test --package-path apps/native --filter CatalogStringsTests`. It requires the same keys
   in both languages, and every key that the code uses.

## Add or change a backend message

Write the message in English in the code and add a line to `authored.nl.json` with the same text as key.
Put `{name}` where the code fills in a value, `{field}` for a field name and `{reason}` for another message.
`swift test --package-path apps/native --filter AuthoredTextsTests` names each message without a Dutch text.
A view that shows a stored message calls `strings.authored(_:)`.

Terms, capitalization and tone are in
[[docs/i18n/translations#Product terminology and capitalization|Translations: product terminology]] and
the [[docs/glossary|Glossary]].

The locale generator, `sync-nl` and `validate-locales` are archived with the web app
([[docs/adr/287-archive-the-javascript-code|ADR-287]]).

## Related

- [[docs/i18n/translations|Translations & i18n]]: terminology, and the history of the web app's keys
- [[docs/architecture/native-app#Theme and strings|Theme and strings in the Swift app]]

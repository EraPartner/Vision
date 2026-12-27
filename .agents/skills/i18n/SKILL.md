---
name: i18n
description: Add or change Vision user-facing strings and English or Dutch content. Use for translation keys, string tables, Dutch translation, or any change under Resources/Strings/ or an .lproj folder.
---

# Vision localization

The app's strings are in `apps/native/Sources/VisionNativeUI/Resources/Strings/en.json` and
`nl.json`. Each key also has a case in
`apps/native/Sources/VisionNativeCore/Localization/Generated/NativeTextKey.swift`; despite the
folder name, that file is maintained by hand (ADR-280). Menu labels use the same keys. Texts that macOS
reads itself (Shortcuts, Services, Info.plist) are in `apps/native/VisionNative/en.lproj` and `nl.lproj`.

For a new string:

1. Add the key to both language files, with a real Dutch translation.
2. Add its case to `NativeTextKey.swift`.
3. Run the string tests:

```bash
swift test --package-path apps/native --filter CatalogStringsTests
```

A failure is a broken build: the languages must hold the same keys.

Use the terms and capitalization rules in `docs/glossary.md` and `docs/i18n/translations.md`.
English buttons, dialog titles, and action labels use sentence case.

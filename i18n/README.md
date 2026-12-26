# Menu labels

`source/en.json` and `source/nl.json` hold the labels of the app's menu bar and dock menu. A build
phase in `apps/native/project.yml` copies both files into the app. They still hold every string of
the archived web app; the Swift screens read `apps/native/Sources/VisionNativeUI/Resources/Strings/`
instead.

Keep the keys of both files equal. See `docs/i18n/index.md`.

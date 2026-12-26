---
title: Application Updates
type: feature
status: active
date: 2026-12-23
tags: [feature, updates, swift, native-runtime, backup, release]
description: How the Swift app finds a new version, backs up before it is installed, and migrates its data.
aliases: [update system, application updater]
related_code: ["apps/native/Sources/VisionNativeCore/Shell/NativeUpdates.swift", ".github/workflows/release.yml"]
---

# Application Updates

The app finds new versions but does not install them. The Electron app could replace itself; that
updater is archived ([[docs/adr/287-archive-the-javascript-code|ADR-287]]).

## Finding a new version

`NativeUpdates.swift` asks GitHub for the latest release every five minutes while the window is active
and someone uses the Mac. When it is newer than the app's own version, the Settings button in the
sidebar shows a dot. **Settings → About** shows the version, its date, a short summary of the release
notes and a link. The Demo never asks GitHub.

## Installing it

**Install update** writes a backup to `<userData>/pre-update-backups` and opens the release page. The
user downloads the new version and replaces the app. The data folder stays in place.

On its next launch the app applies pending migrations. If the database holds data, it first writes a
`VACUUM INTO` copy to `<userData>/database/pre-migration-backups/` and keeps the newest three. If the
copy fails, nothing is migrated and the app does not start (`PRE_MIGRATION_BACKUP_FAILED`,
[[docs/adr/263-sqlite-replaces-postgresql|ADR-263]]).

Going back to an older version does not downgrade the database, and an older version refuses a
database with migrations it does not know. Restore a backup in that case.

## The installed Electron app

Electron Vision looks for an asset named `Vision-*-arm64-mac.zip` in the latest release and replaces
itself with it. The Swift app has another name and data folder, so its assets are named
`Vision-Native-<version>-arm64.dmg` and `.zip`. Electron Vision then reports the new version and offers
the release page. Users move with a backup, as the release README describes.

## Trust

GitHub's protected release process is the trusted publisher
([[docs/adr/168-github-release-trust-boundary|ADR-168]]). Each asset has a SHA-256 file, and the DMG
and ZIP have a GitHub attestation. The app is signed ad-hoc and not notarized.

## Related

- [[docs/features/backup-coverage-audit|Backup Coverage Audit]]
- [[docs/guides/cicd-pipelines|CI/CD Pipelines]]
- [[docs/guides/native-macos-runtime|Native macOS Runtime Guide]]
- [[docs/architecture/native-app|Vision Native App Architecture]]

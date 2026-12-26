---
title: Deployment Guide
type: guide
status: active
date: 2026-12-23
tags: [guide, deployment, production, native-runtime, sqlite, swift, security, packaging]
description: How the Swift app is built for release, installed and operated on a Mac.
aliases: [deployment-guide, production-deploy]
related_code: ["install-native.sh", ".github/workflows/release.yml", "packaging/release/README.md"]
---

# Deployment Guide

Vision runs as one macOS app. There is no server, container or browser deployment: the backend is
part of the app's process and listens on no port ([[docs/adr/272-swift-app-drops-bun|ADR-272]]).

## Install on a Mac

| From            | How                                                                                                           |
| --------------- | ------------------------------------------------------------------------------------------------------------- |
| Source          | `VISION_NATIVE_VARIANT=standard ./install-native.sh`; see [[docs/guides/setup\|Setup Guide]]                 |
| A release       | Follow the `README.md` of the release (`packaging/release/README.md`). No release of the Swift app exists yet |

The Electron releases up to v2.1.0 stay on GitHub and get no more fixes ([[docs/adr/287-archive-the-javascript-code|ADR-287]]).

## Release build

`install-native.sh --package <dir>` stages the payload, builds the Release configuration, signs it
ad-hoc and writes a DMG and a ZIP. The payload holds the migrations, the Apple Foundation Models
helper and a manifest with their hashes, which the app verifies at launch.
`.github/workflows/release.yml` runs the same command; see
[[docs/guides/cicd-pipelines#Release workflow|Release workflow]].

## Backup and restore

The app writes `.visionbak` bundles with a verified SQLite copy, the attachments and the interface
settings. Restore validates and stages a bundle before it replaces the active database. See
[[docs/features/backup-coverage-audit|Backup Coverage Audit]].

Do not copy the database file while the app runs: recent writes may still be in the `-wal` file.

## Updates

See [[docs/features/application-updates|Application Updates]]. Before the app applies migrations to a
database that holds data, it writes a copy to `database/pre-migration-backups/`, and it does not start
when that copy fails.

## Related

- [[docs/guides/setup|Setup Guide]]
- [[docs/guides/native-macos-runtime|Native macOS Runtime Guide]]
- [[docs/guides/migrations|Database Migrations]]
- [[docs/reference/environment-variables|Environment Variables]]
- [[docs/security/data-protection|Data Protection]]

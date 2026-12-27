---
title: "ADR-306: Vision asks before automatic backups stay unencrypted"
type: adr
status: accepted
date: 2026-12-27
tags: [adr, privacy, security, backup, swift]
description: "Accepted 2026-12-27. Vision asks once what happens to automatic backups without a passphrase: encrypt them, keep them unencrypted, or make none. The iCloud Drive default writes no first unencrypted backup before the answer."
aliases: [adr-306, question about unencrypted backups]
related_code:
  [
    "apps/native/Sources/VisionNativeCore/Backup/BackupQuestionModel.swift",
    "apps/native/Sources/VisionNativeCore/Backup/BackupService.swift",
    "apps/native/Sources/VisionNativeUI/BackupQuestionView.swift",
    "apps/native/VisionNative/ShellController.swift",
  ]
---

# ADR-306 · Vision asks before automatic backups stay unencrypted

## Status

Accepted. Swift app only.

## Date

2026-12-27

## Context

With iCloud Drive on and no backup folder chosen, Vision backs up to iCloud Drive when it quits and
once a day. Without a passphrase those files are plain archives with the whole database. Nobody was
asked, and the backup step of the first start did not say it.

The other ways out were worse: turning the default off leaves people without a backup, and making a
passphrase up for them leaves them with backups they cannot open on another Mac.

## Decision

- **Vision asks once**, after the first start or at the next start of an existing setup: encrypt the
  automatic backups with a passphrase, keep them unencrypted, or make none. It asks only when the
  backup on quit or the daily backup is on, and neither the Keychain nor `VISION_BACKUP_PASSPHRASE`
  holds a passphrase.
- **The default folder waits.** While nobody chose the folder and this Mac has put no backup in it,
  automatic backups write nothing before the answer. A chosen folder, or one that already holds
  backups of this Mac, keeps getting them, so that nobody loses a backup by not answering.
- **"Decide later" holds until the next start.**
- **The answer stays on this Mac**, as `plainBackupChoiceMade` in `settings.json`, like the passphrase
  in its Keychain. A new Mac asks again. Removing the passphrase in Settings counts as the answer
  "unencrypted". Saving one clears the mark, so the question returns if the Keychain loses it.
- "None" stores the folder with both switches off, because an empty folder means the default.
- The Demo does not ask, and its made-up data is backed up as before.

## Consequences

Manual backups and the copy before an update do not ask. Backups made before the answer stay as they
are, also in iCloud Drive, until retention replaces them.

See [[docs/architecture/native-app]] and [[docs/features/settings]].

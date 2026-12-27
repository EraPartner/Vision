---
title: "ADR-299: A restore is one sequence"
type: adr
status: accepted
date: 2026-12-24
tags: [adr, swift, architecture, backup, restore, shell]
description: One coordinator in core runs a restore from the chosen file to the new screens. The window only pauses, resumes and replaces its screens, and the state flags between them are gone.
related_code: ["apps/native/Sources/VisionNativeCore/Shell/RestoreCoordinator.swift", "apps/native/Sources/VisionNativeCore/Shell/ShellLocalState.swift", "apps/native/Sources/VisionNativeCore/Backup/BackupService.swift", "apps/native/VisionNative/ShellController.swift"]
---

# ADR-299 · A restore is one sequence

## Status

Accepted. Swift app only. Extends
[[docs/adr/207-coordinated-native-recovery|ADR-207]] (the switch of the files itself, unchanged) and
[[docs/adr/286-one-path-through-the-native-backend|ADR-286]] (services of a replaced database refuse).

## Context

A restore ran through four owners that called each other back. The backup screen asked the window, the
window asked `BackupService`, which asked the window for a confirmation; the screen then handed the
restored settings back to the window, let the onboarding complete itself through another callback,
waited three seconds for its own message to be read, and asked the window to reload. Between those
calls the window kept the state in eleven fields: a fence with an owner, the generation that was
restored, the generation that still had to reload, a second settings session, an onboarding intent,
two rebuild tasks and two generation numbers. Twenty places checked some subset of them.

An architecture review on 2026-12-24 found by reading:

- The three seconds before the reload were a time in which the old screens showed the old data and
  accepted nothing.
- The user confirmed twice, first in the app's own dialog and then in a system alert. Cancel in the
  second one ended in "Couldn't restore the backup: Restore cancelled by user".
- A wrong passphrase first stopped every running chat and import, and only then opened the file.
- A failure while the restored settings were applied, or while the screens were rebuilt, was caught and
  not reported.
- An encrypted bundle that is damaged inside was reported as a wrong passphrase, because the message was
  matched by its text.
- The backup before an update did not take its turn: it could overlap another backup or a restore.

None of this could be tested, because the sequence only existed in the window.

## Decision

1. **`RestoreCoordinator` in core runs the whole restore as one async function.** Open and check the
   file; pause the screens; switch the data; apply the settings this Mac keeps outside the database;
   end the onboarding when the restore started there; replace the screens; show what happened on the
   new ones.
2. **The window implements four verbs** (`RestorableScreens`): pause, resume, replace, show. It knows
   nothing about the order.
3. **The screens pause as late as possible.** `BackupService.restore` calls `willReplace` after the file
   is open and fits this version, just before the data changes. A failure before that never reaches
   the screens.
4. **After the switch there is no way back, so nothing after it stops the sequence.** The new screens
   come in any case, and a setting that could not be written is a message on them.
5. **Each set of screens owns a `ShellLocalState`.** It is what they may read and write of this Mac's
   settings. Paused, it holds new writes; ended, it refuses. It replaces the generation numbers: a late
   callback of old screens holds an object that no longer does anything.
6. **A backup and a restore return typed results** (`BackupReceipt`, `RestoredBackup`) or throw
   `BackupFailure`, whose `reason` says whether to ask for the passphrase again.
7. **One confirmation**, in the app's own dialog, which now says that it cannot be undone. Return does
   not confirm it.

## Consequences

- `ShellController` has about 480 lines less. A reload and a restore use the same two functions, one that
  pauses the screens and one that replaces them.
- The sequence is tested with the real `BackupService`, real files and a recording window.
- Screens stay usable while a large encrypted backup is being opened. What the user changes in that time
  is replaced by the backup, as the dialog says.
- The app no longer checks that the path of a restore came from its file picker. That check guarded the
  Electron app against its own web page; here the path never leaves the process.

## Rejected alternatives

- **A state machine in the window.** It would name the states but keep the order spread over callbacks.
- **Relaunching the app after a restore.** Simple, but it closes the user's window, and a quit during the
  switch is what ADR-207 has to recover from.

## Related

- [[docs/adr/207-coordinated-native-recovery|ADR-207]] (recovery of an interrupted switch)
- [[docs/adr/286-one-path-through-the-native-backend|ADR-286]] (services of a replaced database)
- [[docs/adr/298-one-error-for-the-screens|ADR-298]] (errors)
- [[docs/architecture/native-app|Vision Native App Architecture]]

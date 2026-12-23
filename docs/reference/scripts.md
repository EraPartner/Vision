---
title: Scripts Reference
type: reference
date: 2026-12-27
tags: [reference, scripts, swift, testing, ci-cd, native-runtime]
description: The repository's commands: building, testing, linting and repository checks.
aliases: [scripts reference]
related_code: ["scripts/", "install-native.sh", "apps/native/Tools/Package.swift"]
---

# Scripts Reference

Run every command from the repository root. The Bun scripts of the earlier app are archived with it
([[docs/adr/287-archive-the-javascript-code|ADR-287]]).

## Build and install

| Command                                                     | Purpose                                                                    |
| ----------------------------------------------------------- | -------------------------------------------------------------------------- |
| `./install-native.sh`                                       | Build Vision Native Demo and install it to `/Applications`                 |
| `VISION_NATIVE_VARIANT=standard ./install-native.sh`        | Build and install Vision Native, the app for real data                     |
| `... ./install-native.sh --copy-real-data`                  | Standard variant: also copy the archived Electron app's data in            |
| `... ./install-native.sh --package <dir>`                   | Write the DMG and ZIP to `<dir>` instead of installing; the release build  |
| `./install-native.sh --debug`                               | Build the Debug configuration                                              |
| `xcodegen generate --spec apps/native/project.yml`          | Generate the Xcode project                                                 |

`VISION_NATIVE_SKIP_PAYLOAD=1` builds without the runtime payload.

## Test

| Command                                                                 | Purpose                                              |
| ----------------------------------------------------------------------- | ---------------------------------------------------- |
| `swift test --package-path apps/native`                                 | App, screen model and backend tests                  |
| `swift test --package-path apps/native --filter <name>`                 | One suite or test                                    |
| `swift test --package-path apps/native --sanitize=thread --skip VisionNativeUITests` | The ThreadSanitizer run of CI           |
| `swift test --package-path apps/native/Tools`                           | Developer tool tests                                 |
| `scripts/tests/run.sh`                                                  | Tests of the shell scripts below                     |

Backend tests build their own SQLite file from `db/migrations/` in a temporary folder. The recorded
corpora in `apps/native/parity/` are frozen fixtures
([[docs/adr/280-swift-app-free-of-javascript|ADR-280]]).

## Swift app tools

| Command                                                                        | Purpose                                                                 |
| ------------------------------------------------------------------------------ | ----------------------------------------------------------------------- |
| `swift run --package-path apps/native/Tools vision-native-lint`                | Ban-list and ratchet lint of all Swift code (`--update-baseline`, ADR-290) |
| `swift run --package-path apps/native/Tools vision-native-data copy-real`      | Copy Vision's data into Vision Native                                   |
| `swift run --package-path apps/native/Tools vision-native-data demo-sync`      | Give Vision Demo and Vision Native Demo the same data                   |
| `swift run --package-path apps/native/Tools vision-native-data compare`        | Compare two apps' databases read-only (names and row keys only)         |
| `swift run --package-path apps/native/Tools vision-native-data demo-reset`     | Ask Vision Native Demo to generate a fresh seed at its next launch      |
| `swift test --package-path apps/native/Tools`                                  | Test the tools                                                          |

The data commands are dry runs until they get `--execute`. See
[[docs/guides/native-macos-runtime#Copying and comparing data|the native runtime guide]].

## Repository checks

| Command                                              | Purpose                                                                                                  |
| ---------------------------------------------------- | -------------------------------------------------------------------------------------------------------- |
| `scripts/check-repository.sh`                        | Refuses JavaScript and TypeScript files, unpinned workflow actions, checkouts that keep credentials, and broken skill or role files |
| `scripts/commitlint.sh --from <ref> --to <ref>`      | Checks commit messages; the `commit-msg` hook passes it the message file                                 |
| `scripts/ci-classify.sh --paths`                     | Reads paths from standard input and prints whether CI builds the app for them                            |

`git config core.hooksPath .githooks` turns on the hooks: `pre-commit` scans for secrets, blocks
large files and conflict markers and lints staged Swift changes; `commit-msg` checks the message.

## Related

- [[docs/guides/setup|Setup Guide]]
- [[docs/guides/cicd-pipelines|CI/CD Pipelines]]
- [[docs/guides/migrations|Database Migrations]]
- [[docs/guides/native-macos-runtime|Native macOS Runtime Guide]]

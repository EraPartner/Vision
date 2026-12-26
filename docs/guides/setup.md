---
title: Setup Guide
type: guide
status: active
date: 2026-12-23
tags: [guide, setup, development, local, native-runtime, sqlite, swift, onboarding]
description: Set up a Mac to build, test and run the Vision Swift app and its Demo.
aliases: [setup-guide, installation, getting-started, local-dev]
related_code: ["apps/native/project.yml", "install-native.sh"]
---

# Setup Guide

Vision is one Swift app. Its backend runs in the app's process and opens one SQLite file through the
system library, so there is no server to install or start
([[docs/adr/272-swift-app-drops-bun|ADR-272]]). To set up the archived TypeScript app instead, see
[[docs/adr/287-archive-the-javascript-code|ADR-287]].

## Prerequisites

| Tool     | Version | Purpose                                                     |
| -------- | ------- | ----------------------------------------------------------- |
| macOS    | 26      | Deployment target, on Apple silicon                         |
| Xcode    | 26      | Compiler, SDK and tests                                     |
| XcodeGen | 2.46    | Generates the Xcode project (`brew install xcodegen`)       |
| gitleaks | any     | Secrets scan in the pre-commit hook (`brew install gitleaks`) |

## Install

```bash
git clone https://github.com/EraPartner/Vision.git
cd Vision
git config core.hooksPath .githooks
./install-native.sh
open "/Applications/Vision Native Demo.app"
```

This builds the Demo with synthetic data. `VISION_NATIVE_VARIANT=standard ./install-native.sh` builds
the app for real data. The two keep separate data folders; see
[[docs/guides/native-macos-runtime|Native macOS Runtime Guide]].

Set `VISION_NATIVE_TEAM_ID` to a free personal team id to keep the signature stable between builds.
Without it, macOS may ask for Keychain access again after each install.

## Work in Xcode

```bash
xcodegen generate --spec apps/native/project.yml
open apps/native/VisionNative.xcodeproj
```

Run `./install-native.sh` once first. It leaves a payload in `apps/native/build/payload/`. Set
`VISION_NATIVE_RUNTIME_DIR` to `<repo>/apps/native/build/payload/native-runtime` in the scheme's Run
environment so that a Debug build finds the migrations.

## Checks

```bash
swift test --package-path apps/native
swift test --package-path apps/native/Tools
swift run --package-path apps/native/Tools vision-native-lint
```

See [[docs/reference/scripts|Scripts Reference]] for the rest.

## Without a Mac

Linux cannot build the app. The repository checks (`scripts/check-repository.sh`,
`scripts/tests/run.sh`, `scripts/commitlint.sh`) run anywhere with Bash and Git. CI builds and tests
every pull request on macOS.

## Related

- [[docs/getting-started|Getting Started]]
- [[docs/guides/contributing|Contributing Guide]]
- [[docs/guides/native-macos-runtime|Native macOS Runtime Guide]]
- [[docs/guides/migrations|Database Migrations]]

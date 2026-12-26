---
title: Error Handling & Debugging Guide
type: guide
status: active
date: 2026-12-23
tags: [debugging, error-handling, troubleshooting, developer-guide]
description: How to find the cause of a failure in the Swift app: logs, data, tests and sanitizers.
aliases:
  [debugging, error handling, troubleshooting, debugging guide, error codes]
related_code: ["apps/native/Sources/VisionBackend/", "apps/native/Sources/VisionNativeCore/Runtime/"]
---

# Error Handling & Debugging Guide

How to find a failure in the Swift app. The guide for the archived TypeScript app is in this page at the
archive commit ([[docs/adr/287-archive-the-javascript-code|ADR-287]]).

## Logs

| Log | Contents |
| --- | --- |
| `<userData>/logs/main.log` | Launch steps, app lifecycle |
| `<userData>/native/<runtime id>/logs/backend.log` | Backend operations and errors |
| Console.app, filtered on the app's name | System messages and crashes |

`<userData>` is described in [[docs/guides/native-macos-runtime#Runtime data|Runtime data]]. Do not paste
account numbers, transactions or `runtime.env` into an issue.

## Errors

A failed operation answers with a status, a stable `code` and a message, listed in
[[docs/reference/error-codes|Error Codes]]. A screen shows the message and keeps the last good data.

## Reproduce with a test

```bash
swift test --package-path apps/native --filter <suite>
swift test --package-path apps/native --sanitize=thread --skip VisionNativeUITests
MallocScribble=1 MallocPreScribble=1 swift test --package-path apps/native
```

The second command finds data races, the third makes a read of freed memory fail every time.

To look at data, copy the database first and open the copy with `sqlite3`. A copied file needs its `-wal`
file while the app runs, so quit the app before copying. Some columns use functions that only Vision
registers, so a write from `sqlite3` can fail; do not write to a database the app uses.

## Common failures

| Symptom | Look at |
| --- | --- |
| The app does not start | [[docs/troubleshooting#Native startup\|Troubleshooting: Native startup]] |
| An import fails | The batch on the Import page, then `backend.log`; check adapter, delimiter and encoding |
| Prices are stale | Provider health in Admin mode; a missing key leaves a provider out |
| Totals look old | [[docs/performance/materialized-views\|Materialized views]] refill after a write |
| AI chat has no model | [[docs/integrations/ollama\|Ollama]] is not running or has no model |

## Related

- [[docs/troubleshooting|Troubleshooting]]
- [[docs/reference/error-codes|Error Codes]]
- [[docs/guides/native-macos-runtime|Native macOS Runtime Guide]]

---
title: Environment Variables Reference
type: reference
status: active
date: 2026-12-23
updated: 2026-12-23
tags:
  [
    reference,
    environment,
    configuration,
    sqlite,
    deployment,
    admin-auth,
    rate-limiting,
    trusted-proxies,
    dev-mode,
    ollama,
    streaming,
    research-providers,
    twelve-data,
    finnhub,
    fmp,
    alpha-vantage,
  ]
description: The environment variables the Swift app, its build and its tools read.
aliases: [env vars, environment variables, .env, configuration, env]
related_code: ["apps/native/Sources/VisionNativeCore/Runtime/EnvFile.swift", "apps/native/Sources/VisionBackend/AI/AiSettings.swift", "install-native.sh"]
---

# Environment Variables Reference

> [!abstract] Overview
> The variables the Swift app, its build and its tools read. The variables of the archived backend,
> frontend and Electron shell are in this page at the archive commit ([[docs/adr/287-archive-the-javascript-code|ADR-287]]).

## Where the app reads settings

Most settings are in the app's Settings and stored in its database. A provider key set there wins
over one from the environment.

The app reads no `.env` file. On launch it reads `runtime.env` in its data folder
(`~/Library/Application Support/Vision Native/native/vision_native/runtime.env`, mode `0600`; never
share or commit it). It takes only the variables in the next table from that file.

### Read from `runtime.env`

| Variable                | Default         | Purpose                                                                             |
| ----------------------- | --------------- | ----------------------------------------------------------------------------------- |
| `TWELVE_DATA_API_KEY`   | none            | Twelve Data: quotes and charts                                                      |
| `FINNHUB_API_KEY`       | none            | Finnhub: news and US fundamentals                                                   |
| `FMP_API_KEY`           | none            | Financial Modeling Prep: fundamentals                                               |
| `ALPHA_VANTAGE_API_KEY` | none            | Alpha Vantage: fallback quotes and fundamentals                                     |
| `FRED_API_KEY`          | none            | FRED: macroeconomic series                                                          |
| `APP_TIMEZONE`          | the Mac's zone  | Time zone for calendar days ([[docs/adr/264-desktop-calendar-days-in-system-zone|ADR-264]])                 |

Each key is optional. A research provider without its key is left out; Yahoo Finance needs none. See
[[docs/adr/079-multi-provider-research-aggregation|ADR-079]] and [[docs/features/research|Research]].

### Read from the process environment only

These work when the app is started with them, for example with
`open --env OLLAMA_URL=http://127.0.0.1:11434 "/Applications/Vision Native.app"` or from an Xcode
scheme. Finder and the Dock do not pass shell variables.

| Variable                        | Default       | Purpose                                                                  |
| ------------------------------- | ------------- | ------------------------------------------------------------------------ |
| `OLLAMA_URL`                    | `http://127.0.0.1:11434` | Ollama server                                                            |
| `OLLAMA_DEFAULT_MODEL`          | `llama3.1:8b` | Model for AI chat when none is chosen                                    |
| `OLLAMA_REQUEST_TIMEOUT_MS`     | `600000`      | Time until the first part of an answer                                   |
| `OLLAMA_STREAM_IDLE_TIMEOUT_MS` | `120000`      | Longest pause inside a streamed answer                                   |
| `OLLAMA_HEALTH_TIMEOUT_MS`      | `3000`        | Health check                                                             |
| `OLLAMA_NUM_CTX`                | unset         | Fixed context size; when unset Vision sizes it per request               |
| `OLLAMA_EMBEDDING_MODEL`        | unset         | Optional embedding model for document retrieval                          |
| `AI_CHAT_ENABLED`               | `true`        | Turns AI chat off                                                        |
| `AI_CHAT_MAX_HISTORY`           | `30`          | Most earlier messages considered                                         |
| `AI_CHAT_CONTEXT_BUDGET_CHARS`  | `24000`       | Characters kept for earlier messages                                     |
| `AI_CHAT_MAX_TOOL_RESULT_CHARS` | `6000`        | Characters of one tool result replayed to the model                      |
| `AI_CHAT_MAX_TOOL_ROWS`         | `500`         | Rows a tool call returns                                                 |
| `AI_WEB_RESEARCH_ENABLED`       | `false`       | Public web search in investigations                                      |
| `AI_WEB_RESEARCH_MAX_SEARCHES`  | `3`           | Searches in one investigation                                            |
| `AI_WEB_RESEARCH_MAX_PAGES`     | `5`           | Pages in one investigation                                               |
| `KINESIS_BASE_URL`              | Kinesis API   | Base URL of the Kinesis price provider                                   |
| `VISION_BACKUP_PASSPHRASE`      | unset         | Backup passphrase, used instead of the Keychain                          |
| `VISION_NATIVE_RUNTIME_DIR`     | unset         | Debug builds only: a prepared `native-runtime` folder                    |

`runtime.env` files written by older versions may hold cloud AI or PostgreSQL settings. The app
removes those lines ([[docs/adr/263-sqlite-replaces-postgresql|ADR-263]]).

## Build and tools

| Variable                     | Default | Purpose                                                                                |
| ---------------------------- | ------- | -------------------------------------------------------------------------------------- |
| `VISION_NATIVE_VARIANT`      | `demo`  | `install-native.sh`: `demo` or `standard`                                              |
| `VISION_NATIVE_SKIP_PAYLOAD` | unset   | `1` builds without the runtime payload                                                 |
| `VISION_NATIVE_TEAM_ID`      | unset   | Signing team; also read from `apps/native/Config/Local.xcconfig`                       |
| `SKIP_HOOKS`                 | unset   | `1` skips the pre-commit hook                                                          |
| `ALLOW_BIG_FILES`            | unset   | `1` lets the pre-commit hook accept a new file above 1 MB                              |
| `REQUIRE_GITLEAKS`           | unset   | `1` makes the pre-commit hook fail when gitleaks is missing                            |

## Related

- [[docs/guides/setup|Setup Guide]]
- [[docs/guides/native-macos-runtime|Native macOS Runtime Guide]]
- [[docs/integrations/ollama|Ollama Integration]]
- [[docs/troubleshooting|Troubleshooting]]

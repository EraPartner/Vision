# Vision

<p align="center">
  <strong>Self-hosted personal finance for people who care about privacy, clarity, and control.</strong><br/>
  Track transactions, plan cash flow, manage investments, and prepare your Belgian taxes, all on your own Mac.
</p>

<p align="center">
  <a href="https://github.com/EraPartner/Vision/actions/workflows/ci.yml"><img src="https://github.com/EraPartner/Vision/actions/workflows/ci.yml/badge.svg" alt="CI" /></a>
  <a href="LICENSE"><img src="https://img.shields.io/badge/License-AGPL--3.0--only-blue.svg" alt="License: AGPL-3.0-only" /></a>
  <img src="https://img.shields.io/badge/Platform-macOS%20(Apple%20Silicon)-black" alt="Platform: macOS (Apple Silicon)" />
  <img src="https://img.shields.io/badge/App-Swift%206%20%2B%20SwiftUI-F05138" alt="App: Swift 6 and SwiftUI" />
  <img src="https://img.shields.io/badge/Database-SQLite-003B57" alt="Database: SQLite" />
  <img src="https://img.shields.io/badge/i18n-EN%20%7C%20NL-success" alt="Languages: EN | NL" />
</p>

---

## What is Vision?

Vision is a desktop finance manager. It imports your bank exports, categorizes and analyses your
spending, tracks your portfolio and net worth, and computes Belgian personal income tax. Your
data lives in one SQLite database file in the app's own data folder on your Mac. There is no
database server.

- **Private by default.** No account and no cloud service. AI chat and investigations run on a
  local Ollama model ([AI data access](docs/security/ai-data-access.md)).
- **One app.** Transactions, budgets, planned payments, forecasts, investments, research, and tax
  in one place.
- **Built to last.** A Swift app with an OpenAPI contract, a SQLite schema under versioned
  migrations, and tests against a real database.

Vision is a native macOS app for Apple Silicon and macOS 26. There are no Windows, Linux, or
browser builds.

> **The app changed.** Releases up to v2.1.0 are an Electron app with a TypeScript backend. That
> code is archived in Git history and gets no more fixes
> ([ADR-287](docs/adr/287-archive-the-javascript-code.md)). This branch holds its successor, the
> Swift app "Vision Native", which has not been released yet. Build it from source as described
> below.

---

## Features

### 💳 Transactions and imports

- CSV import from **Belfius, Revolut, KBC, SABB, Wise, ING, BNP Paribas Fortis**, a Vision
  backup, or a **generic CSV mapper**
- Deduplication, categorization rules, transfer detection between your own accounts, splits,
  tags, attachments, and bulk actions across many rows at once
- Accounts with running balances and reconciliation
- Export to CSV or the Vision backup format

### 📅 Budgeting and planning

- Categories and recipients with rules, merging, and exclusions
- Planned and recurring transactions with execution history
- Cash-flow forecast from planned transactions or statistical methods, with confidence bands
- Statistics: year-over-year comparisons, pivot tables with drill-through, a Sankey flow chart,
  rolling averages, and saved custom charts
- Analysis workspace over approved datasets, with saved analyses and scheduled monitors

### 📈 Portfolio and net worth

- Stocks, ETFs, crypto, precious metals, real estate, savings, and bonds
- Price providers: **Yahoo Finance**, **Binance**, **Kinesis**, and **custom JSON endpoints**
- Currency conversion from stored rates (ECB, with open.er-api for currencies ECB does not publish)
- Daily net-worth snapshots and performance over time
- Portfolio statement import, market lookup, watchlist, and research dossiers

### 🇧🇪 Belgian tax

- Personal income tax calculator with regional rules, deductions, and cadastral income
- Portfolio tax tracking (including the Reynders rule)
- One tax engine computes all figures ([ADR-217](docs/adr/217-belgian-tax-figures-on-the-server.md))

### 🤖 AI chat

- Local assistant on **Ollama** that answers questions about your transactions and categories
  with tool-backed result cards

### 🧩 App

- English and Dutch
- PDF reports for finances, portfolio, and tax
- Backup and restore, with optional AES-256-GCM encryption (per-backup random salt)
- Update check in Settings, with a backup before you install the new version

Feature details live in [`docs/features/`](docs/features/index.md).

---

## Quick start

### Build the app from source

You need an Apple silicon Mac with macOS 26, Xcode 26 and XcodeGen. No database server, Bun or
Node.js is needed.

```bash
git clone https://github.com/EraPartner/Vision.git
cd Vision
brew install xcodegen
VISION_NATIVE_VARIANT=standard ./install-native.sh
open "/Applications/Vision Native.app"
```

The app creates its database, `database/vision.sqlite3`, below
`~/Library/Application Support/Vision Native/` on first launch. See
[`docs/guides/native-macos-runtime.md`](docs/guides/native-macos-runtime.md) for the data layout.

**Coming from the Electron app (Vision 2.1)?** Add `--copy-real-data` to the install command. It
copies Vision's database and attachments into Vision Native and only reads the original. You can
also restore a `.visionbak` backup from the old app in Settings.

**Coming from Vision 2.0?** Its data was in PostgreSQL. Convert a Vision 2.0 backup first with
`bun run transition:v2 -- <backup file>` from a checkout of commit
[`dd4cc71`](https://github.com/EraPartner/Vision/tree/dd4cc71), the last one with the transition
script.

### Try the demo

**Vision Native Demo** is a separate app with synthetic data. It uses its own folder,
`~/Library/Application Support/Vision Native Demo/`, and cannot reach your real data.

```bash
./install-native.sh
open "/Applications/Vision Native Demo.app"
# restore the synthetic dataset at the next launch (quit the Demo first)
swift run --package-path apps/native/Tools vision-native-data demo-reset --execute
```

More setup detail: [`docs/getting-started.md`](docs/getting-started.md).

---

## Architecture

```mermaid
flowchart LR
  subgraph App["Vision Native (one macOS process)"]
    UI["VisionNativeUI<br/>SwiftUI screens"] --> Core["VisionNativeCore<br/>screen models, runtime, backup"]
    Core -- "operations of openapi.yaml, in-process" --> Backend["VisionBackend<br/>routing, services, repositories"]
  end
  Backend --> DB[("SQLite file<br/>app data folder")]
  Backend --> Ext["Price, FX and research providers"]
  Backend --> AI["Ollama (local)"]
```

- **The backend computes, the screens display.** Totals, FX conversion, gains, forecasts, and tax
  are computed by the backend ([ADR-216](docs/adr/216-server-owned-domain-calculations.md)).
- **One process.** The backend runs inside the app and nothing listens on a port
  ([ADR-270](docs/adr/270-swift-backend-in-process.md),
  [ADR-272](docs/adr/272-swift-app-drops-bun.md)).
- **Migrations** are numbered `.sql` files in `db/migrations/`, applied on launch in one
  transaction, after an automatic copy of a database that already holds data
  ([ADR-263](docs/adr/263-sqlite-replaces-postgresql.md)).

Read more in [`docs/architecture/native-app.md`](docs/architecture/native-app.md) and the
[ADRs](docs/adr/).

### Repository layout

```text
Vision/
├── apps/native/           # The macOS app
│   ├── VisionNative/      # AppKit app target, window and menus
│   ├── Sources/           # VisionNativeUI, VisionNativeCore, VisionBackend
│   ├── Tests/             # Swift Testing suites
│   ├── Tools/             # Developer tools: lint, data copy and compare
│   └── AppleAI/           # Apple Foundation Models helper
├── db/migrations/         # SQLite migrations
├── i18n/source/           # Menu labels, copied into the app
├── packaging/release/     # README shipped with a release
├── scripts/               # Repository checks for CI and the Git hooks
├── docs/                  # Obsidian knowledge base (ADRs, features, guides, reference)
└── openapi.yaml           # Contract of the backend operations
```

---

## Development

### Common commands

```bash
swift test --package-path apps/native                                 # app and backend tests
swift test --package-path apps/native/Tools                           # developer tool tests
swift run --package-path apps/native/Tools vision-native-lint         # Swift lint
scripts/check-repository.sh                                           # repository structure and workflow rules
scripts/tests/run.sh                                                  # tests of the scripts themselves
```

The full list is in [`docs/reference/scripts.md`](docs/reference/scripts.md). To work in Xcode,
run `xcodegen generate --spec apps/native/project.yml` and open
`apps/native/VisionNative.xcodeproj`.

### Configuration

Provider API keys go in Settings. The app keeps its own settings in a restricted `runtime.env` in
its data folder. See
[`docs/reference/environment-variables.md`](docs/reference/environment-variables.md).

### Contributing

1. Create a branch from `main`.
2. Write tests at stable boundaries: backend operations, real SQLite state, and pure domain
   functions ([ADR-215](docs/adr/215-behaviour-boundary-tests.md)).
3. Run the Swift lint and the relevant tests.
4. Use Conventional Commits. `main` requires signed commits, linear history, and a passing
   `CI Complete` check.
5. When you change an operation, update `openapi.yaml` and the endpoint matrix. When you change
   behaviour, update `docs/`.

See [`docs/guides/contributing.md`](docs/guides/contributing.md) and
[`docs/guides/cicd-pipelines.md`](docs/guides/cicd-pipelines.md).

### Coding agents

[`AGENTS.md`](AGENTS.md) is the shared guide for coding agents.

---

## Releases

Pushing a `vX.Y.Z` tag runs [`release.yml`](.github/workflows/release.yml), which builds the Swift
app and its DMG and publishes a GitHub Release. It does not re-run the test suites: the tagged
commit must be on `main` with a passing `CI Complete` check. It re-runs the secrets scan on the
release tree before it builds.

---

## Security and privacy

- Your data stays in one SQLite file in Vision's data folder on your Mac. No database server
  listens on any port.
- Never commit real `.env` files or secrets.
- Backups can be encrypted with AES-256-GCM (per-backup random salt).
- Ollama runs locally by default. If you point it at a remote endpoint, that endpoint receives
  your prompts and tool results.

See [`docs/security/`](docs/security/).

---

## License

Licensed under **AGPL-3.0-only**. See [LICENSE](LICENSE).

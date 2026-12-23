# Security Policy

Vision is a self-hosted personal-finance application that handles sensitive financial data.
Security reports are taken seriously and handled with care.

## Supported versions

| Version                                 | Supported          |
| --------------------------------------- | ------------------ |
| Swift app ("Vision Native"), `main`     | :white_check_mark: |
| Electron app, every release up to 2.1.0 | :x:                |

The Electron app and its TypeScript backend are archived and get no more fixes, security fixes
included ([ADR-287](../docs/adr/287-archive-the-javascript-code.md)).

## Reporting a vulnerability

**Please do not report security vulnerabilities through public GitHub issues, pull
requests, or discussions.**

Instead, use **GitHub's private vulnerability reporting**:

1. Go to the [Security tab](https://github.com/EraPartner/Vision/security) of the repository.
2. Click **"Report a vulnerability"** to open a private advisory.

Include as much of the following as you can:

- Affected component (backend operation, importer or bank adapter, backup, price provider, etc.)
- A description of the issue and its impact
- Steps to reproduce, a proof-of-concept, or affected source location
- Any suggested remediation

This is a best-effort, single-maintainer project. The goal is to **acknowledge a report
within about a week** and to coordinate a fix and disclosure timeline with you from there.
Please give a reasonable window to remediate before any public disclosure.

## Scope

In scope — issues that could compromise a self-hosted instance or its data, for example:

- Another local process or a web page reading or changing Vision's data
- SSRF via outbound price-provider URLs (see
  [`docs/security/input-validation.md`](../docs/security/input-validation.md))
- Injection (SQL, path traversal), unsafe deserialization
- Secrets exposure, sensitive-data leakage, or PII handling flaws
- CSV-import parsing flaws that lead to code execution or data corruption
- Flaws in backup encryption or restore validation

Generally out of scope: vulnerabilities requiring a compromised host or OS account,
or findings in dependencies already tracked by Dependabot unless you can demonstrate
exploitability in Vision.

## How Vision defends itself

The codebase ships defense-in-depth that is documented and worth reading before reporting:

- **Supply chain:** gitleaks (CI and pre-commit), Dependency Review, SHA-pinned workflow actions
  and CodeQL, for the workflows on every change and for the Swift code weekly.
- **No server:** the backend runs inside the app's process and listens on no port
  ([ADR-272](../docs/adr/272-swift-app-drops-bun.md)).
- **Runtime:** input validation, an SSRF guard for outbound requests, and a separate in-memory
  sandbox for custom analysis SQL ([ADR-263](../docs/adr/263-sqlite-replaces-postgresql.md)).
- **Data:** the database file and attachments stay inside the app data directory; backups can be
  encrypted with AES-256-GCM.

Full details: [`docs/security/index.md`](../docs/security/index.md).

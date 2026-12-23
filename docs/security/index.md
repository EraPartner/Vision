---
title: Security Documentation Index
type: security-index
status: active
date: 2026-12-23
updated: 2026-12-23
tags:
  [
    security,
    index,
    validation,
    rate-limiting,
    ci-cd,
    supply-chain,
    gitleaks,
    secrets-scanning,
    ssrf,
    electron,
  ]
description: Security practices and policies for the Vision application including input validation, rate limiting, SSRF guard for outbound URLs, and supply chain security (secrets scanning, dependency review and audit, CodeQL, Electron --ignore-scripts)
aliases:
  [
    security,
    security docs,
    input validation,
    rate limiting,
    supply chain security,
  ]
---

# Security Documentation

> [!note] Behaviour is current, TypeScript paths are archived
> These pages were written for the Electron and TypeScript app. The Swift app keeps the behaviour,
> but paths under `apps/frontend/`, `apps/node-backend/`, `packages/` and `packaging/electron/` are
> in the archive ([[docs/adr/287-archive-the-javascript-code|ADR-287]]). Swift counterparts are in
> `apps/native/Sources/`.

Security practices and policies for Vision.

## Areas

```dataview
TABLE title, description
FROM "docs/security"
WHERE type = "security"
SORT title ASC
```

## Topics

- [[docs/security/input-validation|Input Validation]] - Input sanitization and validation
- [[docs/security/rate-limiting|Rate Limiting]] - Request rate controls
- [[docs/security/data-protection|Data Protection & CSP]] - Content Security Policy, path traversal prevention, data protection, privacy, backup encryption, Phase 7 restore safety, Electron permission hardening, error-page strict CSP
- [[docs/security/ai-data-access|AI Data Access Policy]] - Tool allowlist, rate limits, no-external-calls guarantee, audit logging
- [[docs/security/ai-assistance-evaluation|AI Assistance Evaluation]] - Local reliability thresholds and release blockers
- [[docs/security/dependency-security-remediation-2026-04|Dependency Security Remediation (2026-04)]] - Workspace dependency hardening and validation outcomes
- The network boundary (loopback-only bind, fixed Host allowlist, CSRF guard, no CORS and no admin token) is documented in [[docs/adr/233-loopback-only-backend|ADR-233]] and [[docs/security/data-protection|Data Protection]]. The superseded admin token is [[docs/adr/063-admin-auth-csrf-guard|ADR-063]]; the older RFC1918 fallback is [[docs/adr/037-admin-auth-localhost-fallback|ADR-037]].

## Supply Chain Security (2026-05-07)

- **[[docs/adr/050-ci-supply-chain-security-tooling|ADR-050: CI Supply Chain Security Tooling]]** - Historical decision; its Trivy scan is superseded by ADR-221
- **[[docs/adr/168-github-release-trust-boundary|ADR-168: GitHub Release Trust Boundary]]** - GitHub is the trusted desktop update publisher; the sibling checksum is not an independent signature
- **[[docs/adr/221-proportional-ci|ADR-221: Proportional CI]]** - Seven-job CI; removes the Trivy filesystem scan that overlapped Dependency Review, `bun audit` and pip-audit; keeps gitleaks and CodeQL; release reuses the tagged commit's `CI Complete` result and re-runs only the full-tree gitleaks scan and the dependency audits
- **[[docs/guides/cicd-pipelines|CI/CD Pipelines Guide]]** - Full documentation of the security checks (gitleaks and dependency review in `Repo Checks`, `bun audit` in `Lint`, CodeQL in its own workflow) and setup instructions
- **GitHub release provenance** - The protected build job creates the packaged-app SBOM and keyless artifact attestations; the release job checks provenance before publishing. GitHub account and workflow authority remain the update trust boundary.
- **[[docs/guides/contributing|Contributing Guide]]** - Developer setup including pre-commit hook installation (`git config core.hooksPath .githooks`, `brew install gitleaks`)

## Hardening — 2026-10-20

- **Loopback-only backend** — [[docs/adr/233-loopback-only-backend|ADR-233]] makes the backend
  refuse any non-loopback bind and fixes the Host allowlist to `localhost`, `127.0.0.1` and `::1`
  with the backend port. It removes the `ADMIN_AUTH_TOKEN` bearer check and its admin UI, the CORS
  middleware and `CORS_ORIGINS`, `SERVER_ALLOWED_HOSTS`, `TRUSTED_PROXIES`, the gzip middleware and
  the HSTS header. The CSRF guard's Origin fallback now accepts only the backend's own loopback
  origins (plus the Vite dev server's outside production).

## Hardening — 2026-05-29

- **Admin auth: token-or-open + CSRF guard** — [[docs/adr/063-admin-auth-csrf-guard|ADR-063]] replaces the RFC1918 IP-allowlist admin fallback (ADR-037) with two co-operating guards: `adminAuth.js` became token-or-open (no IP check; timing-safe Bearer when `ADMIN_AUTH_TOKEN` was set, open otherwise), and new `csrfGuard.ts` blocks cross-site state-changing browser requests via `Sec-Fetch-Site` (allow `same-origin`/`none`, reject `same-site`/`cross-site`) with an `Origin` allowlist fallback. `adminAuth.ts` was removed 2026-10-21; admin routes now rely on the loopback-only bind, Host guard and CSRF guard ([[docs/adr/233-loopback-only-backend|ADR-233]]). See [[docs/security/data-protection#admin-auth-token-or-open--csrf-guard-2026-05-29|Data Protection — Admin Auth]].
- **SSRF guard for outbound price-provider URLs** — New `lib/urlSafety.ts` module (`assertPublicHttpUrl`, `isBlockedIpv4`, `isBlockedIpv6`, `BlockedUrlError`) blocks private/loopback/link-local/CGNAT/unspecified addresses at both the write boundary (investment create/update → 400) and the fetch boundary (custom provider `_fetchJson` + redirect hops, 5 MB response cap). See [[docs/security/input-validation#outbound-request-guard-ssrf-2026-05-29|Input Validation — SSRF guard]] and [[docs/integrations/price-providers#custom-provider-url-constraints-2026-05-29|Price Providers — Custom URL constraints]].
- **Electron release build `--ignore-scripts`** — `release.yml` packaging resolves the separate Electron lockfile with `bun install --frozen-lockfile --ignore-scripts`, blocking dependency lifecycle scripts during `.dmg` signing. Source: `.github/workflows/release.yml` (`package-mac` job).

## Past Hardening

- **Phase 7 Hardening (May 2026):** See [[docs/adr/049-phase-6-7-bug-hunt-recovery-hardening|ADR-049]] for Electron backup/restore safety enhancements and [[docs/adr/002-database-schema|ADR-002]] for Phase 6.1 corrective migration of `updated_at` constraints.

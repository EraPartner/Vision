---
title: "Native parity inventory"
type: reference
status: active
date: 2026-12-23
updated: 2026-12-23
tags: [reference, swift-rewrite, native-parity, index, adr-203]
description: "Index of the code-derived inventory of every screen, dialog and user action in the web UI. It is the parity checklist for the Swift rewrite (ADR-204): each row is web today and flips to native when a screen PR ports it."
aliases: [native parity, parity inventory, swift parity checklist]
---

# Native parity inventory

> [!note] Behaviour is current, TypeScript paths are archived
> These pages were written for the Electron and TypeScript app. The Swift app keeps the behaviour,
> but paths under `apps/frontend/`, `apps/node-backend/`, `packages/` and `packaging/electron/` are
> in the archive ([[docs/adr/287-archive-the-javascript-code|ADR-287]]). Swift counterparts are in
> `apps/native/Sources/`.

> [!abstract] Purpose
> The Swift rewrite ([[docs/adr/204-vision-native-swift-app-target|ADR-204]]) follows the parity rule: never cut functionality. These pages list every screen, dialog and user action of the React frontend, derived from the code on 2026-10-12 (main `2ba25c9`), each with its source line and English label key. Every screen PR in phase 3 shows where each row lives in SwiftUI and flips its `Status` from `web` to `native`.

## How to read a page

- One page per area. Each screen has its regions, URL state and an action table; each dialog, sheet, popover or menu has its own sub-section with fields and actions.
- `Element` gives the i18n key and its English text from `i18n/source/en.json`. The Dutch text comes from `nl.json`; nothing is retyped.
- `Source` is `apps/frontend/src/<path>:<line>` at the commit above. Lines drift; the key and the component name are the stable anchors.
- `Status` is `web` or `native`. A screen is done when every row of its tables, including its dialogs, is `native` or has an entry under "Deliberate cuts" below.
- "Gaps and unsure" at the end of each page lists what the inventory could not confirm, and where a feature doc disagrees with the code. Those items are marked `unverified` and are not rows.

## Pages

| Page                                                                                                   | Routes                                                                                                     | Screens | Dialogs, sheets, popovers, menus | Action rows |
| ------------------------------------------------------------------------------------------------------ | ---------------------------------------------------------------------------------------------------------- | ------: | -------------------------------: | ----------: |
| [[docs/reference/native-parity/shell-and-settings\|App shell, navigation, settings and onboarding]]    | app chrome, Settings dialog, onboarding, 404, Electron menus and bridge                                    |       3 |                               12 |         204 |
| [[docs/reference/native-parity/home-and-statistics\|Home, Statistics and reports]]                     | `/`, `/statistics`                                                                                         |       2 |                               13 |         148 |
| [[docs/reference/native-parity/transactions-and-splits\|Transactions, splits and Who owes you]]        | `/transactions`, `/owes`                                                                                   |       2 |                               29 |         218 |
| [[docs/reference/native-parity/accounts-categories-recipients\|Accounts, categories, payees and tags]] | `/accounts`, `/accounts/:id`, `/categories`, `/recipients`                                                 |       4 |                               25 |         170 |
| [[docs/reference/native-parity/planned-payments\|Planned payments]]                                    | `/planned`                                                                                                 |       1 |                                9 |          66 |
| [[docs/reference/native-parity/imports\|Budgeting CSV import and review]]                              | `/import`, `/import/:batchId/review`                                                                       |       2 |                                9 |          75 |
| [[docs/reference/native-parity/portfolio-holdings\|Portfolio overview and holdings]]                   | `/portfolio`, five asset-class pages, `/portfolio/rebalance`                                               |       8 |                               18 |         144 |
| [[docs/reference/native-parity/portfolio-wealth-tools\|Net worth, brokerage import and portfolio tax]] | `/portfolio/net-worth`, `/portfolio/import`, `/portfolio/import/:batchId/review`, `/portfolio/tax`         |       4 |                               11 |         129 |
| [[docs/reference/native-parity/analysis\|Analysis workspace and monitors]]                             | `/analysis`, `/analysis/monitors`                                                                          |       2 |                                7 |         224 |
| [[docs/reference/native-parity/tax\|Belgian tax]]                                                      | `/tax`                                                                                                     |       1 |                                8 |         117 |
| [[docs/reference/native-parity/research-and-ai-chat\|Research and AI chat]]                            | seven `/research*` routes, `/research/dossiers`, `/ai-chat`                                                |       9 |                               25 |         222 |
| [[docs/reference/native-parity/admin\|Admin and developer tools]]                                      | `/admin`, `/admin/db`, `/admin/db/:table`, `/admin/providers`, `/admin/endpoints`, `/admin/exchange-rates` |       6 |                                8 |          66 |
| **Total**                                                                                              | 40 routes in `appRouteManifest`, one legacy redirect, plus the shell                                       |  **44** |                          **174** |   **1,783** |

Counts are the pages' own. The 44 screens are the 40 manifest routes, the `/portfolio/performance` redirect, and the shell page's app chrome, 404 page and Electron startup error page. Shared components (`VirtualDataTable`, comboboxes, `DatePicker`, `RowMenu`, `ExportDialog`) are inventoried in full on the first page that uses them and referenced from the others.

## Design system

[[docs/reference/native-parity/design-system|The design-system checklist]] tracks tokens, glass,
dialogs, form controls, effects and Settings presentation
([[docs/adr/250-swift-design-system-parity|ADR-250]]): foundation done, screen sweep pending
(phase 2b).

## Phase 1 exit

[[docs/reference/native-parity/agent-handoff|The active agent handoff]] records the published
branch, current phase, parallel ownership, unfinished work and validation gaps for continuation.

[[docs/reference/native-parity/phase-1-exit|The phase 1 exit checklist]] maps each of the shell
page's 204 action rows, its keyboard shortcuts and its bridge methods to the Vision Native code at
the end of phase 1, and counts the gaps that remain for the hand-over
([[docs/adr/205-vision-native-hand-over|ADR-205]], accepted).

## Findings that change the plan

- **The Belgian tax engine now has a backend operation**: `POST /api/belgian-tax/compute` runs the shared TypeScript engine in `packages/shared-utils/src/belgianTax/`. The web app uses compatibility exports and retains its lazy loading. This satisfies ADR-204's computation prerequisite. Phase 3h now implements native Tax widgets/charts, the six-step write-through profile sheet, snapshot/freeze/filing/history actions, deductions and CSV. Overview/dashboard APIs preserve frozen figures and keep fiscal derivation server-owned. Phase 3p mounts the native PDF report sheet and loaded-page Tax/Statistics/Net worth print documents. App compilation has passed on macOS; the full package gate, rendered print and Demo interaction/accessibility parity remain under verification. See [[docs/api/belgian-tax|Belgian Tax API]].
- **Two routes were missing from [[docs/reference/frontend-routes|Frontend Routes]]**: `/analysis/monitors` and `/research/dossiers`. Both are in `appRouteManifest` and the sidebar; the routes page now lists them.
- **Electron-only surfaces** (application and dock menus, badge, CSV open-with, vibrancy, accent colour, the `electronBackup`, `electronUpdater`, `electronServices`, `electronAPI` and `electronRecovery` bridges) are inventoried on the shell page. The `electronAudit` bridge was removed by [[docs/adr/231-remove-audit-history|ADR-231]], and Vision Native has no preload bridge at all: each bridge method is a direct Swift call. The updater rows are the one deliberate cut (ADR-204 §5).

## Deliberate cuts

| Rows                                                                                    | Decision                                                                                   |
| --------------------------------------------------------------------------------------- | ------------------------------------------------------------------------------------------ |
| Shell: Updates section of Settings › About, `electronUpdater` bridge, update menu items | Not ported; the install script is the update path (ADR-204 §5, Tor 2026-10-11).            |
| Shell: Help › About on non-macOS (app menu row 16)                                      | Not applicable; Vision Native is macOS-only and its app menu has About (owner 2026-10-17). |

## Doc and code conflicts

Each page's "Gaps and unsure" section lists where a feature doc in `docs/features/` disagrees with the code (about 40 items across the twelve pages). They are inventory findings, not fixes; the feature docs are corrected separately. Possible bugs found along the way are collected in the same sections and marked `unverified`.

## Related

- [[docs/adr/204-vision-native-swift-app-target|ADR-204: Vision Native]]
- [[docs/reference/native-parity/phase-1-exit|Native parity: phase 1 exit checklist]]
- [[docs/reference/frontend-routes|Frontend Routes]]
- [[docs/reference/index|Reference index]]

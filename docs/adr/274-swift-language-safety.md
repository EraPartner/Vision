---
title: "ADR-274: Maximal Swift language-level safety"
type: adr
status: accepted
date: 2026-12-08
tags:
  [
    adr,
    architecture,
    swift,
    native-app,
    concurrency,
    lint,
    sqlite,
    adr-252,
    adr-269,
    adr-270,
    adr-273,
  ]
description: "Accepted on 2026-12-08. Every language-level safety feature the Swift 6.2 toolchain offers is on: warnings as errors, all adoptable upcoming features, default MainActor isolation for the UI targets, typed throws on the statement/connection path, Mutex-backed checked Sendable caches, a lint-contained raw FFI surface, a generated localization key type, a public-API Sendable audit, ThreadSanitizer in CI, and downward-only ratchets."
aliases: [adr-274, swift language safety, warnings as errors, typed throws, native text key]
related_code:
  [
    "apps/native/Package.swift",
    "apps/native/project.yml",
    "scripts/native-lint.ts",
    "scripts/native-strings.ts",
    "apps/native/lint-baseline.txt",
    "apps/native/Sources/VisionBackend/Persistence/SQLiteConnection.swift",
    "apps/native/Sources/VisionBackend/AI/ContextTuner.swift",
    "apps/native/Sources/VisionBackend/AI/Chat/AiChatTools.swift",
    "apps/native/Sources/VisionBackend/Persistence/SQLText.swift",
    "apps/native/Sources/VisionBackend/Persistence/SQLFullText.swift",
    "apps/native/Sources/VisionNativeCore/Localization/Generated/NativeTextKey.swift",
    "apps/native/Tests/VisionBackendTests/MutexStressTests.swift",
    "apps/native/Tests/VisionBackendTests/TypedThrowsTests.swift",
    ".github/workflows/ci.yml",
  ]
---

# ADR-274: Maximal Swift language-level safety

## Status

Accepted on 2026-12-08. Builds on ADR-252 (Swift type strictness), ADR-269 (the restarted
Swift port), ADR-270 (the in-process Swift backend) and ADR-273 (the response caches), and
closes ADR-252's two open items: warnings as errors, and localized string keys as a
generated type. The wire format, database, schema, request/response shapes and user-visible
behavior are unchanged.

## Date

2026-12-08

## Context

ADR-252 typed the Swift app as strictly as the TypeScript app, and the ban-list lint kept
the obvious escape hatches out. What remained were the language-level switches the Swift 6.2
toolchain offers but the manifest did not yet turn on, plus the runtime backstops (TSan) and
structural changes (checked `Sendable`, typed throws, contained raw pointers) that lint
cannot enforce. This ADR flips every remaining switch, one build configuration at a time.

## Decision

1. **Warnings are errors.** Every target in `apps/native/Package.swift` carries
   `-warnings-as-errors` in its `swiftSettings` (the Xcode app build already set
   `SWIFT_TREAT_WARNINGS_AS_ERRORS: YES` in project.yml), so both the `swift test` build
   and the xcodebuild app build fail on any diagnostic. The manifest is the source of truth.
   This closes ADR-252's open item.

2. **Upcoming and isolation features.** The manifest (swift-tools-version 6.2) enables, per
   target via `SwiftSetting.enableUpcomingFeature`: `MemberImportVisibility`,
   `ExistentialAny`, `InferIsolatedConformances`, `InferSendableFromCaptures` (the request
   called it "InferSendableConformances"; the 6.2 release notes name it
   InferSendableFromCaptures), `DisableOutwardActorInference` (the request's
   "DisableOutwardActorDisclosure"), `InternalImportsByDefault` and
   `GlobalActorIsolatedTypesUsability`; project.yml mirrors them for the app target through
   `SWIFT_UPCOMING_FEATURES`. `NonisolatedNonsendingByDefault` is deferred: it changes the
   sending behavior of every nonisolated async function in the backend, which is a
   per-function audit of the whole response path; the explicit `nonisolated(nonsending)` and
   `@concurrent` annotations remain available where executor control is wanted.
   **`defaultIsolation(MainActor.self)` is on for VisionNativeUI and its test target
   VisionNativeUITests**: a SwiftUI module is main-actor by intent, and this makes every
   nonisolated escape explicit. The non-UI targets stay nonisolated by default: their types
   are shared across executors by design, and inferring MainActor there would fight the
   backend's serialized actor. A further migration would need its own pass per target.
   **Strict memory safety is deferred with a reason**: `-strict-memory-safety` does not
   compile — the 6.2 model requires per-expression `unsafe` annotations across the whole
   C-interop surface (CommonCrypto/scrypt, the SQLite FFI, getaddrinfo/getifaddrs; hundreds
   of sites in ~40 files), an audit this pass does not do blind. The strict unsafe-pointer
   lint rules (item 6) carry the containment discipline; the follow-up marks the FFI's
   declarations `unsafe` file by file and then turns the flag on, debug-only.
   The `sending`, `isolated` and `@concurrent` parameter modifiers are adopted where the
   code already needed them for region reasoning; no untyped executor hop was added.

3. **Typed throws on the statement/connection path.** `SQLiteConnection`'s
   `execute/query/rows/scalar`, the private `prepared`/`run` and `applyPragmas` are
   `throws(DatabaseError)`; the closed error domain the PostgreSQL-style translation
   produces (ADR-263) is now in the signatures. `init` stays untyped at the genuinely open
   `FileManager.createDirectory` boundary, as does `readUniqueIndexNames` (an
   `NSRegularExpression` parse). `TypedThrowsTests` decodes and round-trips the typed error
   paths: SQLSTATE translation, statement reuse after a failed step (the reset/clear path),
   and the `vision:<sqlstate>:<constraint>:<message>` wire format a trigger raises.

4. **No `@unchecked Sendable` outside C-interop.** The five mutex-guarded caches named in
   the request are checked `Sendable` now: `ContextTuner.TunerState` (one `Mutex<State>`),
   `AiChatTools.ToolCache` and `AiChatTools.Context.Budget` (`Mutex` map and counter pair),
   and the private `RegexCache` (SQLText) and `QueryCache` (SQLFullText). The NSLock and the
   `@unchecked Sendable` allow comments are gone; the parse in `QueryCache.query` stays
   outside the lock. `MutexStressTests` hammers all five concurrently; the TSan job is the
   runtime witness. The remaining `// lint:allow unchecked-sendable` entries are C-interop
   types (JavaScriptCore engines, NSLock-guarded Foundation caches, the warm-up status box
   shared with TypeScript by reference), each with its written reason.

5. **Thread-safety discipline in lint.** `assumeIsolated` is strict outside test targets
   (the framework callbacks that guarantee MainActor carry per-line reasons), and
   fire-and-forget `Task {}` sites are a ratchet (`fire-and-forget-task`, 520 sites
   baseline): each new site must either annotate or drive the count down. Capture-list
   discipline stays a review rule: a regex cannot tell an escaping closure from an
   non-escaping one, and a wrong `[weak self]` in a struct context would not compile.

6. **Memory-safety containment.** `unsafeBitCast`, `unsafeDowncast`, the `Unsafe*Pointer`
   family, `assumingMemoryBound`, `bindMemory`, `withUnsafe(Bytes|MutableBytes)` and
   `@preconcurrency` are strict lint rules everywhere, VisionBackend/Persistence included:
   each surviving line carries `// lint:allow <rule> <reason>`. The raw SQLite FFI, the
   CommonCrypto/scrypt port and the getaddrinfo/getifaddrs adapters are the only unsafe
   surfaces. The `SQLITE_TRANSIENT` bitcast is consolidated into one documented constant,
   `SQLiteTransient.destructor`, stating the contract (SQLite copies the bound bytes before
   the call returns, so no Swift-owned reference outlives the binding); the analysis sandbox
   binds with it too. Every raw handle lifetime is covered by `defer` at the owning scope:
   the Scrypt buffers, the sandbox's prepare/finalize and close, and now
   `SQLiteConnection.init` — whose error path previously closed the handle manually and then
   closed it again in `deinit`, because a throwing init of a fully initialized object runs
   `deinit`. The manual close is gone; the guard branch defers its close, `deinit` owns the
   successful path's, and the handle is closed exactly once on every path.

7. **Ownership types: evaluated, not adopted.** The statement and connection wrappers are
   `final class`es by design: the O(1) statement cache (ADR-257's `#557` design) shares
   cached statements through node references inside one connection object, and `~Copyable`
   types cannot be class types in Swift 6.2, nor stored in the cache's dictionaries. Making
   the wrappers `~Copyable` structs would redesign the cache, which this ADR forbids.
   Exactly-once cleanup is enforced instead by `deinit` (connection) and the LRU eviction +
   `clearStatementCache` finalize pass (statements), with lint containing every raw pointer
   that could undermine it.

8. **A generated localization key type.** `scripts/native-strings.ts` now also emits
   `VisionNativeCore/Localization/Generated/NativeTextKey.swift`: one enum case per key in
   `apps/native/i18n-keys.txt` (4,684 cases), plus typed `Localizing.t(_:...)` and `tc(...:)`
   overloads. 3,300 call sites were converted mechanically (a lookup was rewritten only when
   its full literal matched a listed key), so the compiler now rejects a typo'd or removed
   key. The `raw-string-key` lint rule keeps raw string keys out of new code: what remains
   (232 sites) composes a key at run time — `"accounts.type.\(account.type.rawValue)"`,
   per-screen `t("suffix")` prefix helpers — where the key is data, and each needs either a
   typed case or a `// lint:allow` reason to grow. This closes ADR-252's second open item.

9. **Public-API Sendable audit.** The `public-sendable` ratchet counts every public
   struct/enum/class/actor whose declaration line does not carry an explicit `Sendable`
   conformance (416 sites baseline, all in the generated OpenAPI layer or predating this
   ADR): new public types must be `Sendable` on their declaration line or annotate
   `// lint:allow public-sendable <reason>`. The count only goes down.

10. **Switch exhaustiveness.** `default:` clauses in switches are a ratchet
    (`switch-default`, 515 baseline; `@unknown default` for system enums is excepted): the
    compiler should force exhaustiveness over the project's own enums, and each surviving
    `default:` is a candidate for removal or a `// lint:allow` naming the non-frozen system
    enum it switches over.

11. **Generics over existentials.** No blanket rule: `any Sendable` value storage
    (ToolCache) is genuine heterogeneous storage; the `ExistentialAny` upcoming feature now
    forces every other existential to be spelled `any`, which is the compiler-enforced half
    of this item, and `some P` positions surface as review findings.

12. **Ratchets target zero.** `apps/native/lint-baseline.txt` seeds the new ratchet rules at
    their current counts (`fire-and-forget-task` 520, `switch-default` 515,
    `public-sendable` 416, `raw-string-key` 233) and may only go down, like the pre-existing
    `string-literal-compare` and `any-view` ratchets. Categories that cannot honestly reach
    zero today are kept in the baseline with this ADR as the justification: fire-and-forget
    tasks are the SwiftUI idiom for UI reactions (each one is a cancellation-path audit,
    not a mechanical rewrite), and the remaining raw keys are run-time-composed.

13. **ThreadSanitizer in CI.** A separate `swift-tsan` job runs
    `swift test --package-path apps/native --sanitize=thread` (unit suites; the AppKit UI
    suite is excluded because key windows and display transactions are process-global). It
    is a distinct test configuration: the shipped release binary is untouched. Every race
    it reports is fixed before a PR is ready for review; it is the runtime backstop for the
    FFI and the Mutex/actor conversions of item 4, which static Sendable checking cannot
    see.

## Consequences

- The build fails on any warning and on any use of a banned construct; `bun
  scripts/native-lint.ts` and `bun run native:test-generators` gate the same rules locally
  and in the pre-commit hook.
- VisionNativeUI compiles as a MainActor-isolated module; adding cross-executor work there
  now reads as an explicit `nonisolated` opt-out instead of an implicit default.
- Strict memory safety stays deferred (the one flag this ADR could not adopt); the `unsafe`
  marker audit of the C-interop surface is the follow-up that unlocks it, debug-only.
- The baseline entries of item 12 are debt with a direction: down. Lower them with
  `bun scripts/native-lint.ts --update-baseline` as sites are converted.
- The TSan job is required on every Swift diff, so a CI-green PR has both the static
  (Sendable, typed throws) and the runtime (TSan) witnesses.

## Related

- [[docs/adr/252-swift-type-strictness|ADR-252]] (closed items)
- [[docs/adr/269-restart-swift-port|ADR-269]]
- [[docs/adr/270-swift-backend-in-process|ADR-270]]
- [[docs/adr/273-swift-backend-response-caches|ADR-273]]
- [[docs/adr/index|All ADRs]]

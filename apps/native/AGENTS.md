# Vision Swift app rules

Rules for changing `apps/native`. The lint, the compiler and CI enforce most of them; this file says
which, and lists what they cannot see. Reasons are in ADR-274 (language safety) and ADR-290 (how
the rules are kept).

## Before you push

```bash
swift run --package-path apps/native/Tools vision-native-lint   # seconds; needs no app build
swift test --package-path apps/native                            # macOS only
swift test --package-path apps/native/Tools
```

macOS CI is the check for `VisionNativeUI` and the app target. Without a Mac, `VisionBackend` and
the lint also build in a Linux Swift 6.2 container; report such a run as Linux, not as CI.

## Enforced

- **Compiler:** Swift 6 with complete concurrency checking; every warning is an error. The lint fails
  if a target loses these settings.
- **Strict lint rules** (no hit allowed): force unwrap, `try!`, `as!`, `fatalError`, `Any`,
  `@unchecked Sendable`, unsafe pointers, raw `Int` or `String` ids and currencies, `Double` in money
  files, `Calendar.current`, disabled tests, discarded errors, reads that hide their failure behind
  `try?`, `default:` over an enum, a comparison with a word (`== "income"`), a `Task` nobody keeps,
  `NSLock`, `AnyView`, text keys as strings, declarations nothing uses, fixed waits in tests, a public
  type that does not state whether it is `Sendable`, and more. `LintRules.swift` is the full list.
- **Ratchet lint rules** (the total may only fall): none now (ADR-303). `lint-baseline.txt` is empty.
- **Tests:** the ThreadSanitizer job runs every non-UI test.

Fix the code before you reach for an exception. When the rule is wrong for one line, write
`// lint:allow <rule> <reason>` there, with a reason that a reader can check. Remove it when the
line no longer needs it. Never raise a number in `lint-baseline.txt`, never use `--init-baseline` to
get a change through, and never disable a test to get CI green. A ratchet rule goes down with
`--update-baseline`, and is made strict at 0.

## Not enforced, so check it yourself

- **Errors.** Every failure is shown to the user, written to the log, or handled. Optional work runs in
  `DiagnosticLog.shared.attempt("what it does") { … }`, which logs the failure and goes on. "Could not
  be read" is never the same answer as "empty" or "not set". The lint refuses `try?` on a database read
  and `(try? await …) ?? []`; it does not see the other forms of `let value = try? …`.
- **Writes that belong together** are one service operation in one `session.transaction`. A model never
  undoes a first write because a second one failed.
- **Layers.** `VisionNativeUI` draws and `VisionNativeCore/Screens` holds the screen models, which
  reach data through a service protocol. `VisionBackend` holds the rules and the SQL. A view does no
  calculation with money and starts no request of its own.
- **Money and dates.** Money is `Decimal` or `PrecisionDecimal`, shown through `VisionFormat`, which also
  hides balances. Calendar days are `CalendarDay` or `PlannedDay`, computed with `PlannedDates.local`.
- **SQL.** Values are bound with `?`. Only names from a fixed list in the code go into the text.
  Decimal columns are calculated and compared with the `dec_*` functions (`sql-decimal`).
- **State.** Model exclusive states as one enum, not as several booleans.
- **Tasks.** Work that an event starts and nobody waits for is `EventTask.start { … }`. Work that has to
  stop with its owner uses `.task` or keeps its handle. A stored task is cancelled when its owner goes away, and a result that arrives late is
  checked against the current request before it is used.
- **Text.** Every string is in both `Resources/Strings/en.json` and `nl.json`, looked up by `NativeTextKey`,
  or by `NativeTextFamily` when a value chooses the text. A text can be in use while its key is nowhere.
  A message the backend writes stays English in the code and has its Dutch text in `authored.nl.json`.
- **Tests.** A bug fix has a test that fails without it. Test behaviour through the public boundary,
  not private structure. Wait for a condition (`becomesTrue`, `polled`), not for a time.
- **Parity files.** When a fix makes a recorded answer in `parity/` wrong, change the answer and add
  `"swift_divergence": "<why>"` to that step.
- **Dependencies.** The app has none. Adding one needs an ADR and the owner's approval.

## Adding a rule

When the same kind of mistake is found twice, add a rule to `LintRules.swift` with a positive case in
`NativeLintTests.swift` (a test fails without one). Start strict when you can fix every hit in the same change,
otherwise as a ratchet. The rule has to be cheap: the whole lint runs in a few seconds and adds no CI job.

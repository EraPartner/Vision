# Porting a piece

## Choose

A good first piece has recorded answers, reads no database, and has few brackets in its plan.

```bash
scripts/port_plan.py rank VisionBackend/Tax VisionBackend/Forecast
scripts/port_plan.py answers bank-import.jsonl
```

The plan counts declarations that are really used, not files. By files, the loan schedule needs 609 of them. By
declarations it is 362, and 19 after two are left out.

## Cut it off

```bash
scripts/port_plan.py piece LoanRepaymentSchedule.plan --stop PrecisionDecimal --stop JavaScriptNumberText
```

- Name a function rather than a type when you need one function.
- `--stop` what Blood has (`PrecisionDecimal`, where 28 digits are enough), what the examples have
  (`JavaScriptNumberText`), and what stays in Swift (an error type of the server, a database session).
- The plan goes by names, so it can list a method that is not used. It does not follow `init(from:)`,
  `encode(to:)`, `description` and `hash`. When the piece decodes or prints itself, read those by hand.

**Is the plan complete?** Write the piece out as Swift and let the Swift compiler say. `--swift DIR` writes one file
per module file, with only the declarations of the plan.

```bash
scripts/port_plan.py piece LoanSchedule.generate --swift /tmp/piece
swiftc -typecheck -parse-as-library -enable-bare-slash-regex -package-name v -module-name piece /tmp/piece/*.swift
```

A name that is missing is a gap in the plan or something you left out. In a cloud container without Swift, use the
image `mirror.gcr.io/library/swift:6.2-noble`; CryptoKit and other Apple frameworks do not exist there, and
`import SQLite3` needs a module map. Twelve pieces were tried this way (loan, recurrence, forecast, tax, bank
files, cost basis, CSV and others). Eleven had no error, and one lacked only CryptoKit.

## Write

One package for all pieces once the port has started, one file per area:

| File | Holds |
|---|---|
| `loan_schedule.blood` | The rules. No `needs`: no files, no clock, no database |
| `loan_schedule_tests.blood` | One test per rule |
| `corpus.blood` | Reads questions, prints answers |
| `bridge.blood` | The C function for Swift |
| `javascript.blood` | Number and text rules shared by all pieces. Copy it, do not write it again |

- Carry over the reason in a Swift comment, not the comment. Keep the names that the user or a file sees.
- Mark what other files use as `pub` and the rest as `priv`. A bare `fn` is public today.
- A function that can fail says so with `fails { ... }`. Catch by name. `catch { _ => ... }` hides failures that are
  added later, and the lint reports it.
- Use `requires` or a refined type for what the Swift comment calls "validated".

## Compare with the recorded answers

`apps/native/parity/plans/*.jsonl` holds two kinds of rows. `corpus.blood` in the example shows a program for the
first.

| Row | The program prints |
|---|---|
| `{"op": ["loan", {...}], "r": X}` | `X` |
| `{"input": ..., "result": X}`, or `error`, or `messages` | the row without `input` |

```bash
"$(scripts/blood.py path)" build -o /tmp/answers        # in the package folder
scripts/compare_corpus.py /tmp/answers planned.jsonl --op next --op step
```

The program never sees the recorded answers. `--op` limits the run to what is ported, and the result says so.

- **Differences allowed.** None, but for `forecast.jsonl`: `draws`, `hash`, `holiday` and `densify` exactly, the
  others `--close 1e-9`, and `prophet_lite` and `backtest` `--close 1e-6`. The Swift test has the same limits.
- **`returnStatistics`** in `foundations.jsonl` may differ in the last bit of a double, as in its Swift test.
- **`reports.jsonl`** is compared by words in Swift. Do the same before you call a difference an error.
- The Swift test of a corpus shows how a row becomes a call. `port_plan.py answers FILE` names it.
- The `.json` files beside `plans/` are whole requests with a database. They are for a later stage.

## Compare with Swift on new inputs

The recorded answers are inputs somebody thought of. Let the two programs disagree on others:

1. Write 1,000 or more questions with a fixed seed. Mix ordinary values with odd ones: numbers as text, `null`,
   `true`, a list, a missing key, `0`, `-1`, `1e29`, `1e-9`, `.5`, `0x10`, `inf`, a no-break space, day 31, year 0099.
   Make most of them valid, or you only compare refusals.
2. Let Swift answer them: `port_plan.py piece ... --swift DIR`, and a `main.swift` beside it that reads the questions,
   calls the entry and writes `{"op": ..., "r": answer}`.
3. `scripts/compare_corpus.py PROGRAM /tmp/extra.jsonl`.

For the loan schedule: 3,000 requests, of which 2,071 gave a schedule, and 4,000 doubles as text. The first version
in Blood had 734 wrong, though all 187 recorded answers were right. It wrote a number in a message as `5.0`, took
`true` for an empty value, and did not trim a no-break space. The version in `examples` has none wrong.

**Then break it on purpose.** Change one rule, such as half-even to half-up, and see the comparison fail. With that
change 3 of the 187 recorded answers were wrong.

These questions stay outside the repository. `apps/native/AGENTS.md` allows no new recorded answers. When one of them
shows a rule that no test has, add a test to the piece.

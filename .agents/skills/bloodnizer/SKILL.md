---
name: bloodnizer
description: Port Vision's Swift code to Blood (the programming language, .blood files) one piece at a time, or judge what a port would take. Use for planning or ordering a Swift to Blood port, writing or reviewing Blood code for Vision, checking Blood answers against the recorded ones, calling Blood from Swift, or trying a new Blood version.
---

# Swift to Blood, for Vision

Blood is a compiled language (`anomalyco/blood`). It is young: no compatibility is promised, and versions come
within days. Everything here was run with Blood **0.0.28**, on Linux.

## Before you port

**Vision has no Blood code, and porting starts only when the owner says so, in words, for that piece.** A new
Blood version, a finished task or this skill is no reason to start or to ask. Planning, answering questions,
and trials outside the repository are fine at any time.

The first piece in the app also needs, before its code:

- an ADR that supersedes ADR-280 (Xcode, XcodeGen and shell tools only) and ADR-272 (no second runtime);
- the approval that `apps/native/AGENTS.md` asks for a dependency;
- a build step inside the existing Swift job. Do not add a CI job.

## The tools

Run them from this folder. They need Python 3 and no packages, and are never part of the build or CI.

| Command | Answers |
|---|---|
| `scripts/port_plan.py rank VisionBackend/Forecast` | Which types of a folder are small enough to start with? |
| `scripts/port_plan.py piece LoanSchedule.generate` | What does this piece need, in what order, and what needs a decision? |
| `scripts/port_plan.py answers forecast.jsonl` | Which test reads these recorded answers, and which types does it call? |
| `scripts/blood.py install` | Puts the pinned compiler in `~/.cache/vision-blood` |
| `scripts/blood.py check DIR` | Does the compiler accept it, do its tests pass, is the lint empty? |
| `scripts/compare_corpus.py PROGRAM loan-schedule.jsonl` | Does it give the recorded answers? |
| `scripts/blood.py selftest` | Does this Blood version still do what this skill says? |

## Port one piece

[references/porting-a-piece.md](references/porting-a-piece.md) has the details of each step.

1. **Choose.** One function with recorded answers and few points to watch. `rank`, then `piece`.
2. **Cut it off.** Use `--stop NAME` for what Blood already has or what stays in Swift, until the plan is one
   that you can read in full. Read every declaration it lists.
3. **Decide the points in brackets** (`[30-digit money, any P]`) before you write.
   [references/swift-to-blood.md](references/swift-to-blood.md) has a paragraph for each.
4. **Write it in the order of the steps**, one Blood file per area. Start from
   [examples/loan_schedule](examples/loan_schedule), which is a real piece of Vision. `blood.py check` after each
   step, not at the end.
5. **Compare with the recorded answers.** Every row has to be right.
6. **Compare with the Swift code on new inputs.** Recorded answers are not enough: the first loan schedule in
   Blood had all 187 right, and then 734 of 3,000 generated inputs wrong.
7. **Call it from Swift**, when the owner asked for that:
   [references/calling-blood-from-swift.md](references/calling-blood-from-swift.md). The Swift version stays until
   the answers match on a Mac.

## Writing Blood

The compiler brings its own current manual. Use it for the language, and this skill for Vision:

- `$(dirname "$(scripts/blood.py path)")/share/skill/SKILL.md` and its `references/`: start here;
- `blood guide TOPIC`: `language`, `ownership`, `effects`, `testing`, `ffi`, `packages`, `traps`;
- `share/skill/std.sig` and `pkg.sig`: every public function. Search them before you write a helper.

[examples/rules](examples/rules/rules_tests.blood) shows as tests what differs from what a Swift programmer
expects, and [examples/refused.txt](examples/refused.txt) what the compiler refuses.

**Most dangerous**, because it compiles, runs and gives a wrong answer:

- `x.to_u8()`, `x.to_u64()` and the other conversions never complain. 300 becomes 44, -1 becomes the largest
  number, NaN becomes 0. Swift's `Int(x)` stops the program. Check the range first.
- `"$x"` of a double is `1.0` or `1e20`, not the text that Vision stores. Use `js_number_text`.
- `Decimal.parse` rounds away what is beyond 28 digits. Use `parse_exact` where that must not happen.
- `"$kind"` of an enum is `Kind.Weekly`. Write stored words out by hand.
- `trim`, `==` and `len` work on bytes and ASCII spaces.

## Report

- "Checked" means that `blood.py check` ended with `ok` three times. Without the compiler, say that the code
  was not compiled. Reading it does not count.
- Give the last line of `compare_corpus.py` as it is, with the operations left out and any `--close`.
- Say where it ran. Linux is not a Mac.
- A row with `swift_divergence` holds the right answer. Never change a recorded answer to fit Blood.
- Stop and ask the owner when an answer differs and the cause is not clear.

## A new Blood version

1. `BLOOD=/path/to/new/blood scripts/blood.py selftest`. It names every statement here that is no longer true.
2. Read `share/migrations/UPGRADE.md` of the new version. `blood rewrite --to X.Y.Z` previews its changes.
3. Change `VERSION` and `HASHES` in `scripts/blood.py` (from `SHA256SUMS.txt` of the release), renew
   both `package.lock` files with the new compiler (`blood pkg update`), and correct the skill.

## Origin

Adapted from [Bloodnizer](https://github.com/Yahiaashry/bloodnizer) at commit 5c6aeae (MIT, [LICENSE](LICENSE)).
Kept: the idea of a port in small, checked steps, and the start of `port_plan.py`. Replaced: the file order, which
puts every file of a Swift module in one step; the checker, which accepted code that the compiler refused; and
the general language tables, some of which no longer hold for 0.0.28.

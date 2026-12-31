#!/usr/bin/env python3
"""Does a Blood program give the recorded answers?

    compare_corpus.py PROGRAM loan-schedule.jsonl                 every row
    compare_corpus.py PROGRAM planned.jsonl --op next --op step   only these operations
    compare_corpus.py PROGRAM forecast.jsonl --op method --close 1e-9
    compare_corpus.py PROGRAM /tmp/extra.jsonl                    answers you had Swift write

PROGRAM gets one argument: a file with the chosen rows, without their answers. For each row it prints one
line: the answer as JSON. For a row {"op": [...], "r": X} that is X. For a row {"input": ..., "result": X}
(or "error", "messages") it is the row's object without "input".

The rules are the ones of the Swift parity tests: key order is free, numbers are equal when they are the same
double, text is equal when its bytes are, and nothing is rounded. --close N allows a relative difference; use
it only where the Swift test of that corpus does (ForecastParityTests.swift).

Exit code 0: every row is right. 1: a wrong, missing or extra answer. 2: nothing was compared.
Written for Vision; not from Bloodnizer.
"""

from __future__ import annotations

import argparse
import json
import subprocess
import sys
import tempfile
from collections import Counter
from pathlib import Path

PLANS = next((p / "apps/native/parity/plans" for p in Path(__file__).resolve().parents if (p / "apps/native").is_dir()), Path())


def difference(want, got, close: float, at: str = "answer") -> str | None:
    """The first place where two JSON values differ, or None."""
    if isinstance(want, bool) or isinstance(got, bool) or want is None or got is None or isinstance(want, str) or isinstance(got, str):
        same = type(want) is type(got) and want == got
    elif isinstance(want, (int, float)) and isinstance(got, (int, float)):
        a, b = float(want), float(got)
        same = a == b or abs(a - b) <= close * max(1.0, abs(a), abs(b))
    elif isinstance(want, list) and isinstance(got, list):
        if len(want) != len(got):
            return f"{at}: {len(want)} items expected, {len(got)} given"
        return next((d for i, (a, b) in enumerate(zip(want, got)) if (d := difference(a, b, close, f"{at}[{i}]"))), None)
    elif isinstance(want, dict) and isinstance(got, dict):
        if want.keys() != got.keys():
            return f"{at}: missing {sorted(want.keys() - got.keys())}, extra {sorted(got.keys() - want.keys())}"
        return next((d for k in want if (d := difference(want[k], got[k], close, f"{at}.{k}"))), None)
    else:
        same = False
    return None if same else f"{at}: expected {json.dumps(want, ensure_ascii=False)[:160]}, given {json.dumps(got, ensure_ascii=False)[:160]}"


def main() -> int:
    parser = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    parser.add_argument("program")
    parser.add_argument("corpus")
    parser.add_argument("--op", action="append", default=[], help="only rows of this operation; may repeat")
    parser.add_argument("--close", type=float, default=0.0, metavar="N", help="allowed relative difference")
    parser.add_argument("--show", type=int, default=5, metavar="N", help="wrong rows to print")
    args = parser.parse_args()

    if not Path(args.program).is_file():
        print(f"Nothing compared: no program {args.program}. Did `blood build` succeed?", file=sys.stderr)
        return 2
    corpus = Path(args.corpus)
    if not corpus.exists():
        corpus = PLANS / args.corpus
    rows = [json.loads(line) for line in corpus.read_text(encoding="utf-8").split("\n") if line.strip()]
    recorded = len(rows)
    if args.op:
        rows = [row for row in rows if isinstance(row.get("op"), list) and row["op"][0] in args.op]
    if not rows:
        print(f"Nothing compared: no such rows in {corpus} ({recorded} rows).", file=sys.stderr)
        return 2

    def expected(row: dict):
        return row["r"] if "op" in row else {k: v for k, v in row.items() if k not in ("input", "swift_divergence")}

    with tempfile.TemporaryDirectory() as folder:
        questions = Path(folder) / "questions.jsonl"
        with questions.open("w", encoding="utf-8") as out:
            for row in rows:
                out.write(json.dumps({"op": row["op"]} if "op" in row else {"input": row["input"]}, ensure_ascii=False) + "\n")
        run = subprocess.run([str(Path(args.program).resolve()), str(questions)], capture_output=True)
    lines = run.stdout.decode("utf-8", "replace").split("\n")
    if lines[-1] == "":
        lines.pop()

    wrong: list[tuple[int, dict, str]] = []
    counts: Counter[str] = Counter()
    for number, row in enumerate(rows):
        operation = row["op"][0] if "op" in row else "input"
        if number >= len(lines):
            problem = "no answer: the program stopped before this row"
        else:
            try:
                problem = difference(expected(row), json.loads(lines[number]), args.close)
            except ValueError:
                problem = f"not JSON: {lines[number][:160]}"
        counts[f"{operation} {'wrong' if problem else 'right'}"] += 1
        if problem:
            wrong.append((number, row, problem))

    for number, row, problem in wrong[: args.show]:
        print(f"row {number + 1}: {problem}\n  question {json.dumps(row.get('op', row.get('input')), ensure_ascii=False)[:300]}")
        if "swift_divergence" in row:
            print(f"  this answer was changed for Swift, on purpose: {row['swift_divergence'][:300]}")
    extra = len(lines) - len(rows)
    if extra > 0:
        print(f"{extra} lines more than there are rows")
    if run.returncode:
        print(f"the program ended with code {run.returncode}: {run.stderr.decode('utf-8', 'replace').strip()[:600]}")
    by_operation = ", ".join(f"{name} {count}" for name, count in sorted(counts.items()))
    print(f"{len(rows) - len(wrong)} of {len(rows)} rows right in {corpus.name} (file has {recorded}): {by_operation}")
    if args.close:
        print(f"allowed relative difference: {args.close}")
    return 1 if wrong or extra > 0 or run.returncode else 0


if __name__ == "__main__":
    sys.exit(main())

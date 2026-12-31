#!/usr/bin/env python3
"""The pinned Blood compiler, and what "checked" means here.

    blood.py install          download the pinned release for this machine and check it against its known hash
    blood.py check DIR        `blood check`, `blood test` and `blood lint` of one package
    blood.py selftest         does this compiler still do what the skill says? (about 10 seconds)
    blood.py path             the compiler's path, for: "$(python3 blood.py path)" build -o out

`check` and `selftest` never pass without a compiler: they end with code 3. No script can tell by reading that
Blood code compiles.

To try another version: BLOOD=/path/to/blood blood.py selftest. Then change VERSION, HASHES and what the skill
says about the lines that failed.

Written for Vision. It replaces audit_blood.py of Bloodnizer, which looked for text patterns.
"""

from __future__ import annotations

import hashlib
import os
import platform
import re
import shutil
import subprocess
import sys
import tarfile
import tempfile
import urllib.request
from concurrent.futures import ThreadPoolExecutor
from pathlib import Path

VERSION = "0.0.28"
HASHES = {
    "linux-x86_64": "6722f48ec0407017595c0539682077132385607710f1657e3766884a6483365b",
    "linux-arm64": "657610f36a2c0b04148a651f2f1308f58ef304e11f2991a4b7e0ad2207db1bce",
    "macos-arm64": "67037f4b13d6e8eacfd9f320dac2a02f9f6fe393263bed06d02ba281db2d9ee1",
}
SOURCE = "https://github.com/anomalyco/blood/releases/download/v{0}/blood-{0}-{1}.tar.gz"
HOME = Path.home() / ".cache" / "vision-blood" / VERSION
SKILL = Path(__file__).resolve().parents[1]
NO_COMPILER = 3


def compiler() -> str | None:
    """The compiler to use: $BLOOD, the installed pinned one, or one on PATH with the pinned version."""
    if chosen := os.environ.get("BLOOD"):
        return chosen
    if (HOME / "blood").is_file():
        return str(HOME / "blood")
    found = shutil.which("blood")
    if found and f"blood {VERSION} " in subprocess.run([found, "--version"], capture_output=True, text=True).stdout + " ":
        return found
    return None


def run(*arguments: str, folder: Path) -> tuple[int, str]:
    done = subprocess.run([compiler() or "blood", *arguments], cwd=folder, capture_output=True, text=True, timeout=300)
    lines = (done.stdout + done.stderr).split("\n")
    return done.returncode, "\n".join(line for line in lines if line.strip() and not line.startswith("query-v2"))


def install() -> int:
    if (HOME / "blood").is_file():
        print(f"Blood {VERSION} is already in {HOME}")
        return 0
    system = {"Darwin": "macos", "Linux": "linux"}.get(platform.system(), platform.system())
    machine = {"aarch64": "arm64", "AMD64": "x86_64"}.get(platform.machine(), platform.machine())
    target = f"{system}-{machine}"
    if target not in HASHES:
        print(f"No pinned Blood release for {target}", file=sys.stderr)
        return NO_COMPILER
    with urllib.request.urlopen(SOURCE.format(VERSION, target), timeout=120) as answer:
        data = answer.read()
    if hashlib.sha256(data).hexdigest() != HASHES[target]:
        print("The download is not the file that was pinned. Nothing was installed.", file=sys.stderr)
        return 1
    HOME.parent.mkdir(parents=True, exist_ok=True)
    with tempfile.TemporaryDirectory(dir=HOME.parent) as folder:
        archive = Path(folder) / "blood.tar.gz"
        archive.write_bytes(data)
        out = Path(folder) / "out"
        with tarfile.open(archive) as tar:
            tar.extractall(out, filter="data")
        next(p for p in [out, *out.iterdir()] if (p / "blood").is_file()).rename(HOME)
    print(f"Blood {VERSION} is in {HOME}")
    return 0


def check(folder: Path) -> int:
    if not (folder / "package.blood").is_file():
        print(f"{folder} has no package.blood", file=sys.stderr)
        return 2
    if "deps:" in (folder / "package.blood").read_text() and not (folder / "package.lock").is_file():
        code, text = run("pkg", "lock", folder=folder)
        print(text)
        if code:
            return 1
    failed = False
    for verb in ("check", "test", "lint"):
        code, text = run(verb, folder=folder)
        # `lint` answers 0 with findings too, and `test` answers 2 when there is no test at all.
        bad = code != 0 or verb == "lint" and "0 lint findings" not in text
        failed = failed or bad
        print(f"{'FAILED' if bad else 'ok'}  blood {verb}\n{text}" if bad else f"ok  blood {verb}")
    return 1 if failed else 0


def refused(case: tuple[str, str, str]) -> str | None:
    """None when the compiler refuses the text with this code, else what happened."""
    name, code, body = case
    with tempfile.TemporaryDirectory() as folder:
        place = Path(folder)
        (place / "package.blood").write_text('Package { name: "r", version: "0.1.0" }\n')
        (place / "r.blood").write_text("namespace r\n" + body)
        status, text = run("check", folder=place)
    if status == 0:
        return f"{name}: is accepted now"
    if code not in text:
        return f"{name}: refused for another reason than {code}\n    " + "\n    ".join(text.split("\n")[:4])
    return None


def selftest() -> int:
    failures: list[str] = []
    print(run("--version", folder=SKILL)[1])
    with tempfile.TemporaryDirectory() as folder:
        for name in ("rules", "loan_schedule"):
            copy = Path(shutil.copytree(SKILL / "examples" / name, Path(folder) / name))
            print(f"examples/{name}")
            if check(copy):
                failures.append(f"examples/{name}")
        program = Path(folder) / "answers"
        code, text = run("build", "-o", str(program), folder=Path(folder) / "loan_schedule")
        corpus = subprocess.run([sys.executable, str(SKILL / "scripts/compare_corpus.py"), str(program), "loan-schedule.jsonl"])
        if code or corpus.returncode:
            failures.append(f"loan schedule answers\n{text if code else ''}")
    source = (SKILL / "examples/refused.txt").read_text(encoding="utf-8")
    parts = re.split(r"^#### (.+) \| (.+)\n", source, flags=re.M)[1:]
    cases = list(zip(parts[::3], parts[1::3], parts[2::3]))
    with ThreadPoolExecutor(4) as pool:
        wrong = [problem for problem in pool.map(refused, cases) if problem]
    print(f"examples/refused.txt: {len(cases) - len(wrong)} of {len(cases)} refused as written")
    failures += wrong
    for failure in failures:
        print(f"FAILED  {failure}")
    print("The skill does not match this compiler." if failures else "The skill matches this compiler.")
    return 1 if failures or not cases else 0


def main() -> int:
    os.environ.setdefault("BLOOD_CPU", "generic")
    match sys.argv[1:]:
        case ["install"]:
            return install()
        case ["path"] | ["selftest"] | ["check", _] if compiler() is None:
            print(f"Not checked: there is no Blood {VERSION} here. Run `blood.py install` first.", file=sys.stderr)
            return NO_COMPILER
        case ["path"]:
            print(compiler())
            return 0
        case ["check", folder]:
            return check(Path(folder).resolve())
        case ["selftest"]:
            return selftest()
    print(__doc__)
    return 2


if __name__ == "__main__":
    sys.exit(main())

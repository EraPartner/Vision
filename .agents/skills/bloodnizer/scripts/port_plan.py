#!/usr/bin/env python3
"""What one piece of Vision's Swift code needs, in the order to port it.

Swift files of one module see each other without an import, so an order made from `import` lines puts every
file in the first step. Whole files do not work either: most backend files reach most others. This script
follows the declarations a piece really uses, one function at a time.

    port_plan.py piece LoanSchedule.generate        what it needs, in order, with lines and points to watch
    port_plan.py piece Recurrence PlannedMatching   whole types (every member)
    port_plan.py piece LoanSchedule.generate --stop BackendHTTPError
                                                    treat a name as already there or replaced
    port_plan.py piece LoanSchedule.generate --swift DIR
                                                    write the piece as Swift, to compile it on its own
    port_plan.py rank VisionBackend/Forecast        entry types of a folder, smallest piece first
    port_plan.py answers [loan-schedule.jsonl]      recorded answers, their tests and the types these name

It reads names, not types: a method counts as used when its type is in the piece and its name is called
somewhere in the piece. So it lists a little too much rather than too little. Not followed: Codable's
`init(from:)` and `encode(to:)`, and what the system calls by itself (`description`, `hash`).

Descends from inventory.py of Bloodnizer (MIT, ../LICENSE); the Swift analysis is new.
"""

from __future__ import annotations

import argparse
import json
import re
import sys
from collections import Counter, defaultdict
from dataclasses import dataclass, field
from pathlib import Path

SCRIPT = Path(__file__).resolve()
SEES = {
    "VisionNativeCore": ("VisionNativeCore",),
    "VisionBackend": ("VisionBackend", "VisionNativeCore"),
    "VisionNativeUI": ("VisionNativeUI", "VisionNativeCore"),
}
TYPE_WORDS = {"struct", "class", "enum", "actor", "protocol", "extension"}
VALUE_WORDS = {"func", "var", "let", "case", "init", "subscript", "typealias", "associatedtype", "deinit"}
MODIFIERS = {
    "public", "package", "internal", "open", "final", "static", "nonisolated", "indirect", "mutating", "nonmutating",
    "override", "convenience", "required", "lazy", "weak", "unowned", "isolated", "borrowing", "consuming", "private",
    "fileprivate", "prefix", "infix", "postfix", "unsafe",
}
TOKEN = re.compile(r"[A-Za-z_][A-Za-z0-9_]*|`\w+`|[0-9](?:\w|\.(?=\d))*|\.\.[.<]|[{}()\[\]:.,@?!;\"]|\n|[-+*/%<>=&|^~]+|\S")
OPERATOR = re.compile(r"[-+*/%<>=&|^~!]+$")
SPECIAL = re.compile(r"//|/\*|#*\"|[()]|(?<=[(\[,=:?] )/(?=[^\s/*=])(?:\\.|[^/\\\n])+/|(?<=[(\[])/(?=[^\s/*=])(?:\\.|[^/\\\n])+/")

# System protocols whose members the system calls: a type with one of them keeps all its members.
CALLED_BY_SYSTEM = {
    "Decoder", "KeyedDecodingContainerProtocol", "UnkeyedDecodingContainer", "SingleValueDecodingContainer", "Encoder",
    "Sequence", "IteratorProtocol", "Collection", "RandomAccessCollection", "AsyncSequence", "AsyncIteratorProtocol",
    "TextOutputStream", "OptionSet",
}

# What needs a decision before Blood is written. Each label has a paragraph in references/swift-to-blood.md.
WATCH: list[tuple[str, re.Pattern[str]]] = [
    ("any P", re.compile(r"\bany\s+(?!Error\b)[A-Z]\w*")),
    ("class", re.compile(r"\b(?:class|actor)\s+[A-Z]\w*|@Observable\b")),
    ("stored closure", re.compile(r"@escaping\b|\b(?:let|var)\s+\w+\s*:\s*\(*(?:@Sendable\s*)?\([^)=]*\)\s*(?:async\s*)?(?:throws(?:\([^)]*\))?\s*)?->")),
    ("async", re.compile(r"\basync\b|\bawait\b|\bTask\s*[{.(]")),
    ("lock", re.compile(r"\bMutex\s*[<(]|\bAtomic\s*[<(]")),
    ("SQLite", re.compile(r"\bsqlite3_\w+|\bsession\s*\.\s*\w+\s*\(")),
    ("30-digit money", re.compile(r"\bPrecisionDecimal\b|\bExactInteger\b|\bExactDecimal\b")),
    ("Decimal", re.compile(r"\bDecimal\b")),
    ("double", re.compile(r"\bDouble\b")),
    ("whole numbers", re.compile(r"\bInt\s*\(|\s[/%]\s")),
    ("math library", re.compile(r"(?<!\.)\b(?:pow|exp|log|log2|log10|sin|cos|tan|atan2?|tanh|erf)\s*\(")),
    ("dates", re.compile(r"\b(?:Date|DateFormatter|ISO8601DateFormatter|Calendar|TimeZone|DateComponents)\b")),
    ("characters", re.compile(r"\bCharacter\b|\.is(?:Letter|Number|Whitespace)\b|\.unicodeScalars\b|\.(?:lower|upper)cased\(|\bString\.Index\b|\.prefix\(|\.dropFirst\(")),
    ("text order", re.compile(r"\.localized\w*Compare|\.sorted\b|\.compare\(")),
    ("Regex", re.compile(r"\bRegex\b|\bNSRegularExpression\b|\.regularExpression\b|\.(?:first|whole|prefix)Match\b")),
    ("network", re.compile(r"\bURLSession\b|\bURLRequest\b")),
    ("crypto", re.compile(r"\bAES\b|\bSHA256\b|\bHKDF\b|\bCCKeyDerivationPBKDF\b|\bSecRandomCopyBytes\b")),
    ("files", re.compile(r"\bFileManager\b|\bFileHandle\b")),
    ("Codable", re.compile(r"\bJSON(?:Encoder|Decoder|Serialization)\b|\b(?:Cod|Decod|Encod)able\b")),
    ("operator", re.compile(r"\bfunc\s*[-+*/%<>=&|^~]+\s*[<(]")),
    ("subscript", re.compile(r"\bsubscript\s*[<(]")),
    ("associated type", re.compile(r"\bassociatedtype\b")),
    ("dictionary order", re.compile(r"\bfor\s*\(\s*\w+\s*,\s*\w+\s*\)\s*in\b(?!.*(?:enumerated|zip))")),
]


def fail(message: str) -> None:
    sys.exit("error: " + message)


def repository(start: Path) -> Path:
    for folder in [start, *start.parents]:
        if (folder / "apps/native/Package.swift").is_file():
            return folder
    fail("no Vision checkout above " + str(start))
    raise AssertionError


def code_only(text: str) -> str:
    """Blanks comments and the fixed parts of strings, keeps the code inside `\\( )` and every line break."""
    out: list[str] = []
    n = len(text)

    def string(at: int) -> int:
        hashes = 0
        while text[at] == "#":
            hashes, at = hashes + 1, at + 1
        quote = '"""' if text.startswith('"""', at) else '"'
        at += len(quote)
        marks = re.compile(re.escape(quote + "#" * hashes) + r"|\\" + "#" * hashes + r"(\()?|\n")
        out.append(' "" ')
        while hit := marks.search(text, at):
            at = hit.end()
            if hit.group() == "\n":
                out.append("\n")
                if quote == '"':
                    return at
            elif hit.group(1):
                out.append(" ( ")
                at = code(at, True)
                out.append(" ) ")
            elif hit.group().startswith("\\"):
                if text[at:at + 1] == "\n":  # a line that goes on in a multi-line string
                    out.append("\n")
                at += 1
            else:
                return at
        return n

    def code(at: int, inside: bool = False) -> int:
        depth = 0
        while hit := SPECIAL.search(text, at):
            mark = hit.group()
            out.append(text[at:hit.start()])
            at = hit.end()
            if mark == "//":
                at = text.find("\n", at)
                if at < 0:
                    return n
            elif mark == "/*":
                level = 1
                while level and (part := re.compile(r"/\*|\*/|\n").search(text, at)):
                    at = part.end()
                    if part.group() == "\n":
                        out.append("\n")
                    else:
                        level += 1 if part.group() == "/*" else -1
            elif mark.endswith('"') and mark.strip("#") == '"':
                at = string(hit.start())
            elif mark.startswith("/"):  # a regex literal
                out.append(' "" ')
            else:
                if inside and mark == ")" and depth == 0:
                    return at
                depth += 1 if mark == "(" else -1
                out.append(mark)
        out.append(text[at:])
        return n

    code(0)
    return "".join(out)


@dataclass(eq=False)
class Declaration:
    """A type with its stored properties and cases, or one member, or one top-level function."""

    file: "SwiftFile"
    owner: str  # "" at the top level; "LoanSchedule.Config" for a nested type's member
    name: str
    kind: str
    first: int
    last: int
    tokens: list[tuple[str, int]] = field(default_factory=list)
    hidden: bool = False
    header: str = ""
    end: int = 0  # the line of a type's closing brace
    inside: "Declaration | None" = None  # the type or extension a member is written in

    @property
    def path(self) -> str:
        return f"{self.owner}.{self.name}" if self.owner else self.name

    @property
    def is_type(self) -> bool:
        return self.kind in TYPE_WORDS or self.kind == "typealias"


@dataclass(eq=False)
class SwiftFile:
    path: Path
    rel: str
    target: str
    text: list[str]
    declarations: list[Declaration] = field(default_factory=list)
    imports: list[str] = field(default_factory=list)


def parse(path: Path, rel: str) -> SwiftFile:
    source = path.read_text(encoding="utf-8")
    file = SwiftFile(path, rel, rel.split("/")[0], source.split("\n"))
    tokens: list[tuple[str, int]] = []
    line = 1
    for t in TOKEN.findall(code_only(source)):
        if t == "\n":
            line += 1
        tokens.append((t, line))
    words = [t for t, _ in tokens]
    n = len(words)

    def begins(at: int) -> int:
        """Back over the attributes and modifiers of the declaration whose keyword is at `at`."""
        while at:
            back = at - 1
            while back >= 0 and words[back] == "\n":
                back -= 1
            if back < 0:
                break
            if words[back] in MODIFIERS or (words[back] == "class" and words[at] in ("func", "var")):
                at = back
            elif words[back] == ")":
                depth, start = 1, back - 1
                while start >= 0 and depth:
                    depth += {")": 1, "(": -1}.get(words[start], 0)
                    start -= 1
                if start >= 1 and words[start - 1] == "@":
                    at = start - 1
                elif words[start] in MODIFIERS:  # private(set)
                    at = start
                else:
                    break
            elif back and words[back - 1] == "@":
                at = back - 1
            else:
                break
        return at

    def body(at: int, owner: str, inside: Declaration | None, protocol: bool) -> int:
        """Reads the declarations from `at` to the closing brace of `owner`."""
        current: Declaration | None = None  # the member being read
        parens = braces = 0
        start = at

        def close(end: int) -> None:
            if current is not None:
                current.tokens += tokens[start:end]
                last = end - 1
                while last > start and words[last] == "\n":
                    last -= 1
                current.last = tokens[last][1]

        while at < n:
            t = words[at]
            if t in "([":
                parens += 1
            elif t in ")]":
                parens -= 1
            elif t == "{":
                braces += 1
            elif t == "}":
                if braces == 0:
                    close(at)
                    return at + 1
                braces -= 1
            elif parens == 0 and braces == 0 and words[at - 1:at] != ["."]:
                following = words[at + 1] if at + 1 < n else ""
                if t in TYPE_WORDS and (re.match(r"[A-Z]", following) or (t, following) == ("extension", "[")):
                    begin = begins(at)
                    close(begin)
                    name, j = following, at + 2
                    if following == "[":  # `extension [Double]`
                        name = "".join(words[at + 1:words.index("{", at)])
                    while words[j:j + 1] == ["."]:
                        name, j = f"{name}.{words[j + 1]}", j + 2
                    if words[j:j + 1] == ["?"]:  # `extension WireValue?` adds to Optional, not to WireValue
                        name += "?"
                    while words[j] != "{":
                        j += 1
                    full = name if t == "extension" else (f"{owner}.{name}" if owner else name)
                    parent, _, leaf = full.rpartition(".")
                    node = Declaration(file, parent, leaf, t, tokens[begin][1], tokens[j][1])
                    node.hidden = bool({"private", "fileprivate"} & set(words[begin:at]))
                    node.tokens = tokens[at:j]
                    node.header = " ".join(w for w in words[begin:j] if w != "\n")
                    file.declarations.append(node)
                    at = body(j + 1, full, node, t == "protocol")
                    node.end = tokens[at - 1][1]
                    start, current = at, None
                    continue
                if t in VALUE_WORDS and not (t == "case" and not owner):
                    begin = begins(at)
                    close(begin)
                    start = begin
                    name = t if t in ("init", "subscript", "deinit") else following.strip("`")
                    if t in ("let", "var") and following == "(":
                        name = "(tuple)"
                    prefix = set(words[begin:at])
                    # Is it stored? A `{` before the line ends, with no `=` before it, opens a computed property.
                    stored = protocol or t in ("case", "associatedtype")
                    if t in ("let", "var") and owner and not (prefix & {"static", "class"}):
                        j, depth, seen = at, 0, False
                        while j < n and not (words[j] == "\n" and depth == 0 and words[j - 1] not in (":", "=", ",")):
                            if words[j] == "{" and depth == 0:
                                seen = words[j + 1:j + 3] != [] and not seen
                                k = j + 1
                                while words[k] == "\n":
                                    k += 1
                                stored = stored or words[k] in ("didSet", "willSet")
                                break
                            if words[j] == "=" and depth == 0:
                                stored = True
                            depth += {"(": 1, "[": 1, ")": -1, "]": -1}.get(words[j], 0)
                            j += 1
                        else:
                            stored = True
                    if stored and inside is not None:
                        node = Declaration(file, owner, name, "stored", tokens[begin][1], tokens[at][1])
                    else:
                        node = Declaration(file, owner, name, t, tokens[begin][1], tokens[at][1])
                    node.hidden = bool({"private", "fileprivate"} & prefix) and "(" not in words[begin:at]
                    node.inside = inside
                    file.declarations.append(node)
                    current = node
                elif t == "import" and not owner:
                    file.imports.append(following)
            at += 1
        close(at)
        return at

    body(0, "", None, False)
    return file


class Code:
    def __init__(self, root: Path) -> None:
        self.root = root
        base = root / "apps/native/Sources"
        self.files = [parse(p, p.relative_to(base).as_posix()) for t in SEES for p in sorted((base / t).rglob("*.swift"))]
        self.types: dict[str, list[Declaration]] = defaultdict(list)  # by full path, extensions apart
        self.extensions: dict[str, list[Declaration]] = defaultdict(list)
        self.members: dict[str, dict[str, list[Declaration]]] = defaultdict(lambda: defaultdict(list))
        self.globals: dict[str, list[Declaration]] = defaultdict(list)
        for file in self.files:
            for d in file.declarations:
                if d.kind == "extension":
                    self.extensions[d.path].append(d)
                elif d.is_type:
                    self.types[d.path].append(d)
                elif d.owner:
                    self.members[d.owner][d.name].append(d)
                else:
                    self.globals[d.name].append(d)

    @staticmethod
    def seen_from(file: SwiftFile, found: list[Declaration]) -> list[Declaration]:
        own = [d for d in found if d.file is file]
        if own:
            return own
        open_ = [d for d in found if not d.hidden]
        for target in SEES[file.target]:
            hits = [d for d in open_ if d.file.target == target]
            if hits:
                return hits
        return []

    def type_named(self, name: str, owner: str, file: SwiftFile) -> list[Declaration]:
        """The type a bare name means inside `owner`: the innermost nested one, then a top-level one."""
        scope = owner
        while True:
            hits = self.seen_from(file, self.types.get(f"{scope}.{name}" if scope else name, []))
            if hits or not scope:
                return hits
            scope = scope.rpartition(".")[0]


@dataclass
class Uses:
    types: set[str] = field(default_factory=set)
    names: set[str] = field(default_factory=set)  # called through a dot
    bare: set[str] = field(default_factory=set)
    exact: set[tuple[str, str]] = field(default_factory=set)  # Type.member
    globals: list[Declaration] = field(default_factory=list)


class Piece:
    def __init__(self, code: Code, stop: set[str]) -> None:
        self.code, self.stop = code, stop
        self.uses: dict[Declaration, Uses] = {}
        self.types: set[str] = set()
        self.found: dict[Declaration, None] = {}
        self.queue: list[Declaration] = []
        self.names: dict[str, None] = {}
        self.stopped: set[str] = set()
        self.exact: set[tuple[str, str]] = set()
        self.bare_in: dict[str, set[str]] = defaultdict(set)

    def read(self, d: Declaration) -> Uses:
        uses = Uses()
        words = [t for t, _ in d.tokens if t != "\n"]
        scope = d.path if d.is_type or d.kind == "extension" else d.owner
        for i, t in enumerate(words):
            before = words[i - 1] if i else ""
            after = words[i + 1] if i + 1 < len(words) else ""
            if OPERATOR.match(t) and t not in ("=", "->", "&"):
                uses.names.add(t)
                continue
            if t == "[" and re.match(r"[\w`)\]?!]", before[-1:]):
                uses.names.add("subscript")
            if not (t[0].isalpha() or t[0] in "_`"):
                continue
            t = t.strip("`")
            if before == "." and not (i > 1 and words[i - 2] in SEES):
                uses.names.add(t)
                continue
            if after == ":" and before in ("(", ",", ""):
                continue  # an argument label
            if t == "Self" or t in ("self",):
                if after == "(" or words[i + 1:i + 3] == [".", "init"]:
                    uses.exact.add((d.owner, "init"))
                continue
            hits = self.code.type_named(t, scope, d.file)
            if hits:
                path, j = hits[0].path, i
                while words[j + 1:j + 2] == ["."] and j + 2 < len(words):
                    inner = f"{path}.{words[j + 2]}"
                    if not self.code.seen_from(d.file, self.code.types.get(inner, [])):
                        break
                    uses.types.add(path)
                    path, j = inner, j + 2
                uses.types.add(path)
                following = words[j + 1:j + 3]
                if following[:1] == ["."] and len(following) == 2:
                    uses.exact.add((path, following[1]))
                elif following[:1] == ["("]:
                    uses.exact.add((path, "init"))
            else:
                uses.bare.add(t)
                if after != ":":
                    uses.globals += self.code.seen_from(d.file, self.code.globals.get(t, []))
        return uses

    def add(self, d: Declaration) -> None:
        if d in self.found:
            return
        if d.path in self.stop or d.owner in self.stop or d.name in self.stop and not d.owner:
            self.stopped.add(d.path)
            return
        self.found[d] = None
        self.queue.append(d)
        self.uses[d] = self.read(d)
        if d.is_type and CALLED_BY_SYSTEM & {t for t, _ in d.tokens}:
            self.exact |= {(d.path, name) for name in self.code.members.get(d.path, {})}

    def add_type(self, path: str, file: SwiftFile) -> None:
        if path in self.stop:
            self.stopped.add(path)
            return
        for d in self.code.seen_from(file, self.code.types.get(path, [])):
            self.add(d)
        if path in self.types:
            return
        self.types.add(path)
        for name, members in self.code.members.get(path, {}).items():
            for member in members:
                if member.kind == "stored":
                    self.add(member)

    def whole(self, path: str) -> None:
        for d in self.code.types.get(path, []):
            self.add(d)
        self.types.add(path)
        for owner in [o for o in self.code.members if o == path or o.startswith(path + ".")]:
            self.types.add(owner)
            for members in self.code.members[owner].values():
                for member in members:
                    self.add(member)

    def called(self, owner: str, name: str) -> bool:
        """Whether something in the piece calls this member."""
        return (owner, name) in self.exact or name in self.names or (name in self.bare_in.get(owner.split(".")[0], ()))

    def grow(self) -> None:
        """Until nothing new turns up: a member is in when its type is in and its name is called."""
        outside = {o for o in self.code.members if o not in self.code.types}  # extensions of system types
        while self.queue:
            while self.queue:
                d = self.queue.pop()
                uses = self.uses[d]
                for path in uses.types:
                    self.add_type(path, d.file)
                self.exact |= uses.exact
                self.names.update(dict.fromkeys(uses.names))
                if d.owner:
                    self.bare_in[d.owner.split(".")[0]] |= uses.bare
                for g in uses.globals:
                    self.add(g)
            targets = {d.file.target for d in self.found}
            sees = {s for t in targets for s in SEES[t]}
            for owner in list(self.types | outside):
                for name, members in self.code.members.get(owner, {}).items():
                    if not self.called(owner, name):
                        continue
                    for member in members:
                        if member not in self.found and member.file.target in sees and not self.coding(member):
                            if owner in outside and not self.fits(member):
                                continue
                            self.add(member)

    def fits(self, member: Declaration) -> bool:
        """Whether an addition to a system type can be meant: `extension Optional where Wrapped == Row` needs Row."""
        if member.hidden or member.inside and member.inside.hidden:
            if member.file not in {d.file for d in self.found}:
                return False
        named = {t for t, _ in member.inside.tokens} & set(self.code.types) if member.inside else set()
        return named <= {path.split(".")[-1] for path in self.types} | self.types

    @staticmethod
    def coding(d: Declaration) -> bool:
        words = [t for t, _ in d.tokens if t != "\n"]
        if d.name not in ("init", "encode"):
            return False
        at = words.index(d.name)
        return words[at + 1:at + 4] in (["(", "from", "decoder"], ["(", "to", "encoder"])

    def links(self) -> dict[Declaration, set[Declaration]]:
        by_name: dict[str, list[Declaration]] = defaultdict(list)
        by_type: dict[str, list[Declaration]] = defaultdict(list)
        for d in self.found:
            if d.is_type:
                by_type[d.path].append(d)
            elif d.owner:
                by_name[d.name].append(d)
        result: dict[Declaration, set[Declaration]] = {}
        for d, uses in self.uses.items():
            out = {o for path in uses.types for o in by_type.get(path, ())} | {g for g in uses.globals if g in self.found}
            for name in uses.names | uses.bare | {n for _, n in uses.exact}:
                for o in by_name.get(name, ()):
                    direct = (o.owner, name) in uses.exact
                    same = name in uses.bare and o.owner.split(".")[0] == (d.owner or d.path).split(".")[0]
                    if direct or same or (name in uses.names and not any(n == name for _, n in uses.exact)):
                        out.add(o)
            if d.owner:
                out |= set(by_type.get(d.owner, ()))
            result[d] = out - {d}
        return result

    def order(self) -> list[list[list[Declaration]]]:
        """Steps, leaves first. A group inside a step is declarations that need each other."""
        links = self.links()
        # A stored property belongs to its type: port them as one.
        home: dict[Declaration, Declaration] = {}
        for d in self.found:
            home[d] = d
            if d.kind == "stored":
                home[d] = next((t for t in self.found if t.is_type and t.path == d.owner), d)
        needs: dict[Declaration, set[Declaration]] = defaultdict(set)
        for d, others in links.items():
            needs[home[d]] |= {home[o] for o in others} - {home[d]}
        nodes = list(dict.fromkeys(home.values()))
        index: dict[Declaration, int] = {}
        low: dict[Declaration, int] = {}
        group: dict[Declaration, int] = {}
        groups: list[list[Declaration]] = []
        stack: list[Declaration] = []
        for root in nodes:  # Tarjan, without recursion
            if root in index:
                continue
            index[root] = low[root] = len(index)
            stack.append(root)
            work = [(root, iter(needs[root]))]
            while work:
                node, others = work[-1]
                for o in others:
                    if o not in index:
                        index[o] = low[o] = len(index)
                        stack.append(o)
                        work.append((o, iter(needs[o])))
                        break
                    if o not in group:
                        low[node] = min(low[node], index[o])
                else:
                    work.pop()
                    if work:
                        low[work[-1][0]] = min(low[work[-1][0]], low[node])
                    if low[node] == index[node]:
                        members: list[Declaration] = []
                        while not members or members[-1] is not node:
                            members.append(stack.pop())
                            group[members[-1]] = len(groups)
                        groups.append(members)
        level: list[int] = []
        for number, members in enumerate(groups):
            below = {group[o] for m in members for o in needs[m]} - {number}
            level.append(1 + max((level[b] for b in below), default=0))
        steps: list[list[list[Declaration]]] = [[] for _ in range(max(level, default=0))]
        for number, members in enumerate(groups):
            steps[level[number] - 1].append(sorted(members, key=lambda d: (d.file.rel, d.first)))
        return [sorted(s, key=lambda g: (g[0].file.rel, g[0].first)) for s in steps]


def watch(piece: Piece, d: Declaration) -> list[str]:
    parts = [d] + ([m for m in piece.found if m.kind == "stored" and m.owner == d.path] if d.is_type else [])
    text = "\n".join(" ".join(t for t, _ in p.tokens) for p in parts)
    return [label for label, pattern in WATCH if pattern.search(text)]


def lines_of(d: Declaration) -> int:
    return d.last - d.first + 1


def entries(code: Code, names: list[str], piece: Piece) -> list[Declaration]:
    roots: list[Declaration] = []
    for name in names:
        owner, _, member = name.rpartition(".")
        if name in code.types:
            piece.whole(name)
            roots += code.types[name]
        elif code.members.get(owner, {}).get(member):
            piece.add_type(owner, code.members[owner][member][0].file)
            for d in code.members[owner][member]:
                piece.add(d)
                roots.append(d)
        elif name in code.globals:
            for d in code.globals[name]:
                piece.add(d)
                roots.append(d)
        else:
            near = [p for p in code.types if name.split(".")[0].lower() in p.lower()][:8]
            fail(f"nothing named {name}" + (f"; near it: {', '.join(near)}" if near else ""))
    piece.grow()
    return roots


def answers_for(root: Path) -> dict[str, dict[str, str]]:
    """Recorded answers -> the test that replays them -> the code of that test."""
    folder = root / "apps/native/parity"
    names = [p.name for p in sorted(folder.glob("*.json"))] + [p.name for p in sorted((folder / "plans").glob("*.jsonl"))]
    found: dict[str, dict[str, str]] = {name: {} for name in names}
    for test in sorted((root / "apps/native/Tests").rglob("*.swift")):
        source = test.read_text(encoding="utf-8")
        if "parity" not in source.lower():
            continue
        for name in names:
            # ParityTests.swift names the request files without their ending.
            short = name.endswith(".json") and test.name == "ParityTests.swift" and f'"{name[:-5]}"' in source
            if short or re.search(rf'[/"]{re.escape(name)}"', source):
                found[name][test.relative_to(root / "apps/native/Tests").as_posix()] = source
    return found


def emit(piece: Piece, folder: Path) -> None:
    """The piece as Swift files of one module. A missing name then shows as a compiler error."""
    folder.mkdir(parents=True, exist_ok=True)
    if any(folder.iterdir()):
        fail(f"{folder} is not empty")
    by_file: dict[SwiftFile, list[Declaration]] = defaultdict(list)
    for d in piece.found:
        by_file[d.file].append(d)
    for number, (file, found) in enumerate(sorted(by_file.items(), key=lambda p: p[0].rel)):
        out = [f"import {i}" for i in dict.fromkeys(file.imports) if i not in SEES]

        def lines(d: Declaration) -> list[str]:
            return file.text[d.first - 1:d.last]

        def write(owner: str, indent: str) -> None:
            for t in [d for d in found if d.is_type and d.owner == owner]:
                if t.kind == "typealias":
                    out.extend(lines(t))
                    continue
                out.extend(lines(t))
                if t.end == t.last:  # the whole type is on one line
                    continue
                for m in sorted((m for m in found if not m.is_type and m.owner == t.path), key=lambda m: m.first):
                    out.extend(lines(m))
                write(t.path, indent + "    ")
                out.append(indent + "}")

        write("", "")
        types_here = {d.path for d in found if d.is_type}
        for owner in dict.fromkeys(d.owner for d in found if d.owner and not d.is_type and d.owner not in types_here):
            header = next((e.header for e in file.declarations if e.kind == "extension" and e.path == owner), f"extension {owner}")
            out.append(re.sub(r"\s*([.?])\s*", r"\1", header.split(" : ")[0]) + " {")
            for m in (m for m in found if m.owner == owner and not m.is_type):
                out.extend(lines(m))
            out.append("}")
        for t in [d for d in found if d.is_type and d.owner and d.owner not in types_here]:
            out.append(f"extension {t.owner} {{")
            out.extend(lines(t))
            for m in (m for m in found if m.owner == t.path and not m.is_type and t.end != t.last):
                out.extend(lines(m))
            out.append("}" if t.kind == "typealias" or t.end == t.last else "}\n}")
        for d in found:
            if not d.owner and not d.is_type:
                out.extend(lines(d))
        (folder / f"{number:03}_{file.path.name}").write_text("\n".join(out) + "\n", encoding="utf-8")


def show(code: Code, options: argparse.Namespace) -> None:
    piece = Piece(code, set(options.stop))
    roots = entries(code, options.names, piece)
    if options.swift:
        emit(piece, options.swift)
    steps = piece.order()
    size = sum(lines_of(d) for d in piece.found)
    files = {d.file.rel for d in piece.found}
    count = sum(len(g) for s in steps for g in s)
    if options.json:
        print(json.dumps({"lines": size, "stopped": sorted(piece.stopped), "steps": [[[
            {"name": d.path, "kind": d.kind, "file": d.file.rel, "first": d.first, "last": d.last, "watch": watch(piece, d)}
            for d in g] for g in s] for s in steps]}, indent=1))
        return
    print(f"{' '.join(options.names)}: {count} declarations, {size} lines, in {len(files)} files and {len(steps)} steps")
    if count > options.limit:
        print(f"Too many to list one by one (--limit {options.limit}). Files by lines used:")
        used = Counter({f: 0 for f in files})
        for d in piece.found:
            used[d.file.rel] += lines_of(d)
        for f, lines in used.most_common(40):
            print(f"  {lines:6}  {f}")
        print("Choose a smaller entry, or leave out a name with --stop.")
    else:
        for number, step in enumerate(steps, 1):
            print(f"\nStep {number}")
            for g in step:
                if len(g) > 1:
                    print(f"  together, because these {len(g)} need each other:")
                for d in g:
                    notes = watch(piece, d)
                    print(f"  {d.path}  {d.file.rel}:{d.first}" + ("" if d.is_type else f"-{d.last}") + (f"  [{', '.join(notes)}]" if notes else ""))
    if piece.stopped:
        print(f"\nLeft out (--stop), so Blood needs its own: {', '.join(sorted(piece.stopped))}")
    heads = {d.path.split(".")[0] for d in roots}
    print("\nRecorded answers (tests that name the entry):")
    hits = [(n, t) for n, tests in answers_for(code.root).items() for t, s in tests.items() if any(re.search(rf"\b{h}\b", s) for h in heads)]
    for name, test in hits:
        print(f"  {name}  {test}")
    if not hits:  # one step up: the tests of the code that calls it
        callers = {d.path.split(".")[0] if d.is_type else d.owner.split(".")[0] for f in code.files for d in f.declarations
                   if heads & {t for t, _ in d.tokens}} - heads - {""}
        for name, tests in answers_for(code.root).items():
            for test, source in tests.items():
                via = sorted(c for c in callers if re.search(rf"\b{re.escape(c)}\b", source))
                if via:
                    hits.append((name, test))
                    print(f"  {name}  {test}  through {', '.join(via[:4])}")
    if not hits:
        print("  none: record cases from the Swift code first (references/porting-a-piece.md)")


def rank(code: Code, options: argparse.Namespace) -> None:
    rows = []
    for file in code.files:
        if not any(file.rel == n or f"/{n.strip('/')}/" in f"/{file.rel}/" for n in options.names):
            continue
        for d in file.declarations:
            if d.is_type and not d.owner and d.kind not in ("extension", "typealias") and not d.hidden:
                piece = Piece(code, set(options.stop))
                piece.whole(d.path)
                piece.grow()
                marks = Counter(m for x in piece.found for m in watch_words(x))
                rows.append((sum(lines_of(x) for x in piece.found), len(piece.found), d.path, file.rel, marks))
    if not rows:
        fail("no types there; give a folder or file below apps/native/Sources, such as VisionBackend/Tax")
    print(" lines  declarations  type")
    for lines, count, name, rel, marks in sorted(rows, key=lambda r: r[:3])[:options.limit]:
        print(f"{lines:6}  {count:12}  {name}  {rel}  [{', '.join(m for m, _ in marks.most_common(6))}]")


def watch_words(d: Declaration) -> list[str]:
    text = " ".join(t for t, _ in d.tokens)
    return [label for label, pattern in WATCH if pattern.search(text)]


def answers(code: Code, options: argparse.Namespace) -> None:
    table = answers_for(code.root)
    for name in options.names or table:
        if name not in table:
            fail(f"no recorded answers named {name}")
        print(name)
        if not table[name]:
            print("  no test names this file directly; most parity/*.json are replayed by VisionBackendTests/ParityTests.swift")
        for test, source in table[name].items():
            used = {t for t in TOKEN.findall(code_only(source)) if t in code.types}
            print(f"  {test}" + (f"\n    {', '.join(sorted(used))}" if options.names else ""))


def main() -> None:
    parser = argparse.ArgumentParser(description=(__doc__ or "").split("\n\n")[0])
    parser.add_argument("--repo", type=Path, help="Vision checkout (default: the one that holds this script)")
    commands = parser.add_subparsers(dest="command", required=True)
    one = commands.add_parser("piece", help="what a function or type needs, in order")
    one.add_argument("names", nargs="+", metavar="Type[.member]")
    one.add_argument("--stop", action="append", default=[], metavar="NAME", help="do not follow this type or member")
    one.add_argument("--swift", type=Path, metavar="DIR", help="also write the piece as Swift files")
    one.add_argument("--limit", type=int, default=120)
    one.add_argument("--json", action="store_true")
    many = commands.add_parser("rank", help="types of a folder, smallest piece first")
    many.add_argument("names", nargs="+", metavar="FOLDER")
    many.add_argument("--stop", action="append", default=[], metavar="NAME")
    many.add_argument("--limit", type=int, default=30)
    recorded = commands.add_parser("answers", help="recorded answers and the tests that replay them")
    recorded.add_argument("names", nargs="*", metavar="CORPUS")
    options = parser.parse_args()
    code = Code(options.repo.resolve() if options.repo else repository(SCRIPT.parent))
    {"piece": show, "rank": rank, "answers": answers}[options.command](code, options)


if __name__ == "__main__":
    try:
        main()
    except BrokenPipeError:  # `| head`
        sys.stderr.close()

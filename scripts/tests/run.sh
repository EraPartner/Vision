#!/usr/bin/env bash
# Tests of the repository scripts. Run from anywhere: scripts/tests/run.sh
set -euo pipefail

scripts="$(cd "$(dirname "$0")/.." && pwd)"
scratch="$(mktemp -d)"
trap 'rm -rf "$scratch"' EXIT
count=0 failures=0

expect() { # <name> <wanted> <got>
  count=$((count + 1))
  if [ "$2" != "$3" ]; then
    failures=$((failures + 1))
    printf 'FAIL %s\n  want: %s\n  got:  %s\n' "$1" "$2" "$3" >&2
  fi
}

# --- commitlint.sh ---
# The rule names come from @commitlint/cli 21.2.4 with config-conventional on the same messages.
rules() {
  { printf '%s' "$1" | "$scripts/commitlint.sh" 2>&1 || true; } |
    sed -n 's/^  x .*\[\([a-z-]*\)\]$/\1/p' | LC_ALL=C sort | tr '\n' ' ' | sed 's/ $//'
}
repeat() { printf "%$2s" "" | tr ' ' "$1"; }

lint_case() { expect "commitlint: ${1:0:40}" "$2" "$(rules "$1")"; }
lint_case "feat(frontend): add a chart" ""
lint_case "fix!: drop the old reader" ""
lint_case 'feat: `Eslint` config' ""
lint_case "docs: iOS thing" ""
lint_case "fix: 1st thing" ""
lint_case "feat: wait..." ""
lint_case "Feat: x" "type-case type-enum"
lint_case "feat: X" "subject-case"
lint_case "feat: Élan" "subject-case"
lint_case "feat: x." "subject-full-stop"
lint_case "feat:x" "subject-empty type-empty"
lint_case "wip: x" "type-enum"
lint_case "Merge branch 'main'" "subject-empty type-empty"
lint_case "Add things." "subject-empty subject-full-stop type-empty"
lint_case " feat: x" "header-trim subject-empty type-empty"
lint_case "feat: x " "header-trim"
lint_case "feat: $(repeat a 94)" ""
lint_case "feat: $(repeat a 95)" "header-max-length"
lint_case "feat: é$(repeat a 93)" ""
lint_case "feat: x"$'\n\n'"$(repeat a 101)" "body-max-line-length"
lint_case "feat: x"$'\n\n'"see https://example.com/$(repeat a 120)" ""
lint_case "feat: x"$'\n\n'"BREAKING CHANGE: $(repeat b 120)" "body-max-line-length"
lint_case "feat: x"$'\n'"body" ""
lint_case "" "subject-empty type-empty"

printf 'feat: x\n\nbody\n# Please enter the commit message\n# ------------------------ >8 ------------------------\ndiff %s\n' \
  "$(repeat c 200)" > "$scratch/message"
expect "commitlint: the hook ignores comments and the diff" "0" \
  "$("$scripts/commitlint.sh" --edit "$scratch/message" > /dev/null 2>&1; echo $?)"

# --- ci-classify.sh ---
classify() { printf '%s' "$1" | "$scripts/ci-classify.sh" --paths; }
for path in docs/guide.md docs/adr/index.md README.md .agents/skills/x/SKILL.md .claude/settings.json \
  .github/dependabot.yml .github/workflows/release.yml .githooks/pre-commit scripts/commitlint.sh LICENSE; do
  expect "classify: $path" "false" "$(classify "$path")"
done
for path in apps/native/Sources/VisionNativeUI/RootView.swift apps/native/README.md db/migrations/0007_x.sql \
  openapi.yaml i18n/source/en.json install-native.sh scripts/lib/mac-install.sh scripts/ci-classify.sh \
  .github/workflows/ci.yml something/new; do
  expect "classify: $path" "true" "$(classify "$path")"
done
expect "classify: one app path is enough" "true" "$(classify $'docs/a.md\ndb/migrations/0007_x.sql\nREADME.md')"
expect "classify: an empty diff builds" "true" "$(classify "")"

git init -q "$scratch/repo"
commit() {
  git -C "$scratch/repo" add -A
  git -C "$scratch/repo" -c user.name=t -c user.email=t@t -c commit.gpgsign=false -c core.hooksPath=/dev/null \
    commit -qm "test: x"
  git -C "$scratch/repo" rev-parse HEAD
}
range() { # <base> <head>
  : > "$scratch/output"
  (cd "$scratch/repo" && EVENT_NAME=push PUSH_BEFORE="$1" PUSH_SHA="$2" GITHUB_OUTPUT="$scratch/output" \
    "$scripts/ci-classify.sh" > /dev/null)
  cat "$scratch/output"
}
mkdir -p "$scratch/repo/docs" "$scratch/repo/db"
echo one > "$scratch/repo/docs/a.md" && echo sql > "$scratch/repo/db/b.sql" && first="$(commit)"
echo two > "$scratch/repo/docs/a.md" && second="$(commit)"
git -C "$scratch/repo" mv db/b.sql docs/b.sql && third="$(commit)"
expect "classify: a docs commit" "swift=false" "$(range "$first" "$second")"
expect "classify: a move out of db/" "swift=true" "$(range "$second" "$third")"
expect "classify: an unknown base" "swift=true" "$(range 0000000000000000000000000000000000000000 "$second")"

# --- check-repository.sh ---
tree="$scratch/tree"
sha=0123456789abcdef0123456789abcdef01234567
reset_tree() {
  rm -rf "$tree"
  mkdir -p "$tree/.github/workflows" "$tree/.agents/skills/x" "$tree/.codex/agents"
  git init -q "$tree"
  printf 'jobs:\n  a:\n    steps:\n      - uses: actions/checkout@%s # v4\n        with:\n          persist-credentials: false\n      - name: B\n        uses: other/action@%s\n' \
    "$sha" "$sha" > "$tree/.github/workflows/ci.yml"
  printf -- '---\nname: x\ndescription: Does x.\n---\n\n# X\n' > "$tree/.agents/skills/x/SKILL.md"
  printf 'name = "r"\ndescription = "d"\ndeveloper_instructions = """\ntext\n"""\n' > "$tree/.codex/agents/r.toml"
}
check() { "$scripts/check-repository.sh" "$tree" 2>&1 | head -n 1; }
reset_tree
expect "repository: a good tree" "Repository structure OK." "$(check)"
echo 'export {}' > "$tree/tool.ts" && git -C "$tree" add tool.ts
expect "repository: TypeScript" \
  "tool.ts: JavaScript and TypeScript are archived (ADR-287); write it in Swift or shell" "$(check)"
reset_tree && sed -i.bak "s/other\/action@$sha/other\/action@v3/" "$tree/.github/workflows/ci.yml"
expect "repository: a tag pin" ".github/workflows/ci.yml:8: external action needs a full SHA pin" "$(check)"
reset_tree && sed -i.bak 's/persist-credentials: false/fetch-depth: 0/' "$tree/.github/workflows/ci.yml"
expect "repository: kept credentials" \
  ".github/workflows/ci.yml:4: checkout must disable persisted credentials" "$(check)"
reset_tree && sed -i.bak 's/persist-credentials: false/&\n          repository: a\/b/' "$tree/.github/workflows/ci.yml"
[ "$(uname -s)" = Darwin ] || expect "repository: an unpinned external checkout" \
  ".github/workflows/ci.yml:4: external repository checkout needs a full SHA ref" "$(check)"
reset_tree && echo '      - uses: actions/cache@'"$sha" > "$tree/.github/workflows/release.yml"
expect "repository: a release cache" \
  ".github/workflows/release.yml: the release build must not restore a cache" "$(check)"
reset_tree && printf -- '---\nname: x\n---\ntext\n' > "$tree/.agents/skills/x/SKILL.md"
expect "repository: a skill without a description" ".agents/skills/x/SKILL.md: missing description" "$(check)"
reset_tree && printf 'name = "r"\ndescription = "d"\n' > "$tree/.codex/agents/r.toml"
expect "repository: a role without instructions" ".codex/agents/r.toml: missing developer_instructions" "$(check)"

echo "$count checks, $failures failed"
[ "$failures" -eq 0 ]

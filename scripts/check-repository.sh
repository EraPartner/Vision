#!/usr/bin/env bash
# Structural checks of the repository that need no build. Prints every problem, then fails.
#
#   1. No JavaScript or TypeScript: the archived app stays out of the tree (ADR-287).
#   2. Workflows: every external action has a full SHA pin and every checkout drops its
#      credentials; the release workflow restores no cache (ADR-050, ADR-245).
#   3. Agent instructions: no empty, conflicted or symlinked file; skills and roles have the
#      fields their tools need.
#
#   scripts/check-repository.sh [root]
set -euo pipefail

cd "${1:-$(dirname "$0")/..}"
problems=0
problem() {
  echo "$1" >&2
  problems=$((problems + 1))
}

# --- 1. The JavaScript archive -------------------------------------------------
while IFS= read -r file; do
  problem "$file: JavaScript and TypeScript are archived (ADR-287); write it in Swift or shell"
done < <(git ls-files --cached |
  grep -E '\.(js|jsx|mjs|cjs|ts|tsx|mts|cts)$|(^|/)(package\.json|package-lock\.json|bun\.lock|bun\.lockb|yarn\.lock|pnpm-lock\.yaml)$' || true)

# --- 2. Workflows --------------------------------------------------------------
check_workflow() {
  awk -v name="$1" '
    function indent(line) { match(line, /[^ ]/); return RSTART ? RSTART - 1 : 0 }
    # Ends the checkout step under inspection, if there is one.
    function finish() {
      if (checkout && !dropped) print name ":" checkout ": checkout must disable persisted credentials"
      if (checkout && external && !pinned) print name ":" checkout ": external repository checkout needs a full SHA ref"
      checkout = 0
    }
    /^[ ]*#/ { next }
    checkout && /[^ ]/ && (indent($0) < step || (indent($0) == step && /^ *- /)) { finish() }
    /^[ ]*(- *)?uses:[ ]+[^ ]/ {
      action = $0; sub(/^[ ]*(- *)?uses:[ ]+/, "", action); sub(/[ ].*$/, "", action)
      if (action !~ /^\.\// && action !~ /^[^@ ]+@[0-9a-f]+$/) bad = 1
      else if (action !~ /^\.\//) { sha = action; sub(/^.*@/, "", sha); bad = length(sha) != 40 }
      else bad = 0
      if (bad) print name ":" NR ": external action needs a full SHA pin"
      if (action ~ /^actions\/checkout@/) {
        finish()
        checkout = NR; dropped = external = pinned = 0
        step = indent($0); if ($0 !~ /^ *- /) step -= 2
      }
      next
    }
    checkout && /^ *persist-credentials: *false *(#.*)?$/ { dropped = 1 }
    checkout && /^ *repository: *[^ ]/ { external = 1 }
    checkout && /^ *ref: *[^ ]/ {
      ref = $0; sub(/^ *ref: */, "", ref); sub(/ .*$/, "", ref)
      pinned = ref ~ /^[0-9a-f]+$/ && length(ref) == 40
    }
    END { finish() }
  ' "$1"
}

for workflow in .github/workflows/*.yml .github/workflows/*.yaml .github/actions/*/action.yml .github/actions/*/action.yaml; do
  [ -f "$workflow" ] || continue
  while IFS= read -r line; do problem "$line"; done < <(check_workflow "$workflow")
done
if grep -qE 'actions/cache@|^ *cache:' .github/workflows/release.yml 2>/dev/null; then
  problem ".github/workflows/release.yml: the release build must not restore a cache"
fi

# --- 3. Agent instructions -----------------------------------------------------
while IFS= read -r file; do
  if [ -L "$file" ]; then
    problem "$file: instruction symlinks require explicit review"
    continue
  fi
  if ! grep -q '[^[:space:]]' "$file" || grep -qE '^(<<<<<<< |=======$|>>>>>>> )' "$file"; then
    problem "$file: empty content or unresolved conflict"
    continue
  fi
  case "$file" in
    */SKILL.md)
      if [ "$(head -n 1 "$file")" != "---" ] || [ "$(grep -c '^---$' "$file")" -lt 2 ]; then
        problem "$file: missing skill frontmatter"
        continue
      fi
      frontmatter="$(awk '/^---$/ { if (++n == 2) exit; next } { print }' "$file")"
      for field in name description; do
        printf '%s\n' "$frontmatter" | grep -qE "^$field:[[:space:]]*[^[:space:]]" || problem "$file: missing $field"
      done
      ;;
    *.toml)
      for field in name description developer_instructions; do
        grep -qE "^$field[[:space:]]*=[[:space:]]*(\"[^\"]|\"\"\"|'[^'])" "$file" || problem "$file: missing $field"
      done
      ;;
  esac
done < <(find .agents .codex \( -name '*.md' -o -path '.codex/agents/*.toml' \) ! -type d 2>/dev/null | LC_ALL=C sort)

if [ "$problems" -gt 0 ]; then
  echo "$problems problem(s) found." >&2
  exit 1
fi
echo "Repository structure OK."

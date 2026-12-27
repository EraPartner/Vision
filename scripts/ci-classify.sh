#!/usr/bin/env bash
# Decides whether CI must build and test the Swift app for a commit range. Writes `swift=true`
# or `swift=false` to $GITHUB_OUTPUT.
#
# Only paths that cannot change the app or its tests are skipped; every other path, known or
# not, selects the macOS jobs. An unresolvable range or a git error also selects them.
#
#   ci-classify.sh            reads EVENT_NAME, PR_BASE_SHA/PR_HEAD_SHA or PUSH_BEFORE/PUSH_SHA
#   ci-classify.sh --paths    reads paths from stdin, one per line, and prints true or false
set -euo pipefail

# True when a change to this path cannot affect the app, its build or its tests.
is_neutral() {
  case "$1" in
    # The pipeline itself: prove a change to it on a full run.
    .github/workflows/ci.yml | scripts/ci-classify.sh) return 1 ;;
    docs/* | .github/* | .githooks/* | .agents/* | .claude/* | .codex/*) return 0 ;;
    scripts/check-repository.sh | scripts/commitlint.sh | scripts/tests/*) return 0 ;;
    packaging/*.md | config/gitleaks.toml | LICENSE) return 0 ;;
    .gitignore | .gitleaksignore | .editorconfig) return 0 ;;
    */*) return 1 ;;
    *.md) return 0 ;;
    *) return 1 ;;
  esac
}

# Reads paths from stdin. No path at all means the range told us nothing: build.
needs_swift() {
  local path seen=false result=false
  while IFS= read -r path || [ -n "$path" ]; do
    seen=true
    is_neutral "$path" || result=true
  done
  if [ "$seen" = false ]; then result=true; fi
  echo "$result"
}

if [ "${1:-}" = "--paths" ]; then
  needs_swift
  exit 0
fi

if [ "${EVENT_NAME:-}" = "pull_request" ]; then
  base="${PR_BASE_SHA:-}" head="${PR_HEAD_SHA:-}"
else
  base="${PUSH_BEFORE:-}" head="${PUSH_SHA:-}"
fi

swift=true
if [ -n "$base" ] && [ -n "$head" ] &&
  git cat-file -e "$base^{commit}" 2>/dev/null && git cat-file -e "$head^{commit}" 2>/dev/null &&
  # --no-renames: both sides of a move are classified.
  paths="$(git -c core.quotePath=false diff --name-only --no-renames "$base" "$head")"; then
  swift="$(printf '%s' "$paths" | needs_swift)"
else
  echo "The commit range is not resolvable: running everything."
fi

if [ "$swift" = true ]; then
  echo "The macOS Swift jobs run."
else
  echo "No path that affects the app changed: only the repository checks run."
fi
echo "swift=$swift" >> "${GITHUB_OUTPUT:?GITHUB_OUTPUT is not set}"

#!/usr/bin/env bash
# Conventional Commits check (ADR-245): the error rules of @commitlint/config-conventional, with
# no ignored messages (merge commits fail). Warnings are printed and do not fail.
#
#   scripts/commitlint.sh --edit <file>       commit-msg hook
#   scripts/commitlint.sh --from A --to B     every commit in A..B
#   git log -1 --format=%B | scripts/commitlint.sh
#
# Runs on macOS's bash 3.2, so no associative arrays and no ${var,,}.
set -euo pipefail

# Lengths count characters, not bytes, so a UTF-8 locale is needed (macOS has no C.UTF-8 before 15).
for locale in C.UTF-8 en_US.UTF-8; do
  if [ "$(LC_ALL=$locale bash -c 'x=é; echo ${#x}' 2>/dev/null)" = 1 ]; then
    export LC_ALL=$locale
    break
  fi
done

TYPES="build chore ci docs feat fix perf refactor revert style test"
MAX=100
HEADER='^([A-Za-z0-9_]*)(\((.*)\))?!?: (.*)$'
URL='(^|[^A-Za-z0-9_])https?://[^[:space:]]'

# Drops git comment lines and everything below the scissors line (hook input).
strip_comments() {
  awk '/^# -+ >8 -+\r?$/ { exit } !/^#/ { print }' "$1"
}

lint_message() {
  local message="$1" header rest type subject line
  local errors=() warnings=()
  # Leading and trailing blank lines do not count.
  message="$(printf '%s\n' "$message" | tr -d '\r' | sed '/[^[:space:]]/,$!d')"
  header="${message%%$'\n'*}"
  rest=""
  case "$message" in *$'\n'*) rest="${message#*$'\n'}" ;; esac

  type="" subject=""
  if [[ "$header" =~ $HEADER ]]; then
    type="${BASH_REMATCH[1]}"
    subject="${BASH_REMATCH[4]}"
  fi

  if [ "${#header}" -gt "$MAX" ]; then
    errors+=("header must not be longer than $MAX characters, current length is ${#header} [header-max-length]")
  fi
  if [[ "$header" =~ ^[[:space:]] || "$header" =~ [[:space:]]$ ]]; then
    errors+=("header must not start or end with whitespace [header-trim]")
  fi
  if [ -z "$type" ]; then
    errors+=("type may not be empty [type-empty]")
  else
    if [[ "$type" =~ [[:upper:]] ]]; then errors+=("type must be lower-case [type-case]"); fi
    case " $TYPES " in
      *" $type "*) ;;
      *) errors+=("type must be one of [${TYPES// /, }] [type-enum]") ;;
    esac
  fi
  if [ -z "$subject" ]; then
    errors+=("subject may not be empty [subject-empty]")
  elif [[ "$subject" =~ ^[[:upper:]] ]]; then
    errors+=("subject must not start with a capital letter [subject-case]")
  fi
  if [[ "$header" == *. && "$header" != *... ]]; then
    errors+=("subject may not end with full stop [subject-full-stop]")
  fi
  while IFS= read -r line; do
    if [ "${#line}" -gt "$MAX" ] && ! [[ "$line" =~ $URL ]]; then
      errors+=("body's lines must not be longer than $MAX characters [body-max-line-length]")
      break
    fi
  done <<< "$rest"
  if [ -n "$rest" ] && [[ "${rest%%$'\n'*}" =~ [^[:space:]] ]]; then
    warnings+=("body must have leading blank line [body-leading-blank]")
  fi

  if [ $((${#errors[@]} + ${#warnings[@]})) -eq 0 ]; then return 0; fi
  echo "input: $header" >&2
  for line in ${errors[@]+"${errors[@]}"}; do echo "  x $line" >&2; done
  for line in ${warnings[@]+"${warnings[@]}"}; do echo "  ! $line" >&2; done
  [ "${#errors[@]}" -eq 0 ]
}

failed=0
case "${1:-}" in
  --edit)
    lint_message "$(strip_comments "${2:?missing file}")" || failed=1
    ;;
  --from)
    [ "${3:-}" = "--to" ] && [ -n "${4:-}" ] || { echo "usage: commitlint.sh --from <rev> --to <rev>" >&2; exit 2; }
    commits="$(git rev-list --reverse "$2..$4")"
    for commit in $commits; do
      lint_message "$(git log -1 --format=%B "$commit")" || failed=1
    done
    ;;
  "")
    lint_message "$(cat)" || failed=1
    ;;
  *)
    echo "usage: commitlint.sh --edit <file> | --from <rev> --to <rev> | < message" >&2
    exit 2
    ;;
esac
if [ "$failed" -ne 0 ]; then
  echo "Commit messages must follow Conventional Commits: type(scope): subject" >&2
fi
exit "$failed"

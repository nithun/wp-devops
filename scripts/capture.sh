#!/usr/bin/env bash
# capture.sh — append one line to the learning log.
#
# This is the whole input side of the self-learning loop. Claude calls it after
# finishing meaningful work, silently, without asking. The `retrospective` agent
# reads the accumulated lines and turns repeated friction into written rules.
#
# USAGE
#   scripts/capture.sh "<intent>" "<what was done>" "<friction or lesson, or '-'>"
#
# EXAMPLE
#   scripts/capture.sh \
#     "site slow after migration" \
#     "benchmarked layers, found no page cache; added nginx proxy_cache" \
#     "WP Super Cache was installed and active but caching nothing (Set-Cookie)"
#
# SCHEMA (one JSON object per line)
#   ts        ISO-8601 UTC timestamp
#   intent    what the user asked for, in their terms
#   action    what was actually done
#   friction  what went wrong, was surprising, or was learned ("-" if nothing)
#
# The third field is the one that matters. An entry with friction "-" is just
# history; an entry with real friction is a lesson waiting to be written.
set -euo pipefail

LOG_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)/.claude/memory"
LOG="$LOG_DIR/interactions.jsonl"

if [ $# -lt 2 ]; then
  echo "usage: $0 \"<intent>\" \"<action>\" [\"<friction>\"]" >&2
  exit 2
fi

INTENT="$1"
ACTION="$2"
FRICTION="${3:--}"

mkdir -p "$LOG_DIR"

# Escape for JSON: backslashes, quotes, then control characters.
esc() {
  printf '%s' "$1" \
    | sed -e 's/\\/\\\\/g' -e 's/"/\\"/g' \
    | awk '{printf "%s\\n", $0}' \
    | sed 's/\\n$//'
}

printf '{"ts":"%s","intent":"%s","action":"%s","friction":"%s"}\n' \
  "$(date -u '+%Y-%m-%dT%H:%M:%SZ')" \
  "$(esc "$INTENT")" \
  "$(esc "$ACTION")" \
  "$(esc "$FRICTION")" \
  >> "$LOG"

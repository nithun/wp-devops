#!/usr/bin/env bash
# triage.sh — decide whether a retrospective is due. Runs on the Stop hook.
#
# This is deliberately dumb: it counts lines. No model call, no agent, no cost.
# The point is that nobody has to *remember* to reflect — the loop closes itself.
#
# It writes .claude/memory/triage.json:
#   { "interactions": 23, "since_last_retro": 9, "retrospective_due": true, ... }
#
# Claude reads that at session start. When retrospective_due is true, it runs the
# retrospective agent at a natural break, then calls this script with --mark-retro.
#
# USAGE
#   scripts/triage.sh              # evaluate and write triage.json
#   scripts/triage.sh --mark-retro # record that a retrospective just ran
#   scripts/triage.sh --status     # human-readable summary
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
MEM="$ROOT/.claude/memory"
LOG="$MEM/interactions.jsonl"
STATE="$MEM/triage.json"

# Reflect after this many new interactions. Low enough that the loop is visible
# early on; raise it once your lessons file is mature.
THRESHOLD="${WP_DEVOPS_RETRO_THRESHOLD:-8}"

mkdir -p "$MEM"
[ -f "$LOG" ] || : > "$LOG"

TOTAL=$(wc -l < "$LOG" | tr -d ' ')

LAST_MARK=0
if [ -f "$STATE" ]; then
  LAST_MARK=$(sed -n 's/.*"last_retro_at_count"[[:space:]]*:[[:space:]]*\([0-9]*\).*/\1/p' "$STATE" | head -1)
  LAST_MARK="${LAST_MARK:-0}"
fi

case "${1:-}" in
  --mark-retro)
    printf '{"interactions":%s,"last_retro_at_count":%s,"since_last_retro":0,"retrospective_due":false,"updated":"%s"}\n' \
      "$TOTAL" "$TOTAL" "$(date -u '+%Y-%m-%dT%H:%M:%SZ')" > "$STATE"
    echo "retrospective marked complete at $TOTAL interactions"
    exit 0
    ;;
  --status)
    SINCE=$(( TOTAL - LAST_MARK ))
    echo "interactions: $TOTAL   since last retrospective: $SINCE   threshold: $THRESHOLD"
    [ "$SINCE" -ge "$THRESHOLD" ] && echo "retrospective is DUE" || echo "retrospective not due"
    exit 0
    ;;
esac

SINCE=$(( TOTAL - LAST_MARK ))
DUE=false
[ "$SINCE" -ge "$THRESHOLD" ] && DUE=true

printf '{"interactions":%s,"last_retro_at_count":%s,"since_last_retro":%s,"retrospective_due":%s,"threshold":%s,"updated":"%s"}\n' \
  "$TOTAL" "$LAST_MARK" "$SINCE" "$DUE" "$THRESHOLD" \
  "$(date -u '+%Y-%m-%dT%H:%M:%SZ')" > "$STATE"

# Surface it to the user only when it is actually due — silence otherwise.
if [ "$DUE" = true ]; then
  echo "wp-devops: $SINCE interactions since the last retrospective — reflection is due."
fi

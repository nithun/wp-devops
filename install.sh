#!/usr/bin/env bash
# install.sh — drop wp-devops into an existing project.
#
#   ./install.sh /path/to/your/project
#
# Copies the agents, skills, memory, scripts, and stack templates. It will not
# overwrite anything you already have: existing files are left alone and
# reported, so running this twice is safe and upgrading is predictable.
set -euo pipefail

SRC="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
DEST="${1:-}"

if [ -z "$DEST" ]; then
  cat <<EOF
usage: $0 /path/to/your/project

Installs:
  .claude/agents/     4 agents   (wp-deployer, wp-optimizer, wp-guardian, retrospective)
  .claude/memory/     site profile + 14 seeded lessons
  .claude/settings.json  the Stop hook that closes the learning loop
  skills/             9 WordPress playbooks
  scripts/            bench.sh, capture.sh, triage.sh
  stack/              golden-path Docker Compose templates
  CLAUDE.md           how the agent works on your site

Existing files are never overwritten.
EOF
  exit 2
fi

if [ ! -d "$DEST" ]; then
  echo "error: $DEST does not exist" >&2
  exit 1
fi

DEST="$(cd "$DEST" && pwd)"

if [ "$DEST" = "$SRC" ]; then
  echo "error: source and destination are the same directory" >&2
  exit 1
fi

copied=0
skipped=0

copy_file() {
  local rel="$1"
  local from="$SRC/$rel"
  local to="$DEST/$rel"

  [ -f "$from" ] || return 0

  if [ -e "$to" ]; then
    echo "  skip    $rel (already exists)"
    skipped=$(( skipped + 1 ))
    return 0
  fi

  mkdir -p "$(dirname "$to")"
  cp "$from" "$to"
  [ -x "$from" ] && chmod +x "$to"
  echo "  install $rel"
  copied=$(( copied + 1 ))
}

copy_tree() {
  local dir="$1"
  [ -d "$SRC/$dir" ] || return 0
  # -print0/read -d '' so paths with spaces survive
  while IFS= read -r -d '' f; do
    local rel="${f#"$SRC/"}"
    # Never install per-user runtime state. These are gitignored, so a fresh
    # clone has none — but a clone that has been used locally does, and copying
    # one project's interaction log into another would corrupt both.
    case "$(basename "$rel")" in
      interactions.jsonl|triage.json) continue ;;
    esac
    copy_file "$rel"
  done < <(find "$SRC/$dir" -type f -print0)
}

echo "Installing wp-devops into $DEST"
echo

copy_file "CLAUDE.md"
copy_file ".claude/settings.json"
copy_tree ".claude/agents"
copy_tree ".claude/memory"
copy_tree "skills"
copy_tree "scripts"
copy_tree "stack"

chmod +x "$DEST"/scripts/*.sh 2>/dev/null || true
chmod +x "$DEST"/stack/backup.sh 2>/dev/null || true

echo
echo "Installed $copied file(s), skipped $skipped existing."
echo

if [ "$skipped" -gt 0 ] && [ -f "$DEST/CLAUDE.md" ] && ! grep -q "wp-devops" "$DEST/CLAUDE.md" 2>/dev/null; then
  cat <<'EOF'
NOTE: you already had a CLAUDE.md, so yours was left untouched. To get the
agent behavior, merge the contents of this repo's CLAUDE.md into yours — the
important parts are "Read first", "Measure the layer before you change the
layer", and "Reflect after".

EOF
fi

cat <<'EOF'
Next:

  1. Open Claude Code in your project.
  2. Say: "Profile my WordPress site."

It will inspect the site, fill in .claude/memory/site-profile.md, and tell you
what it found. Then ask it to make the site faster, or safer, or backed up.

Questions: devops@xoyo.ad
EOF

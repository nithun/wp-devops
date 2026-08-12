#!/usr/bin/env bash
# backup.sh — nightly WordPress backup: database dump + wp-content mirror.
#
# Install:
#   cp backup.sh /opt/stacks/<site>/ && chmod +x /opt/stacks/<site>/backup.sh
#   echo '30 1 * * * root /opt/stacks/<site>/backup.sh' > /etc/cron.d/<site>-backup
#
# The important property is that it FAILS LOUDLY. A backup script that silently
# writes a truncated dump is worse than no backup, because it buys confidence you
# have not earned — and then mirrors the truncated file over your last good copy.
#
# A backup is not a backup until you have restored it. See skills/wp-backup-restore
# for the restore drill. Run it quarterly and record the date.
#
# RESTORE NOTE: WordPress databases migrated from a MySQL 5.x era box carry
# `0000-00-00` column defaults that MySQL 8 refuses to accept, and the restore
# fails partway through. Restore with a relaxed session sql_mode:
#
#   zcat <dump>.sql.gz | mysql --init-command="SET SESSION sql_mode=''" <db>
#
# Do NOT "fix" the column defaults — WordPress and its plugins still write
# zero-dates, so you would break writes instead.

set -euo pipefail

STACK="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
KEEP="${KEEP:-14}"
LOG="${LOG:-/opt/backups/$(basename "$STACK")-backup.log}"

cd "$STACK"

# shellcheck disable=SC1091
[ -f .env ] && set -a && . ./.env && set +a

: "${MYSQL_DATABASE:?set in .env}"
: "${MYSQL_ROOT_PASSWORD:?set in .env}"
: "${BACKUP_DEST:?set in .env}"
: "${BACKUP_SSH_KEY:?set in .env}"
BACKUP_SSH_PORT="${BACKUP_SSH_PORT:-22}"
MIN_BYTES="${BACKUP_MIN_DUMP_BYTES:-1000000}"

mkdir -p "$(dirname "$LOG")" db-backups
exec >> "$LOG" 2>&1

echo "=== $(date -Is) backup start ==="

TS="$(date +%Y%m%d_%H%M%S)"
DUMP="db-backups/${TS}-${MYSQL_DATABASE}.sql.gz"

# Credentials go via MYSQL_PWD, never on the command line — anything passed as
# an argument is visible to `ps` for every user on the box.
#
# --single-transaction: consistent snapshot without locking a live site.
# --routines --triggers: catches what plugins install; a plain dump misses them.
docker compose exec -T -e MYSQL_PWD="$MYSQL_ROOT_PASSWORD" db \
  mysqldump -uroot --single-transaction --routines --triggers "$MYSQL_DATABASE" \
  | gzip > "$DUMP"

# THE GUARD. Without this, a failed dump gets faithfully mirrored over the last
# good offsite copy, and you find out during the restore you needed.
SIZE=$(stat -c%s "$DUMP" 2>/dev/null || stat -f%z "$DUMP")
if [ "$SIZE" -lt "$MIN_BYTES" ]; then
  echo "!!! dump $DUMP is ${SIZE}B, below the ${MIN_BYTES}B floor — aborting before rsync"
  exit 1
fi
echo "    dump ok: $DUMP (${SIZE} bytes)"

# Bounded local retention; the offsite copy keeps the longer history.
ls -1t db-backups/*.sql.gz 2>/dev/null | tail -n +$((KEEP+1)) | xargs -r rm -f

SSH="ssh -p ${BACKUP_SSH_PORT} -i ${BACKUP_SSH_KEY} -o BatchMode=yes -o StrictHostKeyChecking=accept-new"

rsync -a --delete -e "$SSH" db-backups/ "${BACKUP_DEST}/db/"

# wp-content: exclude only genuine caches and WordPress's upgrade scratch dirs.
# uploads/ is real content and is always mirrored. Delta sync keeps the nightly
# window small — one 41 GB / 1.4M-file site takes ~85s after the first push.
rsync -a --delete \
  --exclude='/cache/' \
  --exclude='/upgrade/' \
  --exclude='/upgrade-temp-backup/' \
  -e "$SSH" wp-content/ "${BACKUP_DEST}/wp-content/"

# NOTE: plugins also write files to the WordPress ROOT, not just wp-content
# (PWA service workers, verification files, cache drop-ins). If your site has
# any, add them here — a wp-content-only backup restores a site that is subtly
# missing pieces. See lessons L-008.

echo "=== $(date -Is) backup done ==="

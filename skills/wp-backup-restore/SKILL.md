---
name: wp-backup-restore
description: Back up WordPress so that the restore actually works. Read this before writing any backup script and before claiming a site is backed up. Covers failing loudly on truncated dumps, what to copy beyond wp-content, offsite mirroring, and the restore drill that is the only real proof.
---

# Backup and restore

The only thing that makes a backup real is having restored it. Everything below
serves that.

## The script must fail loudly

A backup script that silently writes a truncated dump is worse than no backup at
all, because it buys confidence you haven't earned. The reference implementation
is [`stack/backup.sh`](../../stack/backup.sh). The properties that matter:

**`set -euo pipefail`.** Without it, a failed dump still exits 0 and the cron
mail says nothing.

**Abort on an implausibly small dump:**

```bash
if [ "$(stat -c%s "$DUMP")" -lt "$MIN_PLAUSIBLE_BYTES" ]; then
  echo "!!! dump is implausibly small — aborting before overwriting the offsite copy"
  exit 1
fi
```

This guard is the difference between "the database died and we have last night's
copy" and "the database died and we faithfully mirrored the empty result over the
last good backup". Set the threshold from your actual dump size.

**Timestamped start and finish lines in a log**, so "did it run last night?" is
answerable without guessing.

**Credentials via environment, never on the command line.** Anything passed as an
argument is visible to `ps` to every user on the box:

```bash
docker compose exec -T -e MYSQL_PWD="$DBPASS" db \
  mysqldump -uroot --single-transaction --routines --triggers "$DBNAME" | gzip > "$DUMP"
```

`--single-transaction` gives a consistent snapshot without locking a live site.
`--routines --triggers` catches what plugins install and a plain dump misses.

## Back up more than the database

- **`wp-content`** — uploads, themes, plugins. Exclude only genuine caches
  (`/cache/`, `/upgrade/`, `/upgrade-temp-backup/`). Everything else is content.
- **The WordPress root.** Plugins write files there (L-008). A `wp-content`-only
  backup restores a site that's subtly missing pieces.
- **`wp-config.php`** — but store it somewhere appropriate to its contents; it
  holds database credentials and salts.
- **The web server and proxy configuration**, ideally in git.

At scale, use delta sync. One site's `wp-content` is 41 GB across 1.4 M files:
the first push took nearly nine minutes, every nightly delta since takes about 85
seconds.

## Offsite, and not on the same machine

A backup on the same host protects against `rm -rf`, not against losing the host.
Mirror to storage the production box cannot delete — ideally with append-only or
versioned retention, so ransomware on the host can't reach through and destroy
history.

Keep a bounded number of local copies for fast restores, and a longer history
offsite.

## The restore drill

**Do this. Actually run it.** Quarterly, and after any change to the stack.

1. Restore the latest dump into a **scratch database**, never the live one.
2. **Relax `sql_mode`** — sites migrated from MySQL 5.x era boxes carry
   `0000-00-00` defaults MySQL 8 rejects, and the restore fails partway through
   (L-009):
   ```bash
   zcat backup.sql.gz | mysql --init-command="SET SESSION sql_mode=''" scratch_db
   ```
3. Sanity-check the contents:
   ```sql
   SELECT COUNT(*) FROM wp_posts;
   SELECT COUNT(*) FROM wp_options;
   SELECT option_value FROM wp_options WHERE option_name = 'siteurl';
   ```
   Row counts in the right order of magnitude, and `siteurl` telling you which
   site this really is.
4. For a full drill, point a scratch WordPress at the restored database and load
   a page. A dump that imports cleanly but renders a white screen is not a
   working backup.
5. **Record the date** in `site-profile.md`.
6. Drop the scratch database.

Until step 5 has a date, the correct thing to tell the user is: *"backups are
running, but they have never been restored, so we don't know if they work."* Say
it in those words.

## Know your restore time

"We have backups" isn't a recovery plan. Know, and write down:

- How long a database restore takes at current size
- How long syncing `wp-content` back takes (at 41 GB this is not a footnote)
- What DNS or proxy changes a rebuild needs

Then say the total out loud. If it's six hours and the business expects one, that
is a finding worth reporting today rather than during an outage.

## Alert on backup failure

Logs nobody reads are not monitoring. Alert if last night's backup didn't
complete — a freshness check on the newest file, or a heartbeat the script pings
on success. A backup system that fails silently for three weeks is
indistinguishable from no backup system, right up until it matters.

## Checklist

- [ ] `set -euo pipefail`
- [ ] Aborts on an implausibly small dump, before touching the offsite copy
- [ ] Credentials never on a command line
- [ ] `--single-transaction --routines --triggers`
- [ ] `wp-content` **and** the WordPress root included
- [ ] Offsite copy the production host cannot delete
- [ ] Bounded local retention
- [ ] **Restore drill run, with a date in `site-profile.md`**
- [ ] Restore time measured and stated
- [ ] Alerting on backup freshness

## Related lessons

L-008, L-009.

---
name: wp-migrate-cutover
description: Move a WordPress site to a new host without breaking it. Read this before any migration or DNS cutover. Covers what to copy beyond wp-content, the certificate trap that has no gapless path, rollback planning, split-brain WP-Cron, and how to verify the new origin rather than a stale CDN copy.
---

# WordPress migration and cutover

Migrations fail in a small number of predictable ways. All of them are below.

## Copy more than `wp-content`

**This is the one that bites everyone.** Plugins write files to the WordPress
**root**, not just to `wp-content`:

- PWA plugins: `pwa-sw.js`, `pwa-register-sw.js`, `pwa-manifest.json`
- Cache plugins: `advanced-cache.php`, `object-cache.php` (drop-ins in `wp-content`, but also root-level config)
- Security plugins: `.htaccess` rules, sometimes their own root PHP files
- Verification files from search consoles and ad networks

A migration that copies `wp-content` and the database leaves these behind. The
result is a silent 404 flood that hits **full PHP, uncached** — we ran one for
weeks before anyone looked at the logs.

**Do this:** diff the web root between old and new host. Regenerate
plugin-written files (deactivate/reactivate the plugin) rather than copying stale
ones, so they match the installed version.

Rewrite rules don't survive either:

```bash
wp rewrite list      # before, on the old host
wp rewrite flush     # after, on the new host
```

## Know what persists in a container stack

`/var/www/html` is typically a **volume** — it survives `docker compose up -d`.
`/usr/local/bin` is **container filesystem** — it doesn't. This is why WP-CLI
installed into a running container keeps disappearing, and why "I installed it
yesterday" is not a reason to skip reinstalling it.

Don't conflate the two when reasoning about what survives a recreate.

## The certificate trap

**A reverse proxy will not request a new ACME certificate while any certificate
already in its TLS store covers the domain — including the store's default
certificate.**

This breaks the obvious plan. You want the new origin to have a valid cert at the
moment DNS flips, because a strict-TLS CDN in front will otherwise show an error
page to every visitor. But ACME HTTP-01 can't issue a cert before DNS points at
the new origin. Chicken and egg.

The natural workaround — copy the live certificate to the new host, let ACME take
over afterwards — **works for the flip and then silently never renews.** We did
exactly this. The flip was clean. Afterwards the ACME store was still 0 bytes.
Adding domain config didn't trigger issuance. Removing the copied cert didn't
either, because the **default certificate** still covered the domain.

Getting ACME to issue requires the origin to hold **no** valid certificate for
about a minute — which behind strict TLS means an error for every visitor.

**Options, best first:**

1. **Use a CDN Origin CA certificate.** Long-lived, no ACME, no renewal cliff.
   For a CDN-fronted site this makes the whole problem disappear.
2. **Schedule a deliberate switchover window** and accept the brief gap.
3. **Temporarily relax the CDN to non-strict** for the switchover, then restore.

Whichever you pick, **check the actual certificate afterwards** — file size of the
ACME store, issuer, expiry date. Not the config file. The config said it was
fine.

## Guard your guards

A cutover script checked whether the resolver was enabled with:

```bash
grep -q 'certResolver: le' config.yml
```

That matched a **commented-out example** three lines below the real setting. At
the actual cutover the script reported "already enabled", changed nothing, and
would have left the site on a borrowed certificate until it expired. It was
caught only by checking the store's file size.

**Rule:** strip comments before checking, and verify against real state:

```bash
grep -vE '^[[:space:]]*#' config.yml | grep -q 'certResolver: le'
```

Better still, check the outcome — the issued certificate, the response header,
the running process — not the text of a config file.

## Plan the rollback before the flip

- **Lower the DNS TTL** to 300 s at least 24 h ahead, so rollback propagates fast.
  Doing this at cutover time is too late; the old TTL is already cached.
- **Keep the old host running**, frozen, as the rollback target. Put it in
  maintenance mode so it can't take writes and diverge.
- **Know how long rollback takes** and say the number out loud before you flip.
- **Don't decommission anything** until the new host has served real traffic
  successfully and a backup of the old one exists elsewhere.

## Split-brain: stop WP-Cron on the old host

After the flip, the old host is still a complete WordPress install with a working
database and a working cron. If WP-Cron keeps running there, **scheduled posts,
emails, and jobs fire twice** — once from each site. Customers get duplicate
mail; scheduled content publishes on a site nobody is reading.

Stop cron on the old host at cutover:

```bash
wp config set DISABLE_WP_CRON true --raw   # on the OLD host
```

This is easy to forget precisely because the old host looks dormant. It isn't.

## Verify the new origin, not the CDN

After the flip, a CDN in front may still serve cached copies of the **old**
origin. A green check through the CDN proves nothing.

Test the origin directly by overriding the host resolution:

```bash
curl -s -o /dev/null -w '%{http_code} %{time_starttransfer}s\n' \
  --resolve example.com:443:NEW.ORIGIN.IP https://example.com/
```

Check, on the new origin specifically: homepage, a single post, an archive page,
`/wp-admin/`, a media file, the certificate, and a POST (comment or form) to
confirm writes reach the right database.

## After the move: expect these two

**`OPTIMIZE TABLE` will fail** on any site coming from a MySQL 5.x era box.
Legacy tables carry `0000-00-00` column defaults that MySQL 8 refuses to rebuild.
Reads and writes are fine, so it stays hidden until something rebuilds a table.
Workaround is session-scoped:

```sql
SET SESSION sql_mode = ''; ALTER TABLE wp_posts ENGINE=InnoDB;
```

Restores need the same: `mysql --init-command="SET SESSION sql_mode=''"`.
**Do not "fix" the column defaults** — WordPress still writes zero-dates.

**Don't restack for speed on the way.** Benchmark both hosts first
(`scripts/bench.sh`). We modernized database engine, web server, PHP major
version, and buffer pool in one migration and the page got **30 ms faster out of
1580 ms**. The bottleneck was single-thread CPU. A page cache then took it to
70 ms. See L-001.

## Checklist

- [ ] TTL lowered ≥24 h ahead
- [ ] Full backup of old host, stored somewhere neither host controls
- [ ] Web root diffed, not just `wp-content`
- [ ] Certificate strategy decided (Origin CA preferred) and **verified after**
- [ ] Any "already configured?" checks strip comments and verify real state
- [ ] Rollback tested, duration known and stated
- [ ] Old host frozen in maintenance mode, **WP-Cron disabled**
- [ ] New origin verified directly with `--resolve`, all page types
- [ ] `wp rewrite flush` run
- [ ] Benchmarks recorded in `site-profile.md`

## Related lessons

L-001, L-008, L-009, L-012, L-013.

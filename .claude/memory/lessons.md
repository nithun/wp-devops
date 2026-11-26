# Lessons

Rules learned the hard way, running WordPress in production. Each one cost real
time or real money at least once.

**Append-only.** Never reword or delete a lesson. If one turns out to be wrong,
add a new lesson citing `Supersedes: L-NNN` and explain what changed.

Format: **symptom → cause → rule**. If it doesn't reduce to a rule, it isn't a

Ids from 2026-11-26 on are `WPD-L-NNN`, continuing this ledger's own numbering (highest id here, bare or prefixed, plus one; grep only this file). Older bare ids keep their form; cite a lesson outside this workspace with its prefix (prefix-lesson-ids, `.cowork-bus/lessons/ID-PREFIXES.md`).
lesson yet.

The 14 below shipped with this toolkit. Yours start at L-015.

---

## Performance

### L-001 — Measure which layer is slow before you restack anything

A site rendered in **1.58 s** on a new host versus 0.49 s on the old one. We did
the full modernization: MariaDB 10.6 → Percona 8.4, Apache/mod_php → nginx +
php-fpm, PHP 8.2 → 8.4, InnoDB buffer pool 128 MB → 1 GB. Result: **1.55 s.**
Thirty milliseconds on fifteen hundred. Zero, in practice.

The gap was single-thread CPU inside PHP execution — 2.2 GHz versus 3.5 GHz — and
not one of those four layers touches that. What did work: an nginx micro-cache
took anonymous pages to **0.070 s** (7× faster than the *old* host), and a Redis
object cache took logged-in rendering from 1.55 s to **0.50 s**, reaching parity
with the old host despite the slower CPU.

The measurements that would have predicted all of it took two minutes: a PHP
tight loop (0.192 s vs 0.143 s — only 1.34× slower), a single DB query (0.0099 s
vs 0.0040 s), and a `dd` write (159 MB/s vs 256 MB/s). Modest per-layer deltas,
compounding across the hundreds of queries a WordPress page makes.

**Rule:** benchmark CPU, disk, and one query on both hosts before proposing a
stack change for performance. Rank fixes page cache → object cache → opcache
sizing → process manager → engine. The stack change may still be worth doing —
for a supported database, a hard memory ceiling, a slow query log — but sell it
as supportability, not speed. See `scripts/bench.sh`.

### L-002 — A CDN will not cache any response carrying `Set-Cookie`

A site sat at `cf-cache-status: BYPASS` with textbook-correct `Cache-Control`
headers. The cause was a social-login plugin calling `session_start()` on every
request, emitting `Set-Cookie: PHPSESSID` site-wide. One plugin, and edge caching
was off for the entire site.

An origin nginx cache can hide the header *from itself* with
`proxy_ignore_headers Set-Cookie` and still pass it downstream — so the origin
looks perfectly cached while the CDN refuses everything.

**Rule:** fix it in PHP, stripping only the offending cookie and re-emitting the
rest. And when the origin looks cached but the edge doesn't, suspect a cookie
before you suspect the CDN config.

### L-003 — Read the CDN cache status string as a diagnostic, and always use GET

`DYNAMIC` and `BYPASS` are not the same failure:

- `DYNAMIC` = the CDN was never asked to cache this. No cache rule matched, or
  the content type isn't eligible. **Fix the rule.**
- `BYPASS` = a rule matched, but a response header forbade caching. **Fix the
  header.** (See L-002.)

**Rule:** verify with `curl -s -o /dev/null -D -` (a GET), **never** `curl -sI`.
HEAD requests skip GET-only header logic, so a working cache will look uncached
and you'll go chasing a problem that isn't there.

### L-004 — PHP-level page cache plugins refuse to cache `Set-Cookie` responses

WP Super Cache produced **zero** hits on a site that badly needed caching,
because it refuses to cache any response with a `Set-Cookie` header — and the
site's session cookie meant every response had one. The plugin wasn't broken; it
was doing exactly what it says.

**Rule:** put the page cache at the web-server layer, not the PHP layer.
nginx `proxy_cache` with `proxy_ignore_headers Cache-Control Expires Set-Cookie`
(or `fastcgi_ignore_headers` for php-fpm) caches what the PHP plugin won't. See
`skills/wp-page-cache`.

### L-005 — A page cache on a publishing site must purge on publish

Add a page cache to a news or blog site without wiring up purge-on-publish, and
new posts don't appear. The homepage serves a cached copy until the TTL expires.
This is the fastest way to turn a performance win into an outage report.

**Rule:** install a purge bridge (e.g. `nginx-helper` with unlink purging) and
verify it works by publishing a test post and watching the cache file disappear.
The cache key and directory `levels=` must match exactly what the purge plugin
computes, or it will delete nothing and report success.

### L-006 — Size the InnoDB buffer pool against the database, not the default

A 2,535 MB database ran on stock `innodb_buffer_pool_size = 128M` — about 5% of
the data could be held in RAM. The buffer pool hit ratio sat at **86.3%** (239 M
of 1.74 B reads went to disk) and `innodb_buffer_pool_wait_free` was **2183**,
meaning the pool was under real pressure.

Raising it to 4 GB moved the hit ratio to **97.84%** and `wait_free` to **0**,
still climbing as the pool warmed.

**Rule:** check `SHOW ENGINE INNODB STATUS` and the buffer pool hit ratio before
tuning anything else in MySQL. Target >99%. Size the pool to hold the working
set, with headroom, and confirm the box has the RAM to spare. Note that the pool
must be a multiple of `instances × chunk_size`.

---

## WordPress-specific traps

### L-007 — A clean WordPress error log proves nothing about PHP compatibility

Validating a PHP 8.2 → 8.4 bump, the container log showed 0 fatals, 0 warnings,
and 0 deprecations across a dozen exercised URLs. That result would have been
equally clean on a badly incompatible stack, because **WordPress sets
`error_reporting` to 4983, which excludes `E_DEPRECATED`** — the one signal that
matters for a version bump is switched off by default.

The real check forces full reporting and loads core plus every active plugin:

```bash
php -d error_reporting=E_ALL -d display_errors=stderr \
    -r 'define("WP_USE_THEMES", false); require "/var/www/html/wp-load.php";'
```

**Rule:** never accept a quiet log as evidence that a version bump is safe.
Confirm the reporting level first, then re-run with `E_ALL` forced. State the
caveat when you report: this exercises plugin *load* paths, not every runtime
path such as checkout or form submission.

### L-008 — Migrating only `wp-content` silently loses files that live in the WordPress root

A PWA plugin writes `pwa-sw.js`, `pwa-register-sw.js`, and `pwa-manifest.json` to
the **web root**, not to `wp-content`. A migration that copied only `wp-content`
left them behind, producing a silent 404 flood that hit full PHP — uncached — for
weeks before anyone looked.

Rewrite rules don't survive a host move either.

**Rule:** after a migration, diff the **web root**, not just `wp-content`. Run
`wp rewrite list` and then `wp rewrite flush`. Regenerate plugin-written root
files rather than copying stale ones, so they match the installed plugin version.

Related trap: in a Docker WordPress stack, `/var/www/html` is a **volume** (it
survives `docker compose up -d`) while `/usr/local/bin` is container filesystem
(it does not — which is why WP-CLI keeps vanishing). Don't conflate the two when
reasoning about what persists.

### L-009 — Legacy WordPress tables carry zero-date defaults MySQL 8 refuses to rebuild

`OPTIMIZE TABLE wp_posts` failed with `Invalid default value for 'post_date'`.
The cause: `post_date` and `post_date_gmt` still carry the MySQL 5.x-era
`0000-00-00 00:00:00` default, and MySQL 8's stock `sql_mode` includes
`NO_ZERO_DATE` / `NO_ZERO_IN_DATE`.

Reads and writes work fine, so this stays invisible until something rebuilds the
table — an `OPTIMIZE`, a core update adding an index, a plugin migration — and
then it fails partway through.

**Rule:** expect this on every WordPress install migrated from a MySQL 5.x era
box. The workaround is session-scoped:

```sql
SET SESSION sql_mode = ''; ALTER TABLE wp_posts ENGINE=InnoDB;
```

Restoring a dump needs the same:
`mysql --init-command="SET SESSION sql_mode=''"`.

**Do not "fix" the column defaults** — WordPress and its plugins still write
zero-dates, so you'd just break writes instead.

### L-010 — `WORDPRESS_CONFIG_EXTRA` is ignored once `wp-config.php` exists

The official WordPress Docker image only writes `wp-config.php` on **first run**.
Set `WORDPRESS_CONFIG_EXTRA` on an existing install and nothing happens — no
error, no warning, no effect. You'll spend an hour wondering why your constant
isn't defined.

**Rule:** use `wp config set <KEY> <VALUE>` to add defines to an existing
install. Reserve `WORDPRESS_CONFIG_EXTRA` for genuinely fresh deployments.

### L-011 — Cap Apache's workers when running mod_php, and recycle children

The stock image ships `MaxRequestWorkers 150`. With mod_php, each prefork child
embeds a full PHP interpreter — measured at ~99 MB RSS — so Apache was permitted
to grow to roughly **14.6 GB** on a box with ~19 GB available that also ran a
4 GB database buffer pool and other services. One traffic spike or bot storm
away from swap.

`MaxConnectionsPerChild` also defaults to `0`, meaning children **never recycle**,
so any PHP memory leak accumulates for the life of the container.

**Rule:** measure actual child RSS, then set `MaxRequestWorkers` so
`workers × RSS` fits comfortably in available RAM. Set
`MaxConnectionsPerChild 1000` so leaks can't accumulate. The real fix is php-fpm
with a hard `pm.max_children`; the cap is the low-risk step until then.

---

## Migration and certificates

### L-012 — A reverse proxy won't request a new certificate while any certificate in its store covers the domain

A site was migrated with its live certificate copied into the new proxy's cert
directory, specifically so a strict-TLS CDN would survive the moment of the IP
flip. (ACME HTTP-01 can't issue before DNS points at the new origin — the
chicken-and-egg the seeding solves.) The flip was clean.

But afterwards `acme.json` was still **0 bytes** — the proxy had never issued its
own. Adding `tls.domains` didn't trigger it. Removing the domain-matched
certificate entry didn't either, because the store's **`defaultCertificate` still
covered the domain**.

Issuance requires the origin to hold **no** valid certificate for ~60 s, which
behind strict TLS means an error page for every visitor.

**Rule:** plan this up front. Either schedule a deliberate switchover window,
temporarily relax the CDN to non-strict for it, or — best for a CDN-fronted site
— use a **CDN Origin CA certificate** (long-lived, no ACME, no renewal cliff) and
skip the problem entirely.

### L-013 — An "is this configured?" grep that matches a commented-out example reports success and changes nothing

A cutover script guarded itself with `grep -q 'certResolver: le'`. That pattern
matched the **commented-out example** three lines below the real setting, so at
the actual cutover the script reported "already enabled", changed nothing, and
would have left the site on a borrowed certificate until it expired. It was
caught only by checking the file size of `acme.json`.

**Rule:** any "is this already configured?" check must strip comments first
(`grep -vE '^[[:space:]]*#'`) and must be verified against **real state** — the
running config, the issued certificate, the actual response header — not against
the text of a config file.

---

## Monitoring

### L-014 — To monitor a box you don't host, push outbound rather than opening it up

Monitoring a client's VM from our own Prometheus needed either inbound firewall
rules on their machine or a VPN daemon on it. Both are bigger asks than they
look on a box you'll eventually hand over.

What worked: one collector agent on the client box — replacing node_exporter,
cAdvisor, a Redis exporter, a MySQL exporter, and a log shipper, five containers
collapsed into one on a small host — pushing outbound to two exact ingest paths
behind basic auth **and** an IP allowlist.

Four details mattered: reuse an existing hostname (a new subdomain blocks on a
manual DNS change); scope by **path**, so the query APIs are never reachable,
only the write endpoints; generate the credential on the client box and transmit
only the hash, so plaintext never transits; and give the database exporter a
least-privilege user that cannot read site data.

**Rule:** verify the boundary in all three states — an unlisted IP must be
refused, allowlisted-without-credentials must be refused, allowlisted-with-
credentials must be accepted. And note that **pushed metrics have no `up`
series**, so agent liveness needs an `absent()` alert — which means "we've lost
visibility", not "the service is down". Keep an independent external probe so
those two failures stay distinguishable.

---

_Your lessons start at L-015. Same format: symptom, cause, rule._

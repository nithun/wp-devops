---
name: wp-object-cache-php
description: Redis object cache and PHP runtime tuning for WordPress. Read this when logged-in pages are slow, when the page cache is already in place and you need the next win, or when sizing OPcache. Covers verifying the object cache is actually connected, OPcache sizing, and the config trap that makes environment variables silently do nothing.
---

# Object cache and PHP tuning

The page cache handles anonymous traffic. This handles everything it can't:
logged-in users, admin, checkout, search, and every cache miss.

Measured effect on one site: logged-in rendering **1.55 s → 0.50 s**.

## First: is the object cache actually connected?

The most common finding is a `redis-cache` plugin sitting **active** in the admin
with **no Redis behind it**. WordPress happily falls back to its non-persistent
in-request cache, so nothing errors — you just get no benefit, forever.

```bash
wp redis status          # want: Status: Connected
wp cache flush           # should not error
ls -la wp-content/object-cache.php   # the drop-in must exist
```

Three things must all be true: the plugin is active, the drop-in exists, and
Redis is reachable. Check all three. The admin badge checks fewer.

## Wiring Redis

```yaml
redis:
  image: redis:7-alpine
  restart: unless-stopped
  command: ["redis-server","--maxmemory","512mb","--maxmemory-policy","allkeys-lru","--save",""]
  networks: [cache]
```

`--save ""` disables disk persistence — this is a cache, and losing it on restart
costs one slow page, not data. `allkeys-lru` means it evicts sensibly instead of
returning errors when full.

Put Redis on an **isolated network** with no route to the internet. Then it needs
no password, because nothing outside the stack can reach it. If Redis is exposed
at all, it needs authentication — unauthenticated Redis is one of the most
reliably exploited services on the internet.

Then define the connection **with WP-CLI**:

```bash
wp config set WP_REDIS_HOST redis
wp config set WP_REDIS_PORT 6379 --raw
wp redis enable
```

### The trap: `WORDPRESS_CONFIG_EXTRA` does nothing on an existing install

The official WordPress image only writes `wp-config.php` on **first run**. Set
`WORDPRESS_CONFIG_EXTRA` on a site that already exists and nothing happens — no
error, no warning, no effect. Hours have been lost here.

Use `wp config set` for anything on a live install. Reserve the environment
variable for genuinely fresh deployments.

### The other trap: WP-CLI vanishes

WP-CLI installed into a running container lives in the container filesystem, not
a volume. It disappears on the next `docker compose up -d`. Reinstall it before
any WP-CLI step rather than assuming yesterday's install survived.

## PHP tuning

The reference values are in [`stack/php-tuning.ini`](../../stack/php-tuning.ini):

```ini
memory_limit = 256M
opcache.enable = 1
opcache.memory_consumption = 256
opcache.interned_strings_buffer = 32
opcache.max_accelerated_files = 20000
opcache.revalidate_freq = 30
realpath_cache_size = 4096K
realpath_cache_ttl = 600
```

**`opcache.max_accelerated_files` is the one people get wrong.** The default is
around 10,000. A WordPress site with a page builder, a commerce plugin, and a
multilingual plugin exceeds that easily — and when it does, OPcache starts
evicting, so files get recompiled on every request and you lose most of the
benefit silently.

Check whether you're over the line:

```bash
php -r 'print_r(opcache_get_status(false)["opcache_statistics"]);'
```

Look at `num_cached_scripts` against your `max_accelerated_files`, and at
`opcache_hit_rate` — below 99% means it's thrashing.

`realpath_cache_size` matters more on WordPress than most applications because of
how many `include` paths it resolves per request. The default 16K is small.

## Process manager caps

**mod_php (Apache prefork):** each child embeds a full PHP interpreter. Measured
at ~99 MB RSS on a real site. The stock `MaxRequestWorkers 150` therefore permits
Apache to grow to roughly **14.6 GB** — enough to push a box into swap during a
bot storm.

```apache
MaxRequestWorkers       50     # measure your own RSS, then divide available RAM
MaxConnectionsPerChild  1000   # default 0 means children NEVER recycle
```

`MaxConnectionsPerChild 0` is the quiet one: any PHP memory leak accumulates for
the life of the container.

**php-fpm:** set a hard `pm.max_children` from measured child memory. Same
arithmetic, better mechanism. Enable the slow log — it tells you which requests
are actually slow, which is worth more than most guessing.

## Expectations

Object cache and PHP tuning are the **second and third** fixes, not the first. If
there is no page cache, go do that first — it's 10–100× against this tier's 2–3×.

And none of this helps if the constraint is single-thread CPU. Benchmark before
you tune (L-001).

## Checklist

- [ ] `wp redis status` reports Connected — not just the plugin being active
- [ ] `object-cache.php` drop-in exists
- [ ] Redis isolated from the internet, or authenticated
- [ ] Config set with `wp config set`, not `WORDPRESS_CONFIG_EXTRA`
- [ ] `opcache_hit_rate` >99% and `num_cached_scripts` under the limit
- [ ] Worker cap derived from **measured** child RSS
- [ ] `MaxConnectionsPerChild` non-zero (mod_php)
- [ ] Before/after logged-in TTFB recorded

## Related lessons

L-001, L-006, L-010, L-011.

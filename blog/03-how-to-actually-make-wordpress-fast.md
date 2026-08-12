---
title: "How to Actually Make WordPress Fast"
subtitle: "Two production sites, 100× faster — and the four-part upgrade that bought nothing"
tags: [wordpress, performance, caching, mysql, devops]
canonical: https://github.com/nithun/wp-devops
---

# How to Actually Make WordPress Fast

Most WordPress performance advice is a list of thirty things. Here is the useful
version, in order of payoff, from two sites I actually run:

1. **Page cache** — 10–100×
2. **Object cache** — 2–3×
3. **OPcache sizing** — 10–20%
4. **Process limits** — stability, not speed
5. **Database engine, PHP version** — supportability, not speed

That's the whole list. Most people start at 5 and never get to 1.

I know, because I did that. Let me show you what it cost.

## The modernization that bought nothing

A client site rendered a page in **1.58 seconds** on its new host, against 0.49 s
on the old one. Three times worse, on newer infrastructure. So we did the full
modernization:

- MariaDB 10.6 → **Percona 8.4**
- Apache + mod_php → **nginx + php-fpm**
- PHP 8.2 → **8.4**
- InnoDB buffer pool 128 MB → **1 GB**

Database engine, web server, language runtime, memory configuration. Four
upgrades, several days.

**Result: 1.55 seconds.** Thirty milliseconds out of fifteen hundred and eighty.
Nothing.

The bottleneck was **single-thread CPU inside PHP execution** — 3.5 GHz on the old
host versus 2.2 GHz on the new one. WordPress renders a page on one core, and not
one of those four upgrades makes a single core faster.

Then we added a page cache: **0.070 s.** Seven times faster than the *old* host,
on the slower CPU.

Then a Redis object cache, for logged-in users who bypass the page cache
entirely: **1.55 s → 0.50 s.** Parity with the old host, at 40% less clock speed.

The two changes that worked took an afternoon.

## Two minutes would have told us

Three measurements, run on both hosts beforehand:

| Test | Old host | New host | Ratio |
|---|---|---|---|
| PHP tight loop, 10M iterations | 0.143 s | 0.192 s | 1.34× slower |
| Single database query | 0.0040 s | 0.0099 s | 2.5× slower |
| Disk write (`dd`, 512 MB) | 256 MB/s | 159 MB/s | 1.6× slower |

None of those is catastrophic. The worst is 2.5×.

But a WordPress page makes *hundreds* of queries and millions of PHP operations.
Modest per-layer deficits compound across a full render into a 3× wall-clock gap —
and no single layer looks obviously guilty, which is exactly why we replaced all
of them.

**Measure the layer before you change the layer.** Two minutes, versus days.

## Step 1: the page cache (10–100×)

On the second site — 306,676 posts, 2.5 GB database, 41 GB of uploads — the
homepage took **1.6 seconds** and every single request ran full PHP.

There was a caching plugin installed. Configured. Active. Producing **zero** hits.

Not broken — working exactly as documented. **It refuses to cache any response
carrying a `Set-Cookie` header**, and a social-login plugin was calling
`session_start()` on every request. Every response had a cookie. So the cache
cached nothing, forever, while showing green in the admin.

This is the most common WordPress performance bug I see, and it's invisible from
the dashboard.

**Check yours right now.** Request the same page three times:

```bash
for i in 1 2 3; do
  curl -s -o /dev/null -w "run $i: %{time_starttransfer}s\n" https://yoursite.com/
done
```

If runs 2 and 3 aren't dramatically faster than run 1, you have no working page
cache — regardless of what's installed.

Use **GET, not HEAD**. `curl -I` skips GET-only header logic, so a working cache
looks broken and you'll chase a problem that doesn't exist. That one cost me an
hour.

**The fix is to cache at the web-server layer**, where you can tell it to ignore
the header the plugin can't:

```nginx
proxy_cache            WORDPRESS;
proxy_cache_key        "https$request_method$host$request_uri";
proxy_cache_valid      200 301 302 2h;
proxy_ignore_headers   Cache-Control Expires Set-Cookie X-Accel-Expires;
proxy_cache_bypass     $skip_cache;
proxy_no_cache         $skip_cache;
add_header X-Cache-Status $upstream_cache_status always;
```

**1.6–2.7 s → 15–18 ms.** Roughly 100–150×.

Three things people get wrong here:

**Bypass rules.** Never serve a cached page to someone who should see a
personalized one. Skip the cache for POST, query strings, `/wp-admin/`, and — most
importantly — any request carrying `wordpress_logged_in`. Caching a logged-in
user's page and serving it to strangers is a security incident, not a performance
bug. Verify by logging in and confirming you get `BYPASS`.

**Purge on publish.** Add a page cache to a publishing site without it and new
posts stop appearing. Your performance win becomes an outage report inside a day.
The cache key and directory levels must match exactly what your purge plugin
computes, or it deletes nothing and reports success.

**That header.** `add_header X-Cache-Status` is not optional. Without it you can't
tell a HIT from a MISS from outside, and you'll be guessing forever.

## Step 2: the object cache (2–3×)

The page cache handles anonymous traffic. This handles everything it can't:
logged-in users, admin, search, checkout, and every cache miss.

On that same site, the Redis object cache plugin was **active with no Redis behind
it**. Green badge in the admin. WordPress silently fell back to its
non-persistent in-request cache, so nothing errored and nobody noticed for months.

Three things must all be true — check all three, because the admin badge checks
fewer:

```bash
wp redis status                       # want: Connected
ls -la wp-content/object-cache.php    # the drop-in must exist
wp cache flush                        # must not error
```

**And a trap that costs hours:** the official WordPress Docker image only writes
`wp-config.php` on *first run*. Setting `WORDPRESS_CONFIG_EXTRA` on an existing
install does nothing at all — no error, no warning. Use `wp config set` instead.

## Step 3: OPcache (10–20%)

The default `opcache.max_accelerated_files` is around 10,000. A site with a page
builder, a commerce plugin, and a multilingual plugin blows past that easily — and
when it does, OPcache starts **evicting and recompiling on every request**,
silently.

```bash
php -r 'print_r(opcache_get_status(false)["opcache_statistics"]);'
```

If `opcache_hit_rate` is below 99%, or `num_cached_scripts` is near your limit,
raise it. I use 20,000 with 256 MB.

## Step 4: stop the server eating itself

Not a speed fix. A "site stays up" fix.

With mod_php, each Apache child embeds a full PHP interpreter — measured at ~99 MB
on a real site. The stock `MaxRequestWorkers 150` therefore permits Apache to grow
to about **14.6 GB**. On a box also running a 4 GB database buffer pool, one bot
storm puts you into swap.

```apache
MaxRequestWorkers       50      # measure YOUR child RSS, then divide available RAM
MaxConnectionsPerChild  1000    # default 0 means children never recycle
```

That second line is the quiet one. `MaxConnectionsPerChild 0` means any PHP memory
leak accumulates for the life of the process.

## Step 5: the database (usually not what you think)

Stock MySQL 8 ships a **128 MB** buffer pool regardless of your database size.
Against a 2,535 MB database that meant ~5% of the data could live in RAM:

- Buffer pool hit ratio: **86.3%** — 239 million of 1.74 billion reads hit disk
- `innodb_buffer_pool_wait_free`: **2183** — the pool was under real pressure

Raised to 4 GB: hit ratio **97.84%**, `wait_free` **0**.

```sql
SHOW GLOBAL STATUS LIKE 'Innodb_buffer_pool_read%';   -- want >99% hit ratio
SHOW GLOBAL STATUS LIKE 'Innodb_buffer_pool_wait_free';  -- want 0
```

Size the pool to hold your working set — and confirm the host has the RAM. A
buffer pool larger than available memory is worse than a small one.

Note this is a **configuration** change, not an engine change. Swapping the engine
bought 0 ms. Sizing the pool correctly bought a lot. They are not the same
project, and only one of them requires a migration.

## Was the modernization wasted?

No — but I sold it wrong.

We got a supported database, a supported PHP, a hard memory ceiling instead of a
configuration that permitted 14.6 GB of workers, and a slow query log. Those are
real wins worth real money when something breaks at 3 a.m.

They're just not *speed* wins. I pitched them as speed, and I was wrong. Sell that
work as **supportability**, and you'll be right and still get to do it.

## Images, briefly

On a content site, images are most of the page weight. Real-user data on one site
showed LCP at only 27% "Good" — P75 of 5,788 ms — and the worst offenders were
consistently unoptimized post feature images taking 4.5–6.4 s to render.

That's not a hardware problem and no amount of CPU fixes it. Two changes do most
of the work: generate WebP siblings and let the web server pick based on `Accept`,
and serve uploads directly from the web server without touching PHP at all.

And don't lazy-load your LCP element. WordPress lazy-loads by default and gets
this wrong on some themes — lazy-loading the hero image directly delays the metric
you're trying to improve.

## The short version

```bash
# 1. Is there a working page cache?  (three requests, GET not HEAD)
# 2. Is the object cache actually connected?  (wp redis status)
# 3. Is OPcache thrashing?  (opcache_hit_rate < 99%)
# 4. Can the web server eat all your RAM?  (workers × RSS)
# 5. Is the buffer pool smaller than the database?  (almost certainly yes)
```

Five checks. Most sites fail three of them, and the first one is worth more than
the other four combined.

## The tooling

The benchmark script, the stack templates with the reasoning written into every
config comment, and fourteen lessons these two sites taught me:

**[github.com/nithun/wp-devops](https://github.com/nithun/wp-devops)** — MIT.

The one file I'd point you at even if you never touch the rest is
[`scripts/bench.sh`](https://github.com/nithun/wp-devops/blob/main/scripts/bench.sh).
Run it on both hosts before your next migration.

---

*Running WordPress at a scale where this matters: **devops@xoyo.ad**.*

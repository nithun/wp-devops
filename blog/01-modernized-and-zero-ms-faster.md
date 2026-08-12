---
title: "I Modernized a WordPress Stack and It Got 0 ms Faster"
subtitle: "Two production sites, one uncomfortable lesson about where time actually goes"
tags: [wordpress, devops, performance, caching, mysql]
canonical: https://github.com/nithun/wp-devops
---

# I Modernized a WordPress Stack and It Got 0 ms Faster

A client's WordPress site was slow on its new home. 1.58 seconds to render a
page, against 0.49 seconds on the old host. Three times worse, on newer
infrastructure. So we did what everyone recommends.

We swapped MariaDB 10.6 for Percona 8.4. We replaced Apache with mod_php by
nginx with php-fpm. We moved PHP from 8.2 to 8.4. We raised the InnoDB buffer
pool from 128 MB to 1 GB.

Four upgrades. Database engine, web server, language runtime, memory
configuration. The full modernization.

**Result: 1.55 seconds.**

Thirty milliseconds. Out of fifteen hundred and eighty. Within the noise of the
measurement.

## Where the time actually was

The bottleneck was single-thread CPU inside PHP execution. The old host ran at
3.5 GHz; the new one at 2.2 GHz. WordPress renders a page on one core, and not
one of those four upgrades makes a single core faster.

Then we put an nginx micro-cache in front.

**0.070 seconds.** Seven times faster than the old host, on the slower CPU.

Then a Redis object cache, for logged-in users who bypass the page cache
entirely: **1.55 s → 0.50 s.** Parity with the old host, despite 40% less clock
speed.

The two changes that worked took an afternoon. The four that didn't took days.

## The measurements that would have told us in two minutes

Here's the part that stings. Three commands, run on both hosts before any of
this, would have predicted the whole outcome:

| Test | Old host | New host | Ratio |
|---|---|---|---|
| PHP tight loop, 10M iterations | 0.143 s | 0.192 s | 1.34× slower |
| Single database query | 0.0040 s | 0.0099 s | 2.5× slower |
| Disk write (`dd`, 512 MB) | 256 MB/s | 159 MB/s | 1.6× slower |

Look at those ratios. None of them is catastrophic. The worst is 2.5×.

Now consider that a WordPress page makes *hundreds* of database queries and
millions of PHP operations. Modest per-layer deficits, compounded across a full
page render, produce a 3× difference in wall-clock time — and no single layer is
obviously to blame, which is exactly why we replaced all of them.

The three tests take two minutes. The migration took days.

## The second site said the same thing louder

Around the same time we were running a 306,676-post news site. Different shape
entirely: 2.5 GB database, 41 GB of uploads across 1.4 million files, heavy
crawler traffic.

Origin response time: **1.6 seconds** for the homepage, 1.9 for an article. Every
single request ran full PHP.

Two findings from the audit:

**The Redis object cache plugin was active. There was no Redis.** The plugin sat
in the admin, enabled, green. Nothing behind it. WordPress silently fell back to
its non-persistent in-request cache, so nothing errored, and nobody noticed for
months.

**The page cache plugin was caching nothing.** WP Super Cache was installed,
configured, and producing zero hits. Not misconfigured — working exactly as
designed. It refuses to cache any response carrying a `Set-Cookie` header, and a
social login plugin was calling `session_start()` on every request. Every
response had a cookie. So the cache cached nothing, forever, while reporting
itself active.

We moved the cache to the nginx layer, where you can tell it to ignore that
header:

```nginx
proxy_ignore_headers Cache-Control Expires Set-Cookie X-Accel-Expires;
```

**1.6–2.7 s → 15–18 ms.** Roughly 100 to 150 times faster.

Then the database. Stock MySQL 8 ships a 128 MB buffer pool. Against a 2,535 MB
database that meant about 5% of the data could live in RAM:

- Buffer pool hit ratio: **86.3%** — 239 million of 1.74 billion reads went to disk
- `innodb_buffer_pool_wait_free`: **2183** — the pool was under real pressure

Raised it to 4 GB. Hit ratio **97.84%**, `wait_free` **0**, still climbing as the
pool warmed.

## What I'd tell you to do instead

**Measure the layer before you change the layer.** Run a PHP loop, one query, and
a `dd` on both hosts. Two minutes. Then you know.

**Then fix in this order**, because this is the order of payoff:

1. **Page cache** — anonymous HTML. Typically 10–100×.
2. **Object cache** — logged-in and uncacheable pages. Typically 2–3×.
3. **OPcache sizing** — the default `max_accelerated_files` is ~10,000, and a
   site with a page builder plus a commerce plugin blows past it, at which point
   it starts evicting and recompiling on every request, silently.
4. **Process manager caps** — for stability.
5. **Database engine, PHP major version** — for supportability.

Steps 4 and 5 were still worth doing on that client site. We got a supported
database, a hard memory ceiling instead of an Apache configuration that permitted
14.6 GB of workers, and a slow query log.

Those are real wins. They're just not *speed* wins, and I sold them as speed
wins, and I was wrong.

## Verify with GET, not HEAD

One small thing that cost an hour. When you check whether caching works:

```bash
curl -I https://example.com/     # WRONG
```

`HEAD` requests skip GET-only header logic. A perfectly working cache looks
uncached, and you go hunting for a problem that doesn't exist.

```bash
curl -s -o /dev/null -D - https://example.com/    # right
```

And learn to read the CDN's cache status. `DYNAMIC` and `BYPASS` are different
failures: `DYNAMIC` means the CDN was never asked to cache this — fix the rule.
`BYPASS` means a rule matched but a response header forbade it — fix the header.
They look equally red on a dashboard and they need opposite responses.

## What's still broken

In the interest of not pretending:

The news site spends about **88% of its requests on 404s** — legacy gallery URLs
from a plugin removed years ago, hammered by crawlers that still have them
indexed. It predates the migration and it isn't a regression, but it burns real
PHP on every hit. It's on the list.

Edge caching on that site still isn't enabled. The origin now emits cacheable
responses, so the CDN *could* cache them. It doesn't yet.

Both are in the site's open-problems file, dated, unfixed.

## The tooling

I packaged all of this — the benchmark script, the stack templates with the
reasoning written into the config comments, and the fourteen lessons these two
sites taught me — into a Claude Code toolkit:

**[github.com/nithun/wp-devops](https://github.com/nithun/wp-devops)**

It's MIT licensed. The part I'd actually point you at, even if you never use the
agents, is [`scripts/bench.sh`](https://github.com/nithun/wp-devops/blob/main/scripts/bench.sh)
— the two-minute benchmark. Run it on both hosts before your next migration.

The next post covers the other half: how the toolkit learns from each site it
works on, in six files.

---

*Running WordPress at a scale where this matters? I'm at **devops@xoyo.ad**.*

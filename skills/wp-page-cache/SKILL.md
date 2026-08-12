---
name: wp-page-cache
description: Install a page cache that actually caches. Read this before adding any caching to WordPress — including before installing a caching plugin. Covers nginx proxy_cache and fastcgi_cache, bypass rules, purge-on-publish, and the reasons PHP-level cache plugins commonly cache nothing while reporting themselves active.
---

# WordPress page cache

The single highest-payoff change available on almost any WordPress site.
Measured: **1.6–2.7 s → 15–18 ms** on one site, **1.58 s → 0.070 s** on another.
Nothing else in this repo comes close.

## Before you start: is there already one, and does it work?

Don't trust a dashboard. Request the same URL three times and compare:

```bash
for i in 1 2 3; do
  curl -s -o /dev/null -w "run $i: %{time_starttransfer}s\n" https://example.com/
done
curl -s -o /dev/null -D - https://example.com/ | grep -iE '^(x-cache|cf-cache-status|age|set-cookie)'
```

If runs 2 and 3 aren't dramatically faster than run 1, there is no working page
cache — whatever is installed.

**Use GET, never HEAD.** `curl -I` skips GET-only header logic, so a working
cache looks broken and you go chasing a problem that doesn't exist.

## Why the PHP-level plugin isn't working

The most common finding: a caching plugin installed, activated, configured, and
caching **zero** pages.

The reason is almost always `Set-Cookie`. PHP-level cache plugins refuse to cache
any response carrying one — correctly, since a cookie usually means the response
is personal. But on a real WordPress site *something* sets a cookie on every
request: a social login plugin calling `session_start()`, an analytics plugin, a
consent banner, a stats counter.

So the plugin sits there, active, doing nothing.

**Fix it at the web-server layer instead.** nginx can be told to ignore the
header for its own caching decisions while still passing it to the client.

## The nginx proxy_cache setup

For WordPress behind Apache/mod_php, put nginx in front as a caching proxy. (For
php-fpm, the same reasoning applies to `fastcgi_cache` — swap the directive
prefix.)

The working configuration is in [`stack/nginx-cache.conf`](../../stack/nginx-cache.conf).
The parts that matter:

```nginx
proxy_cache_path /var/cache/nginx/wordpress levels=1:2 keys_zone=WORDPRESS:100m
                 inactive=2h max_size=2g use_temp_path=off;

location / {
    proxy_pass http://wordpress:80;

    proxy_cache           WORDPRESS;
    proxy_cache_key       "https$request_method$host$request_uri";
    proxy_cache_valid     200 301 302 2h;

    # THE line. Without it, the upstream's Set-Cookie and Cache-Control headers
    # prevent caching entirely — same failure as the PHP plugin.
    proxy_ignore_headers  Cache-Control Expires Set-Cookie X-Accel-Expires;

    proxy_cache_bypass    $skip_cache;
    proxy_no_cache        $skip_cache;

    # serve stale rather than a 502 while the backend is restarting or slow
    proxy_cache_use_stale updating error timeout http_500 http_503;
    proxy_cache_background_update on;
    proxy_cache_lock      on;

    add_header X-Cache-Status $upstream_cache_status always;
}
```

`add_header X-Cache-Status` is not optional. Without it you cannot tell a HIT
from a MISS from outside, and you will be guessing forever.

## Bypass rules — get these wrong and you leak sessions

Never serve a cached page to someone who should see a personalized one:

```nginx
set $skip_cache 0;
if ($request_method = POST)                       { set $skip_cache 1; }
if ($query_string != "")                          { set $skip_cache 1; }
if ($request_uri ~* "/wp-admin/|/xmlrpc.php|wp-.*\.php|/feed/|sitemap(_index)?\.xml") { set $skip_cache 1; }
if ($http_cookie ~* "comment_author|wordpress_[a-f0-9]+|wp-postpass|wordpress_logged_in") { set $skip_cache 1; }
```

The cookie rule is the one that matters most. `wordpress_logged_in` means an
authenticated user; caching their page and serving it to strangers is a security
incident, not a performance bug.

Sites with a cart or checkout need those paths in the bypass list too.

**Verify every bypass explicitly.** Log in, request a page, confirm
`X-Cache-Status: BYPASS`. Then log out and confirm you get `HIT`.

## Purge on publish — non-negotiable on a publishing site

Add a page cache without purging and **new posts stop appearing**. The homepage
serves a cached copy until the TTL expires. This turns a performance win into an
outage report within a day.

Install a purge bridge (`nginx-helper` with the unlink method is the usual
choice) and configure `purge_homepage_on_edit`, `purge_archive_on_edit`, and
`purge_page_on_mod`.

Two things must line up exactly or the purge deletes nothing and reports success:

1. **The cache key.** The purge plugin computes a file path from a key it assumes.
   If nginx uses a different `proxy_cache_key`, the paths don't match. Hardcode
   the scheme (`https$request_method$host$request_uri`) so it matches what the
   plugin computes.
2. **The `levels=` setting.** `levels=1:2` produces a specific directory shape.
   Change it and the plugin looks in the wrong place.

Then there's file access: the purge runs as the **PHP process user** inside the
WordPress container, deleting files written by the **nginx worker** in another
container. They must share the cache directory as a volume and run as the same
uid. Running nginx workers as `www-data` (uid 33) to match the WordPress
container is the simplest way.

**Verify it:** publish a test post, then confirm the homepage cache file is gone
and the next request is a MISS.

## Ordering: static assets before the catch-all

nginx evaluates regex locations top-down and takes the first match. Put uploads
and static-asset blocks **above** `location /`.

One trap worth naming: if your cache container only bind-mounts `wp-content`, you
cannot serve `/wp-includes/*` from disk — those files aren't there. That location
must **proxy** and add cache headers, not use `root`. The generic recipes on the
internet get this wrong and 404 every core asset.

## Then check the CDN separately

An origin cache and a CDN cache are different problems. The origin can report
perfect HITs while the CDN caches nothing, because `proxy_ignore_headers` hides
`Set-Cookie` from nginx's own decision but **still passes it downstream**, and no
CDN will cache a response carrying it.

Read the status string:

- `DYNAMIC` — the CDN was never asked to cache this. No rule matched. Fix the rule.
- `BYPASS` — a rule matched but a header forbade it. Fix the header.

If a cookie is the cause, fix it in PHP: strip the offending cookie specifically
and re-emit the rest. Don't strip all cookies — you'll break logins.

## Checklist

- [ ] Confirmed no working cache exists (three-request test, GET not HEAD)
- [ ] `proxy_ignore_headers` includes `Set-Cookie`
- [ ] `X-Cache-Status` header exposed
- [ ] Bypass rules cover admin, POST, query strings, logged-in cookies, cart
- [ ] Verified logged-in requests BYPASS and anonymous requests HIT
- [ ] Purge-on-publish installed, key and `levels=` matched, uid shared
- [ ] Verified by publishing a test post
- [ ] Static asset locations ordered above `location /`
- [ ] Before/after TTFB recorded in `site-profile.md`

## Related lessons

L-002, L-003, L-004, L-005.

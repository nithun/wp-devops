---
name: wp-deploy-stack
description: Stand up the golden-path WordPress stack on a VPS. Read this when deploying WordPress with Docker Compose behind a reverse proxy. Covers the layer order, why the proxy must point at the cache container, first-boot sequencing, secrets handling, and how to verify the deployment actually works.
---

# Deploying the stack

The Mode A golden path. Templates are in [`stack/`](../../stack/), and every
tuned value carries the reasoning for it in a comment — read those before
changing numbers.

```
reverse proxy ─→ nginx-cache ─→ wordpress:6-php8.3-apache ─→ mysql:8.0
                                        └───────────────→ redis:7-alpine
```

## The layer order is the whole design

| Layer | Job |
|---|---|
| Reverse proxy | TLS termination, routing, certificates |
| nginx-cache | Page cache, static assets, WebP negotiation |
| WordPress | PHP. Should only see requests the cache couldn't serve |
| MySQL | Data |
| Redis | Object cache, on an isolated network |

**Point the reverse proxy at the cache container, not at WordPress.** Getting
this backwards is the most common deployment error in this stack: everything
works, the cache reports itself healthy, and it serves nothing because no traffic
goes through it.

Verify explicitly — request a page twice and confirm `X-Cache-Status: HIT` on the
second.

## Networks

Two networks, deliberately:

- **`edge`** — external, shared with the reverse proxy. The proxy, the cache, and
  WordPress live here.
- **`cache`** — internal bridge. Redis and WordPress only.

Redis on an isolated network with no internet route needs no password. If Redis
is reachable from outside, it needs authentication — unauthenticated Redis is one
of the most reliably exploited services on the internet.

The database is only reachable by WordPress. Never publish port 3306.

## Secrets

Copy `.env.example` to `.env` and generate real passwords:

```bash
openssl rand -base64 24
```

- **A distinct password per site.** Reusing one across sites means one compromise
  is all of them.
- **`.env` is gitignored.** Check before committing, every time.
- **Never echo a credential**, never pass one as a command-line argument — `ps`
  shows those to every user on the box.

## First boot, in order

1. **Database first.** Wait for it to be genuinely ready, not merely started:
   ```bash
   docker compose up -d db
   until docker compose exec -T db mysqladmin ping --silent 2>/dev/null; do sleep 2; done
   ```
   `depends_on` only waits for the container to start, not for MySQL to accept
   connections.
2. **WordPress**, then the cache, then Redis.
3. **Install WP-CLI** in the WordPress container — and know it will vanish on the
   next recreate, because it lives in the container filesystem, not a volume
   (L-008). Reinstall before any WP-CLI step rather than assuming.
4. **Configure with `wp config set`**, not `WORDPRESS_CONFIG_EXTRA`, which is
   ignored once `wp-config.php` exists (L-010).
5. **Enable the object cache:** `wp redis enable`, then confirm with
   `wp redis status` that it says Connected.

## Tuning: read the comments before changing numbers

The stack templates carry the reasoning inline. Two that need adjusting per host:

**`mysql-tuning.cnf`** — `innodb_buffer_pool_size` is set to hold the working set
in RAM. The reference value assumes a 2.5 GB database on a box with RAM to spare.
Size it to your database, confirm the host has the memory, and keep it a multiple
of `instances × chunk_size`. The I/O capacity values assume SSDs — **do not copy
them onto spinning disks.**

**`apache-tuning.conf`** — `MaxRequestWorkers` derives from measured child RSS
(~99 MB with mod_php). Measure your own and divide available RAM. The stock 150
permits Apache to grow to ~14.6 GB (L-011).

## Verify before you call it done

```bash
curl -s -o /dev/null -w 'home:  %{http_code} %{time_starttransfer}s\n' https://example.com/
curl -s -o /dev/null -w 'post:  %{http_code} %{time_starttransfer}s\n' https://example.com/some-post/
curl -s -o /dev/null -w 'admin: %{http_code}\n' https://example.com/wp-admin/
curl -s -o /dev/null -D - https://example.com/ | grep -i x-cache-status
echo | openssl s_client -connect example.com:443 2>/dev/null | openssl x509 -noout -dates
```

Confirm, specifically:

- [ ] Homepage and a post both render
- [ ] `/wp-admin/` returns a login form
- [ ] Second request is a cache HIT
- [ ] Logged-in request is a BYPASS (log in and check — a cached logged-in page
      served to strangers is a security incident)
- [ ] Certificate valid, with a renewal mechanism that will actually fire (L-012)
- [ ] `wp redis status` says Connected
- [ ] A test post publishes and appears on the homepage (proves purge works)
- [ ] Backups configured **and a restore drilled**

## Then

Set up backups (`wp-backup-restore`), monitoring (`wp-monitoring`), and hardening
(`wp-hardening`) before considering the deployment finished. A site with no
verified backup is not deployed; it's exposed.

Record the real stack, scale, and baseline numbers in `site-profile.md`.

## Related lessons

L-006, L-008, L-010, L-011, L-012.

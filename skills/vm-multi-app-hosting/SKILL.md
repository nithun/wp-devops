---
name: vm-multi-app-hosting
description: Run many independent web apps on one server without them interfering with each other. Read this when hosting a second app on a box that already has one, when adding a site to a shared reverse proxy, or when designing the layout of a general-purpose host. Covers the shared edge network, per-stack isolation, certificates, resource limits, and the failure modes of sharing a machine.
---

# Hosting multiple apps on one server

One reverse proxy owns ports 80 and 443. Everything else is a self-contained
stack that joins a shared network and declares which hostname it wants.

Once this is in place, adding an app is one directory and one `docker compose up`
— no proxy reconfiguration, no port bookkeeping, no downtime for the apps already
running.

Reference scale: one 8-thread / 31 GB dedicated box currently runs **52
containers across eleven stacks** — a large WordPress site, a full mail server, a
monitoring stack, two Frappe/ERP applications, three Node.js sites, a static
site, a helpdesk, and a VPN exit node. Load average sits around 1.0.

## The layout

```
/opt/stacks/
├── proxy/            # Traefik. Owns :80 and :443. Nothing else binds them.
│   ├── docker-compose.yml
│   ├── traefik.yml
│   └── dynamic.yml
├── site-a/           # each app: its own compose file, .env, volumes, backup
│   └── docker-compose.yml
├── site-b/
├── monitoring/
└── mail/
```

One directory per stack, each mirrored in git. The rule that makes this work:
**a stack may depend on the proxy, and on nothing else.** No shared database
container, no shared PHP pool, no cross-stack volume. Two apps sharing a database
container means one app's migration is the other app's outage.

## The shared edge network

Create it once, outside any stack:

```bash
docker network create edge
```

Every stack declares it as external:

```yaml
networks:
  edge: {external: true}
```

Only containers that need to receive public traffic join `edge`. Databases and
caches go on a **stack-local network** and are never reachable from other stacks:

```yaml
services:
  app:
    networks: [edge, internal]
  db:
    networks: [internal]      # not on edge — unreachable from anywhere else
networks:
  edge: {external: true}
  internal: {driver: bridge}
```

This is the isolation boundary. Get it right and one compromised app can't reach
another app's database. **Never publish a database port to the host.**

## Routing

Traefik reads container labels and routes by hostname:

```yaml
labels:
  - traefik.enable=true
  - traefik.http.routers.site-a.rule=Host(`site-a.com`) || Host(`www.site-a.com`)
  - traefik.http.routers.site-a.entrypoints=websecure
  - traefik.http.routers.site-a.tls.certresolver=le
  - traefik.http.services.site-a.loadbalancer.server.port=80
```

**Router names must be unique across the whole host**, not just within a stack.
Two stacks both naming a router `web` will silently fight, and the symptom —
one site intermittently serving another site's content — is deeply confusing.
Name routers after the stack.

**If a stack has a cache container in front of its app, the label goes on the
cache**, not the app. Putting it on the app bypasses the cache while leaving it
running and apparently healthy. This is the most common error when adding a
cached site to a shared proxy.

## Certificates

Traefik requests per-hostname certificates automatically. Two things to know
before you rely on it:

**HTTP-01 needs DNS pointing at this box already.** During a migration it can't
issue for a domain that still resolves elsewhere — which is exactly when you need
the certificate. Plan for it (see `wp-migrate-cutover`).

**DNS-01 solves that, but a single API token is one account.** If your domains
are spread across several DNS accounts, one DNS-01 resolver can only serve the
domains in the account its token belongs to. Everything else falls back to
HTTP-01. Know which domains are in which account before you design around it.

And the trap that has no gapless workaround: **a proxy will not request a new
certificate while any certificate in its store already covers the domain**,
including the store's default certificate (L-012). Seeding a cert to survive a
cutover works, and then it silently never renews.

## Resource limits — the part people skip

On a shared box, an unbounded app is everyone's problem. One runaway process
takes down every site on the machine, and the failure looks like "the whole
server is broken" rather than "app B has a memory leak".

Set explicit limits on the memory-hungry pieces:

```yaml
services:
  db:
    mem_limit: 4g
  search:
    mem_limit: 2g
```

Size the greedy ones first — databases, search engines, graph stores — then fit
everything else in what's left. Leave real headroom for the page cache; the OS
using free RAM for cache is a feature, not waste.

Two specific ceilings worth checking, because both default badly:

- **InnoDB buffer pool** defaults to 128 MB regardless of database size (L-006).
- **Apache with mod_php** defaults to 150 workers at ~99 MB each — permission to
  consume ~14.6 GB (L-011).

Two databases each sized as though they owned the box will overcommit it, and
you'll find out during a traffic spike.

## Backups are per stack

Each stateful stack gets its own backup script, its own cron slot, and its own
offsite destination path. Stagger the schedules — three database dumps starting
at 02:00 together will spike I/O and slow every site on the box.

Order by size, largest first, so the long one isn't queued behind the short ones.

**Every stateful stack needs one.** The common failure isn't a broken backup
script, it's a stack that quietly never got one — easy to miss when there are
eleven. Audit the list against `/etc/cron.d/` periodically rather than trusting
memory.

## Monitoring is per host and per stack

Run one monitoring stack on the box covering: per-container CPU and memory, disk
space, the reverse proxy's request and error rates, certificate expiry, and
backup freshness for every stateful stack.

Per-container metrics are what let you answer "which app is eating the box?"
without guessing — the single most valuable question on a shared host.

## What to keep off the box

Shared hosting has a real blast radius. Keep off it:

- Anything with a compliance boundary that shared infrastructure violates
- Anything whose traffic is genuinely unpredictable
- Anything you'd need to reboot the host for

And know what a host-level failure costs. When one box runs eleven stacks, a
kernel panic is eleven outages. That may be an entirely acceptable trade for the
cost saved — but make it deliberately, and make sure restore paths exist for all
eleven.

## Adding an app

1. `mkdir /opt/stacks/<name>/`, write `docker-compose.yml`, commit it to git
2. Join `edge`; keep data services on a stack-local network
3. Add Traefik labels with a **unique** router name
4. Set `mem_limit` on anything memory-hungry
5. `docker compose up -d` — other stacks are untouched
6. Verify the certificate issued, and that the **right** stack answers the hostname
7. If stateful: backup script, cron slot, offsite path, **and a restore drill**
8. Add it to monitoring

## Checklist

- [ ] One proxy owns 80/443; nothing else binds them
- [ ] `edge` external; data services on stack-local networks only
- [ ] No database port published to the host
- [ ] Router names unique across the host
- [ ] Label on the cache container where one exists, not the app behind it
- [ ] Certificate strategy accounts for DNS account boundaries
- [ ] `mem_limit` on greedy services; total under host RAM with headroom
- [ ] Every stateful stack has a backup, staggered, with a drilled restore
- [ ] Per-container metrics collected
- [ ] Each stack's compose file in git

## Related lessons

L-006, L-011, L-012.

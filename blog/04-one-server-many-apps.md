---
title: "One Server, Eleven Apps"
subtitle: "52 containers on a single box, load average 1.0 — the layout that makes it boring"
tags: [devops, docker, traefik, self-hosting, sysadmin]
canonical: https://github.com/nithun/wp-devops
---

# One Server, Eleven Apps

One 8-thread, 31 GB dedicated box. Fifty-two containers. Eleven independent
stacks:

- A 300,000-post WordPress site
- A full mail server
- A monitoring stack
- Two ERP applications
- Three Node.js sites
- A static site
- A helpdesk
- A VPN exit node

Load average sits around 1.0. Adding a twelfth app is one directory and one
command, with no downtime for any of the eleven.

Here's the layout that makes that unremarkable rather than terrifying.

## The core idea

**One reverse proxy owns ports 80 and 443. Nothing else binds them.**

Every app is a self-contained stack that joins a shared Docker network and
declares, in its own compose file, which hostname it wants. The proxy watches for
that and routes accordingly.

The consequence is the part that matters: **adding an app touches no existing
app's configuration.** No editing a central nginx config, no port bookkeeping, no
restarting the proxy and holding your breath.

```
/opt/stacks/
├── proxy/            # Traefik. Owns :80 and :443.
├── site-a/           # each app: own compose file, own .env, own volumes
├── site-b/
├── monitoring/
└── mail/
```

One directory per stack, each mirrored in git.

## The rule that keeps it sane

**A stack may depend on the proxy, and on nothing else.**

No shared database container. No shared PHP pool. No cross-stack volumes.

This feels wasteful — why run five database containers when one would do? Because
the moment two apps share a database container, one app's migration is the other
app's outage, and one app's tuning is the other app's regression. You bought some
RAM back and sold your ability to touch anything independently.

Isolation is what makes eleven stacks manageable by one person.

## Networks are the security boundary

Create the shared network once, outside any stack:

```bash
docker network create edge
```

Then each stack joins it — but **only the containers that need public traffic**:

```yaml
services:
  app:
    networks: [edge, internal]
  db:
    networks: [internal]      # not on edge — invisible to every other stack
networks:
  edge: {external: true}
  internal: {driver: bridge}
```

That's the whole isolation model. App containers can talk to the proxy. Databases
and caches sit on a stack-local network, unreachable from anywhere else on the
box.

Get this right and a compromised app can't reach another app's database. Get it
wrong — put everything on one network for convenience — and you've built eleven
apps with one shared blast radius.

**Never publish a database port to the host.** Not `127.0.0.1:3306` either, unless
you genuinely need it. Containers on the same network reach each other by name.

## Routing, by label

```yaml
labels:
  - traefik.enable=true
  - traefik.http.routers.site-a.rule=Host(`site-a.com`) || Host(`www.site-a.com`)
  - traefik.http.routers.site-a.entrypoints=websecure
  - traefik.http.routers.site-a.tls.certresolver=le
  - traefik.http.services.site-a.loadbalancer.server.port=80
```

Certificates are requested automatically per hostname.

**Two things that bite here.**

*Router names are global.* They must be unique across the entire host, not just
within a stack. Two stacks both naming a router `web` will fight, and the symptom
— one site intermittently serving another site's content — is genuinely baffling
until you know. Name routers after the stack.

*Put the label on the right container.* If a stack has a cache container in front
of its app, the router points at **the cache**. Point it at the app and you bypass
the cache entirely while it sits there running, healthy, and useless. This is the
single most common mistake when adding a cached site to a shared proxy, and
nothing warns you.

## Certificates have a trap with no clean workaround

Automatic certificates work beautifully until a migration.

**HTTP-01 validation needs DNS already pointing at this box** — which it isn't,
during the exact window when you need the certificate to exist. So the natural
plan is: copy the existing certificate over, flip DNS, let the proxy take over
renewal afterwards.

That works for the flip. And then it silently never renews.

**A proxy will not request a new certificate while any certificate in its store
already covers the domain** — including the store's *default* certificate. We did
this. The cutover was clean. Weeks later the ACME store was still 0 bytes. Adding
domain config didn't trigger issuance. Removing the copied certificate didn't
either, because the default still matched.

Getting it to issue requires the origin to hold **no** valid certificate for about
a minute — which behind a strict-TLS CDN means an error page for every visitor.

The clean answer for a CDN-fronted site is a **CDN Origin CA certificate**:
long-lived, no ACME, no renewal cliff, problem gone.

And one more, if your domains span multiple DNS accounts: a DNS-01 resolver uses
one API token, and one token means one account. Domains outside it fall back to
HTTP-01. Know which domains live where *before* you design around it.

## Limits, or one app takes down eleven

On a shared box, an unbounded app is everyone's problem — and the failure presents
as "the whole server is broken" rather than "app B has a memory leak."

```yaml
services:
  db:
    mem_limit: 4g
```

Size the greedy services first — databases, search engines, graph stores — then
fit everything else into what's left. Leave real headroom: the OS using free RAM
for page cache is a feature.

Two defaults that will hurt you specifically:

- **InnoDB buffer pool defaults to 128 MB** regardless of database size. Correct
  for nobody.
- **Apache with mod_php defaults to 150 workers** at roughly 99 MB each — standing
  permission to consume ~14.6 GB.

Two databases each configured as though they owned the machine will overcommit
it, and you'll discover that during a traffic spike.

## Backups are per stack, and staggered

Each stateful stack gets its own backup script, its own cron slot, and its own
offsite path.

Stagger them. Three database dumps all starting at 02:00 will spike I/O and slow
every site on the box. Order by size, largest first, so the long job isn't queued
behind the short ones. On this box the WordPress stack — 41 GB across 1.4 million
files — goes first at 01:30, and delta sync keeps each nightly run to about 85
seconds after the initial push.

**The real failure mode isn't a broken backup script. It's a stack that quietly
never got one.** With eleven stacks that's easy — and invisible until you need it.
Audit the list against your actual cron entries periodically instead of trusting
memory.

And a backup you haven't restored isn't a backup. Drill it, and write down the
date.

## Monitoring answers one question

Run one monitoring stack covering: per-container CPU and memory, disk, the proxy's
request and error rates, certificate expiry, and backup freshness for every
stateful stack.

Per-container metrics are what let you answer **"which app is eating the box?"**
without guessing. On a shared host that's the question you'll ask most.

## The honest trade-offs

**A host-level failure is eleven outages.** A kernel panic, a full disk, a bad
`apt upgrade` — all eleven, at once. That's often a completely fine trade for the
cost saved, but make it deliberately, and make sure a restore path exists for
every stack, not just the important one.

**Some things shouldn't live here.** Anything with a compliance boundary that
shared infrastructure violates. Anything with genuinely unpredictable traffic.
Anything you'd need to reboot the host for.

**Discipline is load-bearing.** This layout stays manageable *because* nothing
shares state. The first time you let two apps share a database container "just for
now", you've started unwinding it.

## Adding the twelfth app

1. `mkdir /opt/stacks/<name>/`, write the compose file, commit it
2. Join `edge`; keep data services on a stack-local network
3. Traefik labels, unique router name
4. `mem_limit` on anything hungry
5. `docker compose up -d` — nothing else is touched
6. Verify the certificate issued and the right stack answers the hostname
7. If stateful: backup script, staggered cron slot, offsite path, restore drill
8. Add to monitoring

Steps 7 and 8 are the ones that get skipped, and they're the ones you'll want at
3 a.m.

## The write-up

The full version — including the compose templates, the network layout, and the
failure modes above — is a skill in an MIT-licensed Claude Code toolkit:

**[github.com/nithun/wp-devops](https://github.com/nithun/wp-devops)** →
[`skills/vm-multi-app-hosting`](https://github.com/nithun/wp-devops/blob/main/skills/vm-multi-app-hosting/SKILL.md)

It's aimed at WordPress, but this particular pattern doesn't care what your apps
are written in.

---

*Consolidating a pile of servers onto fewer boxes: **devops@xoyo.ad**.*

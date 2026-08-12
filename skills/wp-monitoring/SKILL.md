---
name: wp-monitoring
description: Know when a WordPress site breaks, before the user tells you. Read this when setting up probes, alerting, or log collection — especially for a host you do not control. Covers assertion-based uptime checks, cache hit rate from access logs, backup freshness, and push-based monitoring with its missing-up-series trap.
---

# Monitoring

The goal is to find out from a monitor, not from the site owner.

## Probe content, not status codes

A 200 proves the web server answered. It does not prove the site works. A cached
error page, a white screen of death, and a database connection error page all
return 200 cheerfully.

**Assert on content:** probe a real page and require a string that only appears
when the site is genuinely rendering — a phrase from the footer, a known post
title.

Probe from outside your own network, and probe:

- The homepage
- A single post (exercises a different code path and the cache)
- `/wp-admin/` returning a login form (proves PHP and the database are alive)

### Probe the origin, not just the edge

If a CDN sits in front, an edge probe can pass happily while the origin is down —
the CDN serves cached copies until the TTL expires, and then everything fails at
once with no warning. Probe the origin directly by pinning the address:

```bash
curl -s -o /dev/null -w '%{http_code}\n' \
  --resolve example.com:443:ORIGIN.IP.HERE https://example.com/
```

## Cache hit rate — the leading indicator

When the page cache breaks, the site doesn't go down. It gets slow, PHP load
climbs, and *then* it goes down. Hit rate falling is the early warning.

Put the cache result in the access log:

```nginx
log_format cachelog '$remote_addr $host "$request" $status '
                    'cache=$upstream_cache_status rt=$request_time urt=$upstream_response_time';
```

Ship those logs and alert when the HIT ratio drops below its normal band. A cache
that silently stopped purging, or stopped caching after a config change, shows up
here first and nowhere else.

## The rest of the minimum set

- **Certificate expiry**, with enough lead time to actually act — 14 days, not 2.
- **Disk space.** Uploads grow, backups accumulate, logs rotate badly.
- **Backup freshness.** Alert if last night's backup didn't complete. A backup
  system that fails silently for three weeks equals no backup system.
- **PHP error rate**, from the container or fpm log. A sudden jump usually means
  a plugin auto-updated.
- **Database health:** buffer pool hit ratio, slow query count, connection count.
- **404 rate.** A 404 flood on a site without a page cache burns full PHP on every
  hit. One site was spending ~88% of its requests on legacy URLs from a
  long-removed gallery plugin.

## Monitoring a host you don't control

For a client's box, or anything you'll eventually hand over, **push outbound**
rather than asking them to open their firewall. Getting inbound ports opened is a
round trip and a standing security exception on someone else's machine.

The shape that works: one collector agent on their box — replacing a node
exporter, a container exporter, a database exporter, and a log shipper, five
containers collapsed into one on a small host — pushing to your ingest.

Four details that mattered in practice:

1. **Reuse an existing hostname.** A new subdomain blocks on a manual DNS change,
   which blocks the whole rollout.
2. **Scope by path.** Expose only the write endpoints. The query APIs must never
   be reachable — otherwise you've published everyone's metrics.
3. **Generate the credential on their box** and transmit only the hash, so the
   plaintext never transits.
4. **Least-privilege database exporter user** — enough to read performance
   statistics, not enough to read site data.

### Verify the boundary by crossing it

Asserting an allowlist works is not evidence. Test all three states:

| From | Credentials | Expected |
|---|---|---|
| Unlisted IP | any | refused |
| Allowlisted IP | none | refused |
| Allowlisted IP | valid | accepted |

### The missing `up` series

**Pushed metrics have no `up` series.** With a pull model, the monitoring system
knows a target is down because scraping failed. With push, silence is
indistinguishable from a healthy-but-idle agent.

Agent liveness needs an `absent()` alert. And be precise about what it means: it
fires when **you have lost visibility**, not when the service is down. Those are
different incidents with different responses.

Keep an independent external probe so the two stay distinguishable. "The agent
stopped reporting but the site is up" and "the site is down" should never arrive
as the same alert.

## Alert design

Every alert should say what broke, how you know, and what to do. An alert nobody
can act on trains people to ignore alerts — including the one that mattered.

Prefer few, high-signal alerts. Ten noisy alerts are worse than three good ones,
because the noise is what teaches everyone to stop looking.

## Checklist

- [ ] Probes assert on content, not just status codes
- [ ] Origin probed directly, not only through the CDN
- [ ] Cache hit rate collected and alerted on
- [ ] Certificate expiry, disk, backup freshness, error rate covered
- [ ] For pushed metrics: `absent()` liveness alert, worded as lost visibility
- [ ] Boundary verified in all three states
- [ ] Every alert names an action

## Related lessons

L-014.

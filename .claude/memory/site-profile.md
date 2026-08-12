# Site profile

_Status: **UNPROFILED**_

This file is the agent's memory of **your** WordPress site. It starts empty. Ask
Claude to "profile my WordPress site" and it will fill this in, then keep
refining it after every task.

Anything below that can change outside this repo — a DNS record, a plugin's
active state, a dashboard toggle, whether a host is up — carries the date it was
last checked live, like `[checked 2026-08-12]`. **A claim with no date is not
evidence.** Re-check before letting it steer a diagnosis (see L-001, and the
"verify against the world" section of `CLAUDE.md`).

---

## Mode

`A` (golden path — we control the host) or `B` (adopt existing — SSH + WP-CLI
only). This determines which skills can apply.

- **Mode:** _unknown_

## Access

How to reach the site. **Never record passwords or key contents here** — only
which named credential to use and where it lives.

- **Host:** _unknown_
- **SSH:** _unknown_
- **WP-CLI available:** _unknown_
- **Docker/Compose available:** _unknown_

## Stack

- **Web server:** _unknown_
- **PHP version + SAPI:** _unknown_ (mod_php or php-fpm?)
- **Database:** _unknown_ (engine, version, size)
- **Object cache:** _unknown_
- **Page cache:** _unknown_
- **CDN / proxy in front:** _unknown_
- **TLS:** _unknown_ (issuer, renewal mechanism, expiry)

## Scale

The numbers that decide what's worth doing.

- **Posts / pages:** _unknown_
- **Database size:** _unknown_
- **`wp-content` size:** _unknown_
- **Traffic shape:** _unknown_ (requests/min, anonymous vs logged-in ratio)
- **Bot / crawler noise:** _unknown_

## Baseline measurements

Fill from `scripts/bench.sh` and record the date. These are what every later
"we made it faster" claim gets compared against.

| Measurement | Value | Date |
|---|---|---|
| Homepage TTFB (cold) | — | — |
| Homepage TTFB (cached) | — | — |
| Single post TTFB | — | — |
| PHP tight loop | — | — |
| Single DB query | — | — |
| Disk write (`dd`) | — | — |
| DB buffer pool hit ratio | — | — |

## Plugins that matter

Not the full list — only the ones with operational consequences: anything
emitting cookies (L-002), anything writing to the web root (L-008), anything
that caches, and anything that hooks publish.

- _none recorded yet_

## Known quirks

Site-specific things that have bitten us here.

- _none recorded yet_

## Backups

- **Schedule:** _unknown_
- **Destination:** _unknown_
- **Retention:** _unknown_
- **Last verified by test restore:** **never** ← a backup is not a backup until
  it has been restored

## Monitoring

- **Uptime probe:** _unknown_
- **Alert destination:** _unknown_
- **Log collection:** _unknown_

## Open problems

Things we know are wrong and haven't fixed. Being honest here is worth more than
looking finished.

- _none recorded yet_

---
title: "The Database Was Downloadable From the Website"
subtitle: "What a read-only audit found on a 300,000-post WordPress site nobody had looked at in three years"
tags: [wordpress, security, devops, sysadmin, infosec]
canonical: https://github.com/nithun/wp-devops
---

# The Database Was Downloadable From the Website

Seven gigabytes of raw `.sql` dumps were sitting inside the public web root. In a
directory with `777` permissions. Including the user table, with password hashes.

That was finding number four.

I'd been handed a regional entertainment portal — around 300,000 published posts,
a deep gallery archive, real daily traffic — and asked a simple question: *is this
okay?*

The audit was read-only. Nothing installed, nothing restarted, nothing deleted.
Just look, and write down what's there. Here's what was there.

## The server had not been rebooted in 1,077 days

CentOS 7. End of life since June 2024. Kernel from August 2020, never updated —
which is what a three-year uptime actually means. Not reliability. Just three
years of kernel security patches that were never applied.

Everything on top of it was equally frozen:

| Component | Version | Status |
|---|---|---|
| OS | CentOS 7 | EOL June 2024 |
| PHP | 7.3 | EOL December 2021 |
| MySQL | 5.7 | EOL October 2023 |
| nginx | 1.16 | EOL |
| **WordPress** | **5.0.8** | **Released January 2019** |

WordPress 5.0.8. Dozens of security releases behind. The site had been running
untouched, on the public internet, taking traffic, for years.

## There was a crypto-miner in `/root`

`/root/xmrig-6.13.1/` — the binary and its config, owned by UID 1000, timestamped
July 2021.

Not running. Dormant for four years. But its presence means one thing: **this box
was compromised in 2021**, and nobody ever knew.

Sitting next to it was the likely entry route. SSH had `PermitRootLogin yes` and
`PasswordAuthentication yes`. The failed-login log showed **364,909 attempts**.
Somebody, eventually, got in.

## Every door was open

- **No firewall.** `iptables` policy was `ACCEPT`, three rules total, firewalld
  inactive. Nothing was filtered.
- **MySQL listening on all interfaces** — port 3306, reachable from the internet.
- **World-writable `wp-config.php`** in one of the stale installs. Live database
  credentials, mode 777.
- **Seven `wp-config.php` files.** The live site plus six abandoned parallel
  WordPress installs — `online/`, `live_old/`, `oold/`, `gallery/`, and more.
  Each one independently exploitable, none of them patched by anyone, ever.

And then the dumps in the web root.

## My favourite finding

`/var/log/mysqld.log` was **32 gigabytes**.

Not from queries. From one warning, repeated endlessly:

```
[Warning] IP address 'x.x.x.x' could not be resolved: Name or service not known
```

Because the database port was exposed to the internet, bots connected constantly.
Every connection produced a DNS-resolution warning. Every warning was written to a
log that logrotate wasn't successfully rotating.

**The security hole was filling the disk.** The box was 70% full — and of the
143 GB used, roughly 80–90 GB was recoverable junk: that log, a 31 GB backup
tarball from 2021 in root's home, scattered `.sql` dumps, and three stale copies
of the entire site.

The disk-space problem and the security problem were the same problem.

## And there were no backups

No backup cron. No backup tooling. No WP-CLI. Nothing automated, nothing verified,
nothing restorable.

The only "backups" were manual dumps scattered around `/root`, dated between 2020
and 2024. The most recent full database dump was over two years old.

This is the finding that gates every other one. A site with no verified backup
can't safely absorb *any* change — not an upgrade, not a cleanup, not a fix.
Before anything else could happen, a fresh off-box backup had to exist.

## The part nobody expects: some of it was fine

An audit that only reports disasters isn't an audit, it's a sales pitch. Several
things checked out:

- **No active infection.** No web-shell signatures anywhere in `wp-content` — no
  `eval(base64_decode`, no `FilesMan`, none of the usual markers. Only one `.php`
  file in `uploads/`, and it was a legitimate plugin file.
- **No PHP file modified in 21 days.** No sign of recent tampering.
- **TLS was valid** and auto-renewing.
- **The database was entirely InnoDB** — no MyISAM, which made migration much
  simpler.
- **Autoloaded options were fine** — 0.8 MB across 643 options. That's the classic
  WordPress performance killer, and here it genuinely wasn't the issue.
- **The hardware was over-provisioned.** Load average 1.5 on 8 threads, 26 GB of
  31 GB free. Whatever was slow, it wasn't capacity.

That last one mattered. It ruled out an expensive answer before anyone proposed
it.

## What I recommended

Not an upgrade.

When *every* layer is end-of-life — OS, PHP, database, web server, and the
application — you can't incrementally patch your way to a supported stack. You get
serial breakage, each fix blocked by the next dependency. And you'd be carrying
forward a box with a known compromise, three stale site copies, and `777`
permissions scattered through the web root.

**Build clean, migrate the data, scan it on the way.** In this order:

1. **Fresh, verified, off-box backup** — of the live database and uploads only.
   Not the old copies, not the dumps, not the tarball.
2. **Close what's open right now** — firewall, bind the database to localhost,
   disable root password login.
3. **Stand up a new server** on a supported OS with current PHP, database, and
   web server.
4. **Scan the dump and uploads for malware before importing.** The 2021 miner
   means the data is suspect until proven otherwise.
5. **Migrate, verify, then cut over** — keeping the old box frozen as a rollback
   target.

Separating those into distinct categories matters. **Compromised**, **exposed**,
and **out of date** are three different problems with three different urgencies.
A dormant miner from 2021 and an open database port today are not the same
emergency, and reporting them as one flat list of horrors makes it harder for the
owner to act, not easier.

## Where it ended up

The site now runs on a supported stack behind a reverse proxy, with cached HTML
served in **15–18 ms**, nightly backups that have been restored to prove they
work, and monitoring that pages someone when it breaks.

The performance side of that — including the stack modernization that made a
different site exactly zero milliseconds faster — is the next post.

## If you've just inherited a site

Run the read-only pass before you touch anything. The order matters: understand,
then back up, then fix. Deleting "junk" before you understand it destroys
evidence, sometimes of a breach.

I packaged this audit as a skill — the full checklist, the commands, and the
report structure — into an MIT-licensed Claude Code toolkit:

**[github.com/nithun/wp-devops](https://github.com/nithun/wp-devops)** →
[`skills/wp-audit-inherited`](https://github.com/nithun/wp-devops/blob/main/skills/wp-audit-inherited/SKILL.md)

Point it at a site you didn't build and it produces the report above, changing
nothing.

One thing I'd ask you to check today, if you run WordPress and only do one thing
from this post:

```bash
find /var/www -maxdepth 3 \( -name '*.sql' -o -name '*.sql.gz' \) -size +10M
```

If that returns anything, try downloading it over HTTP.

---

*Inherited a site and want a second pair of eyes: **devops@xoyo.ad**.*

---
name: wp-hardening
description: Security baseline for WordPress that does not break working sites. Read this before hardening a site or upgrading PHP. Covers file permissions, XML-RPC, admin lockdown, plugin risk, and the reason a clean error log is not evidence that a PHP version bump is safe.
---

# Hardening

Most WordPress compromises arrive through a plugin, not through core. Prioritize
accordingly: an up-to-date, minimal plugin set beats an elaborate hardening
config protecting an abandoned plugin from 2019.

**Say what each change might break, before you make it.** Hardening that takes a
working site offline is a worse outcome than the risk it removed.

## File permissions

```
directories      755
files            644
wp-config.php    640   (or 600 if the web server user owns it)
```

The web server should not own files it never needs to write. If it owns
everything, any code execution bug becomes persistent site modification.

`wp-content/uploads` needs to be writable. `wp-includes` and core files do not —
during normal operation. Note that automatic core updates need write access; if
you tighten permissions, you own updates manually. Decide which, and write the
decision down.

## Disable file editing

```bash
wp config set DISALLOW_FILE_EDIT true --raw
```

The built-in theme and plugin editor turns any admin session compromise into
arbitrary code execution. Almost nobody uses it.

Use `wp config set`, not `WORDPRESS_CONFIG_EXTRA` — the latter does nothing on an
existing install (L-010).

## XML-RPC

`xmlrpc.php` is a favorite brute-force and amplification target. Disable it —
**after checking nothing uses it.** The mobile app, Jetpack, and some publishing
tools do.

```bash
grep -rl "xmlrpc" wp-content/plugins/ | head
```

If it's needed, rate-limit it instead of blocking it.

## Admin

- **No user named `admin`.** It's half the credential in every bot's list.
- **Rate-limit `wp-login.php`** at the web server or a WAF, not with a plugin —
  a PHP plugin still costs a full WordPress bootstrap per attempt, which is the
  resource exhaustion you're trying to avoid.
- **Restrict `/wp-admin/` by IP** if the audience is small and stable. Powerful
  and free. Make sure you can still get in.
- **Two-factor** for anyone with `edit_plugins` or `manage_options`.
- **Audit user roles.** Old contributors with administrator rights are common.

## Plugin risk

```bash
wp plugin list --status=active --format=table
wp plugin list --update=available
```

Flag anything not updated in over a year, anything removed from the directory,
and anything doing something a core feature already does. Every active plugin is
attack surface plus a maintenance obligation.

Deleting an unused plugin is worth more than any config hardening. Deactivated
plugins still have files on disk and are still reachable.

## PHP version — and why a clean log proves nothing

Old PHP versions stop getting security fixes, so upgrading is a security task.
The trap is in how you validate it.

Testing a PHP 8.2 → 8.4 bump, a container log showed **0 fatals, 0 warnings, 0
deprecations** across a dozen exercised URLs. That result would have been
identical on a badly incompatible stack, because **WordPress sets
`error_reporting` to 4983, which excludes `E_DEPRECATED`** — the exact signal a
version bump depends on is switched off by default.

Force it:

```bash
php -d error_reporting=E_ALL -d display_errors=stderr \
    -r 'define("WP_USE_THEMES", false); require "/var/www/html/wp-load.php";'
```

That loads core plus every active plugin under full reporting. It's a real gate
and it takes seconds.

**State the caveat when reporting:** this exercises plugin *load* paths, not
every runtime path. Checkout, quiz submission, and form handlers need exercising
separately.

## Headers worth setting

```nginx
add_header X-Content-Type-Options    "nosniff"        always;
add_header X-Frame-Options           "SAMEORIGIN"     always;
add_header Referrer-Policy           "strict-origin-when-cross-origin" always;
server_tokens off;
```

Content-Security-Policy is worth doing and worth doing carefully — WordPress
themes and plugins inject inline scripts liberally, so a strict policy will break
things. Start in report-only mode and read the reports before enforcing.

## Don't harden the database into a corner

Leave `innodb_flush_log_at_trx_commit` at the default `1`. Setting it to `2` is
faster and can lose about a second of committed transactions on a host crash.
That may be an acceptable trade — but it is a **data durability** decision, and
it must never be made silently to win a benchmark.

## Checklist

- [ ] Permissions set; ownership of core files decided and documented
- [ ] `DISALLOW_FILE_EDIT` set via `wp config set`
- [ ] XML-RPC disabled or rate-limited, after checking what uses it
- [ ] No user named `admin`; roles audited
- [ ] Login rate-limited at the web server layer
- [ ] Unused plugins **deleted**, not just deactivated
- [ ] PHP version supported; upgrade validated with `E_ALL` forced
- [ ] Security headers set
- [ ] Durability settings unchanged, or the trade stated explicitly

## Related lessons

L-007, L-010.

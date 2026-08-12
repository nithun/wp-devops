---
name: wp-image-optimization
description: Serve WordPress images fast without a plugin doing it per-request. Read this when images dominate page weight, when Lighthouse flags image delivery, or before installing an image optimization plugin. Covers WebP siblings with Accept negotiation, serving uploads without touching PHP, and the CDN variant-caching trap.
---

# Image optimization

On a content site, images are usually most of the page weight and most of the
requests. Two changes do nearly all the work: generate WebP alongside the
originals, and serve uploads without involving PHP at all.

## Serve uploads from the web server, not through WordPress

Every image request that reaches PHP is wasted work. Mount the uploads directory
**read-only** into the caching web server and let it serve files directly:

```nginx
location ~* ^/wp-content/uploads/.+\.(png|jpe?g)$ {
    root /var/www/html;
    expires 30d;
    access_log off;
    log_not_found off;
    try_files $uri$webp_suffix $uri =404;
}
```

Read-only matters: the web server never needs to write there, and a
write-disabled mount removes a whole class of upload-directory attacks.

## WebP siblings with `Accept` negotiation

Rather than rewriting URLs or making the browser ask for a different file, write
a `.webp` sibling next to each generated size — `photo.jpg` gets `photo.jpg.webp`
— and let the server pick based on what the client advertises:

```nginx
map $http_accept $webp_suffix {
    default        "";
    "~*image/webp" ".webp";
}
```

Combined with `try_files $uri$webp_suffix $uri`, a browser that accepts WebP gets
the smaller file; anything else gets the original. No plugin in the request path,
no URL rewriting, no broken links if a sibling is missing — `try_files` falls
back on its own.

Generate the siblings at upload time with a small must-use plugin hooked to
WordPress's image-size generation, and backfill existing uploads once with a
batch job. `cwebp -q 82` is a reasonable default; below about 75 the artifacts
start showing on photographs.

## The CDN variant trap

**`Vary: Accept` is required and still not sufficient.**

If a CDN caches the first variant it sees and ignores `Vary`, everyone gets that
variant — WebP served to a browser that can't display it, or the large JPEG
served to everyone. Add the header:

```nginx
add_header Vary Accept;
```

Then verify at the edge, not just the origin. Request the same URL twice with
different `Accept` headers **through the CDN** and confirm you get different
content lengths:

```bash
curl -sI -H 'Accept: image/webp' https://example.com/wp-content/uploads/x.jpg | grep -i content-length
curl -sI -H 'Accept: image/jpeg' https://example.com/wp-content/uploads/x.jpg | grep -i content-length
```

Also: after switching an existing site to WebP siblings, **purge the CDN image
cache**. Otherwise the edge keeps serving the stale JPEG it already has — we
watched one serve a cached original with `age: 4580` well after the change went
live.

## Cache lifetimes for static assets

A common Lighthouse complaint is "use efficient cache lifetimes", and the usual
cause is that theme and core assets return **no `Cache-Control` at all** — they
proxy straight through to a backend that sets none.

```nginx
location ~* ^/wp-(content|includes)/.+\.(js|css|woff2?|ttf|otf|svg|gif|ico|png|jpe?g|webp)$ {
    proxy_pass http://wordpress:80;
    add_header Cache-Control "public, max-age=2592000" always;
    access_log off;
}
```

Two things to get right:

1. **These must be proxied, not served from disk**, if your cache container only
   mounts `wp-content` — `/wp-includes/*` isn't there, and a `root` directive
   would 404 every core asset. Most recipes online get this wrong.
2. **Don't use `expires` and `add_header Cache-Control` together** — you'll emit
   two conflicting headers.

Caching hard is safe here because WordPress versions assets with `?ver=` and
optimization plugins name bundles by content hash, so a change always produces a
new URL.

## Also worth doing

- **Dimensions on every `<img>`.** Missing width/height causes layout shift,
  which is a Core Web Vitals metric. Modern WordPress adds them; old content and
  page builders often don't.
- **Lazy-load below the fold, never above it.** Lazy-loading the hero image
  actively hurts LCP. WordPress lazy-loads by default and gets this wrong on some
  themes — check the actual LCP element.
- **Stop shipping originals.** A 4000px camera upload delivered to a 800px slot
  is the most common single waste on a WordPress site.

## Checklist

- [ ] Uploads served directly by the web server, read-only mount
- [ ] WebP siblings generated at upload **and** backfilled
- [ ] `Vary: Accept` set, and verified through the CDN with both Accept headers
- [ ] CDN image cache purged after the switch
- [ ] Static assets return a single `Cache-Control`
- [ ] `/wp-includes/*` proxied, not served from a disk path that lacks it
- [ ] LCP element is not lazy-loaded
- [ ] Before/after page weight recorded

## Related lessons

L-003 (verify with GET), and the `Vary` behavior above.

---
name: wp-core-web-vitals
description: Improve LCP, CLS, and INP on WordPress with measurement discipline. Read this when Lighthouse or Search Console flags Core Web Vitals, or before making front-end performance changes. Covers measuring the right thing, which fixes map to which metric, and why lab scores and field data disagree.
---

# Core Web Vitals

Three metrics, three different causes. Fixing the wrong one is the usual failure.

| Metric | Measures | Usually caused by |
|---|---|---|
| **LCP** | Time to render the largest element | Slow TTFB, or an unoptimized hero image |
| **CLS** | Layout shifting during load | Images without dimensions, injected banners, late fonts |
| **INP** | Responsiveness to interaction | Too much JavaScript on the main thread |

## Fix TTFB first, and it's not a front-end problem

LCP cannot be faster than TTFB. If TTFB is 1.5 s, no amount of image work gets
LCP under 2.5 s.

So: **check server response time before touching the front end.** If it's slow,
stop and go to `wp-page-cache` — a page cache taking TTFB from 1.6 s to 18 ms
does more for LCP than every front-end optimization combined, and takes less
time.

This is the most common wasted week in WordPress performance work: minifying CSS
on a site whose real problem is that every request runs full PHP.

## Lab versus field

**Lab data** (Lighthouse, PageSpeed) is a synthetic run on a throttled
connection. Reproducible, useful for A/B-ing a change.

**Field data** (Chrome UX Report, Search Console) is what real users experienced
over 28 days. This is what ranking uses.

They disagree constantly, and both are right. Lab tests a cold cache on emulated
mobile; your real users are on varied devices with warm caches. Field data also
**lags 28 days** — a fix today shows up over the following month, so don't
conclude a change failed because Search Console hasn't moved.

Use lab data to iterate, field data to judge.

## LCP

1. **Identify the LCP element.** Lighthouse names it. It's usually a hero image
   or a heading — and often not what you assumed.
2. **Don't lazy-load it.** WordPress lazy-loads images by default, and on some
   themes that includes the hero, which directly delays LCP. Force `loading="eager"`
   and `fetchpriority="high"` on it.
3. **Preload it** if it's discovered late (a CSS background image, or one injected
   by a page builder).
4. **Serve it small and modern** — correct dimensions, WebP. See
   `wp-image-optimization`.
5. **Kill render-blocking resources** in the head. Inline critical CSS, defer the
   rest.

## CLS

- **Width and height on every image.** Modern WordPress adds them; older content
  and page builders often don't. This is the single biggest CLS cause.
- **Reserve space for anything injected** — ad slots, consent banners, cookie
  bars. A banner that appears after 800 ms and pushes the page down is pure CLS.
- **`font-display: swap`** plus preloading the font file. Without it text either
  flashes invisible or reflows when the webfont lands.
- **Never insert content above existing content** after load.

## INP

Almost always too much JavaScript. On WordPress that usually means plugins.

- Audit what actually loads per page. Many plugins enqueue their scripts on
  **every** page, including pages that don't use them.
- Dequeue selectively — a contact form's JavaScript doesn't belong on every post.
- Defer everything non-critical.
- Be wary of "optimization" plugins that defer or combine scripts aggressively:
  they help scores and break interactive features in ways nobody notices until a
  customer reports the form doesn't submit.

One documented case of that class of trap: a JavaScript optimizer emitted
`<script defer src="data:text/javascript;base64,…">`, and any user agent that
won't parse a `data:` URI in `@src` re-requested it **relative to the article** —
producing 404s that cost up to 74 seconds of PHP each. Optimization plugins are
not free; verify what they emit.

## Measure properly

Take the same measurement, the same way, before and after. Three runs, take the
median — single Lighthouse runs vary by 10+ points on identical pages.

Test the page types separately. A homepage, a post, and an archive have different
problems, and fixing one doesn't fix the others.

Test **logged out**. Logged-in pages bypass the page cache and aren't what your
audience sees.

## Checklist

- [ ] TTFB checked first; page cache in place before front-end work
- [ ] LCP element identified — not assumed
- [ ] LCP element eager, prioritized, correctly sized, modern format
- [ ] All images have dimensions
- [ ] Space reserved for injected elements
- [ ] `font-display: swap` and font preloaded
- [ ] Per-page script audit; unused plugin JS dequeued
- [ ] Any optimization plugin's actual output verified
- [ ] Median of 3 runs, logged out, per page type
- [ ] Before/after recorded in `site-profile.md`

## Related lessons

L-001, L-003.

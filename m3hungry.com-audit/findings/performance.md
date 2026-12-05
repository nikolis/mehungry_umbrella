# Performance / Core Web Vitals audit: www.m3hungry.com (2026-12-02)

Method: Lighthouse 13.6.0 CLI (headless Chrome, simulated throttling, performance category only, one run per page/form factor; mobile and desktop of a page ran concurrently on one workstation, so TBT/TTFB carry noise). TTFB consistency: 5 curl requests per page. Asset headers: curl. Source check: head.html.heex, config.exs.
Field data: NOT available. The public PSI API returned "Quota exceeded" without a key, and no CrUX credentials exist. All numbers are lab. TBT is the lab proxy for INP; real INP was not measured.
Lab TTFB is from the audit workstation to Fly (served via fra edge), not a Greek or UK user.

## Score: 76 / 100
Mean Lighthouse mobile performance is 80.5. Desktop is 88.6. The main-bundle JS and the TTFB spread are the shared problems. Two pages (/en/browse/244 recipe, /en/browse) fail LCP outright, and the nutritionists directory page is slow.

## Per-page lab metrics (Lighthouse; M = mobile, D = desktop)
| Page | Perf M/D | LCP M (s) | LCP D | FCP M | TBT M (ms) | CLS M | TTFB M (ms, LH) | Transfer M | Reqs |
|---|---|---|---|---|---|---|---|---|---|
| /en/welcome | 81/97 | 1.58 | 0.76 | 1.58 | 672 | 0.035 | 82 | 0.73 MB | 7 |
| /en/for-nutritionists | 86/97 | 1.97 | 0.58 | 1.97 | 352 | 0.000 | 411 | 0.73 MB | 7 |
| /en/eat-well | 89/90 | 1.97 | 1.18 | 1.97 | 255 | 0.032 | 417 | 0.73 MB | 6 |
| /en/nutritionists | 78/74 | 3.12 | 2.17 | 3.12 | 187 | 0.000 | 403 | 2.01 MB | 18 |
| /en/foods | 96/98 | 1.60 | 0.91 | 1.60 | 178 | 0.000 | 184 | 0.66 MB | 18 |
| /en/foods/Acerola | 93/97 | 1.39 | 0.62 | 1.39 | 136 | 0.000 | 462 | 0.65 MB | 16 |
| /en/browse | 67/94 | **6.03** | 1.27 | 1.23 | 268 | 0.000 | **2098** | 1.10 MB | 21 |
| /en/browse/244 (recipe) | 60/63 | **7.93** | **6.75** | 1.95 | 159 | 0.000 | **1388** | 0.70 MB | 18 |

Mobile LCP: pass is <=2.5s. Fails: browse, recipe, nutritionists (3.1s). Mobile TBT is high (>200ms) on welcome, for-nutritionists, eat-well, browse. CLS passes everywhere (max 0.035).
(Recipe desktop 60 but LCP 6.75s on desktop run: the Supabase image plus TTFB 1.4s.)

## TTFB consistency (curl, 5 requests, seconds)
- /en/welcome: 1.62, 0.30, 0.23, 0.22, 0.40 (first request cold)
- /en/for-nutritionists: 1.88, 0.50, 0.32, 0.28, 0.27
- /en/eat-well: 0.33, 1.44, 0.72, 0.66, 0.31
- /en/nutritionists: 0.28, 0.34, 0.25, 0.32, 0.26 (stable)
- /en/foods: 1.63, 1.45, 2.16, 0.35, 0.34
- /en/foods/Acerola: 0.52, 0.63, 1.06, 1.15, 0.91
- /en/browse: 2.50, 1.75, 1.75, 1.69, 2.91 (consistently slow)
- /en/browse/244: 1.06, 1.03, 0.99, 1.58, 1.75 (consistently slow)
Spread is large: pages answer in 0.2-0.3s warm but spike to 1.4-2.2s intermittently (cold/DB-bound renders, or request routed to the other machine). Responses carry `cache-control: max-age=0, private, must-revalidate`, so nothing is cached at the edge. Web.dev "good" TTFB is <=0.8s.

## Findings

### High
1. **/en/browse and recipe detail: server render is the LCP bottleneck.** TTFB 1.0-2.9s every request (browse 1.7-2.9s, recipe 1.0-1.75s). LCP breakdown, recipe mobile: TTFB 7.65s of 7.93s in the throttled model (observed ~1.4s real), image load 2.0s. Fix: profile the LiveView mount queries for `BrowseLive` and the recipe detail (likely N+1 on recipes/nutrients/badges); cache the first page of /browse (Cachex or an `ETag`/short `s-maxage` for anonymous users); avoid doing heavy work in the dead (HTTP) render and defer it to the connected mount where SEO allows (public pages: keep content in static render, SEO hard-gate noted in repo memory).
2. **/en/browse LCP image is lazy-loaded with no priority.** LCP discovery: `fetchpriority=high should be applied: false`, `loading=lazy: true`. All recipe card `<img>` in browse are `loading="lazy" decoding="async"`, including the first-row ones; no preload. Resource load delay 441ms + load 1570ms. Fix: for the first 1-2 cards (above fold on mobile) render `loading="eager" fetchpriority="high"`; keep lazy for the rest.
3. **Supabase image responses are uncacheable and slow.** `/storage/v1/render/image/public/...` returns `cache-control: private, no-cache`, `cf-cache-status: DYNAMIC` (so every visit re-transforms/re-validates; ~0.59s TTFB measured on a 640px card; the image itself is fine: 25KB WebP when Accept includes webp, JPEG 37KB otherwise). On the recipe page the LCP image took 2.0s to load. Fix: serve through a CDN/Fly/Cloudflare layer with `Cache-Control: public, max-age=31536000` (versioned URL) or pass the `cacheControl` upload option / use Supabase's CDN `object/public` URL for non-resized originals; add `<link rel="preconnect" href="https://sdkvouepvsiszhvshwsk.supabase.co">` (none today: no preload/preconnect hints on /browse).
4. **/en/nutritionists loads Cloudflare Turnstile eagerly: +1.3 MB, LCP 3.1s mobile (2.0 MB total).** `challenges.cloudflare.com` api.js + a 216KB challenge document + a 1,089KB XHR fire on page load for the waitlist form below the fold (`#find-help`). Lab LCP element is a paragraph in that section; render delay 2.2s because main thread and network are busy. Fix: load Turnstile lazily (IntersectionObserver in the `Turnstile` hook, or on first focus of the form) and keep it out of the initial load.
5. **Main JS bundle is 1.16 MB raw / 481 KB brotli / 401 KB gzip, loaded on every page, 81% unused on /welcome** (Lighthouse unused-javascript: 326KB wasted of 401KB). It is minified (assets.deploy uses `--minify`) but `--target=es2017` with everything bundled (LiveView, Alpine, jQuery + Select2/Selectize, Vega-Lite hooks, etc.). Script evaluation 754ms + parse/compile 224ms on mobile throttled welcome; the app bundle's long task is 377ms; TBT 672ms on /welcome (INP risk proxy). Fix: esbuild `--splitting --format=esm` with dynamic `import()` for Vega-Lite, jQuery/Select2/Selectize, chart hooks and other authenticated-only code; keep landing pages to LiveView core + small hooks. Target <150KB brotli on public pages.

### Medium
6. **Third party: gtag.js loads before consent on every page** (180KB transfer, 536KB raw, ~94ms main-thread, two ~180ms long tasks on mobile). Consent Mode default is `denied` but the library is fetched regardless (async in head.html.heex line ~281). Fix: inject the gtag script only after consent (or defer to `requestIdleCallback`/after `load`), which also saves ~180KB on the 70%+ of visits that never consent. A `region1.google-analytics.com/g/collect` ping still fires with denied consent (cookieless).
7. **Landing LCP element is the cookie banner text** (`#cookie-consent-banner p.text-sm`) on /welcome, /eat-well, /for-nutritionists mobile. LCP is delayed by "element render delay" of 0.8-1.8s (eat-well 1.78s, welcome 0.80s, for-nutritionists 0.93s) because CSS (41KB gz, render-blocking, 300ms) + JS parse jam the main thread. Fix: reduce main-thread work (finding 5), inline critical CSS for the hero, and make the hero heading/content, not a late-placed banner, the largest element (e.g. position the banner as a compact bar or exclude it from first paint).
8. **Render-blocking CSS: single 219KB raw / 53KB br / 41KB gz stylesheet** (Lighthouse wastedMs 187-300ms; 1,093ms on nutritionists under load). Tailwind is built with `--minify` but ships 219KB raw: check content globs/safelist and that unused DaisyUI themes/components are not included. Fix: prune, then inline above-the-fold critical CSS or split public vs. app CSS.
9. **Small layout shifts on landing pages** (CLS 0.035 welcome, 0.032 eat-well; passes <0.1) from `div.mt-10.grid` in `section.lp-hero` shifting when the font/banner renders. Fix: `size-adjust` fallback font metrics for Literata; reserve banner height.
10. **TTFB spikes on /en/foods (to 2.2s), /en/foods/:slug (0.5-1.15s), welcome/for-nutritionists first hit 1.6-1.9s.** Cache the public landing pages (they are the ad destinations, `/en/for-nutritionists`): `Cache-Control: public, s-maxage=300, stale-while-revalidate` for anonymous responses (no per-user content in the HTML besides the CSRF token and cookie-consent state: check `ga_consent_value` varies by cookie, so use `Vary: Cookie` or serve consent state client-side). Consider keeping both machines warm and checking whether `shared-cpu-1x`/1GB throttles under bursts.

### Low / passes
- Static assets: `cache-control: public, max-age=31536000, immutable`, hashed filenames, brotli and gzip applied for JS/CSS/HTML (JS 1,186,218 -> 480,667 br; CSS 224,478 -> 53,328 br; HTML 53,912 -> 15,174 br). Good.
- Font: Literata latin woff2 (84KB, preloaded in head.html.heex, `font-display: swap`, cache immutable). No font-display audit failures. 84KB is heavy for one face: subset or use a variable-font subset.
- Images are responsive (`srcset` 400/640/960, `sizes`), WebP when negotiated, 30-88KB per card. Missing `width`/`height` on browse card `<img>`: no CLS measured (aspect-ratio container), but add attributes anyway. Welcome page images: only the Google Play badge PNG (646x250 declared, rendered h-12 = ~124px wide; `loading=lazy`) so ~oversized; export a smaller image.
- `/favicon.ico` 15KB (4KB transferred) and referenced by default; add `<link rel="icon">` to a small SVG/PNG to avoid the extra request.
- HTML `cache-control: max-age=0, private, must-revalidate` blocks bfcache-friendly/edge caching (see 10).
- Google avatar image on recipe page (lh3.googleusercontent.com, 24h TTL) is minor.

## Not measured
- Field/CrUX/INP (no data, PSI quota exceeded unauthenticated).
- Authenticated pages, LiveView websocket interaction latency, real INP.
- Greek-region latency (tests ran from this workstation; requests were served via Fly fra edge).
- Single Lighthouse run per page, so +-10% noise; mobile+desktop ran concurrently.
- Raw Lighthouse JSON: /tmp/claude-1000/-home-nikolis-git-mehungry-umbrella/9e480537-3955-4d48-89df-4bca1b3177ba/scratchpad/lh/

# Sitemap audit - https://www.m3hungry.com/sitemap.xml (2026-12-02)

Generator: apps/mehungry_web/lib/mehungry_web/controllers/sitemap_controller.ex (single `build_xml/5`, no index file).

## Result: healthy. 0 non-200, 0 redirects, 0 noindex, 0 real canonical mismatches, 0 hreflang errors, 0 robots-disallowed URLs.

## Fetched
- Sitemap + robots.txt: 3 requests.
- All 452 sitemap URLs fetched with GET at ~1 req/s (no sampling): 452 x 200.
- Coverage probes: 214 GETs of /en/browse/{1..259} IDs not in sitemap (all 404) + ~20 crawl/misc GETs of landing and policy pages.

## XML validity
- Well-formed (xmllint), 225,919 bytes, 452 <url>, 452 unique <loc>, namespaces sitemap/0.9 + xhtml. Limits (50k / 50MB) far away. Content-type application/xml; HTTP 200.
- Response sets a session Set-Cookie and `cache-control: private, must-revalidate` (Low: prevents shared/CDN caching of the sitemap).

## URL counts (section x locale; en = el for every section)
| Section | en | el |
|---|---|---|
| /welcome, /for-nutritionists, /eat-well, /home, /browse, /foods, /nutritionists, /meal-plans, /about, /methodology (10 static) | 10 | 10 |
| /browse/:id (recipes) | 45 | 45 |
| /foods/:slug | 163 | 163 |
| /meal-plans/:slug | 3 | 3 |
| /search/nutrient/:x (iron, calcium, potassium, magnesium, vitamin-c) | 5 | 5 |
| /nutritionists/:slug, articles | 0 | 0 |
| Total | 226 | 226 = 452 |

## lastmod / changefreq / priority
- 432 of 452 have lastmod; the 20 static URLs (10 paths x 2) have none (sitemap_controller.ex `static_urls`, no `lastmod:` passed).
- Format valid (YYYY-MM-DD). Values come from `updated_at`: 121/163 foods share 2026-11-17 (bulk touch, not a real content change); recipes spread over 17 dates (ok).
- 5 nutrient pages carry lastmod = today (`today` in `nutrient_urls`) on every request - not a real modification date.
- changefreq + priority on every URL: ignored by Google; removable (`url_entry/3`).

## Status / canonical / robots / hreflang (all 452 fetched)
- Status: 452x200, no redirects. No noindex (meta or X-Robots-Tag) on any listed page. robots.txt disallows none of them; sitemap is declared in robots.txt.
- Canonical == loc for all 452 once percent-encoding is normalized. Raw comparison differs for 100% of the 163 /el/foods pages (and the en/el pair hreflang) only because the page emits Unicode (`/el/foods/Ακερόλα`) while the sitemap emits percent-encoded form. Equivalent for Google; Low cosmetic.
- Sitemap hreflang: every URL has en, el, x-default (x-default -> /en), self-referencing, fully reciprocal, every alternate is itself a <loc> (0 problems). On-page <link hreflang> sets are identical to the sitemap sets (after decoding).
- Greek food URLs correctly use the Greek slug (matches page canonical).

## Coverage gaps (crawl -> sitemap)
- Recipes: 45 public recipes in sitemap (IDs 5..255). Probed every other ID 1..259: all 214 are 404. /browse first-page cards (10) and /home cards (10, 245-255) are all in the sitemap. No recipe gap. Note /browse is infinite scroll: server HTML shows only 10 recipes, `?page=N` returns the same 10 with canonical /en/browse, so the sitemap is the ONLY crawl path to 35 of the 45 recipes (Medium risk if sitemap is ever dropped; add crawlable pagination or "more" links).
- Foods: /en/foods links 163 distinct species = 163 in sitemap. No gap.
- Meal plans: 3 linked = 3 in sitemap.
- Nutritionist profiles/articles: 0 in sitemap; /en/nutritionists renders the waitlist (no public profiles exist). Consistent with controller (is_public + slug query returns none). Nothing missing today; will auto-appear when profiles go public. Health-condition pages correctly absent.
- Indexable pages NOT in sitemap:
  - /en/trial, /el/trial (index,follow, self-canonical, localized_live router.ex:663) - 2 URLs. Add to `static_urls` if wanted indexed, otherwise noindex.
  - /en/search (index,follow, canonical /en/search; near-duplicate of /browse, HTML differs by ~1 attribute) - should canonical to /browse or noindex (router.ex:692, RecipeBrowserLive). Not sitemapped (correct), but is an indexable duplicate.
  - /login, /register, /cookies, /terms, /privacy_policy, /legal, /en/feedback: index,follow, unprefixed (no locale), not sitemapped. Legal pages fine; /login and /register should be noindex.
  - /home/:id (e.g. /home/245): unprefixed, HTTP 200 duplicate of recipe with canonical -> /en/browse/245; linked 10x from /home. Should 301 (router.ex:680 `localized_live "/home/:id"`; fix the link generation in HomeLive).
  - 22 other /search/nutrient/* slugs, /search/hashtag/*, /search/ingredient/*: intentionally not sitemapped.
- Duplicate titles: "Browse Recipes | M3Hungry" on /en/home, /el/home and /en/browse; two recipes (222, 247) both "Scrambled Eggs"; /el/meal-plans/* have English titles identical to en.

## Findings by severity
- Critical/High: none.
- Medium:
  1. /trial (en/el) indexable but missing from sitemap, and /en/search indexable duplicate of /browse. Fix: sitemap_controller.ex `static_urls` (add "/trial") and noindex/canonical for /search in recipe_browser_live/index.ex.
  2. Recipe list is infinite scroll with no crawlable pagination: 35/45 recipes reachable by crawl only via sitemap. Fix: RecipeBrowserLive.Index pagination links.
- Low:
  3. Static pages have no lastmod; nutrient pages use `today`; foods lastmod bulk-touched. Fix in sitemap_controller.ex (use real dates or omit).
  4. /home/:id unprefixed 200 duplicate -> 301 to /:locale/browse/:id.
  5. /login, /register indexable.
  6. On-page canonical/hreflang unencoded Unicode vs encoded sitemap (equivalent).
  7. Sitemap response sets cookie + private cache-control; serve cacheable, cookie-free.
  8. Duplicate titles listed above.
- Info: changefreq/priority ignored by Google (remove from `url_entry/3`). Sitemap is a single file (452 URLs), no index needed.

# Technical SEO - www.m3hungry.com (2026-12-02)
Score: 82/100. Sound foundation (real 404s, self canonicals, reciprocal hreflang, SSR content, clean redirects); deductions for uncached HTML, no CSP, unprefixed duplicate URLs served 200, bare 404 pages, slow TTFB spikes.

Verified by fetching (21 sitemap URLs + ~45 probes, 1 req/s). See the final report for the severity-ordered findings.

## High
- HTML uncacheable: `cache-control: max-age=0, private, must-revalidate` + Set-Cookie on every public page and sitemap.xml. TTFB 0.3-10s (/en/search?q=chicken 10.3s, /el/search/nutrient/vitamin-c 5.6s, meal-plans 5s, /foods 4s). Fix: public cache-control + no session cookie on anonymous GET (plug in :browser pipeline, router.ex).
## Medium
- Unprefixed /foods, /nutritionists, /trial return 200 (canonical -> /en/...) rather than 301; trailing slash and case variants (/en/foods/tomato vs canonical /Tomato) also 200. Canonicalised, but duplicate crawl surface. Fix: 301 in SetLocale / CanonicalFoodSlug plugs.
- 404 bodies are bare "Not Found" (13-18 bytes, no layout/nav/noindex). Status codes are correct.
- No CSP / Permissions-Policy; HSTS without includeSubDomains/preload (deliberate, plugs/hsts.ex).
- `/` is a 302 to /en/welcome or /el/welcome by Accept-Language; no hreflang on `/`; Googlebot lands on en. Acceptable; 302 is right for variant redirect.
## Low
- /login, /cookies, /legal, /privacy_policy, /terms, /en/feedback are index,follow and unprefixed (no hreflang); /en/legal and /en/terms 404. /users/log_in is noindex but robots-blocked (crawler never sees it).
- ?page=2 / ?q= canonicalise to the base URL and are index,follow (fine, but paginated content unreachable except through sitemap). Search param pages could be noindex,follow.
- Sitemap: 432/452 entries have lastmod; /trial missing; no /nutritionists/:slug profiles (directory has ~220 words, apparently empty).
- No HTTP/3 alt-svc, no security.txt.

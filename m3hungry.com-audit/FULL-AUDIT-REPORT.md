# SEO audit: www.m3hungry.com

Audited 2026-12-02. Business type: SaaS for nutritionists with a marketplace directory and a consumer content layer (food and recipe pages). English and Greek.

## SEO Health Score: 66 / 100

| Category | Weight | Score | Source |
|---|---|---|---|
| Technical SEO | 22% | 82 | `findings/technical.md` |
| Content Quality | 23% | 48 | `findings/content.md` |
| On-Page SEO | 20% | 62 | `findings/content.md` |
| Schema / Structured Data | 10% | 68 | `findings/schema.md` |
| Performance (lab) | 10% | 76 | `findings/performance.md` |
| AI Search Readiness | 10% | 58 | `findings/geo.md` (55), `findings/agentic.md` (78) |
| Images | 5% | 80 | `findings/content.md` |

The plumbing is sound. The score is held down by what is on the pages: wrong numbers, thin food pages, Greek pages in English, and a nutritionist directory with nobody in it.

### What this audit did not measure

- **No Google data.** No Search Console, GA4 or CrUX credentials were configured for the audit tool. There is no indexation status, query data or field Core Web Vitals. Performance numbers are single lab runs (Lighthouse 13.6, simulated throttling).
- **No backlink data.** Common Crawl has no record of the domain. The referring-domain count is unknown, not zero.
- **Lighthouse Agentic Browsing fraction** was not measured (keyless PageSpeed quota exhausted).
- **Nutritionist profile and article pages** could not be fetched because none is public; their markup was read from source only.
- **Greek search results** were sampled from a US location and only approximate google.gr.
- Content sampling covered 150 of 452 sitemap URLs; the sitemap check covered all 452.

## Top issues

1. **User emails are exposed in public profile page titles.** `/en/profile/:id` is titled "Profile <email> | M3Hungry" without login. Confirmed on IDs 1 and 2. Source: `apps/mehungry_web/lib/mehungry_web/live/profile_live/index.ex:264`. `robots.txt` blocks `/*/profile`, so Google will not read the titles, but visitors and non-compliant scrapers can enumerate sequential IDs. Privacy problem first, SEO problem second.
2. **Wrong data on public health pages.** Apples shows Total Sugars 26.6 g against Carbohydrate 15.7 g (exactly double the listed sugars). Broccoli shows "Vitamins 111.4 mg", a total that adds mg and µg. The vegetarian-tagged Fasolada (`/en/browse/219`) lists pepper steak, anchovies, cream cheese and black tea, and claims high vitamin B12. Recipe 244 lists "1 gram Sugar" while the method uses much more. The methodology page says nothing is double-counted.
3. **The nutritionist directory is empty and every consumer path leads to it.** `/en/nutritionists` says "No profiles are public yet"; the sitemap lists 0 profiles; all 82 sampled food pages and the About page link there. Every "nutritionist online / in <city>" search is won by directories with bookable profiles.
4. **63 of 164 Greek food pages carry the English name** in title and H1, including orange, lemon, tomato, peach, chickpeas. Greek "food + calories" searches are the most winnable class the site has, and these pages cannot rank for a word that is not on them. 21 of 74 sampled Greek pages have an English H1; `/el/meal-plans` is entirely English.
5. **Food pages are thin.** Median unique text is about 143 words. 126 of 163 English food pages show "No research findings mined for this species yet"; most also show "No recipes use this food yet". The catalogue lacks staples (lentils, spinach, potato, feta, rice, yoghurt) and includes polar bear, caribou and dove.

## Top quick wins

1. Use the display name in profile titles and set consumer profiles to `noindex` (one file).
2. Cut recipe descriptions at a word boundary and strip hashtags (`recipe_seo.ex:59`).
3. Make the first one or two recipe cards on `/browse` `loading="eager" fetchpriority="high"`.
4. Lazy-load Turnstile on `/nutritionists` (saves about 1.3 MB).
5. Put "software for dietitians and nutritionists" in the title and H1 of `/en/for-nutritionists`, and "λογισμικό" in the Greek one.
6. Add `/trial` to the sitemap; `noindex` `/login`, `/register`, `/en/search`, `/en/feedback`.
7. Hide the empty "Research findings" and "recipes" sections and the mixed-unit group totals on food pages.

## Technical SEO: 82

**Works:** real 404 status codes; self-referencing canonicals on every sampled page; reciprocal hreflang (en, el, x-default) on all 452 sitemap URLs; all 452 return 200 with no redirects or noindex; content and links are in the raw HTML with no JavaScript needed; apex and http redirect cleanly to www; HTTP/2 with brotli; HSTS present; no private URLs leak into indexable pages.

| Severity | Finding | Fix |
|---|---|---|
| High | Every public page is sent `cache-control: max-age=0, private` with a session cookie. Slow responses observed: `/en/search?q=chicken` 10.3s, a meal-plan page 5.0s, `/foods` 4.0s; `/en/browse` 1.7–2.9s on every request. | Split a cacheable public pipeline in `router.ex` (lines 9–24) that sets no session cookie and sends `s-maxage` + `stale-while-revalidate` for anonymous GETs. Profile the browse and recipe mounts. |
| Medium | Unprefixed (`/foods`), trailing-slash and wrong-case (`/en/foods/tomato`) URLs return 200 instead of 301. All canonicalise correctly. `/home/:id` also serves a 200 duplicate of `/en/browse/:id`. | 301 in `plugs/set_locale.ex` and `plugs/canonical_food_slug.ex`. |
| Medium | 404 pages are the bare text "Not Found" with no navigation. | Branded 404 with links. |
| Medium | `/browse` is infinite scroll; server HTML shows 10 recipes and `?page=N` returns the same 10. 35 of 45 recipes are reachable only via the sitemap. | Crawlable pagination links in `RecipeBrowserLive.Index`. |
| Medium | No Content-Security-Policy or Permissions-Policy. Not a ranking factor. | Start with CSP report-only. |
| Low | `/login`, `/register`, `/en/search`, `/en/feedback` are indexable. Legal pages are unprefixed, English-only, no hreflang. | `noindex` the utility pages. |
| Low | `/trial` is indexable but not in the sitemap. 20 static URLs lack `lastmod`; nutrient pages stamp today's date on every request. | `sitemap_controller.ex` `static_urls` / `nutrient_urls`. |
| Low | `/` redirects with three hops from `http://m3hungry.com`. | Acceptable; collapse if convenient. |

## Content Quality: 48

**Works:** `/en/about` names the operator, states plainly that he is not a clinician, discloses AI use and gives a corrections route. `/en/methodology` names its sources (USDA FoodData Central, EU 1169/2011 thresholds, PubMed rules and limits). `/legal` identifies the sole trader. Where research findings exist they are PMID-linked (194 links across 10 sampled English pages).

E-E-A-T by the skill's model: 43/100 (Experience 6/20, Expertise 9/25, Authority 7/25, Trust 21/30).

| Severity | Finding | Fix |
|---|---|---|
| Critical | Emails in profile titles (see Top issues 1). | Display name; `noindex` consumer profiles. |
| High | Wrong nutrient and ingredient data (Top issues 2). | Assert sugars ≤ carbohydrate and fibre ≤ carbohydrate; drop mixed-unit totals; flag diet tags that conflict with ingredients; hide nutrient claims on recipes whose ingredients are unchecked. Sweep all food pages. |
| High | Empty directory presented as a destination (Top issues 3). | Publish founding profiles with registration number, professional body, qualifications, photo. Until then present the page as a waitlist and stop pointing food pages and About at it as if populated. |
| High | Thin food pages (Top issues 5). | `noindex` or drop from the sitemap foods with neither findings nor recipes; add a computed answer block per food; add the missing staples; merge or `noindex` novelty species. |
| High | No credentialed author or reviewer on any health content. Recipes are attributed to a username. | "Reviewed by <registered dietitian>, <date>" once a nutritionist is on the platform. |
| High | Greek pages partly in English (Top issues 4). | Translate the 63 names (staples first), variant labels, meal-plan templates and recipe steps; `noindex` untranslated pages meanwhile. |
| Medium | Research findings include off-topic items (Chickpeas: "valued as cattle fodder", a 1.6% protein figure beside 18.38%). | Tighten relevance to food as eaten; flag numbers that clash with USDA values. |
| Medium | Food pages give per-100 g only; winning results answer per piece. Summary and breakdown disagree (fibre 2 g vs 4.0 g). | Default to a common portion with a per-100 g toggle. |
| Low | The only contact address is a personal Gmail; operator name differs between site and Play listing. | Role address on the domain; one name. |

## On-Page SEO: 62

**Works:** exactly one H1 on all 150 sampled pages; marketing and hub pages are well translated; no bulk-templated metadata pattern detected.

| Severity | Finding | Fix |
|---|---|---|
| High | 0 of 48 sampled recipe pages link to a food page or another recipe. Hashtag pages are `noindex, nofollow`, so those links pass nothing. | Link each ingredient to its food page; related-recipes block; hashtag pages to `noindex, follow`. |
| High | `/en/for-nutritionists` (the Ads landing page) is titled "Grow Your Nutrition Practice" with H1 "Grow your practice. Keep it yours." No heading says software or dietitian. No screenshots, testimonials or data-protection section. | Keyword in title and H1; real screenshots; a "Your data" section (EU hosting, export, ownership). |
| Medium | Duplicate or default titles: "Browse Recipes" on `/en/browse`, `/en/home`, `/el/home`; legal pages, `/en/trial` and profiles use the site default; recipes 222 and 247 share a title. | Unique titles per template. |
| Medium | Over-long titles and descriptions: 38 of 40 Greek food titles exceed 60 characters; recipe descriptions are cut mid-word. | Word-boundary cut; shorter suffix. |
| Medium | The LiveView reconnect banner text ("We can't find the internet…") is extracted as page content on legal pages. | Hide it until needed (`core_components.ex:678`). |
| Medium | Meal-plan names read "protein heavy week week". | `meal_plan_live/index.ex`, `show.ex`. |
| Low | `/en/home` duplicates `/browse` and is indexed. Marketing pages have no `<main>`. | Canonical or `noindex`; add `<main>`. |

## Schema: 68

**Works:** clean JSON-LD only; no FAQPage, HowTo or medical-condition markup; absolute locale-prefixed URLs; Greek markup on Greek pages; all 45 recipes carry Recipe markup with image, nutrition, ingredients and instructions; Open Graph and Twitter tags complete; every image checked resolves.

| Severity | Finding | Fix |
|---|---|---|
| High | Nutritionist profile markup (source only): unlinked LocalBusiness + Person, no `@id`, no ProfilePage, no breadcrumb. | ProfilePage + Person with `@id`; LocalBusiness only with a real address. Template in `findings/schema.md`. |
| High | `/en/for-nutritionists` has no page-specific markup for the paid tier. | SoftwareApplication with Offer (EUR 29.90). No invented ratings. |
| Medium | Recipes: `recipeCuisine` missing on 35 of 45, `recipeCategory` on all 45, times missing on 5; ingredient strings are raw USDA names; names have trailing spaces. | `recipe_seo.ex`; derive category from meal roles; run the recipe-time backfill. |
| Medium | Food pages use a bare `Thing` and fall back to the default social image although the species has its own photo. | Species image as `og:image`; Wikidata `sameAs`. |
| Medium | No listing markup on `/browse` and `/search/nutrient/*`. | CollectionPage + ItemList, as `/meal-plans` already has. |
| Low | SearchAction target lacks a locale prefix (and the sitelinks search box is retired); MobileApplication emitted site-wide; `sameAs` has one entry; timestamps lack a timezone. | `head.html.heex`. |

## Performance: 76 (lab only)

| Page | Mobile / Desktop score | Mobile LCP | Mobile TBT | Mobile CLS |
|---|---|---|---|---|
| /en/welcome | 81 / 97 | 1.58s | 672ms | 0.035 |
| /en/for-nutritionists | 86 / 97 | 1.97s | 352ms | 0 |
| /en/eat-well | 89 / 90 | 1.97s | 255ms | 0.032 |
| /en/nutritionists | 78 / 74 | 3.12s | 187ms | 0 |
| /en/foods | 96 / 98 | 1.60s | 178ms | 0 |
| /en/foods/Acerola | 93 / 97 | 1.39s | 136ms | 0 |
| /en/browse | 67 / 94 | 6.03s | 268ms | 0 |
| /en/browse/244 | 60 / 63 | 7.93s | 159ms | 0 |

TBT is the lab proxy for INP; INP itself was not measured. CLS passes everywhere. Static assets are hashed, immutable and compressed.

| Severity | Finding | Fix |
|---|---|---|
| High | Browse and recipe pages take 1.0–2.9s to first byte on every request. | Profile mount queries; cache the anonymous first page. |
| High | The `/browse` LCP image is lazy-loaded; all card images are. | Eager + high priority on the first row. |
| High | Supabase image-transform responses are `private, no-cache`; the recipe LCP image took 2.0s. | CDN or `cacheControl` with versioned URLs; `preconnect`. |
| High | `/nutritionists` loads about 1.3 MB of Turnstile eagerly. | Load on focus or intersection. |
| High | One 1.16 MB JS bundle (481 KB brotli) on every page; 81% unused on `/welcome`. | esbuild splitting; dynamic import for Vega-Lite, jQuery/Select2, authenticated-only hooks. |
| Medium | `gtag.js` (180 KB) downloads before consent. | Load after consent. |
| Medium | On mobile landing pages the LCP element is the cookie-banner paragraph. | Slimmer banner; hero as largest element. |
| Medium | 219 KB render-blocking CSS. | Prune; inline critical CSS. |

## Visual and mobile

No horizontal overflow and no broken layout on any of nine pages at 390 px and 1440 px. H1 and primary CTA are above the fold on mobile on all marketing pages. The Greek landing page is fully translated. Screenshots are in `screenshots/`.

- **Medium:** the dark story sections on `/welcome` render at about 30% opacity until a scroll animation fires (text is in the DOM). Default to full opacity and treat the fade as enhancement.
- **Medium:** the cookie banner takes about 17% of the mobile viewport and hides the "30 days free, then €29.90" line on `/en/for-nutritionists`.
- **Medium:** inner pages on mobile show only the logo in the header, with no visible menu button.
- **Low:** tap targets under 44 px in the header, language toggle and cookie banner.

## Images: 80

All 243 sampled images have alt text; food photos carry licence credits. Alt text only repeats the name; 8 of 42 sampled English food pages have no image; marketing pages have no photography or screenshots; the Play badge is served at 646 px for a 124 px slot.

## AI Search Readiness: 58

All 14 crawler user-agents tested (GPTBot, OAI-SearchBot, ChatGPT-User, ClaudeBot, Claude-SearchBot, Claude-User, PerplexityBot, Perplexity-User, Google-Extended, Googlebot, Bingbot, CCBot, Applebot, plus a browser control) received identical 200 responses. Access is not the constraint.

- **Citability:** every food page opens with a good sourced sentence ("Per 100 g, Broccoli, raw has 39 kcal … (USDA FoodData Central)"). It is undermined by the data errors above, by 77% of pages having no findings, by the nutrient grid being `<div>`s rather than a table (extractors keep about 125 of 590 words), and by no visible date or link to the USDA record.
- **Entity:** Organization markup is present; `sameAs` lists one Facebook URL; the operator name and brand casing differ between site and Play listing.
- **Brand signals:** Google Play listing (10+ downloads) and a Facebook page. No YouTube, Wikipedia or Wikidata presence. Normal for a young site.
- **Agent readiness (78):** landmarks present, inputs labelled, no clickable divs on public pages. `llms.txt`, Markdown negotiation and WebMCP are absent and not worth doing now.

## Search intent fit

| Query class | What ranks | Our page | Winnable now |
|---|---|---|---|
| "nutritionist software" (EN) | Capterra, G2, vendor lists | `/en/for-nutritionists` | No. Get listed on those sites. |
| "λογισμικό διατροφολόγου" | Few Greek vendor pages | `/el/for-nutritionists` (word absent) | Yes |
| "Athlisis εναλλακτική" | Nobody targets it | none | Yes |
| "διατροφολόγος online / <πόλη>" | Directories with bookable profiles | empty directory | No, until profiles exist |
| "πορτοκάλι θερμίδες" | Thin Greek articles | `/el/foods/Orange`, English name | Yes, once translated |
| "orange nutrition facts" (EN) | Large data sites, per-piece answers | `/en/foods/Orange`, per 100 g | Rare foods only |
| "φρούτα εποχής <μήνας>" | Month charts | none (seasonality is admin-only) | Yes, Greek version |
| "<πιάτο> θερμίδες συνταγή" | Recipe cards with nutrition | recipe pages | Yes, after the data fix |

Trust is the weakest dimension for every persona scored. See `findings/sxo.md`.

**Needs your decision, not recommended here:** the search-intent review suggested directory filters by a nutritionist's declared specialty (for example diabetes), as competing directories have. That sits close to the standing decision to keep condition-specific pages out of the public site.

## Backlinks

No data from the free source for this domain or for athlisis.com. The Google Play listing links back to the site. Use Search Console's Links report for a real baseline. First links are most likely to come from nutritionists linking their own profile, Greek professional bodies, product directories, and data citations to food pages.

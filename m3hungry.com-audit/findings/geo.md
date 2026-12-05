# GEO / AI Search Readiness — www.m3hungry.com

Audit date: 2026-12-02 · Scope: AI-crawler access, passage-level citability, entity clarity, brand-mention signals.
(llms.txt mechanics, Markdown delivery, WebMCP, schema depth, and technical SEO are covered by sibling specialists.)

## AI Search Readiness Score: 55 / 100

| Dimension | Weight | Score | Weighted | Basis |
|---|---|---|---|---|
| Citability | 25% | 48 | 12.0 | Good templated lead sentence with USDA attribution on every food page; PMID findings on only 35/163 food pages; a verified nutrient-data contradiction; recipes and landing pages mostly lack quotable facts |
| Structural readability | 20% | 58 | 11.6 | Clean H1/H2 hierarchy, all SSR; nutrient data in `<div>` grids (0 `<table>`, 0 `<dl>`), so trafilatura keeps ~125 of ~590 words on a food page; headings are labels/slogans, not questions |
| Multi-modal | 15% | 55 | 8.3 | Licensed, credited Wikimedia photos on food pages; recipe photos; server SVG charts; no video, no explanatory diagrams |
| Authority & brand | 20% | 28 | 5.6 | Excellent transparency pages (/en/about, /en/methodology, /legal, dated); but no verifiable third-party brand footprint, empty nutritionist directory, 1 sameAs, inconsistent operator name |
| Technical accessibility | 20% | 88 | 17.6 | Every AI crawler gets an identical 200; SSR; sitemap; canonicals on case and locale variants; only optional llms.txt is missing |
| **Total** | | | **55** | |

The site is wide open to AI crawlers. Its scores are held down by trust (one data bug that contradicts the methodology page), thin unique content on about 77% of food pages, and an almost nonexistent off-site entity footprint. The off-site footprint is expected for a young site and is the slowest of the three to fix.

---

## 1. AI crawler access (VERIFIED)

robots.txt has one `User-agent: *` group that disallows only private paths (/profile, /basket, /calendar, /professional/, /nutritionist/, /api/, /auth/, …) and declares `Sitemap: https://www.m3hungry.com/sitemap.xml`. No AI-specific groups. Every bot below is therefore allowed by robots.txt.

Live test: GET `/en/foods/Broccoli` with each crawler's real UA string, 2026-12-02.

| Crawler | Governs | robots.txt | HTTP | Bytes | Same as browser? |
|---|---|---|---|---|---|
| OAI-SearchBot | ChatGPT Search citations | Allowed | 200 | 77,220 | Yes |
| ChatGPT-User | User-triggered fetches in ChatGPT | Allowed | 200 | 77,220 | Yes |
| GPTBot | OpenAI model **training** only | Allowed | 200 | 77,220 | Yes |
| Claude-SearchBot | Claude search citations | Allowed | 200 | 77,220 | Yes |
| Claude-User | User-triggered fetches in Claude | Allowed | 200 | 77,220 | Yes |
| ClaudeBot | Anthropic model **training** only | Allowed | 200 | 77,220 | Yes |
| PerplexityBot | Perplexity search index | Allowed | 200 | 77,220 | Yes |
| Perplexity-User | User-triggered Perplexity fetches | Allowed | 200 | 77,220 | Yes |
| Google-Extended (token) | Gemini/Vertex training + grounding; **not** Search/AI Overviews | Allowed | 200 | 77,220 | Yes |
| Googlebot | Google Search + AI Overviews/AI Mode | Allowed | 200 | 77,220 | Yes |
| Bingbot | Bing + Copilot (and ChatGPT Search partly via Bing) | Allowed | 200 | 77,220 | Yes |
| CCBot | Common Crawl (training corpora) | Allowed | 200 | 77,220 | Yes |
| Applebot | Siri/Spotlight/Safari | Allowed | 200 | 77,220 | Yes |
| curl / Chrome (control) | n/a | n/a | 200 | 77,220 | baseline |

- All responses were byte-identical, with the same `<title>` and 778 visible words. There is no UA-based blocking, cloaking, or degradation. Response time was 0.6–5.2 s, and the slower ones (CCBot 4.7 s, Applebot 5.2 s) look like ordinary variance.
- The bot filter `@bot_ua_regex` in `apps/mehungry/lib/mehungry/meta/session_aggregator.ex` (L62, L107) only controls whether a connected LiveView session is counted in `daily_session_metrics`. It doesn't touch HTTP responses, which the live test confirms.
- No WAF or challenge layer was seen (Fly edge only).
- All pages tested are server-rendered (`render_page.py` reports `is_spa=false` on all 17). Key content is in the raw HTML.
- `/llms.txt` → 404, `/llms-full.txt` → 404, `/license.xml` (RSL 1.0) → 404. llms.txt is optional, no major AI search engine is confirmed to use it, and Google Search ignores it. Its absence is low priority (see the agentic-readiness findings).
- Policy note (not a defect): training crawlers (GPTBot, ClaudeBot, CCBot, Google-Extended, Applebot-Extended) are allowed by the wildcard. That's a valid choice for a site that wants maximum exposure. If the owner later wants to opt out of training, those can be blocked without affecting search citation. Keep OAI-SearchBot, Claude-SearchBot, PerplexityBot, Googlebot and Bingbot allowed.

---

## 2. Citability by page type

Pages fetched: 8 food pages (Broccoli, Avocado, almond, Chickpeas, Tomato, Apples, Blueberries, Beef), plus an HTML sweep of all 163 EN food pages from the sitemap. Also 3 recipes (/en/browse/244, /179, /250), /en/for-nutritionists, /en/eat-well, /en/about, /en/methodology, /en/nutritionists and /en/welcome.

| Page type | Score /100 | Summary |
|---|---|---|
| Food page with research findings (35 of 163) | 62 | Lead answer sentence + USDA attribution + PMID-cited, labelled findings; weakened by irrelevant or contradictory findings |
| Food page without findings (126 of 163) | 42 | One good templated sentence plus a nutrient grid; nothing else unique; shows "No research findings mined for this species yet." |
| Recipe | 38 | Strong per-serving macro and EU-NRV claim block with regulation cited; weak intros, data-entry artefacts, mixed EN/EL text |
| /en/for-nutritionists | 55 | Concrete, quotable product facts (€29.90/month, €290/year, 30-day trial, 40 drafts/month) and a 6-question FAQ; section headings are slogans |
| /en/eat-well | 35 | Storytelling headings ("Then come the questions.", "Monday's plan is gone by Thursday."); few extractable facts |
| /en/about, /en/methodology | 78 | Best on the site: direct, self-contained, dated (2026-11-30), named sources, explicit limits |
| /en/nutritionists | 15 | "No profiles are public yet." Nothing to cite |

### What works (verified)
- Every food page opens with a direct, sourced, quotable answer, e.g. "Per 100 g, Broccoli, raw has 39 kcal, 2.6 g protein, 6.3 g carbs and 0.3 g fat (USDA FoodData Central)." Titles match the query ("Broccoli Calories per 100g (39 kcal) & Macros").
- Research findings are single-sentence claims with a visible PMID, a study-type label and a verdict (Corroborated). Chickpeas has 20 PubMed links. That's the format AI answer engines quote well.
- Recipe claim blocks cite their rule visibly: "claims assessed against EU Reg. 1169/2011 & 1924/2006 (≥15% NRV 'source of', ≥30% 'high in', per serving)".
- /en/methodology is unusually strong for a site this size: named datasets (Foundation Foods, SR Legacy), the calculation method, the labelling rules, and stated limits.

### Problems (verified)
- **Data contradiction (Apples).** Total Sugars is 26.6 g while Carbohydrates is 15.7 g. The listed sugars (sucrose 1.7 + fructose 8.6 + glucose 3.0) total 13.3 g, and 26.6 = 2 × 13.3. The lead sentence repeats the error: "carbohydrate is almost entirely sugar (26.6 g…)". /en/methodology says "one value is used, so nothing is double-counted." The double-count cause is inferred, not traced in code.
- **Mixed-unit group totals.** Broccoli shows "Vitamins 111.4 mg" and "Minerals 474.2 mg", which add mg and µg values into one number. A model extracting it gets a meaningless figure.
- **Research findings coverage is 21% (35/163).** The other 126 pages show an empty "Research findings" H2.
- **Finding relevance and consistency (Chickpeas).** Top "most relevant" findings include "Chickpeas are valued as cattle fodder…", "Chickpea may be classified as a cadmium hyperaccumulator", and "The Lowry method identified a protein concentration of 1.6% in chickpeas". That last one sits on the same page as "Chickpea contains high protein at 18.38%". Both are labelled Corroborated.
- **No visible date on food pages.** `dateModified` is in JSON-LD only, and there's no `<time>` element or "Updated" text.
- **USDA attribution is name-only.** There are 0 links to fdc.nal.usda.gov and no FDC ID, so the exact source record can't be checked.
- **Food naming quirks.** The H1 for /en/foods/almond is lowercase "almond", and the lead sentence uses the raw USDA string "Nuts, almonds, whole, raw". The Greek page lead mixes languages ("Ανά 100 g, Broccoli, raw: 39 kcal…"). The catalogue includes off-topic entries such as Bear-black, Sitka-deer, Eppaw, Packed-sauces and Alcoholic-beverage.
- **Nutrient grid markup.** The grid is `<div>` pairs (0 `<table>`), so boilerplate-stripping extractors drop it: trafilatura kept 125 of ~590 words on Broccoli.
- **Recipes.**
  - /en/browse/244 lists "1.0 gram Sugar, NFS" (while the method uses sugar twice) and "5.0 medium ( " dia) Apples".
  - The /179 and /250 EN pages contain Greek step text ("Καλή απόλαυση", "Ψωμί").
  - The Full Nutrition Facts modal shows whole-recipe totals (Energy 4179.0 kcal for an 8-serving cake that is 522 kcal per serving). I couldn't find a "whole recipe" label next to it in the HTML, so verify that one.
  - /179 and /250 have no description paragraph.
- **eat-well / for-nutritionists headings.** These are taglines, so a model can't map a section to a question.

### Before / after example (real passage: /en/foods/Broccoli lead)

**Before (current, two separate templated sentences):**
> Per 100 g, Broccoli, raw has 39 kcal, 2.6 g protein, 6.3 g carbs and 0.3 g fat (USDA FoodData Central).
> Per 100 g, Broccoli also provides 0.690 mg iron, 46.0 mg calcium, 303.0 mg potassium, 21.0 mg magnesium, 0.420 mg zinc and 67.0 mg phosphorus.

**After (one self-contained answer block, all numbers from the page's own data, ~75 words):**
> **How many calories are in broccoli?** Raw broccoli (*Brassica oleracea* var. *italica*) has 39 kcal per 100 g, with 2.6 g protein, 6.3 g carbohydrate (2.4 g of it fibre) and 0.3 g fat. Its standout nutrient is vitamin C: 91.3 mg per 100 g, about 114% of the EU adult reference intake (80 mg). The same 100 g gives 102 µg vitamin K (136% of 75 µg) and 65 µg folate (33%). Source: USDA FoodData Central, "Broccoli, raw" [FDC ID link] · data checked 2026-11-17.

Why it's better: a question-shaped lead, a definition plus a scientific name (entity disambiguation), a computed "standout" fact with units and the reference value (reusing the existing EU-NRV logic from the recipe badges), a linkable source record, and a visible date. It stays a statement of amount, not a health claim, which is consistent with /en/methodology.

---

## 3. Entity clarity

**Verified**
- The Organization JSON-LD (`@id https://www.m3hungry.com/#organization`) is present sitewide: name "M3Hungry", alternateName ["Mehungry","m3hungry"], logo, description, a contactPoint (EN/EL), plus WebSite and MobileApplication (`installUrl` = Play). sameAs has one entry, a numeric Facebook `profile.php?id=…` URL. That URL returned 301 to Facebook login without a session, so it isn't verifiable anonymously.
- /en/about names the operator, says "not a dietitian, nutritionist or doctor", explains how content is made, and gives a correction process (dated 2026-11-30). This is a strong, honest E-E-A-T disclosure. /legal names the operator as an individual sole trader with a Greek business address.
- Visible branding is consistent as "M3Hungry" in titles, `og:site_name`, footer and H1s. "Mehungry" appears only in the JSON-LD alternateName.

**Inconsistencies (verified)**
- The operator's first name is spelled one way on /en/about and /legal ("Nikolaos") and another as the Google Play developer name ("Nikolis"). Recipes are authored under a third, handle-style form.
- The Play listing title is lowercase "m3hungry", while the site uses "M3Hungry".
- The contact is a personal Gmail address on /about, /legal, the Organization `contactPoint` and the Play listing, not a domain address.
- The `@mehungry` handles on Instagram and Pinterest belong to unrelated people. "mehungry" also collides with the common phrase "me hungry" (YouTube search for it returns only unrelated "made me hungry" videos). So "Mehungry" is a weak, contested identifier.
- No Wikidata item and no Wikipedia article exist for either spelling (Wikidata `wbsearchentities` and Wikipedia search: 0 hits).

---

## 4. Brand-mention signals

| Platform | Status | Evidence |
|---|---|---|
| Google Play | Present | `com.mehungry.app`, title "m3hungry", **10+ downloads**, updated 30 Nov 2026, links to m3hungry.com (verified) |
| Facebook | Present (owned) | numeric profile in sameAs; content not verifiable logged-out |
| Instagram / Pinterest | Not verifiable for @m3hungry (login wall gives the same response as a nonexistent handle); **@mehungry taken by third parties** (verified) | |
| YouTube | **Absent**: 0 brand hits for "m3hungry" (37 results, all BMW M3) or "mehungry" (verified via YouTube search HTML) | |
| Wikipedia / Wikidata | **Absent** (verified via APIs) | |
| Reddit | Not verified: the Reddit API returned 403 | |
| LinkedIn | Not checked (login wall); no LinkedIn URL in sameAs | |
| Press / directories / web mentions | Not verified: DuckDuckGo, Mojeek and Brave blocked automated queries with captcha/429; Bing returned only unrelated results for both spellings. Unrelated results on an exact-match query usually mean Bing has no strong match for the token (inferred) | |
| Nutritionist directory (on-site third-party voices) | Empty: "No profiles are public yet." | |

What we can conclude: the brand has essentially no independent web footprint yet. That's normal for a site this young, but it caps AI recommendation visibility. Engines lean heavily on third-party mentions (YouTube, Reddit, Wikipedia/Wikidata) when deciding whether to name a brand, rather than only cite one of its pages.

---

## 5. Findings by severity

### Critical
1. **Nutrient-data contradiction undermines the trust claim** (Apples: sugars 26.6 g > carbs 15.7 g; contradicts /en/methodology "nothing is double-counted"). AI engines and fact-checkers that compare against USDA will see a wrong number on a health site.
   - **Fix:** de-duplicate sugar rows (and audit the other duplicate-name nutrient pairs) at the point the per-100 g list is assembled for food pages and recipes. Add an assertion that sugars ≤ carbohydrate and fibre ≤ carbohydrate, and re-render. Run a sweep over all 163 pages for the same pattern.
   - Effort: S (0.5–1 day).

### High
2. **Mixed-unit "Vitamins"/"Minerals" group totals** (Broccoli: 111.4 mg / 474.2 mg).
   - **Fix:** remove group totals, or show the count of nutrients instead.
   - Effort: XS.
3. **77% of food pages have no unique cited content** (126/163 show "No research findings mined…").
   - **Fix:**
     - Prioritise mining for the foods with Search Console impressions (Broccoli, Avocado, Tomato, Apples, almond, Blueberries are all empty).
     - Hide the empty section rather than print the placeholder.
     - Add the computed "standout nutrients vs EU NRV" answer block (see before/after) to every page, which needs no mining.
   - Effort: M.
4. **No off-site entity footprint**: no YouTube, Wikidata or press; 10+ installs; a contested alias.
   - **Fix:** see Top-5 #4 and #5. Effort: L (ongoing).

### Medium
5. **Finding relevance and consistency.** Off-topic or contradictory findings rank in "10 most relevant" (Chickpeas: cattle fodder, cadmium, Lowry 1.6% vs 18.38%).
   - **Fix:** tighten the relevance filter to food-as-eaten. Down-rank methodological and measurement-method sentences. Flag numeric findings that disagree by more than 5× with USDA values for the same nutrient.
   - Effort: M.
6. **Attribution not linkable, dates invisible.**
   - **Fix:** link the USDA record (FDC ID) next to the lead sentence. Render "Data updated YYYY-MM-DD" in a `<time>` element on food and recipe pages.
   - Effort: S.
7. **Operator name and brand-casing inconsistency** (two first-name spellings; "m3hungry" on Play; personal Gmail as org contact).
   - **Fix:**
     - Use one legal name everywhere (Play developer profile, About, Legal, Person schema).
     - Retitle the Play app "M3Hungry".
     - Use a domain email (e.g. a hello@ address at m3hungry.com) as the contactPoint.
   - Effort: S.
8. **Nutrient grid not semantic.**
   - **Fix:** render the full breakdown as a `<table>` with `<th scope="row">` (or `<dl>`), so extractors keep the nutrient/value pairing.
   - Effort: S.
9. **Recipe data artefacts.** On /en/browse/244 that's "1.0 gram Sugar", the "( " dia)" placeholder, and an unlabelled whole-recipe Nutrition Facts block; Greek steps also appear on EN pages.
   - **Fix:**
     - Label the modal "Whole recipe (8 servings)" or show it per serving.
     - Strip empty portion descriptors.
     - Make sure a 1–2 sentence description exists on every public recipe.
   - Effort: S.

### Low
10. **Landing-page headings are slogans** (/en/eat-well, /en/for-nutritionists).
    - **Fix:** keep the copy, but add a short factual subhead under each (e.g. "What is M3Hungry? A nutrition platform where…"). Put the FAQ questions in real heading elements.
    - Effort: S.
11. **Off-topic catalogue entries** (Bear-black, Sitka-deer, Eppaw, Packed-sauces, Alcoholic-beverage) dilute topical focus.
    - **Fix:** noindex them, or drop them from the sitemap.
    - Effort: XS.
12. **Lowercase / raw-USDA display names** (H1 "almond"; "Nuts, almonds, whole, raw" in the lead; English USDA names inside Greek sentences).
    - **Fix:** title-case species names and use the localized common name in the lead sentence.
    - Effort: S.
13. **/llms.txt absent.** Optional, not used by Google Search; defer to the agentic-readiness findings.
    - Effort: XS.

---

## 6. Top 5 highest-impact changes

| # | Change | Impact | Effort |
|---|---|---|---|
| 1 | Fix nutrient double-counting and mixed-unit totals, add sanity assertions, sweep all pages | Removes the one finding that directly contradicts the site's trust claim | 0.5–1 day |
| 2 | Add a computed answer block to every food page: question lead, scientific name, top 3 nutrients with %EU-NRV, linked FDC record, visible date | Gives all 163 pages (×2 languages) a quotable, sourced passage without new data | 1–2 days |
| 3 | Mine findings for the highest-impression foods first, hide empty sections, tighten relevance (drop agronomy/assay-method claims) | Raises cited-content coverage from 21% where search demand actually is | 2–4 days + miner time |
| 4 | Unify identity: one operator name, "M3Hungry" on Play, domain email, add founder Person `sameAs` (LinkedIn) and every owned social profile to Organization `sameAs`; claim @m3hungry handles on YouTube/Instagram/Pinterest/TikTok | Gives engines one unambiguous entity to resolve | 0.5 day |
| 5 | Build third-party mentions: a YouTube channel with short "what's in X per 100 g" and nutritionist-workspace demos (the existing promo recorder can produce them); get listed in Greek dietitian/health-tech directories and app roundups; honest, disclosed Reddit participation where rules allow; get the first real nutritionist profiles public. Create a Wikidata item only once independent sources exist | YouTube/Reddit/Wikipedia mentions correlate most strongly with AI brand recommendations; the directory is the product's core SEO surface and is currently empty | Ongoing, weeks |

---

## 7. Platform-specific outlook (INFERRED, not measured)

DataForSEO or live LLM tools weren't available, so no live AI-answer sampling was done.

| Platform | Score | Reasoning |
|---|---|---|
| Google AI Overviews / AI Mode | 45 | Follows Googlebot ranking. Food pages already earn Search impressions, and the lead sentences match "X calories per 100g" queries, but they compete with USDA, Nutritionix and Healthline-class sites. The data bug and thin pages hurt |
| ChatGPT Search | 35 | OAI-SearchBot is allowed, but retrieval leans on the Bing index, where the brand is effectively absent. Brand recommendation is unlikely without mentions |
| Perplexity | 45 | PerplexityBot is allowed. PMID-cited single-sentence findings suit Perplexity's citation style, but only 35 pages have them |
| Bing Copilot | 35 | Same Bing-index weakness; no Bing-side brand signals found |

---

## Verified vs inferred
- **Verified (direct requests/fetches):**
  - robots.txt contents and that every crawler UA gets an identical 200.
  - llms.txt, llms-full.txt and license.xml return 404.
  - SSR on all tested pages; canonicals on case and locale variants.
  - The Apples sugar contradiction, the mixed-unit totals and the Chickpeas finding issues.
  - 35/126/2 research coverage across all 163 EN food pages.
  - Recipe artefacts; the empty directory; Organization JSON-LD contents.
  - The Play listing details (10+ installs, developer name); the name inconsistency; third-party @mehungry handles.
  - No Wikidata or Wikipedia entries; no YouTube mentions.
  - The bot regex only feeds metrics (source + live test).
- **Inferred:**
  - The double-count mechanism.
  - The whole-recipe nutrition modal lacking a label (no label found in the HTML near the heading).
  - The Bing result interpretation; Reddit, press and LinkedIn absence (couldn't verify: blocked).
  - Platform scores; correlation-based priorities.

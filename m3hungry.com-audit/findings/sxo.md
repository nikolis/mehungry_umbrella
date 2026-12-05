# SXO Findings: www.m3hungry.com

Audit date: 2026-12-02. Scope: search-intent fit (does each page type match what Google ranks for the queries it should target, and does it serve the searcher).

**The SXO Gap Score is separate from the SEO Health Score.**

Evidence labels used throughout:
- **[LIVE]**: observed in a live WebSearch run on 2026-12-02. The search tool runs from a US location, so Greek SERPs are only an approximation of google.gr.
- **[PAGE]**: observed in the rendered page (`render_page.py --mode always`) or in sitemap.xml / curl on 2026-12-02.
- **[JUDGEMENT]**: analyst inference.

---

## 1. Lead finding: two page types promise things the site does not have yet

1. **The nutritionist directory has no inventory. Severity: CRITICAL.**
   - What the page shows [PAGE]: /en/nutritionists and /el/nutritionists say "The directory is just opening. No profiles are public yet." The sitemap contains 0 profile URLs.
   - What ranks [LIVE]: every consumer nutritionist query is a directory or listing page with many bookable profiles. For example, doctoranytime.gr has about 73 Athens dietitians and topic-by-city pages such as "Cholesterol, Athens". Other results are vrisko.gr and xo.gr directories, cal.com booking pages, and UK marketplaces (BDA find-a-dietitian, Nutritionist Resource, Bark, Doctify).
   - Why it matters: every food page, the welcome page and the for-nutritionists pitch ("Your own public page. Clients book from it.") send people into this empty page.
2. **Greek food pages miss the Greek keyword. Severity: CRITICAL.**
   - The gap [PAGE]: 63 of 164 species (38%) show the English name in the H1, title and meta on /el/. This includes the Greek staples Orange, Lemon, Tomato, Mandarins, Peaches, Pear, Cherry, Melon, WaterMelon, Chickpeas, Egg-Chicken, Nectarines, Fennel and Shrimp. For example, /el/foods/Orange has the title "Orange: θερμίδες ανά 100g".
   - Why it is the biggest opportunity: the Greek SERP for "πορτοκάλι θερμίδες διατροφική αξία" is thin [LIVE]: wikifarmer, news4health, neoskosmos, okkai.app, plus foreign data pages. That makes it the site's most winnable query class. These pages cannot rank for it because the word "πορτοκάλι" appears nowhere on them.

---

## 2. Query → SERP page type → our page → mismatch

| # | Query (market) | SERP top results [LIVE] | Dominant SERP type (share) | Our page | Our type | Mismatch | Realistic now? [JUDGEMENT] |
|---|---|---|---|---|---|---|---|
| 1 | nutritionist software (EN) | Capterra (many country versions), G2, Slashdot, SourceForge, GoodFirms, SoftwareSuggest, GetApp; vendor listicles (Practice Better "6 best… 2026", That Clean Life guide); Carepatron product page | Comparison/aggregator (~75%) | /en/for-nutritionists | Landing | HIGH | No. Win visibility through a Capterra/G2/GetApp listing instead |
| 2 | practice management software for dietitians UK (EN) | Capterra UK; vendor profession pages (Zanda /uk/profession/nutritionist-…, Power Diary /profession/dietitian-…, Carepatron campaign); vendor guides (WriteUpp, Medesk, Pabau) | Vendor profession landing (~45%) + comparison (~35%) + guide (~20%) | /en/for-nutritionists | Landing | MEDIUM on type; HIGH on vocabulary and trust: 0 mentions of "dietitian", 0 of GDPR or security, no reviews | Long-tail only. Rely on the Ads landing experience, not organic |
| 3 | Nutrium vs Practice Better / best dietitian software pricing (EN) | Capterra, GetApp and Software Advice compare pages, G2 pricing, vendor blogs | Comparison (~90%) | none | none | HIGH (no page) | No for third-party "vs" queries. Yes for own-brand "M3Hungry vs …" later |
| 4 | λογισμικό διατροφολόγου (EL) | Only English aggregators came back (Capterra, G2, Nutrium, SourceForge). No Greek vendor page surfaced | Comparison (English); Greek SERP unclear | /el/for-nutritionists | Landing | MEDIUM: "λογισμικό" is missing from title, H1 and meta (title is "Αναπτύξτε το διατροφικό σας ιατρείο") | **Yes, the best software target.** Verify on google.gr |
| 5 | Athlisis εναλλακτική / πρόγραμμα για διαιτολόγους (EL) | Athlisis App Store listings, doctoranytime pages, anolla.com "λογισμικό κρατήσεων διατροφολόγων" (a Greek SaaS landing page ranks) | Mixed. No comparison page exists | none | none | HIGH (missing page) | **Yes, uncontested** |
| 6 | διατροφολόγος online (EL) | doctoranytime "online diet" listings, cal.com profiles of individual dietitians (priced €25–50), xo.gr directory, an Athens Voice article | Directory/booking (~85%) | /el/nutritionists | Directory with no listings | CRITICAL | No, not until there are profiles |
| 7 | διατροφολόγος Αθήνα (EL) | doctoranytime city listing (~73 profiles), vrisko.gr city directory (24), vrisko profile | Local/directory with city facet (100%) | none (no city pages) | none | CRITICAL | No |
| 8 | διαιτολόγος για χοληστερίνη/διαβήτη online (EL) | doctoranytime topic × city pages ("Cholesterol, Athens/Ilisia/Alimos…") | Directory with topic facet (100%) | /el/nutritionists (waitlist already collects these topics) | Empty directory | CRITICAL | No |
| 9 | online nutritionist UK (EN) | nutritionist-resource.org.uk, Bark, Fiverr, BDA find-a-dietitian, Doctify, Airtasker, Bupa finder | Marketplace/directory (100%) | /en/nutritionists | Empty directory | CRITICAL | No. Not a target for the next 12 months |
| 10 | orange nutrition facts (EN) | Data tables (UH Hospitals per-serving, nutritionvalue.org, myfooddata, FatSecret, caloriecount, nutrivore) + articles (WebMD, LiveScience, Dr. Axe, tuasaude, Florida Citrus) | Data table (~50%) / article (~45%). Answer unit is "1 medium orange, 131 g = 62 kcal" | /en/foods/Orange | Data table (per 100 g only) | MEDIUM (type fits; serving unit and prose missing) | Hard for head foods. Long-tail foods are feasible |
| 11 | πορτοκάλι θερμίδες διατροφική αξία (EL) | wikifarmer (EL article), news4health, neoskosmos, okkai.app (data), plus US/ES data pages | Article (~50%) / data table (~40%), thin | /el/foods/Orange | Data table with an ENGLISH name | CRITICAL (keyword absent) | **Yes, once translated.** Highest-ROI query class on the site |
| 12 | is broccoli in season in December UK (EN); "εποχή <φρούτο>" (EL) is the analogue | Councils, National Trust monthly guides, WCRF, Morrisons, NFU chart, Gardeners' World | Month-by-month chart/article (100%) | none. Seasonality is admin-only. Its data covers GR/CY/IT/ES/DE, not the UK | none | HIGH (missing page type) | EL: yes (data exists for GR). EN UK: no (no UK data) |
| 13 | φασολάδα θερμίδες συνταγή (EL) | FatSecret recipe, SparkPeople (177 and 421 kcal versions), tovima, gypsyplate, argiro, umami.recipes | Recipe card with per-serving nutrition (~90%) | /en/browse/219 Fasolada (Recipe + NutritionInformation schema) | Recipe | ALIGNED on type; HIGH on trust (wrong ingredients, see H3) | Yes for Greek dishes, after the data is fixed |
| 14 | M3Hungry / brand (EN+EL) | not searched | n/a | /en/welcome, /en/eat-well | Landing | ALIGNED | n/a. Brand pages only; no non-brand query fits /eat-well or /welcome |

SERP features (PAA, local pack, AI Overview, ads, featured snippets) could not be observed with this tool (see Limitations). The local-pack expectation for row 7 is [JUDGEMENT].

---

## 3. SXO Gap Scores by page type (7 dimensions, 100 points) [PAGE + JUDGEMENT]

| Dimension | /for-nutritionists | /nutritionists | /en/foods/:slug | /el/foods/:slug (untranslated 38%) | Recipe /browse/:id |
|---|---|---|---|---|---|
| Page type (15) | 11: landing fits the vendor-profession SERP half; no comparison asset | 3: directory with zero listings | 12: data table fits | 12 | 13 |
| Content depth (15) | 9: ~740 words; no integrations, security, data import or migration content | 2: ~70 words | 7: ~125 words of prose, per-100 g only, research section empty | 5: English variant labels ("Oranges, raw, navels") | 9 |
| UX signals (15) | 12: price and trial above the fold, FAQ, EUR/GBP toggle | 9: clean waitlist with Art. 9 consent | 9 | 6 | 9 |
| Schema (15) | 3: only site-wide Organization/WebSite/MobileApplication | 2 | 7: WebPage/Thing/Breadcrumb, no NutritionInformation | 7 | 12: Recipe + NutritionInformation |
| Media (15) | 5: illustrative mock cards only, 0 real screenshots, no video | 1 | 4: emoji hero on Orange | 4 | 8 |
| Authority (15) | 3: no reviews, testimonials, customer count or third-party listing | 1 | 4: USDA cited; "No research findings mined…" shown | 3 | 3: ingredient errors undercut it |
| Freshness (10) | 6 | 3 | 7 | 7 | 7 |
| **SXO Gap Score** | **49/100** | **21/100** | **50/100** | **44/100** (effectively 0 for the 63 untranslated species) | **61/100** |

---

## 4. User stories (each cites a SERP signal)

1. **UK dietitian (consideration).** As a UK registered dietitian, I want practice software my regulator and clients would trust, because I hold sensitive health data. But I'm blocked by a **trust gap**: I can't see GDPR, security or reviews.
   - *Source [LIVE]:* query 2. Pabau leads with GDPR, encryption and audit trails; Power Diary with security and encryption. Capterra ratings are shown for every vendor (NutriAdmin 4.7/129, Practice Better 4.8/96, Carepatron 4.4/858). The ranking vendor pages are titled "dietitian practice management software".
2. **Budget-sensitive practitioner (decision).** As a practitioner, I want to compare price and trial terms side by side, because the vendors look alike. But I'm blocked by **comparison fatigue**.
   - *Source [LIVE]:* query 3. The SERP is all compare pages. Pricing differs between sources (Nutrium "$15" vs "$35"); trials are 14 days (Nutrium, Practice Better) vs our 30.
3. **Greek nutritionist weighing Athlisis (consideration).** As a Greek nutritionist, I want to know whether a monthly subscription beats a one-time licence (and the voucher), because I already know the incumbent. But I'm blocked by **having no comparison to read**.
   - *Source [LIVE]:* query 5 returns only the Athlisis app listing and unrelated directory pages. A Greek SaaS page (anolla.com) does rank for the booking-software angle.
4. **Greek person with a medical reason (decision).** As someone told to watch cholesterol or blood sugar, I want to book a qualified dietitian online this week, because my doctor asked me to. But I'm blocked by **time pressure**: M3Hungry only offers a waitlist.
   - *Source [LIVE]:* queries 6 and 8. doctoranytime topic × city pages show bookable profiles, and cal.com pages show prices (€40 first visit, €25 follow-up) and instant booking.
5. **Food looker-upper (awareness).** As someone checking a food, I want calories for one piece in my own language within seconds, because I'm logging or deciding what to eat. But I'm blocked by an **information gap**: we show per-100 g only, under an English name.
   - *Source [LIVE]:* query 10. Every snippet quotes "a medium orange (131 g) = 62 kcal". The query 11 results quote per-orange figures in Greek.

---

## 5. Persona scores (Relevance / Clarity / Trust / Action, 25 each)

| Persona | Page scored | Rel | Clar | Trust | Action | Total | Rating |
|---|---|---|---|---|---|---|---|
| P3: Greek person with a medical reason seeking a nutritionist | /el/nutritionists | 5 | 17 | 9 | 8 | **39** | Critical mismatch |
| P4a: Greek food looker-upper ("πορτοκάλι θερμίδες") | /el/foods/Orange | 8 | 13 | 12 | 12 | **45** | Needs work |
| P2: Greek nutritionist comparing against Athlisis | /el/for-nutritionists | 15 | 17 | 8 | 15 | **55** | Needs work |
| P4b: EN food looker-upper ("orange nutrition facts") | /en/foods/Orange | 15 | 16 | 13 | 12 | **56** | Needs work |
| P1: UK dietitian evaluating software (Ads traffic) | /en/for-nutritionists | 16 | 19 | 7 | 17 | **59** | Needs work |
| P5: Seasonal shopper ("is X in season") | none / food page | 2 | 5 | 10 | 5 | **22** | Critical mismatch (no page) |

Evidence behind each score [PAGE]:

- **P3 (/el/nutritionists)**
  - The honest empty state reads instantly (clarity 17), and the Art. 9 consent text is good.
  - But there are no named practitioners or credentials, and the only action is "Tell me when one joins". Every competitor offers a bookable slot.
- **P4a (/el/foods/Orange)**
  - English H1 and labels on a Greek page.
  - Fiber shows **"2 g" in the summary and "4.0 g"** in the full breakdown.
  - The vitamin group header shows a meaningless sum ("Vitamins 60.0 mg").
  - Empty states are visible: "No research findings mined for this species yet." / "No recipes use this food yet."
  - The nutritionist CTA sits only at the bottom.
- **P2 (/el/for-nutritionists)**
  - The page says "No up-front licence", which is the right wedge, but never names the alternative.
  - Nothing on voucher eligibility, importing existing client files, Greek invoicing, or Greek testimonials.
  - It uses only "διατροφολόγ-"; Greek SERPs use both διαιτολόγος and διατροφολόγος.
- **P1 (/en/for-nutritionists)**
  - The hero states value, price and trial clearly.
  - "Dietitian" never appears, and nothing mentions GDPR, security or data location.
  - It uses mock cards, not screenshots, and has no reviews.
  - It promises "Clients book from it", yet the directory link shows "No profiles are public yet".
  - Card required, and there is no demo or sandbox.

Weakest persona first, then systemic issues:

1. **Systemic: trust.** Trust is the lowest dimension for every persona: no reviews, no real screenshots, visible empty states, data contradictions.
2. **Systemic: action.** For consumers the action is always deferred (waitlist). For nutritionists it is card-gated with no demo.

---

## 6. Findings by severity

### CRITICAL

**C1. The empty directory is the destination of every consumer journey.**
- Evidence: [PAGE] /en and /el/nutritionists say "No profiles are public yet"; the sitemap has 0 profiles. [LIVE] Queries 6–9 rank only populated directories and booking pages.
- Fixes:
  1. Treat consumer nutritionist queries as **out of reach** until supply exists. Do not spend content or ads on them.
  2. Make supply the gate. Seed 5–10 Greek founding profiles (free Pro for 6 months for early adopters), each with city, "online" flag, specialties, credentials, price and photo.
  3. When at least 3 profiles share a facet, generate `/el/nutritionists/online` and `/el/nutritionists/<city>` (Αθήνα, Θεσσαλονίκη first). Noindex any facet with fewer than 3 profiles.
  4. Topic facets based on the practitioner's *declared specialty* (e.g. "διαβήτης") list people, not dietary advice. They mirror doctoranytime's pattern, but they touch the condition-content boundary, so get explicit regulatory sign-off before building them. Do not publish condition advice text on them.
  5. Meanwhile, on /for-nutritionists, change "Clients book from it" to show a sample profile. Don't link to an empty directory as proof.

**C2. 38% of Greek food pages are missing the Greek keyword, including the most-searched staples.**
- Evidence: [PAGE] 63/164 /el/foods pages have English names in the H1 and title: Orange, Lemon, Tomato, Mandarins, Peaches, Pear, Cherry, Melon, WaterMelon, Chickpeas, Egg-Chicken, Nectarines, Fennel, Shrimp, among others. USDA variant labels and the summary sentence stay English on /el/ ("Ανά 100 g, Oranges, raw, navels: 47 kcal…"). [LIVE] The query 11 SERP is thin and Greek-language.
- Fixes:
  1. Add Greek names for all 63, staples first.
  2. Localize the variant selector (e.g. "Πορτοκάλι, ωμό, navel").
  3. Title pattern: "Πορτοκάλι: θερμίδες (62 kcal ανά τεμάχιο) & διατροφική αξία | M3Hungry".
  4. Keep English slugs if hreflang is correct, but make sure the H1, title and meta lead with the Greek name.

### HIGH

**H1. Food pages answer per 100 g, but every SERP winner answers per piece.**
- Evidence: [LIVE] "1 medium orange (131 g) = 62 kcal" appears in every summary and in the Greek results. [PAGE] Orange shows 47 kcal per 100 g only.
- Fixes:
  1. Default the summary to the most common USDA portion ("1 μέτριο / 1 medium, 131 g") with a per-100 g toggle, and put both in the title and meta.
  2. Add a 150–250-word answer block: kcal per piece, top 3 nutrients as % NRV per piece, how it compares with similar foods. Use only EU-authorised nutrition claims; no health claims.

**H2. Thin catalogue against the target market.**
- Evidence: [PAGE] No page for lentils, spinach, potato, olive/olive oil, onion, zucchini, yoghurt, feta, rice, salmon, walnut, honey, milk, strawberries or lettuce. /en/welcome even uses "Lentils, cooked" as its example card.
- Low-value entries take their place: Polar bear, Bear-black, Caribou, Sitka deer, Canada Goose, Emu, gumboot chiton, "Meals", "snacks", "Packed sauces", and the typo "Chocoloate".
- Fixes:
  1. Prioritize the ~50 most-eaten Greek/Mediterranean foods.
  2. Noindex or merge the novelty and category pseudo-species.
  3. Fix the "Chocoloate" slug with a 301.

**H3. Recipe data errors break trust for a medical-diet audience.**
- Evidence [PAGE]: /en/browse/219 Fasolada is tagged #vegetarian, yet its matched ingredients include "Pepper steak", "Anchovies, canned", "Cream cheese, fat free" and "Tea, hot, leaf, black". It claims "High in Vitamin B12 · 38%" and 16 g fat per serving. SERP comparators [LIVE] show 177–421 kcal with clean ingredient lists.
- Fixes:
  1. Audit matched ingredients for public recipes.
  2. Auto-flag diet-tag conflicts (a vegetarian tag with a meat or fish ingredient).
  3. Hide nutrient claims on recipes with unreviewed matches.
  4. Add readable slugs (`/browse/219-fasolada`).
- This is also the Greek recipe query class the site can realistically win.

**H4. The UK Ads landing page (/en/for-nutritionists) doesn't speak the SERP's language or carry its trust signals.**
- Evidence: [PAGE] 0 mentions of "dietitian", 0 of GDPR/security, 0 real screenshots (0 `<img>`), 0 testimonials. [LIVE] Ranking vendors use "dietitian practice management software" naming and lead with GDPR and security; aggregators show star ratings.
- Fixes:
  1. H1/H2 variant "Practice software for dietitians and nutritionists".
  2. A "Your data" section: where data is hosted (EU), encryption, GDPR, data export, who owns client records. This expands the existing FAQ answer.
  3. 3–4 real product screenshots or a 60-second video.
  4. A no-card demo or sandbox.
  5. List M3Hungry on Capterra, G2 and GetApp. The head term's SERP is ~75% aggregators, so a listing is the only realistic organic path.

**H5. No comparison page for the Greek incumbent, and the Greek software keyword is not targeted.**
- Evidence: [LIVE] Query 5 has no comparison content, and a Greek SaaS landing page (anolla) ranks. [PAGE] The /el/ title, H1 and meta lack "λογισμικό" and "διαιτολόγος".
- Fixes:
  1. Retitle /el/for-nutritionists to "Λογισμικό για διαιτολόγους & διατροφολόγους | M3Hungry".
  2. Create /el/for-nutritionists/athlisis-enallaktiki (or "σύγκριση λογισμικού διαιτολογίου") with a factual table:
     - licence model (one-time + yearly vs monthly)
     - voucher eligibility
     - public indexable profile
     - booking
     - graded PubMed evidence
     - AI drafts with approval
     - client app
     - trial
   - Keep claims verifiable and dated.

**H6. The seasonality data has no public page, though the seasonal-search intent exists.**
- Evidence: [LIVE] Query 12 SERPs are month-by-month charts and guides. [PAGE] No "season" content on any food page. Per the project docs, seasonality is admin-only and covers GR/CY/IT/ES/DE.
- Fixes:
  1. Add a "Εποχή στην Ελλάδα" 12-month strip to /el/foods/:slug.
  2. Add monthly hubs (/el/foods/epochi/dekemvrios, "Φρούτα και λαχανικά εποχής Δεκεμβρίου") that link to the food pages.
  3. Skip UK-season queries (no UK data).

### MEDIUM

**M1. Visible empty states and data contradictions on food pages.**
- Examples: "No research findings mined for this species yet." (Orange, Tomato and Broccoli all empty); Fiber 2 g vs 4.0 g; a summed "Vitamins 60.0 mg" header.
- Fix: hide empty sections and correct the fiber source and the group sums.

**M2. The content → nutritionist path is bottom-only on food pages.**
- The "Watching your diet for a health reason?" CTA is well worded but sits at the bottom and leads to the waitlist.
- Fix: once profiles exist, change it to "Δείτε διαιτολόγους online", linking to the populated facet.

**M3. Root and language routing.**
- `/` returns a 302 to /en/welcome for a ~98% Greek audience [PAGE].
- Handed to the technical audit (redirect type, Accept-Language/x-default).

### ALIGNED / LOW

- **/en/welcome and /en/eat-well** are brand-intent landing pages with no realistic non-brand query. Fine as they are; don't chase generic "meal planner" terms with them.
- **/en/search/nutrient/iron ("High-Iron Recipes")** aligns with "high iron recipes" style queries, and the EU-claim framing is a differentiator. Its H1 is the generic "Recipes worth saving"; change it to "Συνταγές πλούσιες σε σίδηρο / High-iron recipes".

---

## 7. What the site can realistically compete for now [JUDGEMENT]

| Winnable now (0–6 months) | Out of reach for now |
|---|---|
| EL "<τρόφιμο> θερμίδες / διατροφική αξία", after translation and per-piece answers (thin Greek SERP) | EN head food queries ("orange nutrition facts"): USDA-derivative sites with strong authority dominate |
| EL "λογισμικό διαιτολόγου / διατροφολόγου", "πρόγραμμα για διαιτολόγους", "Athlisis εναλλακτική" | EN "nutritionist software", "dietitian software UK": aggregator-dominated. Use listings plus Ads |
| EL Greek-dish recipe + calories queries ("φασολάδα θερμίδες"), once the data is fixed | All "διατροφολόγος <πόλη>", "online nutritionist UK": need populated directories |
| EL "φρούτα εποχής <μήνας>" (data already exists for GR) | UK seasonality queries (no UK data) |
| EN long-tail foods with weak SERPs, and brand queries | Third-party "X vs Y" software comparisons |

---

## 8. Cross-skill hand-offs

- `/seo schema`: SoftwareApplication + Offer + FAQPage for /for-nutritionists; NutritionInformation on food pages.
- `/seo content`: E-E-A-T on the for-nutritionists page (team, credentials, reviews).
- `/seo local`: only once directory facets exist.
- `/seo page`: food page thinness and empty states.

## 9. Limitations

- WebSearch is US-located and returns links plus a summary, not a rendered Google SERP.
  - Not observed: PAA, local pack, AI Overview, ads, featured snippets, exact positions.
  - Greek SERPs (queries 4, 5, 6, 7, 8, 11, 13) are approximations. Check them in google.gr incognito with gl=gr&hl=el.
- No search volume, GSC or keyword-difficulty data. "Realistic" calls are judgement based on SERP composition and the site's low authority.
- Page sample: the hub pages in both locales plus 5 food pages (Orange, Tomato, Broccoli EN; Orange, Tomato EL; Apples and Avocado EL titles via curl), 1 recipe (EN only), and 1 nutrient listing.
- Nutritionist profile pages could not be assessed because none are public.
- Greek recipe pages and /el/eat-well were not fetched individually.
- Regulatory feasibility of topic facets on the directory is flagged, not assessed.

A PDF report can be generated with `/seo google report`.

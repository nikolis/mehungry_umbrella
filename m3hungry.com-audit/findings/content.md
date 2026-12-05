# Content Quality & On-Page SEO: m3hungry.com (2026-12-02)

## Scope and method
- Sitemap has 452 URLs: 326 /foods, 90 /browse recipe pages, 20 hub pages, 6 meal-plan, 10 nutrient-search. It lists 0 nutritionist profiles and 0 articles.
- Fetched 150 sitemap URLs as raw server HTML (about 1 request every 2–3 s; the server took about 5 s per page). Sample: 82 food pages (42 EN, 40 EL), 48 recipe pages (24 EN, 24 EL) and all 20 hub pages (welcome, for-nutritionists, eat-well, home, browse, foods, nutritionists, meal-plans, about, methodology × 2 locales). Also fetched off-sitemap: /legal, /privacy_policy, /terms, /cookies, /en/profile/2, /en/trial, /search/hashtag/vegan.
- Not sampled: the 6 meal-plan detail pages, the 10 /search/nutrient/* pages, and about 270 of the food/recipe URLs. No nutritionist profiles exist to sample.
- Tools: BeautifulSoup + trafilatura for word counts, headings, images and links; metadata_template.py on the 150 title/description pairs (site_risk **low**, templated_ratio 0.0, no shared CTA phrases).
- Source code was read to locate problems in templates.

## Scores
- Content Quality: **48/100**
- On-Page SEO: **62/100**
- Images: **80/100**
- E-E-A-T (internal model): Experience 6/20 · Expertise 9/25 · Authoritativeness 7/25 · Trust 21/30 = **43/100**
- AI citation readiness: **55/100**. Methodology and About pages, food-page sentences built around facts, and 194 PubMed links on 10 EN food pages are quotable. Most food pages carry no unique facts.

## Critical
1. **User email address in public, indexable profile titles.** `/en/profile/2` has `<title>Profile <redacted-email> | M3Hungry</title>` with `index, follow`. Source: `apps/mehungry_web/lib/mehungry_web/live/profile_live/index.ex:264` (`"Profile " <> user.email`). Every recipe page links to `/profile/:id` (24/24 EN and 24/24 EL recipe pages sampled), so these pages get crawled. This applies to every user with a profile, not only the operator. This is a GDPR/privacy problem, and the user's email becomes the SERP title. Fix: use the display name; consider `noindex` for consumer profiles.
2. **The nutritionist directory is empty and still indexed.** `/en/nutritionists` says "The directory is just opening. No profiles are public yet." The sitemap has 0 `/nutritionists/:slug` URLs. The site's central E-E-A-T asset, credentialed professionals, is missing from the open web. The About page sends readers to it ("talk to … a registered dietitian … you can find one here"), and every food page links to it (82/82). Fix: onboard and publish the first profiles, with registration number and body, qualifications, photo and articles. Until then, `noindex` the empty directory or reframe it as a waitlist page.

## High
3. **Food pages are templated and mostly empty.** Median extracted unique text is about 143 words (range 114–586). 31/42 EN food pages show "No research findings mined for this species yet." 35/42 show "No recipes use this food yet." (EL: 31/40 and 33/40). Only 10/42 EN pages have PubMed links. The rest repeat one sentence template ("Per 100 g, X has … (USDA FoodData Central)") over a USDA table that also appears on many large databases. Examples: `/en/foods/Brussels-sprouts`, `/en/foods/Dove`. The catalogue also includes off-audience species (Dove, Bear-black, Caribou, Canada-Goose, Beer-salami). Fix: `noindex` species that have neither findings nor recipes, or drop them from the sitemap, until they gain unique content. Add a short reviewed note per food, such as a Greek/Mediterranean usage, a season (seasonality data exists) or a practical portion.
4. **No reviewer or credentialed author on YMYL content.** Recipe author is shown as "Recipe by nikolisgal". The JSON-LD Person is "nikolisgal". The About page says plainly: "I am not a dietitian, nutritionist or doctor, and there is no clinical team." AI use is disclosed, but no page carries "reviewed by [RD]". Fix: once a nutritionist joins, add a "Reviewed by" line with credential and date on food and methodology pages, and use real author names on recipes.
5. **Recipe data accuracy feeds the nutrition claims.** `/en/browse/244` lists "1 gram Sugar, NFS". The method uses a teaspoon of sugar in the pan plus sugar whisked with 200 g of oil. Baking soda is in the method but not the ingredients. There is also an artefact: "5 medium ( \" dia)". The page still shows EU nutrient claims ("High in Vitamin B1 48%"). This is a factual-accuracy flag under the QRG. Fix: validate the ingredient list against the method for AI or imported recipes, and suppress claims when the ingredient list is implausible.
6. **Greek pages are partly untranslated.** Of 74 EL pages sampled, 21 have an H1 with no Greek: 15 food pages (e.g. `/el/foods/Dove`, "Canada Goose", "Duck, White Pekin") and 4 recipes ("Vegan apple pie", "20-Minute Chicken Creole"). `/el/meal-plans` is entirely English: title "Weekly Meal Plans | M3Hungry", 24% Greek characters. `/el/home` has the title "Browse Recipes | M3Hungry". The EL recipe `/el/browse/244` has English steps and a mixed-language description ("Vegan apple pie a traditional greek dish — 8 μερίδες…"). Fix: translate the meal-plans/home templates and recipe steps, or fall back to `noindex` when a translation is missing.
7. **Recipe pages are dead ends for internal links.** Of 48 recipe pages, 0 link to any /foods page and 0 link to other recipes. Each links to unlocalized `/profile/:id` and `/search/hashtag/*` (24/24). Hashtag pages are `noindex, nofollow`, while the code comment says `noindex,follow`, so those links pass nothing. Food → recipe links exist only where a recipe uses the food (7/42). Fix: link each ingredient to its /foods species page, add a "related recipes" block, localize profile and hashtag links, and switch hashtag pages to `noindex, follow`.

## Medium
8. **Duplicate or default metadata.**
   - "Browse Recipes | M3Hungry" is used on `/en/browse`, `/en/home` and `/el/home`.
   - Two EN recipes are both "Scrambled Eggs — Instructions and Nutrition Facts" (`/en/browse/222`, `/en/browse/247`).
   - `/legal`, `/privacy_policy`, `/terms` and `/cookies` all use the site default title "M3Hungry — Discover & Analyze Recipes" and the default description. So do `/en/trial` and `/en/profile/2`.
   - The legal pages are not locale-prefixed and are English only, linked from the EL pages.
9. **Title and description length.**
   - EL food titles: 38/40 are over 60 characters (median 67, max 92).
   - EN recipe titles: 17/24 are over 60. The " — Instructions and Nutrition Facts | M3Hungry" suffix uses about 45 characters.
   - EN recipe descriptions: 12/24 are over 160 (max 205). They are cut mid-word by `String.slice(desc, 0, 140)` in `recipe_seo.ex:59`, for example "It comes out wonderf — 8 servings…".
   - EL hub descriptions: 4/10 are over 160 (/el/eat-well is 221).
   - Fix: trim at a word boundary, shorten the suffix to "| M3Hungry", and drop the kcal figure from EL food titles or shorten them.
10. **Marketing pages: headings carry no keywords and there is no `<main>`.** On `/en/for-nutritionists` (the Ads landing page) the title is "M3Hungry — Grow Your Nutrition Practice" and the H1 is "Grow your practice. Keep it yours." The words "software", "dietitian" and "practice management" never appear in a heading. `/en/welcome` and `/en/eat-well` use narrative H2s ("You decide to eat better.", "So you search."). None of the 3 has a `<main>` landmark. Fix: put "nutritionist / dietitian practice software" in the title and H1 for the UK/IE audience, make the H2s describe each feature, and wrap the body in `<main>`.
11. **Hidden LiveView error copy is extracted as page text.** trafilatura picks up "We can't find the internet … Something went wrong!" as the opening text of `/legal`, `/terms` and `/cookies` (flash markup in `core_components.ex:678`). It can leak into snippets and AI summaries. Fix: render it only on disconnect, or mark it `hidden`/`aria-hidden`.
12. **Meal-plan naming quality.** `/en/meal-plans` shows "protein heavy week week · 26 Oct – 1 Nov" and "High protein week week" (doubled word, lowercase). The author is shown as the username "nikolisgal" or "m3hungry ai".

## Low
13. Consumer feed `/en/home` (Recipe Feed) is indexed and mixes Greek and English recipes on the EN locale. It overlaps /browse. Consider `noindex` or a canonical to /browse.
14. Contact is a personal gmail address. A domain email (e.g. hello@m3hungry.com) would be a stronger trust signal.
15. `/en/about` "Last updated" renders correctly (2026-11-30). Food and recipe pages show no visible updated or reviewed date.

## Images (measured)
- 243 `<img>` across the 150 pages; 0 missing or empty alt.
- Alt text is the food or recipe name. It is adequate but literal, and some alts carry stray whitespace or emoji ("KEFIR ENERGY BOWL 💪🏋🏼").
- 8/42 EN food pages have no image.
- Marketing pages have no photography apart from the Play badge. Their visuals are inline HTML/SVG mockups.
- Wikimedia photo credits with licence are shown on food pages ("Photo: Eric Hunt CC BY 2.5 via Wikimedia Commons").

## What works well
- Strong transparency pages:
  - `/en/about` names the operator, states plainly that he is not a clinician, discloses AI use and says nutritionist registrations are not verified.
  - It has a medical disclaimer and a corrections process.
  - `/en/methodology` sets out the sources: USDA FDC datasets, EU 1169/2011 claim thresholds, the PubMed mining and verdict rules, and the limits.
  - `/legal` gives the sole-trader identity and address.
  - Privacy, terms and cookies pages are recent (Dec 2026).
- One H1 on every sampled page (150/150). Canonicals self-reference on all pages, with no mismatches. All sitemap pages are `index, follow`.
- Food-page sentences built around facts, and PMID-linked research findings where they exist (194 PubMed links across 10 EN pages). Nutrient claims are tied to EU regulation and labelled per serving.
- Food pages link to the nutritionist CTA (82/82) and to recipes where they exist.
- No templated metadata pattern (metadata_template.py: site_risk low, 0/150).
- Greek translation of hub/marketing pages is complete (93% median Greek characters on EL hub pages).

## Measured vs inferred
- **Measured:** every count, title, description, H1, alt, link and empty-state figure above, from the 150 fetched pages plus 7 extra pages. The profile email leak, the slice truncation and the flash text were also confirmed in source.
- **Inferred:**
  - Food-page empty-state ratios (about 75–85%) and EL heading-translation gaps are extrapolated to the unsampled ~270 food/recipe URLs.
  - The ranking impact of thin species pages is a QRG/helpful-content judgement.
  - The off-audience species (game meats, US regional items) are judged irrelevant to a Greek/UK diet-watcher audience.
  - Meal-plan detail and nutrient-search pages were not assessed.

## Structured findings (Content Quality category)
```json
[
 {"id":"CQ-1","severity":"critical","title":"User email in indexable profile <title>","evidence":"/en/profile/2 title 'Profile <redacted-email> | M3Hungry'; profile_live/index.ex:264"},
 {"id":"CQ-2","severity":"critical","title":"Nutritionist directory empty but indexed; 0 profiles in sitemap","evidence":"/en/nutritionists 'No profiles are public yet.'"},
 {"id":"CQ-3","severity":"high","title":"Thin templated food pages","evidence":"median 143 words; 31/42 no findings; 35/42 no recipes"},
 {"id":"CQ-4","severity":"high","title":"No credentialed author/reviewer on YMYL content","evidence":"'Recipe by nikolisgal'; About: 'not a dietitian'"},
 {"id":"CQ-5","severity":"high","title":"Recipe ingredient errors feed nutrient claims","evidence":"/en/browse/244 '1 gram Sugar'; baking soda missing"},
 {"id":"CQ-6","severity":"high","title":"EL pages untranslated","evidence":"21/74 EL H1 no Greek; /el/meal-plans fully English"},
 {"id":"CQ-7","severity":"high","title":"Recipe pages have no links to foods/recipes; unlocalized profile/hashtag links; hashtag nofollow","evidence":"0/48 recipe->food links"},
 {"id":"CQ-8","severity":"medium","title":"Duplicate/default titles and descriptions","evidence":"Browse Recipes x3; legal pages default title"},
 {"id":"CQ-9","severity":"medium","title":"Over-length titles/descriptions, mid-word truncation","evidence":"38/40 EL food titles >60; recipe_seo.ex:59"},
 {"id":"CQ-10","severity":"medium","title":"Marketing headings without keywords; no <main>","evidence":"/en/for-nutritionists H1"},
 {"id":"CQ-11","severity":"medium","title":"LiveView error flash extracted as content","evidence":"/legal text starts 'We can't find the internet'"},
 {"id":"CQ-12","severity":"medium","title":"Meal plan naming 'week week'","evidence":"/en/meal-plans"}
]
```

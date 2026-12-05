# Action plan: www.m3hungry.com

From the 2026-12-02 audit (health score 66/100). Each item gives the reason it matters, what it depends on, how to tell it failed, and what to watch.

## How the pieces fit

Three things are true at once:

1. Crawling, indexing, hreflang and rendering already work. More technical polish will not move traffic much.
2. The pages Google and people land on contain errors and gaps: wrong numbers, English names on Greek pages, empty sections.
3. The destination the whole site funnels to, a nutritionist, does not exist yet on the public site.

So the order is: stop the leak, make the existing pages correct, make the winnable Greek pages rankable, then speed and markup. Nutritionist-search visibility waits on real profiles and cannot be engineered around.

## Critical: now

### 1. Remove emails from profile page titles
- **Why:** any visitor can read a user's email at `/en/profile/:id`; IDs are sequential.
- **Do:** use the display name in `profile_live/index.ex:264`; set consumer profiles to `noindex`.
- **Depends on:** nothing.
- **Failed if:** `curl -s https://www.m3hungry.com/en/profile/1 | grep -c '@'` in the title is non-zero after deploy.
- **Watch:** none needed; one-off check.

## High: this week

### 2. Fix wrong nutrient and ingredient data
- **Why:** on a health site, one visibly wrong number discredits every other number, and the methodology page promises none are double-counted.
- **Do:**
  - De-duplicate nutrient rows; assert sugars ≤ carbohydrate and fibre ≤ carbohydrate across all food pages (Apples: 26.6 g sugars vs 15.7 g carbohydrate).
  - Remove group totals that add mg and µg ("Vitamins 111.4 mg").
  - Flag recipes whose diet tag conflicts with an ingredient (Fasolada `/en/browse/219`: vegetarian with anchovies and pepper steak); hide nutrient-claim badges on flagged recipes until reviewed.
  - Check recipe 244 and the other imported recipes for ingredient lists that disagree with the method.
- **Depends on:** nothing. Blocks items 5, 6 and 12, which would amplify the wrong numbers.
- **Failed if:** a sweep script still finds a food where sugars > carbohydrate, or a vegetarian-tagged recipe with a meat or fish ingredient.
- **Watch:** count of flagged recipes and foods, trending to zero.

### 3. Give the Greek food pages their Greek names
- **Why:** 63 of 164 `/el/foods` pages have the English name in title and H1. A page cannot rank for "πορτοκάλι" without the word. Greek food-calorie results are thin, so this is the most winnable search class the site has.
- **Do:** translate the 63 species names (staples first: orange, lemon, tomato, mandarin, peach, pear, cherry, melon, watermelon, chickpeas, egg), the variant labels and the summary sentence. Fix `/el/meal-plans` and `/el/home` titles. Localise the breadcrumb ("Foods").
- **Depends on:** item 2 for the numbers shown.
- **Failed if:** any `/el/foods/*` title has no Greek characters before the colon.
- **Watch:** Search Console impressions for `/el/foods/` filtered to Greece, four weeks after deploy.

### 4. Stop presenting the empty directory as a destination
- **Why:** every food page and the About page send people to a page that says "No profiles are public yet". Consumer nutritionist searches are won by populated directories and are out of reach until profiles exist.
- **Do:**
  - Recruit and publish 5–10 founding Greek profiles with registration number, professional body, qualifications and photo. This is the real fix and it is not a code change.
  - Until then: word the food-page and About links as "join the waitlist"; show a sample profile on `/for-nutritionists` instead of linking to the empty directory.
  - When profiles go live: ProfilePage + Person markup (template in `findings/schema.md`); confirm they appear in the sitemap.
- **Depends on:** nothing technical.
- **Failed if:** the sitemap still lists 0 `/nutritionists/:slug` URLs.
- **Watch:** number of public profiles; waitlist signups from food pages.

### 5. Deal with thin food pages
- **Why:** about three quarters of food pages show two empty sections and around 143 words of unique text. A large share of low-value pages weighs on how the whole section is assessed.
- **Do:**
  - Hide the "No research findings" and "No recipes use this food yet" sections when empty.
  - Add a computed answer block to every food page: calories per common portion and per 100 g, top nutrients against EU reference intake, scientific name, link to the USDA record, visible "data updated" date. Amounts only, no health claims.
  - Render the nutrient grid as a real `<table>`.
  - Mine research for the foods that already get impressions first.
  - Add the missing staples (lentils, spinach, potato, olive, onion, yoghurt, feta, rice, salmon, walnut, honey, milk, strawberries); `noindex` or merge novelty entries (polar bear, caribou, dove, "Meals", "snacks", "Chocoloate").
- **Depends on:** item 2. Needs Search Console access to pick which foods to mine first.
- **Failed if:** median unique text on food pages is still under about 250 words, or empty-state strings still appear in the HTML.
- **Watch:** indexed-page count for `/foods/` in Search Console; share of food pages with at least one impression.

### 6. Make the Ads landing page say what it is and earn trust
- **Why:** UK and Irish dietitians are being paid for to land on `/en/for-nutritionists`. The page never says "software" or "dietitian" in a heading, shows no product, and says nothing about client data. Trust was the lowest persona score (7/25).
- **Do:** title and H1 with "practice software for dietitians and nutritionists"; real screenshots or a short video; a "Your data" section (EU hosting, encryption, export, ownership); factual feature subheads; SoftwareApplication + Offer markup. On mobile, slim the cookie banner so the price line is visible. Greek page: add "λογισμικό" to title, H1 and description.
- **Depends on:** nothing.
- **Failed if:** the Ads registration rate does not move within the test budget.
- **Watch:** landing-page registration rate from the current Ads test.

### 7. Speed up browse and recipe pages
- **Why:** these are the slowest pages (mobile LCP 6.0s and 7.9s in the lab) and the server is slow on every request (1.0–2.9s to first byte).
- **Do:** profile the mount queries of the browse and recipe LiveViews; make the first recipe cards eager with high fetch priority; make Supabase image responses cacheable and add `preconnect`.
- **Depends on:** nothing.
- **Failed if:** lab mobile LCP on `/en/browse` stays above 2.5s.
- **Watch:** time to first byte on `/en/browse` via `curl -w '%{time_starttransfer}'`.

## Medium: this month

### 8. Internal links from recipes
- **Why:** 0 of 48 sampled recipes link to a food page or another recipe, so the two content sections do not support each other.
- **Do:** link each ingredient to its food page; add related recipes; hashtag pages to `noindex, follow`; crawlable pagination on `/browse` (35 of 45 recipes are reachable only through the sitemap).
- **Failed if:** a recipe page's HTML contains no `/foods/` link.
- **Watch:** "Internal links" count for `/foods/` pages in Search Console.

### 9. Cacheable public pages
- **Why:** every public page is `private` with a session cookie, so nothing is cached and slow responses (up to 10s on search) reach crawlers directly.
- **Do:** a public pipeline without the session cookie for anonymous GETs, with `s-maxage` and `stale-while-revalidate`; move consent state client-side or vary on it.
- **Depends on:** care with CSRF tokens and LiveView mounts; test logged-in flows.
- **Failed if:** `curl -I` on `/en/foods` still shows `private` or a `set-cookie`.
- **Watch:** crawl stats (average response time) in Search Console.

### 10. Cut JavaScript and third-party weight
- **Do:** split the 481 KB bundle (Vega-Lite, jQuery/Select2, authenticated-only hooks behind dynamic imports); lazy-load Turnstile on `/nutritionists`; load `gtag.js` only after consent.
- **Failed if:** public-page JS transfer is still above about 150 KB brotli.
- **Watch:** lab TBT on `/en/welcome` (672ms now).

### 11. Metadata and recipe markup clean-up
- **Do:** word-boundary description cut and hashtag strip (`recipe_seo.ex:59`); shorter title suffix; unique titles for `/home`, `/trial`, legal pages; fix "week week"; trim names; add `recipeCuisine` and `recipeCategory` from the cuisine column and meal roles; run the recipe-time backfill; use the species photo as the food page social image.
- **Failed if:** Search Console's Recipe report shows new warnings, or duplicate titles remain in a crawl.

### 12. Greek pages the site can win
- **Do:** publish the seasonality data already held: a 12-month "Εποχή στην Ελλάδα" strip on each food page and monthly "φρούτα εποχής" pages; a factual, dated comparison page against Athlisis.
- **Depends on:** items 2 and 3.
- **Failed if:** no impressions for the target queries eight weeks after publishing.
- **Watch:** Search Console queries containing "εποχής", "θερμίδες", "λογισμικό διατροφολόγου".

### 13. URL hygiene
- **Do:** 301 unprefixed, trailing-slash and wrong-case URLs and `/home/:id`; `noindex` `/login`, `/register`, `/en/search`, `/en/feedback`; add `/trial` to the sitemap; branded 404 page; fix `lastmod` on static and nutrient URLs.

## Low: backlog

- Mobile menu button on inner pages; 44 px tap targets; full-opacity story text on `/welcome` by default.
- CSP in report-only, Permissions-Policy, `security.txt`.
- One operator name and brand casing across site and Play listing; a role email on the domain; add Instagram, Pinterest and the Play listing to `sameAs`.
- Scope MobileApplication markup to `/trial` and `/welcome`; remove or localise SearchAction.
- Listings on Capterra, G2 and GetApp for the English software market.
- `llms.txt`, Markdown negotiation, WebMCP: skip for now.

## Ongoing

- Connect Search Console and GA4 to the audit tool so the next run has indexation, queries and field Core Web Vitals. This audit had none.
- Capture a drift baseline (`/seo drift baseline https://www.m3hungry.com`) before starting the fixes, so regressions show up.
- Use Search Console's Links report for a backlink baseline.

## Needs your decision

Directory filters by a nutritionist's declared specialty (for example diabetes) are what competing directories rank with. That is close to the standing decision to keep condition-specific pages off the public site, so it is listed here and not planned.

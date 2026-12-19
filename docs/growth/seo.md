# SEO Guide for M3Hungry

This document explains what SEO is, why it matters, and exactly how it works in this codebase — so you can understand, extend, and monitor it without needing prior SEO experience.

> 🚫 **NOTICE (2026-10-19): condition pages (`/conditions/:id`) are no longer part of the
> project.** Targeting dietary advice at named medical conditions turns the product into a
> **regulated medical device** (EU MDR / SaMD), which we **cannot support for now**. All
> condition-page SEO work and any "condition query" growth opportunity are **off the roadmap** —
> see the full notice under [Condition pages](#condition-pages-conditionsid). Historical
> condition content in this doc is retained for record only.

---

## What is SEO and why does it matter?

**SEO (Search Engine Optimization)** is the practice of making your website appear in search engine results when people search for relevant terms.

When someone types "vegan pasta recipes" into Google, Google runs a program called **Googlebot** that has already visited your site and built an index of your pages. The quality and quantity of information you provide to that crawler determines:

1. **Whether your pages get indexed at all** — can Google even find them?
2. **How they appear in results** — the title, description snippet, and rich features (like star ratings or cooking times)
3. **How high they rank** — relevance, content quality, and technical correctness

For M3Hungry, the highest-value SEO opportunity is individual recipe pages and hashtag category pages — someone searching "chicken tikka masala recipe calories" could land directly on that recipe page.

---

## How search engines work (the basics)

### 1. Crawling

Googlebot is a program that browses the web like a user, but automatically. It:
- Starts from known URLs (your sitemap, links from other sites)
- Follows `<a href="...">` links it finds on pages
- Visits each URL, downloads the HTML, and processes it
- Respects `robots.txt` — a file that tells it what not to visit

### 2. Indexing

After crawling, Google stores your page's content in its index — a massive database. For a page to appear in search results, it **must** be in the index.

Pages are **not indexed** if:
- They have `<meta name="robots" content="noindex">` — you explicitly told Google not to
- They returned an error (404, 500)
- The content was thin or duplicate
- The site blocked crawling in `robots.txt`

### 3. Ranking

When someone searches, Google picks the best pages from its index. Ranking factors include:
- **Relevance**: does your page's title, description, and content match the query?
- **Authority**: do other reputable sites link to yours?
- **Technical quality**: fast load time, mobile-friendly, valid HTML
- **Rich content**: structured data (JSON-LD) that Google can interpret

---

## What we implemented

### 1. `robots.txt` — telling crawlers what to visit

**File**: `apps/mehungry_web/lib/mehungry_web/controllers/robots_controller.ex` (route `GET /robots.txt`)

```
User-agent: *
Disallow: /profile
Disallow: /basket
Disallow: /calendar
...
Disallow: /*/calendar      # locale-prefixed private pages (/en/calendar, /el/calendar)
...
Sitemap: https://www.m3hungry.com/sitemap.xml

# What M3Hungry is and does, as plain text for AI assistants:
# https://www.m3hungry.com/llms.txt
```

The last two lines are a comment: no robots.txt directive exists for `llms.txt`.

> **2026-11-30 — served from code, not `priv/static`.** It used to be the static file
> `apps/mehungry_web/priv/static/robots.txt`, but `priv/static/` is gitignored (it's the
> digest output), so the file never reached a clean build and **production answered
> `/robots.txt` with a 404** — no `Sitemap:` hint and no `Disallow` rules at all. It's now a
> controller (`robots.txt` was dropped from `MehungryWeb.static_paths/0` so a stray local
> file can't shadow it). It also disallows the **locale-prefixed** private pages
> (`/*/profile`, `/*/basket`, `/*/calendar`, `/*/create_recipe`, `/*/upgrade`), which the
> old unprefixed-only rules missed. Public surfaces (`/foods`, `/browse`, `/search`,
> `/meal-plans`, `/nutritionists`, `/welcome`) are left open — everything not disallowed is
> crawlable, so no `Allow:` lines are needed.

**What it does**: Every crawler that visits your site first checks `/robots.txt`. The `Disallow` lines tell bots to skip those pages entirely. The `Sitemap` line tells them where to find the list of all your pages.

**Why private pages are disallowed**:
- `/profile`, `/basket`, `/calendar`, `/create_recipe` are only useful when logged in. They have no SEO value and waste Googlebot's "crawl budget" (the number of pages Google will crawl per day).
- You don't want user profile pages appearing in Google results — it's a privacy concern.

**Important**: `robots.txt` is public — anyone can read it. It's a polite instruction, not a security measure. Never put sensitive information in `robots.txt`.

---

### 2. `sitemap.xml` — a map of all your content

**File**: `apps/mehungry_web/lib/mehungry_web/controllers/sitemap_controller.ex`

**Route**: `GET /sitemap.xml`

```xml
<?xml version="1.0" encoding="UTF-8"?>
<urlset xmlns="http://www.sitemaps.org/schemas/sitemap/0.9">
  <url>
    <loc>https://www.m3hungry.com/browse/42</loc>
    <lastmod>2024-03-15</lastmod>
    <changefreq>weekly</changefreq>
    <priority>0.8</priority>
  </url>
  ...
</urlset>
```

> **2026-11-30 — food URLs match the page canonicals.** Food pages canonicalize per locale
> (`SpeciesDetailLive`: `/en/foods/<English slug>`, `/el/foods/<Greek-name slug>`), but the
> sitemap listed the English slug under `/el/` too, so ~165 of 166 Greek food `<loc>`s were
> non-canonical URLs. It now batch-loads the Greek names
> (`Food.species_translation_names/2`, first name by id — the same one
> `find_species_translation/2` now deterministically returns) and emits the Greek slug,
> percent-encoded, in both `<loc>` and the `hreflang="el"` alternates. Food entries are
> also de-duplicated by slug (distinct names like `"Cabbage"`/`"Cabbage "` used to list the
> same URL several times), and the `/welcome` landing page (where `/` redirects) is now
> listed in both locales.

**What it does**: A sitemap is a list of every URL you want indexed. Without a sitemap, Google discovers your pages only by following links — it might miss thousands of recipe pages. With a sitemap, you hand Google the complete list directly.

**How it works in code**:

The `SitemapController.index/2` function:
1. Queries all non-private recipes from the database
2. Queries the top 200 hashtags (those used on more than 1 recipe)
3. Builds an XML string with all URLs
4. Returns it with `Content-Type: application/xml`

The controller runs a live database query every time the sitemap is requested. This means it always reflects the current state — new recipes appear in the sitemap immediately.

**To submit your sitemap to Google**:
1. Go to [Google Search Console](https://search.google.com/search-console)
2. Add your property (`m3hungry.com`)
3. Go to Sitemaps → submit `https://www.m3hungry.com/sitemap.xml`

Google will then crawl it on a schedule. You can see which URLs were indexed vs. had errors.

---

### 3. Meta tags in `<head>` — what Google reads per page

**File**: `apps/mehungry_web/lib/mehungry_web/views/layout/templates/head.html.heex`

This file is rendered for every page. It contains several types of tags:

#### a) `<title>`

```html
<title>Chicken Tikka Masala — Instructions and Nutrition Facts | M3Hungry</title>
```

The title is the **most important on-page SEO element**. It appears as the blue clickable link in Google results. Rules:
- Keep it under 60 characters (longer titles get cut off)
- Include the main keyword
- Include your brand name at the end

**In this codebase**, title comes from the LiveView `page_title` assign. If it's a map (recipe page), we use `title.title`. If it's a string, we append `" | M3Hungry"` — unless the string already names the brand (the landing page's "M3Hungry — Grow Your Nutrition Practice"), in which case it is used as-is so the brand never appears twice. If nothing is set, we use the default.

**Self-guided landing (`/eat-well`)**: `MehungryWeb.SelfGuidedLive`, title `Know what's on your plate — M3Hungry`, in the sitemap (both locales, priority 0.8). Written for people managing their own diet; also the destination of the self-guided ads ([`marketing/meta_ads_self_guided.md`](marketing/meta_ads_self_guided.md)). Same content rule as `/welcome`: every figure read from the code that enforces it.

**Public pricing**: the `#pricing` section of `/for-nutritionists` (Pro, and Free for clients) and of `/eat-well` (Free and M3Hungry Plus) are the public pricing addresses. The landing footer (`LandingComponents.site_footer/1`) links "Pricing" to `/:locale/for-nutritionists#pricing`; on `/eat-well` it links to that page's own section (`pricing_path`). `/features` and `/llms.txt` link them too. `/upgrade` needs a login and is disallowed in robots.txt. No sitemap entry: a sitemap cannot carry a fragment, and both pages are already listed.

**Front door (`/welcome`)**: `LandingLive`, title `M3Hungry — Nutritionists, their clients, and you`; story + three audience cards, each linking to its own page; no pricing. **Nutritionist page (`/for-nutritionists`)**: `ForNutritionistsLive`, title `M3Hungry — Practice Software for Dietitians & Nutritionists` (since 2026-12-04, so the title and the hero eyebrow carry the words the ads bid on — "practice software", "dietitians"; the H1 stays "Grow your practice. Keep it yours."; page moved here from `/welcome` on 2026-12-01), in the sitemap (both locales, 0.9). It has a **"Your clients' data"** section (`#client-data`, between pricing and questions: whose the files are, GDPR basis, exactly which client details go to the AI for a draft, named providers, and a short "who runs M3Hungry" note) — each line restates the privacy policy or the code and must be updated with them. It also shows **two real screens of the workspace** (`#screens`, after the practice slider: the client file and the appointments calendar; `priv/static/images/landing/pro-*.webp`, force-added to git because `priv/static/` is ignored), captioned "The clients shown are fictional". After the screens comes the **feature list** (`#features`, since 2026-12-20: six groups of short lines from `MehungryWeb.ProductFacts.practice_features/1`, each heading linking to its fact on `/features`; the payments group and the Google Calendar rows follow their switches — see `docs/growth/ai_assistants.md`). To re-capture the screens: seed the fictional practice into the local dev DB with `mix run scripts/landing/seed_demo_practice.exs` (login `demo.practice@example.com`), open `/nutritionist/clients/<id>` (Overview) and `/nutritionist/appointments` (**Week** view — the day view shows 06:00–22:00 and looks empty) at ~1490 CSS px wide in the workspace's default **light** theme, crop to the main column and export 1400 px-wide WebP (`cwebp -q 82`); update the `<img>` `width`/`height` and the alt text if the picture changed. Keep test accounts out of frame (the dev DB has a `usability.client` appointment on the demo practice next week). Last recaptured 2026-12-06 after the Phase 3 "clinical paper" re-skin. The research and AI-draft screens are not shown yet: with local data they look thin (13 recipes; unfiltered findings), so they need a capture from the production catalogue. Content rules for all three landing pages — every claim read from the code that enforces it — are in the modules' moduledocs; shared blocks in `MehungryWeb.LandingComponents`.

#### b) `<meta name="description">`

```html
<meta name="description" content="Chicken Tikka Masala recipe — 4 servings, ready in 45 min. Full nutrition facts on M3Hungry." />
```

This is the text shown below the title in search results (the grey snippet). Google sometimes ignores it and picks its own text, but setting it correctly improves click-through rate.

**In this codebase**, description comes from the `page_description` assign set in each LiveView's `apply_action`. For recipe pages, it's built from the recipe's own `description` field plus cooking time and servings.

#### c) `<link rel="canonical">`

```html
<link rel="canonical" href="https://www.m3hungry.com/browse/42" />
```

This tells Google "this is the authoritative URL for this content." It prevents duplicate content issues — for example if the same page is reachable at `/browse/42` AND `/show_recipe/42`, the canonical tells Google which one to index.

#### d) `<meta name="robots">`

```html
<!-- On private pages: -->
<meta name="robots" content="noindex, nofollow" />

<!-- On public pages: -->
<meta name="robots" content="index, follow" />
```

`noindex` prevents the page from appearing in search results. `nofollow` tells Google not to follow any links on that page. This is set automatically based on the URL prefix — any URL starting with `/profile`, `/basket`, `/calendar`, `/create_recipe`, `/users/`, `/upgrade`, or `/professional/` gets `noindex, nofollow`.

#### e) Open Graph tags

```html
<meta property="og:title" content="Chicken Tikka Masala | M3Hungry" />
<meta property="og:description" content="..." />
<meta property="og:image" content="https://..." />
<meta property="og:type" content="article" />
```

Open Graph tags control how your pages appear when shared on Facebook, LinkedIn, Slack, WhatsApp, and iMessage. When someone pastes a link, these tags produce the preview card (image + title + description).

`og:type` is `"article"` for recipe pages (has an image) and `"website"` for general pages.

#### f) Twitter Card tags

```html
<meta name="twitter:card" content="summary_large_image" />
<meta name="twitter:title" content="..." />
<meta name="twitter:image" content="..." />
```

Same idea as Open Graph but specifically for Twitter/X previews.

---

### 4. JSON-LD structured data — Recipe rich results

**Where it's generated**: `MehungryWeb.RecipeSeo` (`apps/mehungry_web/lib/mehungry_web/recipe_seo.ex`) — `jsonld/1`. This is the **shared** builder: every route that renders a single recipe (`/browse/:id` via `RecipeBrowserLive.Index`, `/home/:id` + `/show_recipe/:id` via `HomeLive.Index`) calls `RecipeSeo.assign/2`, which sets `:page_title`, `:page_seo_data` (→ canonical `/browse/:id`), `:page_description`, and `:recipe_jsonld` in one call. Since 2026-11-30 `jsonld/2` takes the page locale and returns an `@graph` of the `Recipe` (with `@id`, the **locale-prefixed** canonical `url` via `MehungryWeb.SeoUrls`, `publisher` → the sitewide Organization, and `author` falling back to that Organization when the recipe has none) plus a `BreadcrumbList` (Recipes › title) — so all recipe surfaces emit the same rich meta + JSON-LD instead of each copying it. *(Previously only `/browse/:id` carried the full data; the `/home` variant set a bare title, so a crawler landing there directly saw no structured data. Now the canonical consolidates to `/browse/:id` **and** the data is present either way.)*

**Where it's rendered**: `head.html.heex` — injected when `@recipe_jsonld` assign is set

> **Regression guard**: `browser_live_test.exs` → `describe "recipe detail SEO"` asserts on the **`get/2`** (disconnected) render of `/browse/:id` *and* `/home/:id` that the Recipe JSON-LD, meta description, and the `/browse/:id` canonical are all present — this is the guard for the socket-assigns-reach-`@conn` dead-render gotcha that the whole feature depends on.

```html
<script type="application/ld+json">
{
  "@context": "https://schema.org",
  "@type": "Recipe",
  "name": "Chicken Tikka Masala",
  "url": "https://www.m3hungry.com/browse/42",
  "image": "https://...",
  "description": "...",
  "author": { "@type": "Person", "name": "Nikos" },
  "cookTime": "PT45M",
  "prepTime": "PT15M",
  "totalTime": "PT60M",
  "datePublished": "2026-03-15T10:00:00",
  "recipeYield": "4 servings",
  "recipeCuisine": "Indian",
  "recipeIngredient": [
    "2 cup Basmati Rice",
    "500 g Chicken Breast",
    "1 tbsp Garam Masala"
  ],
  "keywords": "curry, indian, dinner",
  "nutrition": {
    "@type": "NutritionInformation",
    "servingSize": "1 serving",
    "calories": "620 kcal",
    "proteinContent": "38.0 g",
    "fatContent": "22.0 g",
    "carbohydrateContent": "70.0 g"
  },
  "recipeInstructions": [
    { "@type": "HowToStep", "name": "Marinate", "text": "Marinate the chicken overnight..." },
    { "@type": "HowToStep", "name": "Cook", "text": "Cook on medium heat for 20 minutes..." }
  ]
}
</script>
```

**Which fields are emitted, and where the data comes from** (all built in `RecipeSeo.jsonld/1` and its `jsonld_*` helpers):

| JSON-LD field | Source | Notes |
|---|---|---|
| `name` | `recipe.title` | |
| `url` | `/browse/:id` | |
| `image` | `recipe.image_url` | omitted if absent **or non-absolute** — guarded by `RecipeSeo.absolute_image/1` (see the absolute-URL rule below) |
| `description` | `recipe.description` | falls back to title |
| `author` | `recipe.author`, else `recipe.user.name` | `jsonld_author/1`; omitted if both blank |
| `cookTime` / `prepTime` | `cooking_time_lower_limit` / `preperation_time_lower_limit` | ISO-8601 `PTnM` |
| `recipeYield` | `recipe.servings` | |
| `recipeCuisine` | `recipe.cousine` | **note the misspelled schema column** |
| `recipeIngredient` | `recipe.recipe_ingredients` | `jsonld_ingredient_line/1` → `"<qty> <unit> <name>"` using `RecipeIngredient.unit_label/1` + `Utils.remove_parenthesis/1`; whole-number floats print without `.0` |
| `keywords` | `recipe.recipe_hashtags` → `hashtag.title` | comma-joined; **requires the `[recipe_hashtags: :hashtag]` preload in `Food.Recipes.get_recipe!/1`** |
| `totalTime` | `preperation_time_lower_limit` + `cooking_time_lower_limit` | `total_time_minutes/1`; omitted when both are 0 |
| `datePublished` | `recipe.inserted_at` | ISO-8601; helps freshness |
| `nutrition` | `recipe.nutrients` → `NutrientUtils.macro_summary/1` | `jsonld_nutrition/1`; `NutritionInformation` **per serving** (whole-recipe totals ÷ `servings`): `calories` + protein/fat/saturatedFat/carbohydrate/sugar/fiber/sodium. Reuses the same `macro_summary/1` the calendar/share cards use (parity rule). Omitted when there's no energy value — we never publish fabricated numbers |
| `recipeInstructions[].text` | `step.description` (or `title`) | |
| `recipeInstructions[].name` | `step.title`, else `"Step N"` | **always present now** — falls back to the 1-based position so Google never reports a missing step `name` |

**Recipes with no ingredients are `noindex` and excluded from the sitemap** (`RecipeSeo.without_ingredients?/1` sets the `:noindex` assign; `SitemapController` excludes `Recipes.recipe_ids_without_ingredients_query/0`). Such a page has no ingredient list and no `recipeIngredient`, which Google requires for Recipe rich results. The 2026-11-30 audit found five: AI-bot recipes from Aug 2026 (85, 118, 140, 193, 194) saved without ingredient rows but with stored nutrients. No source data remained to restore them, so they were made private. Re-adding ingredients in the editor makes a recipe indexable again.

**Google Search Console "Enhance item appearance" warnings** — these are the non-critical warnings ("Βελτίωση εμφάνισης στοιχείων" in the Greek console) that recipes are *valid* but could be enriched. The table above closes: `author`, `recipeIngredient`, `recipeCuisine`, `keywords`, `totalTime`, `datePublished`, **`nutrition`** (added 2026-10-19 — the app's whole reason to exist, so the biggest win), and per-step `name`. The following warnings are **deliberately left open** because the data doesn't exist and faking it violates Google's policy or misrepresents the page:

- **`aggregateRating`** — there is no recipe rating/review feature yet (`MealPlanRating` is the nutritionist meal-plan feature, unrelated). Never emit fabricated or constant ratings — it risks a manual action. Add this only once real user ratings are collected and *displayed on the page*.
- **`video`** and per-step **`image`/`video`** — no recipe video content exists (`Step` is an embedded schema with only `title`/`description`/`index` — no image field).
- **`recipeCategory`** — no dedicated meal-type field on the recipe; would have to be derived (e.g. from hashtags) and is low value, so it's skipped for now.

**What it does**: JSON-LD is a machine-readable description of your page's content using a standard vocabulary ([schema.org](https://schema.org)). Google uses it to show **rich results** — enhanced search listings that look like this:

```
Chicken Tikka Masala — M3Hungry
★★★★☆  45 min  |  4 servings
Marinate the chicken overnight, then cook on medium heat...
```

These rich results get far higher click-through rates than plain blue links.

**Format notes**:
- `PT45M` means "45 minutes" in ISO 8601 duration format (P = period, T = time, M = minutes)
- All fields are optional — Google will show rich results as long as at minimum `name`, `image`, and at least one instruction are present

**To test your JSON-LD**: Use Google's [Rich Results Test](https://search.google.com/test/rich-results) — paste a recipe URL and it will show you what Google sees and whether the structured data is valid.

**Six invariants for recipe pages (regression-guarded in `browser_live_test.exs` → `describe "recipe detail SEO"`):**

1. **A recipe image must be an absolute `http(s)` URL.** `recipes.image_url` is meant to hold the full public URL (the upload flow stores `%{public_url: url}` directly). A half-failed upload can leave a raw object key / tmp path (e.g. `recipe_images/tmp/<uuid>.jpg`) with no scheme or host — which, emitted verbatim, resolves against the page path and **404s** (broken hero image + dead social preview). Every emission point is therefore guarded by `MehungryWeb.RecipeSeo.absolute_image/1`: the hero `<img>` (`recipe_details_component.ex`), the JSON-LD `image`, and the OG/Twitter image (a central guard in `head.html.heex` drops any non-`http` `og_image` so the **default OG card** renders instead). The one-time data migration `*_null_malformed_recipe_image_urls` nulled existing malformed rows.
2. **A missing recipe returns 404, never a 302 to `/home`.** `Food.get_recipe!/2` returns `nil` (it does not raise) for a missing id. The `:show_recipe` / `:show` actions in `recipe_browser_live/index.ex` therefore `raise Ecto.NoResultsError` on nil (→ 404 via `Plug.Exception` on the disconnected render). Redirecting a dead URL to the homepage is a **soft-404** that wastes crawl budget and can suppress the whole `/browse/:id` pattern.
3. **The recipe title is the page's only `<h1>`.** A recipe is a modal over its host page (browse list, home feed), and both used to carry an `<h1>` ("Recipes worth saving" + the recipe title). On a recipe URL (`live_action == :show_recipe`) the host heading is now rendered as a `<p>` with the same classes (`<.dynamic_tag>` in `recipe_browser_live/index.html.heex` and `home_live/index.html.heex`); on the list itself it stays the `<h1>`.
4. **The recipe is visible in the server HTML, with no JavaScript.** `RecipeComponents.recipe_modal` starts `hidden` and is revealed by a `phx-mounted` JS command, which only runs once the LiveView socket connects. A client without a live socket — Googlebot (no WebSocket), screenshot/audit tools, a slow phone before connect — therefore saw only the host header above an empty list. When the recipe URL is the **landing page** the hosts pass `static` (`@recipe_landing`, set in `mount/3` from `live_action`, identical on the dead and the connected mount so nothing flickers), and the modal is rendered already open. A recipe opened from the list is not a landing, so it keeps its entrance animation. Rule: **content a crawler must see may never depend on a `phx-mounted` reveal.**
5. **The schema `author` is the person in the visible byline.** `RecipeSeo.jsonld_author/2`: an imported recipe's credited `author` first, else the owner as a `Person` named by `MehungryWeb.UserDisplay.display_name/1` — the same label printed under "Recipe by" — with `url` = their profile. Most accounts have no `name` (email signups), and the old code fell back to the Organization for those, so the page said one author and the structured data another. The Organization is used only when a recipe has no owner.
6. **Ingredient names are in the language of the URL.** `RecipeDetailsComponent` resolves display names from the page locale (`Gettext.get_locale/1`, i.e. `/en/…` vs `/el/…`), across `Mehungry.Languages.Locale.data_codes/1` (`el` + legacy `Gr`). It used to prefer the viewer's profile language and then the language the recipe was *written* in, which put Greek ingredient names on the English page of every Greek-authored recipe (while the JSON-LD on the same page was English). User-written text (title, steps, hashtags) stays in its own language unless a `RecipeTranslation` exists.

---

### 5. Per-page titles and descriptions in LiveViews

**Files changed**: `apps/mehungry_web/lib/mehungry_web/live/recipe_browser_live/index.ex`

Every `apply_action` clause now sets two assigns:

```elixir
|> assign(:page_title, "\"pasta\" Recipes | M3Hungry")
|> assign(:page_description, "Search results for 'pasta' — browse recipes with USDA nutrition analysis...")
```

These flow through to `head.html.heex` via `@conn.assigns`.

**The flow**:
```
Browser requests /search/pasta
  → Phoenix router matches RecipeBrowserLive.Index
    → handle_params calls apply_action
      → apply_action assigns :page_title and :page_description to socket
        → Phoenix renders root.html.heex
          → head.html.heex reads @conn.assigns[:page_title]
            → <title> and <meta name="description"> are set
```

**To add SEO to a new page**: In that LiveView's `mount` or `handle_params`, add:
```elixir
|> assign(:page_title, "Your Page Title")
|> assign(:page_description, "A 140-character description of what this page contains.")
```

---

## Monitoring SEO

> ⚠️ **There is no longer an in-app SEO dashboard.** The old `/professional/seo`
> page (`seo_live.ex`) and the `presence.ex` referrer-capture it read from were
> **removed** together with the rest of the GA4-duplicating server-side analytics
> (the `visits` table and its dashboards — see `docs/app_status.md` and the
> *Analytics removal* memory). Don't go looking for them. SEO is now monitored
> entirely with the two tools built for it:

### 1. Google Search Console (the source of truth for organic)

This is where you see what no referrer log can tell you: **impressions, clicks,
average position, CTR, and the actual search queries** (queries are visible in
GSC even though they're stripped from the HTTP `Referer` — Google only exposes
them here).

- Add/verify the `m3hungry.com` property, then **Sitemaps → submit
  `https://www.m3hungry.com/sitemap.xml`** (see §2 above).
- Watch **Performance** for impressions/clicks per query and per page, and
  **Pages** (Index coverage) for what's indexed vs. excluded and why.
- The leading indicator worth checking weekly is **impressions on the `/foods`,
  `/conditions`, and recipe pages** — the first sign organic is starting
  (currently zero; this is the #1 compounding unlock per `docs/growth_plan.md`).
- Use the **URL Inspection** tool + **Rich Results Test** to confirm a specific
  page's indexed HTML and JSON-LD are what you expect (the dead-render gotcha in
  "How Phoenix LiveView interacts with SEO" above makes this worth doing for any
  new public LiveView).

> ✅ **We can work with Search Console programmatically — the REST API is already
> configured.** The same Google service account used for GA4
> (`GA4_SA_KEY` + `GSC_SITE_URL="sc-domain:m3hungry.com"`, see `docs/app_status.md §7`)
> is granted on the GSC property, so you don't have to click through the UI. Two
> endpoints are wired/available:
> - **Search Analytics** — `Mehungry.Report.SearchConsole.fetch/1` pulls
>   clicks/impressions/CTR/position + the `/foods` subset + top queries/pages, and
>   feeds the automated `mix report.snapshot`. Extend it for any dimension the API
>   supports (device, country, date-trend, page/query filters) — that's exactly how
>   the 2026-10-19 snapshot above was produced.
> - **URL Inspection API** (`https://searchconsole.googleapis.com/v1/urlInspection/index:inspect`,
>   same `webmasters.readonly` token from `Mehungry.Report.GoogleAuth`) returns
>   Google's per-URL **index verdict, coverage state, canonical choice, and
>   rich-result issues** — the source of the duplicate-canonical and Recipe
>   structured-data findings above. Call it ad-hoc to check any URL after a deploy +
>   recrawl without opening the console.

### 2. GA4 (organic as a traffic channel)

GA4 → **Acquisition → Traffic acquisition** breaks sessions down by channel
(Direct / Organic Search / Organic Social / Referral), so you can see organic
search as a share of total traffic. Note GA4 is **consent-gated** (it only counts
visitors who accepted the cookie banner) and is **not queryable from the
codebase** — pull it by hand from the GA4 UI. See `docs/app_status.md §5.3`.

---

## How Phoenix LiveView interacts with SEO

Phoenix LiveView is unusual from an SEO perspective because it has two rendering modes:

1. **Initial HTTP request**: When Googlebot (or a browser) first visits a page, Phoenix renders the full HTML on the server and sends it. This is called **Server-Side Rendering (SSR)**. The content is fully visible in the HTML source.

2. **Subsequent navigation**: After the page loads, the browser opens a WebSocket connection to the server. Further navigation updates happen over that WebSocket — the URL changes but no full HTML is sent. Googlebot doesn't follow WebSocket updates.

**This means**: For SEO purposes, only the initial HTTP render matters. When Googlebot visits `/browse/42`, it gets a fully rendered recipe page. When it visits `/browse` and the user clicks a recipe, Googlebot never sees that click — but it already indexed `/browse/42` separately via the sitemap.

**The `page_title` assign quirk**: Setting `assign(socket, :page_title, "...")` in LiveView changes the `<title>` tag for a new browser session, but after the WebSocket connects, subsequent `handle_params` calls that change `page_title` are **not reflected in the `<head>`** — the head was already sent. This is fine for SEO (each URL is requested fresh by Googlebot), but means the browser tab title doesn't update on client-side navigation without extra JavaScript.

**⚠️ Critical: `assign_async` content is invisible to crawlers.** Because only the disconnected HTTP render is indexed, **any content loaded via `assign_async` (or `start_async` / `handle_async`) is *not* in the HTML Googlebot sees** — on the dead render those assigns are still in their `loading` state, so the template renders loading skeletons, and the real data only arrives after the WebSocket connects (which crawlers don't do). If the substantive, rankable content of a public page is behind `assign_async`, that page effectively looks empty to Google.

The pattern to keep a page both snappy *and* indexable is to branch on `connected?/1` in `mount` — async for the live client, synchronous for the crawler — handing the template a resolved `Phoenix.LiveView.AsyncResult` so the render code is identical either way:

```elixir
defp load_data(socket, id) do
  if connected?(socket) do
    assign_async(socket, [:thing], fn -> {:ok, %{thing: expensive_load(id)}} end)
  else
    # dead render → real HTML for Googlebot
    assign(socket, :thing, Phoenix.LiveView.AsyncResult.ok(expensive_load(id)))
  end
end
```

This is exactly the fix applied to both condition pages and the species detail page (below). **Audit any new public `assign_async` LiveView the same way** — if the async assign holds rankable content or internal links, it needs the `connected?/1` split.

---

## Food pages (`/foods/:slug`)

**`/foods/:slug` is served by `SpeciesDetailLive.Index`** — a *species* page (e.g. `/foods/Agave`), resolved via `Food.get_species_by_slug/1` (species name with spaces → hyphens). It shows the nutrition of the species' connected USDA ingredients, with a `<select>` dropdown (`select_ingredient` event) to switch which ingredient's breakdown is displayed.

> ⚠️ `FoodDetailLive.Index` (a per-*ingredient* page) exists in the tree but is **not routed** — it is dead code, superseded by `SpeciesDetailLive`. Don't extend it; edit the species page.

SEO on the species page:

- **`page_title` / `page_description`**: plain strings, localized via gettext (EN/EL). Title is `seo_title/2` → `"<name> Calories per 100g (<kcal> kcal) & Macros"` — the number in the blue link, because the GSC queries are almost all `"<food> calories 100g"` (falls back to `"<name> Calories & Nutrition Facts (per 100g)"` when the default food has no kcal). The description (`seo_description/2`) carries the per-100g kcal/protein/carbs/fat.
- **Default variant = the plain raw food** (`SpeciesNutritionSummary.default_ingredient/1`, shared with the mobile API): processed forms (juice, paste, milk/beverage, butter, flour, canned, frozen, dried, "with salt", …) rank last, cooked forms (boiled, roasted, baked, …) behind uncooked ones, `raw` first, Foundation class breaks ties, then the plainest name. It leads the `<select>`. Before 2026-11-26 it was "first Foundation-class, else alphabetical", which showed e.g. Carrot → *frozen*, Kale/Brussels sprouts/Celery → *cooked, boiled, with salt*, Corn → *masa flour* — a headline number that didn't answer the query (those pages lost 5–18 positions in the week after the Nov 2026 impressions spike while raw-default Fennel/Cucumber held). **2026-11-30 audit:** prod was still on the old rule (the fix hadn't shipped) — `/en/foods/Apples` advertised apple-juice numbers (47.2 kcal) in its title/meta/JSON-LD, Tomato showed paste, "almond" showed almond milk; `paste`/`puree`/`milk`/`beverage(s)`/`butter` and the milder cooked-form tier were added then. Same day: a `whole` bonus ("Egg, whole, raw, fresh" beats "Egg, white, raw" — Egg-Chicken had shown egg white's 52 kcal) and a separated-part penalty (`yolk`/`yolks`); "white" is deliberately *not* penalised (white mushrooms/beans/rice are plain varieties).
- **No plain food curated → the number is labelled, not passed off (2026-12-01).** The ranking can only choose among the foods curated onto a species. An audit of all 170 public species found 21 whose default was not plain; the reported ones (almond → almond milk 19.3 kcal, Cherry → tart cherry juice, Boysenberries → canned in heavy syrup, Collards/Escarole/Dove → cooked) simply had **no plain food assigned**. Three changes: (1) the title, meta description and JSON-LD page name use `SpeciesNutritionSummary.headline_name/2` — the species name for a plain default, otherwise form-qualified ("almond (milk) Calories per 100g (19.3 kcal)") — and a note under the answer sentence says which food the figures are for; (2) the ranking now has two processed tiers, derived products (juice, oil, milk, flour, paste…) behind preserved whole foods (canned, frozen, dried), with `syrup`/`sweetened` penalised and `unsweetened`/`unprepared` preferred, so Boysenberries shows frozen-unsweetened and a canned fish beats its liver oil; USDA's "Alcoholic beverages, …" category word no longer counts as a processed form (Beer/Wine stay plain); (3) `/professional/usda-schema` lists "Species without a plain food" (`Food.species_without_plain_default/0`) so the curator can assign the raw entry. Known limits: the form word is English on Greek pages, and "Durian, raw or frozen" reads as frozen.
- **Nutrient table hygiene (2026-11-30 audit).** The USDA importers store `-1.0` for "no amount reported"; `NutrientCalculation.build_nutrient_list/2` now drops those rows (food pages had shown "Vitamin A -1.0 mg" and negative group sums, and recipe totals were pulled down by 1 per missing nutrient — stored `recipes.nutrients` refresh on the next save or via `Food.enqueue_nutrient_recalculation_for_all/0`). The shared nutrient accordion (`AccordionComponent`) formats amounts with `SpeciesNutritionSummary.format_amount/1` + `normalize_unit/1`, so `5400.0` no longer renders as `5.4e3` and units read `mg`/`µg`, not `milligram`.
- **Diet-watcher on-ramp.** Below the research section, `#find-nutritionist-cta` ("Watching your diet for a health reason?…") links to `/:locale/nutritionists?from=food#find-help` — the directory's nutritionist waitlist form while it has nobody to list (`docs/features/nutritionist_waitlist.md`). It sits above the nutritionist recruit CTA, which is now secondary. Deliberately condition-agnostic (YMYL).
- **Answer-first sentence** (`answer_sentence/2`, `#species-answer`) directly under the H1 in the dead render — *"Per 100 g, Carrots, raw has 41 kcal, 0.9 g protein, 9.6 g carbs and 0.2 g fat (USDA FoodData Central)."* — so the answer precedes the variant picker (on multi-variant pages the kcal used to sit ~120 words down, behind the option list).
- **No `page_seo_data` map**: the map form in `head.html.heex` hardcodes canonical as `/browse/<id>` (recipe-specific), and species have no image for an OG slot — so food pages use the plain-string `page_title` path. Canonical resolves correctly via `@conn.request_path`.
- **Canonical + hreflang are handled generically.** The app now has locale-prefixed routes (`/en/...`, `/el/...`), and `head.html.heex` emits a locale-aware canonical (`Locale.swap_path/2`) plus one `<link rel="alternate" hreflang>` per supported locale (+ `x-default`) for **any** page where `@locale` is assigned — food pages qualify via the `:browser`/`RestoreLocale` pipeline, so no per-page work is needed. *(This supersedes the old "hreflang not implemented" note.)*
- **JSON-LD** (`:structured_data`, `build_structured_data/6` → `@graph`, rendered by `head.html.heex`): a `BreadcrumbList` (Foods › name — the real rich-result win) + a `WebPage` (`@id`/`url` = the locale-prefixed canonical, `inLanguage`, `isPartOf` → the sitewide WebSite, `dateModified` from the species row) that is **`about`** a `Thing` (name, `alternateName` = scientific name, `image` when licensed). **Until 2026-11-30** the WebPage's `mainEntity` was a `MenuItem` carrying a `NutritionInformation`; a raw food is not a menu item and no rich result reads that pairing, so it was removed — schema.org has no "food with nutrition" type outside `Recipe`/`MenuItem`, and the numbers' SEO/AI-citation value comes from the crawlable visible nutrition table. We deliberately do **not** emit `schema.org/Recipe` for a food (no ingredients/instructions — Google would flag it as misleading). The `/foods` index emits a `CollectionPage` + `BreadcrumbList` (Home › Foods).
- Food pages **are** in `sitemap.xml` (publicly indexable, not in the `noindex` prefix list).

**The full breakdown is the shared hierarchical accordion.** The "Full Nutrition Breakdown — per 100g" section renders the string-keyed, nested per-100g tree (`Food.NutrientCalculation.ingredient_nutrient_tree(ingredient, 100)`) through `MehungryWeb.NutritionAccordion` — the *same* component the calendar/recipe "Nutrition Facts" uses, so the presentation is identical. Carbohydrates → Total Sugars → individual sugars (glucose/fructose) and Total Fat → saturated/mono/poly/trans → fatty acids are all present. The accordion's collapsed children are **`display:none` but in the DOM**, so every sugar/fatty-acid leaf is crawler-visible once the tree is server-rendered (see below). A short, deterministic **composition summary** `<p>` above the accordion (`build_composition_summary/2`, e.g. *"Per 100 g, … provides … g carbohydrate … almost entirely sugars, led by fructose and glucose"*) is the highest-value indexable prose, carrying the long-tail nutrient terms with one line of clutter.

**"Recipes with this food" — crawlable internal linking (highest-value addition).** Below the nutrition sections the page renders a **"Recipes with %{food}"** grid (`Food.list_sample_recipes_for_ingredients/2` — sample recipes using *any* ingredient curated onto the species), each row an `<a href="/browse/:id">`. This is the internal-linking unlock ("What to do next" #4) applied to food pages: every food page now feeds Googlebot a crawl path into the recipe cluster, and the recipe targets are independently in `sitemap.xml`. **It is crawler-visible** — see the `assign_async` audit below (the recipe links are in the dead render, not behind the WebSocket).

**`assign_async` audit:** the page's *core* content — the nutrition facts (top macros + the full accordion breakdown + composition summary) — is rendered **synchronously** in `mount` via `assign_ingredient_view/2`, so it is crawler-visible in the dead render (the main SEO asset for "food X nutrition/calories/sugar" queries was never at risk). Two **secondary** sections — **"Bioactive Compounds"** and **"Recipes with this food"** — are loaded via `assign_async` for a fast live paint, which on its own would leave them invisible to Googlebot (async assigns stay in `loading` on the dead render). Both are kept crawler-visible with the `connected?/1` split in `load_species_sidecars/2`: `assign_async([:compounds, :recipes], …)` for the live client, synchronous `AsyncResult.ok(...)` for the dead render — so the title's "… & Compounds" promise and the recipe internal links are both in the indexed HTML. *(The old "Health Conditions" and "Research" sidecars were removed with the condition-page pullout — see the 🚫 notice under "Condition pages".)*

---

## Condition pages (`/conditions/:id`)

> 🚫 **DEPRECATED / BEING REMOVED (2026-10-19) — condition pages are no longer part of the
> project.** Surfacing dietary advice targeted at named medical conditions ("foods to eat /
> avoid for ulcerative colitis", etc.) makes the product a **regulated medical device** under
> EU MDR / software-as-a-medical-device rules — a compliance burden we **cannot support for
> now**. The `/conditions/:id` pages, their SEO targeting, and any condition-query growth plan
> are therefore **off the roadmap**. Do **not** invest further in ranking them, and do not treat
> condition queries as an opportunity elsewhere in this doc (the 2026-10-19 snapshot section
> flagged them before this decision — that guidance is now void). The content below is retained
> only as historical record of what the pages did while they existed.

`ConditionDetailLive.Index` (e.g. `/en/conditions/16` = Peptic Ulcer Disease) is a high-value SEO target: it matches informational health queries like "peptic ulcer diet", "foods to avoid", "what to eat when you have ulcers". Search Console showed it *ranking* for exactly those queries but at **position ~80** (page 8) with **0 clicks** — indexed and topically relevant, but far too low to earn traffic. Diagnosis and the fixes applied:

### Fixed

1. **Async content was hidden from Googlebot.** The recommendations and food species — the entire substance of the page — were loaded via `assign_async` in `mount`, so the crawler-indexed dead render showed only loading skeletons (see the `assign_async` caveat under "How Phoenix LiveView interacts with SEO" above). `mount` now branches on `connected?/1` via `load_condition_data/2`: async for the live client, synchronous `AsyncResult.ok(...)` for the dead render, so the crawler gets the real foods and compounds. **This was the dominant cause of the position-80 ranking** — the page looked nearly empty to Google.

2. **Vocabulary alignment.** Title/description/headings spoke in scientific register; searchers don't. Changes:
   - **Title** (`seo_title/1`): `"<condition> Diet: Foods to Eat & Avoid"` — leads with "diet"/"foods to eat"/"foods to avoid" (the actual queries) instead of "— Dietary Guidance".
   - **Description** (`seo_description/1`): leads with "diet guide … foods to eat … foods to avoid", and appends the condition's `synonyms` ("Also called …") to catch synonym queries (stomach ulcer, gastric ulcer, …).
   - **Section headings**: "Foods to Be Mindful Of" → **"Foods to Avoid or Limit"**; "Encouraged Foods" → **"Foods to Eat"**.
   - **Synonyms** are now also rendered as visible body text under the `<h1>` (they were stored on `Health.Condition.synonyms` but never surfaced).

### Still open (deliberately not done here — these are content/editorial work, not code)

3. **YMYL depth + E-E-A-T is the real ranking ceiling.** Diet-for-a-medical-condition is "Your Money or Your Life" content, which Google holds to its highest quality bar and where it strongly favors authoritative sources (Mayo Clinic, Healthline). Even with #1 and #2, a compound/species data table will struggle against long-form articles because the page lacks: (a) editorial prose explaining *why* each food is recommended (the "is peanut butter good for ulcers?" intent needs a sentence, not a badge); (b) **visible citations** — the literature provenance already exists in the data model (`Literature.*`, `SpeciesCompoundRelationship` studies) and should be surfaced on the page; (c) an **author / medical reviewer** byline and a "last updated" date. This is the durable, multi-month play.

4. **Per-recommendation rationale.** Add a short "why" to each recommendation row so the page answers the question-shaped queries ("is X good for ulcers", "popcorn and ulcers") directly.

5. **Structured data.** Once real prose exists, add JSON-LD — `MedicalWebPage`, and/or `FAQPage` for the question-shaped queries. Don't add it before the content exists (Google flags structured data that doesn't match visible content).

**Re-measure after deploy + recrawl (~2–4 weeks):** expect #1 to move position materially on its own (the crawler can finally see the page); wording tweaks (#2) compound on top. #3–5 are what move it from page 8 to page 2–3.

## Meal plan pages (`/meal-plans/:slug`)

`MehungryWeb.MealPlanLive.Show` is the **SEO + sharing surface for meal planning**.
The personal calendar (`/calendar`) is private, `noindex`, Disallowed in
`robots.txt`, and WebSocket-driven — it can never rank. So instead a user
**publishes a chosen week** as an immutable public snapshot
(`Mehungry.PublishedPlans` → `published_meal_plans`) served at a crawlable
`/meal-plans/:slug`. This targets the high-volume "7-day meal plan" / "weekly
meal plan" / "μεσογειακό εβδομαδιαίο πρόγραμμα" query space with content no
recipe-blog listicle can match on nutrition accuracy.

- **`PublishedPlans.publish_week(user, week_start, opts)` is self-contained** — it
  re-derives the week from the DB (`History.list_calendar_user_meals/3` +
  `History.format_user_meals/1`), so no LiveView socket state is needed. Macro
  numbers come from the **same** `NutrientUtils.summarize_meals_nutrients/1` +
  `macro_summary/1` the calendar uses (parity rule), so the page matches the
  calendar to the gram. The snapshot (days + macros + grocery + prose) is stored
  immutably, so the public URL never churns when the author edits their calendar
  and leaks no live PII.
- **Rendered synchronously** (no `assign_async`) — the dead render Googlebot
  indexes already carries the full 7-day plan, so there is no `connected?/1` split
  to maintain (see the `assign_async` caveat above). Each recipe row is an
  `<a href="/browse/:id">` — the internal-linking unlock (§"What to do next" #4),
  35 links per plan into the recipe cluster.
- **SEO assigns**: plain-string `:page_title` (= plan title) + `:page_description`
  (the prose summary) + `:canonical_path` (`/meal-plans/:slug`, locale swapped in
  generically) + `:og_image` (reuses the generated weekly **share card** when the
  publish flow passes one). `:og_image` is a new **generic** override in
  `head.html.heex` (mirrors the existing `:canonical_path` override) so any
  plain-string page can set a custom OG image without the recipe `page_seo_data`
  map (which hardcodes a `/browse/:id` canonical).
- **JSON-LD** (`:structured_data`): a `BreadcrumbList` (Home › Meal Plans › title)
  + an `ItemList` of the plan's recipes (each `url` → the locale-prefixed `/<locale>/browse/:id`;
  every URL in the graph is locale-prefixed via `MehungryWeb.SeoUrls` since 2026-11-30 — the
  bare `/meal-plans` / `/browse` forms cost crawlers a redirect hop). There is **no
  schema.org `MealPlan` type and no meal-plan rich result** — the win is ranking +
  CTR + internal links, not a SERP card. We deliberately do **not** fabricate
  `aggregateRating` (same policy trap as recipes).
- **Sitemap + robots**: public plans are emitted in `sitemap.xml`
  (`PublishedPlans.list_public_plans/0`, localized entries) and `/meal-plans` is
  `Allow`ed in `robots.txt`. `/meal-plans` is **not** in `head.html.heex`'s
  `noindex_prefixes`.

### The `/meal-plans` index + browse tab (crawl paths into the plan pages)

Two surfaces link into the per-plan pages so Googlebot discovers them by
following links, not sitemap-only:

- **`/meal-plans` index (`MehungryWeb.MealPlanLive.Index`) — the crawl hub.** A
  public, **synchronously rendered** listing (plans loaded in `handle_params`,
  not `assign_async`) so the dead render already carries every
  `<a>`→`/meal-plans/:slug` card. It sets plain-string `:page_title` /
  `:page_description` / `:canonical_path` (`/meal-plans`) and emits
  a `CollectionPage` (since 2026-11-30 a real node, with the `BreadcrumbList`
  (Home › Meal Plans) as its `breadcrumb` and the `ItemList` of the plans as its
  `mainEntity`) (truthful nodes only — no fabricated `aggregateRating`).
  It's routed via `localized_live("/meal-plans", …)` and is the `/meal-plans`
  entry already in the sitemap. This closes the "index itself can rank for
  *weekly meal plans* **and** is an internal crawl path to every plan" gap.
- **Recipe-browser "Meal Plans" tab.** `/browse` has a third `browse_mode`
  (`:recipes` | `:blueprints` | `:meal_plans`) that shows the same
  `BlueprintComponents.meal_plan_card`s. This is a **UX convenience, not a crawl
  path** — the tab's rows are loaded lazily over the socket
  (`set_browse_mode` / `search_meal_plans`), so they are *not* in the dead
  render. That's fine: discovery is handled by the synchronous `/meal-plans`
  index + the sitemap. The cards link with a `?from=browse` (or `?from=meal_plans`)
  origin param for the detail-page breadcrumb back-link; the detail page's
  `:canonical_path` is the **bare** `/meal-plans/:slug` (no query string), so the
  `?from=` variants all canonicalize to one URL and never split indexing.

**Publish trigger + feed integration.** Publishing is wired to the calendar's
weekly share flow: when a user posts their week to the feed
(`calendar_live/index.ex` `post_week_plan`), it calls `publish_week/3` (passing
the generated share card as `:og_image_url`) and links the resulting
`WEEKLY_PLAN` feed post to the plan via `posts.published_meal_plan_id`. The feed
card (`home_live/components/post_card.html.heex`) then opens
`/meal-plans/:slug` — the full day-by-day details page — instead of the raw card
image, and the details page shows a **"Shared by &lt;name&gt;"** byline linking to
the author's `/profile/:id`. Older posts with no linked plan fall back to the
image.

**One plan + one post per `(user, week_start)`.** Re-posting a week the user has
already published **replaces** rather than duplicates: `publish_week/3` upserts
the `PublishedMealPlan` in place (keeping the same `slug`, so the public URL and
shared links stay stable while the snapshot refreshes), and
`create_weekly_plan_post/3` deletes the prior `WEEKLY_PLAN` post for that plan
before inserting the fresh one — so the feed never shows two cards for the same
dates. Publishing a *different* week makes a separate plan as expected.

**Card image + one-click "Add to my calendar".** The details page shows the
generated PNG share card (`og_image_url`) as a hero image, and the snapshot
stores each item's FK ids (recipe / ingredient / unit) so a logged-in visitor
can **re-create the whole week on their own calendar** with one button
(`use_plan` → `PublishedPlans.import_to_calendar/3`, laying day-index 0..6 onto
the Monday of the current week, non-destructively; mirrors
`MealBlueprints.import_plan_to_calendar/3`). Anonymous visitors get a log-in CTA.
Free-food slots (and any pre-FK-snapshot plans) are shown but skipped on import.

## Checklist: verifying the implementation

After deploying, confirm these work:

- [ ] `https://www.m3hungry.com/robots.txt` — opens and shows the disallow rules
- [ ] `https://www.m3hungry.com/sitemap.xml` — opens and lists recipe and food (`/foods/:slug`) URLs (hashtag pages are intentionally excluded — see 2026-11-13 fixes below)
- [ ] View source of a recipe page (`/browse/42`) — check `<title>`, `<meta name="description">`, and `<script type="application/ld+json">` are present
- [ ] View source of `/profile` — check `<meta name="robots" content="noindex, nofollow">` is present
- [ ] Google's [Rich Results Test](https://search.google.com/test/rich-results) with a recipe URL — confirms JSON-LD is valid
- [ ] Submit sitemap to [Google Search Console](https://search.google.com/search-console)

---

## Audit fixes — 2026-11-13 (full-site audit)

A multi-agent SEO audit (technical, content/E-E-A-T, schema, performance, GEO,
agent-readiness, SXO, local) surfaced a batch of code-level issues. The Critical/High
items fixed in code (verified against a running server):

- **Food-page calories were ~4.17× too high (kJ mislabeled as kcal).** `build_top_nutrients/1`
  in `species_detail_live/index.ex` keyed USDA `ingredient_nutrients` by bare name, so a
  `Map.new` collision across the 4 "Energy*" rows (kcal, kJ, 2× Atwater) let the **kJ** row
  win in the card, `<meta description>`, and `WebPage` JSON-LD — every `/foods/*` page.
  Fixed by routing through `NutrientCalculation.filter_energy_duplicates/1` (the same dedup the
  nutrition tree uses) and folding Atwater names back to the `Energy` key. **YMYL accuracy bug.**
- **Sitewide `Organization` + `WebSite` + `SearchAction` JSON-LD** added to `head.html.heex`
  (renders on every page, stable `@id`s) — the brand-entity anchor for Google's Knowledge Graph
  that was previously absent everywhere. `sameAs` is a TODO (fill with real social URLs).
- **Sitewide `MobileApplication` JSON-LD** (same `@graph`), one node per store: `@id`
  `…/#android-app` (`operatingSystem: ANDROID`, `installUrl` = the Google Play listing,
  `Mehungry.AppLinks.android_base_url/0`) and, since the iOS release (2026-12-15),
  `…/#ios-app` (`operatingSystem: IOS`, `installUrl` = the App Store listing,
  `Mehungry.AppLinks.ios_base_url/0`) — both `applicationCategory: HealthApplication`, a
  free `Offer`, publisher → the Organization. The listings are deliberately **not** in
  `sameAs` (a store page is not an identity profile). Visible links to the apps are
  catalogued in `app_links.md`.
- **Recipe meta/JSON-LD descriptions** no longer emit raw hashtag dumps: `RecipeSeo.description/1`
  detects a hashtag-line description (`hashtag_dump?/1`) and falls back to a constructed prose
  sentence; the JSON-LD `description` reuses it. Hashtags still feed `keywords`.
- **Doubled `| M3Hungry` title suffix** removed from the hashtag/search/ingredient page titles in
  `recipe_browser_live/index.ex` (the shared `head` already appends the suffix once).
- **Hashtag pages are now `noindex, follow` and dropped from the sitemap** (≈360 thin/near-dup
  URLs, ~46% of the sitemap). Tag matching is now **case-insensitive** so `/Greek` and `/greek`
  stop generating empty duplicate pages. See `docs/growth/hashtags.md`.
- **404 hygiene:** the catch-all `NutritionistHandleController` 404 (which renders through the app
  layout) now sets a `:noindex` assign so `head.html.heex` emits `noindex` **and drops the
  self-referencing canonical** — it previously told Google to index the broken URL. Unknown
  `/foods/:slug`, `/nutritionists/:slug`, and article slugs now **raise `Ecto.NoResultsError`
  (real 404)** instead of a 302 soft-redirect to the catalog.
- **Apex → www:** `MehungryWeb.Plugs.CanonicalHost` (new, wired in `endpoint.ex`) **301s the bare
  apex `m3hungry.com` → `www.m3hungry.com`** (path + query preserved). The apex now has a valid
  cert and served full duplicate content; this makes consolidation a directive, not just a
  `rel=canonical` hint. (The `/` redirect stays a 302 — it is session/auth/language-dependent, so a
  301 would be incorrectly hard-cached. Since 2026-11-30 it goes straight to the prefixed
  `/{locale}/welcome` instead of the unprefixed `/welcome` duplicate, and `/en` · `/el` no longer
  404 — they 302 to their landing; see `docs/implementation/localization.md`.)
- **Old food slugs → clean slug (2026-11-20):** `MehungryWeb.Plugs.CanonicalFoodSlug` (browser
  pipeline) **301s** punctuated legacy `/foods/:slug` URLs (`/en/foods/Duck-(domesticated)`,
  `/en/foods/Dates,-medjool`, `/en/foods/Cabbage--`) to the clean slug the shared
  `Food.species_slug/1` encoder has emitted as canonical since 2026-11-17. Those 41 indexed URLs
  carried ~9% of `/foods` impressions and were answering 200 + a `rel=canonical` hint to a
  different URL; the 301 makes the move a directive so ranking signals transfer.
- **Performance:** removed four **dead render-blocking CDN includes** loaded on every page —
  `toastui-calendar` (~222KB; its only consumer `Hooks.HiddenCalendar` is attached to zero
  templates), Font Awesome (~19KB; no `fa-` usage anywhere), `multi-select-tag`, and `select2`
  (no call sites). ~240KB+ off every page. (jQuery, selectize and flatpickr were kept here as
  "genuinely used"; that was wrong for selectize — all three CDN tags went on 2026-12-01, below.)

Still open (not code — business/content): seed real **nutritionist profiles** (the directory
`/nutritionists` is a live empty `index,follow` page and no `/nutritionists/:slug` exist); add a
demand→supply CTA from food/recipe pages to the directory; recipe `author` backfill in the bot
pipeline; the broader jQuery/select2 bundle split (needs interactive-widget QA).

---

## Audit fixes — 2026-11-30 (HSTS + structured data)

- **HSTS:** `MehungryWeb.Plugs.Hsts` (in `endpoint.ex`) sends
  `Strict-Transport-Security: max-age=31536000`, enabled only by
  `config :mehungry_web, :hsts_max_age` in `config/prod.exs`. Not `force_ssl`: TLS ends at
  Fly's proxy and the internal `/health` check is plain HTTP, which `Plug.SSL` would
  redirect. `includeSubDomains`/`preload` are deliberately off until every `*.m3hungry.com`
  host is confirmed HTTPS-only.
- **Locale-prefixed URLs in all JSON-LD** via the shared `MehungryWeb.SeoUrls.url/2`: the
  Recipe `url` (was a hardcoded bare `/browse/:id`), the meal-plan index/detail graphs, and the
  nutritionist directory `ItemList`.
- **Recipe:** `publisher` + `author` fallback to the Organization, `@id`, and a `BreadcrumbList`.
- **Food pages:** `MenuItem` + `NutritionInformation` replaced by `WebPage.about`; `/foods`
  index gains a `CollectionPage`. **Meal-plans index:** real `CollectionPage` node.
- **Nutritionist directory:** the `ItemList` is omitted when there are no public profiles
  (it was emitted with an empty `itemListElement`).
- **Organization:** gained a `description`. `sameAs` now comes from
  `config :mehungry_web, :social_profiles` (see 2026-12-01 below; the Play listing stays out of it).
- **Images (LCP):** the audit measured 12.1 s (`/en/home`) and 16.6 s (recipe page) Largest
  Contentful Paint on a simulated slow phone, caused by full-size originals (up to 3024px shown at
  378px). Cards, heroes and thumbnails now request resized WebP through Supabase's transform
  endpoint with `srcset`/`sizes` (`MehungryWeb.ImageUrls`, see
  `docs/implementation/infrastructure/object_storage.md`); the recipe and meal-plan heroes get
  `fetchpriority="high"`, thumbnails `loading="lazy"`. Re-measure with PageSpeed after deploy.
- **Off-topic "Research findings" (YMYL credibility):** food pages led with plant genetics,
  environmental chemistry and veterinary findings, and labelled background sentences "RCT".
  An AI relevance pass (`FactMining.Relevance`, see `docs/implementation/fact_mining.md`) now
  hides off-topic facts from the curated list and drops misleading study-design chips. Run
  "Classify N unclassified" on `/professional/compound-pipeline` once after deploy.
- **Trust pages (E-E-A-T / YMYL):** `/:locale/about` (who runs the site — Nikolaos Galerakis, an
  independent developer, explicitly *not* a clinician; editorial approach; `#disclaimer` medical
  disclaimer; `#corrections` error-report path) and `/:locale/methodology` (USDA FDC values per
  100 g, recipe calculation, EU 1169/2011 badge thresholds, the fact-miner + verification labels +
  AI relevance filter, recipe/image/translation sources, and each one's limits) —
  `MehungryWeb.TrustLive`, EN + EL as per-locale function components, `AboutPage`/`WebPage`
  JSON-LD with a `Person` author, in the sitemap, linked from the landing footer and from every
  food page's research section ("How we check findings"). Deliberately **no** invented reviewers
  or credentials: honesty about a solo developer + a documented, checkable method is the trust
  signal. **Keep these pages true to the code** — when a data rule changes, update the paragraph
  in `trust_live.ex`. The operator details mirror `/legal`.
- **Product facts for AI assistants (2026-12-19):** `/:locale/features` ("What M3Hungry does",
  `TrustLive` `:features`) states each capability as a question + plain answer — iOS/Android
  apps, online payments, calendar sync, booking, records, plans, progress, messages, pricing —
  with `FAQPage` + `SoftwareApplication` (`featureList`) JSON-LD; `/llms.txt` serves the same
  list. Both read
  `MehungryWeb.ProductFacts`, which leaves out any feature whose switch is off. In the sitemap
  and the footers. `/llms.txt` is linked from "Where to go next" on `/features` and named in a
  comment in `/robots.txt`. See [`ai_assistants.md`](ai_assistants.md).

---

## SEO snapshot — 2026-10-19 (GSC + URL Inspection + Lighthouse)

First deep read using the automated Search Console pull (`Mehungry.Report.SearchConsole`,
see `docs/app_status.md §7`) plus the GSC **URL Inspection API** and a **Lighthouse**
snapshot audit. Re-run roughly monthly.

### Trajectory — organic has started and is improving
28-day window vs the prior 28 days (domain property `sc-domain:m3hungry.com`):

| Metric | Prior 28d | Last 28d |
|---|---|---|
| Clicks | 7 | **13** |
| Impressions | 1,824 | 828 |
| CTR | 0.38% | **1.57%** |
| Avg position | **50.1** | **12.6** |

The impression *drop* is healthy: the prior period was mostly junk impressions stuck at
position ~50 (page 5, invisible). Clicks ~2×, CTR ~4×, and average position moved from
page 5 to page 1–2 — Google has promoted the useful pages. Desktop 608 impr / mobile 220;
mobile ranks better (pos 9.6 vs 13.7).

### Two query clusters
1. **USDA-nutrient noise** (high impressions, ~0 clicks): `"beef, ribeye, steak… calories"`,
   `"bananas, overripe, raw" "sucrose"`, `abiyuch`, `cabbage nutrition information`. These are
   `/foods` pages matching literal USDA food-description strings — they rank well (pos 6–8) but
   are not human queries. This is why **USA = 308 impressions but CTR 0.65%**.
2. **Health-condition queries — ⚠️ NOT pursued (see below).** The data showed high-intent
   queries (`best foods for ulcerative colitis`, `colitis diet`, `colitis foods to avoid list`,
   Hungarian `colitis étrend`) ranking at position 69–85, which *looked* like the biggest
   opportunity. **As of 2026-10-19 this is off the roadmap:** condition pages are being removed
   because condition-targeted dietary advice makes the app a regulated medical device (see the
   🚫 notice under "Condition pages" below). Do not invest in ranking these.

### Google's URL-Inspection verdicts
Indexing is healthy — `/en/welcome`, `/en/browse`, `/en/conditions/13`, `/en/browse/180` all
**PASS / "Submitted and indexed"**, robots ALLOWED, fetch SUCCESSFUL. Two issues:

1. **Recipe structured-data warnings — FIXED 2026-10-19.** On recipe `/en/browse/180` Google
   flagged the Recipe JSON-LD missing `nutrition`, `recipeCategory`, `aggregateRating`,
   `recipeCuisine`, `totalTime`, and per-step `name`/`image`. Closed the data-backed ones in
   `build_recipe_jsonld/1`: added `nutrition` (per-serving `NutritionInformation` from
   `recipe.nutrients`), `totalTime`, `datePublished`, and a `"Step N"` fallback so every
   `HowToStep` is named. `aggregateRating` / `video` / step-images / `recipeCategory` remain
   open **by design** (no real data — see the warnings list in §4). Re-verify with the
   [Rich Results Test](https://search.google.com/test/rich-results) after deploy + recrawl.
2. **Greek `/foods` pages lose to duplicate-canonical — FIXED 2026-11-01.** Previously
   `/en/foods/Κάρδαμο` returned **NEUTRAL — "Duplicate, Google chose different canonical than
   user"**: a single food was reachable at several self-canonicalizing URLs
   (`/foods/Beef`, `/en/foods/Beef`, `/el/foods/Beef`, `/el/foods/Βοδινό-κρέας`), each of which
   mirrored *its own requested slug* into both `rel=canonical` and the hreflang pair — so the
   pairs were non-reciprocal and Google folded the Greek URLs into the English page, splitting
   the ranking signal 4 ways. **Root cause:** `head.html.heex` derived canonical + hreflang
   from `@conn.request_path` (whatever slug was requested) instead of from a single canonical
   slug per locale. **Fix:** `SpeciesDetailLive.Index.mount/3` now computes one canonical slug
   per locale from the species itself — English `name` for `en`, the curated `el` translation
   name for `el` (falling back to the English slug when there's no translation) — and assigns
   `:canonical_path` + a new `:hreflang_paths` map (`%{"en" => "/foods/Beef", "el" =>
   "/foods/Βοδινό-κρέας"}`). `head.html.heex` reads `:hreflang_paths` (backward-compatible: a
   page that doesn't set it keeps the old `swap_path` behavior) and builds canonical + every
   hreflang alternate + `x-default` from it, so **every** variant URL now declares the **same**
   reciprocal pair and consolidates onto one URL per language. The JSON-LD `url`/breadcrumb use
   the same canonical slug. Covered by `foods_live_test.exs` ("consolidates every slug/locale
   variant onto one canonical per locale"). Re-verify with URL Inspection after recrawl.

### Lighthouse (mobile, snapshot mode)
`https://www.m3hungry.com/en/browse/180` — **SEO 100 / Best Practices 100** (titles, meta,
crawlable links, hreflang, valid structured data all pass), **Accessibility 84**. Note:
`navigation` mode returns `NO_FCP` on LiveView pages in headless Chrome — use `mode: "snapshot"`
against an already-loaded page. Accessibility failures (not direct ranking factors, but worth
fixing for page experience + real users):

- **color-contrast** — hashtag chips (`#greek`, `#cretan`, …) render white on `#fb923c`
  (`bg-primary-400`) = **2.26:1** (need 4.5:1); the **cookie-consent "Accept" button** is
  `#333` on `#101729` = **1.41:1** (appears on every page). Darken the chip background
  (`primary-500/600`) and fix the consent-button colors.
- **button-name** — the mobile search submit button (`#recipe-search-form button.absolute`) has
  no accessible name (icon-only). Add `aria-label`.
- **link-name** — the login-overlay link (`a[href="/users/log_in"]` on the recipe image) has no
  discernible text. Add `aria-label`.
- **aria-dialog-name** — `#recipe_details_modal` `role="dialog"` has no accessible name
  (`aria-labelledby` points at an element that isn't present on the dead render).
- **label-content-name-mismatch** — the modal's "Back" button has `aria-label="close"` while its
  visible text is "Back"; make the accessible name contain the visible text.

---

## What to do next

> **Shipped 2026-11-01 — `/foods` organic push (titles, micronutrients, crawlable index).**
> GSC showed the `/foods` species pages ranking (avg pos ~17, `/foods` subset 674 impr/28d)
> but earning almost no clicks even at positions 4–9, and ~140 of 161 food pages sitting at
> pos 30–60. Three changes in one pass:
>
> 1. **Title + description (CTR / head-term intent).** `SpeciesDetailLive.Index` title is now
>    `"<Food> Calories & Nutrition Facts (per 100g)"` (was `"<Food> — Nutrition, Research &
>    Compounds"`), and the meta description carries the selected ingredient's **real per-100g
>    macros** (`"Beef per 100 g: 291 kcal, 24 g protein, 19 g fat. …"`, zero/absent macros
>    dropped so no number is fabricated) — matches the "X calories / protein fat / per 100g"
>    queries and puts numbers in the snippet.
> 2. **Micronutrient sentence (new query class).** A crawlable prose line now lists the food's
>    notable minerals + vitamins with real per-100g amounts (`"Per 100 g, Onion also provides
>    0.3 mg iron, 108 mg potassium, 16 mg calcium, …"`), built from the same string-keyed
>    nutrient tree the accordion uses (`build_micronutrient_summary/2`, top 6 by a curated
>    priority, only positive values). Targets the "<food> iron/potassium/vitamin X content per
>    100g" family already showing GSC impressions (e.g. `amaranth iron content per 100g`).
> 3. **Crawlable A–Z directory on `/foods`.** The feed paginates at 20/page, so the dead render
>    only exposed ~20 of **161** food pages — the other ~140 got no link equity and ranked at
>    pos 30–60. Added a dead-render `<details>` "Browse all foods A–Z" directory
>    (`FoodsLive.Index.build_directory/1` + `Food.list_species_for_directory/0`) that links
>    every species, grouped by first letter, using the **same canonical slug per locale** as
>    the detail page (so links point at the real canonical URL). Shown only in the default
>    browse state (hidden during an active search/filter).
>
> Covered by `foods_live_test.exs`. Still open: a localized (Greek) title suffix; linking each
> **recipe's ingredients** to their `/foods/:slug` page (reverse of the existing foods→recipe
> links — a larger shared-component change); `aggregateRating` (needs a reviews feature). See
> the duplicate-canonical fix in the URL-Inspection section above (same day).

These items would have the biggest remaining impact:

1. ~~**Create a default OG image** at `/images/og-default.png` (1200×630px).~~
   **Done** — a brand-lockup card (parchment ground, logo mark, "m3hungry"
   wordmark, tagline) lives at `apps/mehungry_web/priv/static/images/og-default.png`,
   with its editable source alongside it as `og-default.svg`. It's the fallback
   `og:image`/`twitter:image` for every page without a recipe image (home,
   `/foods`, `/conditions`, `/blueprints/:slug`, `/nutritionists`). To re-render
   after editing the SVG: `vips copy og-default.svg og-default.png` (libvips uses
   librsvg, which renders fonts correctly — ImageMagick's built-in SVG renderer
   does **not**, so don't use `convert` for this).

2. **Google Search Console** — set it up, verify ownership, submit the sitemap. This gives you actual impressions, clicks, average position, and CTR data. See "Monitoring SEO" above — GSC is now the source of truth for organic (there is no in-app SEO dashboard anymore).

3. **Recipe review schema** — the remaining big JSON-LD gap is `aggregateRating` (see the Search Console warnings table above; the cheaper `author`/`recipeIngredient`/`recipeCuisine`/`keywords`/step-`name` enhancements are already emitted). If you add a rating/review feature, adding `aggregateRating` will show star ratings in Google results, which dramatically increases click-through rate — but only mark up ratings you actually collect and display on the page.

4. **Internal linking** — make sure recipe pages link to related hashtag pages, and hashtag pages link to individual recipes. This helps Googlebot discover more content by following links rather than relying solely on the sitemap.

5. **Page speed** — Google's Core Web Vitals (loading speed, interactivity, layout stability) are a ranking factor. Use [PageSpeed Insights](https://pagespeed.web.dev) to check your scores.

---

## Indexing opportunities to monitor (not yet wired)

Audit 2026-10-19 of public routes vs. `sitemap.xml`. These are public pages that
render crawlable (disconnected-render) HTML but Google can't discover well yet —
tracked here so they don't get lost. Ranked by effort-to-impact.

### Ready to index — the page already exists, it's just missing from the sitemap

1. **`/blueprints/:slug` — public meal blueprints (strongest).** `BlueprintLive.Show`
   is already fully SEO-ready: synchronous (crawler-safe) render, `page_title` /
   `page_description` / `:canonical_path`, OG meta, and a referral footer linking
   back to the site. But it is **absent from `sitemap_controller.ex` and not linked
   from any crawlable page** — Google can only reach it via a shared Facebook link.
   The listing query already exists: `MealBlueprints.list_public_blueprints/1`
   (filters `visibility == "public"`). Wiring it in is ~10 lines mirroring the
   `published_plans` block. Targets the "7-day meal plan for X" space, same as
   `/meal-plans/:slug`.
   - ⚠️ **Decision required before indexing:** a blueprint can carry a `condition`
     badge (`@blueprint.condition.name`, e.g. "for Ulcerative Colitis") — the exact
     medical-device framing (EU MDR / SaMD) that got `/conditions/:id` pulled (see
     the 🚫 notice under "Condition pages"). **Either exclude condition-tied
     blueprints from the sitemap or strip the condition framing from the indexed
     page first**, or this re-opens the compliance exposure through a side door.

2. **`/search/ingredient/:ingredient` — "Recipes with X" pages.** Already set a good
   title/description (`"Recipes with <ingredient> | M3Hungry"`) in
   `recipe_browser_live/index.ex` `apply_action` and render server-side — but only
   **hashtag** search pages are in the sitemap, not ingredient ones. Emit the top-N
   ingredients by recipe count (same `having: count(...) > 1` pattern as the hashtag
   query) to capture "recipes with chicken / feta / chickpeas" long-tail.

### Tuning what's already indexed

3. **Hashtag cap at 200.** The sitemap caps hashtags at the top 200 with
   `count > 1`. If there are more meaningful tags than that, raising the cap (or the
   threshold) is free coverage.

### Net-new page worth building

4. **Cuisine landing pages (highest ceiling, real work).** Recipes carry a `cousine`
   field (already emitted as `recipeCuisine` in the Recipe JSON-LD; the AI bot treats
   cuisine as the top generation constraint) — so the structured data exists, but
   there is **no cuisine browse/landing page** (e.g. `/cuisine/greek`). "Greek
   recipes" / "Mediterranean recipes" are head terms far bigger than any single
   recipe. This needs a new LiveView, not just sitemap wiring.

**Deliberately excluded** (no organic value / privacy / policy): `/welcome` (duplicate
of `/home`), `/profile/:id` (noindex by design + privacy), and the legal pages
(`/terms`, `/cookies`, `/legal`). Also note the known **internal-linking gap**
("What to do next" #4) is the connective tissue that makes #1, #2, #4 crawl fast
instead of waiting on sitemap-only discovery.

---

## Audit fixes — 2026-12-01 (text extraction, caching, head scripts, identity)

- **Run-together statement heading:** the landing pages' "words light up" `<h2>`
  (`LandingComponents.statement/1`, on `/welcome`, `/for-nutritionists`, `/eat-well`) emitted one
  `<span>` per word with no text between them — the gap was CSS margin — so crawlers read
  "Nutritionisarelationship…". Each span now ends in a real space (and the margin is gone); the
  first line of each hero `<h1>` does too. Rule: **a gap between words must be a text space,
  never only CSS.**
- **Static asset lifetime:** `cache_static_manifest` was never configured, so `phx.digest` ran
  but nothing used its output and `app.js`/`app.css`/fonts were served `cache-control: public`
  with no lifetime. `config/prod.exs` now sets the manifest: `Routes.static_path/2` returns
  digested `?vsn=d` URLs served `public, max-age=31536000, immutable`. The font preload in
  `head.html.heex` goes through `Routes.static_path/2` so it matches the URL the CSS requests.
  Undigested files (images) get one day (`:static_etag_cache_control`, prod only).
- **Render-blocking CDN tags removed** from every page: jQuery (now only the bundled copy,
  exposed as `window.$` in `app.js` for `Hooks.SelectComponent`/`Hooks.ImageSelect`), selectize
  CSS + JS (no call site anywhere; npm imports dropped too) and flatpickr CSS (now
  `assets/css/flatpickr.css`, imported by `app.css`; only `/basket` uses it).
- **Locale-prefixed internal links:** recipe links on food pages, the foods breadcrumb,
  meal-plan/blueprint cards and back-links, the nutritionist profile's recipe cards, and the
  Feedback links now carry `/<locale>/`. **Still open:** unprefixed URLs (`/browse/179`) return
  200 rather than redirecting; the canonical tag is the only guard. A 301 in `Plugs.SetLocale`
  is the complete fix but changes every unprefixed route, so it is a separate change.
- **Mobile:** the food page's bottom nutritionist call-to-action no longer forces a sideways
  scroll (its long sentence wraps below `sm`); the landing heroes add bottom padding on phones
  while the cookie banner is on the page, so the hero buttons stay visible.
- **Organization identity:** `alternateName` ("Mehungry", "m3hungry") and a `contactPoint`
  (`config :mehungry_web, :contact_email`), built by `MehungryWeb.SeoUrls.organization_identity/0`.
  `sameAs` and the landing footer's profile links both read
  `config :mehungry_web, :social_profiles` (`[%{name: "Facebook", url: "https://…"}]`) —
  currently the Facebook page only; add other networks to the same list (real profile pages
  only — a search-results URL is not a profile).
  The nutritionist `worksFor` and article `publisher` now reference the Organization `@id`.
- **No link profile (open, not code):** the domain is absent from the Common Crawl web graph
  (January–March 2026). Needs off-site work: directory listings, nutritionists linking their
  profile from their own sites, the social profiles above.

---

## Worked example: nutritionist profiles (local SEO)

`/nutritionists` (directory) and `/nutritionists/:slug` (profile) are public, localized pages
built for **local intent** ("nutritionist Rethymno"). They follow the rules above:

- Plain-string `:page_title` + `:page_description` + explicit `:canonical_path` (the request
  path — the recipe `page_seo_data` map is *not* used because it hardcodes `/browse/:id`).
- The profile body is loaded **synchronously** in `mount` (no `assign_async`), so the dead
  render Googlebot indexes carries the real bio/city.
- `:structured_data` emits **`LocalBusiness` + `Person`** JSON-LD (address / `areaServed` =
  city, telephone, specialty) — the signal that drives local ranking. The directory emits
  `ItemList`.
- Sitemap includes `/nutritionists` + one localized entry per published profile; `robots.txt`
  allows `/nutritionists` and disallows the private `/nutritionist/` workspace. **Do not** add
  the singular `/nutritionist` to `noindex_prefixes` in `head.html.heex` — it would also match
  the public plural `/nutritionists`.

See `docs/professionals/professional_profiles.md`.

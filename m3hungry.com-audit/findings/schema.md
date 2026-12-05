# Schema / Structured Data audit - www.m3hungry.com (2026-12-02)

Score: **68 / 100**

Verified by fetch (about 70 GETs at 1 req/s): home, for-nutritionists, eat-well, trial, nutritionists directory, 6 recipes plus all 45 recipe URLs in the sitemap (field scan), el recipe, foods index, 2 species pages (en and el), meal-plans index and detail, search/nutrient, about, methodology, and HEAD of the og/image URLs.
Inferred from source only: nutritionist profile and article markup. Those pages are not live, because the directory is empty ("No profiles are public yet") and the sitemap has no profile or article URLs.

## Page type to schema

| Page type | Types found | Verdict |
|---|---|---|
| /en/welcome, /for-nutritionists, /eat-well, /trial, /nutritionists (all of these only have the sitewide block) | Organization, WebSite+SearchAction, MobileApplication | Valid syntax. No page-level node, so nothing is specific to the page. No SoftwareApplication/Offer for the nutritionist tier. |
| Recipe /en/browse/:id (and /el/) | Recipe + BreadcrumbList, plus sitewide block | Valid and eligible. Quality gaps in description, cuisine, times and ingredient strings (see below). |
| /browse (listing) | sitewide only | No ItemList or CollectionPage. |
| /search/nutrient/:n | sitewide only | No page-level markup. |
| /foods index | CollectionPage + BreadcrumbList | Valid. No ItemList. |
| /foods/:slug | BreadcrumbList, WebPage (about: Thing) | Valid syntax. Weak entity typing. |
| /meal-plans | CollectionPage + ItemList | Valid. |
| /meal-plans/:slug | BreadcrumbList + ItemList | Valid. Name quality issues. |
| /about, /methodology | AboutPage, WebPage (Person author) | Valid. |
| Nutritionist profile (source only) | LocalBusiness + Person (unlinked) | Needs fixes. Not live. |
| Nutritionist article (source only) | Article (no breadcrumb, no author @id) | Valid in shape. Needs fixes. Not live. |
| FAQPage / HowTo / Microdata / RDFa | none found | Good. `HowToStep` is used only nested inside Recipe.recipeInstructions, which is correct. |

Checks that passed:
- @context is https://schema.org everywhere.
- All URLs are absolute and locale-prefixed.
- @id references resolve: every `publisher` points at `#organization`, and `isPartOf` points at `#website`.
- Markup language matches the page locale on the el pages (el Recipe, WebPage and BreadcrumbList are in Greek).
- No empty strings or placeholders in the fetched blocks.
- og:image, og:url, og:title, og:description, twitter:card and the other twitter tags are present and consistent with the canonical URL on every page fetched. hreflang and x-default are present.
- HEAD returned 200 with an image content-type for og-default.png, the 512 logo, a recipe image, a species image and a weekly-plan graphic. The Play listing returned 200.

## Findings

### High

**H1. Nutritionist profile markup is not linked and is missing fields (source only).**
- File: `apps/mehungry_web/lib/mehungry_web/live/public_nutritionist_live/show.ex`, `structured_data/1` (about lines 124-152).
- The LocalBusiness and Person nodes have no `@id` and are not connected to each other. There is no ProfilePage wrapper and no BreadcrumbList.
- The Person node has no `sameAs`, `knowsAbout`, `hasCredential` or `alumniOf`.
- Raw `telephone` and `email` are emitted from the profile. Check that the nutritionist consented to this.
- Fix: use the ProfilePage template below. Add `@id`s, and make the LocalBusiness/ProfessionalService node reference the Person only when the nutritionist has a real office address. For online-only practitioners, drop LocalBusiness.
- Do not use medical-condition markup.

**H2. The paid nutritionist offer has no structured data.**
- URL: /en/for-nutritionists. It only carries the sitewide block.
- File: the LiveView that renders /for-nutritionists, which is not under `public_nutritionist_live`. Assign `structured_data` the same way `show.ex` does.
- Fix: add a WebPage plus a SoftwareApplication with an Offer (EUR 29.90/month, 30-day trial); see the template below.
- Google shows no software-app rich result without a rating or review, so do not add `aggregateRating` until real reviews exist. The value is entity clarity and AI-citation readiness.

### Medium

**M1. Recipe description is truncated mid-word and uses a boilerplate suffix.**
- Verified at /en/browse/244: `"...It comes out wonderf — 8 servings, ready in 40 min. Full nutrition facts on M3Hungry."`.
- A heuristic regex flagged about 12 more of the 45 recipes (216, 246, 220, 242, 217, 234, 225, 131, 198, 119, 127, 129). I did not eyeball each one.
- /en/browse/229 leaks a hashtag: `"Lentil soup with seasonal vegetables #dairy-free"`.
- Fix: truncate on a word boundary with an ellipsis, strip hashtags, and put the boilerplate (servings, time) in the page meta rather than the JSON-LD description.
- File: `apps/mehungry_web/lib/mehungry_web/recipe_seo.ex`, `description/1`.

**M2. `recipeCuisine` is missing on 35 of 45 recipes. `recipeCategory` is missing on all 45.**
- Fix: derive `recipeCategory` from `recipe_meal_roles` (breakfast/main/dessert...) and `recipeCuisine` from the `cousine` column.
- File: `recipe_seo.ex`, `recipe_node/3`.

**M3. Five recipes have no `totalTime`, `prepTime` or `cookTime`.**
- Recipes 233, 234, 235, 238 and 241 are affected.
- Time properties are Recommended, so these remain eligible. The AI time backfill (`/professional/recipe-times`) would fix them.
- `prepTime` alone is missing on 7 recipes, among them 179 and 208.

**M4. `recipeIngredient` strings are raw USDA descriptors.**
- Examples: `"5 medium ( \" dia) Apples, raw, without skin"` (244), `"1 gram Sugar, NFS"`, `"1000 gr Spinach, raw"` (5), `"2 eggplant, unpeeled (approx - lb) Eggplant, raw"` (131).
- The el page carries the same stray `( " dia)` fragment.
- These are poor for rich-result display and for LLM consumption.
- Fix: emit `"<qty> <unit> <short ingredient name>"` using the ingredient's base name rather than the USDA description.
- File: `recipe_seo.ex`, ingredient mapping.

**M5. Titles and names have trailing whitespace or truncation.**
- /en/foods/Acerola: WebPage `about.name` is `"Acerola "`, the BreadcrumbList name is `"Acerola "` and the page name is `"Acerola  Calories per 100g..."` (double space).
- /el/browse/244: name is `"Vegan apple pie "`.
- Meal-plan item names: `"Moussaka (with Lamb "` (truncated), `"Tahini & Yogurt energy bowl "`.
- Fix: `String.trim` and collapse whitespace in the serializers, and fix the data.

**M6. Meal-plan naming and language mixing.**
- /en/meal-plans lists `"protein heavy week week · 26 Oct – 1 Nov"` and `"High protein week week..."`. The word "week" is duplicated.
- The EN plan lists Greek recipe titles ("φακές με λαχανικά"), because recipe titles are not localized. This is acceptable, but be aware of it.
- File: `live/meal_plan_live/index.ex`, `live/meal_plan_live/show.ex`.

**M7. Species pages are typed as a bare WebPage with `about: Thing`.**
- Fix: keep the WebPage and type the `about` node more specifically: `Thing` with `additionalType` of `https://en.wikipedia.org/wiki/Species`, or `Taxon`. `Taxon` is a pending schema.org type and `Thing` stays safest. Add `sameAs` to Wikidata. The species already has a Wikidata id, so use it.
- Better og:image: the species has `species_images/N.jpg` (it returned 200 and image/jpeg), but og:image falls back to og-default.png. Set the `og_image` assign from the species image.
- Files: `live/species_detail_live/index.ex`, `live/foods_live/index.ex`.

**M8. /browse and /search/nutrient/:n have no page markup.**
- Add CollectionPage + ItemList (first N recipes) to /browse.
- Add the same to nutrient pages, as the meal-plans index already does. Do not duplicate Recipe nodes in the list; link by `url` only.

### Low

**L1. SearchAction target is not locale-prefixed.**
- It is `https://www.m3hungry.com/search?q={search_term_string}`. A HEAD request returned 200 (no redirect observed), but every other canonical is `/en/...`.
- Google retired the sitelinks search box in 2024, so this is cosmetic. Either remove the SearchAction or point it at `/en/search`. It is emitted on every page and in the el locale as well.
- File: `views/layout/templates/head.html.heex` (about lines 232-244).

**L2. The sitewide block is repeated on every page and the MobileApplication is global.**
- Org + WebSite + MobileApplication appear on all pages, including recipes. That is the design in the template and is acceptable.
- Move the MobileApplication to /trial and /welcome only, and add `url`, `image`, `screenshot` and `downloadUrl` to it. It currently has `offers` of price 0 and `operatingSystem` "ANDROID", but no `aggregateRating` or review, so it cannot get the software-app rich result.
- `sameAs` has only one Facebook profile. Add Instagram and Pinterest if they are real accounts, and add the Play listing as `sameAs` only if you accept the template's note that a store page is not an identity profile (the template deliberately omits it).
- `contactPoint.email` is a personal address (<redacted-email>). Switch to a role address such as support@.

**L3. Greek breadcrumb label is untranslated.**
- /el/foods/Ακερόλα: BreadcrumbList item 1 is `"Foods"`. The recipe breadcrumb is correctly `"Συνταγές"`.
- The JSON-LD URL uses the raw non-ASCII slug (`/el/foods/Ακερόλα`) whereas the sitemap uses the percent-encoded form. They are equivalent. Percent-encoding the schema URLs would be cleaner.

**L4. Recipe image is a single URL on the supabase.co host.**
- Google prefers several aspect ratios (1x1, 4x3, 16x9). It works as is. Optional improvement.

**L5. No `aggregateRating`, `video` or `suitableForDiet` on recipes.**
- Fine, because fabricating ratings would break Google's guidelines. `suitableForDiet` could be derived from the existing `keywords` (vegan/vegetarian).

**L6. Article (source only).**
- File: `live/public_nutritionist_live/article.ex`, `structured_data/1` (lines 53-72).
- Required and recommended fields are covered: headline, image, datePublished, dateModified, author, publisher.
- Add `@id`, `mainEntityOfPage`, `inLanguage`, and a BreadcrumbList (Nutritionists > profile > article).
- Point `author` at the Person `@id` from the profile page rather than rebuilding it.
- `image` is omitted when there is no cover (`compact`); fall back to the og-default image or the nutritionist photo, because Google wants an image.
- The `citation` strings are plain text. Consider `CreativeWork` nodes with `url` for PubMed links.
- `datePublished` is emitted as a naive ISO string when the source is a NaiveDateTime (no timezone). This is what the recipe markup does too (`"2026-10-29T16:12:22"`). Add `Z` or an offset.

### Info

- No FAQPage or HowTo was found, and none is recommended.
- No medical-condition markup was found, which is correct.
- Condition detail pages are deliberately not public. Keep them out.
- Directory ItemList is correctly omitted while the directory is empty. It is built in `public_nutritionist_live/index.ex` (`item_list_jsonld/2`). Once profiles exist, check that `name` is not nil.
- The og:image for plain pages is the shared og-default.png (200, image/png). I did not measure its dimensions. Make sure it is 1200x630.
- No `og:image:width/height/alt` or `og:locale` tags are emitted. Add `og:locale` and `og:locale:alternate` for en_US/el_GR, and `og:image:alt`.
- `og:type` is "article" on every page that has a page-specific image, including recipes, species and meal plans. "website" is the fallback otherwise. Use `og:type=article` only for Article pages; recipes could use `og:type=article` too (acceptable), but profiles should be `profile`.
- Meal-plan detail BreadcrumbList: the last item has no `item` URL. That is permitted.

## Score justification

- Strengths: clean JSON-LD only, consistent @ids, locale-correct URLs, a complete Recipe on every recipe page (45 of 45 have an image, nutrition, ingredients and instructions), breadcrumbs on recipes, foods and meal plans, and a working OG/Twitter setup. No deprecated types.
- Deductions: no schema for the SaaS offer or for the nutritionist pages (which are not live), recipe-quality gaps (descriptions, cuisine and category, ingredient strings, five recipes without times), whitespace and truncation in names, and thin listing markup on /browse and the nutrient pages.

## Ready-to-use JSON-LD

### 1. /en/for-nutritionists - SoftwareApplication with Offer
```json
{
  "@context": "https://schema.org",
  "@graph": [
    {
      "@type": "WebPage",
      "@id": "https://www.m3hungry.com/en/for-nutritionists#webpage",
      "url": "https://www.m3hungry.com/en/for-nutritionists",
      "name": "M3Hungry for nutritionists",
      "inLanguage": "en",
      "isPartOf": {"@id": "https://www.m3hungry.com/#website"},
      "about": {"@id": "https://www.m3hungry.com/en/for-nutritionists#software"}
    },
    {
      "@type": "SoftwareApplication",
      "@id": "https://www.m3hungry.com/en/for-nutritionists#software",
      "name": "M3Hungry Pro for nutritionists",
      "applicationCategory": "BusinessApplication",
      "operatingSystem": "Web",
      "url": "https://www.m3hungry.com/en/for-nutritionists",
      "description": "A public nutritionist profile, client records, graded PubMed evidence and AI meal-plan drafts you approve.",
      "publisher": {"@id": "https://www.m3hungry.com/#organization"},
      "offers": {
        "@type": "Offer",
        "price": "29.90",
        "priceCurrency": "EUR",
        "url": "https://www.m3hungry.com/en/for-nutritionists",
        "priceSpecification": {
          "@type": "UnitPriceSpecification",
          "price": "29.90",
          "priceCurrency": "EUR",
          "billingDuration": "P1M",
          "unitCode": "MON"
        }
      }
    },
    {
      "@type": "BreadcrumbList",
      "itemListElement": [
        {"@type": "ListItem", "position": 1, "name": "Home", "item": "https://www.m3hungry.com/en/welcome"},
        {"@type": "ListItem", "position": 2, "name": "For nutritionists", "item": "https://www.m3hungry.com/en/for-nutritionists"}
      ]
    }
  ]
}
```
Note: the 30-day trial and the price must be visible on the page. Verify the figure against `Mehungry.Subscriptions.Pricing` before shipping.

### 2. Nutritionist profile - ProfilePage + Person
Replace the two unlinked nodes in `show.ex`. Add LocalBusiness only when `office_address` is present.
```json
{
  "@context": "https://schema.org",
  "@graph": [
    {
      "@type": "ProfilePage",
      "@id": "https://www.m3hungry.com/en/nutritionists/SLUG#profilepage",
      "url": "https://www.m3hungry.com/en/nutritionists/SLUG",
      "inLanguage": "en",
      "isPartOf": {"@id": "https://www.m3hungry.com/#website"},
      "mainEntity": {"@id": "https://www.m3hungry.com/en/nutritionists/SLUG#person"}
    },
    {
      "@type": "Person",
      "@id": "https://www.m3hungry.com/en/nutritionists/SLUG#person",
      "name": "DISPLAY_NAME",
      "jobTitle": "SPECIALIZATION",
      "description": "BIO",
      "image": "PHOTO_URL",
      "url": "https://www.m3hungry.com/en/nutritionists/SLUG",
      "knowsAbout": ["SPECIALIZATION"],
      "worksFor": {"@id": "https://www.m3hungry.com/#organization"},
      "workLocation": {
        "@type": "Place",
        "address": {"@type": "PostalAddress", "addressLocality": "CITY", "addressRegion": "REGION", "addressCountry": "GR"}
      }
    },
    {
      "@type": "BreadcrumbList",
      "itemListElement": [
        {"@type": "ListItem", "position": 1, "name": "Nutritionists", "item": "https://www.m3hungry.com/en/nutritionists"},
        {"@type": "ListItem", "position": 2, "name": "DISPLAY_NAME", "item": "https://www.m3hungry.com/en/nutritionists/SLUG"}
      ]
    }
  ]
}
```
The uppercase tokens are template placeholders for the Elixir code to fill, not literal values.

### 3. Recipe additions (same Recipe node)
```json
{
  "recipeCategory": "Dessert",
  "recipeCuisine": "Greek",
  "suitableForDiet": "https://schema.org/VeganDiet",
  "description": "Vegan Greek apple cake made with olive oil and fresh orange juice. 8 servings, ready in 40 min."
}
```

### 4. /browse listing
```json
{
  "@context": "https://schema.org",
  "@type": "CollectionPage",
  "@id": "https://www.m3hungry.com/en/browse#collection",
  "url": "https://www.m3hungry.com/en/browse",
  "name": "Browse Recipes",
  "inLanguage": "en",
  "isPartOf": {"@id": "https://www.m3hungry.com/#website"},
  "mainEntity": {
    "@type": "ItemList",
    "itemListElement": [
      {"@type": "ListItem", "position": 1, "url": "https://www.m3hungry.com/en/browse/244"}
    ]
  }
}
```

### 5. Species page - stronger WebPage
Use the species image for og:image, trim names, and add:
```json
{"about": {"@type": "Thing", "name": "Acerola", "alternateName": "Malpighia emarginata", "sameAs": "https://www.wikidata.org/wiki/WIKIDATA_ID"}}
```
`WIKIDATA_ID` is a placeholder; read it from the species record.

## Source files to change
- `apps/mehungry_web/lib/mehungry_web/recipe_seo.ex` (M1-M4)
- `apps/mehungry_web/lib/mehungry_web/views/layout/templates/head.html.heex` (L1, L2, og:locale/alt)
- `apps/mehungry_web/lib/mehungry_web/seo/seo_urls.ex` (contact email, `sameAs`)
- `apps/mehungry_web/lib/mehungry_web/live/public_nutritionist_live/show.ex` (H1)
- `apps/mehungry_web/lib/mehungry_web/live/public_nutritionist_live/article.ex` (L6)
- `apps/mehungry_web/lib/mehungry_web/live/species_detail_live/index.ex` and `foods_live/index.ex` (M5, M7, L3)
- `apps/mehungry_web/lib/mehungry_web/live/meal_plan_live/index.ex` and `show.ex` (M6)
- The /for-nutritionists LiveView (H2); I did not locate it, grep the router for `for-nutritionists`.

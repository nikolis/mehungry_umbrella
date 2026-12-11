# Localization (i18n) — locale-prefixed URLs

How Mehungry serves every page in a per-language URL (`/en/…`, `/el/…`) for
anonymous visitors, logged-in users, and crawlers alike. Covers both **static UI
chrome** (Gettext) and **database content** (the `*_translation` tables), plus the
SEO surface (hreflang, canonical, sitemap).

Supported locales: **`en`** (default) and **`el`**. Add more in one place —
`config :mehungry_web, :locales` in `config/config.exs`.

---

## The big picture

```
Request  /el/browse
   │
   ▼
:browser pipeline ─ MehungryWeb.Plugs.SetLocale
   │   reads /:locale path param → Gettext.put_locale + assign(:locale) + put_session
   ▼
LiveView mount ─ on_mount MehungryWeb.RestoreLocale   (runs before the auth hooks)
   │   re-reads params["locale"] (connected process) → Gettext.put_locale
   │   assign(:locale) AND assign(:current_language)  ← URL is authoritative
   ▼
Render
   ├─ static chrome  → gettext("Browse")            → priv/gettext/el/…/default.po
   ├─ DB content     → Food.get_recipe!(id, @current_language) → *_translation rows
   └─ <head>/<html>  → <html lang="el">, rel=canonical + hreflang alternates
```

**One rule to remember:** the **URL locale is the source of truth**. A user's stored
`language_preference` is only a fallback (for bare, unprefixed URLs) and a persisted
convenience — the path always wins.

---

## Locale vocabulary (the one gotcha)

Two code systems coexist historically:

| Where | Codes | Example |
|---|---|---|
| URLs, user preference, recipe-title translations | lowercase ISO `en` / `el` | `/el/browse`, `RecipeTranslation.language_name == "el"` |
| `languages` rows + ingredient/category/unit translations | legacy `En` / `Gr` | `IngredientTranslation.language_name == "Gr"` |

The bridge is `MehungryWeb.Locale.data_language_name/1` (`"el" → "Gr"`, `"en" → "En"`)
and, in the core app, `Mehungry.Food.Localization.ingredient_language_for/1`
(`"el" → "Gr"`, else `nil`). New code should pass the plain locale (`en`/`el`) around
and let those helpers translate to the data-layer name at the query boundary.

> Core cannot depend on web (umbrella dep direction), so the canonical data mapping
> lives in the **core** app; `MehungryWeb.Locale.data_language_name/1` is the web-side
> mirror.

---

## Components

### `MehungryWeb.Locale` — `apps/mehungry_web/lib/mehungry_web/locale.ex`
Single source of truth. Key functions:

- `supported/0`, `default/0`, `supported?/1` — from `config :mehungry_web, :locales`.
- `detect/1` — Hierarchical Selection over a `conn`: URL param → session → user
  profile → `Accept-Language` → default.
- `swap_path/2` — rewrites the leading path segment to a given locale (inserts one if
  absent, replaces an existing locale, preserves the query string). Powers both the
  language switcher and the SEO alternates. `"/en/foods/x" |> swap_path("el") == "/el/foods/x"`.
- `data_language_name/1` — locale → legacy translation-table language name.

### `MehungryWeb.Plugs.SetLocale` — `plugs/set_locale.ex`
In the `:browser` pipeline (after `:fetch_current_user`). For a `/:locale/…` route it
sets the Gettext locale, assigns `:locale`, and persists it to the session. On a route
with **no** locale segment (login, register, auth callbacks) it still sets a Gettext
locale via `detect/1` but never redirects. A localized route hit with an **unsupported**
locale (`/xx/browse`) is redirected to the same page under the detected/default locale.

> `admin_browser` (used by `/professional/**`) does **not** run this plug — the admin
> tools are intentionally English-only, and `@locale` is nil there.
>
> The **nutritionist workspace** (`/nutritionist/**`) is **localized**. It runs through
> the normal `:browser` pipeline (so `SetLocale` resolves a locale via `detect/1` and
> persists it to the session) and its live_sessions list `RestoreLocale` first in
> `on_mount`, so the connected LiveView renders in the nutritionist's language. These
> routes are **not** URL-prefixed — the locale is driven by the session/profile and an
> EN/ΕΛ switcher in the sidebar chrome (`/users/language/:lang`). Because the routes
> carry no `/:locale` segment, `Locale.swap_path/2` returns them verbatim (see
> `non_localized_surface?/1`) so the switcher redirect lands on a valid route.

### `MehungryWeb.RestoreLocale` — `live/restore_locale.ex`
`on_mount` hook. The connected LiveView process doesn't run the pipeline, so this
re-establishes `Gettext.put_locale` from `params["locale"]` (falling back to the
session) and assigns `:locale` + `:current_language`. **Listed before** the auth
`on_mount` hooks so their `assign_new(:current_language, …)` becomes a no-op and the URL
wins.

### Router — `router.ex` + `router_helpers.ex`
The `localized_live/3` macro emits each localizable route **twice**: bare (`/browse`) and
prefixed (`/:locale/browse`). This is deliberate:

- Prefixed URLs are the canonical, linked-to form.
- Bare URLs keep working for old bookmarks/inbound links **and** keep every existing
  `~p"/browse"` verified-route literal compiling — so link migration can be incremental.
- Duplicate-content is handled by `rel=canonical` pointing crawlers at the prefixed URL.

Localized live_sessions: `:maybe` (public), `:default3` (`/welcome`), `:default`
(authenticated app). Bare `/` → `HomePageController` 302s straight to a **prefixed** URL:
`/{locale}/welcome` (anonymous), `/{locale}/home` (consumer) or `/nutritionist` (pro), where
`{locale}` is session → profile → `Accept-Language` → default. It never goes through the
unprefixed `/welcome` duplicate (changed 2026-11-30). A first-time anonymous visitor (no
`locale_selected`) also gets a `offer_language_choice` session flag: `RestoreLocale` assigns it
and `LayoutView.show_language_chooser?/1` shows the first-visit chooser even though the URL is
prefixed, because the locale was only guessed.

**No chooser when the browser already named the language (9-B, 2026-12-11).** `SetLocale` sets a
`locale_from_browser` session flag whenever the page's locale is the first supported language in
`Accept-Language` (`Locale.browser_locale/1`); `RestoreLocale` assigns it, the chooser is skipped
and `/` sets no `offer_language_choice`. A Greek browser landing on `/for-nutritionists` gets the
Greek page with only the cookie banner; a browser asking only for an unsupported language still
gets the chooser.

The bare locale roots `/en` and `/el` (also `/en/`) used to 404. They are now **literal** routes
→ `HomePageController.locale_root/2` (the locale comes from the route's `assigns:`), which funnel
like `/` in the named language. There is still intentionally **no** `/:locale` index route: it
would greedily shadow single-segment routes like `/login` and the `/@handle` catch-all. Add a
line per locale when a new one is supported.

### Language switcher — `UserLanguageController` + menus
`GET /users/language/:lang` (public — anonymous users can switch). It persists the
preference for logged-in users, then redirects to the **same page** under the new locale
by `swap_path`-ing `?return_to` (else the referer). `swap_path` only adds a `/:locale` prefix
where a prefixed twin route exists (`localized_path?/1`): workspace pages (`/nutritionist/…`)
and other unprefixed pages (`/users/settings`) come back unchanged, so switching language never
lands on a 404. The workspace sidebar's EN / ΕΛ links fill `return_to` with the current page at
click time. The switcher UI lives in
`views/layout/templates/menu/main_menu.html.heex` (shown to everyone now) and nav links
in both `main_menu` and `mobile_menu` are locale-prefixed via `@current_language`.
The `/welcome` landing page has no app menu, so it carries its own **EN / ΕΛ** switch
(`LandingLive.language_switch/1`) in the desktop nav, the phone menu and the footer —
plain links to the same endpoint with an explicit `?return_to=/<locale>/welcome`. The
landing's evidence-ladder labels are translated web-side (`LandingLive.bucket_label/1`,
gettext per bucket key) because the core `Literature.ResearchType` labels are
English-only.

---

## Static UI strings (Gettext)

Backend: `MehungryWeb.Gettext`. `import MehungryWeb.Gettext` is already in the `:html`,
`:live_view`, and `:controller` quotes, so `gettext("…")` works in any template.

> **Nutrient names & the ingredient picker** are localized through two single
> chokepoints (so new breakdown/search surfaces are localized for free) — nutrient
> display names use Gettext (they're a normalized code vocabulary, **not** raw
> `Nutrient.name`, so the `*_translation` path below does not apply). See
> **`docs/translation_gates.md`**.

Workflow to add/translate strings:

1. Wrap the hardcoded English in `gettext("…")` (or `ngettext/3` for counts) in the
   `.heex`/`.ex`.
2. Add the msgid **by hand** to `priv/gettext/default.pot`,
   `priv/gettext/en/LC_MESSAGES/default.po` (empty `msgstr` — English falls back to the
   msgid) and `priv/gettext/el/LC_MESSAGES/default.po` (with the Greek `msgstr`; a plural
   needs both `msgstr[0]` and `msgstr[1]`).
3. Recompile.

**Do not run `mix gettext.merge`.** It guesses a translation for every new msgid by
string similarity, marks the guess `fuzzy`, and Gettext serves fuzzy entries. That is
how the Greek recipe page came to show "Cook" as "Cookies", "High" as "Ύψος" (from
"Height") and "%{count} steps" as "%{count} προϊόντα" (from "items"). It also rewrites
thousands of unrelated lines. `MehungryWeb.GettextCatalogTest` fails on any `fuzzy` flag
or empty `msgstr` in the Greek catalog (repaired 2026-12-01: 90 fuzzy, 100 empty and 117
missing entries).

Locale is already set process-wide by `SetLocale`/`RestoreLocale`, so no per-call locale
is needed — a plain module (`MehungryWeb.RecipeSeo`, which builds the recipe `<title>`,
meta description and JSON-LD) only needs `use Gettext, backend: MehungryWeb.Gettext`.

**Food names in the nutritionist workspace (7-C, 2026-12-10).** Public pages show a
food's Greek name only once an admin has verified it (`IngredientTranslation.live/0`).
The nutritionist's workspace and its printouts also take the **AI draft** still waiting
in the translations hub — `Food.workspace_ingredient_names/2` (verified first, then the
draft) — so a Greek plan reads in Greek before every food is verified. It is used by
`History.format_user_meals(meals, locale, workspace: true)` (Plan grid, `week_plan/4`
for the printout), `History.week_summary/3` (client-file week glance),
`PlanDrafts.preview/2` · `item_marks/3` · `allergen_hits/3` with
`PlanDraftReview.draft_opts/0` (draft chips, day list, approve gate — the same opts
everywhere so labels and the gate's fingerprint match) and
`CalendarAllergens.marks_for/5` (allergy banner). Opening a Greek Plan queues the
week's missing names for the hub (`History.request_week_translations/3`), as printing
does.

**Sentences built in core.** The core app has no Gettext backend, so core must not build
user-facing prose. Where it did, split facts from wording: core returns the facts and the
web layer words them. The worked example is the food page's two nutrition sentences —
`Mehungry.Food.SpeciesNutritionSummary.composition_facts/1` and `micronutrient_facts/1`
supply the data, `MehungryWeb.SpeciesNutritionText` words it with gettext and names the
nutrients through `MehungryWeb.NutrientLabels.translate_name/1`. Core's English
`composition_summary/2` / `micronutrient_summary/2` stay, built on the same facts, for
`/api/v1/species`.

**Status:** the shared navigation chrome (`main_menu`) is migrated as the worked
example; the public **`/foods` browse page** (`foods_live`) has its full static chrome
(headings, search/filter placeholders, result-count line, empty states, "Load more") and
SEO `page_title`/`page_description` gettext-wrapped and Greek-translated — so with its
already-localized DB content it is end-to-end localized; the species detail page's
"Origins & cultivation" enrichment section (`SpeciesDetailLive`) is likewise gettext-wrapped
+ Greek-translated, and its facts are locale-resolved per request. As of 2026-12-01 the
recipe page (`/el/browse/:id`: body, `<title>`, meta description, JSON-LD breadcrumb /
yield / step names) and the food page (`/el/foods/:slug`: meta description, "Nutrition per
100g" block, nutrition sentences, research-section chrome, study-design chips) are Greek
end to end. What stays English there is data, not chrome: ingredient names without a
Greek translation row, the mined research findings, recipe titles. The remaining
templates follow the identical pattern (see "Remaining work").

---

## Database content

Already localized before this work via per-record `*_translation` tables keyed on a
string `language_name` FK (`Mehungry.Food.Localization`, `docs/food/food.md`). What changed:
content LiveViews now read the language from the **URL locale** (`@current_language`)
rather than only the user's profile. Representative call sites:

- `foods_live`, `food_detail_live`, `species_detail_live`, `calendar_live` — already read
  `socket.assigns[:current_language]`.
- `home_live`, `recipe_browser_live` — updated to prefer `@current_language`, falling back
  to `profile.language_preference`.

`Food.get_recipe!(id, locale)` and `Localization` apply the translation with per-field
fallback to the base record; ingredient/category/unit joins go through the
`"el" → "Gr"` bridge.

### Translation coverage hub (`/professional/translations`)

A single admin surface that tracks and drives DB-content translation across every
user-facing resource. Driven off one declarative registry so all resources share
one code path:

- **Registry** — `Mehungry.Languages.TranslationRegistry` lists a descriptor per
  resource (base schema, `*_translation` schema, FK, translatable fields, AI mode).
  Covered today: recipes, ingredients, measurement units, categories, food species,
  food products, compounds, health conditions, nutrients, and **meal blueprints**
  (`name` + `description`; `meal_blueprint_translations` table). Blueprint
  translations are applied at read-time by `MealBlueprints.localize_blueprints/2`
  (verified-only) on the public preview page, the browse grid, and the public
  nutritionist profile.
- **Every translation row carries a `status`** (`"ai_draft"` | `"verified"`) plus
  `verified_at`/`verified_by_id`. Pre-existing rows were backfilled `"verified"`.
- **Ingredient names are admin-gated (2026-12-02).** An `ai_draft` ingredient
  translation is **not shown to users**: every user-facing lookup reads through
  `Food.IngredientTranslation.live/1` (verified only), so the English name is used
  until an admin verifies the Greek one in the hub. Gated reads:
  `Localization.{ingredient_display_names, ingredient_display_names_by_name,
  find_ingredient_translation, translate_ingredients_to, localize_recipe_ingredients}`,
  `IngredientSearch.search_in_language` (web pickers + `/api/v1/search`),
  `Ingredients.get_ingredient_by_translation_name` (food slugs) and the basket
  preloads in `Inventory`. Admin tooling (the hub, `/professional/ingredients`
  translated search, the ingredient edit form) still reads drafts. Writers:
  `IngredientTranslationWorker` and `ResourceTranslationWorker` write `ai_draft`;
  an admin save (`Translations.upsert`/`verify`, `Food.upsert_ingredient_translation`)
  writes `verified`. A new read site must use `live/1` or it leaks drafts.
  *Baseline:* on 2026-12-01/02 all 13,360 Greek rows were proofread (1,543 corrected:
  mistranslations, stray CJK/Latin characters, invented "NFS" acronyms) and stamped
  `verified` with `verified_at` set and `verified_by_id` nil — nil means "machine-
  reviewed baseline", not a human check. Before that only 3 rows had ever been
  verified by a person; the rest were `verified` by column default.
- **Coverage** — `Mehungry.Languages.Coverage.stats/0` reports, per resource × target
  locale, `verified`/`ai_draft`/`missing` counts + a verified `pct` (e.g. "Ingredients
  EL: 62%"). A base row counts *verified* if any verified translation exists, *ai_draft*
  if only a draft exists, else *missing*.
- **Generic ops** — `Mehungry.Languages.Translations.{list_items, get_pair, upsert,
  verify, missing_ids}` read/write any `*_translation` table from a descriptor.
- **AI** — `Mehungry.AI.FieldTranslator` (generic field maps) + `AI.RecipeTranslator`
  (structured steps). Per-item "AI Translate → review → Save & Verify", or bulk
  "AI-translate all missing" via `ObanWorkers.ResourceTranslationWorker` (`:ai_agents`
  queue) which writes `ai_draft`s for a human to confirm.
- **Recipe steps** — the recipe editor is the one descriptor whose translatable
  content isn't flat text: beyond the `:title`/`:description` fields it renders the
  recipe's embedded `Food.Step`s as a per-step textarea (matched on `step.index`),
  so AI Translate fills them in and the admin reviews/edits each step before
  Save & Verify. Steps persist to `RecipeTranslation.steps` and are overlaid by
  `Localization.apply_recipe_translation/2`. The bulk worker already translated
  steps; this closes the same gap in the per-item review editor.
- **Ingredient portions** — like recipe steps, the ingredients descriptor carries a
  child collection (flagged `translate_portions: true`): an ingredient's **unit-less
  free-text portions** (`"1 medium banana"`, `"1 slice"` — portions with a real
  measurement unit get their label from the unit's own translation instead) render as
  a per-portion input in the editor and are AI-translated by both "AI Translate" and
  the bulk worker. They persist to the `ingredient_portion_translations` table
  (`Food.IngredientPortionTranslation`) via `Food.upsert_portion_translation/4`, and
  are read back by `Food.portion_display_names/2` — overlaid onto recipe-ingredient
  unit labels (`Localization.localize_recipe_ingredients/2` + `translate_ingredients_to/2`)
  and the calendar/mobile unit-option labels (`Food.build_unit_options/2`). Portion
  rows have their own `status` and do not change the ingredient's top-level coverage
  counts. Because portion translations are decoupled from the base translation, an
  ingredient can be fully translated yet still have untranslated portions; the panel
  therefore has a second bulk button, **"AI-translate missing portions"**, that
  targets exactly those ingredients (`Food.ingredient_ids_with_untranslated_portions/1`)
  and enqueues a **portions-only** worker run (`ResourceTranslationWorker` with
  `portions_only: true`) which drafts only the missing portions and never touches the
  base name/description translation. Both the portions-only run and the regular bulk
  run only draft portions that are still missing, so re-running never clobbers an
  existing (possibly verified) portion translation.
- **Editable original** — the per-item editor is two-sided: each column is its own
  form. The left **Original** side edits the source-language base row in place
  ("Save original" → `Translations.update_base/4`, a targeted `cast` of just the
  `:fields`, with recipe steps re-cast through `cast_embed` by their `id`); the
  right **Translation** side upserts the `*_translation` row ("Save & Verify"). So
  an admin can fix a typo in the source text and its translation from the
  same screen without leaving the hub.
- **Source-language-aware resources (recipes are bidirectional)** — most base rows
  are English, so the hub translates them *into* `el` only. **Recipes are the
  exception**: a user can author a recipe directly in Greek, so the base row isn't
  always English (`recipe.language_name` — set from the recipe's text, see **Recipe
  source language** below). The recipes
  descriptor sets `source_language_field: :language_name`, which flips the hub to be
  **source-aware** for that resource: `Translations.target_locales/1` exposes **every**
  locale as a target (not just `el`), the listing/coverage queries **exclude rows
  already in the target locale** (so a Greek recipe is never offered for translation
  *into* Greek — the original bug), and the editor reads each recipe's own
  `language_name` (via `Locale.locale_of/1`) to label the Original column and to pick
  a target that differs from it (English recipe → `el`, Greek recipe → `en`). Per-item
  `:show` can never target an item's own language (`show_target_locale/3`). Other
  resources are unaffected — without the flag the queries and defaults behave exactly
  as before.
- **Auto-translate on create (recipes)** — every recipe created through
  `Food.create_recipe/1` (the single chokepoint for the manual editor, AI bot,
  URL import, and all bulk importers) is automatically enqueued for AI translation
  into each supported locale it isn't already authored in — one job per differing
  locale via `ObanWorkers.RecipeTranslationWorker` (English recipe → `el`, Greek
  recipe → `en`; a recipe with no `language_name` is treated as English). The source
  language is read off `recipe.language_name` through `Locale.locale_of/1` and the
  targets are `Locale.locales/0` minus the source, so it scales if more locales are
  added. The drafts land as `"ai_draft"` and still require human verification in the
  translation hub before counting as verified coverage — the create-time job just
  removes the manual "AI-translate all missing" step for fresh recipes.
  Recipe translation drafts are **shown to users as soon as they exist**
  (`Localization.load_recipe_translations_map/2` does not filter by status) —
  unlike ingredient names, which are gated to verified.
- **Recipe source language (detected from the text)** — `recipes.language_name` is
  decided by `Mehungry.Languages.Detection.recipe_locale/1` from the title,
  description and step descriptions (Greek-script letters vs Latin letters; Greek
  when at least half the letters are Greek; Greek typed in Latin letters reads as
  English). `Food.create_recipe/1` and `Food.update_recipe/2` both apply it
  (`put_detected_language/1`), so the web form, the mobile API, the bot and the
  importers share one rule. The tag the caller sends — the UI locale on the web
  form, the profile language on the API — is **only a fallback** for text too short
  to judge, and a tag that already names the detected locale is kept as is (a
  legacy `"Gr"` is not rewritten to `"el"`). Why: people switched the app to English
  to search ingredients and then wrote in Greek, so the recipe was tagged English,
  AI-"translated" Greek→Greek and never translated into English. The other half of
  that fix is ingredient search matching either language
  (`docs/implementation/food/ingredient_search.md`). The web form no longer
  re-stamps the language on **edit**; `update_recipe/2` changes it only when the
  edited text is in the other language, and then deletes the translation rows in
  the new source language and queues a translation into the other locale. An edit
  that keeps the language does **not** re-translate (it would overwrite verified
  translations).
- **Repairing recipes saved before detection** — `Food.RecipeLanguageRepair`:
  `mismatches/0` lists recipes whose text and tag disagree (read-only);
  `repair_all/0` corrects each tag, deletes its same-language translation rows and
  queues the missing translation (one AI translation per recipe, `:ai_agents`
  queue). Admin buttons on `/professional/recipes`: **"Check recipe languages"** →
  list → **"Fix N recipe(s)"**.
- **Locale codes** — `Mehungry.Languages.Locale` is the core-side twin of
  `MehungryWeb.Locale`: new rows are written under the ISO code (`"el"`), while coverage
  counts **both** ISO and legacy codes (`["el", "Gr"]`) so pre-existing `Gr` rows still
  count. Normalizing the legacy `Gr`↔`el` split in the data is a sensible follow-up.
- **UI** — `MehungryWeb.ProfessionalLive.TranslationsLive.{Index, Panel}` (coverage
  grid + per-resource panel), linked from the admin sidebar.

---

## SEO

- **`<html lang={locale}>`** — `views/layout/templates/root.html.heex`.
- **Canonical + hreflang** — `templates/head.html.heex` emits a locale-prefixed
  `rel=canonical` and one `<link rel="alternate" hreflang>` per supported locale plus
  `x-default` (only on indexable, `@locale`-bearing pages). `SetLocale` assigns `@locale`
  on every `:browser` request, so the head also asks `MehungryWeb.Locale.localized_path?/1`
  (a router lookup) whether the prefixed URL exists: a page with no `/:locale` twin
  (`/register`, `/login`, `/terms`, `/cookies`, `/legal`) canonicalises to its own bare
  path and emits no alternates, instead of pointing at `/en/register`, which 404s.
- **Sitemap** — `SitemapController` emits each content URL once per locale, each carrying
  reciprocal `xhtml:link` hreflang alternates (`urlset` gains the `xhtml` namespace).

See also `docs/seo.md`.

---

## Testing

- `apps/mehungry_web/test/mehungry_web/locale_test.exs` — `Locale` unit tests
  (`supported?`, `swap_path`, `data_language_name`).
- `apps/mehungry_web/test/mehungry_web/locale_routing_test.exs` — end-to-end:
  `/` → `/en/welcome` (with the chooser still offered); `/el/welcome` sets the session locale; `/xx/…` redirects to
  default; bare paths still resolve; language switch swaps the referer's prefix; and a
  localized page renders `<html lang="el">` + the Greek menu label + hreflang.

```bash
mix test apps/mehungry_web/test/mehungry_web/locale_test.exs \
         apps/mehungry_web/test/mehungry_web/locale_routing_test.exs
```

---

## Adding a new locale

1. Add the code to `config :mehungry_web, :locales` (`supported`) in `config/config.exs`.
2. Seed a matching `languages` row + a `data_language_name/1` clause if the data tables
   use a legacy code (or reuse the ISO code for new translation rows).
3. Create `priv/gettext/<code>/LC_MESSAGES/default.po` from `default.pot` and translate it
   (a first-time merge into an empty locale has nothing to fuzzy-match against; never
   re-merge an existing one — see the workflow above).
4. Add the pill to the menu switcher (`main_menu.html.heex`).
5. Backfill `*_translation` rows for the content you want localized.

---

## Done: the nutritionist workspace

The entire **nutritionist workspace** (`/nutritionist/**`, ~20 LiveViews + the shared
`MeasurementChart`/`PieChart`/`OnboardingQuestion` components) is fully wrapped in `gettext`
and translated to `el`. Appointment **emails + `.ics`** go out in the *recipient's* language
(see `docs/features/professionals/appointments_booking.md`) — localized with explicit EN/EL
variants rather than Gettext, because the core app has no Gettext backend. The bare chart
modules bring Gettext in with `use Gettext, backend: MehungryWeb.Gettext` (the new-style macro
import). The `el` translations are AI-drafted and live; a native-speaker review is still worthwhile.
**Dates, numbers and money (worklist P2-01).** Never call `Calendar.strftime/2` for a date a
person reads: use `MehungryWeb.DateFmt.strftime/2` (same format strings; in Greek it uses Greek
month/day names, the genitive month after a day — "5 Δεκεμβρίου" — and rewrites the English
orders used in the app, `"%b %d, %Y"` → `"%-d %b %Y"`), or its `short/1`, `long/1`, `day/1`.
**One form per kind of date (worklist 5-H):** `DateFmt.canonical/1` first maps every format to
the one form of its kind, day first in both languages — "5 Dec 2026" (`%-d %b %Y`, also what
`"%d/%m/%Y"` and `"%b %d, %Y"` become), "5 Dec", "Sat 5 Dec", "Saturday 5 December 2026" — so a
screen never mixes "07/12/2026" with "Dec 05, 2026". Add a new format to `@canonical` rather than
inventing another order.
`MehungryWeb.LocalTime.strftime/3` goes through it. Numbers a person reads go through
`MehungryWeb.NumFmt.num/1` (decimal comma in Greek: 77,3 kg) and money through
`NumFmt.euros/1` (60,00 € / €60.00) — display only, never into a form value or an SVG
coordinate. Typed measurements accept either mark: intake and visit changesets run
`Mehungry.Professionals.DecimalComma.normalize/2` before casting, and the inputs are
`type="text" inputmode="decimal"`. `<html lang>` follows the session locale on the workspace.
Tests: `test/mehungry_web/live/nutritionist_live/localization_test.exs` (Greek chrome renders,
`<html lang="el">`, language switch stays on the page), `test/mehungry_web/date_num_fmt_test.exs`,
`apps/mehungry/test/mehungry/accounts/user_notifier_appointment_test.exs` (EN/EL emails + `.ics`).

**Greek throughout (worklist 5-C, 2026-12-08).**
- **Condition names** come from `condition_translations` (made in the translation hub, resource
  `conditions`): `Health.localize_conditions/2` (public) via `MehungryWeb.ConditionNames.localize/1`
  (current Gettext locale) on the client file (chips + picker), the read-only record, the roster
  (`Professionals.roster_overview/2` takes the language), the research search (catalog + paper
  cards), a condition's research page, "My notes" and the article editor. Any translation status
  counts — the name is a label, not advice. The research condition search
  (`FactMining.search_conditions/1`) also matches a translated name, accent-free ("διαβητης").
- **Food names on a plan** (the printout and the client calendar's meal dialog) use the
  ingredient / recipe translation for the locale. When a nutritionist prints a plan in Greek or
  opens a client's calendar week in a Greek workspace, `History.request_week_translations/3`
  queues AI drafts for that week's foods and recipes that have **no** Greek row yet
  (`Languages.Translations.request_missing/3` → `ResourceTranslationWorker`, one job per 25
  ids, Oban-unique for an hour). Recipe drafts show at once; **ingredient names stay English until
  an admin verifies them** in the hub (the existing ingredient gate, `IngredientTranslation.live/0`).
- **Ingredient pickers**: the meal-blueprint form now uses `MehungryWeb.IngredientSearchFns`
  like the calendar and recipe form, so Greek input ("φέτα") finds foods. The shopping basket's
  USDA lookup is English-only by design (it searches the external FDC API).
- **Questionnaire prompts**: migration `20261208130000` fills `onboarding_questions.prompt_el`
  for the seeded `client_default` template and every nutritionist's `client` copy from
  `DietaryHistory.Fields` (plus "Age"), only where the Greek is blank or a copy of the English;
  `Onboarding.seed_defaults/0` heals the same way. A question a nutritionist wrote in one
  language stays as written.
- **Public profile `<title>`** is translated (`"%{name} — Nutritionist in %{city}"` →
  `"%{name} — Διατροφολόγος, %{city}"`: the comma avoids the Greek preposition, which changes
  with the city's gender).
- Lists joined for display use `·`, never `;` (the Greek question mark).
Tests: `apps/mehungry/test/mehungry/greek_throughout_test.exs`, plus cases in
`client_allergies_test.exs` (Greek condition chip) and `public_nutritionist_live_test.exs`.

**Greek wording (worklist 7-F, 2026-12-10).**
- **`/upgrade`** (the paywall) is wrapped in `gettext` end to end — cards, buttons, checkout
  states, flashes.
- **Questionnaire list**: the nutritionist's question table showed `prompt_en` whatever the
  language; it now uses `Onboarding.Question.prompt/2` like every other surface. (The Greek
  prompts were already in the database — healed on every deploy by `Onboarding.seed_defaults/0`.)
- **Claim page** `/claim/:token`: speaks the language of the nutritionist who set the account
  up (`?lang=en|el` switches; a fresh English browser still gets a Greek practice's Greek), and
  names the nutritionist instead of the account's placeholder username. The invite email
  (`deliver_client_onboarding_invite/5`) goes out in the nutritionist's language too.
- **Services**: the free intro is seeded with an English name; while it keeps it,
  `MehungryWeb.SessionTitle.service_label/1` shows it in the viewer's language ("Δωρεάν
  γνωριμία 15′") on the payments page, the booking form, the calendar and Analytics. The
  service dialog's heading is "Νέα συνεδρία" / "Νέο πακέτο", not "Νέο session".
- **One profession term**: generic Greek copy says "διαιτολόγος-διατροφολόγος" (the regulated
  title) — the directory, its call to action and the profile editor no longer mix
  "διαιτολόγος" and "διατροφολόγος".
- **Wording**: gendered words take a context (`pgettext("dietary phase", "None")` →
  "Καμία", `pgettext("research note", "Suggested")` → "Προτεινόμενη"); the confirm dialog's
  dismiss button is "Go back" / "Πίσω" (beside "Ακύρωση ραντεβού" it read as two cancels);
  sentences with a name avoid "Ο/Η %{name}" ("Θα λάβετε επιβεβαίωση με email").
- **Leaks fixed**: "Έσοδα και κρατήσεις", "Office:" on the public profile, payout country names
  (`MehungryWeb.CountryOptions.name/2`), the theme toggle's label, the template editor
  (`MealBlueprintLive.Editor`). "Dublin" in the Greek directory is data (Irish test profiles).
- **Research search** in Greek: see `docs/features/professionals/research_search.md`.
Tests: `test/mehungry_web/live/nutritionist_live/greek_wording_test.exs`,
`apps/mehungry/test/mehungry/fact_mining/query_translation_test.exs`, the Greek invite case in
`professionals_test.exs`.

## Remaining work (follow-up)

- **Gettext**: wrap hardcoded English in the remaining consumer/admin templates and translate; the
  menu and the nutritionist workspace are the reference implementations.
- **`~p` links**: deep in-page links still use bare `~p"/…"`. They *work* (both-paths
  routes + canonical), but migrate to `~p"/#{@locale}/…"` for prefix-consistent URLs.
  **Done for the recipe browser** (`RecipeBrowserLive.Index`, `/browse` + `/search/*`): recipe
  cards, the nutrient-lens chips, the search form's destinations and the modal's return path all
  carry `/#{@locale}`. This matters beyond tidiness — an unprefixed `/browse/:id` serves the
  default language to a visitor with no session, so a crawler following bare links from
  `/el/browse` never reached a Greek recipe page. A visit to the unprefixed `/browse` now moves
  onto prefixed URLs at the first search or card click.
- **Declined words inside a phrase**: Greek needs a different form of a noun after a
  preposition ("Υψηλή σε σίδηρο", not "σε Σίδηρος"), so a phrase cannot interpolate the display
  name. Use a Gettext **context** for the in-phrase form — `MehungryWeb.NutrientLabels.claim_name/1`
  (`pgettext("claim", name)`) is the reference. A locale must translate every entry under the
  context: a missing one falls back to the English msgid, not to that locale's display name.
- **Optional**: a language toggle in the compact mobile bottom-nav; consolidating the
  `el↔Gr` mapping so core and web share one definition.

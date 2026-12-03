# Hashtags

How hashtags work across Mehungry — the data model, how tags get **onto** a
recipe, and where they get **read back out** (browse/search, post cards, SEO
sitemap, social captions). Hashtags in this app are a recipe-only concept: there
is no post-level or user-level hashtag.

> The canonical schema card is [`entities/hashtag.md`](../implementation/entities/hashtag.md). This
> doc is the cross-cutting *usage* map.

## Data model

Two tables, a classic many-to-many between recipes and reusable tags.

| Table | Schema | Key columns |
|---|---|---|
| `hashtags` | `Mehungry.Hashtag` (`lib/mehungry/hashtag.ex`) | `title` (unique index) |
| `recipe_hashtags` | `Mehungry.Food.RecipeHashtag` (`lib/mehungry/food/schemas/recipe_hashtag.ex`) | `recipe_id`, `hashtag_id` |

- Migrations: `20241120111737_add_hashtags_table.exs`,
  `20241120134320_add_recipe_hashtag.exs`. Both FKs `on_delete: :delete_all`;
  indexed on `hashtag_id` and `recipe_id`.
- `hashtags.title` has a **unique index**, so a tag is deduplicated by text and
  reused across recipes (this is what makes `/search/hashtag/:tag` meaningful).
- `Mehungry.Hashtag.get_hashtag_by_title/1` is the reuse lookup used everywhere a
  tag needs to be created-or-found.
- `RecipeHashtag` carries a virtual `temp_id` (form assoc plumbing) and a
  `maybe_mark_for_deletion/1` helper for `on_replace` editing. The parent
  `Recipe` declares `has_many :recipe_hashtags, on_replace: :nilify`.

## The shared reconciliation routine — `Food.ensure_recipe_hashtags/1`

`Mehungry.Food.Recipes.ensure_recipe_hashtags/1` (delegated on the `Food` facade,
`recipes.ex`) is the **one idempotent routine** behind every path that should connect a recipe
to its tags — additive, except that it **retracts diet claims the ingredients
contradict** (see below). It:

1. re-parses the recipe's `description` for `#tags` (reconnect — see path 1 below),
2. derives the tags the recipe **earns** — diet tags from its ingredients
   (`Food.DietClassifier.classify/1`) and nutrition tags from its numbers
   (`Food.NutritionTags.for_recipe/1`) — and retracts guarded tags it has not earned, and
3. get-or-creates each desired `Hashtag` and inserts any missing `RecipeHashtag`
   join row.

Apart from contradicted diet claims it **never deletes** join rows, and it never
deletes hashtags (stale tags are left to be reclaimed). It returns `{:ok, added_count}`. `create_recipe`/`update_recipe` call it after a
successful write, so manual, AI, and bot creation all get the same treatment; the
admin reconciliation sweep calls the exact same function, so the create path and
the sweep can never diverge.

### Automatic tags — earned, never taken on trust

Seven tags are assigned by rule, with no AI: four **diet** tags from the ingredients
(`Food.DietClassifier`) and three **nutrition** tags from the numbers
(`Food.NutritionTags`). They are *guarded*: a recipe holds one only while it earns it.
`ensure_recipe_hashtags/1` links the earned ones and, for a guarded tag the recipe has
**not** earned (typed in a description by an author or the AI, or linked by an earlier
save), it

- does **not link** it,
- **unlinks** it if already linked, and
- **removes it from the recipe's description**, so no surface (page, JSON-LD keywords,
  API, social caption) repeats the claim; a warning is logged with the recipe id.

This matters because a diet tag is a safety statement — the meal planner serves a
vegetarian client only recipes tagged `#vegetarian`. It is what let a Fasolada listing
anchovies and pepper steak stand as `#vegetarian #dairy-free`.

| Tag | Earned when | Guarded spellings |
|---|---|---|
| `vegan` | no meat, fish, dairy, egg or honey | vegan, plant-based, plantbased, βίγκαν |
| `vegetarian` | no meat or fish | vegetarian, veggie, meatless, meat-free, χορτοφαγικό/-ή |
| `pescatarian` | **contains fish** and no meat (a plant recipe may claim it, but is not auto-tagged) | pescatarian, pescetarian |
| `dairy-free` | no dairy | dairy-free, dairyfree, lactose-free |
| `high-protein` | protein supplies ≥ 20% of the energy (EU Reg 1924/2006) | high-protein, highprotein, protein-rich |
| `high-fiber` | ≥ 3 g fibre per 100 kcal (EU Reg 1924/2006) | high-fiber, high-fibre, highfiber |
| `low-carb` | net carbs (carbs − fibre) ≤ 20 g per serving **and** < 26% of the energy (our definition — there is no legal one) | low-carb, lowcarb |
| *(never)* | `keto` is guarded and never earned | keto, ketogenic |

A vegan recipe also earns `vegetarian` and `dairy-free`. Claims that can't be checked
(`#gluten-free`, `#nut-free`, `#healthy`) are **not** guarded and pass through as typed.
**Gluten-free is deliberately not automatic:** the EU claim means under 20 ppm including
cross-contamination, which an ingredient list cannot establish.

#### Diet tags — strict, fail closed (`diet_classifier.ex`)

A diet is satisfied only when all of these hold; otherwise no tag:

1. **Every ingredient has a category** (and the recipe has ingredients).
2. **No ingredient is in a category of the excluded food.** Keyword matches on the
   category name — `@meat_keywords`/`@fish_keywords`/`@dairy_keywords`/`@egg_keywords`
   in `categories.ex`, read through `Categories.diet_category_index/0`. The table holds
   two vocabularies, USDA SR/Foundation ("Beef Products", "Dairy and Egg Products") and
   the FNDDS survey set ("Meat mixed dishes", "Chicken, whole pieces", "Cheese", "Eggs
   and omelets"); until 2026-12-03 the keywords only knew the first, so "Pepper steak"
   and "Cream cheese" passed as plant foods and a chicken salad could be tagged `#vegan`.
   Plant foods named after animal ones ("Plant-based milk", "Soy and meat-alternative
   products") are exempted by `@plant_lookalikes`. An egg filed under "Dairy and Egg
   Products" is not counted as dairy.
3. **No ingredient is in an opaque category** (`@opaque_keywords`) — ready-made or mixed
   foods that may hide the excluded food:
   - `:meat_fish` (blocks **every** diet tag): mixed dishes, sandwiches, pizza, burritos,
     nachos, soups, sauces and gravies, stews, fried rice, ramen, fast/restaurant foods,
     meals/entrees, baby food, gelatin desserts, "… dishes";
   - `:dairy_egg` (blocks **vegan** and **dairy-free** only): baked goods, candy,
     chocolate, puddings, mashed potatoes, margarine, cereal/nutrition bars, formula,
     smoothies. Baking powder, baking soda and yeast (filed under "Baked Products") are
     exempt (`@staple_prefixes`).
4. **No ingredient name contains a word for the excluded food** (`@meat_words`,
   `@fish_words`, `@dairy_words`, `@egg_words`, honey for vegan) — "Beans, baked, with
   pork", "Noodles, egg". Plant phrases are set aside first (`@plant_phrases`: peanut
   butter, coconut milk, vegetable stock, oyster mushroom, butter beans…).
5. **Neither the recipe title nor its method steps contain such a word.** The ingredient
   list can be incomplete: an imported Angel Food Cake whose "egg whites" line matched
   no ingredient looked vegan from its list alone; the method still says "beat the egg
   whites".

A wrong hit in rules 3–5 only withholds a tag, which is the safe direction. The cost is
that some genuinely vegetarian or vegan recipes go untagged — one that uses a ready-made
sauce, or whose method says "cream the sugar".

`Categories.diet_category_ids/2` — the list behind profile food rules and the planner's
ingredient search — is **not** affected by rules 3–5; it stays the certain-animal
categories only.

#### Nutrition tags (`nutrition_tags.ex`)

Read from the stored `recipes.nutrients` via `NutrientUtils.macro_summary/1`; the rules
are relative to energy, so they don't depend on the unknown cooked weight. No tag unless
the recipe's nutrient-data coverage (`recipes.nutrient_coverage`, written by
`put_nutrient_info/2`) is at or above `NutrientClaims.coverage_floor/0` (0.75), the recipe
has energy, and — for `low-carb` — the servings count is known. A recipe whose nutrients
were never computed (`nutrient_coverage` nil) is left alone: unknown is not contradicted.
Because the numbers are written asynchronously, `RecipePutNutrientsWorker` calls
`ensure_recipe_hashtags/1` again after each nutrient write.

#### Limits

- These are dietary-preference labels, **not allergen guarantees** — category, name and
  text checks are not a lab test.
- Ingredient names are matched in English (the USDA names); a user-created ingredient
  named in Greek is judged by its category alone.

**After changing any keyword/word list or rule, run "recompute all nutrients" on
`/professional/recipes`** — it recomputes coverage and reconciles the tags of every
stored recipe. ("Reconcile hashtags" alone is enough for a diet-only change.)

## How tags get onto a recipe

There are **two independent ingestion paths**, and they don't share a
normalization routine — worth knowing when debugging why a tag did/didn't attach.
Both are then reconciled by `ensure_recipe_hashtags/1` above (which also adds the
diet tags).

### 1. Manual recipes — parsed from the description string

When a user creates/edits a recipe, `Food.Recipes` extracts hashtags from the
free-text **description** (`lib/mehungry/food/recipes.ex`):

- `get_recipe_hashtags/1` → `get_hashtags_string/1` scans the description with
  `@hashtag_regex` (`~r/#([\p{L}\p{N}_-]+)/u`), extracting each `#tag` body, and
  maps each to either `%{"hashtag_id" => existing.id}` (reuse) or
  `%{hashtag: %{title: title}}` (create). The result is injected as
  `recipe_hashtags` via `Mehungry.Utils.put_map` before the changeset runs (see
  `create_recipe`/`update_recipe`, ~lines 499, 537).
- The regex strips surrounding punctuation (`#vegan,` and `(#dinner)` yield
  `vegan`/`dinner`), splits on any whitespace (not just spaces, so newline-separated
  tags work), is Unicode-aware (non-Latin tags survive), and ignores a bare `#`.
  Titles are `Enum.uniq`'d so the same tag repeated in one description can't
  double-insert or violate the unique-title index.

### 2. Recipe changeset — reuse-by-title on structured assoc input

`Recipe.changeset/2` runs `get_hashtags/1` (`schemas/recipe.ex`) over any
`"recipe_hashtags"` already in attrs: entries with a `hashtag_id` pass through;
entries carrying a nested `hashtag.title` are looked up by title and collapsed to
`%{"hashtag_id" => existing.id}` when the tag already exists. Then
`cast_assoc(:recipe_hashtags, required: false)` persists them. This is the safety
net that keeps the unique-title index from being violated.

### 3. AI-generated recipes — array → `#`-prefixed description

The AI pipeline keeps hashtags as a **separate `hashtags` array** all the way
through generation, then folds them back into the description text so path #1
picks them up on insert:

- `AI.Agents.RecipeAgent` and `AI.RecipeGenerator` both prompt for a `hashtags`
  array of **4–6 bare keywords with no `#`** and explicitly forbid hashtags in the
  `description` field.
- At assembly time each builds `hashtag_str` = `" " <> Enum.map_join(tags, " ",
  &"##{&1}")` and appends it to the description
  (`recipe_agent.ex` ~848, `recipe_generator.ex` ~457). So the persisted recipe's
  description ends with the `#tags`, and the normal description-parsing path turns
  them into `recipe_hashtags`.
- **Persona gating:** a `hashtags` array is only requested when the persona opts
  in. `AI.Bot.Persona` has `uses_hashtags` (boolean, default `false`);
  `RecipeAgent.hashtag_directive/1` and `persona_polish_hashtags/1` emit "leave the
  hashtags array empty — this voice does not use hashtags" for folksy personas
  (grandma, tavern) and only ask for tags when `uses_hashtags` is true. See
  [`ai/ai_bot_personas.md`](../implementation/ai/ai_bot_personas.md).
- Preview/struct-building code paths that don't persist tags set
  `recipe_hashtags: []` (`ai/bot.ex` ~104, `oban_workers/recipe_publish_worker.ex`
  ~65).

## How tags are read back out

### Browse / search
- Route: `localized_live("/search/hashtag/:hashtag", RecipeBrowserLive.Index, :index)`
  (`router.ex` ~325) — locale-prefixed, e.g. `/en/search/hashtag/vegan`.
- `RecipeBrowserLive.Index.apply_action(:index, %{"hashtag" => …})` normalizes to a
  displayed `#tag` and calls `handle_search/2`. **These pages are `noindex, follow`
  (set via a `:noindex` assign the shared `head.html.heex` reads) and are NOT in the
  sitemap** — they are thin, near-duplicate internal search views re-slicing one
  shared recipe pool, so they stay crawlable for discovery without the index-bloat
  cost (SEO audit, 2026-11-13; see `docs/growth/seo.md`).
- The search bar also treats a leading `#` as a **power-user prefix**: typing
  `#vegan` routes to hashtag search (leading `@` = ingredient search) via
  `Food.search_hashtag1/1`.
- Query helpers live in `Food.IngredientQueries` (delegated on the `Food` facade):
  - `search_hashtag/1` — exact-title lookup, preloads
    `recipe_hashtags: [recipe: [recipe_ingredients: :ingredient]]`.
  - `search_hashtag1/1` — strips the `#`, joins `Recipe ⋈ RecipeHashtag ⋈ Hashtag`
    on title (**case-insensitive**, `lower(title) = lower(tag)`, `distinct`), returns
    `{query, list_recipes(query)}` for cursor pagination. Case-insensitivity collapses
    `/search/hashtag/Greek` and `…/greek` onto one recipe pool — the exact match
    previously split the intent and left one of each case-variant pair empty.

### Rendering on recipe cards / posts
- `RecipeComponents.recipe_tags/1` renders each loaded hashtag via `recipe_tag/1`,
  which links to `~p"/search/hashtag/" <> title` and displays `#title`. It filters
  to hashtags actually preloaded with a title (`loaded_hashtags/1`), so it is safe
  to call on the cached recipe path even if `:hashtag` isn't preloaded
  (`recipe_components.ex` ~239–290). It's rendered on the recipe **detail** view
  (`recipe_details_component.ex`, used by both `RecipeDetailsLive` and
  `RecipeBrowserLive`'s show action). `get_recipe!` preloads
  `recipe_hashtags: [:hashtag]` so the titles/links are available.
- Home feed post cards (`home_live/components/post_card.html.heex` ~225) render
  `@post.reference.recipe_hashtags`, each linking to `/search/hashtag/<title>`.
  `Posts.get_post!`/`list_posts` preload `recipe_hashtags: [:hashtag]`.
- Home feed post cards (`home_live/components/post_card.html.heex` ~224) render
  `@post.reference.recipe_hashtags`, each linking to `/search/hashtag/<title>`.
- `Posts` preloads `recipe_hashtags: [:hashtag]` on recipe references
  (`posts.ex` ~51, 71, 149) and `Food.Recipes` preloads `recipe_hashtags: [:hashtag]`
  in its standard recipe loads (`recipes.ex` ~30).

### SEO / sitemap
- `SitemapController` selects distinct hashtags joined through `RecipeHashtag`
  and emits localized `/search/hashtag/<url-encoded-title>` entries into
  `sitemap.xml` (`sitemap_controller.ex` ~23, 110). Each tagged-recipe listing is a
  crawlable landing page. See [`seo.md`](seo.md).

### Social captions
- Social captions **use the recipe's own hashtags** (`Mehungry.Social.RecipeFacts`):
  the linked titles as bare words (`high-protein` → `#highprotein`; a network
  cuts a hashtag at the hyphen), claim and diet tags first, the brand tag
  `#m3hungry` last. Instagram gets at most 5 in all (its cap), Facebook 2,
  Pinterest none (it reads sentences). Hashtags written inside the description
  are taken out of the post text so they don't count against the cap.
- The same linked tags decide the **diet words** in the post's first lines
  ("Vegan", "Vegetarian", "Dairy-free"): a linked diet tag is an earned one, so
  the caption can state it. "High in protein" / "High in fibre" come from
  `Food.NutritionTags.for_recipe/1` directly. `low-carb` stays a hashtag only —
  it is not an authorised EU nutrition claim.
- What the captions say, per network, is in
  [`social_publishing.md`](social_publishing.md) → *What a post says*.

## Diet mode — filtering browse/home by `#vegan`/`#vegetarian`

A user whose profile sets a Vegan/Vegetarian diet has the browse and home feeds
filtered to the matching hashtag, with a toggleable badge at the top.

- The mode is **derived from the user's persisted profile category rules** — there
  is no stored diet label. `Food.Categories.diet_mode_for_category_rules/1`
  (delegated on `Food`) reverses `diet_category_ids/2`: it returns `:vegan` when the
  user's excluded categories cover the vegan-excluded set, else `:vegetarian`, else
  `nil` (guarding against an empty/unseeded vocabulary). `Accounts.diet_mode/1`
  resolves it for a user from their `UserCategoryRule`s.
- `RecipeBrowserLive` (`recipe_browser_live/index.ex`): `mount` assigns `:diet_mode`
  (+ `:diet_mode_available`); `handle_search/2`'s default-browse (`nil` query) branch
  filters via `Food.search_hashtag1("#" <> mode)`. An explicit search (`#`/`@`/text/
  condition) overrides the mode. `toggle_diet_mode` flips it and re-runs the search.
- `HomeLive` (`home_live/index.ex`): the in-memory `all_posts` feed is filtered to
  posts whose recipe carries the mode's hashtag (`filter_by_diet/2`); `toggle_diet_mode`
  re-filters `all_posts_all` and resets the stream.
- Both render a "#vegan/#vegetarian mode on/off" badge in their template headers.

## Reconciliation sweep (admin)

Production drift (recipes not connected to the tags they should have) is repaired by
an admin sweep on **`/professional/recipes`** (`ProfessionalLive.Recipes`), built on
the Oban-UI-connected reference pattern (`docs/reference_architecture/oban_ui_connected_worker.md`):

- Durable tracking: `Mehungry.Food.HashtagReconciliation` (one row per recipe,
  `pending → processing → completed|failed`, `tags_added`), commanded/broadcast by
  `Mehungry.Food.HashtagReconciliations` (global topic, full-row terminal broadcast +
  lightweight `processing` signal).
- Worker: `Mehungry.ObanWorkers.HashtagReconciliationWorker` on the dedicated
  `hashtag_reconcile` queue (concurrency 1); one job per recipe, calls
  `Food.ensure_recipe_hashtags/1`.
- UI: the "Reconcile hashtags" button fans out one job per not-yet-completed recipe
  (`start_async`); a coalesced (400 ms flush) aggregate progress bar shows the
  pending/processing/completed/failed counts live. "Reset" clears the tracking rows.

## Bulk deletion note

Recipe cascade-delete tooling (admin `/professional/recipes`) explicitly accounts
for `recipe_hashtags` among the child rows removed with a recipe
(`professional_live/recipes.html.heex` ~228); the FK `on_delete: :delete_all` also
covers this at the DB level.

## Gotchas / observations

- **Two parsers, one goal.** Description-string parsing (`get_hashtags_string/1`)
  and structured-assoc reuse (`Recipe.get_hashtags/1`) both dedupe by title but via
  different code. Description parsing now strips surrounding punctuation and dedupes
  repeats, so `#vegan,` and `#vegan` collapse to one `vegan` tag.
- **AI tags round-trip through text.** Even though the AI keeps a clean `hashtags`
  array, it's serialized back into the description with `#` and re-parsed on save —
  so AI recipes go through the same description parser as manual ones.
- **`title` is the identity.** No slug/normalization column; case and punctuation
  in `title` are load-bearing for the unique index, search joins, and URLs.
  `Hashtag.changeset/2` now carries `validate_required(:title)` +
  `unique_constraint(:title)`, so the get-or-create race in
  `ensure_recipe_hashtags/1` surfaces a changeset error (re-read the winner) rather
  than a raw DB exception.
- **No post/user hashtags.** Despite the `Posts` context preloading them, tags are
  always a property of the referenced *recipe*, not the post itself.

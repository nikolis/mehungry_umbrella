# Recipe

Table `recipes` · Schema `Mehungry.Food.Recipe` (`food/schemas/recipe.ex`).
Index: [`entities.md`](entities.md). Behavior/context: [`../food/recipes.md`](../food/recipes.md).

The hub of the food model — a user-authored recipe with steps, ingredients, hashtags,
and a computed nutrition map.

## Fields

| Field | Type | Notes |
|---|---|---|
| `title` | string | required; unique per user (`title_user_index`) |
| `description` | string | free text (may carry `#hashtags` appended by AI) |
| `author`, `cousine` | string | |
| `servings` | integer | |
| `difficulty` | integer | default `1` (1=easy, 2=medium, 3=hard) |
| `cooking_time_{lower,upper}_limit` | integer | minutes; `lower` required. Total time = prep `lower` + cook `lower` (`Food.total_time_minutes/1`) |
| `preperation_time_{lower,upper}_limit` | integer | minutes; `lower` required *(spelling kept)* |
| `private` | boolean | Hidden from everyone but the owner, the admin, and a person who has the recipe on their own calendar. One rule, `Food.can_view_recipe?/2`, for every single-recipe surface (web pages + `/api/v1`, a refusal is a 404); listings go through `Food.Recipes.public_only/1` (browse, search, feed, another person's created list). A private recipe cannot be posted to a social network |
| `list_image_url`, `image_url`, `detail_image_url`, `recipe_image_remote`, `original_url` | string | |
| `primary_nutrients_size` | integer | |
| `nutrient_coverage` | float | Derived: share (0.0–1.0) of the recipe's grams from ingredients with nutrient data; written by `Recipes.put_nutrient_info/2`, nil until first computed. Gates the nutrition hashtags (`Food.NutritionTags`) |
| `nutrients` | map | **computed & stored** — see [`../food/nutrition_calculation.md`](../food/nutrition_calculation.md) |
| `meal_roles_classified_at` | utc_datetime | **derived**; set when the meal-role classifier has attempted the recipe (even with no result) — see [`../food/meal_roles.md`](../food/meal_roles.md) |
| `times_estimated_at` | utc_datetime | **derived**; set when the AI time estimator has attempted a recipe that had no prep/cook time (even with no result) — see [`../food/recipe_times.md`](../food/recipe_times.md) |
| `quality_status` | string | **derived**; the recipe filter's verdict: nil unchecked · `passed` · `failed` (forced private, no cover image) · `rechecking` · `approved` (admin override) — see [`../food/recipe_quality_filter.md`](../food/recipe_quality_filter.md) |
| `quality_reasons` | string[] | **derived**; why it failed: `too_few_ingredients`, `too_little_food`, `no_real_steps`, `ai_not_a_recipe` |
| `quality_note` | text | **derived**; the AI judge's one-sentence explanation |
| `quality_checked_at` | utc_datetime | **derived**; set once the filter's verdict is final (nil = the admin sweep still has to check it) |
| `meal_only` | boolean, default false | **derived**; true on a version a nutritionist adapted for one client calendar meal (`Food.MacroAdapter`, `meal_only: true`): left out of every recipe list via `Food.Recipes.listable/1`; visible to the owner and the owner's current nutritionist (`can_view_recipe?/2`) |
| `adapted_from_recipe_id` | FK → recipes, nullable (`on_delete: :nilify_all`) | Set on a private copy saved from the macro adapter (`Food.MacroAdapter`): the recipe it was adapted from. See [`../../features/recipe_macro_adapter.md`](../../features/recipe_macro_adapter.md) |
| `embedding` | pgvector, `load_in_query: false` | **derived**; written by `RecipeEmbeddingWorker`, read by `Search.RecipeVectorSearch` inside SQL only. **Never loaded into the struct** (`recipe.embedding` is nil after a normal query; select it explicitly if ever needed): the ~6 KB vector used to ride along on every recipe preload (calendar weeks, plan drafts) |
| `condition_flags` | array\<map\> | **virtual**; filled at display by `MehungryWeb.RecipeFlags` for opted-in users: `%{condition, compound, recommendation, severity}` |

## Relationships

- `belongs_to :user` → [User](user.md)
- `belongs_to :adapted_from_recipe` → Recipe (self-reference; the original of a macro-adapted copy)
- `belongs_to :language` → [Language](language.md) (**FK by `name`**, field `language_name`)
- `has_one :post` · `has_many :comments`, `:annotations`, `:user_recipes`
- `has_many :meal_roles` → `Mehungry.Food.RecipeMealRole` (table `recipe_meal_roles`)

### Meal roles

`has_many :meal_roles` — `Mehungry.Food.RecipeMealRole` (`food/schemas/recipe_meal_role.ex`),
one row per role the recipe can play in a meal (multi-label; vocabulary fixed in
`Mehungry.Food.MealRoles`: breakfast, main, dinner, soup, salad, side, meze, snack, dessert,
drink, pre_workout, post_workout, component). Fields: `role`, `source` (`ai`|`manual`), `confidence`,
`reviewed`, `reviewed_by_id` → [User](user.md), `reviewed_at`. Unique
`(recipe_id, role)`; `on_delete: :delete_all` from the recipe. Read by the AI meal
planner; reviewed at `/professional/recipe-meal-roles`. Full behaviour in
[`../food/meal_roles.md`](../food/meal_roles.md).

### Steps

`embeds_many :steps` — `Mehungry.Food.Step` (`food/schemas/step.ex`) is embedded, so
steps live inline in the `recipes` row (no table). Fields: `title`, `description`
(required — the step text; AI folds an optional `tip` into it), `index` (required —
order), plus virtual `delete`/`temp_id` for LiveView add/remove (a step self-marks
`action: :delete`).

### Ingredients

`has_many :recipe_ingredients` *(on_replace: :delete)* — the join
`Mehungry.Food.RecipeIngredient` (`food/schemas/recipe_ingredient.ex`) links a recipe
to an [Ingredient](ingredient.md) at a `quantity`, resolved to **either** a
[MeasurementUnit](measurement_unit.md) **or** a description-only ingredient portion
*(see [Ingredient → Portions](ingredient.md#portions))*:

- Fields: `quantity` (required), `ingredient_allias` *(spelling kept)*, virtual
  `unit_selection` (form-only: `>=0` → `measurement_unit_id`, `<0` →
  `-ingredient_portion_id`), virtual `delete`/`temp_id`.
- `belongs_to :recipe`, `:ingredient` (required), `:measurement_unit` (nullable),
  `:ingredient_portion` (nullable).
- `changeset/2` splits `unit_selection` into the real FKs, then re-derives
  `ingredient_portion_id` from `(ingredient_id, measurement_unit_id)` via
  `prepare_changes/2` at save (grams / no match → nil portion = "already grams").
  Full model in [`../food/measurement_units_and_portions.md`](../food/measurement_units_and_portions.md).
- Helpers: `unit_selection_value/1`, `unit_label/1` (unit name → portion description → `"g"`).
- *Note:* four `foreign_key_constraint` calls on non-existent names are dead no-ops
  (`SCHEMA_NOTES.md`).

### Hashtags

`has_many :recipe_hashtags` *(on_replace: :nilify)* — the join
`Mehungry.Food.RecipeHashtag` (`food/schemas/recipe_hashtag.ex`) links a recipe to a
[Hashtag](hashtag.md) (virtual `temp_id`). `Recipe.changeset/2` pre-resolves incoming
hashtags to existing `hashtag_id`s (`get_hashtags/1`) so duplicates reuse a tag.

### Social posts

`recipe_social_posts` (`Mehungry.Social.RecipePost`) — one row per post of the
recipe to Facebook / Instagram / Pinterest / TikTok by its author: `user_id`, `recipe_id`
(both `on_delete: :delete_all`), `platform`, `remote_id` (the network's post id,
unique per platform), `media_type` (`image`, or `video` for an insight video
posted as an Instagram or Facebook Reel, a Pinterest video pin or a TikTok video), `target_id`/`target_name`, `permalink`, `posted_at`, and
the last statistics read (`stats` map, `stats_fetched_at`, `stats_error`).
Written by `Mehungry.Social.share_recipe/4` and, for videos, by
`Mehungry.Social.VideoPosts`, whose queued attempts live in
`social_video_post_attempts` (`Mehungry.Social.VideoPostAttempt`: `user_id`,
`recipe_id`, `video_id` → `recipe_insight_videos`, `platform`,
`target_id`/`target_name`, `text`, `status`, `error`,
`recipe_social_post_id`). See
[`../../growth/social_publishing.md`](../../growth/social_publishing.md).

## Constraints

- Unique `title_user_index` on `(title, user_id)`.
- Required: `title`, `language_name`, `user_id`, `cooking_time_lower_limit`,
  `preperation_time_lower_limit`; `recipe_ingredients` is `cast_assoc(required: true)`.

## Referenced by

[`../food/recipes.md`](../food/recipes.md) · [`../food/nutrition_calculation.md`](../food/nutrition_calculation.md) · [`../food/meal_roles.md`](../food/meal_roles.md) · [`../ai/ai.md`](../ai/ai.md)

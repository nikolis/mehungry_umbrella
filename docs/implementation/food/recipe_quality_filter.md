# Recipe filter — non-recipes stay private

**Status:** shipped 2026-12-03. Existing recipes are checked by running the sweep on
`/professional/recipes` once after deploy.

## Why
Web users cannot choose "private", so every saved recipe was public, indexed (schema.org
`Recipe` JSON-LD) and given an AI cover image — including entries that are not recipes
at all. The trigger was recipe 256, "Fresh Summer Salad": one ingredient at 1 gram and
the single step "Chop tomatoes into slices". The filter keeps such entries **private**,
tells the author why, and spends no cover image on them.

## The verdict — `recipes.quality_*`
`Mehungry.Food.RecipeQuality` writes four derived columns (never cast from params):

| column | meaning |
|---|---|
| `quality_status` | `nil` unchecked · `passed` · `failed` (forced private) · `rechecking` (a failed recipe whose edit passes the rules and awaits the AI judge — still private) · `approved` (admin override) |
| `quality_reasons` | reason codes, below |
| `quality_note` | the AI judge's one-sentence explanation (admin page only) |
| `quality_checked_at` | set once the verdict is final; nil = the sweep still has to look at it |

## Two stages

**1. Rules — instant, at save** (`rule_reasons/1`, pure):

| code | fails when |
|---|---|
| `too_few_ingredients` | fewer than 2 distinct ingredients |
| `too_little_food` | total ingredient weight ÷ servings < 20 g. Weights come from `NutrientCalculation.calculate_gram_weight/5`; the rule is **skipped** if any row's weight cannot be resolved (a legacy row with no portion would count as 0 g) |
| `no_real_steps` | no steps, or all step text together under 40 characters |

**2. AI judge — background, only for recipes that pass the rules.**
`Mehungry.AI.RecipeQualityJudge` (Haiku, one JSON prompt, behind the
`:recipe_quality_judge` config seam; `RecipeQualityJudgeStub` in tests). The prompt is
lenient: it fails only clear non-recipes (test entries, gibberish, placeholders,
non-food, content unrelated to the title) and accepts simple real dishes in any
language. A failure is stored as `ai_not_a_recipe` plus the judge's note. An id the
model leaves out counts as a pass.

**Exempt:** imports (`recipes.source` set — MyPlate / Gutenberg / UniTools are
admin-curated and staged private on purpose) and `approved` recipes.

## At save — `check_after_save/3`
Called at the end of `Food.create_recipe/1` and `Food.update_recipe/2`, which return
the recipe with its verdict fields current.

| case | result |
|---|---|
| rules fail | `private: true`, `failed`, no image job, no AI call |
| rules pass, new recipe | public as before; the judge is queued |
| judge passes | `passed`; **the cover image is queued here**, not in `create_recipe` |
| judge fails | `private: true`, `failed`, owner notified, no image |
| judge unreachable after 3 attempts | `fail_open/1`: the recipe is let through (image queued, a held recipe published) but left unstamped, so the next sweep judges it |
| a failed recipe is edited | re-checked. It stays private (`rechecking`) until rules **and** judge pass, then becomes public again — unless that save asked for `private: true` |
| an update that changes no content (e.g. the image worker writing `image_url`) | rules only, no new AI call |

Sending `private: false` cannot publish a failed recipe: every save re-forces it.

`RecipeImageWorker` also refuses a `failed` / `rechecking` recipe, which covers the
owner "regenerate image" buttons, retries and races.

The check can be switched off with `config :mehungry, :recipe_quality_on_save, false`.
It is **off in the test env** (the shared fixtures save one-ingredient recipes); the
filter's own tests switch it on.

## What the author is told
`MehungryWeb.RecipeQualityMessages` turns the reason codes into one sentence (Gettext,
EN + EL) used in three places:

- the **save flash** on `/create_recipe` (an error flash instead of "Recipe created");
- an owner-only **notice on the recipe page** (`#recipe-quality-notice` in
  `RecipeDetailsComponent`);
- the `/api/v1` recipe payload: `quality_status`, `quality_reasons`, `quality_message`.

A verdict that arrives later — the AI judge, or the sweep — also emits a
`recipe_filter_failed` notification (subject `recipe`, `data.recipe_title`,
`data.reasons`), once per recipe.

## Sweep over existing recipes
"Run recipe filter (N unchecked)" on `/professional/recipes` →
`Food.enqueue_recipe_quality_sweep/0`. The
[Oban-UI-connected pattern](../../reference_architecture/oban_ui_connected_worker.md):
one `recipe_quality_runs` row (`processed` / `total` / `failed_count`),
`RecipeQualityCheckWorker` on `:ai_agents` taking 20 recipes per job and re-enqueueing
itself, `{:recipe_quality_run, run}` broadcasts on `"recipe_quality_runs"`.

- Pending = `quality_checked_at IS NULL`, not approved, not an import.
- Each batch runs the rules first and sends only the survivors to the judge. Every
  attempted recipe is stamped, so a run always ends.
- A failed recipe goes private and its owner is notified. **An image it already has is
  kept**, and the sweep never queues a new cover image for a recipe that passes.
- If the judge cannot be reached the run stops as `failed`; running it again continues
  with what is left.

## Admin override
The same page lists every `failed` recipe (title, owner, reasons, judge's note) with an
**Approve** button → `Food.approve_recipe_quality/1`: `approved`, public, a cover image
if it has none. An approved recipe is never filtered again.

## Files
- `apps/mehungry/lib/mehungry/food/recipe_quality.ex` — rules, save hook, verdicts, sweep
- `apps/mehungry/lib/mehungry/ai/recipe_quality_judge.ex` — the AI judge
- `apps/mehungry/lib/mehungry/oban_workers/recipe_quality_check_worker.ex` — single recipe (`:default`) + sweep batch (`:ai_agents`)
- `apps/mehungry/lib/mehungry/food/schemas/recipe_quality_run.ex`
- `apps/mehungry_web/lib/mehungry_web/recipe_quality_messages.ex`
- Tests: `apps/mehungry/test/mehungry/food/recipe_quality_test.exs`, and in the web app
  `controllers/api/v1/recipe_quality_test.exs`, `live/recipe_quality_notice_test.exs`,
  `live/professional_live/recipes_test.exs`

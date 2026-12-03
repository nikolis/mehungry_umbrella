# Recipe Insight Social Graphics

Generates eye-catching, shareable social-media graphics from an existing recipe:
the recipe's real photo composited with a deterministic insight overlay — a
macronutrient donut + a "Rich in <family>" / condition / macro badge, the
AI-written headline, and the m3hungry wordmark.

**Hybrid by design.** The *data* (donut proportions, gram labels, calorie count)
is drawn deterministically from the recipe's computed nutrition so it is always
truthful; only the **headline + caption** come from AI. Generative image models
are never used to draw the numbers (they render charts/figures unreliably).

## Pipeline

`MehungryWeb.RecipeSocialGraphicWorker` (Oban `:ai_agents` queue, lives in the
web app because it drives the web-only renderer):

1. **Select** — `Mehungry.AI.RecipeInsight.candidates/1` ranks the recipe's most
   differentiated characteristics from data we already compute:
   `compound` (via `Food.compounds_for_recipe/1`, polyphenols first; the generic
   `"other"` family is excluded) → `health` (`Health.flags_for_recipe/2`,
   `"encourage"` only) → `macro` (per-serving high-protein / low-cal / high-fiber
   thresholds) → `balanced` fallback. `macros/1` reads the cached `recipe.nutrients`
   jsonb (`Energy`/`Protein`/`Total Fat`/`Carbohydrates`, divided by `servings`).
2. **Caption** — `Mehungry.AI.InsightCaptioner.generate/2` (the quota-metered AI
   step, via `AI.Client`) picks the single best candidate and writes a `headline`
   (drawn on the card) + `caption` (post copy). `fallback/2` produces both
   deterministically from the top candidate if the AI call fails.
3. **Render** — `MehungryWeb.InsightGraphic.render/2` (`:image`/`vix` + an SVG
   overlay rasterised via `svgload`) → 1080×1080 JPEG binary.
4. **Store** — `Mehungry.Storage.put/3` → public URL.
5. **Persist** — a `Food.RecipeSocialGraphic` row (`recipe_social_graphics`:
   `image_url`, `source_image_url` — the recipe cover it was composited from —
   `insight_type`, `headline`, `caption`); newest is what the share UI offers.
6. **Meter + broadcast** — `Subscriptions.record_usage/2` on success; PubSub on
   `recipe_social_graphic:<id>` so the triggering LiveView swaps spinner → card.

## Gating

AI feature key `"graphic_generation"` in `Subscriptions.@monthly_limits`
(free 0 / m3hungry_plus 10 / pro 30) and the `ai_usage` changeset whitelist.
`check_quota/2` at the trigger, `record_usage/2` on worker success; owner email
bypasses.

## Surfaces

- **Admin** — per-row "Make graphic" on `/professional/recipes`
  (`ProfessionalLive.Recipes`); result preview + download link.
- **Author** — "Shareable graphic" button on `RecipeDetailsComponent`
  (quota-gated), generated in-component via `start_async`; stored graphic +
  download link. Shown to, and accepted from, **the recipe's author only** (and
  the admin): the newest graphic becomes the recipe's share image, so it is not
  for other viewers to make. Graphics made by other users before this rule
  (2026-12-02) are still stored; `recipe_social_graphics` has no `user_id`, so
  they cannot be told apart.

The card carries a short credit line under the wordmark ("by Maria", or the
source of an imported recipe) — the `:credit` key of the insight map, from
`Mehungry.Social.RecipeCredit.short/1`. See
[`../../growth/social_publishing.md`](../../growth/social_publishing.md).

## Posting the graphic to social

When a recipe has a generated insight graphic, the manual share flow offers the
**graphic** next to the plain cover and shows which one will be posted
(`Food.share_image_options/1`). The graphic is the default only when it was built
from the recipe's **current** cover (`source_image_url == recipes.image_url`); one
made from an earlier cover is selectable but flagged, never the default.
`Food.recipe_with_share_image/2` applies the pick (`:cover` / `:graphic` / `:auto`);
`SocialMediaPostComponent` (Facebook / Instagram / Pinterest) calls
it before handing the recipe to `Social.share_recipe/4`. The post caption is
unchanged (still the recipe caption);
only the image is swapped. The bot pipeline (`Social.Publisher`) still posts the
cover.

## Animated version

The same card as a 9-second vertical video (admin-only, rendered by an external
service, not in the app): see [`../../growth/insight_video.md`](../../growth/insight_video.md).

## Known constraints

- The renderer needs the libvips build to support `svgload` (rsvg) + font
  rendering. Verified locally; the **prod release render must be smoke-tested**
  (bare-Alpine runtime uses vix's bundled libvips).
- **Deferred:** using the AI caption (not just the image) in the social post;
  feeding the graphic into the bot `Social.Publisher` pipeline;
  population-relative "differentiation" stats; a mobile `/api/v1` endpoint.

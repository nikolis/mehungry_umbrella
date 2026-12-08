# Recipe macro adapter

*Shipped 2026-12-07.*

## What it does for the user

A person who watches their diet often finds a recipe they like whose numbers
are wrong for them — too many carbs, not enough protein. The macro adapter lets
them say **how many calories a serving should have and how those calories split
between protein, carbs and fat**, and rewrites the recipe's quantities to fit:
more chicken and less rice, less oil, the same spices.

It serves the product foundation directly: the diet-watcher gets a recipe they
can actually eat, and a nutritionist can fit a client's planned meals to the
client's prescription without hunting for a different recipe.

## Where it lives

| Surface | Who | What saving does |
|---|---|---|
| Recipe page → **"Adapt to my macros"** (under the ingredient list, on any recipe with nutrition) | anyone can preview; saving needs an account | a private copy in the viewer's recipes, then opens it |
| Nutritionist client calendar (`/nutritionist/clients/:id/calendar`) → the **adapt icon** next to each recipe of a pending AI draft, and the **"Adapt to macros"** button on the recipe card in a calendar meal's edit dialog (click a meal from today on → **Adapt to macros** beside the recipe) | the client's nutritionist | a **meal-only** version owned by the client, and that one draft item / calendar entry now uses it ("Use for this meal") |
| Mobile API `POST /api/v1/recipes/:id/adapt` (preview) and `…/adapt/save` | signed-in users | a private copy owned by the caller — see the mobile API spec §4 |

**Meal-only versions.** What a nutritionist makes for a client's meal belongs to
that calendar entry only (`recipes.meal_only`): it is left out of every recipe
list — the client's Created tab and counts, the meal picker, the AI planner's
search of the person's own recipes (`Recipes.listable/1`). The client opens it
from the meal, where the recipe page says "Adapted to this meal's macros by your
nutritionist, from …"; the client's current nutritionist can open it too. A
person's own "Save as my copy" is an ordinary recipe of theirs.

The original recipe is **never changed**. A copy is titled "<title> (adapted)"
(then "(adapted 2)" …; adapting a copy again starts from the original name —
every trailing "(adapted …)" is stripped, so the suffix never stacks and a
name that stacked before this rule heals on the next adapt), keeps the steps, photo, times, cuisine, servings and
any source/licence credit, and points back at the recipe it came from
(`recipes.adapted_from_recipe_id`). That link and `meal_only` are set
server-side only, in the same transaction as the copy (never cast from recipe
params — a forged link would show another person's private title). A
meal-only copy is created with `create_recipe(attrs, derived_copy: true)`:
hashtags and the nutrient recompute run, but none of the paid AI work a new
recipe gets (meal roles, embedding, translations, the recipe-filter judge, a
cover image) — it is in no list. A copy saved to the person's own recipes goes
through the normal pipeline (searchable, usable by the planner, translated). A
copy that can't be placed on its meal or draft (it changed meanwhile, or the
day passed / was eaten — `History.replace_meal_recipe/4` refuses those) is
deleted, and discarding or approving a draft, or re-adapting a meal or draft
item, deletes the copies only it used (`Food.delete_unused_meal_copies/2`) —
never one a calendar meal, a saved blueprint meal or a published plan still
uses. Removing a draft meal keeps its copies (the review offers Undo). Copies
orphaned in other ways (a group edit, deleting the meal) stay as hidden
clutter: there is deliberately no sweep that guesses. "Adapted from …" shows
the original's title only to viewers who may see it. The adapter
and the meal dialog only take a recipe the person can view.

Because a `meal_only` copy is in no recipe list, the meal dialog
(`CalendarLive.MealFormComponent`) adds the meal's own recipes to its picker
(`Food.list_recipes_for_selection_by_ids/1`) — otherwise a meal using a copy
would open with an empty recipe field.

On the client calendar, "Adapt to macros" first saves the meal (it submits the
dialog's form, so nothing typed there is lost; if the save fails the dialog
shows why and the panel does not open), then opens the panel for that row's
recipe. Finishing ("Use for this meal") or closing the panel returns to that
meal's edit dialog, now showing the adapted recipe.

## The input

- **kcal per serving** (50–5000, any whole number), prefilled with the
  recipe's own.
- **Protein % / Carbs % / Fat %** of those calories, prefilled with the recipe's
  own split (or 30/40/30 when it has none). They must add up to 100; the form
  shows the running total.
- A shortcut fills the calories from a daily target
  (`MacroAdapter.meal_kcal/2`): the person's own `daily_calorie_target` over
  three meals on the recipe page, or — for a nutritionist, who knows which meal
  it is — the client's target (`Professionals.client_calorie_target/2`:
  prescribed, else intake TDEE, else the client's own) split by meal type:
  breakfast 25%, each snack 10%, lunch 30%, dinner 25% (an unsorted meal a
  third). On the nutritionist screens the panel is headed "Adapt to the
  client's macros". That meal target is for the **whole meal**, while the
  adapter's calories are per serving, so on the client calendar (calendar meals
  and AI-draft items) it is divided by the portions the client eats
  (`MacroAdapter.per_serving_kcal/2`, rounded to the kcal) and the button says
  so: "Use the client's target for this meal (500 kcal ÷ 2 portions = 250 kcal
  per serving)". Before 2026-12-07 a meal eaten twice was adapted to the full
  meal target per serving, i.e. doubled.

## The result

A per-serving table (original / target / adapted kcal, protein, carbs, fat) and
the ingredient list. The list's quantities are the **whole recipe's** (headed
"Whole recipe (N servings)", changed rows show the old amount struck through),
and each row also shows the grams **one serving** holds after the change
(`old_grams_per_serving` / `new_grams_per_serving` on each result ingredient,
from the ingredient's gram weight ÷ servings; nil without a gram weight) — a
nutritionist reasons in grams per serving, not in "7.5 cups for the pot". These
two fields are not in the `/api/v1` adapt response yet.

## How the quantities are chosen

`Mehungry.Food.MacroAdapter` — deterministic maths, no AI, no quota:

1. Each ingredient's kcal / protein / carbs / fat at its current quantity is
   computed through the same nutrient pipeline that writes `recipes.nutrients`.
   Because nutrients are linear in grams, that is the ingredient's coefficient.
2. **Drivers** are the ingredients worth changing: at least 5 g, with nutrient
   data, and supplying ≥ 10% of the recipe's protein, carbs or fat. Everything
   else keeps its quantity.
3. One scale factor per driver, bounded to **¼× – 3×**, minimises the weighted
   relative error on kcal (weighted double), protein, carbs and fat, with a small
   pull towards the original quantities so the smallest change wins and the
   answer is unique (convex; solved by cyclic coordinate descent).
4. Quantities are rounded to something measurable (steps of 5 from 20 up, whole
   numbers from 5, quarters below, halves for counted portions like
   "1 medium banana"), then the macros are **recomputed from the rounded
   quantities** — the preview is exactly what the saved copy shows.

## How honest the result is

- **On target** — every macro within 5%; **Close** — within 15%;
  **As close as this recipe gets** — the ingredients can't reach the split
  (a salad has no protein to scale up). We show the numbers either way.
- "Some ingredients hit the limit" when a driver reached ¼× or 3×.
- "Numbers are approximate" when under 80% of the recipe's grams have nutrient
  data.

## Not in scope (yet)

- Changing servings, or swapping/adding ingredients (e.g. adding a protein
  source to a salad) — the adapter only rescales what the recipe has.
- Per-ingredient locks ("keep the oil as is").
- Leftover dinners on the calendar are not offered separately — they follow
  their lunch; in a draft, adapting a lunch also switches its leftover dinner.

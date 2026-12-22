# Calendar / Meal Tracker (`Mehungry.History`)

The consumer **weekly meal calendar** and self-tracking loop: the day/slot grid, the
three kinds of logged food, per-day notes, the consumed-portion history, and the
denormalization that makes per-day nutrition fast. This is the surface a client lives
in against their nutritionist's plan, and the one `features/normal_user.md` calls the
act-2 headline. Backed by the `Mehungry.History` context and
`MehungryWeb.CalendarLive` (`/calendar`).

> Nutrition **math** (how a meal's numbers are computed/scaled/summed) is
> [`food/nutrition_calculation.md`](food/nutrition_calculation.md); AI week-planning is
> [`ai/meal_plan.md`](ai/meal_plan.md). This doc is the **data model + calendar
> behavior** those two feed into.

---

## The model — one meal, three food kinds

A **`UserMeal`** (`history_user_meals`) is one slot on one day for one user:
`start_dt`/`end_dt` (naive UTC), `title`, `meal_type`, `user_id`, and a nullable
`blueprint_plan_id` (set when the meal was laid down by importing a `BlueprintPlan` —
see [`features/meal_blueprints.md`](features/meal_blueprints.md), `on_delete: :nilify_all`),
and a nullable `added_by_id` (2026-12-07, `on_delete: :nilify_all`): **who put the meal on
the calendar** — the person themselves or their nutritionist. It is never cast from params;
it is set server-side through `create_user_meal(attrs, added_by: id)` (the meal dialog sets
the acting user — the client calendar passes the nutritionist as `actor_id`; the mobile
`POST /api/v1/meals` sets the caller; `duplicate_user_meal/4` and `copy_days/6` take the
same option; an approved AI draft is stamped with its nutritionist via `mark_added_by/2`).
The person's own AI plans (`MealPlanGenerator.persist_entries_to_calendar/5`,
re-stamped with the nutritionist for an approved draft), published-plan imports and
blueprint imports (`import_plan_to_calendar/4`'s `added_by:` — the nutritionist when they
apply a template to a client) record it too. Only older meals are nil = unknown. The nutritionist's client calendar draws meals with `added_by_id == client` with
a dashed outline + person icon ("logged by the client, not part of your plan"); unknown is
not marked. A nullable `client_changed_at` (2026-12-11, worklist 8-D) records when the client
last **changed a meal someone else put on their calendar**: `update_user_meal(meal, attrs,
changed_by: id)` stamps it when `changed_by` is the meal's owner, `added_by_id` is someone
else, and something other than the eaten ticks changed (the meal dialog passes the acting
user, the mobile `PUT /api/v1/meals/:id` the caller; saving unchanged is not a change). The
nutritionist's client calendar shows such a meal with a pencil icon ("changed by the
client"). Clients may still edit or copy planned meals — the calendar is also their record
of what they ate. It owns three independent child collections (all `on_replace: :delete`), so a single
meal can mix a recipe, a DB ingredient, and an off-database food:

| Child (table) | What it logs | Key fields |
|---|---|---|
| **`RecipeUserMeal`** (`history_recipe_user_meals`) | a recipe from the catalog | `recipe_id`, `cooking_portions`, `consume_portions`, `cooking` |
| **`IngredientUserMeal`** (`history_ingredient_user_meals`) | a whole-food ingredient already in the DB | `ingredient_id`, `quantity`, resolved `measurement_unit_id`/`ingredient_portion_id`, virtual `unit_selection`, **denormalized `nutrients` map** |
| **`FreeFoodUserMeal`** (`history_free_food_user_meals`) | an **arbitrary food not in our DB** (e.g. fast food) | `name`, `grams` (resolved total), `nutrients_per_100g` (client-supplied), optional `portion_name`/`portion_grams`/`portions` |

**Meal-type vocabulary** is the single source `Mehungry.History.MealType`:
`breakfast, morning_snack, lunch, afternoon_snack, dinner` (ordered), plus **`nil` = the
"Unsorted" bucket, shown last**. `label/1` maps unknown/`nil` → `"Unsorted"`. This list
is drift-guarded against `AiBotConfig.meal_types/0` by a test and is reused by
`MealBlueprints`.

**Bedtime snack (9-A step 7, 2026-12-11).** `bedtime_snack` ("Before Bed", 22:00) is a
sixth value in `MealType.all/0`, used for gestational diabetes.
- **Where it is valid:** on every meal, in the grouped views (reader, printout, published
  plans, the weekly graphic) and in the mobile API's `meal_type_vocabulary` (spec §9).
- **Where it is an empty slot:** `values/0` / `ordered/0` stay the five. The Plan grid and the
  meal dialog's type picker offer it only via `MealType.with_bedtime/1`: on the GDM phase
  (`bedtime_slot`, the client calendar when `Professionals.gdm_phase_for_user?/1`) or where a
  meal already sits in it.
- **The AI draft:** the nutritionist's agent plans it on the GDM phase
  (`MealPlanCore.slots_for_phase/1`, "Before Bed"; the phase guidance asks for it daily).
- **Defaults it carries:** meal roles as a snack, and a 10% kcal share in the macro adapter.

### `ConsumeRecipeUserMeal` — "I actually ate N portions"

A recipe meal can be *planned* (on the calendar) and separately *consumed* (eaten). The
`consume_recipe_user_meals` table records a consumption event (its own
`start_dt`/`end_dt` + `consume_portions`). The day's nutrition scales a recipe meal by
`consume_portions / servings` — so a logged-but-unconsumed recipe can contribute 0, and
an imported blueprint meal is seeded `consume_portions: 1` precisely so the summary
shows real numbers (see [`features/meal_blueprints.md`](features/meal_blueprints.md)).

The mobile "I ate this" tick (`POST /api/v1/meals/:id/consume` →
`History.toggle_recipe_consumed/2`) inserts or deletes one row per recipe; the web calendar has no
tick (it only shows the planned Eat amount, `RecipeUserMeal.consume_portions`). Reader:
`History.planned_meals_marked_eaten/4` counts, per week, the meals one person (a nutritionist,
`added_by_id`) planned with a recipe and how many have a consume row — the client file's
"Planned meals marked eaten" card (outside review D-3, see
[`features/professionals/client_records.md`](../features/professionals/client_records.md)).

### Leftovers — `RecipeUserMeal.cooking = false`

A recipe row with **`cooking: false`** eats food cooked at another meal — today the
AI planner's leftover dinner (that day's Lunch main again). It carries
`cooking_portions: 0` and the eaten `consume_portions`, so:

- the day's **nutrition** counts it (scaled by `consume_portions / servings`, like any
  recipe row);
- the **shopping list** skips it (`Inventory.aggregate_meal_ingredients/1` rejects
  `cooking: false`; the cooking Lunch row's `cooking_portions` already covers both);
- the calendar card shows **"Leftovers · from lunch"** instead of a "prepare" count
  (`format_user_meals` → `leftover: true`), and the mobile meal payload carries
  `"leftover": true` (spec §9).

`nil` (older rows) counts as cooked. This is deliberately **not** the
`consume_recipe_user_meals` table below — that one is the mobile "I ate this" tick on
the same meal, its rows mark the recipe `consumed`, it is not counted in nutrition,
and its portion check only looks within one meal.

### `DayNote` — per-day free text

`history_day_notes` (`date`, `body` ≤ 2000 chars, `user_id`) via
`get_day_note/2` · `list_day_notes/2` · `upsert_day_note/3`. The per-day journalling
half of the self-tracker.

---

## The denormalization decision (why per-day nutrition is fast)

Per-day/-week nutrition sums **stored** numbers, never recomputed from ingredients at
read time:

- **Recipes** carry their full `recipe.nutrients` tree, computed once at write time by
  `RecipePutNutrientsWorker` (see [`food/nutrition_calculation.md`](food/nutrition_calculation.md)).
- **Logged ingredients** carry their own denormalized `ingredient_user_meals.nutrients`,
  **written at log time** (`put_ingredient_user_meal_nutrients/_`) so the aggregator
  doesn't re-derive a tree per row on every calendar render. A one-time backfill exists
  for pre-denormalization rows: `History.start_ingredient_nutrient_backfill/0` (run once
  after deploy — see memory *Calendar Performance*).
- **Free foods** are scaled from their client-supplied `nutrients_per_100g × grams/100`
  into the same tree shape via `scaled_free_food_nutrient_tree/_`.

All three resolve to the **same structured nutrient tree a recipe has**
(`NutrientCalculation.ingredient_nutrient_tree/2` for ingredients), so the day summary
(`NutrientUtils.summarize_meals_nutrients/1`) treats a logged food identically to the
same food inside a recipe — one aggregation path, no divergent copies (the REST↔LiveView
parity rule). `format_user_meals/1` is the shared shaping step both the calendar
LiveView and the mobile API (`GET /meals/day/:date/nutrition`) call.

Each logged-ingredient entry in the view-model also carries an `:icon` — a
species-aware emoji resolved **once per week, batched** via
`Mehungry.Food.ingredient_icons/1` (a curator's `FoundementalFoodSpecies.icon`
override when the ingredient is curated onto a species, else derived from the
ingredient's English base name — see `Mehungry.Food.SpeciesIcons`). It is
locale-independent (derived from the English name, not the localized title) and
rendered as the card's **hero image** (ingredients have no photo) — and, when the
`img_url` is nil, inside the card's image box via `card_meal/1`
(`calendar/meal_core.ex`). The nutrition API consumes this view-model only to sum
nutrients, so `:icon` never reaches the JSON response — no mobile-contract change.

Each ingredient card also carries its `IngredientUserMeal` row id
(`:user_meal_id`), which gates a **"View ingredient"** button — the
ingredient-side mirror of the recipe card's "View recipe". It `push_patch`es to
`/calendar/ingredient/:id` (`:show_ingredient`), and `apply_action` loads the row
(as-logged `nutrients` + quantity), the ingredient (`Food.get_ingredient_details!/1`,
cached — for per-100g + portions), and its species, into an inline
`RecipeComponents.ingredient_modal`. The modal **leads with the as-logged amount**
(e.g. "200 g"), with a toggle to the per-100g reference — both nutrient trees are
loaded up front so the toggle is a cheap flag flip. Macro highlight tiles come from
the shared `NutrientUtils.macro_summary/1` (same source as every other calendar
macro number), the full breakdown reuses `recipe_nutrients/2`, and a portion table
+ species chips + a quiet link to the species' `/foods/:slug` page round it out.
Purely a web-layer detail surface — no schema or mobile-contract change.

**A client's own calendar (8-D, 2026-12-11).** The consumer calendar asks
`format_user_meals/3` for `workspace: true`, so a food whose Greek name is still an
AI draft waiting for verification is shown under that draft (as the nutritionist's
Plan does, 7-C) instead of the English catalogue name. The calendar is private;
public pages stay verified-only. Each formatted meal then gets two fields in
`CalendarLive.Index.load_and_format_user_meals/3`:

- `from_nutritionist` — the meal was added by someone else (`added_by_id` set and
  not the user: the nutritionist, or an approved draft). The card says "From your
  nutritionist".
- `allergen_marks` — `%{"recipe:12" | "ingredient:7" | "food:3" => %{codes, low_lactose}}`
  from `Professionals.client_meal_marks/4`, the same per-item marks the
  nutritionist's calendar shows (`CalendarAllergens.marks_for/5` over the
  allergies of the connected nutritionist's file). The card shows them with
  `AllergenMarks.allergen_mark/1` (`viewer: :client` words the tooltip for the
  client). Empty without a connected nutritionist.

An ingredient card shows its amount with the unit ("200 g", localized number)
labelled "amount"; a recipe card's numbers are labelled "to cook" / "to eat". The
mobile API does not carry `from_nutritionist` / `allergen_marks` yet.

## Week-scoped loading (performance)

The calendar loads **only the viewed week**, not a user's whole history:
`list_calendar_user_meals/3` (and `list_user_meals_in_range/_`) are date-range-scoped.
Combined with the denormalized nutrients above, a week render is a bounded query + an
in-memory sum rather than an N-recipe recomputation. See memory *Calendar Performance*.

---

## Context API (`Mehungry.History`)

- **Read:** `list_calendar_user_meals/3` (week-scoped, the calendar's main read),
  `list_user_meals_in_range/_`, `get_user_meal!/1` (+ `_raw!`), `format_user_meals/1`
  (shaping + nutrition), `daily_nutrition_history/3` (per-day totals over a date
  range — one calendar-pipeline fetch grouped by day via
  `NutrientUtils.summarize_meals_nutrients/1` + `nutrition_series_summary/1`
  [macros + poly/mono/trans fat], days with no meals skipped; feeds the profile
  progress tab's nutrition overlay chart — see
  `docs/features/progress_journal.md`), `get_available_portions_for_user_meal/_`.
- **Write:** `create_user_meal/1`, `update_user_meal/2`, `delete_user_meal/1`,
  `delete_user_meals_in_date_range/_`, `duplicate_user_meal/_` ("copy a meal to today"),
  `copy_week/4` (a whole week onto another, fill-gaps or replace — the nutritionist's "Copy
  last week", P2-05) over `copy_days/5` (any number of days; one transaction, so a copy
  cut short never leaves half a day copied or, in replace mode, the old meals deleted;
  a database error returns `{:error, :copy_failed}` with nothing changed; it refuses
  copying onto an overlapping range (`:overlap`) and never deletes or writes a target
  day before today — `:past_day` when every target day is over; in replace mode
  it keeps meals already marked as eaten (`delete_user_meals_in_date_range/4`'s
  `keep_eaten: true`) and, like any taken slot, doesn't copy onto them),
  `create_user_meal_on_days/3` (one meal on several dates in one transaction —
  every day or none; refuses past dates and an empty list; the client calendar's
  "Add to several days"), `change_user_meal/_`.
- **Meal groups** (`History.MealGroups`, 2026-12-07): the days of a meal set on
  several days share `user_meals.meal_group_id` (a UUID; no group table — slot,
  week and days are read from the meals). `create/3`, `get/2` (`%{id,
  meal_type, dates, locked, template}`), `update/5` (deletes the changeable days
  and recreates the meal on the chosen ones, in one transaction), `ungroup/2`,
  `delete/2`. **Locked** days — before today, or with a consumption record (the
  client ticked "I ate this") — are never touched. `update_user_meal/2` and
  `replace_meal_recipe/4` clear `meal_group_id` (a day changed on its own leaves
  its group). `copy_week/5` maps each source group to a new UUID; a single
  copied day (`copy_days/6` with one day) is ungrouped. `/api/v1` meals carry a
  read-only `group_id`.
- **Week summary:** `week_summary/2` — seven days of `%{meal_type, title}` for a quick read of a
  week (the nutritionist's Plan panel).
- **Nutrition helpers:** `put_ingredient_user_meal_nutrients/_`,
  `scaled_ingredient_nutrient_tree/2`, `scaled_free_food_nutrient_tree/_`,
  `start_ingredient_nutrient_backfill/0`.
- **Day notes:** `get_day_note/2`, `list_day_notes/2`, `upsert_day_note/3`.
- **One logged food, owner-scoped:** `get_user_ingredient_user_meal(user_id, id)` (the row
  with its ingredient, unit and meal, or nil) backs the calendar "View ingredient" modal —
  `/calendar/ingredient/:id` with someone else's row is a 404 (it used to load any row by id;
  the unscoped `get_ingredient_user_meal!/1` was removed).
- **Client swaps (outside review D-11):** `swap_ingredient_item(user_id, ium_id, %{ingredient_id,
  grams, swapped_from})` puts another food on a logged-food row in grams (gram unit, no
  portion) and keeps what was planned in two nullable columns on
  `history_ingredient_user_meals`: `swapped_from` (map: `ingredient_id`, `quantity`,
  `measurement_unit_id`, `ingredient_portion_id`, `grams`, `name_en`, `name_el` — an existing
  record is kept, so a second swap still counts from the original) and `swapped_at`. The meal
  leaves its group and gets `client_changed_at`. `unswap_ingredient_item/2` restores the
  planned food and clears both columns (`client_changed_at` stays). Both refuse another
  user's row (`:not_found`) and a past day (`:past_day`), recompute the row's nutrients and
  broadcast `meals_changed`. The columns are never cast; `IngredientUserMeal.changeset/2`
  clears them when an edit changes the row's `ingredient_id` (a quantity-only edit keeps
  them). A mobile full replace of the items drops the record (new rows) but the meal stays
  marked changed. `format_user_meals` carries `swapped_from` on ingredient entries (the
  `/api/v1` serializers do not). Migration `20261221200000`. Which foods may be swapped is
  `Professionals.ClientSwaps` — see `docs/features/professionals/exchange_lists.md` § "Client
  swaps".
- **Last activity:** `last_logged_at/3` (`user_id, since, now`) — when the person last did
  something on their own calendar in the window, or `nil`: a meal they added (`added_by_id`
  empty or themselves, so their own AI/blueprint meals count), a meal they changed
  (`client_changed_at`), an "I ate this" tick (dated by the meal, ticks have no timestamp), a
  day note's `updated_at` (the text is never read). A nutritionist's untouched meals do not
  count. Read by the nutritionist's logging nudge (outside review D-7,
  `Professionals.FollowUpReminders`).
- **What a nutritionist may see (`:planned_by`, D-3/D-7 follow-up):** `planned_untouched?/2`
  (`meal, professional_id`) is true when `added_by_id` is that professional and
  `client_changed_at` is empty. The same rule as a query option, `planned_by: professional_id`,
  on `list_calendar_user_meals/4`, `list_user_meals_in_range/4`, `count_user_meals_in_date_range/4`,
  `week_summary/4`, `week_plan/4` (taken out before `format_user_meals/3`),
  `delete_user_meals_in_date_range/4` (next to `keep_eaten`) and `copy_days/6` / `copy_week/5`
  (the source and the replace delete are scoped; the "slot taken" set is not, so a slot held by a
  hidden meal is skipped, never overwritten; `:planned_by` is not passed on to the copies).
  `MealBlueprints.save_week_as_template/5`, `MealBlueprints.import_plan_to_calendar/4`,
  `MealPlanGenerator.persist_entries_to_calendar/5` (`:replace_week`) and
  `NutrientLimits.week_totals/4` take it too. Callers get it from
  `Professionals.client_calendar_scope/2` (`[]` with the client's health-data consent, else
  `[planned_by: pro_id]`); see `docs/features/professionals/client_records.md` § "The client's
  calendar without consent". Without the option every function behaves as before.

## Calendar LiveView features (`CalendarLive`, `/calendar`)

The add/edit/delete meal form is `CalendarLive.MealFormComponent`, shared by
`/calendar` and the nutritionist's `/nutritionist/clients/:id/calendar`. On the
client calendar it also has a **days mode** (component id `:add_days`, live
action `:add_days`, an `add_days` assign `%{meal_type, days, open, taken}`): the
heading reads "Add to Lunch · Week of …", the slot buttons are replaced by a
day picker (`day_picker/1`, toggles kept in `selected_days`), "Adapt to macros"
is not offered (nothing is saved yet), and Save calls
`History.create_user_meal_on_days/3`. It is
headed with the meal's day ("Tuesday, December 8", `DateFmt`); new recipe rows
start at 1 portion cooked / 1 eaten ("Cook (portions)" / "Eat (portions)"),
ingredient rows at quantity 1. Portions **eaten** may be fractional
(`consume_portions` is a float since 2026-12-07 — "half a portion" is a
nutritionist's most common instruction; the field steps by 0.5); portions cooked
stay whole. Wherever portions are shown or serialized they go through
`RecipeUserMeal.normalize_portions/1`, so a whole number still reads `2`, not
`2.0`. Recipe rows show "≈ N kcal eaten" (kcal per serving × portions eaten) and
ingredient rows the same line for quantity × unit (`History.ingredient_row_kcal/2`,
the calendar's own gram-weight + nutrient path, ingredients loaded once per open
dialog), so the preview equals what the day's total gains on save. Field errors
show only after the first Save; a failed save says what is missing ("Pick a
recipe or an ingredient first." or "Some details are missing"), with "Choose a
recipe" / "Choose a unit" under the pickers and the error text under a bad
number. Both tabs (Recipe / Ingredient) stay in the form (the closed one only
hidden), so a recipe and an ingredient picked on different tabs are both saved;
the form is `novalidate` (the browser's own check silently blocked Save on a bad
value in the hidden tab) and a failed save opens the tab that holds the error. The ingredient search
(`SelectComponentDeep`) puts the cursor in its search box on open and says
"Type a food name to search." until something is typed. Recipe picker rows read
"320 kcal/serving · 25 min · 4 servings" (`MealPlanCore.per_serving_calories/1`,
`Food.total_time_minutes/1`; unknown parts are left out) and, on a second line,
"P 14 g · C 6 g · F 8 g per serving" (`MacroAdapter.per_serving_macros/1` — the
same numbers as the adapter's "Original" column), built once per dialog.
Ingredient search results (`SelectComponentDeep`, now real buttons) show
"100 g: 654 kcal · P 15 g · C 14 g · F 65 g" under each name — the picker's
optional `detail_function`, which `IngredientSearchFns.detail_fn` fills with one
batched `Food.ingredient_macros_per_100g/1` per result set (the calendar's own
gram-weight + nutrient path).
The client calendar's **weekly average** (9-E) divides every nutrient, children included
(sugars, saturated fat, sodium — `NutrientUtils.scale_tree/2`), by the **days that hold
meals**, and says so ("Daily average over the 2 days with meals"); the badges write numbers in
the reader's language ("2,8 g" in Greek, `NumFmt.num/1`).
A picked ingredient's units come from `Food.unit_picker/3`: USDA's "Quantity not
specified" portion is hidden (kept on a row that already uses it), and the row
starts on a natural portion — one named after the food ("1 banana"), else
"medium", else large/small/whole/piece/each/slice/serving (a leading word, so
"medium (7\" to 7-7/8\" long)" counts), matched on the English portion
description — or on 100 g when there is none. **A nutritionist planning a
client's day always starts in grams** (`picker.grams`, 9-C): a per-food portion
default turned "40" typed as grams into 40 slices of bread. Before saving, the
nutritionist is asked about **implausible amounts** (`implausible_amounts/1`): one
food over 1,200 kcal in a meal, more than 20 of a counted unit (slice, piece, cup,
a USDA portion — grams and millilitres are never counted), or a day past 150% of
the client's target (the Plan passes `calorie_target` and `day_kcal_others`);
"Save anyway" saves. On the Plan grid, printouts and the client's calendar
(`workspace: true`) a unit with no name in the page's language is written in
grams ("2 slice" → "60 g"); unit and portion translations are used when they
exist, and a measure in parentheses is dropped from a portion name
(`IngredientPortion.strip_amount/1`: "medium whole (2-3/4\" dia)" → "medium
whole"). The dialog body has no scroll area of its own (the modal scrolls), so
the picker lists open in full.

Accessibility: the day heading is the dialog's name (each page passes the
modal's `<id>-title` as `title_id`) and takes first focus; meal-type and
Recipe/Ingredient toggles carry `aria-pressed`; the pickers, unit, clear and
remove controls are labelled (`SelectComponent` takes an optional `aria_label`,
`SelectComponentDeep`'s trigger is a real button). In the nutritionist week grid
every add button and meal chip names its slot and day ("Add a meal — Lunch,
Tuesday, December 8").

Beyond the grid + meal form, the self-tracker shipped (see memory
*Calendar Self-Tracker Roadmap*):

- **Per-day notes** (`DayNote`), **copy-a-meal-to-today** (`duplicate_user_meal`).
- **Personal avoid-list** — `UserProfile.avoid_foods`; meals whose foods match a term are
  flagged via `MealPlanCore.matched_avoid_terms` (distinct from a blueprint's
  *generation-time* avoid enforcement in [`ai/meal_plan.md`](ai/meal_plan.md)).
- **Day-summary badges** — sodium / saturated-fat warnings computed from the day's
  summed tree.
- **Plan a week with AI** (quota-gated) → [`ai/meal_plan.md`](ai/meal_plan.md).
- **Follow/unfollow a blueprint** + import a `BlueprintPlan` onto the week
  (`blueprint_plan_id` stamp).

## Two outward hand-offs

The calendar is the source for two adjacent features that each deserve (and currently
lack — see `architecture_audit_2026-10-27.md`) their own doc:

- **Shopping list for the week** → the button only navigates: `/basket?basket_id=` when
  the week already has a list (`get_basket_for_week/2`), else `/basket?week=<Monday>`,
  where the list page offers to build it (`Inventory.create_basket_for_range/4`). The
  calendar never creates the list itself — see
  [`inventory_basket.md`](inventory_basket.md) → *"Shopping list for the week"* for why.
- **Weekly-plan share card + feed post** → a deterministic SVG share card + a
  `WEEKLY_PLAN` `Post`, with macro parity via `NutrientUtils.macro_summary/1` (backed by
  `PublishedPlans`; see memory *Weekly-Plan Share Card + Post*).

## Mobile API

The whole calendar is mirrored under `/api/v1/meals*` — see
[`new_dec_specs/mobile_api_spec.md`](new_dec_specs/mobile_api_spec.md) §9, including the
`free_food_user_meals` / `ingredient_user_meals` logging contracts and the shared
`GET /meals/day/:date/nutrition` aggregation.

### Live refresh when someone else writes the calendar

A client's week is often written by someone else — a nutritionist's AI draft
(written when the nutritionist approves it — `Professionals.PlanDrafts.approve/1`) or a hand edit on `/nutritionist/clients/:id/calendar`
— or by a background job (the user's own "Plan with AI"). Those writes call
`History.broadcast_meals_changed/1` (PubSub `user_meals:<id>`, once per bulk
write — `MealPlanGenerator.persist_entries_to_calendar/5` is the chokepoint for
both planners). `MehungryWeb.UserChannel` relays it to the mobile app as a
`"meals_changed"` poke on `user:<id>` and the app refetches its meal queries.
A user's own REST writes do not poke. The app also refetches meals when it
returns to the foreground, which covers a phone that was asleep during the write.

## Related

- [`food/nutrition_calculation.md`](food/nutrition_calculation.md) — the nutrient math + the aggregation path this doc feeds.
- [`ai/meal_plan.md`](ai/meal_plan.md) — AI week generation that materializes `UserMeal`s.
- [`features/meal_blueprints.md`](features/meal_blueprints.md) — `BlueprintPlan` → calendar import (`blueprint_plan_id`).
- `features/normal_user.md` — the consumer-facing description of this surface.

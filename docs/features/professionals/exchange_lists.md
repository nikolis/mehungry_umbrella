# Exchange lists (ισοδύναμα)

**Status:** built 2026-12-06 (worklist Phase 4, item 2). User decision: standard groups +
per-client daily counts, with portions computed from our own USDA nutrient data (no published
exchange table is copied).

## What the nutritionist gets

- **Daily exchanges on the Plan** (the Plan toolbar's **Exchanges** opens the editor above the
  week; `?exchanges=1` opens it from a link — their one home per client since 8-H, 2026-12-11;
  they used to sit on the client file's Planning tab too): how many exchanges of
  each group a day — starch, fruit, milk & yogurt, vegetables, lean / medium-fat / high-fat meat,
  fat — in half steps, as a grid of groups × meals (breakfast, morning snack, lunch, afternoon
  snack, dinner) with the day last (5-G). A group split over the meals takes its day from their
  sum (shown, not typed); a group split over none keeps the day's number as typed, so a plan made
  before the split still works. Stored as `professional_clients.exchange_meals`
  (`%{meal => %{group => n}}`) beside the daily `exchange_plan`
  (`Exchanges.normalize_split/1`, `Professionals.set_exchange_plan/2`). The kcal, carbohydrate, protein and fat they add up to update as they type,
  next to the client's **plan range** — the same `CalorieBand` range as the Energy card, the
  client calendar and the AI draft (worklist 5-A; it used to show the bare TDEE, ignoring a
  weight-loss goal) — and are flagged "outside the range" when they miss it.
- **The printed plan carries them**: the meal-plan PDF (`/nutritionist/clients/:id/plan/print`)
  adds a "Daily exchanges" table — with a column per meal that has exchanges when the day is
  split — and, for each group in the plan, "1 exchange of … =" with the
  foods, a household measure and grams — in Greek or English.
- **The lists** at `/nutritionist/exchange-lists` (sidebar → Plans & tools → Exchange lists) —
  the practice's food lists, not a client's. A
  nutritionist can **change a food's portion for their own practice** (grams and the household
  measure in the page's language — "Change" under the portion) and **reset it to the standard**;
  their lists and printouts use it, marked "Your practice · standard …", and nobody else's change
  (`exchange_food_overrides`, `Exchanges.set_practice_portion/3` / `reset_practice_portion/2`,
  `foods_by_group(professional_id)` puts the practice's values on the food and keeps the standard
  in its virtual `standard`). A food whose short or catalogue name repeats one above it in the
  group (two "Feta") is listed once to nutritionists and flagged on the admin page
  (`Exchanges.duplicate_ids/1`).
- **A practice adds and removes foods (8-G, 2026-12-11).** On the same page a nutritionist can
  **add a food to their own lists** (ingredient search + group; portion computed as for the
  standard list — `Exchanges.add_practice_food/3`, `exchange_foods.professional_id`, marked
  "yours", deletable) and **take a standard food off their lists** ("Remove from my lists" →
  `Exchanges.set_practice_hidden/3`, an `exchange_food_overrides.hidden` row; greyed with
  "Restore"). Only that practice's lists and printouts change — e.g. a low-potassium fruit list for
  a kidney client. `foods_by_group/2` shows the standard list plus the practice's own foods and
  leaves out its removed ones (`include_hidden: true` lists them to restore); the admin's standard
  list never shows practice foods. Unique per standard `(ingredient, group)` and per practice
  `(professional, ingredient, group)`. A client's **hard "avoid" foods** also drop out of that
  client's exchange printout (through the enforced allergy terms).

## Groups (`Mehungry.Food.Exchanges.groups/0`)

| Group | Carbs g | Protein g | Fat g | kcal | Portion anchor |
|---|---|---|---|---|---|
| starch | 15 | 3 | 1 | 80 | 15 g carbohydrate |
| fruit | 15 | 0 | 0 | 60 | 15 g carbohydrate |
| milk (low-fat) | 12 | 8 | 5 | 120 | 12 g carbohydrate |
| vegetables | 5 | 2 | 0 | 25 | 5 g carbohydrate |
| meat_lean | 0 | 7 | 2 | 45 | 7 g protein |
| meat_medium | 0 | 7 | 5 | 75 | 7 g protein |
| meat_high | 0 | 7 | 8 | 100 | 7 g protein |
| fat | 0 | 0 | 5 | 45 | 5 g fat |

A food's portion = anchor grams ÷ (its USDA nutrient per 100 g ÷ 100), rounded to the gram under
20 g, else to 5 g ("Carbohydrate, by difference", "Protein", "Total lipid (fat)" rows of
`ingredient_nutrients`). A food without the anchor nutrient can't join that group.

**Where dietetic convention decides instead** (`Exchanges.standard_portion/2`, 5-G — a
dietitian's review found feta at 50 g and raw spinach at "4 cups"): cheese counted as a meat
exchange is **30 g** (not cottage cheese or ricotta, which stay computed); raw leafy vegetables
are **1 cup raw** — spinach 30 g, rocket and kale 20 g, lettuce 50 g — not their carbohydrate.
Walnuts are "4 halves" (8 g), not 2. Migration `20261209140000` applied these to the existing
list.

## Curation (admin)

`/professional/exchange-foods` (same LiveView, `:manage`): **Load starter list** adds 52 common
foods (matched by exact USDA name, else the shortest name starting with it — an entry may list
fallback names, first found wins; already-added ones are
skipped; unmatched names are reported), each with a short English and Greek name ("Lentils, cooked"
/ "Φακές, βρασμένες") and household measures; search an ingredient and **Add** it to a group (its
portion is computed); edit the names and measures inline; remove. The printout uses the curated
short name in the reader's language, then a catalogue translation, then the English short name,
then the USDA name.

**After deploying: run "Load starter list" once on production.** It was run (44 foods); 6-B added
whole-grain bread, κεφίρ, γραβιέρα, and lentils / chickpeas / white beans as a **lean-protein
exchange** too (named "(+1 άμυλο)" / "(+1 starch)": the portion with 7 g protein carries about one
starch exchange of carbohydrate). Kalamata olives fall back to "Olives, black" (production has no
Kalamata entry). Running "Load starter list" again adds only the new ones.

**Greek dairy and measures (7-C, 2026-12-10).** The milk group is a **household portion**, not
12 g of carbohydrate (strained yogurt would be ~300 g): a pot (200 g) of yogurt — "1 κεσεδάκι" —
or a glass (250 ml) of milk or kefir — "1 ποτήρι" (`@conventions` in `Exchanges`). Under the milk
list, the printout and `/nutritionist/exchange-lists` say what each household portion really holds
(`Exchanges.portion_macros/2` via `ExchangeLabels.household_lines/1`: strained yogurt 2%, 200 g ≈
8 g carbohydrate · 20 g protein · 4 g fat). The starter list adds **strained yogurt 2% and 0%** and
**lactose-free milk**; "Milk, lactose free" passes a lactose intolerance (it still counts for a milk
allergy, `Food.Allergens`), so a lactose-intolerant client keeps yogurt, kefir and lactose-free milk.
Greek measures in cups are gone — a Greek list shows the Greek measure or, when there is none, grams
only (`ExchangeLabels.measure/1` no longer falls back to the English "1/3 cup") — except raw leafy
greens, where "1 φλιτζάνι" is the convention. Migration `20261210170000_greek_exchange_measures`
updates the existing standard rows (practice overrides untouched); **after deploying, run "Load
starter list" again** for the new dairy foods.

## Client swaps (outside review D-11)

On the **web calendar** (`/calendar`) a client can swap a food their nutritionist planned for
another food of the same exchange group, in the amount that counts the same. A **Swap** button
(⇄) sits beside "View ingredient" on a food card; it opens a dialog that lists the other foods of
the group with "≈ N g" (and the household measure when the amount is exactly one exchange), plus
"Back to the planned food" once the food was swapped. The amount is
`Exchanges.equivalent_grams(grams, from_portion_g, to_portion_g)` — the planned grams over the
planned food's portion, times the new food's portion, rounded as portions are — always from the
**originally planned** food, so swapping twice does not drift. The page never sends grams: the
server recomputes the list and accepts only a food on it (`Professionals.ClientSwaps`,
facade `exchange_swappable_ids/1`, `exchange_swap_options/3`, `swap_planned_food/3`).

When the button shows (all checked again on the server):

- the meal is the client's own, put there by their **current** nutritionist (`added_by_id` = the
  assignment's professional; a previous nutritionist's meals and the client's own are not
  swappable), and its day is today or later;
- the client file has at least one positive **daily exchange count** (`exchange_plan`) — the
  client already sees the counts and the lists on their copy of the plan, so nothing new is shown;
- the food is a logged food (not a recipe, a leftover or a free-text food) that sits in **exactly
  one** group of the practice's lists (`foods_by_group(professional_id)`, with the practice's own
  portions, added and removed foods). A food in two groups — the legumes counted as meat **and**
  "+1 starch" — is neither swappable nor offered: it is no one-for-one exchange.

Left out of the offered foods, without saying why (no clinical text reaches the client): foods in
more than one group; the allergies, intolerances and hard "avoid" foods the plan enforces
(`Professionals.client_allergies/2` through `ClientAllergies.codes_in_names/2`); the client's own
allergens, intolerances and "never" foods (`FoodPreferences.summary/1` →
`MealPlanCore.Preferences.guard_opts/1`); their profile avoid list; foods off their diet
(`MealPlanCore.reject_off_diet_ingredients/2`); foods unsafe in pregnancy when the file is in
pregnancy mode (`PregnancyFoodSafety.unsafe?/1`); foods the file's dietary phase excludes
(`DietaryPhase.excludes?/2`). Fasting days are not applied.

A swap puts the new food on the row in grams, keeps what was planned in
`history_ingredient_user_meals.swapped_from` (see `docs/implementation/history_calendar.md`),
recomputes the row's nutrients (the day totals and the shopping list follow the new food), takes
the day out of its meal group, stamps the meal `client_changed_at`, and pokes the client's other
screens. The nutritionist's Plan calendar marks the chip with ⇄ and "Swapped by the client · was
Chicken breast (50 g)" beside the existing "changed by the client" pencil; going back to the
planned food clears the swap record but keeps the pencil. The nutritionist sees a swapped meal at all only
with the client's health-data consent: without it the meal (a change the client made) is hidden
from the Plan, and the client's flash says only "Swapped." (see `client_records.md` § "The
client's calendar without consent"). No email, notification or push, and
no `/api/v1` change — the phone app has no Swap yet.

## Data

- `exchange_foods` (`Mehungry.Food.ExchangeFood`): `ingredient_id`, `group`, `portion_g`,
  `name_en`/`name_el`, `measure_en`/`measure_el`, `position`; unique `(ingredient_id, group)`.
- `professional_clients.exchange_plan` (map, default `%{}`): `%{"starch" => 6.0, …}`, set by
  `Professionals.set_exchange_plan/2` through `Exchanges.normalize_plan/1` (known groups, 0–30 in
  half steps, zeros dropped). `Exchanges.totals/1` adds a plan up.
- Migration `20261206220000_create_exchange_foods.exs`.

# Exchange lists (ισοδύναμα)

**Status:** built 2026-12-06 (worklist Phase 4, item 2). User decision: standard groups +
per-client daily counts, with portions computed from our own USDA nutrient data (no published
exchange table is copied).

## What the nutritionist gets

- **Daily exchanges on the client file** (Planning tab → "Daily exchanges"): how many exchanges of
  each group a day — starch, fruit, milk & yogurt, vegetables, lean / medium-fat / high-fat meat,
  fat — in half steps. The kcal, carbohydrate, protein and fat they add up to update as they type,
  next to the client's **plan range** — the same `CalorieBand` range as the Energy card, the
  client calendar and the AI draft (worklist 5-A; it used to show the bare TDEE, ignoring a
  weight-loss goal) — and are flagged "outside the range" when they miss it.
- **The printed plan carries them**: the meal-plan PDF (`/nutritionist/clients/:id/plan/print`)
  adds a "Daily exchanges" table and, for each group in the plan, "1 exchange of … =" with the
  foods, a household measure and grams — in Greek or English.
- **The lists** at `/nutritionist/exchange-lists` (sidebar → Knowledge → Exchange lists), read-only.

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

## Curation (admin)

`/professional/exchange-foods` (same LiveView, `:manage`): **Load starter list** adds 45 common
foods (matched by exact USDA name, else the shortest name starting with it; already-added ones are
skipped; unmatched names are reported), each with a short English and Greek name ("Lentils, cooked"
/ "Φακές, βρασμένες") and household measures; search an ingredient and **Add** it to a group (its
portion is computed); edit the names and measures inline; remove. The printout uses the curated
short name in the reader's language, then a catalogue translation, then the English short name,
then the USDA name.

**After deploying: run "Load starter list" once on production.**

## Data

- `exchange_foods` (`Mehungry.Food.ExchangeFood`): `ingredient_id`, `group`, `portion_g`,
  `name_en`/`name_el`, `measure_en`/`measure_el`, `position`; unique `(ingredient_id, group)`.
- `professional_clients.exchange_plan` (map, default `%{}`): `%{"starch" => 6.0, …}`, set by
  `Professionals.set_exchange_plan/2` through `Exchanges.normalize_plan/1` (known groups, 0–30 in
  half steps, zeros dropped). `Exchanges.totals/1` adds a plan up.
- Migration `20261206220000_create_exchange_foods.exs`.

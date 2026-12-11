# Vitamins & minerals on the Plan

**Who it serves:** the nutritionist laying down a client's week on the Plan
(`/nutritionist/clients/:id/plan`). Kcal and P/C/F alone hide the gaps a
dietitian actually fixes by swapping meals: low calcium, iron, folate in
pregnancy. (Shipped 2026-12-11, branch `nutritionist-vitamins-minerals`.)

## What the nutritionist sees

- **A "Vitamins & minerals" row under Totals** in the week grid (and a line in
  the day-total card on a phone). Each day reads "● 3 low", "✓ All met",
  "None low", "No data" or, for a child, "Amounts"; "▲ 1 over a limit" is
  added when a nutrient is over its upper limit or sodium over 2 g. A day that
  only the pending AI draft fills reads "Draft · …". The whole week can be
  compared without opening anything.
- **Clicking a day opens its list** (core `<.modal>`, `day_micros_modal`): ‹ ›
  step through the week's days; the reference in words ("Compared with: EFSA
  reference, woman 25–49, pregnant"); the day's kcal and P/C/F; then
  Vitamins | Minerals | Limit (sodium) — a pregnant client gets a "Pregnancy"
  focus first (see below). Each row: amount, % of the
  reference and a bar (scale to 150%, tick at 100%): under 70% warn, 70–99%
  neutral, met basil, above the EFSA upper limit red "▲ Above safe upper
  limit". The day's meals are listed and open the meal editor; "What is this?"
  explains the source and limits.
- **Focus: the nutrients the nutritionist watches, per client** (2026-12-11; no cap). Only the focus
  nutrients are reported as low — in the grid ("● Iron, Calcium low", a count
  from 3) and in the modal (orange). The others still show their amount, % and
  bar, in neutral colours, and are never called low; over an upper limit or a
  client limit is still flagged for every nutrient. The focus sits first in the
  modal ("Focus for this client"); a star on every row adds or removes one (as
  many as wanted), "Use defaults" goes back.
  Stored on the client file (`professional_clients.focus_micronutrients`, a
  string array; NULL = the default; `Professionals.set_focus_micronutrients/2`,
  `MicronutrientReference.with_focus/2`). Defaults
  (`MicronutrientReference.default_focus/1`): pregnant folate, iron, calcium,
  vitamin D, B12; breastfeeding calcium, vitamin D, vitamin A, B12, folate; a
  woman iron, calcium, folate, vitamin D, magnesium; otherwise calcium,
  vitamin D, magnesium, potassium, folate.
- **Missing data is never 0.** A total with foods that have no value reads
  "≥ 90 mg", its bar has a dashed tail, and "1 food has no data" names them.
  A nutrient no food has reads "No data" (not low). Under 70% with more than a
  fifth of the day's foods lacking a value reads "Not enough data", not "low".

## The reference (`Mehungry.Food.MicronutrientReference`)

**EFSA Dietary Reference Values** — *Summary of Dietary Reference Values,
version 4 (2017)*, EFSA (values checked against it 2026-12-11); sodium 2.0 g/day
from EFSA Journal 2019;17(9):5778. PRI where EFSA set one, else AI. Chosen from
the client's current intake: sex, age, pregnancy (`Professionals.Pregnancy`)
and breastfeeding.

| | Men | Women | Pregnancy | Breastfeeding |
|---|---|---|---|---|
| Vitamin A (µg RE) | 750 | 650 | 700 | 1300 |
| Vitamin D (µg) | 15 | 15 | 15 | 15 |
| Vitamin E (mg) | 13 | 11 | 11 | 11 |
| Vitamin K (µg) | 70 | 70 | 70 | 70 |
| Vitamin C (mg) | 110 | 95 | 105 | 155 |
| Thiamin | 0.1 mg/MJ | 〃 | 〃 | 〃 |
| Riboflavin (mg) | 1.6 | 1.6 | 1.9 | 2.0 |
| Niacin | 1.6 mg NE/MJ | 〃 | 〃 | 〃 |
| Pantothenic acid (mg) | 5 | 5 | 5 | 7 |
| Vitamin B6 (mg) | 1.7 | 1.6 | 1.8 | 1.7 |
| Biotin (µg) | 40 | 40 | 40 | 45 |
| Folate (µg DFE) | 330 | 330 | 600 | 500 |
| Vitamin B12 (µg) | 4.0 | 4.0 | 4.5 | 5.0 |
| Calcium (mg) | 1000 (18–24) / 950 | same | same | same |
| Iron (mg) | 11 | 16; 11 from 50 | 16 | 16 |
| Magnesium (mg) | 350 | 300 | 300 | 300 |
| Zinc (mg, phytate 600 mg/d) | 11.7 | 9.3 | +1.6 | +2.9 |
| Potassium (mg) | 3500 | 3500 | 3500 | 4000 |
| Phosphorus (mg) | 550 | 550 | 550 | 550 |
| Selenium (µg) | 70 | 70 | 70 | 85 |
| Copper (mg) | 1.6 | 1.3 | 1.5 | 1.5 |
| Manganese (mg) | 3 | 3 | 3 | 3 |
| Sodium (limit) | 2.0 g | 2.0 g | 2.0 g | 2.0 g |

- Thiamin and niacin are per MJ of the client's calorie aim
  (`Professionals.client_calorie_target/2`); without one, the NRV amount.
  USDA niacin is preformed niacin only, so niacin reads low.
- Iron from 50 for a woman is the post-menopausal 11 mg — age is the proxy, the
  file does not record menopause.
- Upper limits shown only where they apply to the whole diet: vitamin D
  100 µg, B6 12 mg, calcium 2500 mg, zinc 25 mg, copper 5 mg, selenium 255 µg.
  Vitamin A, folic acid and magnesium limits concern preformed retinol,
  synthetic folic acid and supplements, which recipe data can't tell apart.
- **The nutritionist's own limits win** (2026-12-11). When the client file
  sets a daily limit for a mineral — the dietary phase's *Daily limits*
  (`professional_clients.nutrient_limits`: sodium, potassium, phosphorus, e.g.
  kidney disease or low salt, see `client_records.md`) — it replaces the EFSA
  value on that row (`MicronutrientReference.with_client_limits/3`, read in
  `DayMicronutrients.reference_for_client/2`). The row becomes a **limit**:
  "of 2000 mg", red "▲ Above the limit" when over (certain even with gaps),
  never counted as "low", marked "your limit"; the modal says "Potassium,
  Sodium: your limits from the client file (Kidney disease (CKD 3–4)), in place
  of EFSA." It applies to a child too. A nutrient the file leaves blank keeps
  its EFSA value. (The diet-pattern *blueprints* — DASH, Low-Sodium… — only tag
  nutrients "encourage/limit" without numbers and aren't attached to a client,
  so they don't set these.)
- **No sex on the file:** the EU labelling NRV (Reg. (EU) 1169/2011 Annex XIII,
  `Food.NutrientClaims.nrv/0`), "average adult", with an "Add sex and age for
  personal values" link to the client file. Pregnancy or breastfeeding without
  a sex still uses the woman's EFSA values.
- **Under 18:** no reference (adult values don't apply to children) — amounts
  only, no bars.

## How it's computed

- `Mehungry.Professionals.DayMicronutrients.days/2` takes meals grouped by date
  (the Plan's loaded week, or the draft's `PlanDrafts.day_meals/1`) and the
  reference, and returns per day `%{rows, low_count, foods}`; each row carries
  `amount`, `missing`, `missing_foods`, `reference`, `upper`, `limit?`,
  `set_by` (`:efsa | :nrv | :nutritionist`), `pct`, `status`
  (`:low | :near | :met | :over_upper | :not_enough_data | :no_data |
  :no_reference | :limit_ok | :over_limit`).
- It reuses the renal limits' missing-aware day totals
  (`Professionals.NutrientLimits`, now taking any nutrient list): each eaten
  item through `NutrientLimits.meal_items/3` (a recipe's stored nutrients scaled
  to what is eaten, a food's own tree), and a recipe counts a nutrient as
  missing when any of its ingredients has no value for it
  (`NutrientLimits.recipes_missing/2`, one query, raw USDA names matched through
  `NutrientUtils.nutrient_name_matches?/2`).
- The Plan (`NutritionistLive.ClientCalendar`) computes the week's days with the
  other per-week checks (`assign_allergen_hits/2`) and the draft's in
  `PlanDraftReview.put_draft/2`; the view is
  `MehungryWeb.NutritionistLive.VitaminsMinerals` (summary cell + modal body).
- Not shown on the printout or to the client.

Tests: `apps/mehungry/test/mehungry/professionals/day_micronutrients_test.exs`,
`apps/mehungry_web/test/mehungry_web/live/nutritionist_live/vitamins_minerals_test.exs`.

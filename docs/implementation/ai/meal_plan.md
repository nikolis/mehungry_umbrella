# Meal-Plan Generation

AI meal-plan generation is one of the app's flagship user-facing features: from a
short free-text brief (or a structured blueprint), it produces a **7-day plan** —
five slots a day, drawn from the user's own recipes first, then the recipes they
saved, then the public catalog, plus whole-food ingredients — and drops it onto the calendar or stores it as a reusable plan.

This doc has two parts:

1. **[How the feature works](#part-1--how-the-feature-works)** — the production
   pipeline: surfaces, the agent, generation → persistence, and its dependencies.
2. **[Evaluation](#part-2--evaluation)** — the harness that measures whether the
   generated plans are actually *good*, and the latest results.

---

# Part 1 — How the feature works

## What it produces

A plan is **7 days × 5 slots** = 35 entries. The five slots per day are
**Breakfast, Morning Snack, Lunch, Afternoon Snack, Dinner**
(`Mehungry.History.MealType`). Each entry is **either**:

- a **recipe** (`recipe_id` + `cooking_portions` + `servings` — the servings
  *eaten* at that meal, 1–3, the planner's lever for reaching a calorie range), or
- a single **whole-food ingredient** (`ingredient_id` + `quantity` + unit) —
  snacks and light sides are usually an ingredient.

The agent returns *normalized, calendar-independent* entries (relative
`day_index` 1..7 + canonical `meal_type`, see `MealPlanCore.normalize_entry/2`),
so the same output can land on the calendar **or** be stored as a standalone plan.

## Two agents, one core

There are two meal-plan agents, split by **who is planning for whom**:

| Agent | Who it serves | How it learns about the person |
|---|---|---|
| **`UserMealPlanAgent`** | A person planning **their own** week | A free-text brief: the typed prompt, or a blueprint flattened by `blueprint_preferences/1` |
| **`NutritionistMealPlanAgent`** | A nutritionist drafting **a client's** week — the only agent on the nutritionist side | Tools that read the client: `get_client_record` (file + profile via `ClientMealContext`), `get_assigned_plan`, `get_client_summary`, `get_recent_meals`, `get_ratings` |

That is the **only** difference. Everything that decides what may end up in a
plan is shared in **`Mehungry.AI.Agents.MealPlanCore`**, so the two cannot drift:
the guards (diet / avoid / required hashtags / condition-implicated ingredients),
the guarded recipe + ingredient search tools (with per-serving calories),
provenance + validation (`submit_plan`), and normalization. Both agents only
**generate** — neither persists.

## Where it is triggered

| Surface | Agent | Runs as | What happens with the plan |
|---|---|---|---|
| **Calendar** (`CalendarLive.Index`) | `UserMealPlanAgent` | `MehungryWeb.Api.MealPlanWorker` | Written to the viewed week of the user's calendar |
| **Mobile REST API** (`POST /meals/plan-with-ai`) | `UserMealPlanAgent` | `MehungryWeb.Api.MealPlanWorker` | Same |
| **Meal Blueprints** (`MealBlueprintLive.Index`) | `UserMealPlanAgent` | `MehungryWeb.Api.MealPlanWorker` (`blueprint_plan_id` set) | Stored as independent `BlueprintPlanMeal` rows (`MealBlueprints.store_plan_meals/2`), not the calendar |
| **Client file "AI Assist"** (`NutritionistLive.ClientDetail`) | `NutritionistMealPlanAgent` | `Mehungry.ObanWorkers.NutritionistAgentWorker` | Stored as a **pending draft** for the chosen week (this / next); written to the **client's** calendar only when the nutritionist approves it (see *Client drafts wait for approval*) |
| **Client calendar "AI draft week"** (`NutritionistLive.ClientCalendar`) | `NutritionistMealPlanAgent` | `Mehungry.ObanWorkers.NutritionistAgentWorker` | Stored as a **pending draft** for the viewed week; written to the **client's** calendar on approval |

### Every run is an Oban job

No surface runs generation in the page's process — **leaving the page never
cancels a run**, and a page that re-mounts mid-run resumes its "running" state.

- **Own plans** (`MealPlanWorker`, `:ai_interactive` queue): one tracking row per
  run in `api_meal_plan_jobs` (`Mehungry.MealPlanJobs`), inserted in the same
  transaction as the Oban job (`MealPlanWorker.enqueue/1` →
  `MealPlanJobs.create_and_enqueue/2`). The row carries the target and options:
  `blueprint_id`, `blueprint_plan_id` (set ⇒ store on that blueprint plan instead
  of the calendar) and `mode`. The worker broadcasts `"progress"` / `"result"` on
  `meal_plan:<user_id>` — the **same** topic the mobile channel and the web
  LiveViews follow. A crash marks the row `error` and the worker is killed after
  8 minutes (`timeout/1`).
  **A row is only "live" while a live Oban job stands behind it.**
  `MealPlanJobs.fail_if_stale/1` fails a `queued`/`generating` row whose Oban job
  is gone (cancelled, discarded, timeout-killed) or that has been `generating`
  for over 10 minutes, and fails the blueprint plan row it was filling;
  `fail_stale_for_user/1` does that for every in-flight row of a user and also
  fails a blueprint plan left `generating` with no run behind it. These run on
  page mount, on the mobile status poll, before quota is counted, and every ~15 s
  while a page shows a run in progress (a hard-killed worker broadcasts nothing,
  so the pages re-check rather than wait).
- **Client drafts** (`NutritionistAgentWorker`, `:ai_agents` queue):
  `NutritionistAgentWorker.start/1` is the single front door for both
  nutritionist surfaces — it checks quota, refuses a second concurrent draft for
  the same client (Oban `unique` on `professional_id` + `client_id`), and
  enqueues. Progress streams over PubSub as
  `{:nutritionist_agent, client_id, event}` on `nutritionist_agent:<professional_id>`;
  `running?/2` restores the state on re-mount, and both pages re-check it every
  ~15 s while a draft shows as running — a draft whose job died without an event
  (timeout kill, deploy) is reported as failed instead of spinning.

### Client drafts wait for approval

A nutritionist's AI draft **never goes straight onto the client's calendar**
(since 2026-12-01). The worker stores the normalized entries as the client's
pending draft — `Mehungry.Professionals.PlanDraft`, table
`nutritionist_plan_drafts` (`start_date`, `mode`, `entries` jsonb, `summary`,
`status` pending/approved/discarded, `approved_at`, `meals_created`; a partial
unique index allows one `pending` draft per nutritionist + client, and a newer
draft discards the older one). The client sees nothing.

**Plan history (outside review D-5, 2026-12-20).** Every week that is sent is copied into
`nutritionist_sent_plans` (`Mehungry.Professionals.SentPlan`; migration `20261220160000`):
`PlanDrafts.approve/1` (inside its transaction, after the calendar write) and
`PlanDrafts.send_week/3` call `Professionals.SentPlans.record/5`, which reads the week from the
client's calendar and keeps only the meals with `added_by_id` = the nutritionist (`source`
`"draft"` / `"calendar"`, `plan_draft_id`, `meals_count`, `entries` jsonb with the item names
stored). `SentPlans.reopen/5` turns one into a new pending draft through `save_pending/1`,
marked by `nutritionist_plan_drafts.reopened_from_id` (so a `PlanDraft` is an AI draft **or** a
reopened sent week; its `summary` is nil and the pages don't call it an AI draft). It is refused
while `NutritionistAgentWorker.running?/2`, because a finishing run stores its draft over the
pending one. Feature description: `docs/features/professionals/client_records.md` § "Plan history".

**One Plan (2026-12-09, worklist 5-J).** The draft is reviewed on the client's **Plan**
(`/nutritionist/clients/:id/plan`, `NutritionistLive.ClientCalendar`; the `/calendar` routes
stay for old links), opened on the draft's week; the week grid shows the draft's meals in
their cells as dashed **Draft** chips (`draft_items` on the shared calendar `Editor`). The
client file's Plan tab only says a draft is waiting (one status line, 8-H), with a link to that week on the Plan.
After approval the Plan shows **"Sent to … on … · Seen …"** or **"Not opened yet"**
(`PlanDrafts.delivery/3`; `nutritionist_plan_drafts.client_seen_at`, migration
`20261209160000`, set by `PlanDrafts.mark_seen/3` the first time the client opens that week on
the web calendar or through `GET /api/v1/meals`).

The review panel
(`MehungryWeb.NutritionistLive.PlanDraftReview`): each day's drafted meals with
recipe/food names, the recipes linked (`PlanDrafts.preview/1`, `recipe_ids`);
**each day's kcal / protein / carbs / fat** (`PlanDrafts.day_nutrition/1`, computed
exactly as the client's calendar will once approved — a recipe's stored nutrients
× portions ÷ servings, foods through `History.scaled_ingredient_nutrient_tree/2`),
flagged "below / above range" against the client's calorie band
(`ClientMealContext.calorie_band/2`, shown at the top); a remove button per meal
(`remove_entry/2`) with a one-step **Undo** (`raw_entry/2` + `restore_entry/3`);
**Approve and add to calendar** (`approve/1`, the page's primary action) and
**Discard** (`discard/1`). **Approve gate (worklist 5-A):** `PlanDrafts.check/3`
lays out every remaining day of the week as it will be once approved — the draft
plus, in fill-gaps mode, the kcal and slots already on the client's calendar
(`MealPlanCore.existing_day_kcal/3`, `occupied_cells/3`) — with its fit against
the band and the main meals (breakfast/lunch/dinner) it still lacks;
`PlanDrafts.issues/1` keeps the failing days. With any, the panel lists them
(noting the AI's own summary is unchecked), Approve turns into a secondary
**"Approve anyway"** with a confirm, and `draft_approve` without `anyway=true` is
refused server-side. "Approve anyway" also sends a fingerprint of the problems the
page showed (`PlanDraftReview.gate_key/2`); the server recomputes the day issues
and allergen hits and approves only when they match, so an allergy recorded (or
a meal changed) after the page loaded isn't approved under an old confirm — the
panel is shown again with "The checks on this draft have changed". Saving
allergies, the intake or the dietary phase on the client file refreshes the
panel. **Run status (7-D, 2026-12-10):** where a client's latest run stands is read
from the Oban job table — `NutritionistAgentWorker.status/3` (`:running`,
`{:failed, reason, ended_at}` within a day with no draft stored since, or nil) and
`run_statuses/2` for a whole practice — so a run that ended while a page was closed
is still reported. The Plan, the client file's Plan tab (status line) and **Today** show it
through `MehungryWeb.NutritionistLive.AiDraftStatus` (drafting…, or failed with why in
the workspace language and the client's limits in words — allergies, intolerances,
dietary phase — never the planner's word stems; "Try again" reopens the draft form).
The `{:error, text}` broadcast keeps its shape (rolling deploys); a page that gets one
shows a generic failure and re-reads the reason from the job row a moment later.
`last_failure/3` (English text) remains for plain-text callers. Approval:

- locks the draft row, re-checks it is still pending, that the person is still
  the nutritionist's client, and that the week is not over;
- writes through `MealPlanGenerator.persist_entries_to_calendar/5` in the mode
  chosen when the draft was requested, from **today** on (days that passed while
  the draft waited are skipped);
- refuses with `:no_meals_created` (draft stays pending) when nothing could be
  written — e.g. fill-gaps and every slot was filled meanwhile.

Quota (`"nutritionist_meal_plan"`) is recorded when a draft with meals is
**stored** — the AI cost is spent then — not on approval.

### When the week already has meals: the invoker chooses

Before anything is enqueued for a **calendar** target, the page counts the meals
already in the target week. If there are any, it shows the shared
`MehungryWeb.MealPlanModePrompt` and the person who invoked the planner picks:

| Mode | What happens |
|---|---|
| **`fill_gaps`** (default) | Every existing meal stays. An entry is written only where that `(date, meal slot)` cell is empty. |
| **`replace_week`** | Every meal in the 7-day span is deleted (confirmed, with the count shown), then the plan is written — **in one transaction**: if any insert fails, everything rolls back and the week is left as it was (`:replace_failed`). Because the plan replaces the week, `submit_plan` only accepts it when **every day in range has Breakfast, Lunch and Dinner** (snacks optional); a thinner plan is sent back to the model. Nothing is deleted when generation fails. |

Both are enforced at persistence (`MealPlanGenerator.persist_entries_to_calendar/5`)
from the calendar itself — `fill_gaps` holds no matter what the model was told.
The mobile API takes the same choice as `existing_meals` (default `fill_gaps`).

**A nutritionist's draft never touches a client's past days.** Those hold what
the client actually ate. The nutritionist agent plans from *today* onward
(`first_day/1`), `submit_plan` rejects an earlier date, and persistence is called
with `from: today` so `replace_week` deletes only from today on. A week that is
entirely in the past is refused (`:week_in_past`).

### Quotas

Generation is **quota-gated** (checked before enqueue, `record_usage/2` only
when meals were actually created), under two separate features. Because usage
is recorded on completion, **runs still in flight count against the limit at
enqueue** (`MealPlanJobs.check_quota/1`; `NutritionistAgentWorker.start/1` with
`in_flight_count/1`) — several queued runs cannot all pass the check and
overshoot it:

| Feature key | Meters | free | `m3hungry_plus` | `pro` |
|---|---|---|---|---|
| `"meal_plan"` | A person's own plan (`UserMealPlanAgent`) | 0 | 4/mo | 10/mo |
| `"nutritionist_meal_plan"` | A client draft (`NutritionistMealPlanAgent`), charged to the nutritionist | 0 | 0 | **40/mo** |

The owner email bypasses quotas.

## The agents

Both are **tool-use loops** built on `AI.Agent`, running on **Haiku 4.5**
(`claude-haiku-4-5-20251001`) — cheap, fast structured tool calling — threading a
pure accumulator (no process state). `UserMealPlanAgent.run/4` returns
`{:ok, entries}`; `NutritionistMealPlanAgent.run/4` returns
`{:ok, %{entries, rationale, summary}}`; both return `{:error, reason}` on
failure. Config: `max_tokens: MealPlanCore.max_tokens()` (12,000; was 4,096 until a production draft stopped with `:max_tokens_reached` on 2026-12-09), `max_iterations` 14 / 16, telemetry-tagged
`agent: "user_meal_plan"` / `"nutritionist_meal_plan"`.

**One submit retry.** A run that ends without calling `submit_plan` — the model
answered in prose (a clarifying question, a description, a refusal) — is logged
with an excerpt of what the model said and **retried once** with a firmer
instruction appended to the user message (`MealPlanCore.run_until_submitted/2`,
the same safety net `RecipeAgent` uses; emits `no_submit_retry` tagged with the
agent). Only if the retry also ends without a plan does the run fail with
`:no_plan_submitted`. Agent errors (`max_iterations`, API failures) are not
retried. *(Added 2026-11-20 after a mobile run ended in 2.7s with one prose
turn and no tool calls.)*

**There is no fallback pipeline.** The earlier single-shot "legacy" generator was
removed: it ignored the blueprint, the diet and the avoid list, and drew from
every user's recipes. A failed run now fails, with a readable message
(`MealPlanCore.error_message/1`) and no quota charge.

### Whose recipes

Both agents use `catalog: {:user, id}` (the person planning: the user, or the
nutritionist drafting), which `RecipeVectorSearch` serves as a **ranked** search
(`ranked_for_user:`): the person's **own** recipes first, then the public recipes
they **saved** (`user_recipes`), then the rest of the **public** catalog. Each tier
is similarity-ranked and fills what the previous tiers left of the result limit
(20), and each result carries `source: "own" | "saved" | "public"`; the tool
description and prompt tell the model to prefer own and saved recipes. Another
user's `private` recipe is never returned, so nobody's staged/private recipes leak
into another person's plan. *(Until 2026-11-24 the consumer agent searched own
recipes only, so a brand-new user's "Plan with AI" always failed with an empty
catalog; the nutritionist side fell back to public only when they had authored
none.)* A person with ≥20 relevant own recipes fills the limit from their own tier,
as before. Every search keeps **5 of the 20 slots for public recipes**:
own + saved fill at most 15, and any public slots the public tier can't fill go
back to own → saved, so the list is still full when it can be.

**Past days are never planned.** A calendar run (web calendar, mobile "Plan with
AI") passes `from: MealPlanGenerator.plan_from(start_date)` — today when the plan
week has already begun and isn't over yet, else nil (a week wholly ahead or behind
is planned in full). `UserMealPlanAgent` then plans `first_day..start+6` (prompt,
snack months, occupied cells, existing calories, `submit_plan`'s accepted range),
the calendar's "this week already has meals" count only looks from that day, and
`persist_entries_to_calendar` neither writes nor replaces before it, the same way
the nutritionist agent already handled a client's past days. Blueprint plans are
calendar-independent and unaffected.

### Tools the model is given

| Tool | Purpose |
|---|---|
| `get_recent_meals` | Last 21 days of the person's meal history, so the plan avoids repeating what they just ate |
| `search_catalog` (user) / `search_recipes` (nutritionist) | Guarded semantic search of the catalog (`RecipeVectorSearch`) — returns `recipe_id`, title, difficulty, servings, `total_minutes` (prep + cook, null when unknown), **per-serving calories** (`MealPlanCore.per_serving_calories/1`, the same `NutrientUtils.macro_summary/1` the calendar uses) and the recipe's **meal roles**. An optional **`slot`** input scopes the search, in SQL, to recipes whose roles fit that slot (plus unclassified ones); an optional **`part`** (`salad` / `dessert`) searches that role instead, for a Lunch side — see [`../food/meal_roles.md`](../food/meal_roles.md) |
| `list_snack_options` (snack mode) | The run's allowed snack foods, built once at run start (`MealPlanCore.snack_options/3`): **`seasonal_fruits`** — curated `fresh_fruit` on the market (grown locally or imported) in the person's country (the **client's** for a nutritionist draft) in the plan's month(s), and **`nuts`** — curated `dried_nut`; both through the run's diet/avoid guards, shaped with `kcal_per_100g` + unit options carrying `kcal_per_unit`. Calling it makes exactly those ingredients submittable. See [`../food/snack_ingredients.md`](../food/snack_ingredients.md) |
| `search_ingredients` (fallback only) | Open whole-food ingredient search — offered **instead of** `list_snack_options` only when no curated nut survives the run's guards (nothing curated yet, or every nut excluded by the person's diet/avoid list); same shape |
| `submit_plan` | Validate + accept the plan; the **only** way to finish. Each entry is one `(date, slot)` **meal with a list of `items`** — recipe items (`recipe_id`, `part` main/salad/dessert, `cooking_portions`, `servings`) and/or ingredient items (`ingredient_id`, `quantity`, `unit_selection`); the older one-item flat entry is still accepted (`MealPlanCore.expand_entry/1`). An empty plan or meal is rejected; so is a composition violation or a day outside the calorie band (below) |

The nutritionist agent adds its client-context tools (see the table above); the
three tools here are the shared `MealPlanCore` implementations in both agents.

### The invariants it enforces

The DB is the source of truth; the model is never trusted blindly
(`docs/ai/ai.md` → "Validate, don't trust"). `submit_plan` rejects and makes the
model retry when:

- **Provenance:** a `recipe_id`/`ingredient_id` the search tools never surfaced
  this run (the dominant hallucination mode) — steers the model back to search.
- **Shape:** an item with both a recipe *and* an ingredient, or neither; a meal
  with no items or more than 6; a bad date/slot; a duplicate (day, slot); a
  non-positive ingredient quantity.
- **Composition** (`MealPlanCore.Rules`, pure, one error per violation, each
  telling the model which call fixes it). Rule groups are switched on per run via
  `acc.rules`, set by `MealPlanCore.with_snack_options/2`: **snack mode** (at least
  one curated nut available) = `[:composition, :time, :snack_kinds, :snack_variety]`;
  **fallback** (no nut) = `[:composition, :time, :snack_variety]` with the open ingredient search
  (logged). `default_rules/0` (`[:composition]`) applies only to a hand-built
  accumulator:
  - always: a **main** recipe's roles fit its slot (below);
  - `:composition`: Breakfast = exactly one breakfast recipe (+ ingredients);
    Lunch = exactly one main/soup + at most one `salad` part + at most one
    `dessert` part (each must carry that role; unclassified passes), no
    ingredients; Dinner = exactly one recipe, nothing else; snacks =
    ingredients only, at least one;
  - `:time`: Breakfast recipe ≤ 15 min, Dinner recipe ≤ 40 min unless it has the
    `dinner` role, unknown time fails (`Food.total_time_minutes/1`). The recipe
    search applies the same caps **in SQL** when `:time` is on (slot `Breakfast`
    → `max_total_minutes: 15`; `Dinner` → `40` with `time_exempt_roles: ["dinner"]`;
    Lunch and salad/dessert parts uncapped), so the model is never offered a dish
    `submit_plan` would reject;
  - `:snack_kinds`: snack/breakfast ingredients come only from the run's
    seasonal-fruit / curated-nut sets; morning snack ≥ 1 fruit (nuts when no fruit
    is in season — the tool says so in its `note`), afternoon snack ≥ 1 nut.
  - `:snack_variety` (plan-wide): one snack ingredient may fill at most **2** snack
    slots of the plan (`Rules.snack_repeat_max/0`), counted per snack cell (fruit +
    nut in one snack is one use of each). The cap rises only when the ingredient's
    pool can't share the load — `ceil(slots needing that kind / pool size)`: fruit
    covers the morning snacks, nuts the afternoon ones (and the morning ones too
    when no fruit is in season), so one curated nut may fill every afternoon snack.
    The error names the food and its dates so the model swaps the extras. *(Added
    2026-11-24 after a production draft put "Almonds, unsalted" in 12 of 12
    snacks: no fruit was curated yet, and nothing checked snack repetition.)*
  - **Client-plan rules** (`NutritionistMealPlanAgent` only, added on top of the
    groups above — worklist P2-05, from the nutritionists' usability test):
    - `:no_repeat_in_day` (`Rules`, plan-wide): a recipe may appear in only one of a
      day's Breakfast, Lunch and Dinner. That rules out **leftover dinners** for
      client plans (the prompt and `composition_block/1` no longer offer
      `leftover_of`; a leftover the model sends anyway resolves to Lunch's recipe and
      fails this rule). The consumer's own plans keep leftovers.
    - `:snacks_required` (`submit_plan`): every day the plan covers (has any entry
      on) has a Morning and an Afternoon Snack, planned or already on the calendar
      (`occupied_cells`). A replace-week plan covers all seven days.
  - **Dietary phase** (P2-05): the client file's `dietary_phase`
    (`"low_residue"` | `"low_fodmap"`, set on the Record tab) is enforced through the
    existing guards by `Professionals.DietaryPhase`: `ingredient_ids/1` (ingredient
    names matched by a word-boundary regex, e.g. almonds, lentils, chickpeas, bran,
    raisins for low-residue; onion, garlic, legumes, apple, honey, milk for
    low-FODMAP) join `avoid_ingredient_ids`, so recipes containing them and snack
    options made of them are never offered; `title_terms/1` (salad, raw, σαλάτα,
    φασόλ…) join `avoid_word_terms` (word-start matching, so "raw" doesn't drop
    strawberries and the Greek stem for raw doesn't drop ζωμός/broth); `guidance/1`
    adds a prompt block with what to prefer. `get_client_record` returns
    `dietary_phase` and `dietary_phase_excludes`. A low-residue phase removes the
    nuts, so a run falls back to the open snack search when no curated nut is left.
    Low-FODMAP list widened 2026-12-09 (peas, soy beans, hummus, falafel, figs, dates,
    dried fruit, blackberries, persimmon, lychee, applesauce, savoy cabbage, buttermilk,
    custard, mascarpone, cottage cheese, polyol sweeteners, high-fructose syrup), with
    English title terms (lentil, bean, chickpea, mushroom, apple…) beside the Greek ones,
    and a kept-pattern so **lactose-free / lactose-reduced** milk and yogurt stay
    available. **Big wheat dishes** (pizza, pita, pasta, spaghetti, lasagne, pastitsio,
    couscous, bulgur, orzo… in English and Greek) are dropped by title unless the title
    says gluten-free (`DietaryPhase.title_rules/1` → the guards' `:title_rules`,
    `MealPlanCore.reject_by_title_rules/2`; owner decision 2026-12-09, after a production
    draft had three pizzas and two pitas in a week). "Gluten-free" saves only the wheat
    rule — a gluten-free garlic pizza is still out. Other wheat stays a prompt limit.

  `MealPlanCore.composition_block/1` renders the same rules into both agents'
  prompts, so the prompt and the check can't drift.
- **Kidney disease (`renal_ckd`, 8-G):** nothing is excluded by name. The client context
  carries `nutrient_limits` (protein g/day range from g/kg × weight, sodium / potassium /
  phosphorus mg maxima — `ClientMealContext`), `DietaryPhase.guidance/1` tells the model to
  keep each day within them (no added salt, fresh over processed, low-potassium produce when
  potassium is limited), and with limits set the guards' `:report_limits` adds `per_serving`
  `protein_g` / `sodium_mg` / `potassium_mg` / `phosphorus_mg` to every recipe search result
  ("unknown" where an ingredient has no value, `NutrientLimits.recipes_missing/2`). The
  limits are aimed at, not validated: the Plan and the printout flag days over.
- **Gestational diabetes (`gestational_diabetes`, 8-G):** `nutrient_limits.carbs_g_min` (175 g,
  ADA) in the context, `per_serving.carbs_g` in search results, and guidance to spread
  carbohydrate over 3 meals and 2–3 snacks (nutritionist drafts always include both snacks),
  low-GI, no weight loss, pregnancy food safety. A pregnant client's `anthropometrics` carry a
  `pregnancy` block (weeks, trimester, GDM, breastfeeding, "no weight-loss target", food safety);
  the calorie band already holds the extra energy and never a deficit (`CalorieBand`).
- **Foods to avoid (8-G):** the file's "avoid" notes — hard ones through the allergy terms
  (`ClientAllergies.with_avoid_foods/2`), soft ones added to `allergen_terms` — are kept out
  by name like an allergy, and listed for the model as "Never use (nutritionist's
  instruction)".
- **Fill-gaps occupied cells:** in a fill-gaps run each agent passes
  `acc.occupied_cells` (`MealPlanCore.occupied_cells/3` — the `(date, slot)` cells
  already on the calendar; the user agent also lists them in its prompt). Entries
  for those cells are **dropped before anything else** (the success message says
  how many): they'd be skipped at persist time anyway, and counting them used to
  double-count calories against `existing_day_kcal` (a day then landed under the
  band once saved, with no warning).
- **Meal roles** (in `Rules`): a main recipe whose known roles
  (`Mehungry.Food.MealRoles`) don't fit its slot. Lunch and Dinner need a `main`
  or `soup` (Dinner also accepts the evening-only `dinner` role), Breakfast a `breakfast` dish, and snacks a `snack`/`dessert`/`drink`
  (or, preferably, a whole-food ingredient). So a meze like "Patlıcan Salatası" is
  never a whole dinner. Unclassified recipes and ingredient entries pass;
  `component`-only recipes are never offered. Roles are AI-classified and
  admin-reviewed: [`../food/meal_roles.md`](../food/meal_roles.md).
- **Avoid-foods** (e.g. Low-FODMAP): the avoid terms (see the guards table below) are
  filtered out of search results *before* the model sees them (so a filtered id
  never enters the provenance set) **and** forbidden in the prompt. Belt and
  suspenders. `MealPlanCore.avoid_terms/1`, `reject_avoided/3`. This is the **specific-food**
  layer (onion, garlic, honey) — literal substring matching.
- **Diet (vegan/vegetarian/pescatarian)**: a separate **category** layer.
  `search_catalog` keeps only diet-compatible recipes and `search_ingredients`
  drops ingredients in diet-excluded categories (`Categories.diet_category_ids/1`)
  — so "chicken" and "salmon" are excluded from a vegan plan, which the substring
  layer can't do. Vegan/vegetarian use the **positive** `#vegan`/`#vegetarian`
  tag (`Food.recipe_ids_with_diet_tag/2`, precomputed by `DietClassifier` — the tag
  is only ever earned from ingredient categories; a `#vegetarian` written in a
  description that the ingredients contradict is unlinked, see `docs/growth/hashtags.md`);
  **pescatarian** gates on the same function — recipes tagged `#pescatarian` (fish,
  no meat) **or** `#vegetarian` — so all three diets rest on earned tags (the lenient
  category-only `Food.pescatarian_recipe_ids/1` is no longer used by the planner).
- **Condition-implicated ingredients** (nutritionist agent): the exact ingredient
  ids the client's conditions rule out (`ClientMealContext.avoid_ingredient_ids`)
  are dropped from ingredient search **and** any recipe containing one is dropped
  (`Food.recipe_ids_containing_ingredients/2`) — composition-aware, unlike the
  title substring. *(The source, `Health.ingredients_for_condition/2`, currently
  returns `[]` since the species↔compound graph was dropped, so this layer is
  wired but inert until that read is restored.)*

**Where each agent's guards come from** (`MealPlanCore.guards/1`):

| Guard | `UserMealPlanAgent` | `NutritionistMealPlanAgent` |
|---|---|---|
| Diet | The blueprint's pattern, else the user's profile diet (vegan / vegetarian / **pescatarian**) | The client's diet from `ClientMealContext` |
| Avoid terms (substring) | Blueprint `avoid_foods` ∪ the user's personal avoid list (`UserProfile.avoid_foods`) | The client's profile avoid list ∪ condition-implicated food names |
| Free-text avoid terms (word-start) | — | The intake's allergies / intolerances / aversions (`ClientMealContext.avoid_free_text`) |
| Required hashtags | Blueprint `required_hashtags` | — |
| Avoided ingredient ids | — | `ClientMealContext.avoid_ingredient_ids` |

**Free text is enforced more carefully than curated lists.** Intake fields are
typed prose split on commas, so `MealPlanCore.free_text_terms/1` drops
non-answers ("no", "none", "n/a", "-", "όχι"…) and fragments under three
characters, and `reject_avoided_words/3` matches the rest only at the **start of
a word** — "oil" drops "Olive oil", not "Boiled eggs"; "ham" drops "Ham
sandwich", not "Graham crackers". Curated lists keep substring matching. The
enforced terms are shown to the nutritionist with every result, and with a
failure caused by an exhausted catalog ("Foods excluded for this client: …").

The nutritionist agent resolves `ClientMealContext` **once per run**: the same
map is what `get_client_record` shows the model and what the guards are built
from, so the brief and the filters cannot disagree.

On acceptance the entries are normalized (`normalize_entries/3`) to
`%{day_index, meal_type, items: [item]}`: calendar dates → relative `day_index`,
slot label → canonical `meal_type`, each recipe item keeps `part` /
`cooking_portions` / `servings`, and each ingredient item's `unit_selection` is
resolved to real `measurement_unit_id` / `ingredient_portion_id` FKs (falling back
to grams if the model picked an invalid unit). `MealPlanCore.entry_items/1` reads
either that shape or the older one-item flat entry.

### The calorie band — a range each day must land in

A draft once averaged ~1,270 kcal/day for a client with TDEE 1,995: every recipe
was persisted as exactly one serving, snacks carried no calories, and nothing
checked the day total. The band closes all three.

**Which band** (`Mehungry.Professionals.CalorieBand`, pure):

| Basis | Range | Aim |
|---|---|---|
| Nutritionist typed a `target_kcal` | ±10% of it (goal type ignored) | the target |
| else TDEE, goal type **lose** | −20% … −10% of TDEE | −15% |
| else TDEE, goal type **maintain** / unset | −10% … +10% of TDEE | TDEE |
| else TDEE, goal type **gain** | +10% … +20% of TDEE | +15% |
| else the client's own profile target | ±10% of it | the target |
| nothing | no band — no calorie check | — |

**A child** (current intake `age` under 18, worklist 8-F) gets a band **only** from a typed
`target_kcal` — never from the energy estimate (the IOM EER) or the client's own target — so
a growing child is never given a computed deficit. `NutritionistAgentWorker.start/1` refuses
to draft for a child without one (`{:error, :child_needs_target}`,
`ClientMealContext.child_without_target?/2`), and the agent's client facts describe them as
a growing child (`estimated_energy_requirement_kcal`, no BMR, "no weight-loss deficit").

- **Nutritionist drafts** take the band from `ClientMealContext.resolve/2`
  (`calorie_band`; `calorie_target` is its aim). Its TDEE is the client's *current*
  one (`Professionals.get_current_intake/1`: the latest intake brought up to date from
  the newest measured visit), the same figure the client file's Energy card shows. `goal_type` is a Lose / Maintain /
  Gain select on the client intake.
- **Macro targets (C-8)**: when the nutritionist set a protein / carbohydrate / fat split on
  the intake, `ClientMealContext.resolve/2` carries it as `macro_targets`
  (`%{protein_pct, carbs_pct, fat_pct, protein_g_per_day, carbs_g_per_day, fat_g_per_day,
  note}`; the gram keys only when there is a band, at its aim — `Professionals.MacroTargets`),
  so `get_client_record` returns it, and the prompt's MACROS line asks the model to prefer
  dishes that bring each day close to it. It is a **soft aim, not enforced**: `submit_plan`
  does not check it, search results do not show fat, and the calorie range, nutrient limits
  and meal rules always come first. `UserMealPlanAgent` has no such key.
- **A person's own calendar plan** gets ±10% around
  `Professionals.effective_calorie_target/2` (their nutritionist's prescription
  while they work together, else their own target) — `UserMealPlanAgent.calorie_band/3`.
  No band when the plan follows a blueprint (its per-day targets reach the model
  through the brief) or is an independent blueprint plan (which stores no servings).

**How it is enforced** (`MealPlanCore`):

- The prompt carries the range as a hard rule with a floor (`calorie_block/1`) —
  "being under is as wrong as being over".
- The run accumulator keeps a calorie ledger filled by the search tools
  (`recipe_meta[id].calories`, `ingredient_kcal[id][unit_selection]`), so
  `submit_plan` totals each planned day with no extra queries: recipe kcal ×
  `servings` + ingredient `kcal_per_unit` × quantity + **what is already on the
  calendar that day** in fill-gaps mode (`existing_day_kcal/3`, the calendar's own
  aggregation). `off_band_days/2` returns the days outside the band; each becomes
  an actionable error ("totals 1,032 kcal; must be between 1,596 and 1,796 — add
  about 564 kcal: raise `servings`…"). A day holding an entry of unknown calories
  is skipped rather than guessed.
- **The model picks the dishes; the code sets the amounts** (`balance_days/2`).
  The first live draft with the check on averaged the right number (~2,020 kcal
  for a 1,995 target) but left 5 of 7 days outside the band — the model cannot
  reliably add up 35 entries, and whole servings of a 740-kcal dish are a coarse
  lever. So before judging a day, `submit_plan` rebalances every off-band day
  deterministically, changing **amounts only, never what is eaten**: a meal's
  **main** recipe servings (1–3 at Lunch/Dinner, 1–2 elsewhere; a Lunch salad /
  dessert part keeps its amount) and ingredient quantities (grams in 5 g steps
  within 0.5–1.5× of the model's choice; countable units 1–2). It searches every
  combination for the day when there are ≤ 2,000, otherwise (a composite day can
  hold ~10 items) runs **coordinate descent** from the model's amounts — repeatedly
  taking the single change that improves the score most — and takes, in order: closest
  to the band (inside when possible) → dinner not heavier than lunch → smallest
  change from the model's amounts (servings counted step by step) → closest to
  the aim. A day already inside the band is never touched. Only a day no amounts
  can fix — it needs different dishes — is sent back to the model.
- **Bounded:** after 2 calorie-only rejections the plan is accepted and the days
  still off come back as `calorie_warnings` (`%{date, total, min, max}`) — a thin
  catalogue degrades to an honest note, never a failed draft. The nutritionist's
  result text states the range and lists those days; a person's own run stores
  `calorie_range` + `calorie_warnings` on the job result (calendar message, mobile
  spec §"Plan with AI").
- `servings` is honoured **only when a band is enforced**; otherwise every recipe
  stays at one serving, which is what blueprint plans and `PlanCompatibility` assume.

### Food preferences, allergens, fasting and kitchen (2026-12-05)

**The client's own calendar in a nutritionist's draft (2026-12-22).** Without the
client's health-data consent the `NutritionistMealPlanAgent` reads only the meals
this nutritionist planned and the client never changed
(`Professionals.client_calendar_scope/2` → `[planned_by: id]`, kept on the run as
`calendar_scope`): `get_client_summary` / `get_recent_meals`
(`MealPlanCore.recent_meal_entries/3`), the week's `get_assigned_plan` list and
`existing_day_kcal` (also `PlanDrafts.check/3`'s `existing_kcal`), and the
"week already has N meals" count. `occupied_cells` stays unscoped, so fill-gaps never
writes over a slot it cannot see. Approving a `replace_week` draft clears only this
nutritionist's untouched meals (`persist_entries_to_calendar/5` `:planned_by`), so a
hidden client meal stays and a planned one may sit beside it.

Both agents read the person's `Accounts.FoodPreferences.summary/1` — for a
nutritionist's draft only once the client has granted health-data consent
(`ClientMealContext.resolve/2` → `food_prefs_summary`, plus the nutritionist's own
`nutritionist_food_limits` / `nutritionist_food_notes`). `MealPlanCore.Preferences`
turns it into:

- **guards** (`merge_guard_opts/2`): EU-14 allergens + lactose/coeliac terms
  (`Food.Allergens.guard_terms/2`, EN + EL + accent-free) → `allergen_terms`
  (substring of the title / food name **and of every ingredient name in a
  recipe**, see below); "never" foods' `match_terms` → `avoid_word_terms` (word start);
  `fasting` practice; `max_cook_minutes` (quick 20 / normal 45) capping Lunch and
  Dinner searches (and dropping the Dinner `dinner`-role exemption under the cap);
- **fasting**: `acc.fasting_dates` (ISO strings from `Food.OrthodoxFasting`); the
  search tool's `fasting_day: true` filters to `#vegan` recipes; `submit_plan` adds
  `Preferences.fasting_errors/2` (a non-vegan recipe or an animal-category ingredient
  on a fasting date);
- **prompt** (`prompt_block/4`): loves (minus anything the nutritionist limited),
  willing-to-try (≤ 1–2 a week), never (already filtered), unfiltered intolerances,
  kitchen, nutritionist limits/notes, and the fasting dates.

Feature doc: `docs/features/food_preferences.md`.

### The draft summary's language (6-K, 2026-12-10)

`NutritionistAgentWorker.start/1` takes `:language` (the workspace's Gettext locale,
`"en"` / `"el"`, passed by the client file and the Plan page) and stores it in the job.
The agent is told to write its rationale and closing message in Greek when it is
`"el"`, and the worker's own lines ("N meals drafted…", the calorie range, the
excluded foods) have Greek versions (`tr/3` — core has no Gettext). Jobs queued
without it stay English.

### Allergies the nutritionist records (5-B, 2026-12-08)

A nutritionist's client draft also enforces the allergies on the client **file**
(`Professionals.ClientAllergies.for_file/3` — the record, its suggestions not
dismissed (6-A), and with consent the client's own answers), **with or without the client's
health-data consent** — they are the nutritionist's own record (owner decision,
2026-12-08). Sources: the EU-14 allergen / intolerance codes ticked on the file
(`professional_clients.allergens` / `intolerances`), and codes named in free text
— the file's `allergy_notes` and the intake's `allergies` / `food_intolerances`
(`Food.Allergens.codes_in_text/1`: planner words, labels and common names such as
"shellfish", "dairy", "coeliac", at word starts, accent-free; a comma inside
brackets doesn't split an entry, so "Peanut allergy (anaphylaxis, carries EpiPen)"
→ peanuts; entries also split on and/και/or/ή, "/", "&" and "+", so "milk and
kiwi" doesn't hide the kiwi). An entry naming no known allergen is kept as
`unchecked` and its **food words** — reaction words ("severe", "anaphylaxis",
"EpiPen"…) and filler ("allergic to", "carries an") dropped, so "Kiwi (severe
reaction)" → "kiwi" — go into `unchecked_terms`, which join `allergen_terms`
(with accent-free variants): screened by name in dish titles and ingredient
names. An entry made only of reaction words is not an allergy. Tree nuts include
"nuts" (USDA's "Nuts, mixed nuts"), Brazil nuts, pine nuts, pesto, Nutella; the
Greek "φιστίκια"/"φυστίκια" count as peanuts **and** tree nuts (everyday Greek
uses them for peanuts). `ClientMealContext.resolve/2` returns `allergies` (labels,
shown to the model), `allergies_unchecked` and `allergen_terms` (guards only).

**`allergen_terms` guard** (`MealPlanCore.guards/1`): the terms join `avoid_terms`
(title / food-name substring) **and** `reject_recipes_with_allergens/2` drops a
recipe when any of its ingredients' names contains one
(`Food.ingredient_names_by_recipe/1`) — "Asian salad" with roasted peanuts is
dropped though its title doesn't say so. The client's own consent-gated allergens
use the same guard.

**Draft review:** `PlanDrafts.allergen_hits/2` checks a stored draft against
`ClientMealContext.enforced_allergies/2` (file ∪ consented client answers) the same
way — title, ingredient names, food names — so a draft made before an allergy was
recorded is caught. Hits are listed in red and, like 5-A's day issues, turn
**Approve** into **Approve anyway** (enforced server-side too). The panel says what
was checked, lists free-text entries that name no known allergen as **"Checked by
name only"** (a hit is reported under the word, e.g. "kiwi"), and intolerances
without a food list as **"Not checked automatically"**.

**On the calendar** (`Professionals.CalendarAllergens.hits/4`): the client
calendar checks the meals of the week shown with the same test
(`ClientAllergies.codes_in_names/2` — dish title, every ingredient of a recipe,
a food logged on its own), however they got there: added or edited by hand, a
copied day or week, an adapted recipe, a dish swapped after approving. Hits are
listed above the calendar (`#calendar-allergen-hits`), and a save that adds one
says so in an error flash ("Satay bowl contains Peanuts, one of the client's
allergies."). It warns; it doesn't block the save.

**Item marks (7-B):** both checks are built on per-item marks —
`ClientAllergies.item_mark/2` = `%{codes, low_lactose}` — so every view can name
the allergy on the item itself: `CalendarAllergens.marks_for/4` (`ref`
`{:recipe | :ingredient | :food, id}` per meal; `marks_by_meal/1`) and `PlanDrafts.item_marks/2` (keyed `{date, meal_type, label}`
by `marks_by_item/1`). `hits_for/4` and `allergen_hits/2` are those marks with an
allergy; a `low_lactose` mark (a low-lactose dairy food for a lactose-intolerant,
not milk-allergic client) is informational and never gates Approve.
`History.week_plan/3` items carry `meal_id` + `ref` and `History.week_summary/2`
items `meal_id`, for the printout and the week glance.

### What the avoid-foods filter matches against — and its blind spots

`reject_avoided/3` is a **case-insensitive substring** test (`String.contains?`)
run against two strings: a recipe's user-authored **title** and an ingredient's
**`name`** — which for USDA-imported ingredients is the **raw USDA description**
(`"Onions, raw"`, `"Beef, ground, 80% lean"`, `"Wheat flour, whole-grain"`;
`FoodParser` sets `name: attrs["description"]`). It *is* a real filter — a
dropped id never enters the provenance set, so the model can't submit it even by
guessing — but its reliability is bounded by that substring test:

| Avoid-term shape | As an ingredient/title filter | Why |
|---|---|---|
| Singular English food noun (`onion`, `beef`, `wheat`) | ✅ reliable | USDA descriptions lead with the noun, so the term is a substring (`onion` ⊂ `Onions, raw`) |
| Category / collective word (`legumes`, `grains`, `processed foods`, `cured meats`, `refined sugar`) | ❌ **no-op** | No single ingredient is literally named this → matches nothing; survives only as prompt text |
| Non-English surface (a Greek recipe title / localized ingredient name) | ❌ misses | The agent matches the **base English** name/title; `IngredientSearch.search_in_language/3` is **not** used in the loop |
| USDA synonym spelled differently (`maize` vs `corn`) | ⚠️ partial | Only the exact substring is caught — no alias expansion |
| Coincidental substring (`rice` ⊂ `licorice`, `corn` ⊂ `popcorn`) | ⚠️ false positive | Over-exclusion (safe direction) but noisy |

**What's missing / not built (the known gaps):**

1. **No synonym/alias expansion** — one term matches one spelling. "corn" won't
   catch "maize"; "shrimp" won't catch a title that only says "prawns".
2. **No cross-language matching** — English avoid terms vs. localized recipe
   titles or ingredient names simply don't match. The loop reads base English
   strings; the translated-search path exists but isn't wired into enforcement.
3. **No ingredient-composition awareness for plain avoid terms** — the substring
   sees only the food *name*, never a recipe's ingredient list, so **hidden**
   instances (dairy in a sauce, onion in a stock) are invisible. A compound
   **dish** is caught only when the term appears in its *title* ("Garlic Chicken").
   **Allergens are the exception** (5-B): `allergen_terms` are also matched
   against every ingredient name of a recipe. A ready-made product whose
   ingredient name hides the allergen (gluten in "soy sauce") is still missed.
4. **Collective terms need the category layer, which covers vegan/vegetarian
   (+WFPB) and pescatarian.** For every other diet, a collective avoid term is
   dead weight unless it's **hand-concretized** into specific nouns (why
   paleo/whole30 now list `rice/oats/beans/…` instead of just `grains/legumes`).
   There is no general "category → member foods" resolution for arbitrary avoid
   terms.

**Net:** the avoid-foods filter is dependable only for **concrete, singular,
English food nouns**. Collective/synonym/cross-language cases fall back to the
soft prompt line (`avoid_block/1`) and the model's judgement — not a guarantee.
The robust path for whole-category exclusion is the taxonomy filter
(`diet_mode` → `recipe_ids_with_diet_tag`/`pescatarian_recipe_ids`/
`diet_category_ids`), now covering vegan, vegetarian, WFPB, and pescatarian.

### Composition rules (shipped 2026-11-24)

A shared, code-enforced rule set for what each slot may contain, built in four
phases (all shipped):

| Slot | Allowed composition |
|---|---|
| Morning snack | ≥1 seasonal fruit, optionally + nuts |
| Afternoon snack | ≥1 curated nut, optionally + seasonal fruit |
| Breakfast | 1 `breakfast` recipe with prep + cook ≤ 15 min, optionally + seasonal fruit / nuts |
| Lunch | 1 `main`/`soup` recipe, optionally + 1 `salad` and/or + 1 `dessert` recipe |
| Dinner | leftovers of that day's Lunch, or a `main`/`soup`/`dinner` recipe ≤ 40 min, or any `dinner` recipe |

1. **Data readiness — shipped.** None of it changes the agents yet:
   - the person's `country` (`user_profiles`);
   - core's seasonality seam `Food.SeasonalAvailability`
     ([`../seasonality.md`](../seasonality.md#core-seam));
   - curated `fresh_fruit` snacks + `Food.seasonal_fruit_ids/2`
     ([`../food/snack_ingredients.md`](../food/snack_ingredients.md));
   - `Food.total_time_minutes/1`, the `RecipeVectorSearch` `max_total_minutes` /
     `time_exempt_roles` filters, and the AI backfill of missing times
     ([`../food/recipe_times.md`](../food/recipe_times.md)).
2. **Composite entries — shipped.** A slot holds a list of items, checked by the
   pure `MealPlanCore.Rules` (`:composition` on; `:time` / `:snack_kinds` written
   and tested but off until Phase 3). Recipe search takes a `part` (salad/dessert).
   Calendar persistence writes one `UserMeal` per meal with all its items;
   blueprint plans store one `BlueprintPlanMeal` row per recipe in the cell
   (main row carries the ingredients) — no schema change, plan readers already
   treat several rows in a cell as one meal. Balancing works over items (salad /
   dessert fixed; coordinate descent past 2,000 combinations). Fill-gaps no longer
   double-counts calories (occupied cells dropped first).
3. **Rules live — shipped.** Both agents build their snack options at run start
   (person's / client's `country`, the plan's month(s) — a week crossing a month
   boundary counts fruit in season in either) and run in snack mode with every rule
   group on, or fall back (no curated nut) to the open ingredient search with
   `:snack_kinds` off. `list_snack_options` replaces `search_ingredients` in snack
   mode; slot searches apply the time caps in SQL; prompts describe the rules from
   the same `composition_block/1` (the nutritionist's old free-text BREAKFAST rule
   now points at the time cap). The nutritionist progress label is "Picking
   seasonal fruit and nuts…". The eval catalog curates its nuts + fruit (in season
   via the `EvalSeasons` stub) and the scorer gained a `:composition` check (same
   `Rules`), so live evals exercise snack mode.
4. **Leftovers — shipped** (consumer plans only since P2-05: the nutritionist's
   client plans forbid the same dish twice in a day). A Dinner item `{"leftover_of": "Lunch", "servings": n}`
   (no recipe_id). `MealPlanCore.resolve_leftovers/1` (in `submit_plan`, after
   occupied cells are dropped) turns it into that day's **Lunch main in this plan**
   (`"leftover" => true`); no such Lunch — or a non-Dinner slot — is an error to the
   model. A leftover is exempt from the Dinner role and 40-min checks (it was judged
   at Lunch; reheating takes no prep) but counts toward the day's calories and is
   balanced like any main. Normalization marks it `leftover: true, cooking_portions:
   0` and raises the Lunch main's `cooking_portions` to ≥ lunch + leftover servings
   (cook once, eat twice). Persisted as a **`cooking: false`** recipe row — **not**
   `consume_recipe_user_meals`, which turned out to be the mobile "I ate this" tick
   (it would have marked Lunch eaten, isn't counted in nutrition, and only checks
   portions within one meal). Blueprint plans store the leftover row with
   `cooking_portions: 0`, which `import_plan_to_calendar/3` reads back as
   `cooking: false`. See [`../history_calendar.md`](../history_calendar.md) →
   *Leftovers*.

### Recipe search is exact (ivfflat probes)

`recipes_embedding_idx` is an **ivfflat** index (`lists = 100`). When Postgres uses
it for `ORDER BY embedding <=> … LIMIT n`, it probes **one** list by default and
applies the `WHERE` filters (owner, meal roles, time) afterwards — so a filtered
search (a person's own small catalog) could come back short or **empty** whenever
the planner picked the index (statistics-dependent, which showed up as
order-dependent test failures). `RecipeVectorSearch` now runs the vector query in a
transaction with `SET LOCAL ivfflat.probes = 100`, which makes the index scan
exact; catalogs are small, so it stays cheap, and it works on any pgvector version.

## Generation → persistence pipeline (`MealPlanGenerator`)

Generation and persistence are deliberately separate:

- **`generate_entries/4`** — a person's own plan: delegates to
  `UserMealPlanAgent.run/4` and returns normalized entries or the agent's error.
- **`persist_entries_to_calendar/5`** — materializes entries (from **either**
  agent) onto calendar dates (`day_index` → `start_date + n`), creating
  `UserMeal`s in the chosen mode (`:fill_gaps` / `:replace_week`), optionally
  leaving days before `:from` untouched. Recipe entries become
  `recipe_user_meals` (with `consume_portions` = the entry's `servings`, 1 when
  absent, so the calendar's `consume_portions / servings` scaling shows what the
  plan actually has the person eat; `cooking_portions` is raised to at least that); ingredient entries
  become `ingredient_user_meals` with resolved unit FKs.
- **`existing_meal_count/3`** — what a page checks to decide whether to ask for a mode.
- **`generate_plan/5`** — `generate_entries` with its report
  (`%{entries, calorie_warnings, calorie_band}`), used by `MealPlanWorker`.
- **`run/5`** — `generate_entries` then `persist_entries_to_calendar`.

## Blueprints as briefs

A `MealBlueprints.Blueprint` (a reusable, possibly condition-linked template) is
flattened to a free-text brief via `blueprint_preferences/1` — name, description,
condition, a **macro-balance target** (distilled from the per-meal
protein/carbs/fats split, omitted for a neutral 30/40/30 split), and
preferred/avoid nutrients + compounds + foods — and fed to the agent as
`preferences`. The agent reads free text, not the structured tree. The blueprint's
`avoid_foods` additionally drives the hard avoid-foods enforcement above.

> **Macro split is a *soft* target.** It reaches the planner only as this brief
> line; nothing re-checks the generated plan's actual macro ratios against it at
> generation time (the eval's `calorie_fit` checks energy, not the P/C/F split).
> So a keto brief *asks* for ~75% fat but isn't *guaranteed* it.

## Dependencies

- **Recipe search** (`Mehungry.Search.RecipeVectorSearch`): pgvector cosine
  similarity over OpenAI `text-embedding-3-small` recipe embeddings, with a
  **full-text fallback** when embeddings are unavailable. This is what makes
  `search_catalog` return relevant recipes for a natural-language query.
- **Nutrition** (`Food.NutrientCalculation` → `recipes.nutrients`, denormalized
  `ingredient_user_meals.nutrients`, `NutrientUtils.summarize_meals_nutrients/1` →
  `macro_summary/1`): the calendar's per-day macro totals a plan produces.
- **History** (`Mehungry.History`): recent meals in, materialized meals out.

## Feature code map

| Module | Role |
|---|---|
| `apps/mehungry/lib/mehungry/ai/agents/meal_plan_core.ex` | Shared guards, guarded search tools, provenance + validation, normalization, error messages |
| `apps/mehungry/lib/mehungry/ai/agents/user_meal_plan_agent.ex` | Own-plan agent: prompt + `get_recent_meals` |
| `apps/mehungry/lib/mehungry/ai/agents/nutritionist_meal_plan_agent.ex` | Client-draft agent: prompt + client-context tools |
| `apps/mehungry/lib/mehungry/ai/meal_plan_generator.ex` | generate / persist with existing-meals modes |
| `apps/mehungry/lib/mehungry/meal_plan_jobs.ex` | Own-plan tracking rows (`api_meal_plan_jobs`) |
| `apps/mehungry_web/lib/mehungry_web/api/meal_plan_worker.ex` | Own-plan Oban worker (web calendar, blueprint plans, mobile) |
| `apps/mehungry/lib/mehungry/oban_workers/nutritionist_agent_worker.ex` | Client-draft Oban worker + `start/1` front door |
| `apps/mehungry/lib/mehungry/professionals/client_meal_context.ex` | The resolved client brief + guard inputs |
| `apps/mehungry/lib/mehungry/meal_blueprints.ex` | `blueprint_preferences/1`, `store_plan_meals/2` (one row per recipe of a composite meal) |
| `apps/mehungry/lib/mehungry/ai/agents/meal_plan_core/rules.ex` | `MealPlanCore.Rules` — the composition rules (`errors/2`), pure |
| `apps/mehungry_web/lib/mehungry_web/components/meal_plan_mode_prompt.ex` | The shared fill-gaps / replace-week prompt |
| `apps/mehungry_web/.../calendar_live/index.ex` | Calendar trigger + personal avoid-list flagging |
| `apps/mehungry_web/.../meal_blueprint_live/index.ex` | Blueprint-plan trigger |
| `apps/mehungry_web/.../nutritionist_live/{client_detail,client_calendar}.ex` | The two nutritionist triggers |

---

# Part 2 — Evaluation

How we test whether the planner produces **good** plans, not just structurally
valid ones. The product question: *given a user's brief, does the generated 7-day
plan actually meet it* — hit the slots, vary the recipes, respect avoid-foods, and
land near the calorie target?

## Why this exists

The pre-existing tests (`apps/mehungry/test/mehungry/ai/agents/plan_provenance_test.exs`)
only exercise the **deterministic plumbing** — provenance, slot/date validity,
avoid-foods *filtering*, quantities. Every one of them bypasses the LLM. Nothing
measured whether the resulting plan was *good*. This harness closes that gap.

## Design — three layers, cheapest first

| Layer | What | Status |
|---|---|---|
| **1 — Deterministic scorer** | Objective, LLM-free checks over the agent's output | **Built** |
| 2 — LLM-as-judge | Soft/culinary qualities (coherence, "does breakfast read as breakfast", variety *feel*) | Not built yet |
| 3 — Scenario matrix | A golden set of briefs × N runs → aggregate pass rates | Partially (two scenarios) |

Layer 1 is the backbone: reproducible, free, regression-safe. Layers 2–3 build on it.

### Test at the cheapest level that answers the question

Whether a given **diet pattern** (`MealBlueprints.DietPatterns`, 21 of them) is
honored is decided by *deterministic* mechanisms — the avoid-foods filter
(`MealPlanCore.reject_avoided/3`) and the brief (`blueprint_preferences/1`) — not
by the LLM. So we **do not** run the agent 21× to re-check a filter:

- **Mechanism tests** (`diet_patterns_mechanism_test.exs`) — all 21 diets, **$0**,
  in CI: assert that each diet's avoid filter removes every avoid term from the
  catalog, that the brief carries the diet's avoid foods, and that a plan is still
  constructible. The per-diet survivor report surfaces catalog coverage.
- **Agent eval** — the LLM runs **once per full-feature evaluation** on a
  representative diet (the Low-FODMAP scenario below), to prove the agent actually
  *uses* the filtered candidates and submits a valid plan.

This separates the two **enforcement layers**: avoid-foods is literal substring
matching — the *specific-food* layer (onion, garlic, honey). It deliberately does
not catch category terms (Vegan's `"meat"` ≠ `"chicken"`). That's the job of the
*category* layer — `Food.recipe_ids_with_diet_tag/2` + `Categories.diet_category_ids/1`,
the same deterministic taxonomy `DietClassifier` and the profile `diet_mode` use —
which the agent's `search_catalog`/`search_ingredients` now apply (see
`meal_plan_diet_filter_test.exs`). Category filtering, **not embeddings**:
embeddings are right for ranking but too fuzzy/unauditable for a hard exclusion.
The mechanism test pins the division of labour so neither layer is expected to do
the other's job.

## Where the eval code lives

| File | Role |
|---|---|
| `apps/mehungry/test/support/eval/meal_plan_scorer.ex` | **`MealPlanScorer`** — pure scorecard over normalized plan entries |
| `apps/mehungry/test/support/eval/meal_plan_catalog.ex` | **`MealPlanCatalog`** — seeds a representative fixture catalog + blueprints (with nutrition + embeddings) |
| `apps/mehungry/test/support/eval/embedding_client_stub.ex` | **`EmbeddingClientStub`** — deterministic offline embedding (test `:embedding_client` seam) |
| `apps/mehungry/test/support/eval/token_meter.ex` | **`TokenMeter`** — tallies Anthropic token usage per run via telemetry |
| `apps/mehungry/test/mehungry/ai/eval/meal_plan_scorer_test.exs` | Deterministic unit tests pinning the scorer's own behavior |
| `apps/mehungry/test/mehungry/ai/eval/diet_patterns_mechanism_test.exs` | Deterministic, **token-free** coverage of all 21 diet patterns' filter + brief |
| `apps/mehungry/test/mehungry/ai/agents/meal_plan_diet_filter_test.exs` | Deterministic coverage of the agent's category diet filter (vegan excludes beef) |
| `apps/mehungry/test/mehungry/ai/eval/meal_plan_quality_eval_test.exs` | **Live eval** — runs the real agent, scores it (`@moduletag :ai_eval`) |

All live under `test/` (compiled only in `:test`), so none of this ships in the release.

## The scorer (`MealPlanScorer.score/2`)

Takes the normalized entries `UserMealPlanAgent.run/4` returns
(`MealPlanCore.normalize_entry/2`) plus a `context` map, and returns a scorecard:

```elixir
%{
  checks: [%{key:, status: :pass | :warn | :fail | :skip, score: 0.0..1.0, detail:}],
  score:  0.0..1.0,   # mean of non-skipped check scores
  passed?: boolean,   # score >= 0.8 AND no :fail check
  summary: "..."
}
```

### Checks

| Check | Rule | On violation |
|---|---|---|
| `completeness` | 35 entries submitted (7 days × 5 slots) | `:fail` if none, `:warn` if partial |
| `all_slots_filled` | every (day, meal_type) filled exactly once | `:warn` + missing/dupe counts |
| `variety` | no recipe used more than **2×**/week (the agent's own rule) | `:warn`, score drops per excess placement |
| `snacks_are_ingredients` | snack slots are a whole-food ingredient, not a recipe | `:warn` |
| `avoid_foods` | **hard rule** — no entry's resolved food name contains an avoid term | `:fail` (fails the whole card) |
| `preferred_foods` | every preferred food appears somewhere | `:warn` |
| `calorie_fit` | each day's energy within **±20%** of the target | `:warn`; `:skip` only if no target/data |
| `slot_roles` | **hard rule** — every recipe's meal roles fit its slot (no meze/side as a whole lunch or dinner); needs `:recipe_roles` | `:fail` (fails the whole card) |

`avoid_foods` is end-to-end (resolves recipe/ingredient *names*), so it catches
leaks the filter-level unit test can't — e.g. a compound dish name like "Slow
Roasted **Garlic** Chicken".

### Context keys (all optional)

- `:avoid_terms` / `:preferred_terms` — downcased substrings
- `:recipe_names` / `:ingredient_names` — `%{id => name}` for name checks
- `:recipe_roles` — `%{recipe_id => [meal_role]}`; enables the `slot_roles` check
- `:daily_calorie_target` — number; enables calorie-fit
- `:day_macros` — `%{day_index => %{energy_kcal: n, …}}`, produced by the caller
  via the app's own `NutrientUtils.summarize_meals_nutrients/1` → `macro_summary/1`

> **Parity, not reimplementation.** The scorer never computes macros itself — the
> caller hands it `:day_macros` built from the same function the calendar uses, so
> the eval can't drift from the product. (See the REST↔LiveView parity principle
> in `CLAUDE.md`.)

## The fixture catalog (`MealPlanCatalog.seed/1`)

Seeds one owner user, 17 slot/cuisine-tagged recipes, each with **meal roles**
(including a meze bait, "Smoky Eggplant Meze Dip Dinner", that must never land
as a dinner; the context carries `recipe_roles` for the scorer), and a deliberate "Garlic"
dish as avoid-foods bait), 10 whole-food snack ingredients, and two blueprints:

- `blueprint_plain` — "Balanced Week", no avoid list
- `blueprint_low_fodmap` — "Low-FODMAP (IBS)", `avoid_foods: ["onion", "garlic"]`

Returns a `context` ready for both the agent and the scorer (`recipe_names`,
`ingredient_names`, `user_id`, `start_date`, `daily_calorie_target`, both blueprints).

### Realism notes (important)

1. **Nutrition is wired.** Each recipe carries one nutrient-dense base ingredient
   at 100 g with slot-appropriate per-100g macros (`servings: 1`, so a meal
   contributes the full recipe), and each snack ingredient carries its own per-100g
   macros — populating `recipe.nutrients` (computed synchronously, since
   `create_recipe` only *enqueues* the real worker) and the denormalized
   `ingredient_user_meals.nutrients`. The eval then aggregates per-day macros
   through the app's own calendar path (`persist_entries_to_calendar` →
   `list_calendar_user_meals` → `format_user_meals` → `summarize_meals_nutrients`
   → `macro_summary`), so `calorie_fit` scores against real numbers. Note the fat
   node only materializes when a fat **subcategory** exists, so each profile
   includes a `Saturated Fat` slice; the macro names must match what the hierarchy
   builder + `macro_bucket` key on (`Total Fat`, not `Total lipid (fat)`).
2. **Vector search via a stubbed embedding client.** Production meal-planning
   uses pgvector search over OpenAI embeddings; the test env has no OpenAI key.
   Rather than let `search_catalog` silently degrade to strict full-text search
   (`plainto_tsquery` ANDs every term, and `vegetarian`→`no-meat` normalization
   drops matches — so the agent's descriptive queries returned ~0 recipes and it
   built all-ingredient plans), the harness runs the **real vector path**
   deterministically: a config seam (`:embedding_client`, set to
   `Mehungry.AI.EmbeddingClientStub` in `config/test.exs`) supplies an offline
   bag-of-words hashing embedding, and `MealPlanCatalog.seed/1` seeds each
   recipe's `embedding` column from the same function. Cosine similarity then
   ranks recipes by lexical overlap with the query (a "hearty mediterranean
   dinner" search returns the Mediterranean dinner first). If a future run shows
   empty recipe coverage, suspect this seam first.

## How to run

The live eval is tagged `@moduletag :ai_eval` and **excluded by default** (it calls
the Anthropic API — costs tokens, needs `ANTHROPIC_API_KEY`). The exclusion is set
in `apps/mehungry/test/test_helper.exs`.

```bash
# Deterministic scorer tests — free, run in normal CI:
mix test apps/mehungry/test/mehungry/ai/eval/meal_plan_scorer_test.exs

# Live quality eval — needs ANTHROPIC_API_KEY, spends tokens:
mix test --only ai_eval

# Multiple runs per scenario → pass rate (the LLM is nondeterministic):
EVAL_RUNS=5 mix test --only ai_eval
```

Each live run logs a formatted scorecard plus **catalog coverage** (distinct
recipes/ingredients used out of what was seeded).

> **Coverage is the key diagnostic.** A bad plan has two very different causes that
> look identical to a human tester: (a) the agent chose poorly → fix the prompt/
> model, or (b) the catalog was too thin → grow the catalog. The coverage line
> separates them. Always read it alongside the score.

## Token cost

`UserMealPlanAgent` runs the tool loop on **Haiku 4.5** (`claude-haiku-4-5-20251001`),
priced at **$1.00 / MTok input, $5.00 / MTok output**. The live eval tallies its own
usage via `TokenMeter` (a telemetry listener on `[:mehungry, :ai, :client, :request,
:stop]`) and logs a per-scenario report on test exit.

**Measured run (2026-10-23, `EVAL_RUNS=1`, fixture catalog, vector search working):**

| Scenario | API calls | Input tok | Output tok | Cost |
|---|---|---|---|---|
| balanced-week | 5 | 25,058 | 2,735 | ~$0.039 |
| low-FODMAP | 5 | 28,817 | 2,820 | ~$0.043 |

So a single 7-day plan costs **~$0.04**, and the full two-scenario run is **~$0.08**.
Multiply by `EVAL_RUNS`. Notes:

- Input dominates because it's an agentic loop — each `submit_plan` retry resends the
  whole growing conversation. Fewer retries (a better-steered agent) directly lowers cost;
  the `completeness`/iteration signals track this. (An earlier run where recipe search
  returned nothing cost ~2× as much — the agent made 9–10 calls flailing on empty searches.
  Making the catalog searchable both fixed quality *and* halved cost.)
- These are raw `input_tokens`/`output_tokens` from the Anthropic `usage` block; prompt-cache
  reads aren't separately surfaced, so real cost may be lower if the prefix caches.
- **No OpenAI/embedding cost** on this run — `search_catalog`'s embedding client is stubbed
  offline in test (see the catalog caveats). A real-data run that embeds against OpenAI would
  add embedding spend. Nutrition adds **no** API cost — it's all DB-side aggregation.

## Current scenarios & thresholds

| Scenario | Asserts |
|---|---|
| balanced week | completeness never `:fail`; avoid-foods never `:fail`; **≥60%** of runs pass overall |
| low-FODMAP | avoid-foods **never** `:fail` on any run (a single onion/garlic leak = failure) |

Thresholds are intentionally lenient for a thin fixture catalog; tighten them when
running against richer data.

## Measured so far (`EVAL_RUNS=1`, n=1 per scenario)

Every executed check passed. Structural + rule adherence (completeness, all-slots,
variety, snacks-are-ingredients) was 100%, the Low-FODMAP avoid-list held with zero
leaks, and **`calorie_fit` was 7/7 days within ±20% of 2000 kcal on both scenarios**
(day averages ~1940–1970 kcal). This is an existence proof, not a rate — run
`EVAL_RUNS=20` for a defensible pass-rate/accuracy figure. Nutritional accuracy and
rule adherence are measured; **culinary/semantic quality is not** (that's the Layer-2
judge, not yet built).

## Extending it

- **New scenario:** add a blueprint to `MealPlanCatalog` and a test clause that
  calls `run_scenario/5` + asserts. Reuse `MealBlueprints.blueprint_preferences/1`
  so the brief is built exactly as production builds it.
- **Calorie-fit is on** (`run_scenario/5` computes `:day_macros` per run from the
  calendar aggregation and the catalog supplies `:daily_calorie_target`). To make
  it stricter or more realistic, vary targets per scenario (e.g. a cutting vs
  maintenance brief) or point the harness at a nutrition-rich prod snapshot.
- **Layer 2 (LLM judge):** add a rubric'd judge behind a config seam (mirror the
  `:compound_plausibility_judge` pattern) so it stays mockable and off by default.

## Related

- [`ai_agents.md`](ai_agents.md) — `UserMealPlanAgent` internals in the broader agent context
- `CLAUDE.md` → Oban queues, subscription quotas, REST↔LiveView parity

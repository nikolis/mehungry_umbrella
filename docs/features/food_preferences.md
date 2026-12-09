# Food preferences, allergens, fasting & kitchen

Status: built 2026-12-05 on branch `food-preferences` (UI drafts approved by the
owner first: https://claude.ai/artifact/6gXxQ5ikj2f86EA3KjGUMk).

## Why

So the AI meal planner plans food a person actually eats and can safely eat, and
so a nutritionist the person connects with starts the first session knowing it.
This serves the product foundation directly: the diet-watcher tells us once, and
both the self-planning tools and their nutritionist use it.

## What was decided (and why)

The owner first proposed "pick the recipes you like for each meal role". A
product-designer and a clinical-nutritionist review both turned that down:

- a liked recipe does not say what was liked (the aubergine? the béchamel?);
- the recipe catalog is uneven and English-heavy for a Greek audience — a poor
  first impression;
- nutritionists take a likes/dislikes history **by food**, and build plans by
  food group.

So people mark **foods, grouped by food group**, and recipes they like are learnt
later from behaviour (saved recipes already rank second in the planner's search).
**Safety is kept apart from taste**: allergens and intolerances are hard rules on
their own screen, never a "dislike".

## What the person sees

**Onboarding** (`MehungryWeb.Onboarding.FormComponent`):

1. Diet + language (the old "I am lactose intolerant" toggle moved to step 3).
2. Calorie target + country + **Your kitchen**: time to cook a meal (≤ 20 min /
   ≤ 45 min / no limit), food budget (tight / normal / flexible), who cooks (me /
   partner / family member / I rarely cook).
3. **Anything you must avoid?** — the 14 EU allergens (Reg. 1169/2011 Annex II),
   intolerances (lactose, gluten/coeliac, fructose, histamine, other + note) and
   **Orthodox fasting** (no / Wednesdays & Fridays / fasting periods / both), with a
   "None of these apply to me" shortcut. The screen says this is health
   information shared only with a nutritionist they consent to.
4. **Foods you enjoy** (optional, "Skip for now") — about 50 Greek staples as emoji
   chips in eight collapsible groups (proteins, starches, vegetables, fruit, dairy,
   fats & spreads, sweets & snacks, drinks). Tapping cycles fine → ♥ love → ?
   willing to try → ✕ never.
5. Admin-authored extra questions (only when any exist).

Finishing onboarding now closes the modal in place (it used to `push_patch` to
`/`, a controller route, which crashed and remounted the page).

**Lactose and the diet rules stay in one piece.** Lactose is both the older
`lactose_intolerant` switch (profile edit form, older app builds) and the
`"lactose"` intolerance here; each keeps the other in step
(`UserProfile` changesets). Whenever diet or lactose changes — wizard, profile
form, food-preferences screens or `PUT /api/v1/me/preferences` — the food-category
rules (feed filter, recipe grading) are rebuilt by the one shared
`Accounts.diet_category_rules/3` (the API used to skip this).

**Profile** — `/profile?tab=food_preferences` ("Food preferences" link in the
profile hero): the same three screens with one Save
(`MehungryWeb.FoodPreferencesLive.EditComponent`).

**Nudge, never forced** — while the person has not marked any food
(`Accounts.food_preferences_complete?/1`), a dismissible "Make your plans fit you
better · Add my preferences · Not now" card shows:

- above the calendar's AI planner (`/calendar`);
- on the client's nutritionist hub (`/my-nutritionist`) once connected;
- in the mobile app, driven by `food_preferences_complete` on `GET /api/v1/me`.

(Meal blueprints are a nutritionist tool, so they get no nudge.)

## What the nutritionist sees

A **Food & safety** card on the client file's Overview tab
(`/nutritionist/clients/:id`, `FoodPreferencesComponents.summary_card/1`):

- **the allergies the nutritionist records** (5-B), always, at the top: EU-14
  allergens and intolerances ticked on the file, an "other allergies" note,
  allergens found in the intake's free text, and entries that name no known
  allergen ("Checked by dish and ingredient name only": the food words of such
  an entry are screened by name). They are the nutritionist's own record,
  so AI drafts keep them out **with or without the client's consent**, checking
  every ingredient of a recipe;
- the client's own answers **only after they grant health-data consent**
  (`ClinicalConsent`); before that the card offers **Request consent** (an in-app
  + push `consent_requested` notification and an email that opens the client's
  nutritionist page, where the consent card is);
- "Must avoid" in red first (allergens, intolerances), then fasting;
- one line per food group (♥ / ✕ / ?), and the kitchen line;
- a **conflict flag** when a loved food matches a food one of the client's linked
  conditions says to avoid (e.g. "Feta — conflicts with Hypertension");
- **the nutritionist's own notes**: a "limit" on one of the client's foods, or a
  free-text note. They are the nutritionist's, kept on their file
  (`client_food_preference_notes`), and usable without consent (a limit needs a
  food from the client's answers, so before consent only free-text notes); the
  client's answers are never edited;
- empty state: "hasn't filled in…" with **Remind client** (an in-app + push
  `food_preferences_requested` notification, no email).

## What the AI planner does with it

Both meal-plan agents (`MealPlanCore.Preferences`):

| Answer | Effect |
|---|---|
| Allergens, lactose, gluten/coeliac | **Hard rule**: their words (EN + EL, accent-free too) drop any recipe/ingredient whose name — or any of whose ingredients' names — contains them (`Food.Allergens`) |
| Fructose, histamine, other | Told to the model ("keep modest"), not filtered |
| ✕ never | **Hard rule**: the food's match terms drop matches at word starts |
| Orthodox fasting | Fasting dates in the plan are listed; searches for them return only `#vegan` dishes; `submit_plan` rejects meat, fish, dairy or eggs on those dates (`Food.OrthodoxFasting`) |
| Time to cook | Caps Lunch / Dinner dish time: ≤ 20 or ≤ 45 min |
| ♥ love | Prompt: use often, never the same dish twice in 3 days |
| ? willing to try | Prompt: introduce at most 1–2 a week |
| Budget, who cooks | Prompt |
| Nutritionist "limit" | Prompt: "LIMIT (nutritionist): feta — …"; removes the food from the loves |

Likes never bring back a food a rule removed. A nutritionist's draft uses the
client's answers only with consent; the allergies the nutritionist records on the
file always apply. The draft review flags any drafted dish that holds one of the
client's allergens and asks for "Approve anyway"; the printed plan lists them.

Known limits: the planner matches names, not every hidden ingredient, so a plan
must still be checked; "egg" also drops "eggplant" (strict on purpose); fasting
uses the vegan tag, so shellfish dishes are not offered on fasting days even though
the fast allows them.

## Admin

`/professional/preference-foods` (`ProfessionalLive.PreferenceFoods`): one tab per
food group; add, edit (English, Greek, emoji, ingredient id, match terms), reorder
and switch foods on/off; shows how many people marked each food ♥ / ? / ✕.
Switching a food off hides it from new choices; existing "never"s still protect.

## Data & code

- Tables: `preference_foods` (seeded with 51 foods), `user_food_preferences`,
  `client_food_preference_notes`; new `user_profiles` columns `allergens`,
  `intolerances`, `intolerance_note`, `fasting`, `cooking_time`, `budget`,
  `who_cooks`, `food_preferences_updated_at` (migrations `20261205170000`,
  `20261205170100`). Entity card: `docs/implementation/entities/user.md`.
- Core: `Accounts.FoodPreferences` (`summary/1` is the one read shape),
  `Food.PreferenceFoods`, `Food.Allergens`, `Food.OrthodoxFasting`,
  `Professionals.ClientFoodNotes`, `MealPlanCore.Preferences`,
  `Professionals.ClientMealContext` (consent-gated), `Professionals.ClientAllergies`
  (the nutritionist's recorded allergies, not consent-gated).
- Web: `MehungryWeb.FoodPreferencesForm` (shared editing state),
  `MehungryWeb.FoodPreferencesComponents`, the wizard, the profile panel, the
  client card, the admin page.
- API: `GET /api/v1/preferences/options`, `GET/PUT /api/v1/me/preferences`,
  `GET /api/v1/me` (`food_preferences_complete`) — mobile spec §3, §7.

## Later

- Suggest likes from behaviour ("you saved 4 lentil recipes — add lentils?"),
  never auto-adding a "never".
- A short "dishes you often make" step from curated Greek staples.
- A ranking boost for loved foods (prompt-only for now, measure first).
- Show the nutritionist what changed between visits.
- Fasting rules per day (oil/wine days, feast days with fish).

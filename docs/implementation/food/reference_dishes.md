# Greek dish catalogue (reference dishes)

Worklist **6-B**. Production had 47 public recipes and only 8 that could be a main dish, almost none
of them Greek. So an AI draft for a Greek client offered Anytime Pizza, and a low-FODMAP client had no
main dish at all. This adds everyday Greek dishes to the public catalogue. Every one of them is tied to
a real recipe a Greek cook would look up, so each can be checked.

## The list

`apps/mehungry/priv/reference_dishes/greek.json` holds 77 dishes. Each has a `key` (the reference
page's slug), a `group`, a Greek `name`, and the reference `url`.

| Group | Count | What it is |
|---|---|---|
| `everyday` | 47 | Legumes, λαδερά, fish, meat, pies, salads and soups, reproduced as the reference makes them |
| `low_fodmap` | 25 | Dishes that are low-FODMAP already or close to it, made with the usual swaps |
| `sweet_potato` | 5 | Sweet-potato dishes: a roasted side, sea bass, chicken, a soup and a λαδερό |

**Sources:**
- References come from **argiro.gr** and **gastronomos.gr**.
- akispetretzikis.com was also asked for, but it blocks automated reading (Cloudflare challenge), so
  none of its pages can be checked by the app.
- Every page used carries a schema.org `Recipe` with a structured ingredient list. Dishes are chosen
  from the sites' own sitemaps.
- A dish with no reference is not on the list.

The list is read at compile time (`@external_resource`). Editing it means a deploy.

## Making a recipe

Clicking "Generate" on `/professional/reference-dishes` runs one `ObanWorkers.ReferenceDishWorker`
job (`:ai_agents` queue, one attempt) per dish. The job:

1. **Reads the reference page** with `AI.RecipeUrlImport.fetch_and_extract/1`. A page without a
   structured recipe fails the dish.
2. **Writes our recipe** with `RecipeAgent` in **import mode**, the same path as the "Import from URL"
   button. Import mode:
   - keeps the reference's ingredients and amounts, each matched to our ingredient database, so
     nutrition is computed from USDA data, not taken from the AI;
   - rewrites every step in its own words;
   - writes a new title and description.

   The reference text is therefore never copied.
3. **Applies the group's adaptation**, if any (`ReferenceDishes.adaptation/1`):
   - Only `low_fodmap` has one, passed as `source.adaptation`. `RecipeAgent` prints it as the one
     allowed departure from "reproduce exactly".
   - The swaps:
     - leave out onion, garlic, leek, shallot and celery stalk;
     - use chives instead of spring onion;
     - use maple syrup instead of honey;
     - use rice flour or gluten-free versions instead of wheat flour or breadcrumbs;
     - use lactose-free versions instead of milk, cream and yogurt; hard cheeses stay;
     - leave out legumes, mushrooms, cauliflower, apple, pear and dried fruit.
   - The description says what was changed.
4. **Checks the low-FODMAP result** (`check_issues/3`):
   - It looks for ingredients `Professionals.DietaryPhase` excludes for `low_fodmap`, and for a title
     the planner's title rules would drop.
   - When something is found, the run is retried with those foods named, up to 3 runs.
   - Anything still there is stored on the row and shown as a warning in the review.
5. **Saves the recipe through `Food.create_recipe/1`:**
   - `private: true`, owned by the bot account chosen on the page;
   - `source: "reference_dish"`, so the recipe filter skips it and it can be managed as a batch;
   - `original_url` set to the reference, shown as the recipe's "Source" link;
   - `cousine: "Greek"`.

   The usual after-save work then runs: nutrients, meal roles, Greek translation, embedding, and the
   cover image.

## Tracking and review

`reference_dish_recipes` (migration `20261210130000`) has one row per dish, unique on `dish_key`:

| Column | Holds |
|---|---|
| `status` | `generating → pending_review → approved / rejected`, or `failed` |
| `recipe_id` | Our recipe |
| `source_title`, `source_ingredients` | The reference's title and ingredient list, for the side-by-side review |
| `check_issues` | What the low-FODMAP check still found |
| `error` | Why a run failed |
| `reviewed_by_id`, `reviewed_at` | Who reviewed it, and when |

The admin page (`ProfessionalLive.ReferenceDishes`, linked as **Greek dishes** in the admin menu) works
like this:
- It lists the dishes by group, each with a link to its reference.
- **Generate** works per dish, or **Generate all not started or failed** for every remaining dish. The
  button confirms first, because each dish is a paid AI run.
- **Review** shows the reference's ingredient lines beside ours, with servings, kcal and P/C/F per
  serving, our steps, and any check warnings.
- **Approve** makes the recipe public. That is what puts it in every meal picker and the AI planner.
- **Reject** or **Unpublish** makes it private again.
- **Regenerate** replaces a recipe that hasn't been approved; the old one is deleted. An approved dish
  must be unpublished first.
- Rows update live over PubSub (`ReferenceDishes.topic/0`).

### Ingredient warnings

The 2026-12-11 check of production found that the import, while it never invented an
ingredient (no `ai_estimate` rows), often picked the **wrong** real food or the wrong amount:
salt cod saved as a fast-food chicken sandwich, κριθαράκι as barley, 10 tablespoons of rice as
1,950 g, dry beans as cooked beans, and 31 lines with no unit (counted as grams, so "2 onions"
= 2 g). `Food.ReferenceDishWarnings` turns this into warnings, shown as a red
"⚠ N ingredient warnings" badge on the dish row and next to each line in **Review** and in the
editor. **Approve** asks for confirmation while warnings remain.

- **Rules**, checked on every recipe:
  - a line with neither a unit nor a portion;
  - a prepared dish or another product (sandwich, fast food, creamed, pickled, giblets, julep…);
  - a cooked food ("cooked", "from dried", "boiled", "stewed") when no reference line is cooked
    (βρασμ…, μαγειρεμ…);
  - kcal per serving outside 80–1200.
- **The hand check** (`priv/reference_dishes/ingredient_audit.json`, read at compile time):
  notes per dish and ingredient name, and for an amount also the audited grams. A note shows
  while its line is unchanged, so it goes away once the ingredient is replaced or the amount
  is changed.

### Editing a dish

**Edit ingredients** (on the row and in Review) opens `/professional/reference-dishes/:key/edit`
(`ProfessionalLive.ReferenceDishEdit`). It is laid out like the import reviews (UniTools,
Gutenberg, MyPlate):
- left, our recipe in the shared `RecipeFormComponent` (ingredient search, unit or portion,
  amount, steps);
- right, the reference's title, link and ingredient lines, and the saved recipe's lines with
  their warnings and kcal per serving.

**Save** updates the recipe in place with `Food.update_recipe/2`. The owner (the bot account),
visibility, `source` and reference link are kept, since the form doesn't submit them. Nutrition
is recalculated in the background, so the kcal check catches up a few seconds after a save.

## Search in two languages

The meal dialog's recipe picker had two problems:
- `SelectComponent.normalize/1` kept only `a-z0-9`. A Greek query became empty, and an empty query
  lists the first recipes unfiltered: the "φακές → Anytime Pizza" bug.
- Recipes were searched by their English title only.

Now:
- `normalize/1` keeps letters of any script, drops accents and folds ς into σ.
- `CalendarLive.Components.recipe_picker/3` shows each recipe's title in the workspace language.
- Each option carries its other titles as `meta.also`, and `SelectComponent.search_items/3` matches
  those too. "φακές" finds "Lentil soup", and "lentil" finds "Φακές σούπα".
- A query that matches nothing says "No matches".

## Getting the ingredients right (found in a local trial with the real AI)

The first trial run turned "φύλλα δάφνης" (bay leaves) into **black tea**, "ρίγανη" into **dried longans**,
"πιπέρι" into a **green bell pepper**, and "2 onions" into **2 g** of onion. Two fixes:

- **Ingredient search** (`Food.IngredientSearch`, used by every AI recipe and importer):
  - USDA files herbs, spices and cheeses under a category word ("Spices, oregano, dried", "Cheese, feta").
    The relevance filter compared what was typed with a name's **first word** only, so the real spice was
    filtered out: "oregano" found nothing and "feta" found feijoa.
  - `head_words/1` now also uses the word after a category word, ranking uses the best-matching typed
    word, and "dried" no longer marks a spice as a processed form.
- **Import instructions** (`RecipeAgent` import mode):
  - Search in English, and accept only a candidate that is the same food; otherwise add the ingredient.
  - A short Greek glossary of words and measures (κ.σ., κ.γ., φλ., σκελ., λίγο…), and which USDA
    cheese to search for γραβιέρα, κεφαλοτύρι and μυζήθρα.
  - A counted item is never entered as grams.
  - Import runs get 20 agent steps instead of 14, since a 16-line λαδερό ran out of steps.

After the fixes the trial lentil recipe matched the reference line by line. The low-FODMAP fried
zucchini swapped wheat flour for rice flour and changed nothing else.

## Related

- Exchange lists: the starter list gained whole-grain bread, κεφίρ and γραβιέρα, plus legumes as a
  lean-protein exchange. See `docs/features/professionals/exchange_lists.md`.
- The low-FODMAP phase rules: `Professionals.DietaryPhase` and `docs/implementation/ai/meal_plan.md`.

# Mehungry Mobile API Specification (REST + Channels)

Status: **proposed** — this document specifies the REST and Phoenix Channels API
to be **implemented in the current umbrella** (`apps/mehungry_web`) so that a
separate React Native client (see `docs/react_native_app_prompt.md`) can drive
the full consumer experience.

The web app today is server-rendered LiveView with session-cookie auth. Nothing
here replaces that — this is an **additive** JSON/WebSocket surface that reuses
the existing domain contexts (`Food`, `Accounts`, `Posts`, `History`,
`Inventory`, `Health`, `Survey`, `Subscriptions`, `Professionals`). Controllers
and channels should be thin: **delegate to the context modules**, never
re-implement business logic.

---

## 1. Conventions

- **Base URL**: `https://<host>/api/v1`
- **Format**: JSON only. Request and response bodies are `application/json`;
  `Accept: application/json`.
- **Auth**: `Authorization: Bearer <token>` (see §3). Endpoints marked
  🔓 are public (work with or without a token); 🔒 require a valid token.
- **IDs**: integer primary keys, serialized as JSON numbers, matching the
  current Ecto schemas.
- **Timestamps**: ISO-8601 UTC strings (`2026-08-10T14:30:00Z`). Naive
  datetimes (`start_dt`, `end_dt` on meals/baskets) are serialized as
  `2026-08-10T14:30:00` (no zone) since the domain stores them naive.
- **Money / plans**: tier strings are `"free" | "m3hungry_plus" | "pro"`.
- **Language**: honor `Accept-Language` or an explicit `?lang=en|el` param;
  default from `user_profile.language_preference` when authenticated, else `en`.
  The resolved locale is installed per-request (server-side `SetLocale` plug): it
  drives content localization (nutrient/compound/ingredient names, see below)
  **and** the locale of server-rendered strings — the onboarding vocabulary
  (`preferences/options`) and every error `detail`/`fields` message come back
  translated to the resolved locale.

### 1.1 Envelope

Success (single): `{ "data": { ... } }`
Success (list): `{ "data": [ ... ], "meta": { "page": 1, "page_size": 20, "has_more": true } }`
Error: `{ "errors": { "detail": "message", "fields": { "field": ["msg"] } } }`

### 1.2 Standard status codes

`200` OK · `201` Created · `204` No Content · `400` bad request ·
`401` missing/invalid token · `403` authenticated but not allowed (e.g. quota,
private resource) · `404` not found · `422` changeset validation error
(fields map populated) · `429` rate-limited (registration, AI quota).

### 1.3 Pagination

Cursor-less page params for MVP: `?page=1&page_size=20`. The feed and browse are
infinite-scroll (the LiveViews already lazy-load "Loading more…"); `meta.has_more`
drives the client. A later cursor upgrade (`?before=<id>`) is noted per-endpoint.

---

## 2. Implementation map (where each endpoint lives)

| Area | New module (suggested) | Delegates to |
|---|---|---|
| Token auth | `Api.V1.SessionController`, `Api.Auth` plug | `Accounts.Auth`; two-step login (`/auth/two_factor`, the `two_factor_required` 401) → `Accounts.TwoFactor` (`two_factor_enabled?/1`, `verify_two_factor/2` — the same check as the web `/users/two_factor`) |
| Feed / recipes | `Api.V1.FeedController`, `RecipeController` | `Food.Recipes`, `Posts` |
| Adapt a recipe to macros | `Api.V1.RecipeAdaptController` + `RecipeAdaptJSON` | `Food.adapt_recipe/3`, `Food.save_adapted_copy/4` (`Food.MacroAdapter`) |
| Social (like/comment/follow) | `Api.V1.EngagementController`, `FollowController` | `Posts`, `Accounts.Rules`/`UserContent` |
| Search | `Api.V1.SearchController` | `Search`, `Food.IngredientQueries` |
| Foods / species | `Api.V1.SpeciesController` | `Food` (`FoundementalFoodSpecies`), `Food.EvidenceAggregation` |
| Calendar / meals | `Api.V1.MealController` | `History` |
| Basket | `Api.V1.BasketController` | `Inventory` |
| Profile / preferences | `Api.V1.ProfileController`, `PreferencesController` | `Accounts.Profiles`, `Survey` |
| Subscriptions | `Api.V1.SubscriptionController` | `Subscriptions`, `Billing` |
| Notifications (inbox §5.1) | `Api.V1.NotificationController` | `Notifications` (+ `Api.Broadcaster.dispatch/5`) |
| Invitations | `Api.V1.InvitationController` | `Professionals` |
| Feedback | `Api.V1.FeedbackController` | `Feedback` |
| My nutritionist — hub/messages/progress (§18) | `Api.V1.MyNutritionistController` | `Professionals` |
| My nutritionist — directory/profile/slots/articles (§18) | `Api.V1.NutritionistDirectoryController` | `Professionals` |
| My nutritionist — client appointments (§18) | `Api.V1.AppointmentController` | `Professionals` |
| My nutritionist — onboarding questionnaire (§18) | `Api.V1.ClientOnboardingController` | `Onboarding`, `Professionals` |
| Onboarding extra questions + sensitive consents (§7, **to build**) | `Api.V1.UserOnboardingController`, `Api.V1.SensitiveConsentController` | `Onboarding`, `Accounts` |
| Self-tracking progress journal (§19) | `Api.V1.ProgressController` | `Mehungry.Progress` |
| Moderation — report content, block users (§20) | `Api.V1.ModerationController` | `Mehungry.Moderation` |
| Post a recipe to a social network (§21) | `Api.V1.SocialShareController` | `Mehungry.Social.ShareDialog` (the web share dialog's module) |
| Research browser extension (§22 — **not** a mobile surface) | `Api.V1.ExtensionController` | `Professionals.ResearchNotes`, `Professionals.SavedPapers`, `Literature` |
| Nutritionist portal — pro persona (§14) | `Api.V1.NutritionistController` | `Professionals`, `History` |

Add a new pipeline + scope in `router.ex`:

```elixir
pipeline :api_auth do
  plug :accepts, ["json"]
  plug MehungryWeb.Api.AuthPlug        # sets conn.assigns.current_user or 401
end

scope "/api/v1", MehungryWeb.Api.V1 do
  pipe_through :api                     # public
  post "/auth/login", SessionController, :create
  post "/auth/register", SessionController, :register
  post "/auth/oauth/:provider", SessionController, :oauth   # exchange provider token
  post "/auth/two_factor", SessionController, :two_factor    # second step (D-9)
  get  "/feed", FeedController, :index                       # 🔓 works logged-out
  get  "/recipes/:id", RecipeController, :show
  get  "/search", SearchController, :index
  get  "/species", SpeciesController, :index
  get  "/species/:slug", SpeciesController, :show
  get  "/species/:slug/research", SpeciesController, :research
  get  "/species/:slug/nutrition", SpeciesController, :nutrition
end

scope "/api/v1", MehungryWeb.Api.V1 do
  pipe_through :api_auth                 # 🔒 token required
  delete "/auth/logout", SessionController, :delete
  get    "/me", ProfileController, :me
  # ... all authenticated resources below
end
```

---

## 3. Authentication

The app supports email/password and OAuth (Google, Facebook, Instagram). The
mobile client cannot use the browser cookie flow, so we mint **bearer tokens**
backed by the existing `users_tokens` table (reuse
`Accounts.Auth.generate_user_session_token/1`, exposed as an API-context token,
or a dedicated `:api` context token). Store the token in the OS keychain on the
device.

### `POST /api/v1/auth/register` 🔓
Rate-limited per IP (reuse `RegistrationThrottle` + Turnstile is web-only; for
mobile use an app-attestation/no-captcha path guarded server-side).
```json
// request
{ "email": "a@b.com", "password": "secret12", "alias": "Nikos" }
// 201
{ "data": { "token": "…", "user": { "id": 49, "email": "a@b.com" }, "requires_confirmation": true } }
```

### `POST /api/v1/auth/login` 🔓
```json
// request
{ "email": "bot1@mehungry.test", "password": "TestBot-Passw0rd" }
// 200
{ "data": { "token": "<opaque-bearer>", "user": { "id": 49, "email": "bot1@mehungry.test", "alias": "Test Bot One", "tier": "free", "onboarding_level": 0 } } }
// 401 on bad creds
```
When the account has **two-step login** on (D-9), the right password returns no token:
```json
// 401
{ "errors": {
    "detail": "Two-step login is on for this account. Enter the code from your authenticator app.",
    "code": "two_factor_required",
    "two_factor_token": "<signed, valid 10 minutes>" } }
```
`detail` is localized (`Accept-Language`). Ask for the code and send it to
`POST /api/v1/auth/two_factor`. An app that does not know this case shows `detail`.

### `POST /api/v1/auth/oauth/:provider` 🔓
`:provider` ∈ `google | facebook | apple`. The mobile client performs the
native OAuth flow and posts the provider's token; the server verifies it
(`OAuthVerifier`), upserts the user via `Accounts.OAuth`, and returns the same
envelope as login.
```json
{ "provider_token": "ya29...", "provider": "google" }
```
- `google` — `provider_token` is the Google `id_token` (verified via Google's
  tokeninfo endpoint; audience = the web client id).
- `facebook` — `provider_token` is the Graph `access_token` (verified via `/me`).
- `apple` — `provider_token` is the Sign in with Apple **identity token** (a JWT).
  Verified locally: RS256 signature against Apple's JWKS
  (`https://appleid.apple.com/auth/keys`) + `iss = https://appleid.apple.com`,
  `aud = com.mehungry.ios` (the iOS bundle id), and `exp`. The `email` claim (may
  be a private-relay alias) keys the find-or-create; no name is provided.

With two-step login on, the exchange answers the same `401 two_factor_required`
(with `two_factor_token`) as login, and mints no token.

### `POST /api/v1/auth/two_factor` 🔓
The second step of a login or OAuth exchange that answered `two_factor_required`.
`code` is the 6-digit code from the authenticator app (current or previous 30-second
step, each step usable once) or one of the account's one-time recovery codes
(`xxxxx-xxxxx`; spaces, dashes and case are ignored).
```json
// request
{ "two_factor_token": "<from the 401>", "code": "123456" }
// 200 — same envelope as login
{ "data": { "token": "<opaque-bearer>", "user": { "id": 49, "email": "…" } } }
```
| Status | `errors.code` | When |
|---|---|---|
| `401` | `invalid_two_factor_code` | wrong or already-used code — try again |
| `401` | `two_factor_expired` | token missing its signature or older than 10 minutes — log in again |
| `429` | — | more than 5 code checks for the account in 10 minutes (shared with the website) |
| `400` | — | `two_factor_token` or `code` missing |

Two-step login is turned on and off on the website (`/users/settings`), not in the app.

### `DELETE /api/v1/auth/logout` 🔒
Revokes the presented token. `204`.

### `GET /api/v1/me` 🔒
Returns the current user + profile + tier + quota snapshot (drives Profile tab
and gating UI).
```json
{ "data": {
  "id": 49, "email": "bot1@mehungry.test", "alias": "Test Bot One",
  "avatar_url": null, "intro": null,
  "language_preference": "en", "daily_calorie_target": 2000, "country": "GR",
  "effective_calorie_target": 1600, "calorie_target_source": "nutritionist",
  "onboarding_level": 3,
  "food_preferences_complete": false,
  "tier": "free",
  "quota": { "recipe_generations": {"used": 0, "limit": 0}, "meal_plans": {"used": 0, "limit": 0} },
  // meal_plans for a confirmed free-tier user is the lifetime free trial: {"used": <all-time>, "limit": 2}
  "counts": { "posted_recipes": 0, "followers": 0, "following": 0 }
} }
```

**Calorie target fields.** `daily_calorie_target` is the user's **own** editable value
(what `PUT /me/profile` writes). `effective_calorie_target` is the one to **display and
score against**: when the user's current nutritionist has prescribed a target it overrules
the user's own for as long as they work together (the own value is kept, never overwritten,
and applies again once the prescription is cleared or the link ends). `calorie_target_source`
is `"nutritionist"`, `"self"`, or `null` (no target at all) — show a "set by your
nutritionist" hint for the first. Same resolver as the web calendar
(`Professionals.effective_calorie_target/2`).

**`food_preferences_complete`** — false until the user has saved their food
preferences and marked at least one food (§7). While false, show the dismissible
"add your preferences" nudge before "Plan with AI".

**`country`** — ISO-3166 alpha-2 code of where the user lives (default `"GR"`). Used
only to pick fruit that is in season there for AI meal plans; never shown publicly.
Allowed values are the countries seasonality is enabled for (currently
`GR`, `CY`, `IT`, `ES`, `DE`); `PUT /me/profile` with any other value → `422`.
Show the picker with the explanation *"We use your country only to suggest fruit that
is in season where you live when we plan your meals. It is never shown on your public
profile."*

Password reset / email confirmation reuse existing web routes for MVP (open in a
web view): `POST /users/reset_password`, `GET/POST /users/confirm`.

---

## 4. Feed & Recipes

### `GET /api/v1/feed` 🔓
The Home tab. Recipe cards from the community (`Food.Recipes.list_feed/…` +
`Posts`), newest first, infinite scroll. Logged-in requests personalize (follow
state). Private recipes never appear, not even the caller's own.
```json
{ "data": [ {
  "id": 149,
  "title": "Sun-Roasted Eggplant & Chickpea Stew with Crumbled Feta",
  "description": "This soul-warming stew layers caramelized roasted eggplant…",
  "image_url": "https://…/recipe_images/149.jpg",
  "list_image_url": "https://…/recipe_images/149.jpg",
  "author": { "id": 33, "alias": "Nikos Galerakis", "avatar_url": "https://…", "recipe_count": 35 },
  "hashtags": ["vegetarian", "eggplant", "comfortfood"],
  "servings": 4,
  "badges": [ {"nutrient": "Iron", "level": "high", "percent_nrv": 47} ],
  "macros": {"energy_kcal": 420, "protein_g": 18, "carbs_g": 52, "fat_g": 14},
  "prep_time": {"lower": 20, "upper": 20}, "cook_time": {"lower": 40, "upper": 40},
  "likes_count": 0, "comments_count": 0,
  "liked_by_me": false, "following_author": false,
  "inserted_at": "2026-07-10T09:00:00Z"
} ],
  "meta": { "page": 1, "page_size": 10, "has_more": true } }
```
Query: `?page`, `?page_size`, future `?before=<recipe_id>` cursor.

**`badges`** — EU per-serving nutrient-claim badges (`Mehungry.Food.NutrientClaims`,
Reg. 1169/2011 & 1924/2006), computed from USDA data and persisted on the recipe;
coverage-gated server-side. Each entry: `nutrient` (canonical English name),
`level` (`"high"` ≥30% NRV, `"source"` ≥15% NRV), `percent_nrv` (share of the EU
NRV one serving supplies). Sorted strongest-first; `[]` when none, and always `[]`
for a recipe with no servings count (no per-serving figure exists). Present on the
feed card, recipe detail, and profile card payloads. Render as a neutral
label-style claim ("High in Iron"), never as health/medical advice.

**`macros`** — per-serving macro summary derived from the recipe's stored
`nutrients` map (the same figures the web home card renders via
`Mehungry.AI.RecipeInsight.macros/1`): `energy_kcal`, `protein_g`, `carbs_g`,
`fat_g`, each a number **rounded to an integer** and **per serving** (the recipe
total divided by `servings`). Always present; a recipe with no nutrition data
yields all-zero values. Present on the feed card, recipe detail, the profile
grid card (§6), and the recipe-search card (§8) — the shared `RecipeJSON.card/2`
payload — so the mobile client can render per-serving macros on typed search
results.

### `GET /api/v1/recipes/:id` 🔓
Full recipe detail (image, timing, servings, ingredients grouped, steps,
nutrients, hashtags, engagement). Mirrors the recipe modal.

**Private recipes** (`"private": true`) answer `404` unless the caller owns the
recipe, is the admin, or has the recipe on their own calendar (a meal a
nutritionist planned for them can use the nutritionist's private recipe). The
same rule (`Food.can_view_recipe?/2`, shared with the web pages) guards
`GET /recipes/:id/comments` and `POST /basket/import/recipe/:recipe_id`. Listings
(`GET /feed`, `GET /search`) never return private recipes.
```json
{ "data": {
  "id": 149, "title": "…", "description": "…", "author": { … },
  "image_url": "…", "detail_image_url": "…",
  "servings": 4, "difficulty": 1, "cousine": "Mediterranean",
  "prep_time": {"lower":20,"upper":20}, "cook_time": {"lower":40,"upper":40},
  "private": false, "original_url": null,
  "quality_status": null, "quality_reasons": [], "quality_message": null,
  "hashtags": ["vegetarian"],
  "badges": [ {"nutrient": "Iron", "level": "high", "percent_nrv": 47} ],
  "ingredients": [
    { "id": 8801, "quantity": 2.0, "ingredient_allias": "eggplant",
      "component": null,
      "measurement_unit_id": 5, "ingredient_portion_id": null,
      "measurement_unit": { "id": 5, "name": "piece", "abbreviation": null },
      "ingredient": { "id": 412, "name": "Eggplant", "species_slug": "eggplant" } }
  ],
  "steps": [ { "index": 1, "title": "Dressing", "description": "Whisk the oil…" } ],
  "nutrients": {
    "Carbohydrates": { "name": "Carbohydrates", "amount": 12.0, "measurement_unit": "g", "children_sum": 10.0,
      "children": [ { "name": "Total Sugars", "amount": 10.0, "measurement_unit": "g", "children_sum": 0.0, "children": [] } ] },
    "Energy": { "name": "Energy", "amount": 168.0, "measurement_unit": "kcal", "children_sum": 0.0, "children": [] }
  },
  "primary_nutrients_size": 8,
  "ingredient_interactions": [],
  "likes_count": 0, "comments_count": 0, "liked_by_me": false,
  "saved_by_me": false, "following_author": false,
  "share_platforms": ["facebook", "instagram", "pinterest"]
} }
```

`share_platforms` lists the social networks the viewer may post this recipe to
(§21): empty unless it is their **own, public** recipe, then the networks that
are switched on for them. Show one "Post" action per entry, none when empty.

**Ingredient units.** A recipe ingredient resolves to one of three unit kinds,
distinguished by the `measurement_unit_id` / `ingredient_portion_id` FKs:
1. a real `MeasurementUnit` — `measurement_unit_id` set, `ingredient_portion_id`
   null (e.g. `"gram"`, `"piece"`);
2. a description-only USDA `IngredientPortion` — `measurement_unit_id` null,
   `ingredient_portion_id` set (e.g. `"medium banana"`, `"tablespoon"`);
3. bare grams — both FKs null.

`measurement_unit` carries a human-readable `name` derived via
`RecipeIngredient.unit_label/1`: the unit name for (1), the portion's description
for (2), and `"g"` for (3). The `name` is a **unit label only — its quantity is
stripped** (`"1 cup"` → `"cup"`, `"1 φλιτζάνι"` → `"φλιτζάνι"`): the count lives
in the sibling `quantity` field, so clients render `{quantity} {name}` without a
doubled number. The same stripping applies to the `units[].label` options
returned by ingredient search (§7). **Nullability — clients must null-check:**
- `measurement_unit` (the object): semantically optional. The server today
  always sends one (the `unit_label/1` fallback guarantees a `name`), but do not
  rely on that — treat a missing/`null` object defensively.
- `measurement_unit.id`: **`null`** for kinds (2) and (3); non-null only for a
  real unit (kind 1). Use the top-level `measurement_unit_id` /
  `ingredient_portion_id` FKs to tell the kinds apart and to round-trip edits.
- `measurement_unit.abbreviation`: **always `null`** (no such column exists on
  `measurement_units`).

**Recipe parts (components).** A recipe may be split into named parts (e.g. a
salad with a `"Salad"` part and a `"Dressing"` part). Each ingredient carries an
optional `component` string and each step an optional `title` string — the
**same label** names a part across both lists. Both are **`null` for the common
single-part recipe** (the majority), so clients must treat them as optional:
when every ingredient's `component` and every step's `title` is `null`, render
the flat lists exactly as before. When present, group ingredients by `component`
and steps by `title` (preserving first-appearance order) under a part heading,
and **number steps per part** (1..n within each part), not continuously across
parts. These are free-text display labels — not IDs, not a shared enum.

**Localization.** When the resolved locale (§Language) is `el`, the detail is
served through the same `Food.get_recipe!/2` path the web recipe view uses, with
two **independent** overlays:
- **recipe-level** — `title`/`description`/step `description`s are overlaid from
  the recipe's `RecipeTranslation`, *only if one exists* for the locale;
- **ingredient-level** — `ingredient.name` and `measurement_unit.name` (and the
  ingredient's category name) are swapped to their Greek translations
  (`IngredientTranslation`/`MeasurementUnitTranslation`/`CategoryTranslation`).
  This is **decoupled** from the recipe-level translation: a recipe that was
  never fully translated still gets Greek ingredient names.

Both overlays are **non-dropping** — any field with no translation row falls back
to its stored English value, every ingredient is preserved, and the
`recipe_ingredient` ids/FKs are kept intact. For `en` (the default) everything is
returned as stored. (Nutrient names are localized separately — see below.)

**Nutrients.** `nutrients` is the recipe's stored nutrition map serialized
**verbatim** — a recursive tree keyed by the nutrient's **full display name**
(`"Carbohydrates"`, `"Energy"`, `"Total Fat"`, `"Vitamins"`, `"Minerals"`, …).
Each node has `name`, `amount` (float), `measurement_unit` (a unit **string**
such as `"g"`, `"gram"`, `"milligram"`, `"kcal"` — note the field is
`measurement_unit`, not `unit`, and the strings are not normalized, so a parent
and child may say `"gram"` vs `"g"`), `children_sum` (float — sum of the node's
direct children), and `children` (a list of the same node shape; `[]` at the
leaves). `primary_nutrients_size` is the count of top-level keys that are
"primary" (shown first in the nutrition panel). Clients should render the tree
and treat `measurement_unit` as a free-text label.

**Identifying a nutrient — `canonical_name`.** Every node, at every depth and in
**every** locale, also carries `canonical_name`: the nutrient's **English display
name**, captured before localization (after fatty-acid resolution, so a fatty-acid
leaf's `canonical_name` is its common name). `name` and the map keys are display
text and change with the request locale (see **Localization** below), so a client
must never match on them — to decide "is this the fat total / energy / sodium?"
(macro split, ordering, diet-target lookup) match on `canonical_name`. For `en`
it equals `name`. It is the English *display* name, not a normalized code:
spelling variants the stored data carries side by side (e.g. a `0`-amount
`"Lipids"` next to `"Total Fat"`) are still distinct nodes, so when picking a
macro total take the **largest** matching node (as `NutrientUtils.macro_totals/1`
does). Stamped by `MehungryWeb.Api.V1.JSON.Helpers.localize_nutrients/2`, the one
serializer every REST nutrient tree goes through.

Fatty-acid leaves are **resolved to canonical common names at read time** (via
`Food.Nutrition.FattyAcidMatcher`, the same resolver the web nutrition accordion
uses): storage keeps the raw USDA lipid notation (`"MUFA 16:1 c"`,
`"PUFA 20:5 n-3 (EPA)"`) but the response's `name` is the common form
(`"Palmitoleic acid (C16:1, Omega-7)"`, `"Eicosapentaenoic acid (EPA) (C20:5,
Omega-3)"`).

**Localization.** Non-fatty-acid nutrient names are **localized to the request
locale** (§Language) — both the map **keys** and each node's `name` (recursively)
— using the same vocabulary the web nutrition UI uses (`MehungryWeb.NutrientLabels`).
For `el` the tree is keyed/labelled in Greek (`"Ενέργεια"`, `"Ολικά λιπαρά"`,
`"Βιταμίνες"`, `"Βιταμίνη C"`, …); for `en` (the default) they are returned as
stored. Individual fatty-acid common names are **left in English** in every locale.
A name with no known translation falls back to its English display name. The same
localization applies to the daily-nutrition map (§9 `GET /meals/day/:date/nutrition`).
`canonical_name` is **never** localized — with `?lang=el` a node reads
`{"name":"Ολικά λιπαρά","canonical_name":"Total Fat", …}`.

### `POST /api/v1/recipes` 🔒
Create a recipe (the "+" / Create Recipe stepper). Multi-step in the UI but a
single create call server-side; images uploaded separately (§11).
```json
{ "title": "…", "description": "…", "servings": 4, "difficulty": 2,
  "cousine": "Mediterranean", "private": false,
  "preperation_time_lower_limit": 20, "cooking_time_lower_limit": 40,
  "hashtags": ["vegetarian"],
  "recipe_ingredients": [ {"ingredient_id": 412, "measurement_unit_id": 5, "quantity": 2.0, "ingredient_allias": "eggplant"} ],
  "steps": [ {"index": 1, "title": "Roast", "description": "…"} ],
  "image_upload_id": "s3-key-or-upload-token" }
```
`201` → full recipe. `PUT /api/v1/recipes/:id` (the author or their recipe partners — the recipe keeps its author), `DELETE …` (author only, `204`).

**Recipe filter.** A saved entry that is not really a recipe is kept **private**,
whatever `private` the request sent, and gets no cover image
(`Mehungry.Food.RecipeQuality`). The recipe payload reports it in three fields:

| field | value |
|---|---|
| `quality_status` | `null` (not checked yet) · `"passed"` · `"failed"` · `"rechecking"` · `"approved"` |
| `quality_reasons` | `[]`, or reason codes: `too_few_ingredients` (fewer than 2), `too_little_food` (under 20 g per serving), `no_real_steps` (steps under 40 characters), `ai_not_a_recipe` |
| `quality_message` | `null`, or a ready-to-show sentence in the request locale when the status is `failed` or `rechecking` |

`failed` and `rechecking` both mean "private until it passes" — show
`quality_message` to the author on the create/edit result and on the recipe screen.
The rules run inside the create/update call, so their verdict is already in that
response. A second, AI check runs a few seconds later on recipes that pass the rules;
if it fails the recipe, the author gets a `recipe_filter_failed` notification (§5.1,
subject = the `recipe`, `data.recipe_title`, `data.reasons`) and the next read of the
recipe is `private: true`, `quality_status: "failed"`. Editing and saving a failed
recipe has it checked again; it turns `rechecking`, then public once it passes.

**Recipe language.** There is no language field in the body. The server decides
the recipe's source language from the **text** (`title`, `description`, step
`description`s — Greek letters vs Latin letters, `Mehungry.Languages.Detection`),
on create and on every update; the account's `language_preference` is used only
when the text is too short to judge. The recipe is then AI-translated into the
other language. An update that changes the language the recipe is written in
drops the old translation and queues a new one.

### Adapt a recipe to macros — `POST /api/v1/recipes/:id/adapt` 🔒

Rescales the recipe's **macro-driver ingredients** (those carrying ≥10% of its
protein, carbs or fat, at least 5 g, with nutrient data) so a serving lands on a
calorie + macro-split target. Everything else (spices, salt, herbs, a little
onion, ingredients without data) keeps its quantity; servings never change;
each driver stays within ¼×–3× of the original. Deterministic (same input → same
answer), no AI, no quota. Same rules as the web recipe page's "Adapt to my
macros" panel (`Mehungry.Food.MacroAdapter`). The recipe must be one the caller
can see (`GET /recipes/:id` rules — otherwise `404`). **Nothing is saved.**

Body (numbers or numeric strings):

```json
{ "kcal": 500, "protein_pct": 45, "carbs_pct": 30, "fat_pct": 25 }
```

`kcal` is per serving, 50–5000; the three percentages are shares of the energy and
must add up to 100 (±1). Grams follow as protein/carbs ÷ 4 kcal, fat ÷ 9 kcal.

Optional, to hold rows (e.g. a pizza's dough) or use amounts of the person's own:

```json
{ "kcal": 500, "protein_pct": 45, "carbs_pct": 30, "fat_pct": 25,
  "locked": [903],
  "quantities": { "901": 250, "902": "180" } }
```

- `locked` — recipe-ingredient ids kept at their **original** amount.
- `quantities` — `{ "<recipe_ingredient_id>": amount }` (number or numeric
  string, 0–100000, in the row's own unit) kept at that amount; wins over
  `locked`. 0 means "leave it out" — a saved copy omits that ingredient.
- Only the remaining drivers are solved. Sending **every** row in `quantities`
  solves nothing and just recalculates the macros — use it for a live "edit an
  amount" screen. Unknown ids are ignored.

`200`:

```json
{ "data": {
  "recipe_id": 42, "servings": 2,
  "target":        { "kcal": 500, "protein_pct": 45, "carbs_pct": 30, "fat_pct": 25 },
  "target_macros": { "energy_kcal": 500, "protein_g": 56.3, "carbs_g": 37.5, "fat_g": 13.9 },
  "original":      { "energy_kcal": 465, "protein_g": 35.5, "carbs_g": 45.7, "fat_g": 14.1 },
  "adapted":       { "energy_kcal": 511, "protein_g": 54.9, "carbs_g": 37.3, "fat_g": 13.8 },
  "fit": "exact",
  "notes": [],
  "ingredients": [
    { "recipe_ingredient_id": 901, "ingredient_id": 17, "name": "Chicken breast", "unit": "g",
      "component_name": null, "old_quantity": 200.0, "new_quantity": 330.0,
      "factor": 1.65, "old_grams_per_serving": 100, "new_grams_per_serving": 165,
      "adjustable": true, "locked": false, "changed": true },
    { "recipe_ingredient_id": 905, "ingredient_id": 3, "name": "Salt", "unit": "g",
      "component_name": null, "old_quantity": 3.0, "new_quantity": 3.0,
      "factor": 1.0, "old_grams_per_serving": 2, "new_grams_per_serving": 2,
      "adjustable": false, "locked": false, "changed": false }
  ]
} }
```

- `original` / `adapted` / `target_macros` are **per serving**; `adapted` is
  recomputed from the rounded new quantities, so it is exactly what a saved copy
  will show.
- `fit`: `"exact"` (every macro within 5% of the target), `"close"` (within 15%),
  `"partial"` (the recipe can't reach that split — e.g. no protein source to
  scale up). Show `partial` honestly ("as close as this recipe gets").
- `notes` (codes): `bounded_by_limits` — a driver hit the ¼×/3× limit;
  `low_nutrient_coverage` — under 80% of the recipe's grams have nutrient data,
  numbers are approximate.
- Quantities are rounded to steps of 5 from 20 up, whole numbers from 5, quarters
  below that, and halves for a counted portion with no unit ("1 medium banana"),
  then pulled back inside ¼×–3× if rounding pushed them out. Amounts from
  `quantities` are used as given (not rounded).
- Per ingredient: `adjustable` — a macro driver (judged on the original
  amounts); `locked` — held by `locked`/`quantities`; `old_/new_grams_per_serving`
  — grams in one serving (null without a gram weight); the quantities themselves
  are for the whole recipe.
- `422` with `detail` `"invalid_target"` (bad kcal/split), `"invalid_quantity"`
  (bad `locked`/`quantities`), `"no_nutrient_data"`, or
  `"no_adjustable_ingredients"` (the recipe has no driver at all).

### `POST /api/v1/recipes/:id/adapt/save` 🔒

Same body (including `locked`/`quantities`; send every row's amount in
`quantities` to save exactly what the person sees). Saves the adaptation as a
**private copy owned by the caller** (title
`"<title> (adapted)"`, then `"(adapted 2)"`…; same steps, photo, times, cuisine,
servings and source/licence credit; `adapted_from_recipe_id` → the original,
which is never changed). `201` → the full recipe (as `GET /recipes/:id`) with an
extra `adaptation` object (the preview shape above). Errors as above.

### Blueprint matching — `?blueprint_slug=` (optional, 🔓)

Any recipe- or ingredient-returning endpoint below accepts an **optional**
`?blueprint_slug=<slug>` query param. When present and resolvable, each returned
recipe/ingredient gains a `blueprint_match` object describing how it lines up
with that meal blueprint's **compound + nutrient targets** (the same engine that
powers the nutritionist plan-compatibility badges — `MealBlueprints.match_recipes/2`
/ `match_ingredients/2`, built on `PlanCompatibility`). The param resolves to a
**public** blueprint, or one the bearer-token caller **owns** (so a private
blueprint matches for its author); an unknown/forbidden slug is ignored and the
key is simply **omitted** (the response is otherwise unchanged). Supported on:

- `GET /api/v1/feed` (each card), `GET /api/v1/recipes/:id`, `GET /api/v1/search`,
  `POST`/`PUT /api/v1/recipes/:id` (the returned recipe)
- `GET /api/v1/me/ingredients` (each row), `POST`/`PUT /api/v1/me/ingredients/:id`,
  `GET /api/v1/ingredients/search?source=local` (each row)

```json
"blueprint_match": {
  "blueprint_id": 12, "blueprint_slug": "ibs-low-fodmap-ab12", "condition": "IBS",
  "match_count": 2, "violation_count": 1,
  "matches": [
    {"kind":"compound","name":"Polyphenols","direction":"required","via":"family"},
    {"kind":"nutrient","name":"Fiber","direction":"required","via":"direct","mode":"amount","target":25,"amount":30}
  ],
  "violations": [
    {"kind":"nutrient","name":"Sodium","direction":"avoid","via":"direct","mode":"per_100g","per_100g":480.0,"threshold":400.0}
  ]
}
```

Every entry carries `kind` (`"compound"` | `"nutrient"`), `name`, `direction`
(`"required"` = a target this food helps meet → listed under `matches`; `"avoid"`
= a target this food works against → listed under `violations`), and `via`
(`"direct"` a named compound/nutrient, or `"family"` a compound-family label such
as `"Polyphenols"`). **Nutrient** entries add a `mode` and its measured value:
`"pct"` (caloric share, `pct` + `target`) and `"amount"` (per-serving total,
`amount` + `target`) for **recipes**; `"per_100g"` (`per_100g` + `threshold`, the
"high in" classification) for **ingredients**, which have no serving. Blueprint
nutrient names with no known per-100g threshold contribute no ingredient entries.

---

## 5. Social engagement

### `POST /api/v1/recipes/:id/like` 🔒 → `{ "data": { "likes_count": 1, "liked_by_me": true } }`
### `DELETE /api/v1/recipes/:id/like` 🔒 → same shape, `liked_by_me: false`
(Backed by `Posts` up/downvote or a like assoc — reuse whatever the feed heart
currently toggles.)

### `GET /api/v1/recipes/:id/comments` 🔓
`404` for a private recipe the caller may not see (same rule as
`GET /recipes/:id`).
```json
{ "data": [ { "id": 7, "text": "Great!", "user": {"id":50,"alias":"Test Bot Two","avatar_url":null},
  "inserted_at": "…", "answers_count": 0, "votes_count": 2 } ] }
```
### `POST /api/v1/recipes/:id/comments` 🔒 `{ "text": "…" }` → `201`
### `POST /api/v1/comments/:id/answers` 🔒 `{ "text": "…" }`
### `POST /api/v1/comments/:id/vote` 🔒 `{ "value": 1 }` / `DELETE …`

### `POST /api/v1/users/:id/follow` 🔒 / `DELETE /api/v1/users/:id/follow` 🔒
`{ "data": { "following": true, "followers_count": 12 } }`
Both are idempotent (a repeat follow/unfollow is a no-op, never a duplicate row).
Following yourself returns `422`.

### `POST /api/v1/recipes/:id/save` 🔒 / `DELETE …` — the profile "saved" tab
(`Accounts.UserRecipe`).

### 5.1 Notifications inbox 🔒

Durable source of truth for the Notifications screen + unread badge. Each record
matches the §13 `user:<id>` channel `"notification"` payload. Backed by
`Mehungry.Notifications` / `NotificationController`.

- **`GET /api/v1/me/notifications`** — paginated (`?page`/`?page_size`, §1.3),
  newest first.
  ```jsonc
  { "data": [ { "id": 12345, "type": "comment",
                "actor": { "id": 42, "alias": "Maria", "avatar_url": null },
                "subject": { "type": "recipe", "id": 987 },
                "data": { "recipe_title": "Fasolada", "preview": "Looks great!" },
                "read": false, "inserted_at": "2026-10-20T10:12:00Z" } ],
    "meta": { "page": 1, "page_size": 20, "has_more": false } }
  ```
- **`GET /api/v1/me/notifications/unread_count`** → `{ "data": { "count": 3 } }`
  — drives the tab badge.
- **`POST /api/v1/me/notifications/read`** — mark all read; body `{ "id": 123 }`
  marks one. → `{ "data": { "unread_count": 0 } }`.

#### Device registration (OS push) 🔒

The client registers its Expo push token after login so the server can deliver a
notification as an OS push **when the app is closed** (if the user is connected, the
`user:<id>` channel already delivered it — see §13; the push is presence-gated and
skipped). Backed by `Mehungry.Notifications` + `PushNotificationWorker` → Expo push.
The push `title`/`body` are written by the server in the user's language
(`language_preference`: `en` or `el`; the `language` field of `PUT /me/preferences`); the push `data` is
the notification object (§13), so the app routes a tap the same way as an inbox row.

- **`POST /api/v1/me/devices`** `{ "expo_token": "ExponentPushToken[…]", "platform": "ios"|"android"|"web" }`
  → `201 { "data": { "ok": true } }`. Idempotent per token (re-register upserts; a token
  re-registered by another user moves to them).
- **`DELETE /api/v1/me/devices/:token`** — remove this device's token (on logout). → `204`.

---

## 6. Profiles

### `GET /api/v1/users/:id` 🔓 — public profile (avatar, alias, intro, counts, `following`).
When a bearer token is sent, `following` reflects whether the viewer follows this
user (always `false` for anonymous requests or when viewing yourself-unfollowed).
`blocked_by_me` is `true` when the viewer has blocked this user (§20) — always
`false` for anonymous requests.
### `GET /api/v1/users/:id/recipes` 🔓 `?type=created|saved` — grid for a profile.
Returns `[]` for a viewer who has blocked this user (§20). The `created` grid
holds only **public** recipes unless the caller is that user (or the admin);
`GET /me/recipes?tab=created` always includes the caller's private ones — and,
for a caller with **recipe partners** (a small configured group of accounts, e.g.
a household, `RECIPE_PARTNER_GROUPS`), every partner's recipes too, private ones
included, exactly like the web profile's Created tab. Each card's `user_id` (its
author) tells them apart: a partner may open, edit and post them (to their own
accounts, §21); only the author deletes one.
### `GET /api/v1/me/recipes` 🔒 `?tab=saved|created`

Every card on the recipe grids (`/users/:id/recipes`, `/me/recipes`) carries
`"private": true|false`. In the caller's own Created grid it marks the recipes
that cannot be posted to a social network (§21). Each card also carries
`"user_id"` — the recipe's author (a recipe partner's id on their shared recipes).
   — powers the Profile tab's sub-tabs seen in the web app.
### `PUT /api/v1/me/profile` 🔒 — edit profile
```json
{ "alias": "Nikos", "intro": "Home cook", "daily_calorie_target": 2200, "country": "GR" }
```
All fields optional; `country` must be one of the enabled codes (see §3 `GET /me`).
### `DELETE /api/v1/me` 🔒 — permanently delete the account
Deletes the signed-in user and all owned content (recipes, comments, meals,
baskets, devices, subscriptions, …) via `Accounts.delete_user/1`. Required for an
in-app account-deletion path (Apple Guideline 5.1.1(v)). No body. → `204`; the
presented token is thereafter invalid. The mobile client clears its local
session + query cache on success (`useDeleteAccount`).
### `GET /api/v1/me/connected_accounts` 🔒 / `DELETE /api/v1/me/connected_accounts/:provider`
   — the "connected accounts" profile sub-tab (OAuth link/unlink). The list has one
   `{ "provider", "connected" }` entry each for `facebook`, `instagram`, `pinterest`
   and `tiktok`; `:provider` is one of those four (unlinking TikTok also revokes
   the token at TikTok). TikTok is connected and posted to from the web only.
### `PUT /api/v1/me/language` 🔒 `{ "lang": "el" }` — mirrors `/users/language/:lang`.
### `GET /api/v1/me/ingredients` 🔒 / `POST` / `PUT /:id` / `DELETE /:id`
   — "my ingredients" (custom user ingredients from `/my_ingredients/*`). Accepts
   the optional `?blueprint_slug=` match enrichment (see §4 Blueprint matching).
   Each row (and the `POST`/`PUT` response) carries an `icon` — a single emoji
   (curator species `icon` override → else derived from the English base name,
   `Food.ingredient_icons`; see §8).

---

## 7. Onboarding & dietary preferences (Survey)

Drives the onboarding wizard (language → diet → intolerances) and the diet
picker. Backed by `Survey` + `Accounts.Rules`. Health-condition selection is
**not** part of the consumer app — condition/dietary guidance is available only
to nutritionists and admins (see §8).

### `GET /api/v1/preferences/options` 🔓
Vocabulary for the wizard. The `key`/`code` values are stable identifiers; the
`label`s of `diets` and `intolerances` are **localized to the request locale**
(§Language) using the same gettext msgids as the web onboarding wizard — for `el`
they come back in Greek (`"Παμφάγος"`, `"Χορτοφάγος"`, `"Έχω δυσανεξία στη
λακτόζη"`, …). The `languages` labels are intentionally always shown in their own
language and are not translated.
```json
{ "data": {
  "languages": [ {"code":"en","label":"EN — English"}, {"code":"el","label":"ΕΛ — Ελληνικά"} ],
  "diets": [ {"key":"omnivore","label":"Omnivore"}, {"key":"vegetarian","label":"Vegetarian"},
             {"key":"vegan","label":"Vegan"}, {"key":"pescatarian","label":"Pescatarian"} ],
  "intolerances": [ {"key":"lactose","label":"I am lactose intolerant"} ]
} }
```
#### Food preferences, allergens, fasting & kitchen (added 2026-12-05)

The same options response also carries the vocabulary for the onboarding steps
"Your kitchen", "Anything you must avoid?" and "Foods you enjoy" (web: wizard
steps 2–4 and `/profile?tab=food_preferences`; see
`docs/features/food_preferences.md`). Labels are localized like the others:
```json
{ "data": {
  "...": "languages / diets / intolerances as above (intolerances = the old lactose-only list, kept for older builds)",
  "allergens": [ {"key":"gluten","label":"Gluten"}, … 14 EU allergens … ],
  "food_intolerances": [ {"key":"lactose","label":"Lactose"}, {"key":"gluten_coeliac","label":"Gluten / coeliac"},
                         {"key":"fructose","label":"Fructose"}, {"key":"histamine","label":"Histamine"},
                         {"key":"other","label":"Other"} ],
  "fasting": [ {"key":"none","label":"No"}, {"key":"wed_fri","label":"Wednesdays & Fridays"},
               {"key":"periods","label":"Fasting periods"}, {"key":"all","label":"Both"} ],
  "cooking_time": [ {"key":"quick","label":"≤ 20 min"}, {"key":"normal","label":"≤ 45 min"}, {"key":"any","label":"No limit"} ],
  "budget": [ {"key":"tight",…}, {"key":"normal",…}, {"key":"flexible",…} ],
  "who_cooks": [ {"key":"me",…}, {"key":"partner",…}, {"key":"family",…}, {"key":"rarely",…} ],
  "food_levels": ["love", "try", "never"],
  "food_groups": [ { "key":"proteins", "label":"Proteins",
                     "foods": [ {"id": 12, "label":"Eggs", "emoji":"🥚"}, … ] }, … ]
} }
```
`food_groups` is admin-curated (`/professional/preference-foods`): only active
foods, in display order. A food the person has not marked is "fine". Tapping a
chip cycles fine → `love` → `try` (willing to try) → `never` → fine.

### `GET /api/v1/me/preferences` 🔒 — current selections + `onboarding_level`.
```json
{ "data": {
  "language": "en", "diet": "omnivore", "intolerances": ["lactose"], "onboarding_level": 1,
  "allergens": ["peanuts"], "food_intolerances": ["lactose", "histamine"], "intolerance_note": null,
  "fasting": "wed_fri", "cooking_time": "quick", "budget": "tight", "who_cooks": "partner",
  "food_preferences": [ {"id": 12, "level": "love"}, {"id": 18, "level": "never"} ],
  "food_preferences_complete": true,
  "food_preferences_updated_at": "2026-12-05T18:00:00Z"
} }
```
`food_preferences_complete` is false until the person has saved and marked at
least one food — show the "Make your plans fit you better / Add my preferences"
nudge (dismissible, never blocking) before "Plan with AI" and on the nutritionist
hub while it is false.

### `PUT /api/v1/me/preferences` 🔒
Every key is optional; only the ones sent change.
```json
{ "language": "en", "diet": "omnivore", "intolerances": ["lactose"],
  "onboarding_level": 3,
  "allergens": ["peanuts", "sesame"], "food_intolerances": ["lactose"], "intolerance_note": null,
  "fasting": "wed_fri", "cooking_time": "quick", "budget": "tight", "who_cooks": "partner",
  "food_preferences": [ {"id": 12, "level": "love"}, {"id": 18, "level": "never"} ] }
```
- `food_preferences` **replaces** the whole list (send every non-fine food; omit a
  food to make it fine). Unknown ids are ignored. A non-list → `400`.
- An unknown allergen / intolerance / option → `422` (field errors).
- `food_intolerances` is the full list; the older `intolerances` (lactose only)
  still works and keeps `food_intolerances` in step when `food_intolerances` is
  not sent.
- Changing `diet` or lactose (either key) rebuilds the user's food-category rules
  (feed filter, recipe grading) exactly as the web wizard and profile form do.
- Allergens, lactose and coeliac, and `never` foods are **hard rules** for every AI
  plan; fasting days get only fasting dishes; `cooking_time` caps lunch/dinner
  times; `love`/`try`, budget and who-cooks steer the plan. A connected
  nutritionist sees these on the client file only after clinical-data consent
  (§Clinical-data consent), and only then do their AI drafts use them.

#### Additions for the mobile onboarding (requested 2026-12-05, **to build**)

The mobile app builds the wizard of `docs/features/food_preferences.md` with the
changes below. They follow a legal read (2026-12-05, to be confirmed by counsel):
a user's own allergen, intolerance and fasting answers are **special-category data
(GDPR Art. 9)** — health, and for fasting religious belief — whatever the screen
calls them, so they need **explicit consent** (Art. 9(2)(a)); a notice is not a
lawful basis (`docs/implementation/legal/legal_review_2026-10.md` §1). Clients fall
back safely while any of this is missing.

**1. One "foods to leave out" list, no reason stored (data minimisation).**
The consumer app asks one question: *"Foods to leave out of your plans — for an
allergy, an intolerance or any other reason."* It does not ask, and the server must
not store, *why* a food is left out.
- `GET /preferences/options` adds `excluded_foods`: the 14 Annex II items as plain
  **food names** (no "allergy" wording), e.g. `{"key":"gluten","label":"Gluten (wheat, barley, rye…)"}`,
  `{"key":"milk","label":"Milk & dairy"}`, `{"key":"peanuts","label":"Peanuts"}`.
  Same keys as `allergens`.
- `PUT /me/preferences` accepts `excluded_foods: [key]` (full list, replaces).
  `GET` returns it. It is the same hard rule as `allergens` today. `allergens` stays
  as a deprecated alias for older builds. `milk` keeps the lactose / diet-category
  rules in step exactly as the `lactose` intolerance does now, and `gluten` covers
  what `gluten_coeliac` did.
- The mobile app **no longer sends** `food_intolerances`, `intolerance_note` or the
  fructose / histamine / other choices. They belong in the nutritionist intake, which
  already has clinical consent (§18). The web wizard should match.
- The AI planner receives only **food words** from this list, never a diagnosis
  ("coeliac", "allergy").

**2. Explicit consent per scope.**
Two scopes, each with its own unticked checkbox in the app: `food_exclusions`
(the list above) and `fasting` (Orthodox fasting). The consent text is the client's.
The current version is `"2026-12"` (server constant, mirrored client-side as
`SENSITIVE_CONSENT_VERSION`). Store it like clinical consent: an append-only row with
`user_id`, `scope`, `version`, `granted_at` and `withdrawn_at`.
- `GET /preferences/options` adds
  `"sensitive_consents": {"food_exclusions": "2026-12", "fasting": "2026-12"}`, the
  current version per scope. **Clients show the step only when this key is present**,
  so a build never collects the data from a server that can't record consent.
- `GET /me/preferences` adds
  `"consents": {"food_exclusions": {"granted": true, "version": "2026-12", "granted_at": "…"} | null, "fasting": … | null}`.
  The value is `null` when consent was never given, was withdrawn, or is at an older version.
- `POST /api/v1/me/sensitive-consents` 🔒 `{ "scope": "food_exclusions", "version": "2026-12" }`
  → `201` with the consent object. An unknown scope or version → `422`.
- `DELETE /api/v1/me/sensitive-consents/:scope` 🔒 → `204`. It withdraws consent and
  **deletes the data in that scope** in the same transaction (`excluded_foods` +
  `allergens` + lactose/gluten intolerances, or `fasting` back to `none`). The
  diet-category rules are rebuilt afterwards.
- `PUT /me/preferences` with `excluded_foods` / `allergens` / `food_intolerances`
  (or `fasting` other than `"none"`) and no active consent for that scope →
  `403 { "errors": { "detail": "consent_required", "scope": "food_exclusions" } }`.
  Nothing in that request is saved.
- A nutritionist sees and uses these answers only with **both** this consent and
  the clinical consent (§Clinical-data consent). On the client file they read
  "Leaves out", not "Allergies".
- Account deletion must erase these rows and the data (see legal review open item R4,
  erasure cascade).

**3. Skipping.** Both steps can be skipped ("Skip for now"). Skipping sends nothing:
no consent, no data. `food_preferences_complete` keeps its meaning (≥ 1 food marked).

**4. Extra onboarding questions (wizard step 5) — new endpoints.**
The web wizard appends the admin-authored `"user"`-scope questions
(`Onboarding.list_active_questions("user")`) and saves them with
`Onboarding.upsert_answers("user", user_id, …)`. The mobile API has no way to read
or answer them.

`GET /api/v1/me/onboarding` 🔒 returns the active `"user"` questions merged with
`Onboarding.get_answers("user", user_id)`. The question shape is the same as the
nutritionist questionnaire (§18 "Onboarding questionnaire"), localized via
`Accept-Language`. An empty `questions` list means "skip step 5". Admins must not
author health questions here, because this endpoint needs no consent.
```json
{ "data": { "questions": [
  { "id": 21, "prompt": "How did you hear about us?", "type": "single_choice",
    "required": false, "position": 0,
    "options": [ {"key":"friend","label":"A friend"}, {"key":"social","label":"Social media"} ],
    "answer": null }
] } }
```
`PUT /api/v1/me/onboarding` 🔒 takes the body
`{ "answers": { "<question id>": { "value_text": … } | { "selected_options": [ … ] } } }`.
Unknown ids are ignored. A missing `required` answer → `422` with `fields` keyed by
question id. A successful `200` returns the same shape as `GET`.

**5. `onboarding_level`: what counts as "done".**
The web wizard writes `1` on finish, and older app builds wrote `3`. For every
client, **`onboarding_level >= 1` means the wizard was finished**, and `0` means show
it after sign-in. New app builds send `1`. No server change is needed.

**6. Required warning (client obligation, no server change).**
The planner matches ingredient **names** only. On the "leave out" step, and on every
generated plan while the list is non-empty, the app shows: *"We leave out recipes by
ingredient name. We can miss hidden ingredients, traces and cross-contamination, so
this is not a safe way to manage an allergy on its own. Always check ingredients and
labels."* Never say "safe" or "allergen-free" (in Greek: never «ασφαλές» or «χωρίς
αλλεργιογόνα»).

**7. Skipping "Foods you enjoy" (decided, no server change).**
`food_preferences_complete` stays `false` after a skip, on purpose: the nudge is the
way back. "Not now" on the nudge is remembered **on the device** for 14 days.

---

## 8. Foods (species)

> **Health-condition endpoints were removed from the consumer API.** The
> condition→food dietary-guidance surfaces (`/conditions*`, `related_conditions`
> on species, `condition_flags` on recipes, and the end-user condition opt-in)
> no longer exist — that functionality is gated to the nutritionist and admin
> web surfaces only. See `docs/legal/legal_review_2026-10.md`.

### `GET /api/v1/species` 🔓 `?q=apple&page=`
Foods tab list. Each row: name, family/variety tag, slug, `icon`, `image`.
Species an admin has marked **private** (`FoundementalFoodSpecies.private = true`)
are **omitted** from both the list and search, and their `:slug` detail 404s —
they exist only in the admin curation view, never in the app. See
`docs/implementation/entities/foundemental_food_species.md`.
```json
{ "data": [ {"id":1,"name":"Acerola","canonical_name":"Acerola","slug":"acerola","icon":"🍒","image":null,"variety":"west indian cherry","family":null,"scientific_name":"Malpighia emarginata"},
             {"id":2,"name":"Agave","slug":"agave","icon":"🥗",
              "image":{"url":"https://…/species_images/2.jpg","license":"CC BY-SA 3.0",
                       "license_url":"https://creativecommons.org/licenses/by-sa/3.0",
                       "attribution":"Alvesgaspar",
                       "source_url":"https://commons.wikimedia.org/wiki/File:Agave.jpg"},
              "family":"Asparagaceae"} ],
  "meta": { "total": 7 } }
```
**Localization.** `name` is the species' translated name when the resolved locale
(§Language) has one — `Accept-Language: el` → `"name":"Μελιτζάνα"` for Eggplant — and
the English name otherwise. `canonical_name` is **always** the English name and `slug` is
always derived from it, so both are stable across locales (use `slug` for the detail /
nutrition / research calls, `canonical_name` for anything keyed on the English name).
Untranslated species stay in the list with their English name. With `?q=` in a non-English
locale, species whose translated name matches (accent-insensitive — the web `/foods`
search) come first, then English-name / scientific-name matches. The same `name` /
`canonical_name` pair is on the detail payload. List order is by English name in every
locale.

`icon` is a single emoji (always present, never null): a curator's per-species
override if set, else derived from the species name/family by `Food.species_icon/1`
(`Food.SpeciesIcons`). Present on both the list rows and the detail payload.

`image` is a **licence-gated Wikimedia Commons photo** re-hosted on our storage, or
**`null`** when the species has none (fetched by the species-enrichment sweep only when
the Commons licence is reusable — CC0 / public domain / CC BY / CC BY-SA). **Prefer
`image.url` over `icon` when present; fall back to `icon` otherwise.** When you show the
photo you **must** render its credit — `attribution` (author, may be `null`), `license`
(+ `license_url`), and a link to `source_url` (the Commons file page) — we display it
even where the licence doesn't strictly require it. See
`docs/implementation/science/species_enrichment.md`.
### `GET /api/v1/species/:slug` 🔓
Species detail — the mobile counterpart of the web `/foods/:slug` page: identity + photo,
**curated research findings**, the species' USDA foods, enrichment facts and the recipes
using it. (Per-100g nutrition is a separate call — see `…/nutrition` below.)
```json
{ "data": {
  "id": 12, "name": "Spinach", "canonical_name": "Spinach", "slug": "spinach", "icon": "🥬",
  "image": {"url": "https://…/species_images/12.jpg", "license": "CC BY-SA 3.0",
            "license_url": "https://creativecommons.org/licenses/by-sa/3.0",
            "attribution": "Alvesgaspar",
            "source_url": "https://commons.wikimedia.org/wiki/File:Spinach.jpg"},
  "scientific_name": "Spinacia oleracea",
  "family": "Amaranthaceae", "variety": null,
  "research": {
    "counts": { "total": 1297, "verified": 328, "contradicted": 373, "unverified": 596 },
    "relevant": [ { "text": "Spinach is a rich source of dietary nitrate.",
      "label": "verified", "reason": "Corroborated by two independent trials.",
      "certainty": "high", "claim_type": "other",
      "study_design": "systematic_review", "source": "pmc_oa_fulltext",
      "pmid": "12345678", "license": "commercial_ok", "quote": "verbatim span (nil unless commercial_ok)",
      "lay": { "tier": "lead", "clarity": 0.8, "flags": [] } } ],
    "mechanistic": [ { "…": "same fact shape" } ],
    "mechanistic_count": 179
  },
  "ingredients": [ {"id":412,"name":"Spinach, raw","default":true},
                   {"id":413,"name":"Spinach, cooked, boiled","default":false} ],
  "recipes_count": 5,
  "recipes": [ {"id":119,"title":"Spanakopita","image_url":"https://…","list_image_url":"https://…",
                "cook_time_min":45} ],
  "facts": {
    "origin_region": "Central Asia",
    "description": "species of flowering plant",
    "wikipedia_url": "https://en.wikipedia.org/wiki/Spinach",
    "top_producers": { "countries": ["China","United States of America"], "year": 2022,
                       "source": "FAO FAOSTAT (CC BY 4.0)" }
  }
} }
```
`research` is the **curated** view of the species' mined biomedical facts
(`Mehungry.FactMining` → the biomed-fact-miner; see `docs/implementation/fact_mining.md`) —
the same set the web page renders, *not* the full fact list (a well-studied species carries
thousands of facts; the rest is reached through `…/research?q=`):

- `counts` — the honest verdict tally over **all** of the species' facts
  (`FactMining.research_counts_for_species/1`): `verified` ("corroborated"), `contradicted`,
  `unverified` (every `unverified_*` label), `total`.
- `relevant` — up to 10 **verified**, on-subject (`lay.tier != "hide"`) findings, human /
  clinical evidence first (`FactMining.curated_facts_for_species/2`). Lead the section
  with these.
- `mechanistic` — up to 10 verified lab / mechanism findings (molecular docking, in-vitro,
  animal), demoted behind a collapsed "Lab & mechanism studies (`mechanistic_count`)"
  disclosure. `mechanistic_count` is the size of that pile before the cap of 10.
- When `relevant` is empty but `mechanistic` is not, the corroborated evidence is
  preclinical only — show `mechanistic` with a note saying so.
- Both lists also exclude facts the server's AI relevance pass judged off-topic for a
  diet/health reader (plant genetics, ecology, veterinary findings…;
  `FactMining.Relevance`, since 2026-11-30). Those stay reachable via `…/research?q=`.
- A fact's `study_design` is **`null`** when that pass judged the paper's design misleading
  for this specific claim (e.g. a background sentence from an RCT's introduction) — render
  no design chip then. Same value the web page shows (`FactMining.display_study_design/1`).
  Since 2026-12-01 a human-study design (`rct`, `cohort`, `case_control`, `cross_sectional`)
  is served **only after that pass confirmed it** for the claim; until then it is `null`
  too. The response shape is unchanged.

Each fact: distilled `text`, PMID (`https://pubmed.ncbi.nlm.nih.gov/<pmid>`), the
verification `label` (`verified` / `contradicted` / `unverified_quality` /
`unverified_fulltext` / `unverified_insufficient` / `unverified_verification`) + `certainty`,
and `reason` — the verifier's explanation of the verdict (the web "Why?" disclosure),
`null` when absent. `quote` is the verbatim source span and is **`null` unless
`license == "commercial_ok"`** (non-commercial quotes are withheld) — render from `text` +
`pmid` + `label`. `lay` is the miner's **presentation hint, orthogonal to `label`**:
`{tier: "lead"|"show"|"hide", clarity: float[0,1], flags: [...]}`; `tier`/`clarity` are `null`
for facts mined before the miner exposed `lay` (pre-2026-11-14, until a re-mine); `flags`
defaults to `[]`. Fact text is English regardless of locale. All lists are empty and all
counts `0` until the admin "Mine all species" sweep has run for the species.
*(`research` was the full fact array before 2026-11-19; it replaced the former `compounds[]`
block when the species↔compound graph was retired.)*

`ingredients` are the USDA foods curated onto the species — the default first, the rest
name-sorted; exactly one carries `default: true` (the plain raw food: derived products such as
juice/oil/paste/milk/flour rank last, preserved forms — canned/frozen/dried/"with salt" —
just ahead of them, added sugar behind unsweetened, cooked forms behind
uncooked ones, `raw` first, Foundation class breaks
ties — `SpeciesNutritionSummary.default_ingredient/1`, shared with the web page) — the one
`…/nutrition` serves when no `ingredient_id` is given. Empty when none are curated.

`recipes_count` is the true number of distinct recipes using any of those ingredients;
`recipes` is a sample of up to 6 (`cook_time_min` may be `null`). Open one with
`GET /api/v1/recipes/:id`.

`facts` are **promoted species enrichment facts** (the web page's "Origins & cultivation"
section) — Wikidata (CC0) + FAOSTAT (CC BY 4.0). Every key is nullable (absent/unpromoted
→ `null`; `top_producers` → `null` when there's no FAOSTAT crosswalk). `origin_region`,
`description`, `wikipedia_url` are localized to the request locale with an `en` fallback.
`top_producers` exposes **ranked country names only** (no tonnage) + the source year, and
its `source` string is the **required FAOSTAT attribution** — render it wherever the
producers are shown. See `docs/implementation/science/species_enrichment.md`.

### `GET /api/v1/species/:slug/research` 🔓 `?q=histamine`
Search over **all** of the species' mined facts — every label and tier, including the
contradicted / unverified / off-subject ones the curated detail omits. Case-insensitive
substring match on the fact `text`, verified first, **capped at 30**
(`FactMining.search_facts_for_species/2`). A blank or missing `q` returns an empty list.
404 for an unknown species.
```json
{ "data": [ { "text": "…", "label": "contradicted", "reason": "…", "pmid": "19172488",
              "study_design": "cohort", "…": "same fact shape as above" } ],
  "meta": { "total": 2 } }
```
`meta.total` is the number of facts returned (≤ 30), not the number matching.

### `GET /api/v1/species/:slug/nutrition` 🔓 `?ingredient_id=412`
Per-**100 g** nutrition of one of the species' `ingredients` — the default one when
`ingredient_id` is omitted. **404** when the species is unknown, has no curated
ingredients, or `ingredient_id` is not one of them.
```json
{ "data": {
  "ingredient": { "id": 412, "name": "Spinach, raw", "form": "plain" },
  "top": [ {"key":"calories","label":"Calories","amount":23.0,"unit":"kcal"},
           {"key":"protein","label":"Protein","amount":2.9,"unit":"g"},
           {"key":"fat","label":"Fat","amount":0.4,"unit":"g"},
           {"key":"carbs","label":"Carbs","amount":3.6,"unit":"g"},
           {"key":"fiber","label":"Fiber","amount":2.2,"unit":"g"} ],
  "nutrients": { "Energy": {"name":"Energy","amount":23.0,"measurement_unit":"kilocalorie","children":[]},
                 "Total Fat": {"name":"Total Fat","amount":0.4,"measurement_unit":"gram",
                               "children":[ {"name":"Saturated Fat","…":"…"} ]} },
  "summary": [ "Per 100 g, Spinach, raw contains 0.4 g of total sugars.",
               "Per 100 g, Spinach also provides 2.7 mg iron, 99.0 mg calcium and 558.0 mg potassium." ]
} }
```
- `ingredient.form` — `"plain" | "cooked" | "processed"`
  (`SpeciesNutritionSummary.ingredient_form/1`). A species with no plain food curated serves
  a cooked or processed **default** (almond → almond milk); when `form` is not `"plain"`,
  label the numbers with `ingredient.name` and never present them as the species' own
  ("almond: 19 kcal"). The web page does the same in its title and a note.
- `top` — the headline macro cards, in display order; an entry is **absent** when the
  ingredient has no such nutrient (so `[]` for an ingredient without nutrient data). `key`
  is stable (`calories | protein | fat | carbs | fiber`), `label` is localized, `amount` is
  unrounded.
- `nutrients` — the full hierarchical tree, the **same shape and localization as recipe
  `nutrients`** (§4), so the same breakdown component renders it. `{}` when there is no data.
- `summary` — 0–2 deterministic sentences (sugar/fat makeup; notable micronutrients), the
  ones the web page shows above its breakdown. **English only** for now, in every locale.

---

## 9. Calendar (meal planner)

Weekly planner. A day groups `UserMeal`s by `meal_type`
(`breakfast, morning_snack, lunch, afternoon_snack, dinner`, then `bedtime_snack`
"Before Bed" — 2026-12-11, worklist 9-A: used for gestational diabetes, valid for any
meal; a client may receive meals with it — plus `null` = Unsorted, shown last). Backed by
`History` + `History.UserMeal`.

### `GET /api/v1/meals?start=2026-08-10&end=2026-08-16` 🔒
Reading a range (and `GET /meals/day/:date`) also tells the nutritionist the client has
opened a week they sent: approved drafts overlapping it get `client_seen_at` the first time
(`PlanDrafts.mark_seen/3`, 2026-12-09, worklist 5-J). No change to the response.
```json
{ "data": {
  "range": {"start":"2026-08-10","end":"2026-08-16"},
  "days": [ {
    "date": "2026-08-10",
    "meals": [ {
      "id": 91, "title": "Lunch", "meal_type": "lunch", "group_id": null,
      "start_dt": "2026-08-10T13:00:00", "end_dt": "2026-08-10T13:30:00",
      "recipes": [ {"recipe_id":149,"title":"…","servings":2,"image_url":"…","leftover":false,"consumed":false} ],
      "ingredients": [ {"ingredient_id":412,"name":"Eggplant","icon":"🍆","quantity":1.0,
        "measurement_unit_id":5,"ingredient_portion_id":null,"unit_selection":5,
        "measurement_unit":{"id":5,"name":"piece"}} ],
      "free_foods": [ {"id":7,"name":"Big Mac","grams":300.0,"portion_name":"burger","portion_grams":150.0,"portions":2.0,
        "nutrients_per_100g":[{"name":"Energy","unit":"kcal","amount":250},{"name":"Protein","unit":"g","amount":12}]} ],
      "nutrition_summary": {"energy":336,"protein":18,"carbs":40,"fat":12}
    } ]
  } ],
  "meal_type_vocabulary": [ {"key":"breakfast","label":"Breakfast"}, {"key":"morning_snack","label":"Morning Snack"},
    {"key":"lunch","label":"Lunch"}, {"key":"afternoon_snack","label":"Afternoon Snack"},
    {"key":"dinner","label":"Dinner"}, {"key":"bedtime_snack","label":"Before Bed"},
    {"key":null,"label":"Unsorted"} ]
} }
```
`group_id` (string UUID or `null`, read-only) is set when the nutritionist put
this meal on several days of the week as one group ("Chicken Salad, Lunch, Mon
Wed Fri"); the days of a group share it. The app may show a link icon. Each day
is still a normal meal: `PUT`/`DELETE` work as before, and changing a day takes
it out of the group (its `group_id` becomes `null`).

`servings` is how many portions of the recipe are eaten at this meal. It may be
**fractional** (`0.5` = half a portion, a nutritionist's common instruction); a whole
number is always sent as an integer (`2`, never `2.0`), so existing clients that only
ever saw integers keep working. Show a fraction as-is ("½" or "0.5"). The same holds
for `servings` sent on `POST`/`PUT /api/v1/meals` (any number ≥ 0 is accepted).

`leftover` is `true` when the recipe eats food cooked at another meal (an AI plan's
leftover dinner: same recipe as that day's lunch, nothing cooked here). Show it as
"Leftovers" and leave it out of any "to cook" view; its `servings` still count toward
the meal's nutrition. (Server: `history_recipe_user_meals.cooking = false`.)

`nutrition_summary` is a flat per-meal roll-up — `energy` in whole kcal, `protein`/
`carbs`/`fat` in grams (0.1 g precision) — so the calendar overview can show
kcal + macros without a second call to `GET /meals/day/:date/nutrition`. Keys are
fixed (not localized); it is present on every meal of the week/day/single
responses, reading `0` where a meal has no computable nutrition.

### `GET /api/v1/meals/day/:date` 🔒 — single day (day drill-in).
### `POST /api/v1/meals` 🔒 — add a meal (the "+" and `/calendar/:start/:title`).
```json
{ "date": "2026-08-12", "meal_type": "dinner", "title": null,
  "recipe_user_meals": [ {"recipe_id": 149, "servings": 2} ],
  "ingredient_user_meals": [ {"ingredient_id": 412, "unit_selection": 5, "quantity": 1.0} ],
  "free_food_user_meals": [ {
    "name": "Big Mac",
    "nutrients_per_100g": [ {"name":"Energy","unit":"kcal","amount":250}, {"name":"Protein","unit":"g","amount":12} ],
    "grams": 250
  } ] }
```
`meal_type: null` or `"unsorted"` → Unsorted bucket. `title` optional (server
derives from meal_type). `201` → the created meal.

**`free_food_user_meals`** — log an **arbitrary food not in our database** (e.g.
fast food). Fully isolated to the owner's calendar: it never creates or
references `Recipe`/`Ingredient` rows and never appears in search/browse. The
client is the source of truth for both the per-100g nutrition and the amount:

- `name` (required), `nutrients_per_100g` (required) — a list of
  `{name, unit, amount}` per 100 g. Echoed back verbatim in `free_foods`.
- **Amount — one of two modes:** send `grams` (grams mode), **or** `portion_grams`
  + `portions` (portion mode, total = `portion_grams × portions`) with an optional
  `portion_name` for display. The server resolves and stores total `grams` (the
  scaling source of truth) plus the portion metadata. A positive resolved grams is
  required.

**`ingredient_user_meals`** — log an ingredient **already in our database** (the
calendar form's ingredient tab). Pick the ingredient + a unit/portion exactly the
way the LiveView does: discover both with `GET /api/v1/ingredients/search?source=local`
(§10), which returns each ingredient's `units` options. Each row is
`{ingredient_id, quantity, <unit>}` where `<unit>` is **either**:

- `unit_selection` (preferred) — the signed picker value from a `units` option:
  **positive** = a real `measurement_unit_id` (grams or a unit-bearing portion),
  **negative** = `-ingredient_portion_id` for a description-only portion
  (e.g. "1 medium banana"). The server splits it into the right FK.
- the resolved FKs directly — `measurement_unit_id` **or** `ingredient_portion_id`.

A row must resolve to exactly one of the two FKs (else `422`). On read, each
serialized ingredient echoes `measurement_unit_id`, `ingredient_portion_id`, and
`unit_selection` so an edit round-trips losslessly (and the client can pre-select
the matching `units` option).

These entries feed `GET /api/v1/meals/day/:date/nutrition` through the **same**
calculation as recipes/ingredients: each food's per-100g nutrients are scaled by
`grams / 100` and merged by canonical nutrient name. They are serialized on every
meal as the `free_foods` array (see the GET example above).
### `PUT /api/v1/meals/:id` 🔒 — edit (also used to move between days/types).
### `DELETE /api/v1/meals/:id` 🔒 → `204`.
### `POST /api/v1/meals/:id/consume` 🔒 — mark a recipe consumed
   (`ConsumeRecipeUserMeal`), feeding nutrition history.
### `GET /api/v1/meals/day/:date/nutrition` 🔒 — daily nutrition details
   (the `/calendar/details/:date` view) vs. `daily_calorie_target`. Aggregates the
   day's meals with the **same** calculation as the calendar
   (`History.format_user_meals/1` → `NutrientUtils.summarize_meals_nutrients/1`):
   each recipe meal scaled to its consumed fraction (`consume_portions / servings`)
   and each logged ingredient's scaled tree, merged by canonical nutrient name.
   `nutrition` is a `name => nutrient` map (same per-nutrient node shape as a
   recipe's `nutrients`, incl. the nested `children` hierarchy — see §Nutrients),
   or `{}` for a day with no meals.
```json
{ "data": {
  "date": "2026-08-12",
  "nutrition": {
    "Energy": {"name":"Energy","canonical_name":"Energy","measurement_unit":"kcal","amount":540.0},
    "Protein": {"name":"Protein","canonical_name":"Protein","measurement_unit":"grammar","amount":32.0},
    "Total Fat": {"name":"Total Fat","canonical_name":"Total Fat","measurement_unit":"grammar","amount":18.0,
      "children": [ {"name":"Saturated Fat","canonical_name":"Saturated Fat","measurement_unit":"grammar","amount":6.0} ] }
  }
} }
```

### `POST /api/v1/meals/plan-with-ai` 🔒 🎯 quota-gated
The "Plan with AI" button. Runs `UserMealPlanAgent` in
`MehungryWeb.Api.MealPlanWorker` — the **same** job the web calendar enqueues
(REST ↔ LiveView parity). Enforce `Subscriptions.check_quota(user, :meal_plan)`; on
exhaustion return `403` with an upgrade hint. Because generation is slow, this
returns `202 Accepted` with a job id and the client subscribes to the
`meal_plan:<user_id>` channel (§13) for progress + result, OR polls
`GET /api/v1/meals/plan-with-ai/:job_id`.

The job runs on its own Oban queue (`:ai_interactive`), so it starts
immediately instead of waiting behind batch AI work. The tracking row and the
Oban job are created in one transaction: a `202` always has a job behind it,
and an enqueue failure returns a retryable `502` (standard error envelope).

Job `status` is `queued` → `generating` → `done` | `error`. **`done` and
`error` are terminal — stop polling on either.** `error` covers a failed
generation, a worker crash, a job orphaned in `generating` for more than
10 minutes (`error: "generation timed out"`), and a job whose background worker
is gone — cancelled or killed while `queued` or `generating` (`error: "Meal plan
generation was interrupted. Please try again."`); the last two are resolved on
the next poll.
The poll response is `{ job_id, status, result, error }`. `error` is a
human-readable, displayable message (e.g. `"Meal plan generation failed. Please
try again."`) — internal failure details are logged, never returned. On `done`,
`result` is `{ created_count, skipped_count, meal_ids }`, plus — only when the user
has a calorie target (their own, or their nutritionist's prescription; see
`effective_calorie_target` on `/me`) and the plan is not blueprint-driven —
`calorie_range: { min, max }` (the per-day kcal range the plan was held to, ±10% of
the target) and `calorie_warnings: [{ date: "YYYY-MM-DD", total_kcal }]`, the days
the planner could not bring inside that range (empty when every day fits). Show the
warnings so the user knows which days to adjust. AI-planned recipe meals may now
carry `servings` > 1 (1–3): the planner scales how much is eaten to reach the range.

**`existing_meals`** (optional) — what to do with meals already on the plan
week. The client should count the week's meals first and, if there are any, ask
the user before posting:

| Value | Behaviour |
|---|---|
| `"fill_gaps"` (default; also used for any unknown value) | Every existing meal stays; a generated meal is written only where that `(date, meal slot)` cell is empty. |
| `"replace_week"` | Every meal in the 7 days from `start` is **deleted**, then the plan is written, atomically — if the new plan cannot be saved the week is left untouched and the job ends in `error`. Destructive — confirm with the user. The generated plan always covers breakfast, lunch and dinner for every day. Nothing is deleted if generation fails. |

A run that creates no meals ends in `error` and does not consume quota.
Quota is checked at `POST` time **including runs still in flight**, so a user
with one generation left cannot start two at once (`403` on the second).
```json
// request
{ "start": "2026-08-11", "days": 5, "meals_per_day": ["breakfast","lunch","dinner"], "notes": "high protein", "existing_meals": "fill_gaps" }
// 202
{ "data": { "job_id": "…", "status": "queued" } }
// 403 when out of quota
{ "errors": { "detail": "Meal plan quota reached for m3hungry_plus tier", "upgrade": true } }
```

---

## 10. Shopping basket

One active basket per user with items (from recipes or manual). Backed by
`Inventory`. The active basket is always one the user **owns**; lists shared with
them are reached by id (§10.1). Every `/basket*` endpoint below also accepts an
optional **`basket_id`** (query or body) to act on any basket the caller owns or is
a member of — omitted, it acts on the active basket; an id the caller has no access
to → `404`.

### `GET /api/v1/basket` 🔒
```json
{ "data": {
  "id": 4, "title": "Groceries", "updated_at": "2026-08-10T…",
  "items": [ { "id": 55, "name": "Eggplant", "quantity": 2.0, "in_storage": false,
    "measurement_unit": {"id":5,"name":"piece"}, "recipe_id": 149,
    "usda_fdc_id": 169228, "nutrition_data": {"energy":50}, "aisle": "produce",
    "added_by_id": 7, "acquired_by_id": null } ],
  "items_count": 1,
  "role": "owner", "shared": false,
  "people": [ { "id": 7, "alias": "Nikos", "avatar_url": null, "role": "owner" } ] } }
```
`role` is the caller's role on the basket (`owner` | `member`); `shared` is true
when anyone besides the owner is on it; `people` is everyone on the list, owner
first (alias + avatar only — never an email). An item's `added_by_id` /
`acquired_by_id` are user ids resolvable against `people` (null when unknown or
when that person has left); `acquired_by_id` is set when the item is ticked
(`in_storage: true`) and cleared when un-ticked.
Each item carries an `aisle` key for grouping (same set + order as the web
`GroceryAisle`): `produce`, `meat_seafood`, `dairy_eggs`, `bakery_grains`,
`pantry`, `spices`, `beverages`, `other`. It is resolved server-side at read
time — by `usda_fdc_id`, else the item name's catalog category — and classified
with `GroceryAisle.classify/1`; unmatched manual/free-text items fall into
`other`. The single-item responses from `POST`/`PUT /basket/items` carry it too.
### `POST /api/v1/basket/items` 🔒 `{ "name":"Eggplant","quantity":2.0,"measurement_unit_id":5,"usda_fdc_id":169228 }`
### `PUT /api/v1/basket/items/:id` 🔒 — edit qty / toggle `in_storage` (checkbox).
### `DELETE /api/v1/basket/items/:id` 🔒 → `204`.
### `POST /api/v1/basket/import/recipe/:recipe_id` 🔒 — add all a recipe's
   ingredients (mirrors `/basket/import_items/:id`). Body: `{ "servings": 4 }`.
### `POST /api/v1/basket/import/meal/:meal_id` 🔒 — add a planned meal's items.

### 10.1 Shared lists

A basket's owner invites people; an accepted invitation makes them a **member**.
Members read the list and add / edit / tick / delete its items; only the owner
invites, revokes, removes, renames or deletes. Rules and limits (6 people, 10
pending invitations, single-use 7-day links, blocks): `docs/features/shared_basket.md`.
Backed by `Inventory.Sharing`; mirrors the web `/basket` Share panel.

#### `GET /api/v1/baskets` 🔒 — every basket the caller owns or is a member of
`{ "data": [ { "id":4, "title":"Groceries", "updated_at":"…", "items_count":3,
"role":"member", "shared":true, "people":[…] } ] }` (no `items`).
#### `GET /api/v1/baskets/:id` 🔒 — one basket, same shape as `GET /basket`. `404` without access.

#### `POST /api/v1/baskets/:id/invitations` 🔒 (owner) `{ "email": "partner@example.com" }`
`email` is optional. → `201`
`{ "data": { "id": 9, "email": "partner@example.com", "status": "pending",
"expires_at": "…", "url": "https://www.m3hungry.com/basket/invitations/<token>" } }`.
`url` is returned **only here** (the token is not stored) — show/share it now. With
an email the link is also emailed; if the email is a registered account that user
gets a `basket_invitation` notification. The response is identical whether or not
the email is registered. Errors → `422 { "errors": { "detail": "…", "code": … } }`
with `code` ∈ `email_not_confirmed` | `basket_full` | `too_many_pending` |
`invalid_email` | `cannot_invite_yourself` | `already_member`; `429` when
rate-limited; `404` when the caller is not the owner.
#### `GET /api/v1/baskets/:id/invitations` 🔒 (owner) — pending invitations (`url` is null).
#### `DELETE /api/v1/baskets/:id/invitations/:invitation_id` 🔒 (owner) → `204`.
#### `DELETE /api/v1/baskets/:id/members/:user_id` 🔒 → `204`
The owner removes any member; a member may pass only their own id (**leave**).
`403` when a member targets someone else, `404` without access.

#### `GET /api/v1/me/basket-invitations` 🔒 — pending invitations addressed to the caller
`{ "data": [ { "id": 9, "basket_title": "Groceries",
"inviter": { "id": 7, "alias": "Nikos", "avatar_url": null }, "expires_at": "…" } ] }`
— the list's title only, never its contents.
#### `POST /api/v1/me/basket-invitations/:id/accept` 🔒 → the joined basket (`GET /basket` shape).
#### `POST /api/v1/me/basket-invitations/:id/decline` 🔒 → `204` (the inviter is not told).
#### `POST /api/v1/me/basket-invitations/accept` 🔒 `{ "token": "<token>" }`
Accept from an invitation link opened in the app → the joined basket. An unknown,
used, revoked or expired invitation (either accept path) → `404`; a full list →
`422` with `code: "basket_full"`.
### `GET /api/v1/ingredients/search?q=onion` 🔒 — ingredient search, two modes.
   - **default** (`q` only) — USDA-backed search for *creating* a new ingredient /
     basket item (`FoodData.Usda.SearchClient` via `FDC_API_KEY`):
     `{ "data": [ {"fdc_id":169228,"description":"Onion","icon":"🧅","data_type":"…","brand":null} ] }`.
     `icon` is a single emoji derived from the USDA `description` (these aren't DB
     ingredients yet, so there's no species link — see §8 / `Food.SpeciesIcons`).
   - **`&source=local`** — the app's **existing** ingredients (mirrors the web
     ingredient pickers, `Food.IngredientSearch.search_any_language/3`). `q` is
     matched in **whichever language it is typed in** — Greek letters search the
     Greek names, anything else the English names — independent of the request
     locale; `name` comes back in the request locale (§ Language), falling back to
     the English name when there is no verified Greek one. So `q=tomato&lang=el`
     and `q=ντομάτα&lang=en` both find tomato. A Greek `q` also finds everyday
     kitchen words ("χόρτα", "γραβιέρα", "κεφίρ"…) and matches its words in any
     order (7-C); a curated food with no verified Greek name comes back under its
     curated Greek label in `lang=el`. Shape unchanged. Each row carries
     its unit/portion `units` so the client can build an `ingredient_user_meal`
     (§9) the same way the LiveView does:
     ```json
     { "data": [ {
       "id": 412, "name": "Banana", "icon": "🍌",
       "units": [
         {"unit_selection": -88, "measurement_unit_id": null, "ingredient_portion_id": 88, "label": "medium banana"},
         {"unit_selection": 5,   "measurement_unit_id": 5,    "ingredient_portion_id": null, "label": "cup, sliced"},
         {"unit_selection": 1,   "measurement_unit_id": 1,    "ingredient_portion_id": null, "label": "gram"}
       ],
       "default_unit_selection": -88 } ] }
     ```
     `default_unit_selection` is the unit to start the row on — the same one the
     web meal dialog picks: a natural portion named after the food ("1 banana"),
     else a size ("medium") or count portion, else grams (then start the quantity
     at 100). USDA's meaningless "Quantity not specified" portion is no longer
     listed in `units` (an existing meal that uses it still saves).
     `icon` is a single emoji for the ingredient (curator species `icon` override
     → else derived from the English base name — `Food.ingredient_icons`), and is
     **locale-independent** (identical whether `name` is English or Greek).
     `unit_selection` is the signed picker value (see §9 `ingredient_user_meals`):
     positive = `measurement_unit_id`, negative = `-ingredient_portion_id`; "gram"
     is always present as a fallback. `source=local` rows also accept the optional
     `?blueprint_slug=` match enrichment (see §4 Blueprint matching).

     **Localization** (§Language): when the resolved locale is `el`, the local search
     runs against **translated** ingredient names (`Food.IngredientSearch.search_in_language`)
     and each row's `name` is the Greek name — exactly like the calendar meal-form
     picker. Each unit-less portion's `units[].label` is likewise the **translated**
     free-text description when one exists (e.g. `"1 medium banana"` → `"μέτρια
     μπανάνα"`, curated at `/professional/translations/ingredients/:id`); unit-bearing
     options keep their measurement-unit label and gram stays `"gram"`. Like the
     English path, the label's leading quantity is stripped (`"1 μέτρια μπανάνα"` →
     `"μέτρια μπανάνα"`). The response shape is unchanged — only the `label` string
     is localized. For `en` it
     searches/returns the English base names and original portion labels. (The USDA
     default mode is unaffected — it is a create source, always English USDA descriptions.)

---

## 11. Media upload

Recipe / avatar images go to S3 (existing `Mehungry.S3`). Two supported flows:

- **Presigned PUT** (preferred): `POST /api/v1/uploads/presign`
  `{ "kind": "recipe_image", "content_type": "image/jpeg" }` →
  `{ "data": { "upload_id": "recipe_images/tmp/uuid.jpg", "url": "<presigned>", "headers": {…} } }`.
  Client PUTs the binary to `url`, then passes `upload_id` in the create/update body.
  `kind` ∈ `recipe_image | avatar | progress_photo` (the latter for §19 progress
  photos — its `upload_id` goes to `POST /me/progress/photos`).
- **Direct multipart** (fallback): `POST /api/v1/uploads` `multipart/form-data`
  → `{ "data": { "upload_id": "…", "url": "https://…" } }`.

**`kind: "progress_photo"` targets the private bucket.** Body photos are
sensitive media: they are stored in a **private** Supabase bucket (no public
object URL exists). The presign flow is identical, but the multipart response's
`url` is **`null`** for this kind — the client must use only `upload_id` and
read the photo back through the §19 payloads, whose `url` fields are
short-lived signed URLs. The private bucket accepts
`image/jpeg | image/png | image/webp | image/heic` up to 10 MB.

`upload_id` is accepted as `image_upload_id` by **both** `POST /recipes` and
`PUT /recipes/:id` (map it onto an edited recipe to swap its image). The server
resolves the storage object key to a **fully-qualified public URL** before
persisting it as the recipe's `image_url`, so the create/update response (and all
later reads) carries a directly-renderable `https://…` URL — never the bare key.
(An explicit `image_url` in the body is honored as-is.) An upstream storage
failure on either upload flow returns **`502`** with the standard
`{ "errors": … }` envelope (retryable) — never a raw `500`.

---

## 12. Subscriptions & upgrade

The Upgrade screen and profile gating. Backed by `Subscriptions` + `Billing`.

### `GET /api/v1/subscription` 🔒
```json
{ "data": {
  "tier": "free",
  "plans": [
    { "key":"free","name":"Free","price":null,"features":["…"],"recipe_generations":0,"meal_plans":0 },
    { "key":"m3hungry_plus","name":"M3Hungry Plus","price":{"monthly":"€9.99"},"recipe_generations":15,"meal_plans":4 },
    { "key":"pro","name":"Pro","price":{"monthly":"€29.90","yearly":"€290"},"recipe_generations":30,"meal_plans":10,
      "trial_days":30 } ],
  // trial_days (pro only): free days the caller's next pro checkout gets — 30 until the
  // user has ever activated pro through Stripe, then 0 (one free month per user)
  "quota": { "recipe_generations": {"used":0,"limit":0}, "meal_plans": {"used":0,"limit":0} }
  // quota.meal_plans for a confirmed free-tier user = lifetime free trial {"used": <all-time>, "limit": 2};
  // plans[].meal_plans stays the per-month catalog figure (0 for free)
} }
```
### `POST /api/v1/subscription/checkout` 🔒
`{ "plan": "m3hungry_plus", "interval": "monthly" }` →
`{ "data": { "checkout_url": "https://checkout.stripe.com/…" } }`.
For `"plan": "pro"` the checkout starts with a free trial of `trial_days` (30 when
eligible): the card is collected but nothing is charged until the trial ends; the tier
is active immediately with `status: "trialing"`.
The checkout is always charged in **euros**, the currency `GET /subscription` lists
prices in (the web app can also charge in pounds; the API does not).
The mobile client opens the Stripe URL in a web view / in-app browser; the
existing `POST /webhooks/stripe` webhook activates the tier. (Native IAP is a
later consideration — out of scope for MVP.)
### `POST /api/v1/subscription/portal` 🔒 → Stripe billing portal URL (manage/cancel).

---

## 17. Feedback

The mobile mirror of the `/feedback` LiveView (`MehungryWeb.FeedbackLive`).
Backed by the `Feedback` context; reuses `Feedback.create_feedback/1` (the exact
function the LiveView calls) so validation lives in one place.

### `POST /api/v1/feedback` 🔓
Public with optional auth. When a bearer token is sent the feedback is attributed
to the caller (`user_id` + the account email is used, overriding any `email` in
the body — same as the LiveView). Anonymous callers may include an optional
`email` for a reply.

Request:
```json
{ "message": "Love the app — a dark mode would be great.", "email": "you@example.com" }
```
- `message` **required**, 10–2000 chars.
- `email` optional (ignored/overridden when authenticated); must look like an email.

Response `201`:
```json
{ "data": {
  "id": 42,
  "message": "Love the app — a dark mode would be great.",
  "email": "you@example.com",
  "user_id": null,
  "submitted_at": "2026-10-12T14:30:00Z"
} }
```
Validation failures return `422` with the standard `errors.fields` envelope
(e.g. `{ "errors": { "detail": "Validation failed", "fields": { "message": ["should be at least 10 character(s)"] } } }`).

---

## 18. My nutritionist (client-facing)

The consumer side of the client↔nutritionist relationship — the mobile mirror of
the **"My nutritionist" hub** (`MehungryWeb.MyNutritionistLive.Index` at
`/my-nutritionist`), the public nutritionist **directory + profile**
(`PublicNutritionistLive.{Index,Show}`), the shared **booking** component
(`AppointmentBookingComponent`), the embedded **messages** thread
(`MessagesComponent`), the per-nutritionist **onboarding questionnaire**
(`ClientOnboardingLive`), and the client's own **"My progress"** chart on
`/profile`. This is distinct from the **nutritionist portal** (§14) — that is the
pro persona viewing *their* clients; this is any logged-in user viewing *their*
nutritionist. All endpoints delegate to `Mehungry.Professionals` (plus
`Mehungry.Onboarding` for the questionnaire); nothing here is pro-gated.

> **Two different links.** "Who is my nutritionist" is the one-per-client
> `TutorClientAssignment` (`Professionals.get_assignment_for_client/1`), **not**
> the nutritionist-owned clinical `ProfessionalClient` file. A client has at most
> one assignment. Consultation-note **bodies/to-dos are never exposed to the
> client** — only note-derived *measurements* reach them, via `GET /me/progress`.

Suggested modules: `Api.V1.MyNutritionistController` (hub, disconnect, messages,
progress, clinical-data consent), `Api.V1.NutritionistDirectoryController` (public directory/profile/
slots/articles), `Api.V1.AppointmentController` (client appointments), and
`Api.V1.ClientOnboardingController` (questionnaire). Reuse the existing
`Api.V1.InvitationController` for `/me/invitations`.

### Discovery — directory & public profile

#### `GET /api/v1/nutritionists` 🔓 — directory
Mirrors `PublicNutritionistLive.Index`. Filters `?city=`, `?q=` (free text),
`?topic=` (one of the specialty codes below), `?language=` (ISO 639-1, e.g. `el`) and
`?mode=` (`in_person` | `online`); unknown values are ignored; paginated (§1.3).
Profiles with a blank or placeholder bio ("test", "asdf"…) are not listed, nor (5-I,
2026-12-09) ones whose `specialization` doesn't say dietitian / nutritionist (English or Greek)
or that state no credential (`degree`, `licence_number` or `registration_body`). Delegates to `Professionals.list_public_professionals/1` (only
`is_public` rows whose owner's Pro subscription hasn't ended — a lapsed nutritionist is
left out here, `GET /nutritionists/:slug` and its sub-routes answer 404, and booking them
via `POST /appointments` answers 404 too; see `Professionals.listable_profiles_query/0`).
`cities` is the distinct-city filter list
(`list_professional_cities/0`) so the client can build the city dropdown.
```json
// 200
{ "data": [
    { "professional_id": 88, "slug": "maria-k", "display_name": "Maria K.",
      "specialization": "Clinical dietitian", "bio": "Short bio…",
      "photo_url": "https://…", "city": "Rethymno", "region": "Crete", "handle": "mariak",
      "specialties": ["blood_sugar", "digestion"], "languages": ["el", "en"],
      "consults_in_person": true, "consults_online": true }
  ],
  "meta": { "page": 1, "page_size": 20, "has_more": false },
  "cities": ["Athens", "Rethymno", "Thessaloniki"] }
```

#### `GET /api/v1/nutritionists/:slug` 🔓 — public profile
Mirrors `PublicNutritionistLive.Show`. Resolves via
`Professionals.get_public_professional_by_slug/1`; `404` if unknown or not public.
Serializes the full `ProfessionalProfile` plus the bookable **services**
(`list_active_services/1`, intro first) and a short **articles** list
(`list_published_articles_for_profile/1`). `payments_enabled` is
`consultation_payments_enabled?/0 && profile.payable?` — the client uses it to
know whether booking a paid service will require card authorization. When it is
`false`, show paid services' prices as **"pay at the practice"** (as the web profile does).
**`booking_fee_eur` (added 2026-12-12, additive):** on each paid service, our platform fee on
its price (5% + €0.50, e.g. `"€3.00"` on `"€50.00"`; `null` when free) — the part a client who
cancels early enough does not get back.

**`cancellation_policy` (added 2026-12-21, outside review D-12, additive):** the nutritionist's
cancellation rule for sessions paid online — `{ "key": "flexible" | "standard" | "strict",
"full_refund_hours": 24, "half_refund_hours": 4 }` (flexible 12/2, standard 24/4 — the default —,
strict 48/12). When `payments_enabled`, show it at the booking step as the web does, **building
the sentence from these numbers, never from literals**: "If you cancel
{full_refund_hours}h or more before, you get everything back except the {booking_fee_eur}
booking fee; between {half_refund_hours} and {full_refund_hours}h before, half; under
{half_refund_hours}h or for a no-show, nothing." Send `key` back as `cancellation_policy` on
`POST /me/appointments` (below).

**Practice + credentials (added 2026-12-06, P2-07, additive):** `specialties` — codes from
the waitlist topic vocabulary `weight | blood_sugar | pcos | cholesterol_heart | digestion | kidney |
pregnancy | food_allergies | sports | healthy_eating` (label them client-side; `pcos` added
2026-12-09, 5-I); `languages` —
ISO 639-1 codes (show each in its own language: `el` → "Ελληνικά"); `consults_in_person` /
`consults_online` booleans; `degree`, `licence_number`, `registration_body`,
`registration_number` — self-declared strings or `null`. The directory entries carry
`specialties`, `languages`, `consults_in_person`, `consults_online` too.
```json
// 200
{ "data": {
  "professional_id": 88,
  "slug": "maria-k",
  "handle": "mariak",
  "display_name": "Maria K.",
  "specialization": "Clinical dietitian",
  "bio": "Short bio…",
  "photo_url": "https://…",
  "education": "…", "scientific_contributions": "…", "professional_achievements": "…",
  "city": "Rethymno", "region": "Crete", "office_address": "…",
  "phone": "+30…", "contact_email": "maria@…", "website_url": "https://…",
  "timezone": "Europe/Athens",
  "slot_minutes": 60,
  "payments_enabled": true,
  "cancellation_policy": { "key": "standard", "full_refund_hours": 24, "half_refund_hours": 4 },
  "services": [
    { "id": 5, "kind": "intro",   "name": "Free intro call", "description": "…", "price_eur": null,      "booking_fee_eur": null, "duration_minutes": 15, "session_count": 1 },
    { "id": 7, "kind": "session", "name": "Follow-up",       "description": "…", "price_eur": "€40.00",  "booking_fee_eur": "€2.50", "duration_minutes": 60, "session_count": 1 }
  ],
  "articles": [ { "slug": "iron-rich-foods", "title": "Iron-rich foods", "published_at": "2026-09-01T00:00:00Z" } ]
} }
```

#### `GET /api/v1/nutritionists/:slug/slots` 🔓 `?from=2026-11-07&to=2026-12-07&service_id=7`
The booking calendar's open slots. Delegates to
`Professionals.available_slots/4` (defaults `from`=today, `to`=today+30; past,
booked, Google-busy, public-holiday and day-off slots already removed).
**`service_id` (optional, added 2026-12-06, P2-08):** the slots are as long as that
service (`slot_minutes` then echoes its duration — 15 for the intro); without it they
use the profile's default length. Re-fetch when the client picks another service.
Booking a start listed without `service_id` still works when the service fits.
The free intro is optional and off by default, so it is often absent from `services`. Slots are **UTC** ISO-8601 — the
client groups them by date and renders them in the profile `timezone`.
```json
// 200
{ "data": {
  "timezone": "Europe/Athens",
  "slot_minutes": 60,
  "services": [ { "id": 5, "kind": "intro", "name": "Free intro call", "price_eur": null, "duration_minutes": 15 } ],
  "slots": [ "2026-11-10T12:00:00Z", "2026-11-10T13:00:00Z", "2026-11-11T09:00:00Z" ]
} }
```

#### `GET /api/v1/nutritionists/:slug/articles` 🔓 → list (as in the profile `articles` field)
#### `GET /api/v1/nutritionists/:slug/articles/:article_slug` 🔓 — full article
Mirrors `PublicNutritionistLive.Article`. Delegates to
`get_published_article_by_slug/1` (verifies the article's profile slug matches the
URL slug; `404` on draft/unknown). Returns ordered paragraphs (each with optional
image) and the numbered references (PubMed studies / species / compounds /
diseases). Read-only. References are deduped and numbered in first-encounter order
across all paragraphs (same numbering the web uses for inline markers); each
paragraph carries the `reference_numbers` that cite it.
```json
// 200
{ "data": {
  "slug": "iron-rich-foods",
  "title": "Iron-rich foods",
  "summary": "…",
  "cover_image_url": "https://…",
  "published_at": "2026-09-01T00:00:00Z",
  "paragraphs": [
    { "position": 0, "heading": "Why iron matters", "body": "…",
      "image_url": "https://…", "image_caption": "…", "reference_numbers": [1, 2] }
  ],
  "references": [
    { "number": 1, "type": "study",   "citation": "Dietary iron absorption · PMID 12345678", "url": "https://pubmed.ncbi.nlm.nih.gov/12345678" },
    { "number": 2, "type": "species", "citation": "Spinacia oleracea", "url": null }
  ]
} }
```
`type` ∈ `study | species | compound | condition`; `url` is the PubMed link for
`study` references, `null` otherwise.

### The hub — connected nutritionist

#### `GET /api/v1/me/nutritionist` 🔒 — the hub payload
Mirrors `MyNutritionistLive.Index`. `connected` + the profile **preview** come
from `get_assignment_for_client/1` → `get_professional_profile/1` (the assignment
preloads only the `:professional` user, so the profile is fetched separately).
Always includes `pending_invitations` (so the unconnected empty state can still
show an invitation banner) and `unread_messages`
(`count_unread_messages_for/1`).

`connected` reflects the **assignment**, not the profile: if the assigned
nutritionist has no `ProfessionalProfile` row yet (same "connected, no public
profile" state the web hub renders), `connected` is still `true` and
`nutritionist` is a reduced preview built from the professional `User` —
`slug`/`handle`/`specialization`/`bio`/`city` are `null`, `payments_enabled` is
`false`, `display_name`/`photo_url` come from the user. The same fallback applies
to each `pending_invitations[].professional`. `pending_invitations[].questionnaire`
is `true` when the nutritionist sent their questionnaire with the invitation
(D-6): after accepting, send the client to the questionnaire
(`GET /api/v1/nutritionists/:professional_id/onboarding`, consent first) — the website does this
on its own.
```json
// 200 — connected
{ "data": {
  "connected": true,
  "nutritionist": {
    "professional_id": 88, "slug": "maria-k", "handle": "mariak",
    "display_name": "Maria K.", "specialization": "Clinical dietitian",
    "bio": "Short bio…", "photo_url": "https://…", "city": "Rethymno",
    "timezone": "Europe/Athens", "payments_enabled": true
  },
  "unread_messages": 2,
  "pending_invitations": [],
  "consent": { "granted": true, "version": "2026-11", "granted_at": "2026-11-05T09:30:00Z" }
} }
// 200 — unconnected (empty state; directory is at GET /api/v1/nutritionists)
{ "data": {
  "connected": false,
  "nutritionist": null,
  "unread_messages": 0,
  "pending_invitations": [
    { "id": 12, "inserted_at": "2026-11-01T10:00:00Z", "questionnaire": false,
      "professional": { "professional_id": 88, "slug": "maria-k", "display_name": "Maria K.", "photo_url": "https://…" } }
  ],
  "consent": null
} }
```

#### `DELETE /api/v1/me/nutritionist` 🔒 — disconnect → `204`
The client ends their own link (`unassign_nutritionist/1`, confirm-gated in the
UI). `404` if not currently connected. The hub then falls back to the unconnected
state.

### Clinical-data consent (GDPR Art. 9)

Processing a client's **special-category health data** — their onboarding
questionnaire answers and the body measurements shown in "My progress" — requires
the client's **explicit consent** under GDPR Art. 9(2)(a). The mobile client gates
its entire clinical surface on this; the server **enforces** it (below) so the data
cannot be read or written without a lawful basis.

Consent is recorded per **user** (independent of the assignment — a client may
consent at the moment they accept an invitation, and consent survives a
disconnect/reconnect). Keep an audit trail: `version`, `granted_at`, `user_id`,
and `withdrawn_at`. Suggested storage: an append-only `clinical_consents` row per
grant (withdrawal sets `withdrawn_at` rather than deleting, preserving history).
Suggested context (`Mehungry.Professionals`): `current_clinical_consent/1`,
`grant_clinical_consent/2`, `withdraw_clinical_consent/1`.

The **current consent version** is a server constant
(`@clinical_consent_version "2026-11"`, mirrored client-side as
`CLINICAL_CONSENT_VERSION`). Bump it to force a re-consent when the consent copy
materially changes — a stored consent at an older version is treated as absent.

The hub's `consent` field is the user's **active** consent **at the current
version**, or `null` when none exists / it was withdrawn / it is stale:
```json
"consent": { "granted": true, "version": "2026-11", "granted_at": "2026-11-05T09:30:00Z" }
```

#### `POST /api/v1/me/nutritionist/consent` 🔒 — grant
`grant_clinical_consent(current_user, version)`. Records explicit consent at the
given version. Idempotent — re-granting an already-active consent returns `200`
with the existing record. Does **not** require a connected nutritionist.
```json
// request
{ "version": "2026-11" }
// 200
{ "data": { "consent": { "granted": true, "version": "2026-11", "granted_at": "2026-11-05T09:30:00Z" } } }
// 422 — version ≠ the current server version (stale client; prompt an app update)
{ "errors": { "detail": "consent_version_mismatch" } }
```

#### `DELETE /api/v1/me/nutritionist/consent` 🔒 — withdraw → `204`
`withdraw_clinical_consent(current_user)` (sets `withdrawn_at`). Withdrawal is as
easy as granting (Art. 7(3)) and is **idempotent** — `204` even with no active
consent. Withdrawal does **not** delete measurements the nutritionist already
recorded (those live on the nutritionist's own clinical file, §14); it stops
further in-app sharing and re-gates the endpoints below. A client wanting erasure
asks the nutritionist or deletes their account (`DELETE /me`).

#### Consent enforcement on clinical endpoints
Without an active consent at the current version, the health-data endpoints return
`403`:
```json
// 403
{ "errors": { "detail": "consent_required" } }
```
- `GET /api/v1/me/progress` — `403` (never return body measurements without a
  lawful basis). This is distinct from the empty-`history` `200` a **consented**
  user with no records yet receives.
- `GET` **and** `PUT /api/v1/nutritionists/:professional_id/onboarding` — `403`
  (the questionnaire returns/collects the client's health answers).

A compliant client never hits these `403`s (it gates on the hub `consent` field);
enforcement is defense-in-depth for direct API callers and for a session whose
consent was withdrawn on another device.

### Invitations (from a nutritionist)

Already implemented (`Api.V1.InvitationController`, router `/me/invitations`).
Documented here as the home of the client-facing surface (§14 only referenced
them). The pending list is also embedded in the hub payload above.

#### `GET /api/v1/me/invitations` 🔒 → `list_pending_invitations_for_client/1`
Each row: `{ id, status, message, questionnaire, professional: { id, alias } }`.
`questionnaire` (boolean) is `true` when the nutritionist sent their questionnaire
with the invitation (D-6, "Invite and send questionnaire"). `alias` is the
nutritionist's name (`Professionals.professional_name/1`: the professional profile's
display name, then the account's names; "Your nutritionist" when none). It is never
their login email (8-A).
#### `POST /api/v1/me/invitations/:id/accept` 🔒 — `accept_invitation/2` → creates the assignment. `{ "data": { "connected": true, "nutritionist": { … } } }`.
#### `POST /api/v1/me/invitations/:id/decline` 🔒 — `decline_invitation/2` → `204`.

An invitation also arrives in real time as a `user:<id>` channel `notification`
of `type: "invitation"` (§13) and as an OS push.

### Appointments (client side)

#### `GET /api/v1/me/appointments` 🔒
`list_appointments_for_client/1` (newest first; preloads payment/service/
professional). Not paginated — a client's appointment history is small.
```json
// 200
{ "data": [
  {
    "id": 501,
    "status": "accepted",                       // requested|accepted|declined|cancelled|no_show
    "title": "Follow-up consultation",
    "notes": "high protein week",
    "scheduled_at": "2026-11-10T12:00:00Z",     // UTC
    "ends_at": "2026-11-10T13:00:00Z",
    "timezone": "Europe/Athens",                // render in the nutritionist's zone (e.g. 14:00 EET)
    "meeting_url": "https://meet.google.com/…", // null until accepted / for non-online
    "modality": "online",                       // "in_person" | "online" | null (older rows; P2-09)
    "cancellable": true,                        // status in [requested, accepted] AND in the future
    "cancellation_refund_cents": 4000,          // refund if cancelled NOW (tiered); an uncaptured hold → the full amount; null if free/none
    "cancellation_policy": { "full_refund_hours": 24, "half_refund_hours": 4 }, // the rule THIS booking was made under (D-12); null when there is no payment
    "reschedulable": true,                      // the client may move it now (PATCH below)
    "reschedules_left": 2,                      // moves the client still has (2 at most)
    "reschedule_blocked": null,                 // why not, when reschedulable is false: "not_reschedulable" | "too_late" | "reschedule_limit_reached" | "card_payment"
    "professional": { "professional_id": 88, "slug": "maria-k", "display_name": "Maria K.", "photo_url": "https://…" },
    "service": { "id": 7, "kind": "session", "name": "Follow-up", "price_eur": "€40.00", "duration_minutes": 60 },
    "payment": { "status": "authorized", "amount_cents": 4000, "currency": "eur", "refunded_amount_cents": 0 }
  }
] }
```
**`scheduled_at`/`ends_at`** are stored as naive UTC and serialized with a `Z`
suffix; always pair with `timezone` for display. **`payment`** is `null` for
request-only (free / payments-off) bookings.
**`cancellation_policy`** (added 2026-12-21, D-12) is the booking's own rule: the hours stored
when the client booked (or the platform 24/4 for older bookings). It does not change when the
nutritionist changes their setting — use it, not the profile's, to explain a cancellation.

#### `GET /api/v1/me/appointments/:id` 🔒 — `get_appointment_for_client/2` (tenant-scoped; `404` cross-tenant). Same shape.

#### `POST /api/v1/me/appointments` 🔒 — book
The booking wizard's "confirm". Delegates to `request_appointment/4`
(`professional_id`, `client_id = current_user.id`, `scheduled_at`, opts). Validate
the slot is still open (it re-derives `available_slots`).
```json
// request
{ "professional_id": 88,
  "scheduled_at": "2026-11-10T12:00:00Z",
  "service_id": 7,
  "title": "Follow-up consultation",
  "notes": "high protein week",
  "modality": "online",          // optional: "in_person" | "online" (P2-09)
  "cancellation_policy": "standard", // the profile's cancellation_policy.key the app showed (D-12)
  "success_url": "mehungry://my-nutritionist?booking=success",
  "cancel_url":  "mehungry://my-nutritionist?booking=cancelled" }
// 201 — free / request-only (nothing to pay yet; status "requested")
{ "data": { "appointment": { "id": 501, "status": "requested", … }, "checkout_url": null } }
// 201 — paid service: client MUST open checkout_url to AUTHORIZE (hold) the card.
//        The hold is only captured when the nutritionist accepts (manual capture).
{ "data": { "appointment": { "id": 501, "status": "requested", … },
            "checkout_url": "https://checkout.stripe.com/…" } }
// 422 — the slot was taken between loading and confirming
{ "errors": { "detail": "slot unavailable" } }
// 400 — malformed professional_id or scheduled_at
// 404 — professional_id resolves to no public profile
// 502 — a paid-booking Stripe Checkout session could not be created (retryable)
// 409 — a paid booking whose nutritionist's cancellation rule is not the one sent (D-12); nothing booked
{ "errors": { "detail": "This nutritionist's cancellation rule is different from the one shown. Update the app, or book on the website.",
              "code": "cancellation_policy_changed" } }
```
- `cancellation_policy` optional (added 2026-12-21, D-12) — the `key` of the profile's
  `cancellation_policy` the app showed before the client paid. **Omitted = `"standard"`**
  (what builds without this field show: the fixed 24h / 4h sentence). Checked only when the
  booking will be **paid** (a `checkout_url` would be returned): if it differs from the
  nutritionist's current rule the request is refused with `409` and
  `errors.code: "cancellation_policy_changed"` — nothing is booked or charged; re-fetch the
  profile, show the new rule and let the client confirm again. Free / request-only bookings
  are never refused for this. `errors.detail` is translated to the request's language.
- `modality` optional (added 2026-12-06, P2-09) — honoured only when the nutritionist
  offers it (profile `consults_in_person` / `consults_online`); otherwise, and when
  omitted, the booking gets the practice's first offered mode (in person unless the
  practice is online-only). Offer the choice only when the profile has both flags.
- `service_id` optional — omit for the free intro / request-only. A paid
  `checkout_url` is returned only when `consultation_payments_enabled?()` AND the
  profile is Stripe-onboarded (`payable?`) AND the service is chargeable AND both
  `success_url`/`cancel_url` are supplied; otherwise the booking is request-only.
- `success_url`/`cancel_url` are the deep links Stripe redirects back to; the hub
  reads `?booking=success|cancelled`.
- Usually nothing is confirmed on booking — the nutritionist still accepts/declines,
  and a `requested` email fires to the nutritionist (`AppointmentMailerWorker`).
- **Instant booking (added 2026-12-06, Phase 4):** when the nutritionist has turned
  on `instant_booking_returning` and the caller is a **returning client** (already
  their client, or had an accepted appointment that has started), a booking with no
  `checkout_url` comes back **already confirmed**: `"status": "accepted"` in the 201.
  The client gets the `accepted` email with the `.ics`; the nutritionist a `booked`
  email. Show "You're booked" instead of "Request sent" when `status == "accepted"`.
  Paid bookings are never instant.

#### `GET /api/v1/me/appointments/:id/reschedule_slots` 🔒 — free times to move to
*(added 2026-12-20, outside review C-5)* The times the client can move **this** appointment
to: `Professionals.client_reschedule_slots/3` — the slot engine of
`GET /nutritionists/:slug/slots`, for the appointment's own length. Query: `from`, `to`
(ISO dates; default today → +30 days on the practice's clock; at most 30 days per call).
The appointment's current time is never in the list.
`404` cross-tenant; `422` with the reason below when the appointment cannot be moved.
```json
// 200
{ "data": { "duration_minutes": 60, "timezone": "Europe/Athens",
            "slots": ["2026-11-12T08:00:00Z", "2026-11-12T09:00:00Z"] } }
```

#### `PATCH /api/v1/me/appointments/:id` 🔒 — move to another time
*(added 2026-12-20, outside review C-5)* Body `{ "scheduled_at": "2026-11-12T09:00:00Z" }`
(UTC, one of the slots above). Delegates to
`Professionals.reschedule_appointment_by_client/3` — the same function as the web hub; it
also tells the nutritionist (notification + email), so the client sends nothing else.
Returns `200` with the appointment (same shape as `GET`).

- A **confirmed** appointment comes back as `status: "requested"`: the nutritionist has to
  accept the new time, and can decline it. The old time is released at once — say so before
  the client confirms. A request not answered within 48 hours of the move lapses
  (`appointment_request_expired`).
- It stays `"accepted"` when the nutritionist lets returning clients book instantly and this
  client qualifies; the client then gets the confirmation email with a new `.ics`.
- A **pending** request stays `"requested"`.
- The length is kept (`ends_at` moves with `scheduled_at`); `reschedules_left` goes down by one.

Rules — show or hide the action from `reschedulable` / `reschedule_blocked`; the server
checks again:

| `422` `errors.detail` | `reschedule_blocked` | Meaning |
|---|---|---|
| `not reschedulable` | `not_reschedulable` | Not a pending or confirmed appointment (declined, cancelled, no-show), or the nutritionist no longer takes bookings. |
| `too late` | `too_late` | It starts in less than 24 hours (or has started). |
| `reschedule limit reached` | `reschedule_limit_reached` | The client has already moved it twice. |
| `card payment` | `card_payment` | It has an online payment (`payment` is not null). The client asks the nutritionist to change the time. |
| `slot unavailable` | — | The time is not free (taken meanwhile, outside the opening hours, a day off), or it is the current time. Reload the slots. No move is used up. |

`errors.detail` is translated to the request's language like other `422` details, so match
on the status and on `reschedule_blocked`, not on the text. `400` for a missing or malformed
`scheduled_at`; `404` cross-tenant. A build that does not know these endpoints sees a moved
appointment simply as `requested` again.

#### `DELETE /api/v1/me/appointments/:id` 🔒 — cancel
**`502 refund_failed`** (added 2026-12-12): Stripe refused the refund on a paid booking — the
appointment is **left booked** (nothing changed); show the message and let the client retry.
`cancel_appointment/1` with the **tiered client refund** of the booking's own rule
(`cancellation_policy` on the appointment, D-12; 24h / 4h for older bookings):
`full_refund_hours` or more before → everything except the platform fee (5% + €0.50,
since 2026-12-12), `half_refund_hours`–`full_refund_hours` → 50% (capped at amount − fee),
under `half_refund_hours` → 0%; previewed by `client_cancellation_refund_cents/1`, so
`cancellation_refund_cents` on a paid booking is less than the price even far ahead —
show it as "€X of €Y"). An uncaptured hold is still released in full.
`404` cross-tenant; `422` if the appointment is not cancellable (already
cancelled/declined/past). Returns the refund actually applied so the client can
confirm it.
```json
// 200
{ "data": { "id": 501, "status": "cancelled", "refund_cents": 4000 } }
```

### Messages (client ↔ nutritionist thread)

The embedded hub thread (`MessagesComponent`) — there is no standalone page. All
three resolve the connected nutritionist via `get_assignment_for_client/1`; `404`
when unconnected.

#### `GET /api/v1/me/nutritionist/messages` 🔒 → `list_messages/2`
```json
// 200
{ "data": {
  "nutritionist": { "professional_id": 88, "display_name": "Maria K." },
  "messages": [
    { "id": 9, "body": "Welcome aboard!", "from_me": false, "sender_user_id": 88, "read_at": "2026-11-02T08:00:00Z", "inserted_at": "2026-11-01T18:00:00Z" },
    { "id": 10, "body": "Thanks!",        "from_me": true,  "sender_user_id": 49, "read_at": null,                    "inserted_at": "2026-11-01T18:05:00Z" }
  ]
} }
```
`from_me` = `sender_user_id == current_user.id`.
#### `POST /api/v1/me/nutritionist/messages` 🔒 `{ "body": "Thanks!" }` — `send_message/4` → `201` with the created message.
#### `POST /api/v1/me/nutritionist/messages/read` 🔒 — `mark_thread_read/3` → `204`.
Also marks the caller's unread `message` notification for this thread (§13) as read, so
the inbox badge clears without opening the inbox. Re-fetch `GET /me/notifications/unread_count`
afterwards; no channel event is sent for it.

### Onboarding questionnaire

The per-nutritionist intake form a client fills (`ClientOnboardingLive`). Keyed by
`:professional_id`. Open to that nutritionist's client: the user is **connected**
to them, or the nutritionist already keeps a `ProfessionalClient` file for the user
(`Professionals.questionnaire_access/2`); `404` otherwise. A newly connected client
can therefore read and answer before the nutritionist has started a file — `GET`
then returns the questions with no answers, and the first `PUT` creates the file.
Answers persist against that file (`subject_type: "professional_client"`) and
surface to the nutritionist on the client file. Prompts/options localize via `Accept-Language`.

#### `GET /api/v1/nutritionists/:professional_id/onboarding` 🔒
Loads `Onboarding.list_client_questions/1` (the nutritionist's active questions,
seeded on first use, **without** the clinician-only ones — `audience: "clinician"`,
e.g. "Observations", are never sent to the client, 5-F), merged with the user's
existing `get_answers/2`. `PUT` likewise only stores answers to those questions.
No shape change: a clinician-only question is simply absent. The template's
"Smoking" and "Alcohol" are now `single_choice` and "Age" a `number` value. Requires an
active clinical-data consent — `403 { "errors": { "detail": "consent_required" } }`
otherwise (see "Clinical-data consent").
```json
// 200
{ "data": { "questions": [
  { "id": 3, "prompt": "What is your typical breakfast?", "type": "value",
    "value_kind": "text", "required": true, "position": 0, "options": [],
    "answer": { "value_text": "Oats", "selected_options": [] } },
  { "id": 4, "prompt": "Any intolerances?", "type": "multi_choice",
    "required": false, "position": 1,
    "options": [ { "key": "gluten", "label": "Gluten" }, { "key": "lactose", "label": "Lactose" } ],
    "answer": { "value_text": null, "selected_options": ["gluten"] } }
] } }
```
`type` ∈ `value | single_choice | multi_choice`; `value_kind` ∈ `text | number`
(only for `value`). `answer` is `null` when unanswered.

#### `PUT /api/v1/nutritionists/:professional_id/onboarding` 🔒
`Onboarding.upsert_answers("professional_client", record.id, answers, questions)`.
Keys are question ids; `value_text` for value questions, `selected_options` for
choice questions. Requires an active clinical-data consent —
`403 { "errors": { "detail": "consent_required" } }` otherwise.
A save writes a "questionnaire answers changed" line, by the client, in the access log
the nutritionist reads on the client file (web only); the response is unchanged.
```json
// request
{ "answers": {
  "3": { "value_text": "Oats and coffee" },
  "4": { "selected_options": ["gluten"] }
} }
// 200 — same shape as GET
```

### My progress (measurements)

#### `GET /api/v1/me/progress` 🔒
The client's own progress dashboard (the `/profile` "My progress" chart). Aggregates
measurements **across every nutritionist** who keeps a file for the user —
`measurement_history_for_user/1` (merged intakes + consultation-note visits) +
`measurement_context_for_user/1` (reference values for goal lines) +
`measurement_metrics/0` (metric list / display order). This is the **only**
client-visible view of consultation data; note bodies/to-dos are never included.
Requires an active clinical-data consent — `403 { "errors": { "detail":
"consent_required" } }` otherwise (distinct from the empty-`history` `200` a
consented user with no records yet receives; see "Clinical-data consent").
```json
// 200
{ "data": {
  "metrics": [
    { "key": "weight_kg", "label": "Weight", "unit": "kg" },
    { "key": "body_fat_percentage", "label": "Body fat", "unit": "%" },
    { "key": "waist_cm", "label": "Waist", "unit": "cm" },
    { "key": "glutes_cm", "label": "Hip", "unit": "cm" },
    { "key": "waist_hip_ratio", "label": "Waist-to-hip ratio", "unit": null },
    { "key": "muscle_mass_kg", "label": "Muscle mass", "unit": "kg" },
    { "key": "arm_cm", "label": "Mid-upper arm", "unit": "cm" },
    { "key": "thigh_cm", "label": "Thigh", "unit": "cm" },
    { "key": "calf_cm", "label": "Calf", "unit": "cm" },
    { "key": "bmi", "label": "BMI", "unit": null },
    { "key": "bmr_kcal", "label": "BMR", "unit": "kcal" },
    { "key": "bp_systolic", "label": "Blood pressure (systolic)", "unit": "mmHg" },
    { "key": "bp_diastolic", "label": "Blood pressure (diastolic)", "unit": "mmHg" },
    { "key": "hands_cm", "label": "Hands", "unit": "cm" },
    { "key": "feet_cm", "label": "Feet", "unit": "cm" }
  ],
  "context": { "height_m": 1.75, "sex": "male", "ideal_weight_kg": 72.0 },
  "history": [
    { "date": "2026-09-01", "source": "intake", "weight_kg": 80.0, "body_fat_percentage": 22.0,
      "waist_cm": 90.0, "muscle_mass_kg": null, "hands_cm": null, "glutes_cm": null, "feet_cm": null,
      "bmi": 26.1, "bmr_kcal": 1700 },
    { "date": "2026-10-01", "source": "visit",  "weight_kg": 78.5, "body_fat_percentage": 21.0,
      "waist_cm": 88.0, "muscle_mass_kg": 34.0, "hands_cm": 19.0, "glutes_cm": 98.0, "feet_cm": 25.0,
      "bmi": 25.6, "bmr_kcal": 1680 }
  ]
} }
```
`source` ∈ `intake | visit`. Any metric may be `null` for a given row. *(2026-12-06, P2-06 —
additive: `glutes_cm` is now labelled "Hip" (same key, same values); new keys `waist_hip_ratio`
(computed waist ÷ hip, no unit), `arm_cm`, `thigh_cm`, `calf_cm`; `hands_cm`/`feet_cm` moved to the
end of the list. Clients should render `metrics` in the order given and skip metrics with no
values.)* *(2026-12-10, 6-H — additive: new keys `bp_systolic` / `bp_diastolic` (integer mmHg, from
visits; `null` on intake rows), after `bmr_kcal`.)* Returns an
empty `history` (not `404`) when the user has no nutritionist records.

### Router additions

```elixir
# public (:api_v1 — optional auth)
get("/nutritionists", NutritionistDirectoryController, :index)
get("/nutritionists/:slug", NutritionistDirectoryController, :show)
get("/nutritionists/:slug/slots", NutritionistDirectoryController, :slots)
get("/nutritionists/:slug/articles", NutritionistDirectoryController, :articles)
get("/nutritionists/:slug/articles/:article_slug", NutritionistDirectoryController, :article)

# authenticated (:api_v1_auth)
get("/me/nutritionist", MyNutritionistController, :show)
delete("/me/nutritionist", MyNutritionistController, :disconnect)
get("/me/nutritionist/messages", MyNutritionistController, :messages)
post("/me/nutritionist/messages", MyNutritionistController, :send_message)
post("/me/nutritionist/messages/read", MyNutritionistController, :read_messages)
get("/me/progress", MyNutritionistController, :progress)
post("/me/nutritionist/consent", MyNutritionistController, :grant_consent)
delete("/me/nutritionist/consent", MyNutritionistController, :withdraw_consent)

get("/me/appointments", AppointmentController, :index)
get("/me/appointments/:id", AppointmentController, :show)
post("/me/appointments", AppointmentController, :create)
get("/me/appointments/:id/reschedule_slots", AppointmentController, :reschedule_slots)
patch("/me/appointments/:id", AppointmentController, :update)
delete("/me/appointments/:id", AppointmentController, :cancel)

get("/nutritionists/:professional_id/onboarding", ClientOnboardingController, :show)
put("/nutritionists/:professional_id/onboarding", ClientOnboardingController, :update)
# /me/invitations already wired (InvitationController)
```
(`/nutritionists/:slug` matches one segment and `/nutritionists/:professional_id/onboarding`
two, so they don't collide; the former is public, the latter authenticated.)

---

## 19. Self-tracking progress journal

The user's **own** progress journal (`Mehungry.Progress`, mirroring the
`/profile?tab=progress` web tab): personal goals, chosen metrics, dated diary
entries, body photos, and "start over" — for users **with or without** a
nutritionist. Distinct from §18's `GET /api/v1/me/progress` (the flat,
nutritionist-recorded measurement history), which is **unchanged**; the §19
routes all live under `/me/progress/…` subpaths.

**Periods.** Progress is organised into **periods** identified by date range
(`started_on`..`ended_on`; `ended_on: null` = active). A user has exactly one
active period (server-enforced). Two kinds:

- `"self"` — the user logs their own entries against their goals (`self_logging: true` while active).
- `"nutritionist_aligned"` — opened **automatically** when the user is assigned a
  nutritionist (accepting an invitation): the previous period is closed, self-logging
  pauses, and this period's `history` is fed by the nutritionist's measurements
  (`source: intake | visit`). On unassignment it closes and a fresh `"self"` period
  opens. The client should surface this state ("your nutritionist tracks your
  progress now; your earlier history is saved under past periods").

**Photo privacy (breaking semantics vs. the first §19 draft).** Progress
photos live in a **private** storage bucket. Every photo `url` in §19 payloads
(`photos[].url`, `photo_markers[].url`, `comparison.*.url`) is an **ephemeral
signed URL valid ~1 hour** — render it, but **never cache/persist it long-term**
(re-fetch the endpoint instead; an expired URL returns 400). A photo is visible
only to its owner unless the owner creates an explicit, revocable **share
link** (`POST /me/progress/photos/:id/share` → `share_url`, a stable public
`https://<host>/shared/photos/<token>` that 302s to a fresh short-lived signed
URL on every hit; `DELETE …/share` revokes it immediately), or shares it with
their **own nutritionist** (`POST /me/progress/photos/:id/nutritionist_share`,
below — only that nutritionist sees it, on the web client file, with ~10-min
signed URLs; it needs the §18 health-data consent). Every photo object carries
`shared_with_nutritionist` (boolean; `false` when the user has no
nutritionist).

**Metrics.** Selectable `tracked_metrics` ⊆
`weight_kg | waist_cm | body_fat_percentage | muscle_mass_kg`. `bmi` and
`bmr_kcal` are **derived server-side** from the period's `height_m`/`sex`/`age`
snapshot (BMI needs height; BMR needs sex+age+height) — never sent by the client.
They are `null` when height or weight is outside the plausible human range
(height 0.5–2.5 m, weight 2–400 kg — e.g. a height sent in cm as `165`), rather
than an absurd figure.
History points use the §18 point shape with the additional `source: "self"`.

#### `GET /api/v1/me/progress/periods` 🔒
All periods, most recent first. **Bootstraps the journal** on first call (creates
the right first period — aligned when a nutritionist is already assigned).
```json
// 200
{ "data": {
  "active_period_id": 12,
  "periods": [
    { "id": 12, "kind": "self", "professional_id": null,
      "started_on": "2026-10-22", "ended_on": null, "active": true, "self_logging": true,
      "tracked_metrics": ["weight_kg", "waist_cm"], "goals": { "weight_kg": 72.0 },
      "shared_with_nutritionist": false, "title": null, "notes": null,
      "height_m": 1.75, "sex": "male", "age": 34 },
    { "id": 9, "kind": "nutritionist_aligned", "professional_id": 88,
      "started_on": "2026-08-01", "ended_on": "2026-10-22", "active": false,
      "self_logging": false, "tracked_metrics": ["weight_kg"], "goals": {},
      "shared_with_nutritionist": true, "title": null, "notes": null,
      "height_m": null, "sex": null, "age": null }
  ]
} }
```

#### `GET /api/v1/me/progress/periods/:id` 🔒
One period's full dashboard payload: the period (as above) **plus** `metrics`
(localized labels/units, §18 shape), `context` (reference values + the user's
`goals` for goal lines), `history` (chart points), `comparison` (before→now
photo pair, or `null` until two dated entries carry photos), and
`photo_markers` (one pin per photo-carrying entry, for pinning thumbnails to
the chart's date axis). `404` for another user's period.
```json
// 200
{ "data": {
  "id": 12, "kind": "self", "...": "…period fields as above…",
  "metrics": [ { "key": "weight_kg", "label": "Weight", "unit": "kg" }, "…" ],
  "context": { "height_m": 1.75, "sex": "male", "ideal_weight_kg": null,
               "goals": { "weight_kg": 72.0 } },
  "history": [
    { "date": "2026-10-22", "source": "self", "weight_kg": 80.0, "waist_cm": 92.0,
      "body_fat_percentage": null, "muscle_mass_kg": null, "bmi": 26.1, "bmr_kcal": 1731 }
  ],
  "comparison": {
    "before": { "date": "2026-10-22", "url": "https://…/progress_photos/a.jpg",
                "entry": { "id": 51, "entry_date": "2026-10-22", "weight_kg": 80.0, "...": "…" } },
    "now":    { "date": "2026-11-20", "url": "https://…/progress_photos/b.jpg",
                "entry": { "id": 60, "entry_date": "2026-11-20", "weight_kg": 77.2, "...": "…" } }
  },
  "photo_markers": [
    { "date": "2026-10-22", "url": "https://…/object/sign/…/a.jpg?token=…",
      "entry_id": 51, "photo_id": 7, "caption": null }
  ]
} }
```
All photo `url`s above are ephemeral signed URLs (~1 h — see *Photo privacy*);
`photo_markers[].photo_id` identifies the photo for the share endpoints.
Empty `history` (not `404`) when nothing is logged yet. For
`nutritionist_aligned` periods the `history` carries `source: intake | visit`
points **up to the period's end** (no lower date bound — nutritionist
measurements predating the assignment still chart, matching §18's flat view).

#### `POST /api/v1/me/progress/periods` 🔒
Idempotent journal bootstrap: ensures a journal exists and returns the active
period. An optional `period` object configures it in the same call (self
periods only; silently skipped for aligned periods).
```json
// request (all optional)
{ "period": { "tracked_metrics": ["weight_kg", "waist_cm"],
              "goals": { "weight_kg": 72.0, "waist_cm": 85 },
              "height_m": 1.75, "sex": "male", "age": 34, "title": "Cut v2" } }
// 200 — the active period (see GET /periods shape)
```

#### `PATCH /api/v1/me/progress/periods/:id` 🔒
Configure a **self** period: `goals` (map metric→positive number; invalid
entries dropped), `tracked_metrics`, `title`, `notes`, `height_m`, `sex`, `age`.
`422` with `not self period` for aligned periods; `404` for others' periods.
```json
// request
{ "period": { "goals": { "weight_kg": 70 }, "tracked_metrics": ["weight_kg"] } }
// 200 — the updated period
```

#### `POST /api/v1/me/progress/reset` 🔒
"Start over from 0": closes the active period **today** and opens a fresh
`"self"` period (carrying over `tracked_metrics` and the height/sex/age
snapshot, resetting goals). The closed period — with all entries and photos —
stays in the history list.
```json
// 200
{ "data": { "closed": { "id": 12, "ended_on": "2026-11-07", "...": "…" },
            "opened": { "id": 13, "started_on": "2026-11-07", "active": true, "...": "…" } } }
```

#### `POST /api/v1/me/progress/periods/:id/share` 🔒 · `DELETE …/share` 🔒
Opt a period in/out of being visible to the user's **assigned** nutritionist
(read-only on their side). `POST` returns `422` (`no nutritionist`) when the
user has no assignment.
```json
// 200 — the period with "shared_with_nutritionist": true (POST) / false (DELETE)
```

#### `GET /api/v1/me/progress/periods/:id/entries` 🔒
The period's diary entries, oldest first, photos embedded.
```json
// 200
{ "data": [
  { "id": 51, "period_id": 12, "entry_date": "2026-10-22",
    "weight_kg": 80.0, "waist_cm": 92.0, "body_fat_percentage": null,
    "muscle_mass_kg": null, "bmi": 26.1, "bmr_kcal": 1731,
    "note": "Day one. Felt good.",
    "photos": [ { "id": 7, "url": "https://…/object/sign/…/a.jpg?token=…",
                  "caption": null, "position": 0,
                  "shared": false, "share_url": null,
                  "shared_with_nutritionist": false } ] }
] }
```
Photo `url`s are ephemeral signed URLs (~1 h); `shared`/`share_url` reflect the
photo's public share link, and `shared_with_nutritionist` whether the user's
current nutritionist can see it (see below).

#### `POST /api/v1/me/progress/entries` 🔒
Log (or re-log) a diary entry — **one per date per period**; sending the same
`entry_date` again updates that entry (upsert). `entry_date` defaults to today.
`bmi`/`bmr_kcal` are derived server-side and ignored if sent. `422`
(`not self period`) when the period is nutritionist-aligned.
```json
// request
{ "period_id": 12,
  "entry": { "entry_date": "2026-10-29", "weight_kg": 79.1, "waist_cm": 91.0,
             "note": "Week one done." } }
// 200 — the entry (photos: [] on a fresh upsert; attach photos separately)
```

#### `DELETE /api/v1/me/progress/entries/:id` 🔒
`204`. The entry's photos (rows **and** storage objects) are removed with it.

#### `POST /api/v1/me/progress/photos` 🔒
Attach an uploaded photo to an entry. Upload first via §11
(`kind: "progress_photo"` — private bucket), then pass the returned
`upload_id`; only the object key is stored (a raw URL is never accepted).
```json
// request
{ "entry_id": 51, "upload_id": "progress_photos/3f1c….jpg" }
// 200 — url is an ephemeral signed URL (~1 h)
{ "data": { "id": 7, "url": "https://…/object/sign/…/3f1c….jpg?token=…",
            "caption": null, "position": 0, "shared": false, "share_url": null } }
```

#### `DELETE /api/v1/me/progress/photos/:id` 🔒
`204`. Deletes the row **and** the storage object.

#### `POST /api/v1/me/progress/photos/:id/share` 🔒 · `DELETE …/share` 🔒
Create / revoke the photo's **public share link** — the only way anyone but
the owner can see a progress photo. `POST` is idempotent (re-sharing returns
the same token, so an already-sent link keeps working); `DELETE` nulls the
token, so the link stops resolving immediately. `404` for another user's
photo.
```json
// POST 200 — the photo with its share state
{ "data": { "id": 7, "url": "https://…?token=…", "caption": null, "position": 0,
            "shared": true,
            "share_url": "https://www.m3hungry.com/shared/photos/8aG…Qw" } }
// DELETE 200 — "shared": false, "share_url": null
```
`share_url` is a **stable** public URL (safe to hand to anyone — it is the
share): each hit 302-redirects to a fresh ~10-min signed URL. Revoked or
unknown tokens return `404`.

#### `POST /api/v1/me/progress/photos/:id/nutritionist_share` 🔒 · `DELETE …/nutritionist_share` 🔒
Share / stop sharing the photo with the user's **current nutritionist**
(outside review D-4) — not a public link; the two are independent. `POST` is
idempotent. The nutritionist sees shared photos on their web client file only
while they are the user's nutritionist and the consent is in force; the share
is deleted when the user stops sharing, ends the link, accepts another
nutritionist or withdraws the consent (agreeing again does not restore it).
Errors: `404` another user's photo; `403` `{"errors":{"detail":"consent_required"}}`
without the §18 health-data consent (POST only); `422` `no nutritionist` when
the user has none (POST only). `DELETE` needs neither.
```json
// POST 200 — the photo
{ "data": { "id": 7, "url": "https://…?token=…", "caption": null, "position": 0,
            "shared": false, "share_url": null,
            "shared_with_nutritionist": true } }
// DELETE 200 — "shared_with_nutritionist": false
```
Note: a user linked to a nutritionist cannot add entries (the aligned period
is read-only), so the photos they can share are from earlier self periods.

### Router additions (§19)

```elixir
# authenticated (:api_v1_auth) — subpaths of /me/progress; §18's GET /me/progress is untouched
get("/me/progress/periods", ProgressController, :index)
post("/me/progress/periods", ProgressController, :create)
get("/me/progress/periods/:id", ProgressController, :show)
patch("/me/progress/periods/:id", ProgressController, :update)
post("/me/progress/reset", ProgressController, :reset)
post("/me/progress/periods/:id/share", ProgressController, :share)
delete("/me/progress/periods/:id/share", ProgressController, :unshare)
get("/me/progress/periods/:id/entries", ProgressController, :entries)
post("/me/progress/entries", ProgressController, :upsert_entry)
delete("/me/progress/entries/:id", ProgressController, :delete_entry)
post("/me/progress/photos", ProgressController, :attach_photo)
delete("/me/progress/photos/:id", ProgressController, :delete_photo)
post("/me/progress/photos/:id/share", ProgressController, :share_photo)
delete("/me/progress/photos/:id/share", ProgressController, :unshare_photo)
post("/me/progress/photos/:id/nutritionist_share", ProgressController, :share_photo_with_nutritionist)
delete("/me/progress/photos/:id/nutritionist_share", ProgressController, :unshare_photo_with_nutritionist)

# public (no auth) — share-link resolver, outside /api/v1
get("/shared/photos/:token", SharedPhotoController, :show)  # 302 → signed URL
```

---

## 20. Moderation — report content, block users

Required for user-generated content by App Store Guideline 1.2. Backed by
`Mehungry.Moderation`; the admin reviews reports and blocks at
`/professional/moderation`. All four routes are 🔒.

Rules the server keeps:

- The reported user is **never** told who reported them — no payload on any
  user-facing route carries a reporter.
- A block is **one-way and silent**: the blocker stops seeing the blocked
  user's content; the blocked user is not told and still sees the blocker's.
- Resolved reports are purged 12 months after resolution.
- Deleting an account deletes its blocks (both directions), keeps the reports it
  filed without a reporter, and closes the open reports against it.

### `POST /api/v1/reports` 🔒

```json
{ "target_type": "comment", "target_id": 812, "reason": "harassment", "note": "optional, ≤ 1000 chars" }
```

- `target_type` — `recipe` | `comment` | `user`.
- `reason` — `spam` | `harassment` | `sexual` | `dangerous_advice` | `other`.
- `note` — optional free text, max 1000 characters.

Response `201`:

```json
{ "data": { "id": 57, "status": "open" } }
```

- Reporting a target you already have an **open** report on returns that report
  with `200` — no duplicate is stored, so the client can treat both as success.
- `422` with `errors.fields` for an unknown `target_type` / `reason` or an
  over-long `note`; `422` (`"cannot report yourself"`) for your own recipe,
  comment or profile.
- `404` when the target does not exist.

The server stores the content's author and a text snapshot of the reported
content (recipe title + description, comment text, or alias + bio) so a later
edit or deletion does not erase what was reported.

### `POST /api/v1/users/:id/block` 🔒 → `{ "data": { "blocked": true } }`

Idempotent. Also removes any follow between the two users, in both directions.
`422` (`"cannot block yourself"`) for your own id; `404` for an unknown user.

### `DELETE /api/v1/users/:id/block` 🔒 → `{ "data": { "blocked": false } }`

Idempotent.

### `GET /api/v1/me/blocks` 🔒

The users the caller has blocked, newest first:

```json
{ "data": [
  { "id": 44, "alias": "Some cook", "avatar_url": null, "blocked_at": "2026-11-20T10:15:00Z" }
] }
```

### What a block hides

For a signed-in viewer, content authored by a user they blocked is left out of:

| Surface | Route |
| --- | --- |
| Home feed | `GET /feed` |
| Recipe comments | `GET /recipes/:recipe_id/comments` |
| Recipe search | `GET /search` |
| A profile's recipe grid | `GET /users/:id/recipes` → `[]` |

`GET /users/:id` still answers for a blocked user, with `blocked_by_me: true`,
so the client can show a "You blocked this user" state with an Unblock action.
`GET /recipes/:id` is not filtered — a direct link still opens.

**Realtime:** `comment_created` is broadcast to everyone on the recipe topic and
is **not** filtered server-side. Clients must drop events whose `user.id` is in
their `GET /me/blocks` list.

Anonymous requests are never filtered.

---

## 21. Post a recipe to a social network

The mobile counterpart of the web share dialog: the author picks the image and
where the post goes, reads the post as it will be sent, and posts. Layout,
states, copy and screenshots are in
[`social_share_dialog_mobile_guide.md`](social_share_dialog_mobile_guide.md);
this section is the contract. Backed by `Mehungry.Social.ShareDialog`, the same
module the web dialog calls. All six routes are 🔒.

`:platform` is `facebook`, `instagram` or `pinterest` (TikTok takes the video
only and is posted to from the web: these routes answer 404 for it, and
`platforms` below never lists it). Only the caller's **own,
public** recipe can be posted, on a network that is on for them — the recipe's
`share_platforms` (§4) says which, so the app does not offer what would be
refused.

Errors, on the three `/recipes/:id/share/…` routes:

| Status | `errors.detail` | When |
|---|---|---|
| 401 | — | Not signed in |
| 403 | — | The recipe is someone else's |
| 404 | — | Unknown recipe or platform, or a private recipe the caller may not see |
| 422 | `private_recipe` | The caller's recipe is private — make it public first |
| 422 | `platform_disabled` | The network is switched off for this caller |

The two 422 details are fixed tokens to match on, not text to display.

### `GET /api/v1/recipes/:id/share/:platform` 🔒 — open the dialog

One call for everything the dialog shows. It asks the network (Facebook: are the
Page tokens still valid; Pinterest: the board list), so it can take a few
seconds — call it once when the dialog opens, and show a loading state.

```json
{ "data": {
  "platform": "facebook",
  "connection": "ok",
  "connect_url": "https://www.m3hungry.com/profile?tab=connected_accounts",
  "mode": "multi",
  "targets": [
    { "id": "1029384756", "name": "M3hungry", "meta": "Food Hall · @m3hungryapp", "thumb": null }
  ],
  "selected": ["1029384756"],
  "images": {
    "cover": "https://…/recipe.jpg",
    "graphic": "https://…/insight.png",
    "graphic_current": true,
    "default": "graphic"
  },
  "preview": {
    "image": "graphic",
    "image_url": "https://…/insight.png",
    "title": null,
    "text": "Lemon chicken with…\n\n#chicken #dinner",
    "generated_text": "Lemon chicken with…\n\n#chicken #dinner",
    "link": null,
    "length": 214,
    "limit": null,
    "edited": false,
    "credit_note": null
  }
} }
```

| Field | Meaning |
|---|---|
| `connection` | `ok`; `not_connected` — no account for this network; `expired` — there is one but the network no longer accepts it. For the last two `targets` is empty: show the notice and open `connect_url` in the browser (accounts are connected on the website, not in the app) |
| `mode` | `multi` — several destinations may be chosen (Facebook Pages); `single` — exactly one (Instagram account, Pinterest board) |
| `targets[]` | The destinations. `meta` is one line of detail (Page category and Instagram handle; the Instagram account's Page; a board's pin count and privacy), `thumb` a board cover or `null` (draw the name's initial). No access token is ever included |
| `selected` | Target ids to preselect: the Facebook Page when there is only one, the Instagram account in use, nothing for Pinterest |
| `images` | The two image choices. `graphic` is `null` when the recipe has no insight graphic — then there is no choice to offer. `graphic_current` is `false` when the graphic was made from an older photo. `default` (`cover` / `graphic`) is the choice in effect until the author picks |
| `preview` | The post as it will be sent — see below |

`preview`:

| Field | Meaning |
|---|---|
| `image`, `image_url` | The image choice in effect and its URL. `image_url` is `null` when the recipe has no photo: nothing can be posted, so keep the post button disabled |
| `title`, `link` | Pinterest only; `null` elsewhere. `title` is the recipe's title, followed where known by its strongest earned attribute and time (`"Lemon Pasta – Vegan, 20 min"`). `link` is the recipe's locale-prefixed page with `utm_*` labels (`…/en/browse/42?utm_source=pinterest&…`) |
| `text` | The text that will be posted |
| `generated_text` | What is posted when the author changes nothing — the value "Reset" restores |
| `length`, `limit` | Characters in `text`, and the network's maximum (Instagram 2200, Pinterest 800, Facebook `null`). A longer text is cut to fit by the server; `text` is already the cut one |
| `edited` | Whether `text` differs from `generated_text` |
| `credit_note` | For a recipe imported from a source: the credit line the server put back at the end of `text` because the author's edit removed it. Tell the author; `null` otherwise |

### `POST /api/v1/recipes/:id/share/:platform/preview` 🔒 — preview again

After the author picks the other image or edits the text. It asks no network, so
it is fast — safe to call (debounced) while typing.

```json
{ "image": "cover", "text": "In my own words." }
```

| Field | |
|---|---|
| `image` | `cover` or `graphic`; left out = the recipe's default |
| `text` | The author's text; left out (or equal to `generated_text`) = not edited |

→ `{ "data": <preview> }`, the same object as `preview` above. Show its `text`
as what will be sent (the server trims it, cuts it to the limit and puts a
removed source credit back), but keep the author's own typing in the input.

### `POST /api/v1/recipes/:id/share/:platform` 🔒 — post

```json
{ "target_ids": ["1029384756", "5647382910"], "image": "graphic", "text": "In my own words." }
```

| Field | |
|---|---|
| `target_ids` | The chosen destinations, ids from `targets[]`: one or more Facebook Pages, or the one Pinterest board. Not needed for Instagram, which posts to the account in use |
| `target_name` | Pinterest only: the board's name, kept with the post record |
| `image` | `cover` or `graphic`; left out = the recipe's default |
| `text` | The author's text; left out (or equal to `generated_text`) = the generated post is sent |

The call **waits for the networks** and answers when every destination is done:
usually a few seconds, up to about 40 in the worst case (Instagram prepares the
image first). Use a **60-second client timeout**, show the "Posting…" state
meanwhile, and do not retry automatically — a retry after a timeout can post
twice. Several Facebook Pages are posted to at the same time.

```json
{ "data": {
  "platform": "facebook",
  "posted": 1,
  "failed": 1,
  "results": [
    { "name": "M3hungry", "ok": true, "message": null },
    { "name": "M3hungry Gr", "ok": false, "message": "(#200) The user must be an administrator of the page." }
  ]
} }
```

**200 means the attempt was made**, not that it worked: read `results`, one per
destination, in the order of the Page names (Instagram and Pinterest return
one, named `"Instagram"` / `"Pinterest"`). `message` is a sentence to show as it
is — the network's own explanation, or ours ("The connection to this account
has expired. Reconnect it in your profile settings, then post again.",
"Instagram is still preparing the image. Wait a moment and post again."). A
successful post is recorded in the author's posting history on the website.

Errors before anything is sent, besides the table above:

| Status | `errors.detail` | When |
|---|---|---|
| 422 | `no_target` | No destination chosen, or a Page that is not the caller's |
| 422 | `no_image` | The recipe has no photo — every network posts one |
| 422 | `no_text` | The author's text is blank |
| 429 | — | More than 10 posts in a minute by this person |

### `POST /api/v1/me/social/pinterest/boards` 🔒 — create a board

For the dialog's "New board".

```json
{ "name": "Weeknight dinners", "description": "Fast ones", "privacy": "PUBLIC" }
```

`name` is required; `privacy` is `PUBLIC` (default) or `SECRET`.

→ `201 { "data": { "id": "9876", "name": "Weeknight dinners", "meta": "Public", "thumb": null } }`
— a target. Put it first in the list and select it, rather than opening the
dialog again: Pinterest's own board list often leaves a new board out for a
short while.

| Status | `errors.detail` | When |
|---|---|---|
| 422 | `not_connected` | No Pinterest account connected |
| 422 | `name_required` | `name` missing or blank |
| 422 | `platform_disabled` | Pinterest is switched off for this caller |
| 502 | — | Pinterest refused or did not answer; safe to try again |

### `PUT /api/v1/me/social/instagram/account` 🔒 — switch Instagram account

When the author picks another account in the Instagram dialog. The account in
use is a setting saved on the person's connection — it is not a choice for one
post, and it also changes the account shown on the website.

```json
{ "page_id": "1029384756" }
```

`page_id` is a target id from the Instagram dialog (the linked Facebook Page's
id). → `{ "data": { "selected": ["1029384756"] } }`.

| Status | `errors.detail` | When |
|---|---|---|
| 422 | `no_linked_instagram_account` | `page_id` missing, or no Instagram account is linked to that Page |
| 422 | `platform_disabled` | Instagram is switched off for this caller |

### `GET /api/v1/me/social/posts` 🔒 — what was already posted

Everything the author's recipe list needs to draw a slot per network — "Not
posted" + Post, the latest post + "Post again", or "Account not connected" +
Connect — without opening the dialog. One call covers all of the caller's
recipes; a recipe that was never posted is simply absent from `recipes`.

```json
{ "data": {
  "enabled": true,
  "connect_url": "https://www.m3hungry.com/profile?tab=connected_accounts",
  "platforms": [
    { "platform": "facebook", "connected": true },
    { "platform": "pinterest", "connected": false }
  ],
  "recipes": [
    { "recipe_id": 812, "posts": [
      { "platform": "facebook", "media_type": "image", "target_name": "M3hungry",
        "permalink": "https://www.facebook.com/…", "posted_at": "2026-12-01T10:00:00Z",
        "count": 2, "stats": { "likes": 12, "comments": 3, "reach": 340 } },
      { "platform": "pinterest", "media_type": "image", "target_name": "Weeknight dinners",
        "permalink": null, "posted_at": "2026-11-28T18:30:00Z", "count": 1, "stats": {} }
    ] }
  ]
} }
```

| Field | Meaning |
|---|---|
| `platforms[]` | The networks that are on for this caller (the same rule as `share_platforms`, §4), each with whether an account is connected. Always present, whatever `enabled` says. `connected` reads what is saved and does not ask the network, so an account whose connection has expired still reads `true`; the dialog call reports `expired` |
| `connect_url` | Where to send the person for a network with `connected: false` |
| `enabled` | `false` while post tracking is not switched on for this caller (it is being rolled out; owner-only for now — plus the owner's recipe partners). Then `recipes` is `[]` — show a plain "Post" action and nothing about earlier posts |
| `recipes[]` | For a caller with recipe partners (accounts sharing one Created list, see `GET /me/recipes?tab=created`) this also holds the partners' recipes and the posts they made. A partner may post them too (the share endpoints accept the author or a recipe partner; anyone else gets `403`) |
| `posts[]` | One entry per network the recipe was posted to: the **latest** post there. Networks in name order |
| `media_type` | `"image"`, or `"video"` when the latest post there was the recipe's insight video (a Reel on Facebook / Instagram, a video pin on Pinterest, a video on TikTok — a `platform` of `"tiktok"` can therefore appear in `posts` although it is never in `platforms`). Videos are posted from the web only; the app can label them |
| `target_name` | The Page, account or board it went to |
| `permalink` | The post on the network, to open in the browser; `null` until the network has given one |
| `count` | How many times the recipe was posted to that network in all |
| `stats` | The numbers read from the network so far — any of `likes`, `comments`, `shares`, `saves`, `reach`, `views`, `clicks`. A missing key means unknown, not zero; `{}` until the first read |

Call it when the screen with the author's recipes opens, and again after a
successful post.

**Which recipes get slots.** `GET /me/recipes?tab=created` cards carry
`private` but not `share_platforms`. Offer a slot per entry of `platforms` on
every card with `private: false` — for the caller's own recipes that is exactly
what `share_platforms` on the detail payload would say. A private recipe gets
no slots (posting it answers 422 `private_recipe`).

### Router additions (§21)

```elixir
get  "/recipes/:id/share/:platform",         SocialShareController, :show
post "/recipes/:id/share/:platform/preview", SocialShareController, :preview
post "/recipes/:id/share/:platform",         SocialShareController, :create
post "/me/social/pinterest/boards",          SocialShareController, :create_board
put  "/me/social/instagram/account",         SocialShareController, :select_instagram_account
get  "/me/social/posts",                     SocialShareController, :posts
```

---

## 22. Research browser extension

**Not for the mobile app.** These endpoints serve the nutritionist's Chrome extension
(`extension/`, feature doc `docs/features/professionals/research_extension.md`). They are listed
here because they live under `/api/v1` and this file is its contract.

**Auth.** `Authorization: Bearer <extension token>` — a token of its own kind
(`users_tokens` context `"browser_extension"`, 90 days). It is accepted **only** under
`/api/v1/extension`; every other `/api/v1` endpoint answers 401 to it, and a mobile session token
gets 401 here. Every endpoint except `POST /token` also requires the nutritionist plan (403
otherwise). Pipeline `:api_v1_extension` = `ExtensionAuthPlug` → `RequireNutritionistPlug` →
`SetLocale`.

**Getting a token (authorization code + PKCE, no password in the extension).** The extension opens
`GET /extension/connect?redirect_uri=…&code_challenge=…&state=…` (a web page, not `/api/v1`) with
`chrome.identity.launchWebAuthFlow`. `redirect_uri` must be `https://<extension id>.chromiumapp.org/…`
for an id in `:browser_extension_ids`; `code_challenge` is `base64url(SHA-256(code_verifier))`, 43
characters. The logged-in nutritionist presses Connect and is redirected to
`redirect_uri?code=…&state=…`. The code is valid for 120 seconds.

### `POST /api/v1/extension/token` 🔓

```json
{ "code": "…", "code_verifier": "…" }
```
→ `200 { "data": { "token": "…", "user": { "name": "Maria P." } } }`.
Wrong/expired code or verifier → 401. More than 10 tries per IP in 10 minutes → 429.

### `DELETE /api/v1/extension/token`
Ends this connection. → `204`.

### `GET /api/v1/extension/me`
→ `200 { "data": { "user": { "name": "…" } } }`.

### `GET /api/v1/extension/papers/lookup?pmid=&pmcid=&doi=`

The paper open in the tab and the caller's notes on it. **Database only** (it runs on every page
load): a paper we do not hold yet answers `paper: null` — also when only a PMCID is given, which we
do not store. Invalid identifiers are ignored.

```json
{ "data": {
    "paper": {
      "study_id": 812, "pmid": "29897866", "doi": "10.1056/NEJMoa1800389",
      "title": "…", "journal": "The New England journal of medicine",
      "publication_date": "2018 Jun 21", "authors": ["Estruch R", "…"],
      "saved": true,
      "app_url": "https://www.m3hungry.com/nutritionist/research/papers/812"
    },
    "notes": [
      { "id": 55, "kind": "custom", "body": "Check the effect size.",
        "quote": "we assigned 7447 participants", "prefix": "trial in Spain, ",
        "suffix": " (55 to 80 years of age", "page_url": "https://pubmed.ncbi.nlm.nih.gov/29897866/",
        "inserted_at": "2026-12-16T21:04:11Z" }
    ]
} }
```

`notes` are every note of the caller on that paper (newest first), whether written in the app or the
extension; `quote`, `prefix`, `suffix`, `page_url` are null when the note has none. `quote`,
`prefix` and `suffix` have whitespace runs collapsed to one space.

### `POST /api/v1/extension/notes`

```json
{ "paper": { "pmid": "29897866", "pmcid": null, "doi": null },
  "body": "Check the effect size.",
  "quote": "we assigned 7447 participants",
  "prefix": "trial in Spain, ", "suffix": " (55 to 80 years of age",
  "page_url": "https://pubmed.ncbi.nlm.nih.gov/29897866/" }
```
→ `201 { "data": { "paper": {…, "saved": true}, "note": {…} } }`.

Finds the paper (asks PubMed only when we do not hold it; a PMCID or DOI must match exactly one
PubMed record), writes the note and saves the paper to the library — the same
`ResearchNotes.create_paper_note/3` as the in-app paper page. `quote`, `prefix`, `suffix`,
`page_url` are optional. Caps: `body` 4000 characters, `quote` 2000, `prefix`/`suffix` 200 (longer
values are cut); `page_url` is kept only when it is http/https.
Errors: empty `body` → 422 `note_is_empty`; paper not in PubMed or no usable identifier → 404;
PubMed unreachable → 502; more than 60 writes a minute → 429.

### `PATCH /api/v1/extension/notes/:id`
`{ "body": "…" }` → `200 { "data": { "note": {…} } }`. Changes the text only. Not the caller's note
→ 404; empty → 422 `note_is_empty`.

### `DELETE /api/v1/extension/notes/:id`
→ `204`. Not the caller's note → 404.

### `PUT /api/v1/extension/papers/saved`
`{ "paper": { "pmid": …, "pmcid": …, "doi": … } }` → `200 { "data": { "paper": {…, "saved": true} } }`.
Same paper resolution and errors as `POST /notes`. Saving twice is fine.

### `DELETE /api/v1/extension/papers/:study_id/saved`
→ `204`, also when the paper was not saved. The notes on the paper stay. A `study_id` that is not a number → 404.

### Router additions (§22)

```elixir
# public (:api_v1)
post "/extension/token", ExtensionController, :token

# scope "/api/v1/extension", pipe_through :api_v1_extension
delete "/token",                  ExtensionController, :revoke
get    "/me",                     ExtensionController, :me
get    "/papers/lookup",          ExtensionController, :lookup
put    "/papers/saved",           ExtensionController, :save_paper
delete "/papers/:study_id/saved", ExtensionController, :unsave_paper
post   "/notes",                  ExtensionController, :create_note
patch  "/notes/:id",              ExtensionController, :update_note
delete "/notes/:id",              ExtensionController, :delete_note
```

---

## 13. Phoenix Channels (real-time)

Reuse the existing `MehungryWeb.UserSocket` (currently a no-op scaffold). Add
**token auth on connect** and the channels below. Client connects to
`wss://<host>/socket` with `params: { token: "<bearer>" }`.

```elixir
# user_socket.ex
def connect(%{"token" => token}, socket, _info) do
  case MehungryWeb.Api.Auth.verify(token) do
    {:ok, user} -> {:ok, assign(socket, :user_id, user.id)}
    _ -> :error
  end
end
def id(socket), do: "user_socket:#{socket.assigns.user_id}"
```

### `feed:lobby` 🔓/🔒 — live feed
- **Join**: optional; server pushes when new recipes are published or an author
  the user follows posts.
- **Push → client**: `"recipe_created"` `{ recipe: <feed card> }`,
  `"recipe_liked"` `{ recipe_id, likes_count }`.
- Backed by broadcasting from `Posts`/`Food.Recipes` on publish (the AI bot
  pipeline and user posts).

### `recipe:<id>` 🔓 — live comments/likes on an open recipe
- **Push → client**: `"comment_created"` `{ comment }`, `"like_changed"`
  `{ likes_count, liked_by_user_ids? }`.
- **Client → server**: `"new_comment"` `{ text }` (also available over REST §5;
  the channel is for live rooms). Reply with the created comment; server
  broadcasts to the topic.

### `user:<user_id>` 🔒 — personal notifications
- Authorization: topic user_id must equal `socket.assigns.user_id`.
- **Push → client**: `"notification"` — the **same object** the REST inbox returns
  (§5.1), so the client has one render/route path. The live event is a *poke*; the
  REST inbox (`GET /me/notifications`) is the durable source of truth.
  ```jsonc
  {
    "id": 12345,
    "type": "follow",            // follow | comment | comment_answer | ai_ready | invitation | content_removed | basket_invitation | basket_joined | recipe_filter_failed | message | appointment_rescheduled | appointment_reminder | plan_published | questionnaire_requested | appointment_request_expired | appointment_cancelled | record_deletion_requested | food_preferences_requested | consent_requested
    "actor": { "id": 42, "alias": "Maria", "avatar_url": "https://…" }, // null for system
    "subject": { "type": "user", "id": 42 },  // deep-link target (recipe|user|meal|comment|basket|basket_invitation|tutor_invitation|assignment_thread|appointment|meal_plan_week|questionnaire); null if none
    "data": { "recipe_title": "Fasolada", "preview": "Looks delicious!" },
    "read": false,
    "inserted_at": "2026-10-20T10:12:00Z"
  }
  ```
  Launch types: **new follower** (`follow`, subject = follower's `user`),
  **comment on your recipe** (`comment`, subject = `recipe`),
  **reply to your comment** (`comment_answer`, subject = the `recipe`),
  plus `ai_ready` and nutritionist `invitation`. Shared lists (§10.1):
  `basket_invitation` (subject = `basket_invitation`, `data.basket_title`,
  `data.invitation_id` → the invitations screen) and `basket_joined` (subject =
  `basket` → that list). Deep-link: `recipe` → recipe
  detail, `user` → that profile. Nutritionist ↔ client (§18): `invitation`
  (subject = `tutor_invitation`, `data.invitation_id`, `data.professional_name`, and
  `data.questionnaire: true` only when the questionnaire came with it (D-6; the push
  text then says so) →
  the "My nutritionist" hub, where it is accepted or declined), `message` (subject =
  `assignment_thread` with the **client's user id**, `data.professional_id`,
  `data.client_id` → the message thread; at most one unread `message` per sender, so
  treat it as "new messages from X", not one row per message) and
  `appointment_rescheduled` (subject = `appointment`. To the **client** when the
  nutritionist moved it: `data.role` = `"client"`, `data.professional_name` → the
  appointment. To the **nutritionist** when the client moved it (since 2026-12-20):
  `data.role` = `"professional"`, actor = the client, no `data.professional_name`,
  `data.previous_scheduled_at` = the time it had before, UTC ISO-8601) and `appointment_reminder` (sent to
  **both** sides about 24 h before a confirmed appointment; subject = `appointment`,
  `data.other_name` = the person being met → the appointment), `plan_published` (the
  nutritionist approved a meal plan into the client's calendar; subject = `meal_plan_week`
  with no id, `data.start_date` ISO date, `data.meals_created`, `data.professional_name` →
  the calendar on that week), `questionnaire_requested` (subject = `questionnaire`, id = the
  **professional's** user id, `data.professional_name` → that nutritionist's questionnaire),
  `food_preferences_requested` (subject = `food_preferences`, id = the **professional's**
  user id, `data.professional_name` → the food-preferences screen, §7; sent by the
  nutritionist's "Remind client" on the client file),
  `consent_requested` (subject = `clinical_consent`, id = the **professional's** user id,
  `data.professional_name` → the "My nutritionist" screen with the clinical-data consent
  card; sent by the nutritionist's "Request consent" on the client file),
  `appointment_request_expired` (sent to the client; the nutritionist didn't answer a
  booking request within 48 h, or its time passed; subject = `appointment`,
  `data.professional_name` → the booking screen to pick another time) and
  `appointment_cancelled` (sent to the **nutritionist** when their client cancels; actor =
  the client, subject = `appointment` → the nutritionist's appointment detail) and
  `record_deletion_requested` (sent to a **nutritionist** when a former client asks them to
  delete the file they keep; actor = the client, subject = `professional_client`/<file id>,
  no `data`; there is no mobile screen for it yet — route to the inbox).
  The appointment types (`appointment_rescheduled`, `appointment_reminder`,
  `appointment_request_expired`, `appointment_cancelled`) all carry `data.scheduled_at`
  (UTC ISO-8601); `data.role` — which side of the appointment the recipient is, `"client"`
  or `"professional"` (a professional has no client-side `GET /me/appointments/:id` and
  should be routed to the inbox, not the appointment); and `data.timezone` — the
  nutritionist's IANA zone (e.g. `"Europe/Athens"`) to show the time in. `timezone` is
  **omitted** when the nutritionist has not set one: fall back to the device zone.
  Notifications created before these fields shipped have neither. Clients must ignore
  types they do not know.
  Self-notifications and duplicate unread follows/messages
  are suppressed server-side. Backed by `MehungryWeb.Api.Broadcaster.dispatch/5`
  → `Mehungry.Notifications`.
- **Push → client**: `"meals_changed"` `{}` — the user's calendar meals were changed
  from somewhere other than this client: their nutritionist drafted or edited the
  week, or an AI plan finished writing. It is a *poke* with no data and no inbox
  row: invalidate/refetch every `GET /meals…` query (week, day, day nutrition).
  Not sent for the client's own `POST/PUT/DELETE /meals` writes. Best-effort —
  also refetch when the channel re-joins and when the app returns to the foreground.
- **OS push fallback**: `dispatch/5` also enqueues an Expo push to the recipient's
  registered devices (see device registration in §5.1) — but **only when no `user:<id>`
  socket is connected** (a connected client already got this event, so no duplicate
  push). The push `data` carries this same object so a tap deep-links identically.

### `basket:<basket_id>` 🔒 — live updates for one shopping list
- Authorization: the caller must own the basket or be a member of it.
- **Join params**: `{ "v": 2 }` opts in to the item events below. A join without
  `v` (apps released before them) is sent `"basket_changed"` for every change.
- **Push → client** (v2): `"item_upserted"`
  `{ "basket_id": 4, "item": { …§10 item… }, "actor_id": 7 }` when one item is added,
  edited or ticked/un-ticked, from any client (the socket's own REST writes
  included). `item` is the full item in the `GET /baskets/:id` shape (with `aisle`);
  insert it or replace the one with the same `id` — **no refetch**. `actor_id` is the
  user who made the change (null when unknown).
- **Push → client** (v2): `"item_deleted"` `{ "basket_id": 4, "id": 31, "actor_id": null }`
  when one item is removed. Removing an id the client no longer has is a no-op.
- **Push → client**: `"basket_changed"` `{ "basket_id": 4 }` for every other change
  (a recipe/meal import, a rename, the people on the list, invitations). It is a
  *poke*: refetch `GET /baskets/:id`.
- Item events are best-effort and unordered across authors: refetch
  `GET /baskets/:id` whenever the channel (re)joins or the app returns to the
  foreground, which repairs anything missed.
- **Push → client**: `"basket_closed"` `{ "basket_id": 4 }` when the caller has lost
  access (removed, or the list was deleted); the server then closes the topic.

### `meal_plan:<user_id>` 🔒 — AI meal-plan generation progress
- **Push → client**: `"progress"` `{ job_id, blueprint_plan_id, status: "generating"|"error", error? }`
  (`error` — the displayable message — is present when `status` is `"error"`),
  `"result"` `{ job_id, blueprint_plan_id, status: "done", meals: { created_count, skipped_count, meal_ids } }`.
  Client refreshes the calendar on `result`. Mirrors the "Plan with AI" async flow.
  `blueprint_plan_id` is `null` for calendar runs; the topic also carries the web
  app's blueprint-plan runs (non-null `blueprint_plan_id`) — **ignore any event
  whose `job_id` is not the one you started**.
  A crashed generation also pushes `"progress"` with `status: "error"`; a
  hard-killed one pushes nothing, so clients on the channel should still fall
  back to polling `GET /meals/plan-with-ai/:job_id` (which resolves it to
  `error`) rather than wait indefinitely.

### `nutritionist_thread:<user_id>` 🔒 (optional, phase 2) — live client↔nutritionist messages
- The "My nutritionist" hub (§18) chat thread is REST today (`GET/POST
  /me/nutritionist/messages`). For live delivery, mirror the web hub's
  `Professionals.subscribe_to_messages/1`: push `"message"` with the same object
  `GET /me/nutritionist/messages` returns, scoped to the viewer's thread. Until
  this ships the client polls or refetches on focus.

### `presence` (optional, phase 2)
The web app uses `MehungryWeb.Presence` for active-user tracking/visits. Expose
via `Phoenix.Presence` on `user:*` if the mobile app needs online indicators;
not required for MVP.

---

## 14. Nutritionist portal (pro persona)

The `/nutritionist/**` LiveViews (dashboard, clients, client calendar,
appointments, invitations) are a **separate professional persona** — the pro user
viewing *their* clients. (Contrast §18, the **client-facing** "My nutritionist"
tab: any logged-in user viewing *their own* nutritionist.) Recommend a **separate
RN app or a role-gated section** rather than bloating the consumer MVP. This
surface is partly built already (`Api.V1.NutritionistController`, pipeline
`:api_v1_nutritionist`, scope `/api/v1/nutritionist`):

- `GET /api/v1/nutritionist/clients`, `GET /api/v1/nutritionist/clients/:id`
- `GET /api/v1/nutritionist/clients/:id/meals` (same meal shapes as §9, scoped to
  the client — reuse `NutritionistLive.ClientCalendar` logic in `Professionals` +
  `History`). A successful read writes an "opened the file" line (once per clock hour)
  in the client file's access log, which the nutritionist reads on the web.
  **Health-data consent (2026-12-22):** the meals come from
  `Professionals.client_calendar_meals/5` (`:full`), the loader the web Plan uses.
  With the client's consent the response is as before. Without it `days` holds only
  the meals this nutritionist planned that the client never changed (meals the client
  added, meals another nutritionist added and planned meals the client changed or
  swapped are left out) and every recipe's `consumed` is `false`. `data` gains a
  `client_consent` boolean (additive; no key removed or retyped) so the app can say
  why and offer to ask for consent.
- `GET /api/v1/nutritionist/appointments`
- `GET/POST /api/v1/nutritionist/invitations`

The **client side** of invitations (`GET /api/v1/me/invitations` + accept/decline)
and everything else a client does with their nutritionist now lives in **§18**,
not here.

Gate the portal endpoints with `Subscriptions.nutritionist?/1` / `pro?/1` (the
`RequireNutritionistPlug`). §18 endpoints are **not** pro-gated.

Admin/`/professional/**` tooling is **explicitly out of scope** for mobile.

---

## 15. Cross-cutting requirements

- **Quota enforcement**: every AI endpoint (`meals/plan-with-ai`, recipe
  generation if exposed) must call `Subscriptions.check_quota/2` before work and
  `record_usage/2` after; owner email bypass already exists. Return `403 {upgrade:true}`.
- **Authorization**: private recipes, other users' baskets/meals → `403`/`404`.
  Reuse existing context-level scoping (always filter by `current_user.id`).
- **Rate limiting**: reuse `MehungryWeb.RateLimit` for auth + AI endpoints.
- **Versioning**: everything under `/api/v1`; additive changes only within v1.
- **Serialization**: use dedicated JSON views/`Jason.Encoder`-free view modules
  (`*JSON`) per resource; do **not** encode Ecto structs directly (avoids
  leaking internal fields and association placeholders).
- **Testing**: `ConnCase` request tests per controller; `ChannelCase` for each
  channel. Keep the `meal_type` vocabulary test coupling in mind (§9 must stay in
  sync with `History.MealType.values/0`).
- **Telemetry**: the existing telemetry/error tracking wraps the endpoint, so API
  requests appear in `/dashboard` automatically.

---

## 16. Endpoint index (quick reference)

```
POST   /api/v1/auth/register
POST   /api/v1/auth/login
POST   /api/v1/auth/oauth/:provider
POST   /api/v1/auth/two_factor
DELETE /api/v1/auth/logout
GET    /api/v1/me                      DELETE /api/v1/me
GET    /api/v1/feed
GET    /api/v1/recipes/:id
POST   /api/v1/recipes
PUT    /api/v1/recipes/:id
DELETE /api/v1/recipes/:id
POST   /api/v1/recipes/:id/adapt       POST /api/v1/recipes/:id/adapt/save
POST   /api/v1/recipes/:id/like        DELETE /api/v1/recipes/:id/like
POST   /api/v1/recipes/:id/save        DELETE /api/v1/recipes/:id/save
GET    /api/v1/recipes/:id/comments    POST /api/v1/recipes/:id/comments
POST   /api/v1/comments/:id/answers    POST /api/v1/comments/:id/vote
POST   /api/v1/users/:id/follow        DELETE /api/v1/users/:id/follow
GET    /api/v1/users/:id               GET /api/v1/users/:id/recipes
GET    /api/v1/me/recipes
PUT    /api/v1/me/profile
PUT    /api/v1/me/language
GET    /api/v1/me/connected_accounts   DELETE /api/v1/me/connected_accounts/:provider
GET/POST/PUT/DELETE /api/v1/me/ingredients
GET    /api/v1/preferences/options
GET/PUT /api/v1/me/preferences
GET    /api/v1/search
GET    /api/v1/ingredients/search
GET    /api/v1/species                 GET /api/v1/species/:slug
GET    /api/v1/species/:slug/research  GET /api/v1/species/:slug/nutrition
GET    /api/v1/meals                   GET /api/v1/meals/day/:date
POST   /api/v1/meals                   PUT/DELETE /api/v1/meals/:id
POST   /api/v1/meals/:id/consume
GET    /api/v1/meals/day/:date/nutrition
POST   /api/v1/meals/plan-with-ai      GET /api/v1/meals/plan-with-ai/:job_id
GET    /api/v1/basket
POST/PUT/DELETE /api/v1/basket/items[/:id]
POST   /api/v1/basket/import/recipe/:recipe_id
POST   /api/v1/basket/import/meal/:meal_id
GET    /api/v1/baskets                 GET /api/v1/baskets/:id
GET/POST /api/v1/baskets/:id/invitations
DELETE /api/v1/baskets/:id/invitations/:invitation_id
DELETE /api/v1/baskets/:id/members/:user_id
GET    /api/v1/me/basket-invitations   POST /api/v1/me/basket-invitations/accept
POST   /api/v1/me/basket-invitations/:id/accept|decline
POST   /api/v1/uploads/presign         POST /api/v1/uploads
GET    /api/v1/subscription
POST   /api/v1/subscription/checkout   POST /api/v1/subscription/portal
POST   /api/v1/feedback

# My nutritionist (client-facing, §18)
GET    /api/v1/nutritionists                       GET /api/v1/nutritionists/:slug
GET    /api/v1/nutritionists/:slug/slots
GET    /api/v1/nutritionists/:slug/articles        GET /api/v1/nutritionists/:slug/articles/:article_slug
GET    /api/v1/me/nutritionist                      DELETE /api/v1/me/nutritionist
GET    /api/v1/me/nutritionist/messages            POST /api/v1/me/nutritionist/messages
POST   /api/v1/me/nutritionist/messages/read
GET    /api/v1/me/progress
GET    /api/v1/me/invitations
POST   /api/v1/me/invitations/:id/accept           POST /api/v1/me/invitations/:id/decline
GET    /api/v1/me/appointments                      GET /api/v1/me/appointments/:id
POST   /api/v1/me/appointments                      DELETE /api/v1/me/appointments/:id
PATCH  /api/v1/me/appointments/:id                  GET /api/v1/me/appointments/:id/reschedule_slots
GET/PUT /api/v1/nutritionists/:professional_id/onboarding

# Post a recipe to a social network (§21)
GET    /api/v1/recipes/:id/share/:platform
POST   /api/v1/recipes/:id/share/:platform/preview
POST   /api/v1/recipes/:id/share/:platform
POST   /api/v1/me/social/pinterest/boards
PUT    /api/v1/me/social/instagram/account
GET    /api/v1/me/social/posts

# Research browser extension (§22 — its own token, not for the mobile app)
POST   /api/v1/extension/token                      DELETE /api/v1/extension/token
GET    /api/v1/extension/me
GET    /api/v1/extension/papers/lookup
PUT    /api/v1/extension/papers/saved               DELETE /api/v1/extension/papers/:study_id/saved
POST   /api/v1/extension/notes
PATCH  /api/v1/extension/notes/:id                  DELETE /api/v1/extension/notes/:id

# Moderation (§20)
POST   /api/v1/reports
POST   /api/v1/users/:id/block                     DELETE /api/v1/users/:id/block
GET    /api/v1/me/blocks

# Self-tracking progress journal (§19)
GET    /api/v1/me/progress/periods                  POST /api/v1/me/progress/periods
GET    /api/v1/me/progress/periods/:id              PATCH /api/v1/me/progress/periods/:id
POST   /api/v1/me/progress/reset
POST   /api/v1/me/progress/periods/:id/share        DELETE /api/v1/me/progress/periods/:id/share
GET    /api/v1/me/progress/periods/:id/entries
POST   /api/v1/me/progress/entries                  DELETE /api/v1/me/progress/entries/:id
POST   /api/v1/me/progress/photos                   DELETE /api/v1/me/progress/photos/:id

# Nutritionist portal (pro persona, §14)
GET    /api/v1/nutritionist/clients                 GET /api/v1/nutritionist/clients/:id
GET    /api/v1/nutritionist/clients/:id/meals
GET    /api/v1/nutritionist/appointments
GET    /api/v1/nutritionist/invitations             POST /api/v1/nutritionist/invitations

CHANNELS (wss://host/socket, params: {token})
  feed:lobby        recipe:<id>        user:<user_id>
  meal_plan:<user_id>          basket:<basket_id>
```

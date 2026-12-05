# User

Table `users` · Schema `Mehungry.Accounts.User` (`lib/mehungry/accounts/user.ex`).
Index: [`entities.md`](entities.md). Context: [`../users/accounts.md`](../users/accounts.md).

The account entity — a human user or a **bot user** (AI-bot author with social tokens).

## Fields

| Field | Type | Notes |
|---|---|---|
| `email` | string | login identity |
| `canonical_email` | string | normalized for alias-dedupe — see [`../users/accounts.md`](../users/accounts.md) |
| `password` | string | **virtual, redacted** |
| `hashed_password` | string | redacted |
| `confirmed_at` | naive_datetime | email confirmation |
| `signup_plan` | string, nullable | plan picked at sign-up (`"pro"` from `/register?plan=pro`); read and cleared on the first sign-in (`Accounts.consume_signup_plan/1`) to send the new nutritionist to `/upgrade?plan=pro` — see [`../../features/subscriptions_billing.md`](../../features/subscriptions_billing.md) |
| `name`, `profile_pic` | string | display |
| `instagram_token`, `facebook_token`, `pinterest_token` | map | social tokens for bot users — see [`../ai/ai_bot.md`](../ai/ai_bot.md) |
| `tiktok_token` | map | the person's connected TikTok account (`Mehungry.Social.TikTok.Token`), for posting a recipe's video — see [`../../growth/social_publishing.md`](../../growth/social_publishing.md) → *TikTok* |

## Relationships

- `has_one :user_profile` (UserProfile) — per-person settings: `alias`, `intro`,
  `language_preference`, `daily_calorie_target`, `diet`, `lactose_intolerant`,
  `avoid_foods`, `followed_blueprint_id`, **`profile_type`** (`"normal"` default
  or `"content_creator"` — the person's own switch on their Created tab, changed
  only through `Accounts.set_profile_type/2`, not by the profile form or the API;
  a content creator's Created tab is the posting ledger, see
  `docs/growth/social_publishing.md`), and **`country`** (ISO-2, default `"GR"`,
  validated against `Food.SeasonalAvailability.supported_country_codes/0`). `country`
  is used only to pick fruit that is in season where the person lives for AI meal
  plans — never shown publicly; set in the profile form, the onboarding wizard and
  `PUT /api/v1/me/profile`. **Food safety + kitchen** (2026-12-05, set only through
  `UserProfile.food_safety_changeset/2` / `Accounts.update_food_safety/2`):
  `allergens` (`text[]`, EU-14 codes from `Food.Allergens`), `intolerances`
  (`text[]`: lactose · gluten_coeliac · fructose · histamine · other — `lactose_intolerant`
  is kept in step with `"lactose"`), `intolerance_note`, `fasting` (`none` · `wed_fri` ·
  `periods` · `all`, `Food.OrthodoxFasting`), `cooking_time` (`quick` · `normal` · `any`),
  `budget` (`tight` · `normal` · `flexible`), `who_cooks` (`me` · `partner` · `family` ·
  `rarely`) and `food_preferences_updated_at` (nil = never filled in). See
  [`../../features/food_preferences.md`](../../features/food_preferences.md).
- **`user_food_preferences`** (`Accounts.UserFoodPreference`, unique per
  `(user_id, preference_food_id)`, `on_delete: :delete_all`) — the foods the person
  marked `love` / `try` / `never` from the admin-curated **`preference_foods`** list
  (`Food.PreferenceFood`: `group`, `label_en`, `label_el`, `emoji`, optional
  `ingredient_id`, `match_terms`, `position`, `active`). "Fine" is no row.
- **`client_food_preference_notes`** (`Professionals.ClientFoodPreferenceNote`) — a
  nutritionist's own `limit` / `note` on a client's food preferences, on their
  `professional_clients` file (never the client's own data).
- **`user_acquisitions`** (one row per user, `on_delete: :delete_all`, schema `Mehungry.Accounts.UserAcquisition`) —
  first-touch marketing attribution written once at sign-up: `signup_method`, `utm_source/medium/campaign/term/content`,
  `landing_path`, `referrer_host`, `first_seen_at`, and ad click ids `gclid`/`gbraid`/`wbraid`/`fbclid` (**only stored if
  the visitor accepted cookies**). See [`../infrastructure/google_analytics.md`](../infrastructure/google_analytics.md#sign-up-attribution).
- `has_one :recipes` → [Recipe](recipe.md) *(author)*; owns private [Ingredient](ingredient.md)s (`user_id`)

## Referenced by

[`recipe.md`](recipe.md) · [`ingredient.md`](ingredient.md) · [`../users/accounts.md`](../users/accounts.md) · [`../ai/ai_bot.md`](../ai/ai_bot.md)

# Accounts — Overview

User identity, authentication, profiles, dietary rules, saved content, and
personalized grading. `Mehungry.Accounts` is a permanent **defdelegate facade** split
by concern into sub-modules; every public function stays callable through the facade,
and new code may call the sub-modules directly. (`Mehungry.Users` is a **deprecated**
facade over the same sub-modules — see below.)

The account entity itself is in the data dictionary: [User](../entities/user.md).

## What the context owns

| Sub-module | Owns |
|---|---|
| **`Accounts.Auth`** | Email/password auth — registration, session tokens, password change/reset, email change, email **confirmation** (all `UserToken`-based); the sign-up plan (`set_signup_plan/2`, `consume_signup_plan/1` over `users.signup_plan`) that carries a nutritionist's Pro intent from registration to their first sign-in |
| **`Accounts.OAuth`** | Ueberauth `find_or_create/1`, profile-pic sync, OAuth auto-confirmation, and provider **token storage** — DB (`update_user_tokens/2`) plus the `:cache_user_tokens` Cachex cache (`get_user_tokens/2`, `put_user_token/3`, keys pinned to `{Mehungry.Accounts, user_id}`) |
| **`Accounts.Profiles`** | User profile CRUD, `create_user_profile_if_needed/1` (both registration paths), language preference, follower/saved-recipe counts, `get_user_essentials/1`, opted-in health conditions |
| **`Accounts.Rules`** | User dietary rules — per-**category** and per-**ingredient** restriction rules |
| **`Accounts.Admin`** | `get_user!`, email/canonical-email lookups, filtered `list_users/1`, `count_users/0`, `delete_user/1` (explicit leaf-first cascade), `dedupe_alias_accounts/1` (Gmail-alias clusters, **dry-run by default**) |
| **`Accounts.UserContent`** | Saved recipes/posts, follows, created-recipe listings (folded from old `Mehungry.Users`) |
| **`Accounts.Grading`** | Personalized recipe scoring from category rules + follow graph (folded from old `Mehungry.Users`) |
| **`Accounts.TwoFactor`** | Optional two-step login with an authenticator app (TOTP) — setup, confirm, verify, turn off, recovery codes; see [Two-step login](#two-step-login-totp-d-9) |

## Dependencies & configuration

| Dependency | Used for | Key(s) |
|---|---|---|
| **Ueberauth — Facebook** | OAuth login + page tokens | `FACEBOOK_CLIENT_ID` / `FACEBOOK_CLIENT_SECRET` |
| **Ueberauth — Google** | OAuth login | `GOOGLE_CLIENT_ID` / `GOOGLE_CLIENT_SECRET` |
| **Ueberauth — Instagram** | OAuth login + IG tokens (bot users) | `INSTAGRAM_CLIENT_ID` / `INSTAGRAM_CLIENT_SECRET` |
| **Cloudflare Turnstile** | Registration CAPTCHA (skipped when the secret is unset) | `TURNSTILE_SITE_KEY` / `TURNSTILE_SECRET_KEY` |
| **Admin gate** | Admin-only routes/dashboard | `config :mehungry, :admin_email` |
| **Cachex `:cache_user_tokens`** | Per-user provider-token cache, keys `{Mehungry.Accounts, user_id}` | — |
| **`nimble_totp`** (core) / **`eqrcode`** (web) | Two-step login codes / the setup QR code (pure Elixir SVG) | — |

## Internal collaborators

| Context | What Accounts touches it for | Doc |
|---|---|---|
| **Food** | Saved/created [recipes](../entities/recipe.md); dietary rules over [categories](../entities/category.md)/[ingredients](../entities/ingredient.md); grading | [`../food/food.md`](../food/food.md) |
| **Posts** | Saved posts, follows | — |
| **Languages** | User language preference (FK by `name`) | [`../localization.md`](../localization.md) |
| **Professionals** | The Pro/nutritionist tier builds on user accounts | — |
| **AI Bot** | Bot users are `Accounts` users with social tokens (`register_3rd_party_user/1`) | [`../ai/ai_bot.md`](../ai/ai_bot.md) |
| **Web auth** | `UserAuth` plugs + `on_mount` inject session state into LiveViews | [`../infrastructure/architecture.md`](../infrastructure/architecture.md) |

## Where the code lives

- **Facade:** `apps/mehungry/lib/mehungry/accounts.ex` (+ deprecated `users.ex`).
- **Sub-modules:** `accounts/{auth,o_auth,profiles,rules,admin,user_content,grading,two_factor}.ex`.
- **Schemas:** `accounts/{user,user_token,user_totp,user_profile,user_category_rule,user_ingredient_rule,user_condition_opt_in,user_follow,user_post,user_recipe}.ex`.
- **Email:** `accounts/user_notifier.ex` — Swoosh confirmation / reset instructions.

## `Mehungry.Users` is deprecated

It was a second, overlapping user module. It is now a pure defdelegate facade over
`Accounts.UserContent` / `Accounts.Grading` (plus the canonical rule functions in
`Accounts` / `Food`). Existing call sites keep working; **new code should call the
Accounts modules directly.**

## Cross-cutting behaviors

1. **Email-alias abuse defense.** Signups are deduped on a normalized `canonical_email`
   (Gmail dots/`+tags` collapsed), rate-limited (`RateLimit`), Turnstile-gated, and
   **confirmation-enforced** — added after Gmail-alias signup farming.
   `Admin.dedupe_alias_accounts/1` cleans up existing clusters (dry-run by default). See
   [`../infrastructure/security.md`](../infrastructure/security.md).
2. **OAuth auto-confirms.** A user created (or matched) from a verified provider payload
   is auto-confirmed (`OAuth.maybe_confirm_user/1`) — the provider already verified the
   address; provider tokens land in the DB **and** the `:cache_user_tokens` cache.
3. **Deletion cascades.** `Admin.delete_user/1` removes a user's full data graph
   (explicit leaf-first cascade), not just the row. On the web a person deletes
   their own account from the **Delete account** section of `/users/settings`
   (`DELETE /users/delete`, CSRF-protected): password accounts type their password,
   Google/Facebook accounts type their email. `GET /users/delete` only redirects to
   that form, and logging out is `DELETE /users/log_out` (security worklist S1-03).
   The session cookie is `SameSite=Lax`, and `Secure` in prod.
4. **Facade stability.** Public functions never break when internals move — the same
   convention as `Mehungry.Food`. Add a `defdelegate` when adding a sub-module public fn.
5. **Bot users are normal users.** AI-bot authors are `Accounts` users carrying
   `instagram_token`/`facebook_token`/`pinterest_token`/`tiktok_token` maps — see [`../ai/ai_bot.md`](../ai/ai_bot.md).
6. **Follow graph invariants.** The social follow graph is the `user_follows`
   table (`UserFollow`: `user_id` = follower, `follow_id` = followee), managed
   through `UserContent.{save_user_follow/2, remove_user_follow/2, following?/2}`
   (+ `Profiles.count_user_followers/1` · `count_user_following/1`). Two
   invariants hold at the domain layer, so every surface (web + REST) inherits
   them:
   - **Idempotent.** A unique index on `(user_id, follow_id)` plus
     `on_conflict: :nothing` in `save_user_follow/2` means a repeat follow is a
     no-op — never a duplicate row that would inflate the follower count.
     `remove_user_follow/2` is likewise a no-op when not following.
   - **No self-follow.** `save_user_follow(id, id)` returns `{:error, :self_follow}`.
   `following?/2` is the viewer→target state check (used to render Follow /
   Following buttons). The mobile REST surface — `POST`/`DELETE
   /api/v1/users/:id/follow` and the `following` field on `GET /api/v1/users/:id`
   — is specified in [`../new_dec_specs/mobile_api_spec.md`](../new_dec_specs/mobile_api_spec.md)
   (§5 engagement, §6 profiles); the web feed/grading read the same graph via
   `list_user_follows/1` (`Grading` follow bonus).

## The Account page (`/users/settings`)

`UserSettingsController` changes email (confirmed by a link to the new address) and password, both
checked against the current password. It is linked as **Account** in the nutritionist sidebar (for
every account) and has a back link to the workspace (nutritionists) or to `/profile`. It is
localized (EN/EL).

Accounts created by a Google or Facebook login have **no password**
(`OAuth.register_3rd_party_user/1` never sets one), so their email and sign-in are managed by that
provider:
- the page shows a note instead of the email and password forms;
- an email/password update is refused (redirect with a flash).

The **Two-step login** section (`#two-factor`) and **Delete account** are on the page for every
account, password or not.

"No password" is the test, because the login method isn't stored. An account that registered
with email and later signed in with Google keeps its password and its forms.

## Two-step login (TOTP, D-9)

Optional for every account; nobody is forced to use it. The nutritionist Today checklist offers it
as its last step (see [`../../features/nutritionist.md`](../../features/nutritionist.md)).

**Table `user_totps`** (`Accounts.UserTotp`, migration `20261221100000`): one row per user
(`user_id` unique, `on_delete: :delete_all` — deleting the user deletes it), `secret` (binary),
`confirmed_at` (two-step login is **on only when this is set**; an unconfirmed row is a setup in
progress and is reused until confirmed), `last_used_at` (the time step of the last accepted code),
`recovery_codes` (jsonb embeds: `hashed_code` = SHA-256 of the normalized code, `used_at`).

**Turning it on** (`/users/settings/two_factor`, `UserTwoFactorSettingsController`, signed-in and
confirmed users only, no ids — always the current user): `GET` shows the QR code
(`otpauth://totp/M3Hungry:<email>?issuer=M3Hungry`, on a white tile so it scans in dark mode) and
the base32 key in groups of four; `POST` with the first right code (`confirm_two_factor/2`) sets
`confirmed_at` and renders the ten recovery codes (`xxxxx-xxxxx`) **once** (`Cache-Control:
no-store`, never stored in plain text); the row is locked `FOR UPDATE` while confirming, so a
double-submitted form cannot replace the codes just shown. `DELETE` (`disable_two_factor/2`) needs a code or a recovery
code and deletes the row. Both changes email the account holder in their profile language
(`UserNotifier.deliver_two_factor_changed/2`, "if this wasn't you…"); the mail result is ignored.
Recovery codes are renewed only by turning it off and on again.

**Browser login.** Every browser login goes through `MehungryWeb.UserAuth.log_in_user/4` (password,
Google, Facebook, claim, claim via OAuth). With two-step login on it issues **no** session: it renews
the session and stores only `:two_factor_pending` (`user_id`, `remember_me`, `return_to`, `at`),
deletes any remember-me cookie on the response and redirects to `/users/two_factor`
(`UserTwoFactorController`). The right code (or an unused recovery code) calls
`UserAuth.complete_log_in/4` — the only place a browser session token is minted. The pending step
lasts 10 minutes; Cancel (`DELETE /users/two_factor`) drops it. Because no session token exists
while pending, every protected page, `/nutritionist` and the extension connect page treat the
browser as logged out. The password-change re-login passes `two_factor_verified: true`.

**Mobile.** `POST /api/v1/auth/login` and `/auth/oauth/:provider` answer `401` with `errors.code =
"two_factor_required"` and a 10-minute `two_factor_token` (`Phoenix.Token`, salt `"api two
factor"`), minting nothing; `POST /api/v1/auth/two_factor` takes it with the code, checks it with
the same `verify_two_factor/2`, then mints the bearer token. Spec §3.

**Checking a code** (`verify_two_factor/2`): input is trimmed, spaces/dashes removed, lower-cased.
Six digits → the current or the previous 30-second step (clock drift), never a step at or before
`last_used_at` (replay); the row is read `FOR UPDATE` inside a transaction so two requests cannot
both pass with one code. Anything else → compared (constant time) with the unused recovery-code
hashes and spent on a match.

**Limits and known gaps.**
- 5 code checks per account per 10 minutes (`RateLimit.hit("two_factor:<id>", 5, 600_000)`),
  shared by web, mobile, setup and turning off. The counter is Cachex, **per node**: with 2 Fly
  machines the real limit is about 10. Someone who knows the password can lock the owner out of the
  code step for 10 minutes.
- The TOTP secret is stored **unencrypted** (redacted from logs/inspect, never shown after setup);
  there is no encryption helper in the app yet.
- Sessions, remember-me cookies, mobile tokens and extension tokens issued before it was turned on
  stay valid. A password reset does not turn it off.
- A person who lost both the phone and the recovery codes is helped by support, by hand:
  `fly ssh console -C "bin/mehungry_umbrella eval 'Application.ensure_all_started(:mehungry); u = Mehungry.Accounts.get_user_by_email(\"EMAIL\"); Mehungry.Repo.delete_all(Ecto.Query.where(Mehungry.Accounts.UserTotp, user_id: ^u.id))'"`
  (check the person's identity first). There is no admin screen.

## Read next

- [`../entities/user.md`](../entities/user.md) — the User entity (schema, fields, relationships).
- [`../infrastructure/security.md`](../infrastructure/security.md) — auth hardening, alias defense, CAPTCHA.
- [`../subscriptions_billing.md`](../../features/subscriptions_billing.md) — subscription tiers layered on accounts.

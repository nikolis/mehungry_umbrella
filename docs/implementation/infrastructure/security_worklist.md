# Security worklist

> **What this is.** The to-do list from the 2026-12-12 security self-assessment, modelled
> on the App Defense Alliance **CASA** framework (OWASP ASVS 4.0, Levels 1–2). Google does
> not require CASA for our scopes: `calendar.events.owned` and `calendar.freebusy` are
> *sensitive*, not *restricted*. We ran it voluntarily so the app is ready if a restricted
> scope or a paid assessment ever comes up.
>
> **How it was done**
> - **Code review:** three read-only reviews of `origin/master` at `4bb86f2ff`, one per area:
>   - authentication, sessions and data deletion (V2, V3, V6, V8);
>   - access control (V4);
>   - input handling, files, API, configuration and logging (V5, V7, V12, V13, V14).
>
>   The High items were then re-read by hand to confirm them.
> - **OWASP ZAP baseline scan** (passive) against `https://www.m3hungry.com`:
>   0 failures, 24 warnings (see the end of this file).
> - **OWASP ZAP full scan** (active) against a local copy, using a throwaway database
>   copied from dev: 0 failures, 11 warnings, all noise or already listed.
>
> **How to use this list**
> - Tick `[x]` an item only once it is merged, and add the commit hash:
>   `- [x] **S1-01** … (abc1234)`.
> - One branch from `origin/master` per item, or per tightly related group.
> - Every fix gets a regression test that fails without it. Security fixes rot silently.
> - Follow the doc-sync rule in `CLAUDE.md`. `/api/v1` changes also update
>   `docs/implementation/new_dec_specs/mobile_api_spec.md`. S1-01 and S1-05 change mobile
>   login behaviour: tell the mobile app before deploying.
> - The `file:line` references are as of `4bb86f2ff`. Re-check them before editing.
> - Effort: **S** = under a day · **M** = 1–3 days · **L** = a week or more.
> - ASVS ids are in brackets.

---

## Phase S1: High (fix before anything else)

- [ ] **S1-01 Mobile Google and Facebook login accept tokens issued to other apps** [V2.5 / V3.5.3] · S
  - **Where:** `apps/mehungry_web/lib/mehungry_web/api/oauth_verifier.ex:46-84`.
  - **Google:** the ID token is checked only with `tokeninfo` returning 200. `aud` is never
    compared with our client ids, and `email_verified` is never checked.
  - **Facebook:** the access token is used on `/me` without checking which app it belongs to.
  - **Risk:** `OAuth.find_or_create_from_profile` (`o_auth.ex:150`) links by email. Any Google
    ID token or Facebook token that some *other* app obtained for a victim can therefore be
    replayed to `POST /api/v1/auth/oauth/{google,facebook}`. That is a full takeover of the
    victim's account, and it includes the admin account, since admin is decided by email.
  - **Fix, Google:** require `aud` ∈ {Android, iOS, web client ids} and `email_verified == "true"`.
    Better still, verify the JWT locally against Google's JWKS, the way Apple tokens are
    already verified.
  - **Fix, Facebook:** call `GET /debug_token?input_token=…&access_token=<app token>` and
    require `data.app_id == FACEBOOK_CLIENT_ID` and `data.is_valid`.
  - **Tests:**
    - a wrong `aud` is refused;
    - an unverified email is refused;
    - a token from a foreign Facebook app is refused.
  - Apple is already correct. Use it as the model.

- [x] **S1-02 Stored XSS through JSON-LD** [V5.3.3] · S
  - **Where:** `apps/mehungry_web/lib/mehungry_web/views/layout/templates/head.html.heex:233,238`.
    These lines render `raw(Jason.encode!(…))` inside `<script type="application/ld+json">`.
  - **Why it breaks:** Jason's default escaping leaves `</script>` intact (confirmed). The data
    includes user content: recipe title, description and author (`recipe_seo.ex:104,118`),
    published meal plans and nutritionist pages.
  - **Risk:** a public recipe titled `</script><script>…</script>` runs script for every
    visitor of its page, admins included. There is no CSP to stop it (S3-01).
  - **Fix:** `Jason.encode!(x, escape: :html_safe)` in both places. Grep for any other
    `raw(Jason.encode!` too.
  - **Test:** render a recipe page whose title contains `</script>` and assert the response
    holds no literal `</script><script>`.

- [x] **S1-03 Account deletion can be triggered from another site** [V3.5 / V4.2.2] · S
  - **Where:** `router.ex:804`, `get("/users/delete", UserSessionController, :delete_user)`.
    There is no CSRF token and no confirmation.
  - **Cookie:** the session cookie (`endpoint.ex:15-19`) sets neither `same_site` nor `secure`.
    The ZAP baseline confirmed this on prod.
  - **Risk:** a link, or `<img src=…/users/delete>`, on any site deletes the logged-in
    visitor's account and all their data.
  - **Fix:**
    - make it `delete` (or `post`) with the CSRF token, behind a confirmation step (password
      for password users, or typing the email);
    - add `same_site: "Lax"` and `secure: true` to `@session_options`;
    - make `GET /users/log_out` a `delete` too (same issue, nuisance only).
  - **Tests:**
    - `GET /users/delete` no longer deletes;
    - `DELETE` without a CSRF token is refused.

- [x] **S1-04 Mass assignment lets a nutritionist move files and visits across accounts** [V4.2.1 / V5.1.3] · S
  - **Client file:** `client_detail.ex:503` passes the raw socket params from
    `"save_client_details"` to `update_client_record/2`. `ProfessionalClient.changeset`
    (`professional_client.ex:69-73`) casts `:professional_id` and `:user_id` (confirmed).
    - A crafted socket event re-points the file, with its visits and weights, at any user.
      The fake visits then appear in that user's own "My progress".
    - The same event can plant the file in another nutritionist's roster.
    - **Check while fixing:** whether `/nutritionist/records/:id` (`client_record.ex:44`)
      then shows the victim's self-reported allergies or intolerances to the attacker
      (`client_reported_allergies/2`). If it does, this is a cross-account health-data leak.
  - **Visit note:** `update_visit` (`client_detail.ex:1061`) passes raw params, and
    `ConsultationNote.changeset` casts `:professional_client_id` (confirmed). A note can be
    moved into another nutritionist's client file.
  - **Fix:**
    - split the changesets: an "edit" changeset that never casts ownership keys, with
      `professional_id`/`user_id`/`professional_client_id` set only on the server (in
      `ensure_client_record`, the CSV importer and `create_visit`);
    - grep the other `cast(` lists for `_id` ownership fields reached from user params.
  - **Tests:**
    - a forged `user_id`/`professional_id` in `save_client_details` is ignored;
    - a forged `professional_client_id` in `save_visit` is ignored.
  - **Done (branch `security-s1-a`):** `create_changeset/2` on `ProfessionalClient`,
    `ConsultationNote` and `Article` is the only place the owner id is cast; the edit
    `changeset/2` ignores it. **Also found:** the article editor passed form params to
    `Article.changeset`, which cast `professional_profile_id`, so a nutritionist could publish
    an article under another nutritionist's profile. Fixed the same way. Services, intakes,
    appointments and profiles already overwrite the owner id on the server.
  - **Answer to the check:** yes, it was a cross-account health-data leak. A file re-pointed
    at a user showed that user's self-reported allergies and intolerances on
    `/nutritionist/records/:id` (`client_allergies/2` → `client_reported_allergies/2`) whenever
    that user had granted clinical consent. The consent is per user, not per nutritionist, so
    consent given to their own nutritionist was enough. To check prod for past abuse, look for
    files with no matching assignment, ever:
    `select pc.id from professional_clients pc left join tutor_client_assignments a on a.professional_id = pc.professional_id and a.client_id = pc.user_id where a.id is null;`
    (past clients whose link was removed, and some CSV imports, also appear: check those by hand.)

- [ ] **S1-05 Pre-registration takeover and the API skipping email confirmation** [V2.1 / V2.5 / V3.7] · M
  - **API skips confirmation:** `api/v1/session_controller.ex:20-29` mints a bearer token at
    register. `login` and `Api.Auth.verify` never check `confirmed_at`, although the web side
    refuses unconfirmed users (`user_auth_live.ex:18`).
  - **Pre-hijack:** an attacker registers `victim@…` with a password. When the real owner
    later signs in with Google, `maybe_confirm_user` (`o_auth.ex:169`) confirms that account
    but keeps the attacker's password and tokens.
  - **Fix:**
    - when an OAuth sign-in confirms a previously unconfirmed account, clear
      `hashed_password` and delete all its `users_tokens`;
    - refuse API login for unconfirmed users, or give them a short-lived limited token
      (coordinate with the mobile app's signup flow).
  - **Tests:**
    - after OAuth confirms an account, the old password no longer logs in;
    - after OAuth confirms an account, the old API token is rejected.

---

## Phase S2: Medium

- [ ] **S2-01 No brute-force limit on login and password reset** [V2.2.1] · S
  - **Where:** `POST /users/log_in` (`user_session_controller.ex:14`),
    `POST /api/v1/auth/login` (`session_controller.ex:42`) and `POST /users/reset_password`.
    Only registration is throttled.
  - **Fix:** `RateLimit.hit` per IP **and** per target email, e.g. 10 per 15 min. Return the
    same error text either way.

- [ ] **S2-02 The rate limiter trusts `X-Forwarded-For`** [V2.2.1] · S
  - **Where:** `registration_throttle.ex` and `session_controller.ex` `client_ip/1` take the
    *first* XFF entry, which the client controls. A random header per request bypasses every
    limit.
  - **Also:** `RateLimit` is per-node Cachex, so the 2 Fly machines each give the full budget.
  - **Fix:** use `Fly-Client-IP` (set by the Fly proxy) and share one `client_ip/1` helper.
    Per-node counting is acceptable if documented; otherwise halve the limits.

- [ ] **S2-03 Production logging level and parameter filtering** [V7.1.1 / V7.1.2] · S · *(verify on prod)*
  - **Level:** `prod.exs` and `runtime.exs` set no `:logger` level, so Ecto debug logs (SQL
    *with parameters*: emails, clinical values, tokens) may reach `fly logs`.
  - **Filtering:** `:filter_parameters` is not configured, so `token`, `code`, `id_token`,
    `refresh_token` and `provider_token` are logged in request params.
  - **Fix:**
    - `config :logger, level: :info` in prod;
    - `config :phoenix, :filter_parameters, ~w(password token code id_token access_token refresh_token provider_token secret signature)`.
  - **Check first:** `fly logs --no-tail | grep -c "QUERY OK"`.

- [ ] **S2-04 SSRF in recipe import from URL** [V12.6.1 / V5.2.6] · M
  - **Where:** `apps/mehungry/lib/mehungry/ai/recipe_url_import.ex:60-80` checks only the
    scheme and host, then fetches with `follow_redirect: true` and no size cap.
  - **Risk:** a paying user can make the server fetch `127.0.0.1`, Fly `*.internal` / `fdaa::`
    addresses, or a public URL that redirects to one. The page text is echoed back through
    the generated recipe.
  - **Fix:** a shared `Mehungry.SafeFetch`:
    - resolve the host and reject loopback, private, link-local, ULA (`fdaa::/16`) and
      `.internal` addresses;
    - follow redirects manually and re-check each hop;
    - cap the body (e.g. 2 MB) and set a timeout.
  - **Test:** `localhost`, `10.x`, `[::1]` and a redirect to one are all refused.

- [ ] **S2-05 SSRF through a recipe's `image_url`** [V12.6.1] · S
  - **Where:** the API accepts any `image_url` (`api/v1/recipe_controller.ex:123,134,150`).
    `insight_graphic.ex:70` fetches it server-side and hands the bytes to libvips.
  - **Fix:** accept only URLs on our own storage host, or route the fetch through
    `SafeFetch` (S2-04).

- [ ] **S2-06 Uploads: no content-type allow-list** [V12.1.1 / V12.2.1] · S
  - **Where:**
    - `api/v1/upload_controller.ex:24-46` stores whatever `content_type` the client sends
      in the public bucket;
    - the recipe form uses `accept: :any` (`create_recipe_live/index.ex:47`);
    - the file extension comes from the client's MIME type (`uploads.ex:20`).
  - **Risk:** HTML or SVG hosted on our Supabase public bucket can be used for phishing.
    Our own origin is not affected.
  - **Fix:**
    - allow-list `image/jpeg|png|webp` in the controller and the LiveView;
    - set **Allowed MIME types** and a **size limit** on both Supabase buckets
      *(dashboard: check what is set now)*.

- [ ] **S2-07 Disconnecting Google Calendar does not revoke the grant at Google** [V8.3.2] · S
  - **Where:** `disconnect_google_calendar/1` (`professionals.ex:2469`) and account deletion
    only delete local rows.
  - **Why it matters:** Google's user-data policy expects a disconnect to end our access,
    and the verification reviewers look at this.
  - **Fix:**
    - `POST https://oauth2.googleapis.com/revoke` with the refresh token before deleting, in
      both paths;
    - if revoking fails, log it and still delete locally;
    - update `docs/implementation/professionals/integrations/google_meet.md` and the privacy
      policy wording if needed.

- [ ] **S2-08 Account deletion leaves files in storage** [V8.3.2 / GDPR Art. 17] · M
  - **Where:** `Admin.delete_user/1` (`accounts/admin.ex:170-325`) deletes rows only.
    Progress photos in the **private** bucket (body photos) and recipe images stay.
  - **Fix:**
    - before the DB delete, list the user's objects (photo keys from `progress_photos`,
      recipe `image_url`s on our host) and `Storage.delete` them;
    - use an Oban job so a slow storage API doesn't block the request.
  - **Ties in with:** S3-04 (prefixing keys with the user id makes this a single prefix delete).

- [ ] **S2-09 OAuth tokens stored in plain text** [V6.1.1 / V6.4.1] · M
  - **Where:**
    - `professional_google_accounts.access_token` / `refresh_token` (`google_account.ex:22`);
    - `users.instagram_token`, `facebook_token`, `pinterest_token`, `tiktok_token`
      (`user.ex:15-18`).
  - **Risk:** a database dump or a stray `inspect` in logs gives long-lived refresh tokens.
  - **Fix:**
    - `cloak_ecto` encrypted fields, with the key in a Fly secret;
    - `redact: true` on the fields;
    - a one-off migration that re-writes the existing rows encrypted.

---

## Phase S3: Low / hardening

- [ ] **S3-01 Content-Security-Policy** [V14.4.3] · M
  - **Now:** the `:browser` and `:admin_browser` pipelines send no CSP (also flagged by ZAP).
  - **Fix:**
    - start with `Content-Security-Policy-Report-Only` covering
      `script-src 'self'` + GA + Turnstile + the CDNs actually in use;
    - watch the reports, then enforce;
    - add `Permissions-Policy` while there.
- [ ] **S3-02 `check_origin: false` in prod** [V14.5] · S
  - **Where:** `config/prod.exs:31`.
  - **Fix:** set it to `["https://www.m3hungry.com", "https://m3hungry.com"]`. The mobile app
    sends no `Origin`, so check that its websocket still connects.
- [ ] **S3-03 `javascript:` URLs accepted in link fields** [V5.1.4] · S
  - **Where:** `professional_profile.website_url`, recipe `original_url` and appointment
    `meeting_url` are rendered as `href` with no scheme check.
  - **Fix:** a `validate_change` that requires the scheme to be `http` or `https`.
- [ ] **S3-04 Progress-photo storage keys are not tied to the user** [V4.2.1] · S
  - **Where:** `progress_controller.ex:149` attaches any `upload_id`.
  - **Fix:** make keys `progress_photos/<user_id>/<uuid>` and check the prefix when attaching.
- [ ] **S3-05 An open client page keeps access after the client unlinks** [V4.1.3] · S
  - **Where:** ClientDetail and ClientCalendar check the assignment only at mount.
  - **Fix:** re-check it in the write handlers, or subscribe to an unlink broadcast and redirect.
- [ ] **S3-06 One admin check** [V4.1.1] · S
  - **Now:** `subscriptions.ex:201` and `ai/bot/notifier.ex:5` hard-code the owner email.
  - **Fix:** route every check through `Accounts.admin?/1` / config.
- [ ] **S3-07 Consent scope matches the consent text** [V4.1] · S
  - **Now:** ClientDetail shows sign-up answers and the food diary without clinical consent,
    although the consent wording names questionnaire answers.
  - **Fix:** decide what consent covers, then either gate these or narrow the wording.
- [ ] **S3-08 Test-account seeding in prod** [V2.10.4] · S · *(verify on prod)*
  - **Where:** `/test-accounts/seed` is live whenever `TEST_ACCOUNTS_TOKEN` is set, and
    `test_accounts.ex:27` commits a password.
  - **Check:** `fly secrets list`, and look for `bot*@mehungry.test` users in prod.
  - **Fix:** remove the route outside test, or generate the password per environment.
- [ ] **S3-09 Logout and session tidy-ups** [V3.3] · S
  - remove the unused `POST /auth/logout` (`auth_controller.ex:13`), which only clears the
    session, or delegate it to `UserAuth.log_out_user`;
  - store session and API tokens hashed (they are raw in `users_tokens`);
  - shorten claim links from 365 days to 30;
  - drop cached Facebook tokens from `:cache_user_tokens` on account deletion.
- [ ] **S3-10 Smaller items** · S
  - `CacheRawBody` copies every JSON body and crashes on `{:more, …}`: restrict it to
    `/webhooks/stripe`.
  - The Stripe signature parser keeps only the last `v1=`, which breaks while rolling a secret.
  - Remove `Plug.Static at "/static/images", from: "media/"` (`endpoint.ex:50`) if unused.
  - Static files (served before the router) lack HSTS: add `Plug.SSL`-style HSTS in the endpoint.
  - `canonical_email` strips `+tag` on every domain, not only Gmail. Low; review with
    `security.md` §2.

---

## What passed

- **Passwords:** Bcrypt, a minimum of 12 characters, timing-safe failed logins, passwords
  redacted.
- **Sessions:** session renewed on login, tokens wiped on password reset, LiveView
  disconnected on logout.
- **OAuth:** `state` checked on every OAuth strategy, the connect-vs-login intent is
  explicit, and the Google Calendar callback is bound to the logged-in user.
- **Apple Sign In:** signature, `iss`, `aud` and `exp` all verified.
- **Registration:** Turnstile and a throttle (bypassable, see S2-02).
- **Routes:**
  - `/professional/**`, `/dashboard`, `/oban` and `/beam_scope` are admin-gated;
  - `/nutritionist/**` is Pro-gated;
  - `/metrics` uses a constant-time token check;
  - `/dev/*` is compiled only in dev.
- **Ownership:** nutritionist events that take an id, and every `/api/v1` resource that
  takes an id, are owner-scoped (the exceptions are listed in S1-04 and S3-04).
- **SQL:** parameterised everywhere; no `String.to_atom`, `binary_to_term` or shell calls
  on user input.
- **Redirects:** no open redirects; `return_to` is restricted to local paths.
- **Stripe webhook:** HMAC with a constant-time compare, timestamp tolerance, fails closed.
- **CSRF:** on both browser pipelines; the API uses bearer tokens without cookies.
- **Dependencies:** current (Phoenix 1.7.23, LiveView 1.2.5, Plug 1.20.2).

---

## ZAP results

### Baseline (passive) on production, 2026-12-12

0 FAIL, 24 WARN, 47 PASS. Report: re-run with
`docker run --rm -v "$PWD":/zap/wrk ghcr.io/zaproxy/zaproxy:stable zap-baseline.py -t https://www.m3hungry.com -m 5 -j -a -r report.html`.

**Warnings that matter**
- Cookie without `Secure` / `SameSite` (S1-03).
- No CSP and no Permissions-Policy (S3-01).
- No HSTS or `nosniff` on static files (S3-10). HTML responses have both.

**Noise or accepted**
- Missing anti-CSRF tokens on GET search forms.
- "Full path disclosure" on login redirects (it is only `/users/log_in`).
- Base64 and timestamp disclosure (the signed session cookie, asset digests).
- Suspicious comments.
- A missing SRI attribute on the Turnstile script, which Cloudflare does not version.
- `Server: Fly/…` (set by the platform).
- COEP and Sec-Fetch headers.

### Full (active) scan on a local copy, 2026-12-13

**Result:** 0 FAIL, 11 WARN, 139 PASS over 282 URLs, unauthenticated.

**Setup:** a dev server on a throwaway copy of the dev database (`mehungry_zap`), with Oban
off. Never run this against production.

**Warnings**
- **Path Traversal (×2, low confidence):** false positive. ZAP sent `return_to=el` to
  `/users/language/:locale`, which accepts only local paths and just redirects.
- **Missing anti-clickjacking header, debug error messages:** only on
  `/phoenix/live_reload/frame`, which exists only in dev.
- **No CSP / Permissions-Policy / SameSite:** already covered by S1-03 and S3-01.
- **Absence of anti-CSRF tokens, full path disclosure, CORP, `nosniff` on static files:**
  the same noise as the baseline scan, or S3-10.

**Limitation:** the scan was unauthenticated, so the nutritionist workspace and `/api/v1`
were covered by the code review only. An authenticated ZAP run (session cookie + bearer
token) is a possible follow-up.

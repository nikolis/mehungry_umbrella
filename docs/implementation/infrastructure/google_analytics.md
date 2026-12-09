# Google Analytics (GA4)

## Config

`config/runtime.exs` sets `config :mehungry_web, ga_measurement_id: System.get_env("GA_MEASUREMENT_ID", "G-JPGJG6GCSK")`, read via `Application.get_env(:mehungry_web, :ga_measurement_id, "G-JPGJG6GCSK")` in `head.html.heex`. Override with the `GA_MEASUREMENT_ID` env var per-environment.

## Consent Mode v2

`gtag.js` loads on most pages (`head.html.heex`), but consent state gates what it's allowed to do with it:

```js
gtag('consent', 'default', { analytics_storage: '<granted|denied>' });
gtag('config', measurement_id, { send_page_view: false });
```

`analytics_storage` is derived from `@conn.assigns[:cookie_consent]` (set by `MehungryWeb.Plugs.CookieConsent`): `:accepted` → `granted`, `:declined`/`:pending` → `denied`. When denied, gtag automatically downgrades every hit to an anonymous **cookieless ping** — no `_ga`/`_gid` cookie, no persistent client ID — which still feeds GA4's aggregate/modeled reporting. This is Google's built-in mechanism for "basic signal pre-consent, full per-user tracking post-consent"; no app code branches on consent state beyond this one flag. The banner is shown on every page except the nutritionist workspace (`/nutritionist` and
`/nutritionist/…`; until 2026-12-10 the check also caught the public `/nutritionists` pages
without a locale prefix, so they never asked). `ConsentController.accept/decline` does a full-page redirect, so the next `head.html.heex` render picks up the new state automatically. That redirect goes back to the page the banner was on **with its query string** (path + query of the Referer, never the host), so an ad visitor's `utm_*` and `gclid` are still in the URL on the first consented page view — without that, GA4 files the session as direct, Google Ads can't tie the conversion to the click, and no Clarity recording URL contains `utm_campaign=`.

`ad_storage` and `ad_user_data` follow the same cookie choice as `analytics_storage` (so Google Ads conversion measurement is consented, or cookieless/modeled when declined); `ad_personalization` is **always `denied`** — no remarketing or ad personalisation. An optional Google Ads tag (`gtag('config', 'AW-…')`) is emitted when `GOOGLE_ADS_ID` is set (`:google_ads_id`); it isn't needed when conversions are imported from GA4 key events.

### Microsoft Clarity

When `CLARITY_PROJECT_ID` is set (`:clarity_project_id`), `head.html.heex` loads the Clarity tag — **only** for visitors who accepted cookies (and never on localhost / team accounts, same `ga_enabled` gate). Used to watch how ad visitors use the landing page. Listed in the cookie + privacy policies.

### Suppression (localhost + team accounts)

`head.html.heex` computes a `ga_enabled` flag and omits the `gtag.js` script tags entirely when it's false, so no measurement hits are sent for that request. GA is suppressed when:

- the request host is `localhost` or `127.0.0.1` (local dev), **or**
- the signed-in `@conn.assigns[:current_user].email` is in the owner/team blocklist (`ga_blocked_emails` in `head.html.heex`).

Because every listener in `app.js` (`phx:page-loading-stop` page views, `phx:ga_event` custom events) guards on `typeof gtag === "function"`, omitting the script cleanly no-ops all tracking — no other wiring changes.

### Headless / automated browsers

The `gtag.js` loader and the Clarity tag are wrapped in `if (!navigator.webdriver) { … }` in `head.html.heex`. Headless browsers and automation drivers (Puppeteer, Playwright, Selenium, chromedriver) set `navigator.webdriver = true`, so for them `gtag.js` is never requested and `gtag` is never defined — no hit reaches GA4. This is the gtag.js equivalent of a GTM "blocking trigger" on the GA4 tag (we don't use GTM). It only stops bots that admit to being automated; scrapers that hide the flag still show up and must be handled with GA4's built-in bot filtering or data filters. Our own Wallaby tests run under chromedriver, so they don't send GA hits either.

## SPA page views

This is a LiveView SPA — after the first full load, navigation happens via websocket patches, not new HTTP requests, so GA's automatic page_view (which only fires once, at script load) can't see in-app navigation on its own. Fix: `send_page_view: false` in the `gtag('config', ...)` call above, plus a manual `page_view` fired from a global listener in `assets/js/app.js` on the native LiveView lifecycle event `phx:page-loading-stop` (fires after every full load, `live_navigate`, and `live_patch`, once the URL/title have updated). This is the single source of all page_view events — do not re-enable `send_page_view` without removing this listener, or every navigation will double-count.

## Custom events

Two mechanisms, depending on whether the triggering code runs in a LiveView or a plain controller:

- **LiveView → `MehungryWeb.GoogleAnalytics.track(socket, event_name, params \\ %{})`** (`lib/mehungry_web/google_analytics.ex`) — wraps `push_event(socket, "ga_event", %{name: ..., params: ...})`. A generic listener in `app.js` (`phx:ga_event`) forwards these to `gtag('event', name, params)`. No consent check needed at either end — Consent Mode handles the pre-consent downgrade automatically.
- **Controller → one-shot flash.** `put_flash(:ga_event, Jason.encode!(%{name: ..., params: ...}))` before a redirect. `root.html.heex` reads `Phoenix.Flash.get(@conn.assigns.flash, :ga_event)` once (inside `<body>`, ahead of `{@inner_content}`) and emits an inline `gtag('event', ...)` call. Flash is consumed on read, so this can't double-fire on refresh/reconnect. The flash must be set **before** anything that sends the response — in particular before `UserAuth.log_in_user/3`, which issues the redirect itself; a flash set after it is silently dropped (this is how OAuth sign-ups once stopped firing `sign_up`; locked by `auth_controller_test.exs`). Used today for `sign_up` (`user_registration_controller.ex`, `auth_controller.ex`); reusable as-is for future controller-driven events (email confirmation, login).

Module is named `GoogleAnalytics`, not `Analytics`, to avoid confusion with the unrelated in-house visit dashboard at `MehungryWeb.ProfessionalLive.AnalyticsLive` (built on `Mehungry.Meta` + Presence — a separate, first-party system with no relationship to GA).

## Event catalog

| Event | Trigger | File | Params |
|---|---|---|---|
| `page_view` | every full load / `live_navigate` / `live_patch` | `app.js` (`phx:page-loading-stop`) | `page_location`, `page_path`, `page_title` |
| `sign_up` | registration success (email) **or** first OAuth login that creates the account (`:created`, not returning logins) | `user_registration_controller.ex`; `auth_controller.ex` (`maybe_track_signup/3`) | `method: "email" \| "facebook" \| "google"` |
| `search` | non-empty recipe search | `recipe_browser_live/index.ex` | `search_term` |
| `create_recipe` | new recipe created (not edits) | `create_recipe_live/index.ex`, `save_recipe(socket, :index, ...)` | `recipe_id` |
| `add_to_meal_plan` | meal added to the calendar (new, not edits) | `calendar_live/meal_form_component.ex`, `save_user_meal(socket, :new, ...)` | `meal_type` |
| `begin_checkout` | subscribe/subscribe_nutritionist clicked, before Stripe redirect | `upgrade_live/index.ex` | `currency`, `value`, `items: [%{item_name: tier}]` |
| `purchase` | Stripe checkout returns `stripe_status=success` | `upgrade_live/index.ex`, `handle_params/3` | `currency`, `value`, `transaction_id`. Guarded against double-firing on refresh by `push_patch(to: "/upgrade")`, which strips the query params from the URL right after tracking. |

Lower-priority engagement events (post upvote/downvote, share, infinite scroll) are intentionally out of scope — add them the same way, via `MehungryWeb.GoogleAnalytics.track/3`, only in success branches.

## Adding a new event

From a LiveView: `socket |> MehungryWeb.GoogleAnalytics.track("event_name", %{key: value}) |> ...`. From a controller (pre-redirect, no LiveView involved): `put_flash(:ga_event, Jason.encode!(%{name: "event_name", params: %{key: value}}))`. Prefer [GA4's reserved event/param names](https://support.google.com/analytics/answer/9267735) (`search_term`, `transaction_id`, `currency`, `value`, `items`, etc.) where one exists, matching what `begin_checkout`/`purchase`/`search` already do.

## Sign-up attribution

GA4 only sees consented visitors, so "how many sign-ups did campaign X bring?" is answered **server-side**:

- `MehungryWeb.Plugs.CaptureAcquisition` (in the `:browser` pipeline) stores the **first** campaign-tagged GET in the session (`"acquisition"`): UTM params, ad click ids (`gclid`/`gbraid`/`wbraid`/`fbclid`), landing path, external referrer host, timestamp. Untagged visits store nothing; first touch wins; values capped at 150 chars. A bare Google click id (Ads auto-tagging adds no UTMs) is labelled `google / cpc`; a bare `fbclid` is labelled `facebook`.
- On sign-up, `CaptureAcquisition.record_signup/3` → `Accounts.record_signup_acquisition/4` (`Mehungry.Accounts.Acquisition`) writes one `user_acquisitions` row — email registration (`UserRegistrationController`) and new OAuth accounts (`AuthController`, `:created` only; it must run **before** `UserAuth.log_in_user/3`, which clears the session). Every sign-up gets a row, untagged ones with nil source ("direct / organic"). Click ids are kept only when `cookie_consent == :accepted`; attribution failures are logged and never block sign-up.
- `Accounts.signups_by_source/1` (sign-ups, confirmed, paid/trialing per source/medium/campaign) is shown on `/professional/analytics` ("Sign-ups by source — last 30 days").
- Tag every ad's final URL with UTMs (e.g. `?utm_source=google&utm_medium=cpc&utm_campaign=uk_nutritionists_test`) so campaigns are distinguishable; keep Google Ads auto-tagging on as well.

## Verifying

Enable `gtag('set', 'debug_mode', true)` in devtools, drive the flow, and watch GA4 DebugView. Pre-consent, hits should appear as cookieless/modeled with no `_ga`/`_gid` cookie set (check the Application tab); after accepting, subsequent hits should carry a stable client ID. Confirm `page_view` count matches navigation count exactly (no dupes from `send_page_view` accidentally re-enabled, no misses from a broken `phx:page-loading-stop` listener).

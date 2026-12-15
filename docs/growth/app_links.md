# Mobile app links (Android + iOS)

The app is published on both stores, listed as "m3hungry":

- **Android** — Google Play,
  `https://play.google.com/store/apps/details?id=com.mehungry.app`
- **iOS** — App Store (released 2026-12-15),
  `https://apps.apple.com/app/m3hungry/id6829215390` (bundle `com.mehungry.ios`)

This doc lists every place the web product and its emails link to them, and
the rules for adding another. **Rule: wherever the Android app is linked, the
iOS app is linked too** (the mobile strip is the one exception — it shows only
the visitor's own platform).

## One builder

- The listing URLs are two config keys in `config/config.exs`:
  `config :mehungry, :android_app_url` and `config :mehungry, :ios_app_url`.
- `Mehungry.AppLinks.android_url(source, placement, locale)` builds every Play
  link. It appends the Play Store language (`hl=el` for Greek, else `en`) and
  an install referrer `utm_source=<source>&utm_medium=<placement>`, so Play
  Console → *Acquisition* shows which placement brings installs.
- `Mehungry.AppLinks.ios_url(source, placement, locale)` builds every App
  Store link. It appends the campaign token `ct=<source>-<placement>`; App
  Store Connect → *App Analytics → Sources* reports it once the provider token
  is set as `config :mehungry, :ios_app_provider_token` (App Store Connect's
  provider ID — not set yet, so `ct` is carried but not yet attributed). The
  App Store chooses the page language from the visitor's storefront, so there
  is no language parameter.
- Web code calls `MehungryWeb.AppLinks.android_url(placement)` /
  `ios_url(placement)` (source `web`, locale from Gettext). Emails call the
  private `android_app_url/2` / `ios_app_url/2` in `Accounts.UserNotifier`
  (source `email`).

Never hard-code a URL; give each new placement its own `placement` name, and
use the same name for both stores.

## Placements

| Placement (`utm_medium` / `ct`) | Where | Who sees it | Form |
|---|---|---|---|
| `mobile_strip` | `views/layout/templates/live.html.heex` + `Hooks.AndroidAppBanner` | Logged-in people in an Android or iOS browser, below `md` | Floating card above the bottom bar — only the visitor's platform's link |
| `client_hub` | `/my-nutritionist` (`MyNutritionistLive.Index`), above Messages | Clients connected to a nutritionist | Card: "Get notified when your nutritionist replies" + an Android and an iPhone link |
| `profile` | `/profile` hero links (`ProfileLive.Show`) | The profile owner | Two text links ("Android app", "iPhone app") |
| `nutritionist_share` | `/nutritionist/invitations` | Nutritionists | Two copyable links (Android, iPhone) to pass to clients |
| `landing` | `/welcome`, the **Clients** audience card ("Your nutritionist's plan, in your pocket.") | Clients and nutritionists evaluating the product | Both official badges |
| `eat_well` | `/eat-well` "On your phone" card (`SelfGuidedLive`) | Self-guided users | Both official badges |
| `landing_footer` | `/welcome` footer (shared landing footer) | Anyone | Two text links |
| `trial` | `/trial` hero | Anyone with the link | Both official badges |
| `trial_email` | `deliver_trial_welcome/3` | `/trial` signups — the store(s) they ticked | Email button (first store) + text link (second) |
| `appointment_accepted_email` | `deliver_appointment_accepted/5` | A client whose booking was accepted | One line in the footer note with both links |

Search engines get two `MobileApplication` JSON-LD nodes (`#android-app`,
`#ios-app`) in `head.html.heex` (see `seo.md`).

### The mobile strip

It is rendered hidden and only for logged-in users — an anonymous search
visitor is there to read and find a nutritionist, not to install. It holds both
links, each hidden; the hook works out the platform (Android, or iPhone/iPad —
iPadOS reports a Mac user agent, so a Mac UA with a touch screen counts as
iOS), un-hides that link and shows the strip, provided the URL has no
`booking=` / `src=app` parameter (a return trip from the app's own browser tab)
and it has not been dismissed in the last 90 days. On any other platform it
stays hidden. Closing it **or** tapping through counts as a dismissal
(`localStorage` key `mh:android_app_banner_dismissed_at` — kept from the
Android-only days so earlier dismissals still hold). It floats
(`position: fixed`) so showing it never shifts the page, and carries
`phx-update="ignore"` so a LiveView patch does not re-hide it.

## Where the link must not go

- **The client onboarding invite email** (`deliver_client_onboarding_invite/4`).
  The invited person's managed account can only be claimed on the web
  (`/claim/:token`); installing first leaves them with no login or a duplicate,
  unconnected account. A test guards this (for both stores). The hub card
  reaches them right after they claim.
- **The shared email layout footer.** `html_layout` also serves password resets
  and nutritionist-facing mail; add the links per email, where the recipient is
  a client with a reason to install.
- **The landing nav, hero and bottom CTA.** The landing leads with
  nutritionists; "Start your practice" stays its only primary action.
- **Anonymous public pages** (recipes, foods, nutritionist profiles), where it
  would compete with reading or booking.

## Badge rules

`<.google_play_badge placement="…" />` and `<.app_store_badge placement="…" />`
(`core_components.ex`) render the official store artwork, English or Greek by
locale, unmodified:

- Google: `priv/static/images/google-play-badge-{en,el}.png`, from Google's
  badge generator. The PNG includes its own clear space.
- Apple: `priv/static/images/app-store-badge-{en,el}.svg` ("Download on the
  App Store", black), from Apple's marketing tools
  (`toolbox.marketingtools.apple.com`). The component fills the same share
  of the box height with the artwork as Google's PNG does (67% English, 77%
  Greek), so passing the **same height class** as the Google
  badge gives the same visible height (checked side by side on `/trial`); keep
  the badges' own gap (≥ `gap-2`) between them for clear space.

Both stores' guidelines apply:

- use the artwork as supplied — no recolouring, cropping or redrawing, and no
  store logo on a custom button (use a plain text link instead);
- size by height only;
- show each trademark line on the same page — `<.google_play_trademark />`
  and `<.app_store_trademark />`.

The badges are for the marketing surfaces (landing, `/eat-well`, `/trial`).
App chrome and emails use text links.

`priv/static/` is git-ignored; like the other tracked images there, the badge
files need `git add -f`.

## Not done yet

- A one-off "the app is live" email to the existing `BetaSignups`
  (Android testers, and now the iOS ones).
- Hiding the strip for users who already registered a push device.
- Setting `:ios_app_provider_token` so App Store campaign links are attributed.

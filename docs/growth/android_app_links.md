# Android app links

The Android app is published on Google Play
(`https://play.google.com/store/apps/details?id=com.mehungry.app`, listed as
"m3hungry"). This doc lists every place the web product and its emails link to
it, and the rules for adding another.

## One builder

- The listing URL is a single config key: `config :mehungry, :android_app_url`
  (`config/config.exs`).
- `Mehungry.AppLinks.android_url(source, placement, locale)` builds every link.
  It appends the Play Store language (`hl=el` for Greek, else `en`) and an
  install referrer `utm_source=<source>&utm_medium=<placement>`, so Play
  Console → *Acquisition* shows which placement brings installs.
- Web code calls `MehungryWeb.AppLinks.android_url(placement)` (source `web`,
  locale from Gettext). Emails call the private `android_app_url/2` in
  `Accounts.UserNotifier` (source `email`).

Never hard-code the URL; give each new placement its own `placement` name.

## Placements

| Placement (`utm_medium`) | Where | Who sees it | Form |
|---|---|---|---|
| `mobile_strip` | `views/layout/templates/live.html.heex` + `Hooks.AndroidAppBanner` | Logged-in people in an Android browser, below `md` | Floating card above the bottom bar |
| `client_hub` | `/my-nutritionist` (`MyNutritionistLive.Index`), above Messages | Clients connected to a nutritionist | Card: "Get notified when your nutritionist replies" |
| `profile` | `/profile` hero links (`ProfileLive.Show`) | The profile owner | Text link |
| `nutritionist_share` | `/nutritionist/invitations` | Nutritionists | Copyable link to pass to clients |
| `landing` | `/welcome`, the **Clients** audience card ("Your nutritionist's plan, in your pocket.") | Clients and nutritionists evaluating the product | Official badge |
| `landing_footer` | `/welcome` footer | Anyone | Text link |
| `trial` | `/trial` hero | Anyone with the link | Official badge |
| `trial_email` | `deliver_trial_welcome/3` | `/trial` signups who ticked Android | Email button |
| `appointment_accepted_email` | `deliver_appointment_accepted/4` | A client whose booking was accepted | One line in the footer note |

Search engines get a `MobileApplication` JSON-LD node in `head.html.heex`
(see `seo.md`).

### The mobile strip

It is rendered hidden and only for logged-in users — an anonymous search
visitor is there to read and find a nutritionist, not to install. The hook
shows it when the browser is Android, the URL has no `booking=` / `src=app`
parameter (a return trip from the app's own browser tab), and it has not been
dismissed in the last 90 days. Closing it **or** tapping through counts as a
dismissal (`localStorage` key `mh:android_app_banner_dismissed_at`). It floats
(`position: fixed`) so showing it never shifts the page, and carries
`phx-update="ignore"` so a LiveView patch does not re-hide it.

## Where the link must not go

- **The client onboarding invite email** (`deliver_client_onboarding_invite/4`).
  The invited person's managed account can only be claimed on the web
  (`/claim/:token`); installing first leaves them with no login or a duplicate,
  unconnected account. A test guards this. The hub card reaches them right
  after they claim.
- **The shared email layout footer.** `html_layout` also serves password resets
  and nutritionist-facing mail; add the link per email, where the recipient is
  a client with a reason to install.
- **The landing nav, hero and bottom CTA.** The landing leads with
  nutritionists; "Start your practice" stays its only primary action.
- **Anonymous public pages** (recipes, foods, nutritionist profiles), where it
  would compete with reading or booking.

## Badge rules

`<.google_play_badge placement="…" />` (`core_components.ex`) renders Google's
official "Get it on Google Play" artwork, English or Greek by locale
(`priv/static/images/google-play-badge-{en,el}.png`, downloaded unmodified from
Google's badge generator). Google's brand guidelines apply:

- use the artwork as supplied — no recolouring, cropping or redrawing, and no
  Play logo on a custom button (use a plain text link instead);
- keep the built-in clear space (the PNG includes it; size by height only);
- show the attribution line on the same page — `<.google_play_trademark />`.

The badge is for the two marketing surfaces (landing, `/trial`). App chrome and
emails use text links.

`priv/static/` is git-ignored; like the other tracked images there, the two
badge files need `git add -f`.

## Not done yet

- A one-off "the app is live" email to the existing Android `BetaSignups`.
- Hiding the strip for users who already registered an Android push device.
- An iOS link — add `ios_url/3` beside `android_url/3` when the app ships, and
  switch the strip/cards by platform.

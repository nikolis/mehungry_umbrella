# Professional (Nutritionist) Public Profiles

How a nutritionist (`pro` tier) builds a rich, publicly discoverable profile, and how the
public directory + SEO surface works. Booking is documented separately in
`appointments_booking.md`.

## The profile (`Mehungry.Professionals.ProfessionalProfile`)

One row per user (`unique_index(:user_id)`). Beyond the original `specialization` + `bio`
(now the *short bio*), the schema carries public-facing detail and contact fields:

- **Identity:** `display_name`, `slug` (unique, URL key), `handle` (optional unique vanity
  handle for the personal short link — see below), `photo_url`, `is_public`.
- **Details:** `education`, `scientific_contributions`, `professional_achievements`.
- **Credentials (self-declared, P2-07):** `degree` (max 200), `licence_number` (the state licence
  to practise — "άδεια άσκησης επαγγέλματος" in Greece; max 40), and the professional
  association or register `registration_body` (e.g. ΠΣΔΔ, HCPC, CORU; max 80) +
  `registration_number` (membership or registration number; max 40). All optional. Shown in a
  **Credentials** block on the public profile (Degree · Licence to practise · Member of
  ‹body · number›) as entered — the old "as stated by the nutritionist" suffix is gone. A register
  whose public lookup we know gets a **Check the register** link
  (`MehungryWeb.PracticeLabels.register_lookup_url/1`; HCPC only so far — add others there).
  **Nothing is verified**, and the wording must never imply it is. The degree is also the
  `Person.hasCredential` in JSON-LD. On `/api/v1` since P2-07.
- **Practice (P2-07):** `specialties` — what they help with, from the **waitlist topic
  vocabulary** (`ProfessionalProfile.specialties/0` = `NutritionistWaitlist.Entry.topics/0` minus
  "other"), so the directory filter and waitlist matching use one list; `languages` — ISO 639-1
  codes from `ProfessionalProfile.languages/0`, shown in their own language ("Ελληνικά");
  `consults_in_person` (default true) / `consults_online` (default false). Edited in the
  **Your practice** section of the editor; shown as chips + "In person and online · Ελληνικά,
  English" in the profile header and on directory cards. Labels: `MehungryWeb.PracticeLabels`.
- **Services and prices** on the public profile come from the active `ProfessionalService` rows
  (set on `/nutritionist/payments`): name, length, description and price. Without online payments
  (`consultation_payments_enabled?` and the profile `payable?`) the price reads
  **"€50.00 · pay at the practice"**; the free intro reads "Free".
- **Workspace state:** `setup_hidden_at` — when the nutritionist hid the "Set up your
  practice" card on Today (5-E); set only by `Professionals.hide_setup_checklist/1`, never by the
  profile form. Not public, not on `/api/v1`.
- **Contact/location:** `city` (tidied on save — trimmed, spaces collapsed, each word
  title-cased, `ProfessionalProfile.normalize_city_name/1`, so "athens " and "ATHENS" are one
  directory city; migration `20261206140000` applied the same rule to existing rows), `region`, `office_address`, `phone`, `contact_email`,
  `website_url`, `timezone` (an IANA name such as `Europe/London`, picked in the
  **Weekly availability** section of the profile editor — a select of every canonical
  zone, pre-filled from the browser while nothing is saved; validated against the tz
  database, blank clears it. Weekly hours and all appointment times are read in this zone;
  a profile with none saved is treated as UTC and the editor says so).
- **Scheduling:** `appointment_slot_minutes` (see booking doc).
- **Payments:** `consultation_fee_cents`, `stripe_connect_account_id`,
  `stripe_charges_enabled` (see `docs/payments/nutritionist_payments_stripe_connect.md`).

**Slug** is generated from `display_name` by `ProfessionalProfile.slugify/1` and disambiguated
against existing rows by `Professionals` (`ensure_unique_slug/2` → `-1`, `-2`…). It is stable
once set.

**A lapsed subscription hides the profile.** A profile is public only while it is published **and**
its owner's Pro subscription hasn't ended (`Subscriptions.lapsed_nutritionist?/1`: a subscription
record that is no longer on the Pro tier — Stripe's `customer.subscription.deleted` sets it to free).
Every public surface reads one filter, `Professionals.listable_profiles_query/0`: the directory and
its city list, `/nutritionists/:slug`, `/@handle`, published articles and the sitemap; the same rule
refuses bookings (`request_appointment/4` → `{:error, :not_found}`, including from a connected
client's hub). A lapsed nutritionist opening the workspace is sent to `/upgrade?plan=pro` with a
message that their profile is hidden and clients can't book them until they renew (their clients and
records are kept). Renewing brings everything back. The owner account is never hidden.

**Publishing** is gated: `is_public` requires `display_name`, `city` and `bio`
(`validate_public_completeness/1`) so a live page always renders well and ranks locally.

**Who the directory lists (2026-12-09, worklist 5-I).** The directory promises "qualified
nutritionists and dietitians", so `listable_profiles_query/0` also needs the **professional title
(`specialization`) to say dietitian / nutritionist** (English or Greek: diet, nutri, διαιτ,
διατροφ) and **at least one stated credential** — `degree`, `licence_number` or
`registration_body`. Nothing is verified. A public page that doesn't qualify still works by its link
(and `/@handle`); the profile editor says what's missing (`#directory-gaps`, from
`Professionals.directory_gaps/1`: `:profession`, `:credential`, `:bio`). The sitemap, city list and
waitlist matching use the same query.

**Booking up front (5-I).** `Professionals.booking_summary/2` gives the lowest per-session price (a
package divided by its sessions; else the profile's consultation fee), whether a free intro is
offered, and the next bookable slot in three weeks; `MehungryWeb.BookingSummary` words it ("From
€50 · pay at the practice", "Free intro call", "Next free: Thu 11 Dec, 10:00"). The profile shows it
with a **Book a session** button under the name (`#profile-hero-book`); the booking card is
`#booking`, sticky on a wide screen, and on a phone a bar with the next free time and Book stays at
the bottom (`#profile-sticky-book`). **One press opens the booking (9-B):** the hero and phone-bar
buttons open the booking modal directly (they used to jump to `#booking`, where a third button had
to be pressed); the hero button is phone-only (on a wide screen the card beside it is the button)
and the card is hidden on a phone. Both are shown only while there is a free time. The directory
lists practitioners first; the "Are you a dietitian?" pitch comes after the list (9-B). Directory cards end with the price, the next free time and a
**Book** link to `#booking`; the city carries a map-pin icon (no 📍 emoji). The nutritionists'
public pages open **light** like the workspace unless the visitor chose otherwise.

6-G (2026-12-10): on these pages the first-visit language choice is a **strip above the header**
(`language_chooser variant={:banner}`), not the full-screen dialog the rest of the public site
uses — a visitor from Google sees the nutritionist first. Booking has **one label**, "Book a
session", everywhere (header, phone bar, booking card, its dialog); the last step stays "Confirm
request". The phone's Book bar sits above the cookie banner (`--cookie-banner-h`, set by the
banner). Cities are written in the page's language (`MehungryWeb.CityNames`: "Rethymno" →
"Ρέθυμνο" on Greek pages and the reverse, the main Greek and Cypriot cities; others as typed) —
display only, the filter keeps the stored value. The cookie banner is now shown on `/nutritionists`
pages too: its workspace exception matched `/nutritionists` as well as `/nutritionist/…`.

**Personal short link (`/@handle`)** — an optional, user-chosen vanity handle, distinct from the
auto-generated `slug` so the stable SEO URL never changes. `handle` is `[a-z0-9_]{3,30}`
(trimmed + downcased on write, blank clears it), uniqueness-constrained, and refuses a
reserved-words blocklist kept in sync with the router's top-level routes
(`ProfessionalProfile.@reserved_handles`). The link is a **redirect, not a page**:
`MehungryWeb.NutritionistHandleController` serves the lowest-priority single-segment catch-all
route `/:handle`, honours only `@`-prefixed segments (everything else 404s), resolves the handle
via `Professionals.get_public_professional_by_handle/1` (published profiles only), and **301s to
the canonical `/:locale/nutritionists/:slug`** with the locale resolved by `MehungryWeb.Locale`.
So the handle is a shareable entry point only — `/nutritionists/:slug` stays the single indexed,
canonical, sitemapped URL. Edited in the profile editor with a live preview + "Copy link" button.
See `personal_handle.md`.

Two changesets: `changeset/2` (user-editable copy + slug + publish gate) and `stripe_changeset/2`
(Connect fields only — webhooks/onboarding never touch profile copy).

## Editing — nutritionist workspace

`/nutritionist/profile` → `MehungryWeb.NutritionistLive.ProfileEdit` (in the authenticated,
subscription-gated `:nutritionist` live_session). One form covers all fields, the publish
toggle, the weekly availability grid, photo upload, and Stripe payout onboarding. The old inline
profile form on the Dashboard was removed; the Dashboard now links here.

**Editor layout (2026-12-06, worklist 3-C 10).** The header holds the **Draft / Public** switch
(icon + word); a **sticky save bar** at the bottom says "Unsaved changes" or "All changes saved"
next to Save. The handle preview is the real address (`SeoUrls.base_url()/@handle`, never
localhost). Optional long fields (Education, Scientific contributions, Professional
achievements) and Website show as "+ Add …" rows until they have a value or are opened.

**Profile photo.** The nutritionist chooses and uploads a professional headshot (JPG/PNG/WebP,
≤5 MB) that renders on the public profile header, the directory cards, and the OG/JSON-LD `image`
metadata. Uploads go direct-to-storage via the external presign path (`MehungryWeb.Uploads.meta/3`
→ `Mehungry.Storage.signed_upload/2` on the Supabase backend; prefix `profile_photos/`), and the
resulting `public_url` is stored on `photo_url` at save. The editor shows a live preview of the
selected file before saving, per-entry upload progress + cancel, inline validation errors
(too large / wrong type), and a **Remove photo** action (cleared on save). When a photo is replaced
or removed, the previous object is deleted from storage (`Storage.delete_by_url/1`, a no-op for
URLs we don't own) so swaps don't orphan files. The empty state falls back to the display-name
initial.

**Practice logo (2026-12-20, outside review C-10).** The "Contact & location" section ends with a
**Practice logo** picker (JPG/PNG/WebP, ≤2 MB; SVG and GIF are not accepted). It works like the
photo: direct-to-storage upload under the prefix `practice_logos/`, live preview, progress + cancel,
**Remove logo** / **Keep current logo** (applied on save), and the previous object is deleted when
the logo is replaced or removed. The URL is stored on `professional_profiles.logo_url` (migration
`20261220110000`); the changeset accepts only a URL that starts with our own public storage base +
`practice_logos/` (a strict prefix match), and the editor drops any `logo_url` in the posted form —
the logo is only ever set from that session's own upload, so a hand-made post can neither point it
elsewhere nor adopt another practice's stored logo. The
logo is **letterhead only**: it is printed at the top of the meal-plan handout (nutritionist's
print page and the client's `/my-nutritionist/plan`) and the printed client record, by the shared
`NutritionistLive.PracticeLetterhead` component — a fixed-height box above the name (1.4 cm high,
at most 5 cm wide on paper; never cropped or stretched; on screen it sits on a white tile so a dark
logo on a transparent background shows in the dark theme; a logo whose file is missing leaves no
box). It is **not** shown on the public profile or the directory and is not in `/api/v1`. The
availability page's Save leaves it untouched.

**Follow-up reminders (2026-12-21, outside review D-7).** The Availability page
(`/nutritionist/availability`) has a **Follow-up reminders** block (`#follow-up-reminders`), shown
whether or not online payment is on, saved with the page's Save (no separate event): two selects —
*Remind me to write the visit note* (Off / 2 / 6 / 24 / 48 hours after the session,
`note_reminder_hours`) and *Nudge a client who has logged nothing* (Off / 3 / 5 / 7 / 14 days,
`logging_nudge_days`; its help text says only clients who have given consent to share health
information get it) — and a checkbox, *Monthly list of clients not seen in 30+ days*
(`quiet_digest_enabled`). All off by default; any other value is refused by the changeset, and a
blank pick is Off (nil). The public page form does not post them, so its saves leave them alone.
They live on the profile row (migration `20261221180000`), so a nutritionist needs a profile
(saving this page creates it). The monthly list is emailed once per month in the nutritionist's
timezone, on the first hourly run from 09:00 (the first one on the first such run after it is
turned on, whatever the day), listing every client with no visit in 30+ days
(`Professionals.list_quiet_clients/2` — the uncapped list behind Today's five; an empty list sends
nothing); `quiet_digest_sent_at` is the claim. See `appointments_booking.md` (visit-note reminder)
and `client_connection.md` (logging nudge).

## Public directory + profile (SEO)

Both live in the public, localized `:maybe` live_session:

**Their own minimal layout (2026-12-06, worklist 3-C 8).** The directory, profiles and articles
render in `directory_live` (set per LiveView in `mount`, `layout: {MehungryWeb.LayoutView,
:directory_live}`) instead of the consumer app's sidebar: a header with the logo, "Find a
nutritionist", EN/ΕΛ (the `/users/language/:lang?return_to=` swap), the theme toggle and Log in /
My account, and a small footer (About, Methodology, Privacy, For nutritionists). The crawler render
is unchanged. The "Are you a nutritionist?" recruit banner shows on the directory only — never on a
practitioner's own profile. The location carries a map-pin icon; the phone is plain text with a
phone icon and a digits-only `tel:` link.

- `/nutritionists` → `PublicNutritionistLive.Index` — lists published profiles; filters by
  **city**, free text, **topic** (`?topic=`, a specialty), **language** (`?language=el`) and
  **in person / online** (`?mode=in_person|online`). Filtered titles ("Nutritionists in
  Rethymno") target local intent. Emits `ItemList` JSON-LD. A profile whose bio is blank or a
  placeholder ("test", "asdf", "lorem ipsum", "...") is **left out of the directory and the
  sitemap** (`Professionals.listable_profiles_query/0`) but its page still opens by link. A search
  that finds nobody starts the waitlist form from the city, topic and "online" searched.
- **Empty results → waitlist.** When the directory (or a city/search filter) has nobody to show, the page renders the nutritionist waitlist form (`#find-help`) instead of "No nutritionists found" — see `docs/features/nutritionist_waitlist.md`.
- `/nutritionists/:slug` → `PublicNutritionistLive.Show` — full profile + booking sidebar.
  The header has a `share_links/1` control (Web Share / copy link, Facebook, Pinterest when
  there is a photo) that shares the canonical locale-prefixed URL; the photo is assigned as
  `og_image` for the link preview. Only public recipes are listed on the page.
  Emits **`LocalBusiness` + `Person` JSON-LD** (address/`areaServed` = city, telephone,
  `knowsAbout` = specialties, `knowsLanguage`, `hasCredential` = degree) for local ranking
  ("nutritionist Rethymno"). Every JSON-LD `url` (profile and article pages) is the canonical
  `https://www.m3hungry.com/<locale>/nutritionists/<slug>` from `MehungryWeb.SeoUrls.url/2`,
  never the endpoint host of the request.

**Crawler correctness (`docs/seo.md`):** the profile body is rendered **synchronously** in
`mount` (no `assign_async` for profile data), so the disconnected dead render Googlebot indexes
has the real bio/city/JSON-LD. Meta comes from plain-string `:page_title` + `:page_description`
+ explicit `:canonical_path` (the request path — *not* the recipe `page_seo_data` map, which
hardcodes `/browse/:id`), plus the generic `:structured_data` `@graph` slot.

**Sitemap/robots:** `SitemapController` adds `/nutritionists` and one localized entry per
published profile. `robots.txt` allows `/nutritionists` and disallows the private
`/nutritionist/` workspace. (Note the singular/plural distinction — do **not** add
`/nutritionist` to the head's `noindex_prefixes`, as it would also match `/nutritionists`.)

### Marketing landing is nutritionist-led

> **2026-12-01 — split into a front door + audience pages.** The nutritionist pitch described below
> now lives on its own page, **`/:locale/for-nutritionists`** (`ForNutritionistsLive`: hero "Grow your
> practice. Keep it yours." → the 4-slide practice slider → Pro + Free-for-clients pricing → nutritionist
> FAQ → closing). `/welcome` (`LandingLive`) is now the neutral front door (story + three audience cards,
> one way in each), and `/eat-well` (`SelfGuidedLive`) is the self-guided page. Shared blocks:
> `MehungryWeb.LandingComponents`. The in-app "grow your practice" link
> (`core_components.ex` `nutritionist_recruit_href/1`) points at `/for-nutritionists#pricing`. History below.
>
> **2026-12-01 — no discovery claim while the directory is empty.** `/for-nutritionists` sells the
> **public profile page** ("Your own public page. Clients book from it." — public, indexable, shareable,
> with booking), not "clients find you": the hero, meta description and fourth slide were reworded, the
> "Nutritionist directory" nav link was removed, and the slide's link is rendered only when a public
> profile exists ("See a live profile", `LandingComponents.live_profile?/1`). `/eat-well` speaks to people
> who already have a nutritionist and no longer links its section to the directory. The directory's own
> empty state is described in `docs/features/nutritionist_waitlist.md`. Rule and the condition for
> restoring a discovery claim: `docs/growth/marketing/strategy.md`.

The public marketing landing (`LandingLive`, `/welcome`, `:default3`) is **positioned for
professional nutritionists first** (2026-10-26 repositioning — automated meal planning for the
`m3hungry_plus`/consumer tier is the *second* act, not the lead). The hero copy sells the
practice — *"Grow your nutrition practice. Keep it 100% yours."* — with the "**still 100% you**"
spine (AI drafts; the nutritionist reviews/adjusts/approves) and a secondary CTA into
`/nutritionists`.

**Body re-sequenced to lead with the moat (2026-10-27).** The page previously sold the consumer
food tracker below the hero; it now reads as *one professional workspace*, in this order:
**(1) hero**, **(2) the literature assistant** — the signature section and headline
differentiator (*"The evidence, graded. The conclusion, yours."*): a **search PubMed → read
full text with claims highlighted → save as your own notes → resurfaces on the client with that
condition** flow, beside an **evidence ladder rendered from the real grading scheme**
(`Mehungry.Literature.ResearchType.buckets/0` — not invented copy). Framed strictly as a
**tool for the professional, never an oracle** — we surface graded, provenance-backed evidence;
the nutritionist reaches the conclusion (mirrors the `Health` YMYL boundary). **(3) the
point-of-care loop** (*"Your notes find your client"* — the `professional_client_conditions`
link surfacing saved notes, plus auto BMI/BMR/TDEE intake), **(4) the complete practice** — a
capability grid making completeness legible (profile+SEO · booking · payouts · client records ·
literature assistant · articles), **(5) AI drafts-you-approve**, **(6) USDA/168-nutrient depth
demoted to a credibility proof-point** (with the meal-calendar + nutrition-chart demo folded in),
**(7) the consumer ring kept but demoted** (recipe discovery + social — "the platform your
clients use"), then pricing + CTA.

**Honest, verifiable counts only.** `mount/3` loads real aggregates:
`Food.count_ingredients/0` (hero "foods" figure, replacing a hardcoded `10,000+`) and the
literature-assistant proof numbers `Literature.count_analyzed_studies/0` +
`count_conditions_with_research/0` (both single-aggregate reads in
`Literature.StudyAnalyses`; **omitted rather than shown as "0"** on an empty research DB). The
nutrient figure is counted too (2026-12-01): `Food.count_tracked_nutrients/0` — distinct
nutrient names with at least one per-food value — replaced the typed-in "168", which no
query could reproduce (the copy drops the number at 0). **Other surfaces still say "168"**
(upgrade page, nutritionist dashboard, `product_foundation.md`) and need the same treatment.

The hero **features a real published profile** when one exists:
`Professionals.list_public_professionals() |> List.first()` feeds a profile card (real
`display_name`/`specialization`/`city`/`photo_url`/`slug`). When **no** profile is public it
falls back to an honest "Your name here" preview — it never invents a person. Per the page's
no-fake-stats rule the practice-dashboard figures beside it are an `aria-hidden`, illustrative
preview captioned *"Example dashboard"* (not live counts). `/foods` stays as the public
consumer "proof engine" behind the pitch. See `MEMORY` → *Nutritionist Repositioning* for the
rest of the ranked roadmap (role-branched entry screen, pricing flip).

## Context API (`Mehungry.Professionals`)

`list_public_professionals/1` (filters), `get_public_professional_by_slug/1`,
`list_professional_cities/0`, `update_professional_stripe/2`,
`get_profile_by_stripe_account/1`, `set_stripe_charges_enabled/2`.

## Mobile API

The public directory + profile + articles are mirrored read-only in
`docs/implementation/new_dec_specs/mobile_api_spec.md` **§18**: `GET /api/v1/nutritionists`
(directory, `list_public_professionals/1` + `list_professional_cities/0`),
`GET /api/v1/nutritionists/:slug` (full profile + active services + article summaries, via
`get_public_professional_by_slug/1`), and `GET /api/v1/nutritionists/:slug/articles[/:article_slug]`.
The profile JSON shape is driven by the field list above — **update §18 in the same change whenever
these fields or the public read functions change.**

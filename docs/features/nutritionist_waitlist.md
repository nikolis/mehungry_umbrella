# Nutritionist waitlist ("find me a nutritionist")

## Why it exists

The product brokers a relationship between a person who must watch their diet and a
nutritionist (`docs/features/product_foundation.md`). Content — food pages, recipes — is the
on-ramp; finding a nutritionist is the destination. Until enough nutritionists publish public
profiles, the public directory `/nutritionists` has nobody to list, so the journey dead-ended on
"No nutritionists found" (flagged as the core finding of the 2026-11-30 SEO audit).

The waitlist turns that dead end into a request: the person says what they want help with, and we
introduce them by email once a suitable nutritionist joins. The waiting demand ("4 people in
Athens want help with blood sugar") is also the recruiting signal for which nutritionists to
onboard.

## What the user sees

- **Directory empty state.** `/:locale/nutritionists` renders the form (section `#find-help`,
  `PublicNutritionistLive.WaitlistForm`) whenever the listing is empty — with no filter
  ("Looking for a nutritionist?") or after a city/search with no match ("No nutritionist in
  Patras yet", city prefilled). It stays the fallback after profiles exist, for gaps in coverage.
- **Empty directory (no public profile at all, no filter).** The page says so instead of promising
  profiles to browse: heading "Nutritionists on M3Hungry", "The directory is just opening. No
  profiles are public yet.", no filter form, the waitlist form, then a block for professionals
  (`#first-profiles`: "Are you a dietitian or nutritionist? Be one of the first profiles here" →
  `/register?plan=pro`, or `/upgrade` when signed in, plus a link to `/for-nutritionists`; hidden
  from Pro subscribers). The meta title/description follow the same wording.
- **Country-neutral copy.** The form, its confirmation email and the city placeholder name no
  country ("Nutritionists are just joining M3Hungry…", "e.g. your city", button "Tell me when one
  joins"), because visitors arrive from several markets and the promise is an email when someone
  who fits joins, not that one will be found.
- **Fields:** what they want help with (multi-select, fixed list, at least one), city **or**
  "online sessions are fine", email, optional note (≤ 500 chars), and an explicit consent
  checkbox naming the purpose and linking to `/privacy_policy#nutritionist-waitlist`.
- **Food pages.** `/foods/:slug` carries a condition-agnostic call to action ("Watching your diet
  for a health reason? Tell us what you need, we'll match you with a nutritionist") linking to
  `/:locale/nutritionists?from=food#find-help`.
- **After submit:** a thank-you state plus a confirmation email (EN/EL by the page locale) that
  explains what is stored, why, and for how long, with a one-click removal link
  (`/nutritionist-waitlist/remove/:token`).

Topics (`Mehungry.NutritionistWaitlist.Entry.topics/0`): weight, blood sugar / diabetes, PCOS
(added 2026-12-09, 5-I), cholesterol & heart, digestion / IBS, kidney, pregnancy & breastfeeding, food allergies &
intolerances, sports performance, eating healthier in general, something else. They are broad
goals, never diagnoses, and the page gives no advice — the condition-content rule (YMYL) stands.

## Admin

`/professional/nutritionist-waitlist` (`ProfessionalLive.NutritionistWaitlistLive`, admin nav
badge = waiting count):

- **Waiting demand**: place × topic counts (`demand_summary/0`; no city + online → "Online").
- **Requests**: filter by status / topic / city; `mailto:` the person, then **Mark contacted**
  → **Matched**; **Delete** is permanent.
- **Fits** (P2-07): each open request lists the public nutritionists who fit it —
  `NutritionistWaitlist.matches/1` → `Professionals.match_waitlist_entry/1`: at least one shared
  topic (profiles list theirs as `specialties`, the same vocabulary; "other" never matches), and
  the request's city with in-person consultations, or online when the person ticked "online is
  fine". Same city first, then most shared topics.

Introductions are still sent by hand (the match only says who to introduce). Don't show demand counts publicly unless each count is at
least 5, so nobody can be re-identified.

## Privacy (GDPR Art. 9)

"What I want help with" is health data. Safeguards:

- explicit consent per row (`consent_version` + `consent_given_at`; bump
  `NutritionistWaitlist.@consent_version` when the wording changes);
- minimal data (broad topics, optional free text), admin-only access;
- self-service deletion by token; re-joining with the same (canonical) email updates the one row;
- **retention:** `NutritionistWaitlistPurgeWorker` (daily 03:30 UTC cron) deletes rows whose
  consent is older than 12 months;
- abuse: Cloudflare Turnstile + 5 submissions/hour per IP (`Mehungry.RateLimit`).

Documented to users in `/privacy_policy` §3 (lawful basis) and §4 (`#nutritionist-waitlist`).

## Implementation

| Piece | Where |
|---|---|
| Context | `Mehungry.NutritionistWaitlist` (`join/1`, `list_entries/1`, `demand_summary/0`, `waiting_count/0`, `set_status/2`, `delete_entry/1`, `remove_by_token/1`, `purge_expired/0`) |
| Schema / table | `NutritionistWaitlist.Entry` → `nutritionist_waitlist_entries` (`email`, unique `canonical_email`, unique `unsubscribe_token`, `city`, `online_ok`, `locale`, `topics text[]`, `note`, `consent_version`, `consent_given_at`, `source` directory/food_page, `status` waiting/contacted/matched, `contacted_at`) |
| Form | `MehungryWeb.PublicNutritionistLive.WaitlistForm` (render) + events in `PublicNutritionistLive.Index` (`waitlist_validate` / `waitlist_submit`; owns client IP + Turnstile) |
| Email | `Accounts.deliver_nutritionist_waitlist_confirmation/3` (`UserNotifier`, `tr/3` EN/EL) |
| Removal | `NutritionistWaitlistController.remove/2` (plain GET, no JS) |
| Admin | `ProfessionalLive.NutritionistWaitlistLive` |
| Retention | `ObanWorkers.NutritionistWaitlistPurgeWorker` (cron in `config/config.exs`) |
| Tests | `apps/mehungry/test/mehungry/nutritionist_waitlist_test.exs`, `apps/mehungry_web/test/mehungry_web/live/nutritionist_waitlist_live_test.exs` |

No `/api/v1` surface yet. The mobile app has no equivalent screen.

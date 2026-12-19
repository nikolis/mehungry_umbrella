# Google Meet for Appointments — Assessment & Build

**Status:** **BUILT (2026-11-02)** — full two-way Google Calendar sync with
auto-generated Meet links. The manual `meeting_url` (§1) remains the fallback
when a nutritionist hasn't connected a calendar or Google returns an error.
Implementation details live in `docs/features/professionals/appointments_booking.md`
(§"Google Calendar two-way sync"); this doc keeps the original assessment plus
what shipped.

Assesses giving each accepted appointment a video-call link so client and nutritionist can
meet online.

## 1. What's built now (minimal slice)

The `professional_appointments.meeting_url` column + UI:

- When a nutritionist **accepts** a request (`/nutritionist/appointments`, the pending-requests
  panel), they can paste a video-call link (any URL — a Google Meet, Zoom, etc.).
- The link is stored on the appointment and surfaced in:
  - the acceptance email (`UserNotifier.deliver_appointment_accepted/3`) — as the primary CTA
    ("Join the video call"), and
  - the attached `.ics` invite (`Mehungry.Professionals.ICS`) — as `LOCATION`/`URL`, so it
    rides into the client's Google/Apple/Outlook calendar.

This requires **no Google integration** and works today for any provider.

## What shipped (2026-11-02)

The designed increment below was built **and extended to two-way sync**:

- **Storage:** `professional_google_accounts` (`Mehungry.Professionals.GoogleAccount` — per-nutritionist
  OAuth tokens, `calendar_id`, busy-sync bookkeeping), `professional_calendar_busy`
  (`Mehungry.Professionals.CalendarBusy` — local busy cache), and
  `professional_appointments.google_event_id`.
- **Separate OAuth connect flow** (NOT the login flow): `MehungryWeb.GoogleCalendarOAuthController`
  + the `:google` branch in `MehungryWeb.AuthController` (session marker
  `google_calendar_connect`), scopes `calendar.events.owned` + `calendar.freebusy`
  (the narrowest that cover the four calls — events insert/update/delete on the
  nutritionist's own calendar, and freeBusy; narrowed 2026-12-12 for Google's OAuth
  verification, before that `calendar.events` + `calendar.readonly`; the event scope can be
  widened without a deploy via `GOOGLE_CALENDAR_EVENT_SCOPE`, e.g. if Meet links ever need
  `calendar.events`), `access_type=offline` + `prompt=consent`. Connect/Disconnect surfaced on
  `/nutritionist/appointments`.
- **Client:** `Mehungry.Professionals.GoogleCalendar.Client` (behind `ClientBehaviour`,
  `:google_calendar_client` seam) + the `Mehungry.Professionals.GoogleCalendar` orchestration module
  (on-demand token refresh, event-payload building, Meet-link extraction).
- **Push worker** `AppointmentCalendarSyncWorker` (`events.insert`/`patch`/`delete`, Meet via
  `conferenceData.createRequest`, client as attendee) and **import worker**
  `GoogleCalendarBusyImportWorker` (free/busy → cache, cron every 20 min). The slot engine
  (`available_slots/3`) subtracts the busy cache.

### Google Cloud setup + verification (2026-12-12)

- The OAuth client is the login client (`GOOGLE_CLIENT_ID`), Google Cloud project `m3hungry`
  (number 247808283378). The **Google Calendar API must be enabled** in that project; until
  2026-12-12 it was not, so every push and busy import failed with HTTP 403 `SERVICE_DISABLED`
  (logged only as warnings — nothing in the UI).
- Consent screen moved from **Testing** to **In production** on 2026-12-12. Until Google verified
  it (2026-12-19) a connecting nutritionist saw Google's "unverified app" warning and at most 100
  users could grant the calendar scopes; neither applies now. A connection made while in Testing keeps its 7-day refresh-token expiry —
  reconnect once.
- **Verification** (scopes `calendar.events.owned` + `calendar.freebusy` since 2026-12-12 — before: `calendar.events` + `calendar.readonly`; no security audit)
  needs the privacy-policy section `/privacy_policy#google-calendar` (scope use + the Limited Use
  statement, guarded by `privacy_policy_live_test.exs`), the verified domain, and a demo video of
  the connect flow and both uses.
- Disconnect deletes the tokens + busy cache locally but does not revoke the grant at Google.
- **Verified 2026-12-19** — Google approved the scopes, and `config :mehungry,
  :google_calendar_sync` is now `true` (every nutritionist may connect). Before that it was
  `:owner_only`, which limits connecting to the owner account
  (`Professionals.google_calendar_available?/1`) and remains the way to pull the feature back.
  While owner-only, the emails in `GOOGLE_CALENDAR_TESTERS` (comma-separated, `config :mehungry,
  :google_calendar_testers`) may connect too — the test account given to Google's reviewers
  (give it the nutritionist tier with "Grant nutritionist" on the admin users page, no card).
- In the Cloud Console (Data Access), `calendar.freebusy` is **non-sensitive**; only
  `calendar.events.owned` needs approval. The console's scopes must match what
  `GoogleCalendarOAuthController.calendar_scopes/0` asks for (`openid email profile` + the two).
- **Demo video:** `mix gcal.demo` (dev-only, branch `nutritionist-tutorial-tests`) drives the
  production flow for the recording. 2026-12-14 Google rejected the first video (did not show the
  full extent of the scope, scopes not expanded on the consent screen, no test credentials); the
  recorder now also shows rescheduling (the Google event moves), says why a narrower scope can't
  be used, and prompts to expand every permission on the consent screen.

See `docs/features/professionals/appointments_booking.md` for the runtime flow. The original
design notes below are retained for context.

## 2. Next increment — auto-generate a Meet link

To create the Meet link automatically (no copy-paste), use the **Google Calendar API**, not a
standalone "Meet API" (there is no public API to mint a bare Meet link — links are created as a
side effect of a Calendar event).

- **Call:** `events.insert` on the nutritionist's calendar with
  `conferenceData.createRequest.conferenceSolutionKey.type = "hangoutsMeet"` and a unique
  `requestId`; pass `conferenceDataVersion=1`. The response's
  `conferenceData.entryPoints[].uri` is the `https://meet.google.com/...` link. Store it in
  `meeting_url`.
- **Bonus:** the same event, created with both parties as `attendees`, gives real two-way
  calendar sync + Google's own reminders — arguably better than our `.ics` attachment.

### OAuth / auth (the real work)

- **Scope:** `https://www.googleapis.com/auth/calendar.events` — a **write** scope, far
  broader than the login scope. This is per-**nutritionist** consent (their calendar hosts the
  event), so it cannot reuse the existing Ueberauth **login** flow.
- **Distinct from current Google login:** `ueberauth_google` is configured for sign-in only
  and does not persist a refresh token or request calendar scope. We'd add a **separate**
  OAuth connection ("Connect Google Calendar" on `/nutritionist/profile`), request
  `access_type=offline` + `prompt=consent` to get a **refresh token**, and store the
  encrypted token per nutritionist (a new `professional_google_tokens` table or columns).
- **Token lifecycle:** access tokens last ~1h; use the refresh token to mint new ones
  (mirror the pattern of `Social.Instagram.Token` refresh + the daily
  `InstagramTokenRefreshWorker`). Handle revocation → fall back to the manual `meeting_url`.
- **Verification/branding:** the Google OAuth consent screen needs the calendar scope; a
  sensitive-scope app may need Google verification before external users can consent.

## 3. Effort & risk

- **Manual link (done):** ~0 extra — reuses `meeting_url`. No external dependency.
- **Auto-generate increment:** ~2–3 days: second Google OAuth flow, encrypted per-nutritionist
  token storage + refresh worker, `events.insert` client, wiring into `accept_appointment/1`,
  and graceful fallback to manual on any Google error. Medium risk — mostly OAuth consent /
  token-refresh edge cases and Google app-verification lead time.

## 4. Recommendation

Ship the **manual link** now (done). Build **auto-generation** only if nutritionists ask for
it — and when we do, prefer the full `events.insert` + attendees approach so we get Meet link
**and** native two-way calendar sync in one call, rather than bolting a link onto our own
`.ics`.

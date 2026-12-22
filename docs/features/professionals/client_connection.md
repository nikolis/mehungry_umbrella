# Nutritionist ↔ client connection

How a nutritionist and a client become connected, talk to each other, and are
told when the other side does something. The rule behind this page: **what one
side does must reach the other side even when their app is closed.**

## Connecting

- A nutritionist invites someone from `/nutritionist/invitations` **by email**
  (`Professionals.invite_by_email/5`). The page answers the same way whether or
  not the address has an account ("Invitation sent to …"), so it can't be used
  to find out who is on the platform: an existing account gets a client
  invitation (`invite_client_by_id/4`); an unknown address gets an invitation to
  join (`onboard_client_by_email/5`, a managed account they claim), recorded in
  `client_join_invitations` and listed under **Sent invitations** as "Waiting
  for them to join" until claimed. `count_pending_invitations/1` (dashboard)
  counts both kinds.
- **Invite and send questionnaire (D-6).** When the nutritionist asks their
  clients any questions, the invite form's first button is **Invite and send
  questionnaire** (the plain **Send invitation** stays beside it), and each
  person in the name search has **Invite + questionnaire**. It is the
  `questionnaire: true` option of the same context functions: the invitation is
  stamped (`questionnaire_requested_at` on `tutor_invitations` or
  `client_join_invitations`) and listed under Sent invitations with a "With
  questionnaire" badge. The option is ignored when the nutritionist has switched
  off every client question, and an invitation that is already pending is left
  as it is. The answer on the page is the same for a known and an unknown
  address. **Accept & invite as client** on a booking request sends the
  questionnaire the same way; the plain **Invite as client** does not.
  - **What the client gets.** One email, not two: the invitation email (or, for
    an unknown address, the invitation to join) says the questionnaire came with
    it and that consent is asked first. The `invitation` notification carries
    `data.questionnaire: true` and the push text says so.
  - **After they accept** on `/my-nutritionist` or `/notifications/invitations`
    they are taken to `/nutritionist-onboarding/:professional_id`
    (`Professionals.questionnaire_after_connect?/2`: the stamp is there and
    nothing is answered yet). That page shows the health-data consent card first
    and the questions only after the client agrees — nothing new is shared
    without consent. Consent is per person, so a client who already gave it sees
    the questions at once. After saving, a link leads back to their nutritionist
    page.
  - **Someone with no account** claims the account made for them
    (`/claim/:token`, by password or Google/Facebook) and lands on the same page
    (`MehungryWeb.UserAuth.put_questionnaire_return/2`), in the language of the
    claim page.
  - **Accepted in the mobile app:** no jump; the hub's questionnaire card is
    there as before. The app is told through `questionnaire` on the invitation
    payloads (API spec §18).
- **The name search reaches only people who booked with that nutritionist**
  (`search_invitable_users/3`, no email lookup) — for a booker whose email they
  don't know, e.g. a Facebook login. It no longer searches the whole user base.
  *(The mobile `POST /api/v1/nutritionist/invitations` still answers
  `client_not_found` for an unknown address — a follow-up, since changing it
  changes the mobile contract.)*
- **Someone who booked through the public profile is not a client yet.** A
  booking is only an appointment. On `/nutritionist/appointments` the request
  is tagged "Not yet your client" and offers **Accept & invite as client** (one
  click), and the appointment itself offers **Invite as client**, then shows
  "waiting for them to accept". Until they accept there is no client file: "Log measurement" is not
  offered and is refused server-side, so no clinical record is created for a
  non-client. Editing such an appointment keeps the person who booked it.
- The client answers on their hub, `/my-nutritionist` (accept / decline). A
  client has at most one nutritionist; accepting replaces an earlier one.
- Either side can end the link (the nutritionist from the roster, the client
  from the hub). The nutritionist keeps the client record they wrote.

## Messages

One thread per nutritionist–client pair (`assignment_messages`,
`Professionals.send_message/4`). The client reads and writes on the hub; the
nutritionist on the client file's **Messages** tab. An open thread receives
new messages live and counts them as read.

## The client's hub

`/my-nutritionist` (`MehungryWeb.MyNutritionistLive.Index`) is the client's one
place for the relationship: the nutritionist's card, the health-data consent,
the nutritionist's **questionnaire** (a card with "n of m answered", shown when
the nutritionist asks any questions), the message thread, booking, and the
appointment list. A confirmed appointment shows a **Join video call** link from
acceptance until the appointment is over.

**The hub leads with the plan (8-E).** A connected client's hub opens on
**"Your plan this week"** (`MehungryWeb.ClientPlanWeek`): the days that have
meals (and today) with their meals, **Download PDF** — the printable plan under
the nutritionist's letterhead (with the practice logo when one is uploaded) at
`/my-nutritionist/plan?week=` (`PlanPrint`,
`:client` action, never headed with a login email) — "Open calendar", and the
daily **exchanges**, read-only. The card shows when the week has meals or the
file has an exchange plan; seeing it (or the PDF) marks an approved draft seen,
as the calendar does. Then come the **upcoming appointments**, then the
messages; past appointments stay at the bottom. The nutritionist sees the same
card on the client file's **"View as client"** (`/nutritionist/clients/:id/client-view`,
`NutritionistLive.ClientView`), with a warning when the client has no login yet.

What the client reads (8-A):

- **The nutritionist's name** everywhere on the client side (hub card, invitation
  banner, message thread, appointment rows, `/notifications/invitations`, the
  Connections panel on `/profile`, `alias` on `GET /api/v1/me/invitations`) comes
  from one lookup, `Professionals.professional_name/1`: the professional
  profile's display name, then the account's display name, then the account
  name. It is **never the login email**. With no name set the client reads
  "Your nutritionist" (`MehungryWeb.ProfessionalName`).
- **Appointments** are split by time into **Upcoming** (soonest first) and
  **Past** (latest first). A cancelled session next week stays under Upcoming,
  with its badge. A session the nutritionist recorded as paid at the practice
  says so on its card ("€40.00 · Paid at the practice · card"), beside the
  existing line for an online payment.
- **Payments** (outside review C-2) — a last section, shown once the client has
  paid something: each payment with the nutritionist's name, the date, the
  service, the amount paid and a status ("Paid online", "Paid at the practice ·
  cash", "Refunded €x", "Partly refunded €x"), ten at a time ("Show more").
  It reads `Professionals.list_client_payments/2` by the signed-in user's id
  only, across every nutritionist they have paid. The client never sees the
  platform fee or the nutritionist's net. An online payment is dated when it was
  taken; a payment at the practice by its **session** date, not the day the
  nutritionist typed it in. No `/api/v1` endpoint yet.
- **Times** are on the client's own clock. The browser sends its IANA zone with
  the LiveView connect params (`timezone`). The zone is named only when it
  differs from the practice's. Before the socket connects, or for an unknown
  zone, the practice's clock is used and tagged ("09:00 EET"). The message thread
  uses the same clock.
- **A client who booked but isn't connected** sees the nutritionist an upcoming,
  live booking is with (`requested` / `accepted`), with Book and View profile,
  under the heading "Your nutritionist", and a line saying that messages and the
  plan appear once they become that nutritionist's client. They don't see "Find
  a nutritionist". A nutritionist the client disconnected from (a kept file)
  doesn't count.
- The Greek client side uses the formal register (σας) throughout.

## Health-data consent

A client's answers to the nutritionist's questionnaire and the body
measurements the nutritionist records are special-category health data (GDPR
Art. 9). They are collected and shown in the app only after the client
explicitly agrees. The rule, the record and the version are the same on web and
mobile (`Professionals.grant_clinical_consent/2`,
`clinical_consent_version/0`; the mobile app enforces it on `/api/v1`).

On the web (`MehungryWeb.ClinicalConsent`):

- **Hub** (`/my-nutritionist`) — a connected client sees the consent request;
  once given, a status line with **Withdraw consent** (as easy as giving it).
- **Questionnaire** (`/nutritionist-onboarding/:professional_id`) — the request
  is shown instead of the questions; a submit without consent stores nothing.
- **My progress** (`/profile?tab=progress`) — a nutritionist-aligned period
  shows the request instead of the recorded measurements. The client's own
  self-logged periods are never gated.

Withdrawing hides these again until the client agrees again. It does not delete
what the nutritionist already keeps in their own client record.

## Telling the other side

All of these are triggered in the `Professionals` context, so the web app, the
REST API and the mobile app all fire them.

| Event | Notification (inbox + phone) | Email |
|---|---|---|
| Nutritionist invites a registered user | `invitation` to the client (`data.questionnaire: true` when the questionnaire came with it, D-6) | At once, with a link to the hub and the nutritionist's note; it says so when the questionnaire came with it. Skipped if the invitation is no longer pending. |
| New message | `message` to the recipient — one unread entry per sender | Only for the **first unread** message in the thread, sent about 2 minutes later and only if still unread. The message text is never in the email (it may hold health details). |
| Nutritionist moves an accepted appointment | `appointment_rescheduled` to the client | At once, with the new time and a fresh calendar invite. |
| Client moves their own appointment (C-5) | `appointment_rescheduled` to the **nutritionist** | At once, with the old and the new time, and whether the new time needs their answer. If it stays confirmed (instant booking), the client also gets a fresh calendar invite. |
| Confirmed appointment starts within 24 hours | `appointment_reminder` to **both** sides | One each, from the hourly `AppointmentReminderWorker`; once per appointment (re-armed if it is moved). |
| Client has logged nothing for N days (D-7, only if the nutritionist turned it on, and only with the client's health-data consent) | — (email only) | To the **client**, in their language: who it is from, how many days, a link to `/<locale>/calendar`, and "if you would rather not get these, tell <nutritionist>". Nothing clinical. See below. |

Emails are written in the recipient's language. Addresses that cannot receive
mail (a Facebook login's placeholder address, an unclaimed managed client) get
the notification only. The phone push is skipped when the recipient's app is
connected (they already got the live event).

Code: `Mehungry.Professionals` (`notify_invited/1`, `notify_message/3`,
`notify_rescheduled/1`, `notify_rescheduled_by_client/2`), `Mehungry.ObanWorkers.ClientConnectionMailerWorker`,
`AppointmentReminderWorker`,
`AppointmentMailerWorker` (`"rescheduled"`, `"rescheduled_by_client"`), `UserNotifier.deliver_client_invitation/6`,
`deliver_new_message/4`, `deliver_appointment_rescheduled/4`. Notification
contract: `docs/implementation/notifications_system.md`. Appointments:
`appointments_booking.md`.

**Logging nudge (outside review D-7, 2026-12-21).** Off by default; the nutritionist picks
**3, 5, 7 or 14 days** on the Availability page (`professional_profiles.logging_nudge_days`).
The hourly `FollowUpRemindersWorker` emails a connected client (a `tutor_client_assignments`
row older than N days) who has done nothing on their calendar for N days
(`History.last_logged_at/3`: a meal they added — including their own AI or blueprint meals —,
a nutritionist's meal they changed, an "I ate this" tick, a day note; never a meal the
nutritionist added). One nudge per quiet spell: `tutor_client_assignments.logging_nudge_sent_at`
is claimed before sending, and another nudge comes only after the client logs again and then
goes quiet for N days. Sent only between 09:00 and 19:59 in the nutritionist's timezone, by email
only (no notification type, no phone push, no `/api/v1` change), and only while the nutritionist
has an active Pro subscription and the client a real address. It goes **only to a client who
has given health-data consent** (`Professionals.clinical_consent_granted?/1`, checked first,
before their logging is read; owner's decision 2026-12-22): without consent the nutritionist
does not see what the client logs, so nothing is sent and nothing is claimed. There is no
self-service opt-out — the email asks the client to tell their nutritionist. The nutritionist is not told who was nudged, and it is not on the
Timeline.

The whole journey — profile, booking, invitation, file, messages, plan,
follow-up — is exercised end to end by
`apps/mehungry_web/test/mehungry_web/live/nutritionist_live/practice_journey_test.exs`.

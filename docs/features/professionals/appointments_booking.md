# Appointment Booking (request → accept → invite)

How a visitor books a nutritionist, how availability is computed, and how acceptance sends a
calendar invite. Profile/discovery is in `professional_profiles.md`.

## Data model

- **`ProfessionalAvailability`** (`professional_availabilities`) — recurring **weekly** windows:
  `day_of_week` (0 = Sunday … 6 = Saturday), `start_time`, `end_time`. The nutritionist edits
  these as a Mon→Sun grid on `/nutritionist/profile` (`NutritionistLive.WeeklyHours`, P2-08):
  each day on/off with **one or more windows** (split shifts, e.g. 09:00–14:00 and 17:00–21:00 —
  "+ Add hours" / "Remove"), times picked from native selects 06:00–22:00 in 15-minute steps, a
  day that is off dimmed with its selects disabled; overlapping or reversed windows are refused
  on save. `Professionals.replace_availabilities/2` swaps the whole grid in one transaction.
- **`BlockedDate`** (`professional_blocked_dates`, migration `20261206160000`, P2-08) — the
  nutritionist's own **days off** as an inclusive `[starts_on, ends_on]` range plus an optional
  `reason` (holiday, leave, a conference). Added/removed straight away in the "Days off" section
  of the profile editor (`create_blocked_date/2`, `delete_blocked_date/2` scoped to the owner,
  `list_blocked_dates/2` upcoming only). Public holidays are not stored here.
- **`Appointment`** (`professional_appointments`) gained a `status`
  (`requested | accepted | declined | cancelled`, default `requested`) and a `meeting_url`.
  A booking sets `client_id` = the logged-in visitor, `status: "requested"`. No
  `TutorClientAssignment` is required — anyone can request; accepting doesn't make them a
  managed client. `reminder_sent_at` (utc, null) records when the 24-hour reminder went out
  (migration `20261204120000`); it is cleared whenever `scheduled_at` changes.
  `client_reschedule_count` (default 0) and `client_rescheduled_at` (migration
  `20261220140000`, C-5) count the client's own moves and time the last one — see "Client
  moves an appointment". Neither is in `changeset/2`; only
  `Professionals.reschedule_appointment_by_client/3` writes them.

## Slot engine — `Professionals.available_slots/4`

For a professional + date range: skips **public holidays** (`Professionals.Holidays`: 25 Dec and
1 Jan everywhere; on `Europe/Athens` also the Greek holidays, including the ones that move with
Orthodox Easter) and the nutritionist's **days off** (`BlockedDate`), slices each weekly window
into slots of the **booked service's length** (`opts[:duration_minutes]`, from
`service_duration/2`: the service's `duration_minutes`, the intro's 15, else
`profile.appointment_slot_minutes` — the editor's "Default appointment length") starting every
slot length from the window's start and ending inside it, drops slots in the past, slots that **overlap** a
`requested`/`accepted` appointment's `[scheduled_at, ends_at)` interval, **and slots overlapping a
cached Google Calendar busy interval** (`professional_calendar_busy`, see Google Calendar sync
below) — returns sorted `NaiveDateTime`s (UTC, second precision). Both booked appointments and
busy times are tested with the same interval-overlap predicate (`slot_overlaps?/3`), so an
off-grid or differently-sized appointment (e.g. a 09:30–10:30 slot created in the nutritionist
calendar) blocks **every** grid slot it spans — not only one whose start matches exactly (a
missing `ends_at` is coalesced to one slot after the start). `request_appointment/4` sets
`ends_at` from the booked service's length and re-checks the slot is open (`slot_open?/3`) before
inserting, returning `{:error, :slot_unavailable}` on a race. That re-check accepts any free
start on a **15-minute step** where the service fits (`step_minutes: 15`), not only the offered
starts, so a client that listed times for another length (an older mobile build calling `/slots`
without `service_id`) can still book a service that fits. Only an **active** service is bookable
as itself; a hidden one or a switched-off intro books as a plain consultation.

The public booking widget (`AppointmentBookingComponent`) loads the services first and reloads
the free times whenever another service is chosen, keeping the chosen day and time only while
they are still free.

**The free 15-minute intro is optional and off by default** (P2-08, practitioner decision): the
intro row is seeded inactive (`ensure_intro_service/1`) and the Payments page has a "Free
15-minute intro" switch (`set_intro_offered/2`). Intro rows that existed before stay as they
were (on).

## Nutritionist calendar view — `/nutritionist/appointments`

The nutritionist calendar (`MehungryWeb.NutritionistLive.AppointmentCalendar`) has a **"Needs you"**
triage (requests to accept or decline, client cancellations), a month navigator, and the schedule
in three views (P2-09), switched in the schedule header with ‹ › stepping a day, a week or two weeks:

- **Day** — a vertical 06:00–22:00 hourly breakdown of the selected day as time-positioned blocks,
  with the weekly availability windows shaded and, when Google Calendar is connected, imported busy
  intervals overlaid.
- **Week** — seven hourly columns, Monday first, with each day's availability; a day's heading
  opens it in Day view.
- **Agenda** — the next two weeks as a list grouped by day (time, status, title · client,
  in person / online) — the view that reads best on a phone.

Clicking an appointment opens the edit form; clicking an empty hour (in Day or Week) or **"+ New"**
opens the create form pre-filled for that date/hour. In the form, changing **From** moves
**Until** with it, keeping the session's length, and a session that ends before it starts is
refused (`Appointment.changeset/2`; moving only `scheduled_at` on an existing appointment shifts
`ends_at` by the same amount). A session the nutritionist creates here is **confirmed at once**
(`Professionals.create_professional_appointment/1`, status `accepted`, pushed to Google Calendar):
they never approve their own booking, and it never counts as a pending request. A platform client
gets the same confirmation email + `.ics` as an accepted request (worklist 5-A). The page loads the appointments of everything
on screen in one query (the month grid with its spill-over days, the selected week, the agenda's
two weeks).

**Marking a no-show (outside review C-1).** The session dialog of a **confirmed (accepted) session
that has started** (`scheduled_at` ≤ now, UTC — so from its start time, not its end) has a
**No-show** button, for the owning nutritionist only (`fetch_owned/2`; a crafted id from another
practice answers "Appointment not found."). `Professionals.mark_no_show/1` sets the status to
`no_show` and does nothing else: no email, no notification, no Stripe call (a card payment captured
on accept stays `paid` and is **not refunded** — the confirm text and the flash say so), and the
Google Calendar event stays. A future session returns `{:error, :not_started}`, any other status
`{:error, :not_accepted}`. The dialog of a no-show says "Marked as a no-show." (plus what happened
to a card payment, and that a payment recorded at the practice is still on the session — the
practice-payment box shows only on confirmed sessions) and offers **Undo no-show**
(`undo_no_show/1` → back to `accepted`; refused with a message when another active session has
taken the time since). **Delete is not offered, and refused, for a no-show that kept a card
payment**: the `professional_payments` row is deleted with its appointment, and that row is the
record of the money. What follows from the status: the client's hub shows the session as
"No-show"; the session leaves the reminder, "Unpaid sessions", Today and appointments-per-week
(all read `accepted`); and a booker whose only session is a no-show is not a returning client for
instant booking. The client file's Appointments card shows the status too.

**Status is never colour alone:** each block and agenda row has an icon (clock = requested, check =
accepted, cross = declined or cancelled, no-symbol = no-show) with its name for screen readers, and
the month grid's markers differ in shape (hollow ring / filled dot / dash). **In person / online**
(`appointments.modality`, migration `20261206180000`) shows as a building or video-camera icon; it is
set in the appointment form ("Where", kept in the form's changeset like the title so another
field's change doesn't reset it — 8-B) and chosen by the client when booking a practice that offers
both (`Professionals.booking_modality/2`, `offered_modalities/1`). Older rows read as online when they
carry a meeting link (`Appointment.modality/1`). A block under 30 minutes is one line tall, so it
shows the time and the client's name on that line (the full label is in its tooltip). An in-person appointment pushed to Google Calendar
gets the office address as its location and **no Meet link**; its `.ics` invite carries the office
address too (`Professionals.office_address/1`).

A day off (`BlockedDate`) or a public holiday is marked in Day view ("Day off · no times are
offered to clients") and greyed in Week view, without availability shading.

**On a phone** the order is Needs you → the schedule → the month grid → the booking link (the left
rail dissolves with `contents` below `lg`). "Connect Google Calendar" is a secondary (outlined)
button.

**Log measurement from the meeting.** The appointment edit modal has a **"Log measurement"** button
(shown only when the appointment has an internal `client_id` — **hidden for external clients**, who
have no platform user and thus no clinical file). It resolves the appointment's client `User` to the
nutritionist's `ProfessionalClient` via `Professionals.ensure_client_record/2` (lazy-creating the
file if none exists) and opens a measurement form (weight, body fat %, waist, muscle mass). On save
it writes a `ConsultationNote` pre-linked to the appointment (`appointment_id`) and dated to the
appointment; BMI/BMR are auto-filled from the client's latest intake. **One note per meeting:** if
progress was already logged for that appointment the button re-opens the form **pre-filled** with the
existing note, and saving **updates** it rather than inserting a second row
(`Professionals.upsert_consultation_note_for_appointment/1`) — and if stale duplicates linger from
before this rule, the most recent is updated and the rest are deleted in the same transaction, so
exactly one note survives. These measurements feed the
client-file **Progress trend** chart and the client's own **My progress** profile chart — see
[`client_records.md`](client_records.md) §Progress tracking.

**Drag to reschedule (2026-12-06, worklist Phase 4).** In the day and week views a requested or
accepted appointment can be dragged to another time or day (`DragReschedule` hook on the timeline;
each day column carries `data-date`, the new start is the block's top edge snapped to 15 minutes).
Nothing moves on drop: a small **"Move this appointment?"** dialog shows who, from → to, and that the
client will be emailed; **Move** keeps the appointment's length and goes through
`Professionals.update_appointment/2` (fresh 24-hour reminder, Google event re-pushed, `rescheduled`
email + new `.ics` to the client); **Keep the old time** does nothing. A time in the past is refused.
Clicking a block still opens the edit form, which remains the keyboard-accessible way to change a time.

### Scheduling guards (6-E, 2026-12-10)

- **Overlaps.** Saving a new or edited session that overlaps another live one (requested or
  accepted; a session with no end counts as an hour — `Professionals.overlapping_appointments/4`)
  keeps the form open with "This overlaps another session:" and the clashes; **Save anyway**
  saves it. The **Move** dialog (drag or "Move…") names what the new time overlaps too.
- **Time off.** Adding days off on the Availability page lists the confirmed sessions that fall
  on them ("move or cancel them"), each linking to that day on the calendar
  (`Professionals.appointments_on_days/4`; `/nutritionist/appointments?date=` opens on a day).
- **Service and length.** A new session can name one of the practice's services; picking it sets
  the end time from the service's length and stores `professional_service_id`.
- **Repeating follow-ups.** A new session can repeat every 1, 2 or 4 weeks, 2–12 times. Each
  session is saved and confirmed like a single one (a client with an address gets an email and
  invite per session); overlaps across the series are named before saving.

### Payment taken at the practice (6-F, 2026-12-10)
- An accepted session that wasn't paid online has a **Payment** section in its dialog.
- You enter the amount (defaulting to the service's price, typed "50" or "50,00") and
  how it was paid (cash / card / bank transfer), then press **Paid**. **No charge**
  records 0.
- Once recorded, the section shows "Paid €50.00 · cash" with **Mark unpaid**.
- Stored on the session in `practice_amount_cents`, `practice_payment_method`
  (cash | card | transfer | free) and `practice_paid_at` (UTC; nil means unpaid).
  These are set only through `Appointment.practice_payment_changeset/2` via
  `Professionals.PracticePayments`.
- Earnings counts it and lists unpaid sessions; see `analytics.md`.

### Package balance (outside review C-4, 2026-12-20)
A package on the price list is several sessions at one price. The app keeps how many are
used, booked and left.
- **A package opens** when the money for a session booked on a package service is taken:
  captured online (`Professionals.mark_payment_paid/2`) or recorded in the **Payment**
  section. That session is the package's first. A package sold outside the app, or paid
  before this shipped, is added by hand on the client file (**Packages** → **Add package**).
- **Later sessions are counted by the nutritionist.** A confirmed session with no payment,
  for a client with a session left, shows **Count against the package (N left)** in its
  dialog. Once counted it shows "Counted against the package: name · N of M left" with
  **Remove from package**, and the Payment section is hidden — a counted session takes no
  payment. To count a session already marked paid, mark it unpaid first.
- **The balance.** *Used* = counted sessions that are confirmed and whose time has come,
  plus no-shows. *Booked* = confirmed and still ahead. Requested, cancelled and declined
  sessions do not count. *Left* = total − used − booked.
- **A package lives while its purchase is paid.** If the paying session is marked unpaid,
  or its card payment is refunded (in full or in part) or disputed, the package no longer
  shows, and the sessions counted against it read as unpaid again. Paying it again brings
  the package back. A package added by hand always lives until it is removed.
- **A client booking online is still charged.** When online payments are on and a client
  books a priced session themselves, the card is charged as before; a session with a card
  payment can't be counted against a package.
- **Deleting.** The session that paid for a package can't be deleted while other sessions
  are counted against it; remove the package on the client file first. Removing a package
  releases its sessions.
- **The client** sees **Your packages** on `/my-nutritionist` (name, sessions left of the
  total, used and booked) and "From your package" on each counted session. Not in the
  mobile app yet (no `/api/v1` change).
- A counted session carries no money: earnings, the payments list and the CSV are unchanged.
- No email is sent when a package opens or a session is counted.

Data: one `professional_client_packages` row per package (`Professionals.ClientPackage`:
nutritionist, client, service, the purchase `appointment_id` — nil when added by hand —
and snapshots of the service's `name` and `session_count`, so a later price-list edit does
not change a package already sold). A counted session carries
`professional_appointments.client_package_id`. All logic is in
`Mehungry.Professionals.ClientPackages`; whether a package is live and whether a session
counts are both read at query time (`live_query/0`), so no refund or cancel path knows
about packages. Every function takes the signed-in nutritionist's id and only touches
their own sessions, services, clients and packages.

## Flow

1. **Request** — logged-in visitor picks a **service** (the booking modal lists the active
   `ProfessionalService`s — free intro + paid session/package, with prices), then an open slot. The
   booking wizard (pick day → time → service → confirm) is the shared
   **`MehungryWeb.AppointmentBookingComponent`** LiveComponent, reused on both the public profile
   `/nutritionists/:slug` (`PublicNutritionistLive.Show`, `variant: :card`) **and** the client's
   "My nutritionist" hub for an already-connected client (`MyNutritionistLive.Index`,
   `variant: :button`) — so the slot engine, Stripe-authorise redirect, and "requested" mailer live
   in exactly one place. The component owns its own slot/service loading and all booking events
   (`phx-target`'d to itself), surfaces slot-contention errors inside the modal, and notifies its
   parent with `{:appointment_booked, appt}` so the client's appointment list refreshes.
   **Logged-out visitors see the whole wizard** (service, day, time) and sign in only to confirm:
   the confirm step offers "Log in to request this time" / "Create an account", which carry
   `?return_to=<profile path>?slot=…&service=…` (`UserAuth.remember_return_to/2`, local paths
   only). Back on the profile, `?slot=` reopens the booking on that time if it is still free
   (`resume_choice/1`), so they only confirm. On success: an `AppointmentMailerWorker` "requested" email
   notifies the nutritionist.
   **Instant booking for returning clients (2026-12-06, Phase 4):** when the nutritionist turns on
   **"Returning clients book instantly"** (profile editor, availability section;
   `professional_profiles.instant_booking_returning`, default off), a booking that needs no payment
   from a **returning client** — already their client (`TutorClientAssignment`) or someone with an
   accepted appointment that has started (`Professionals.returning_client?/2`) — is accepted on the
   spot through the same acceptance as the nutritionist's own (Google push included). The client
   sees **"You're booked!"** and gets the `accepted` email with the `.ics`; the nutritionist gets a
   `booked` email. New people still send a request, and paid bookings always wait for the card hold
   and the nutritionist.
   Otherwise the visitor sees "awaiting confirmation" — **nothing is confirmed yet**. For a **paid** service
   (when the consultation-payments flag is on and the nutritionist is Stripe-Connect-onboarded) the
   request instead opens a manual-capture Stripe Checkout and redirects the client to **authorize**
   (hold) their card; the hold is only captured on acceptance. See the payments docs below.
2. **Accept / decline** — nutritionist sees pending requests on `/nutritionist/appointments`
   (amber panel + amber calendar chips). Accept optionally attaches a `meeting_url`
   (`Professionals.accept_appointment/2`) and, for paid bookings, **captures** the card hold first —
   a paid booking whose payment is still `pending` (client hasn't finished Checkout, or locally the
   `checkout.session.completed` webhook was never forwarded) can't be accepted yet, and the
   nutritionist is told so; a failed capture gets its own message;
   decline (`decline_appointment/1`) **releases** the hold. **Unanswered requests lapse:** a
   request still waiting 48 h after it was made, or whose time has already passed, is declined by
   the hourly `AppointmentRequestExpiryWorker` (`expire_unanswered_requests/1`) and the client is
   notified and emailed that it lapsed unanswered, with a link to pick another time. Accept and decline each enqueue an `AppointmentMailerWorker` email.
   **No-show** (`mark_no_show/1`, outside review C-1) is a status change only — see
   "Marking a no-show" below; it sends no email.
   **A request from someone who isn't a client yet** offers **"Accept & invite as client"**
   (primary) next to **"Accept only"**: one click accepts and sends the client invitation
   (`invite_client_by_id/2`), so the booker becomes a client as soon as they accept it.
   The dashboard's "View client" link shows only for actual clients
   (`Professionals.client_ids/1`), since someone who only booked has no file.
3. **Cancellation (two surfaces, two policies):**
   - **Client** cancels from the **"My nutritionist" hub** (`/my-nutritionist`,
     `MyNutritionistLive.Index` — see below), in its secondary appointments section —
     `cancel_appointment/1` applies the **tiered** refund of the booking's own cancellation
     rule (see "Cancellation rule per nutritionist" below: everything except the booking fee /
     half / nothing); the confirm dialog previews the amount via `client_cancellation_refund_cents/1`.
     The nutritionist is told: an email, an `appointment_cancelled` notification (app inbox +
     phone push), and a **"Cancelled by client"** card in the calendar's "Needs you" rail —
     shown live if the calendar is open — that stays until they click **"Got it"**.
   - **Nutritionist** cancels an **accepted** appointment from the calendar edit modal
     ("Cancel & refund") — `cancel_appointment_by_professional/1` **always fully refunds** the
     client (an uncaptured hold is released; a captured payment is fully reversed), since the
     client is never penalised for the nutritionist calling it off.
3. **Invite** — the acceptance email (`UserNotifier.deliver_appointment_accepted/5`) attaches an
   `.ics` built by `Mehungry.Professionals.ICS` (VCALENDAR/VEVENT, UTC, `meeting_url` as
   `LOCATION`/`URL`) so the client can add it to any calendar. **It also asks for the
   nutritionist's questionnaire** when it hasn't been started
   (`Professionals.questionnaire_request/2`): a client is linked straight to it
   (`/:locale/nutritionist-onboarding/:id`); a just-invited booker is told to accept the
   invitation and answer it, linked to their hub. Nothing is said to someone who is neither.

## Client moves an appointment (outside review C-5, 2026-12-20)

A client can move their own upcoming appointment to another free time, from the appointment's
card on `/my-nutritionist` ("Move" → pick a day and a time → "Move appointment";
`MyNutritionistLive.RescheduleComponent`) or through the mobile API (`mobile_api_spec.md` §18).
Both call `Professionals.reschedule_appointment_by_client/3`.

**Rules** (`Professionals.client_reschedule_check/1`):

- the appointment is `requested` or `accepted`, and belongs to a platform client;
- it starts **24 hours or more** from now (`:too_late` otherwise);
- the client has moved it **fewer than 2 times** (`:reschedule_limit_reached`);
- it has **no online payment** (`:card_payment`) — any `AppointmentPayment` row, whatever its
  status. Declining or expiring a request releases a card *hold* but does not refund a
  *captured* payment, so a card-paid session that went back to a request could end up declined
  and still charged. The card says "ask your nutritionist to change the time"; the nutritionist
  can move it (`update_appointment/2`) and no money moves;
- the nutritionist still takes bookings (not a lapsed subscription).

The new time must be free for the appointment's own length — the same slot engine as a new
booking (`available_slots/4` for the list, `slot_open?/3` at the move), so opening hours, days
off, holidays, other bookings and Google busy times all apply. A move to a time less than 24
hours away is allowed, as for a new booking.

**What changes:**

- a **confirmed** appointment goes back to **`requested`** at the new time, and the nutritionist
  accepts or declines it under "Needs you", where it is tagged "Moved by the client". If the
  nutritionist lets returning clients book instantly and this client qualifies, it stays
  confirmed. A **pending** request stays pending (a move never confirms a request);
- the **old time is free at once**. The client is told before confirming: "Your current time is
  released as soon as you move. Your nutritionist has to accept the new time, and can decline
  it.";
- the **48-hour answer window restarts** from the move: `expire_unanswered_requests/1` counts
  from `client_rescheduled_at` when it is set, else from `inserted_at`. A formerly confirmed
  session that is not answered lapses like any request;
- the 24-hour reminder is re-armed (`reminder_sent_at` cleared), and the session keeps its length;
- the row is read again under `FOR UPDATE`, so a double submit cannot pass the limit twice. The
  same time is refused (`:slot_unavailable`) and uses no move up.

**Who is told** (queued by the context, so web and API cannot differ): the nutritionist gets an
`appointment_rescheduled` notification (`role: "professional"`, actor = the client,
`previous_scheduled_at`) and the `rescheduled_by_client` email — old time, new time, and either
"needs your answer" or "it is confirmed". A move that stays confirmed also sends the client the
usual confirmation with a fresh `.ics`. A move back to a request sends the client nothing now;
they get the accepted / declined / lapsed email when it is answered. The open schedule refreshes
(`{:bookings_changed, professional_id}`).

**Limits accepted:**

- the slot engine counts the appointment's own time as booked, so a session that does not start
  on the offered grid cannot move to a time overlapping itself;
- a synced Google event is **patched** to the new time even while the session is pending again
  (so Google may send its attendee an update), and deleted only if the request is declined or
  lapses;
- with instant booking the nutritionist learns of the move by email and notification only —
  there is no "Needs you" entry;
- a counted package session (C-4) stops counting as *booked* while it is pending again, and
  counts again once accepted;
- a payment recorded at the practice on the session is untouched.

## Client hub — "My nutritionist" (`MyNutritionistLive.Index`)

The consumer-facing entry point for the client↔nutritionist relationship, at **`/my-nutritionist`**
(menu label "My nutritionist", icon `hero-user-circle`; `/appointments` is kept as a backwards-compatible
alias to the same LiveView). It is **not** primarily an appointment list — appointments are a secondary
section. Two states, driven by `Professionals.get_assignment_for_client/1` (one connected nutritionist max):

- **Connected** — leads with a **preview of the connected nutritionist's public profile** (resolved via
  `get_professional_profile/1`, since `get_assignment_for_client/1` preloads only the `:professional`
  `User`, not the `ProfessionalProfile`). Rendered with the shared `nutritionist_card/1` component
  (`variant: :preview`, in `core_components`) with CTAs: **Book an appointment** (the shared
  `AppointmentBookingComponent`, `variant: :button` — a connected client books right here without
  leaving the hub), **View full profile** (`/nutritionists/:slug`), a **Message** anchor that
  scrolls to the **embedded chat thread** on the same hub (`MessagesComponent` — there is no
  standalone `/messages` page), an anchor to the appointments section, and — in a **"⋯" menu**
  (9-E: "Αποσύνδεση" beside "Message" read as "log out") — **Stop working together** (Greek
  "Διακοπή συνεργασίας"; `unlink_nutritionist` → `Professionals.unassign_nutritionist/1`, confirmed
  with what it means — a client can end the link themselves; the hub then falls back to the
  unconnected empty state).
- **9-E (2026-12-11):** the hub shows **next week's plan** too as soon as the nutritionist has sent
  it (`PlanDrafts.delivery/3` for next Monday; "Your plan next week", `#client-plan-next-week`),
  and so does "View as client". Each appointment says **Online** (with "your nutritionist will
  send the video link" until there is one) or **In person**. The questionnaire card counts only
  questions the client is asked that hold an answer (`Onboarding.answered?/1` — the form saves
  every field, so blanks read as answered) and, part-way, says "You answered 6 of 26 — continue".
- **Unconnected** — a plain **empty state**: a people icon + "You're not connected to a nutritionist
  yet." + a link to the full `/nutritionists` directory. This hub deliberately shows **no inline
  nutritionist search or list** — discovery happens in the directory, not here.

**Pending invitations** from nutritionists surface as a top banner (unconnected state) with inline
accept/decline (handlers lifted verbatim from `NutritionistLive.UserInvitations`, backed by
`accept_invitation/2` / `decline_invitation/2`; `unassign_nutritionist/1` for unlink). The appointments
section is wrapped in a **max-height scroll**, preserves the tiered-refund cancel flow, and renders times
in the professional's timezone (§ below). Paid bookings started from this hub return via
`/my-nutritionist?booking=success|cancelled`, flashed by its `handle_params`.

## Mobile API (client-facing)

The mobile mirror of this hub + the booking/cancel flow is specified in
`docs/implementation/new_dec_specs/mobile_api_spec.md` **§18 "My nutritionist (client-facing)"**
— `GET/DELETE /api/v1/me/nutritionist` (hub + disconnect), `GET /api/v1/me/appointments` and
`POST`/`DELETE /api/v1/me/appointments[/:id]` (book / cancel, reusing `request_appointment/4` and
`cancel_appointment/1` with the same tiered refund), `PATCH /api/v1/me/appointments/:id` +
`GET /api/v1/me/appointments/:id/reschedule_slots` (the client moves an appointment —
`reschedule_appointment_by_client/3`, as the hub), `GET /api/v1/nutritionists/:slug/slots` (the
booking calendar via `available_slots/3`), the client-side `GET/POST /api/v1/me/invitations`, and
`GET/POST /api/v1/me/nutritionist/messages`. Paid bookings return a Stripe `checkout_url` the
client opens to authorize the hold (deep-link `success_url`/`cancel_url` replace the
`/my-nutritionist?booking=…` return). **Keep that spec in sync with any change to the client flows
on this page** (it is the mobile contract).

## Email delivery

`Mehungry.ObanWorkers.AppointmentMailerWorker` runs on the **`:mailers`** Oban queue (this is
the first worker to use that provisioned queue). The **web caller** supplies display strings
(`professional_name`, `client_name`) and the CTA URL (built from verified routes) as job args,
so the core app never needs web routing. Emails reuse `UserNotifier`'s branded `html_layout/7`.
Kinds: `requested`/`accepted`/`declined`, plus **`cancelled_by_client`** (notifies the
nutritionist the slot is free) and **`cancelled_by_professional`** (notifies the client, with a
full-refund note), and **`payment_reminder`** (the nutritionist's click on an unpaid session in
Earnings — see `analytics.md` → "Reminder to the client"; queued by
`PracticePayments.send_reminder/2`, no `.ics`, 5 attempts), and **`rescheduled_by_client`** (tells
the nutritionist the client moved the appointment — queued by
`Professionals.reschedule_appointment_by_client/3` with the old start in `previous_at`, no `.ics`,
5 attempts). Both cancel handlers enqueue the matching email. The nutritionist's own
confirmation after cancelling promises a refund only when a payment was held or taken; otherwise
it says the client has been notified.

**Booked by a non-client** — a visitor who books is not automatically a client. The request
panel tags them "Not yet your client"; the appointment modal shows the booker as a fixed line
with **Invite as client** (`"invite_booker"` → `Professionals.invite_client_by_id/3`) in place of
the client picker, so rescheduling keeps them on the appointment. "Log measurement" and "Open
client file" appear only for an actual client. See
[`client_connection.md`](client_connection.md) → *Connecting*.

**Reminders** — `Mehungry.ObanWorkers.AppointmentReminderWorker` runs hourly (cron `20 * * * *`,
`:mailers`) and reminds **both** the client and the nutritionist of every accepted appointment
with a platform client that starts within the next 24 hours: an `appointment_reminder`
notification and an email each, in the recipient's language, with the video link when there is
one. `Professionals.claim_appointment_reminder/1` stamps `reminder_sent_at` atomically before
sending, so each appointment is reminded once across both nodes and retries; a moved appointment
is re-armed for its new time. Requested, declined and cancelled appointments and external
clients are skipped; a placeholder address gets the notification only.

**Visit-note reminder (outside review D-7, 2026-12-21)** — optional, off by default. On the
Availability page (*Follow-up reminders*) the nutritionist picks **2, 6, 24 or 48 hours**
(`professional_profiles.note_reminder_hours`). The hourly `FollowUpRemindersWorker` (cron
`50 * * * *`, `:mailers`) then emails them — **one email per run**, in their language — the
sessions that ended that long ago with no visit note: each line "client · d/m HH:MM" with a
**Log visit** link (`/nutritionist/clients/<id>?tab=record&log_visit=<appointment>`, the existing
deep link that opens the visit form tied to the session). A session counts when it is
`accepted`, has a platform client who is still connected (a `tutor_client_assignments` row —
not an external client, not a booker who is not a client) and its end time (`ends_at`, else
`scheduled_at`) plus the hours has passed; a no-show does not count. A visit linked to it
(`consultation_notes.appointment_id`), or an unlinked visit on the session's local date, counts as
its note. Only sessions whose reminder time fell in the last 48 hours are considered, so turning
the setting on never mails a backlog. Each session is claimed once
(`professional_appointments.note_reminder_sent_at`, `Professionals.claim_note_reminder/2`); moving
the session (nutritionist or client) clears the stamp. Email only — no notification or phone
push. Needs an active Pro subscription and a real address. Code:
`Mehungry.Professionals.FollowUpReminders`.
The same block's logging nudge to the client goes only to clients who have given health-data
consent (see `client_connection.md`).

**Video link** — the link the nutritionist adds on accepting (or the generated Meet link) is
in the acceptance email and `.ics`, on the mobile appointment payload, and on the client's web
hub as **Join video call** for a confirmed appointment that is not over yet.

**Moved appointments** — when a nutritionist changes the start time of an **accepted**
appointment with a platform client, `Professionals.update_appointment/2` itself queues a
**`rescheduled`** email (new time + a fresh `.ics`) and emits an `appointment_rescheduled`
notification. Because the trigger is in the context, every client (LiveView, REST) fires it.
Edits that leave the time alone, pending requests and external clients stay quiet. Jobs queued
from the core context carry no display strings — the worker then looks the nutritionist's name up
(`Professionals.professional_display_name/1`) and builds the link with `Mehungry.AppLinks.site_url/1`.

**Localization** — each email is sent in the **recipient's** language (their
`language_preference`): the nutritionist for `requested`/`cancelled_by_client`, the client for
`accepted`/`declined`/`cancelled_by_professional`. The worker resolves the locale and passes it
to each `UserNotifier.deliver_appointment_*/4`; the core app has no Gettext backend (it can't
depend on the web app), so these emails carry explicit EN/EL variants via a `tr/3` helper — the
subject, body, the `.ics` SUMMARY (`Consultation with …` / `Συνεδρία με …`), and the date (Greek
month/day names via `Calendar.strftime` name options) all switch together. See
`docs/implementation/localization.md`.

## Google Calendar two-way sync (optional, per-nutritionist)

> **On for every nutritionist since 2026-12-19** — Google verified the app's calendar scopes, so
> `config :mehungry, :google_calendar_sync` is `true` (it was `:owner_only` from 2026-12-12 while
> the verification ran). The switch stays: set it back to `:owner_only` and only the owner account
> (`:admin_email`) sees "Connect Google Calendar" (`Professionals.google_calendar_available?/1`)
> and `GET /nutritionist/google-calendar/connect` refuses everyone else, while an
> already-connected account keeps syncing and can still disconnect. See
> `docs/implementation/professionals/integrations/google_meet.md` → *Google Cloud setup +
> verification*.

A nutritionist can **connect their Google Calendar** from `/nutritionist/appointments` (the
"Connect Google Calendar" banner). This is a **separate OAuth flow** from Google login
(`MehungryWeb.GoogleCalendarOAuthController` → `/nutritionist/google-calendar/connect` marks the
session and redirects into the Ueberauth Google request phase with the `calendar.events.owned` +
`calendar.freebusy` scopes (narrowed 2026-12-12 from `calendar.events` + `calendar.readonly`; the
privacy policy's section 6 says what each is used for), `access_type=offline`, `prompt=consent`; `AuthController`'s `:google`
callback branches on the marker and persists the tokens via
`Professionals.connect_google_calendar/2` into `professional_google_accounts`,
`Mehungry.Professionals.GoogleAccount`). Disconnect (`DELETE /nutritionist/google-calendar/disconnect`)
drops the tokens + cached busy rows.

- **Push (app → Google):** on accept/reschedule the context enqueues
  `Mehungry.ObanWorkers.AppointmentCalendarSyncWorker` (`:mailers` queue, off the request cycle) →
  `Mehungry.Professionals.GoogleCalendar.sync_appointment/1`, which creates (or patches) an event
  on the nutritionist's calendar, **minting a Google Meet link** via
  `conferenceData.createRequest` and adding the client as an attendee, then stores the event id
  (`professional_appointments.google_event_id`) + Meet URL (`meeting_url`). Decline/cancel/delete
  enqueue a `:delete`. **Any Google error is best-effort** — the appointment keeps the manual
  `meeting_url` fallback and the user action never fails. A manually pasted `meeting_url` is kept
  as the event `LOCATION` instead of minting a Meet link.
- **Import (Google → app):** `Mehungry.ObanWorkers.GoogleCalendarBusyImportWorker` (cron, every
  20 min; also enqueued right after connect) reads each connected nutritionist's free/busy for the
  next 8 weeks and **replaces** their `professional_calendar_busy` cache
  (`Mehungry.Professionals.CalendarBusy`). The slot engine subtracts these, so the public booking
  page respects the nutritionist's personal calendar **without a live Google call** (reads the
  local cache only).
- The HTTP client (`Mehungry.Professionals.GoogleCalendar.Client`, behind `ClientBehaviour`) is
  swapped in tests via the `:google_calendar_client` config seam. Access tokens are refreshed
  on demand (refresh token → Google token endpoint) before each call.

> **Token storage:** OAuth tokens are stored in plaintext columns, matching the app's existing
> provider-token practice (`users.instagram_token` etc.); encrypting them is a tracked follow-up.
> The calendar scopes require Google app **verification** before external
> nutritionists can consent — the manual `meeting_url` is the fallback until then.

## Notes / future

- **Times are stored in UTC and shown on the nutritionist's local clock.** The zone is the
  profile `timezone`, set in the profile editor (`/nutritionist/profile`, Weekly availability —
  see `professional_profiles.md`); unset means UTC. A new profile is pre-filled with the
  browser's zone (`TimezoneDefault` hook), falling back to `Europe/Athens` for Greek when the
  browser's zone can't be read, and "Set your timezone" is a dashboard setup step until one is
  saved. Where it applies:
  - **Public booking widget** (`AppointmentBookingComponent`): slots are grouped into days and
    labelled on the **visitor's** clock (the browser zone from the LiveView connect params,
    `MehungryWeb.LocalTime.viewer_tz/1`, passed as `viewer_tz`), falling back to the
    nutritionist's zone. When both clocks read the same, the note says "Times are ‹name›'s local
    time (Europe/Athens, EET)"; when they differ it says "Times are on your clock (…). The
    practice is on …", and the chosen time reads "Tue 15 Dec · 12:00 (your time) · 10:00 at the
    practice (GMT)" (9-B; day first, Greek names in Greek). The submitted value stays the UTC
    ISO string.
  - **Pay at the practice (9-B):** the card-authorisation and refund text shows only when the
    service is paid online — payments live **and** the practice can be paid
    (`ProfessionalProfile.payable?/1`); otherwise the modal's prices read "€50.00 · pay at the
    practice", the same as the profile. The free intro reads "Free · 15′", and its seeded English
    description is shown in the viewer's language (`SessionTitle.service_description/1`).
  - **Client "My nutritionist" hub**: each appointment in its professional's zone with the
    abbreviation (e.g. `14:00 EET`); the message thread uses the same zone.
  - **Nutritionist workspace**: `NutritionistAuthLive` assigns `@tz` once per mount; the
    dashboard upcoming list, the client-file session ribbon ("Today / Tomorrow" against the
    local date), appointment history, the visit form's appointment picker and visit-date
    prefill, and message timestamps all go through `MehungryWeb.LocalTime`
    (`local_dt/2`, `strftime/3`, `today/1`). The appointment calendar already converted.
  - Emails and `.ics` invites were already localised (`UserNotifier.format_dt/3`).
- Paid bookings are built (see `docs/implementation/professionals/payments/…`); auto-generated
  Meet links now ship via the Google Calendar sync above (see
  `docs/implementation/professionals/integrations/google_meet.md`).

## Cancellation rule per nutritionist (outside review D-12)

Each nutritionist picks how a client's cancellation of a session **paid online** is refunded:
one of three fixed rules (`Mehungry.Professionals.CancellationPolicy`, column
`professional_profiles.cancellation_policy`, default `standard`).

| Rule | Everything back except the booking fee | Half | Nothing |
|---|---|---|---|
| Flexible (`flexible`) | 12h or more before | 2–12h | under 2h, or a no-show |
| Standard (`standard`, default) | 24h or more before | 4–24h | under 4h, or a no-show |
| Strict (`strict`) | 48h or more before | 12–48h | under 12h, or a no-show |

Standard's hours are the platform config (`:consultation_free_cancel_hours` 24,
`:consultation_partial_refund_hours` 4). Strict stops at 12h so the 24-hour reminder still arrives
while half is refundable. In every rule: the booking fee is never returned, the half tier is
capped at `amount − fee`, an uncaptured hold (before the nutritionist accepts) is released in full,
a nutritionist cancel is a full refund, and a no-show is never refunded.

- **Where it is set:** the availability page (`/nutritionist/availability#cancellation-rule`,
  under "Returning clients book instantly"), shown only while online payment is on
  (`CONSULTATION_PAYMENTS_ENABLED`). Services & payments states the current rule with a "Change" link.
- **Kept per booking:** every client request copies the rule's hours onto the appointment
  (`cancel_full_refund_hours` / `cancel_half_refund_hours`, set by `Appointment.put_cancellation_rule/2`,
  outside every cast list). The refund (`cancel_appointment/1`) and its preview read only
  `CancellationPolicy.for_appointment/1`: the stored hours, else the platform rule (bookings made
  before D-12, or by the nutritionist). Changing the setting never alters a booking already made.
- **Shown to the client before paying:** the booking step's sentence uses the nutritionist's
  current rule. If the rule changed after the page was opened, a paid booking is refused
  (`{:error, :cancellation_policy_changed}`, nothing inserted, no charge) and the page shows the new
  rule and asks to confirm again. A free or request-only booking is never refused for this.
- **After booking:** the client's hub (`/my-nutritionist`) states the booking's rule under an
  upcoming appointment paid online (with the "nothing is charged until accepted" wording while it is
  only a hold); the accepted email of a session paid online carries the same sentence (EN/EL); the
  nutritionist's session dialog shows "Client cancellation rule on this booking: 48h / 12h".
- **Terms** prints the three rules from the code (no hand-typed hours). **API:** the profile carries
  `cancellation_policy`, an appointment with a payment carries its own, and a paid
  `POST /api/v1/me/appointments` must send the key the app showed (omitted = `standard`) or gets a
  409 (`mobile_api_spec.md`).


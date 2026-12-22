# Outside review — worklist

> **What this is.** The to-do list that came out of checking an outside review against the
> product (2026-12-20). An AI assistant read only the **public pages** of m3hungry.com and
> listed seven areas a nutritionist platform needs. We checked each point twice: against
> what the public pages say, and against what the code does.
>
> **Verdict.** About half of the list is already built and simply not stated publicly
> (areas 1–4: client records, appointments, meal planning, progress). The other half points
> at real gaps, concentrated in areas 5–7 (payments and invoicing, automation, trust and
> compliance). Compliance is the weakest area.
>
> **How the check was done.** Three code-reading passes: public copy, clinical features,
> and payments / automation / compliance. The `file:line` references they produced were
> **not re-opened by hand**. Items marked *(verify)* rest on a single reading; confirm them
> before building or before changing a legal text.
>
> **How to use this list**
> - Tick `[x]` an item only when it is merged, and add the commit hash after it.
> - Make each item, or a tightly related group, on its own branch from `origin/master`.
> - Follow the doc-sync rule in `CLAUDE.md`. A new or changed user-visible feature also
>   updates its fact in `MehungryWeb.ProductFacts` (`docs/growth/ai_assistants.md`).
> - Every fact added to `ProductFacts` must be **true in production**. Do not state a
>   feature from Phase C or D before it ships.
> - Effort: **S** ≈ under a day · **M** ≈ 1–3 days · **L** ≈ a week or more.
> - This list sits beside [`workspace_usability_worklist.md`](workspace_usability_worklist.md).
>   Where an item is already open there, the cross-reference is given; do it once.

---

## Where the outside review was wrong (built, but not stated)

These exist today. The fix is copy, in Phase A.

| Area | Built today | Public copy today |
|---|---|---|
| Client records | Questionnaire builder with client self-fill; per-visit measurements; diagnoses with ICD-10 codes; allergies and intolerances enforced in plans; visit notes; CSV import | "Intake" and "measurements" only; no questionnaire builder, no intolerances |
| Appointments | 24-hour email and push reminders; drag-to-reschedule; instant booking for returning clients; visit note linked to the appointment | Reminders, rescheduling and push appear only on `/features` |
| Meal planning | Reusable templates (blueprints); exchange lists on the handout; dietary phases (low-FODMAP, CKD, gestational diabetes, low-salt, pregnancy, paediatric); watched vitamins and minerals; print with letterhead; 77 Greek dishes | Templates, phases, micronutrients, print and Greek dishes are not stated anywhere |
| Progress | Goals; change since last visit; the nutritionist sees client-logged meals against the target | Not stated that the nutritionist sees the diary |
| Payments | Session packages as a priced item; unpaid-sessions list; payments taken at the practice | Packages and the unpaid list are not stated |
| Messaging | Client ↔ nutritionist messages with unread-message emails | Only on `/features` |
| Trust | Append-only consent record with withdrawal; client can download their file; progress photos in a private bucket | Consent record and download are barely mentioned |

---

## Phase A — Say what is already built (copy only)

No new features. Do this first: it answers most of areas 1–4.

### A-1 · Complete `ProductFacts` — S

File: `apps/mehungry_web/lib/mehungry_web/seo/product_facts.ex` (EN and EL for each; bump `@updated`).

- [x] **A-1a** Extend `:plans`: reusable templates, the dietary phases by name, watched
      vitamins and minerals, print with the practice letterhead, Greek dishes.
- [x] **A-1b** Extend `:records`: intolerances, diagnoses, the editable questionnaire.
- [x] **A-1c** New fact `:progress`: measurement history and charts, goals, change since
      the last visit, the nutritionist seeing the client's logged meals against the target.
- [x] **A-1d** Extend `:payments` (switch-gated as now): session packages as a priced
      item, the unpaid-sessions list. Say plainly that packages are not counted down yet,
      or leave packages out until C-4 ships.
- [x] **A-1e** Extend `:privacy`: consent is recorded with date and can be withdrawn; the
      client can download a copy of their file; where the data is hosted (only after B-1
      confirms the region).
- [x] **A-1f** New fact `:messaging` or extend `:clients`: messages, unread-message
      emails, push notifications on the phone.
- [ ] **A-1g** New fact `:limits` *(optional, owner decision)*: an honest "not yet" list
      (invoicing, myDATA, SMS). An assistant that finds a clear "no" stops guessing.

Notes from writing A-1a to A-1f (2026-12-20; the commit hash is added at merge):

- **A-1e hosting sentence:** stated in `:privacy` — database in Ireland (EU), application
  servers in London (UK), confirmed by the owner 2026-12-20 (`fly.toml` `lhr`, Supabase
  `eu-west-1`).
- **Download** is stated only for files kept by a *past* nutritionist (the "past files"
  section of the client's nutritionist page); there is no download of a current file.
- **Five dietary phases, not six:** low-residue, low-FODMAP, CKD stages 3–4, gestational
  diabetes, low salt. Pregnancy and children are intake calculations and are stated in
  `:records`.
- **Intolerances:** only lactose and coeliac are enforced in AI drafts
  (`Food.Allergens.enforced_intolerance?/1`); fructose, histamine and "other" are
  recorded but not enforced, so the fact names the two.
- **ICD-10 is left out** of `:records` until production conditions are confirmed to
  carry codes (they are data, not seeded by a deploy).
- **A-1f** extends `:clients`; there is no separate `:messaging` fact.
- **A-1f push:** the client's phone gets a push for a new message, a ready plan, an
  appointment the nutritionist moved and the 24-hour reminder. A cancellation is pushed
  only to the nutritionist (when the client cancels); a client whose nutritionist cancels
  gets an email, so the fact does not name a cancellation push.
- **A-1c goal:** there is no "target weight" field. The chart's goal line is the intake's
  *ideal weight*, so the fact says "ideal weight".
- **A-1a Greek dishes:** stated without a number. Checked on the live site (public
  recipes such as Fasolada and Arakas are in the sitemap); the production database was
  not read.
- **A-1a letterhead:** stated as name, registration number and contact details; the
  specialization line is also printed and is not listed. *(Since C-10 the fact also names
  the practice's logo, printed when one is uploaded.)*
- **A-1d** stated packages with "does not count the sessions used" (the first of the two
  options). *(Since C-4 the fact says M3Hungry keeps the package's balance: the
  nutritionist counts each later session, and both sides see sessions used and left.)*

### A-2 · Make `/llms.txt` findable — S

- [x] **A-2a** Link `/llms.txt` from the footer or from `/features`, and reference it in
      `robots.txt`. Today nothing links to it.
      *Done 2026-12-20:* linked from "Where to go next" on `/features` (the Greek link says
      the text is in English) and named in a comment at the end of `/robots.txt` (no
      robots.txt directive exists for it). Not in the footer: `/features` already is.
- [ ] **A-2b** Confirm `/features` and `/llms.txt` are live in production (branch
      `llm-facts-page` at the time of writing).

### A-3 · A real feature list on `/for-nutritionists` — M

File: `apps/mehungry_web/lib/mehungry_web/live/for_nutritionists_live.ex`.

- [x] **A-3a** Add a feature-by-feature section grouped as the outside review grouped it:
      client records, appointments, meal planning, progress, payments, privacy. Read the
      lines from `ProductFacts` where possible so the two never drift.
- [x] **A-3b** State payments, packages, video sessions and reminders on this page (today
      they are absent from it).
- [x] **A-3c** Link from that section to `/features`.

*Done 2026-12-20* (the commit hash is added at merge). The section is `#features`, between
the screens and the statement, and is in the page menu. Its rows are
`ProductFacts.practice_features/1`: six groups of short lines in English and Greek,
restating the facts (appointments also draws on `calendar`, `video` and `clients`,
"Progress and messages" on `clients`); a fact and the groups that restate it are changed
together. A few lines add a detail the fact leaves out, each checked in the code: the
measurement sites (hip, arm, thigh, calf), one client per CSV file, "Print / Save as PDF",
measurements logged from an appointment.

- **A-3c:** each group heading links to its fact (`/features#records`, `#booking`,
  `#plans`, `#progress`, `#payments`, `#privacy`), and a closing link goes to `/features`.
- **A-3b, payments and packages:** the payments group is shown only while
  `Professionals.consultation_payments_enabled?/0` is true (a group whose fact is not
  stated is left out). With the switch off the page says nothing about payments, packages,
  payments taken at the practice or the unpaid list. Showing the last two always needs a
  fact of their own that is not behind the switch (owner decision).
- **A-3b, video and reminders:** in the appointments group. The Google Meet row and the
  two-way sync row are shown only while `:google_calendar_sync` is `true`.
- **The .ics invite goes to the client only.** The confirmation and the "moved" email with
  the invite are sent to the client (`UserNotifier.deliver_appointment_accepted/5`,
  `deliver_appointment_rescheduled/4`); the nutritionist gets a plain email for a request
  or an instant booking. The `:calendar` and `:booking` facts said "both sides" and are
  corrected in the same change.
- **Reviewed 2026-12-20:** the new lines were re-checked against the code (emails and
  `.ics` in `AppointmentMailerWorker`/`UserNotifier`, reminders in
  `AppointmentReminderWorker`, `VisitMeasurements`, the consent gate in
  `ClientOnboardingLive`, the draft allergy gate in `PlanDraftReview`). The allergy line
  now says why the nutritionist still reads every meal (the filter works on names).
  Whether payments are on in production (`CONSULTATION_PAYMENTS_ENABLED`) was not read:
  if it is off, the page shows five groups and says nothing about payments or packages.
- **Greek dishes are not stated in the section.** The production count of approved
  reference dishes was not read. The `:plans` fact still says "The recipe catalogue
  includes everyday Greek dishes"; confirm it against production, or remove it.
- **Not stated:** where data is hosted (held, as in A-1e; a test covers the new rows),
  day notes, "eaten" ticks, progress photos, blood pressure (recorded at visits but not
  in the `:records` fact), and anything from Phases C, D and E.
- **Left as it is:** the public-page slide says "Optional two-way Google Calendar sync"
  whatever the switch is. True while `:google_calendar_sync` is `true` (the compiled
  default); gate it if the switch is turned back.

### A-4 · Public pricing — S

- [x] **A-4a** `/upgrade` needs a login, so pricing is public only as a section of
      `/for-nutritionists`. Either give that section its own anchor in the sitemap and
      footer ("Pricing"), or add a small public pricing page.
      *Done 2026-12-20:* anchor approach, no new page. The `#pricing` section already
      existed; the landing footer now links "Pricing" to `/for-nutritionists#pricing` (on
      `/eat-well` to that page's own `#pricing`), and `/features` and `/llms.txt` link it.
      No sitemap entry: a sitemap cannot carry a fragment and both pages are already listed.

---

## Phase B — Trust and compliance paperwork (mostly writing)

The outside review called this "Essential". For health data that is fair. Several items
need the owner's or a lawyer's decision, not code.

### B-1 · Correct the privacy policy — S · *(verify)* · do first

File: `apps/mehungry_web/lib/mehungry_web/live/privacy_policy_live.ex`, `/legal` table.

- [ ] **B-1a** Sub-processors: the reading found **Fly.io missing** and Supabase listed
      only as media storage, not as the database. Check and correct both lists.
- [ ] **B-1b** State the hosting region for the app and for the database: database in
      Ireland (EU), application servers in London (UK) — confirmed by the owner 2026-12-20.
      London is outside the EU: the policy must name it as a transfer to the UK (covered by
      the EU adequacy decision), not imply all data stays in the EU.
- [ ] **B-1c** Retention of client records: today "as long as your account is active".
      Give a period, and say what happens to a nutritionist's notes when the client leaves
      (decision already taken: read-only "Past clients" archive).

### B-2 · Data Processing Agreement for nutritionists — M · needs legal input

- [ ] **B-2a** Decide the roles: the policy says M3Hungry acts "jointly with, or on behalf
      of" the nutritionist. Settle controller vs processor for the client file.
- [ ] **B-2b** Write the DPA and publish it at a public URL.
- [ ] **B-2c** Record each nutritionist's acceptance (version + timestamp), as
      `clinical_consents` does for clients.
- Related: `docs/implementation/legal/legal_review_2026-10.md` lists the "DPA chain" as open.

### B-3 · Public security page — S–M

- [ ] **B-3a** One public page (`/security` or a section of `/legal`): hosting, encryption
      in transit and at rest, who can see a client file, backups, how a breach is handled
      and within what time, how to report a vulnerability. State only what is true.
- [ ] **B-3b** Write the backup and recovery runbook first (Supabase backups, how to
      restore, when it was last tested). Nothing is documented today.
- [ ] **B-3c** Add `/.well-known/security.txt`.
- [ ] **B-3d** Write a short incident-response procedure (internal doc, summarised on the
      public page).

### B-4 · Finish account erasure — S–M · *(verify)*

- [ ] **B-4a** Deleting an account cascades the client file, but payments, progress
      periods, published plans, meal plans and ratings are only set to null or left.
      Decide per table: delete, anonymise, or keep for a legal reason, and document it.
      Close §4 of the legal review.

---

## Phase C — Small builds

Each is a day or a few. Ordered by value to a paying nutritionist.

- [x] **C-1** **No-show button.** `mark_no_show/1` exists; nothing in the web app calls
      it. Add it to the appointment in the nutritionist calendar. — S
      *Done: a "No-show" button in the session dialog of a confirmed session that has
      started (owner only), with "Undo no-show"; no email, no refund; a no-show that
      kept a card payment cannot be deleted; the client file's Appointments card shows
      the status; a practice payment on a no-show counts under "No-show retained".
      See `appointments_booking.md` → "Marking a no-show".*
- [x] **C-2** **Per-payment list.** Earnings are totals and charts only. Add a dated list
      of payments (client, service, amount, fee, status) for the nutritionist, and a
      payment history for the client. — S–M
      *Done 2026-12-20: a "Payments" list on `/nutritionist/analytics` (the rows behind
      "Net earned": online and practice payments, 25 at a time) and a "Payments" section
      on the client's `/my-nutritionist` (amount paid and refunds; never the fee or net).
      A "Custom" period (two dates) was added, and periods and chart bars now follow the
      practice timezone. No `/api/v1` change. See `analytics.md` → "Payments list".*
- [x] **C-3** **Earnings export.** CSV download of the per-payment list for a date range,
      for the accountant. — S (after C-2)
      *Done 2026-12-20: "Download CSV" on the Payments list
      (`GET /nutritionist/analytics/payments.csv`), the period on screen, the signed-in
      nutritionist's own rows only. See `analytics.md` → "CSV export".*
- [x] **C-4** **Count package sessions.** A package is one appointment at the package
      price; nothing records sessions used or left. Track them and show the balance to
      both sides. — M
      *Done 2026-12-20: a package opens when the money for a session booked on a package
      service is captured online or recorded at the practice, or is added by hand on the
      client file ("Packages"). The paying session is session 1; the nutritionist counts
      each later session from the session dialog ("Count against the package"). A counted
      session leaves "Unpaid sessions", gets no reminder and takes no payment. The client
      sees "Your packages" on `/my-nutritionist`. Migration `20261220130000`
      (`professional_client_packages`, `professional_appointments.client_package_id`), no
      backfill. No `/api/v1` change. Owner decisions pending: a client who self-books with
      online payments on is still charged (the nutritionist counts sessions, the client
      does not choose "use my package" at booking); packages paid before this are added by
      hand; any refund of the purchase ends the package. See `appointments_booking.md` →
      "Package balance".*
- [x] **C-5** **Client reschedule.** The client can only cancel. Let them propose a new
      slot, under the same rules as a new request. — M · `/api/v1` + mobile spec
      *Done 2026-12-20: "Move" on each upcoming appointment of `/my-nutritionist`
      (`RescheduleComponent`) and `PATCH /api/v1/me/appointments/:id` +
      `GET …/reschedule_slots`, both through
      `Professionals.reschedule_appointment_by_client/3`. Up to 24 hours before, at most
      twice, to a time the slot engine offers. A confirmed session goes back to a request
      (stays confirmed for an instant-booking client); the old time is free at once and the
      48-hour answer window restarts. The nutritionist gets a notification and an email
      (`rescheduled_by_client`), and the request is tagged "Moved by the client". Migration
      `20261220140000` (`client_reschedule_count`, `client_rescheduled_at`). Owner decisions
      pending: an appointment with an online payment cannot be moved by the client (decline
      and expiry have no refund for a captured payment) — the nutritionist moves it; a
      pending request stays pending even for an instant-booking client. Also fixed here:
      the "Needs you" request card showed its time shifted twice by the practice's UTC
      offset (12:00 in Athens read 14:00). See
      `appointments_booking.md` → "Client moves an appointment".*
- [x] **C-6** **Unpaid-session reminder.** One email to the client for a session marked
      unpaid, sent by the nutritionist's click, not automatically. — S
      *Done 2026-12-20: "Send reminder" under each row of "Unpaid sessions" on
      `/nutritionist/analytics`. At most one every 7 days per session; none for an
      outside client, a client with no login, or a session whose card payment was
      refunded or is disputed. The email has the nutritionist's name and the session
      date, no amount and no payment link. Migration `20261220100000`
      (`payment_reminder_sent_at`). No `/api/v1` change. See `analytics.md` →
      "Reminder to the client".*
- [x] **C-7** **CSV export of client files for the nutritionist.** Today export is JSON
      and only the client can download it. — S–M
      *(Done 2026-12-20: "Download clients (CSV)" on `/nutritionist/clients` — one line
      per current or past client: contact details, goal, conditions, recorded allergies,
      the latest measurements, visit count — and "Download visits (CSV)" on a client's
      record — one line per visit with measurements and notes. Own files only, Pro-gated,
      same file format as the payments CSV (`MehungryWeb.Csv`). No migration. Not
      re-importable. See `client_records.md` → "CSV export for the nutritionist".)*
- [x] **C-8** **Per-client macro targets.** Calorie target and CKD limits exist; protein /
      carbohydrate / fat grams or % do not. Show them against the planned day. — M
      *(Done 2026-12-20: protein / carbohydrate / fat as % of energy on the intake
      (`target_protein_pct` / `target_carbs_pct` / `target_fat_pct`, all three or none,
      summing to 100; migration `20261220120000`), set on the Energy card with the calorie
      target or in the intake form. Grams are worked out at the aim of the plan range
      (`Professionals.MacroTargets`). On the Plan each day reads "P 82 / 113" per macro —
      green within ±10%, ▲ above — and the Totals label shows the target grams. Kept apart
      from the CKD / GDM limits, with a warning on the card when a target sits outside
      them. AI drafts get the split as a soft aim, not enforced. Not shown to the client;
      no `/api/v1` change. Also on the printable record and in the client-list CSV. See
      `client_records.md` → "Macro targets".)*
- [x] **C-9** **Progress report.** A printable page with the charts, the goal and the
      change between visits (the printed record has the numbers but no chart). — M
      *(Done 2026-12-20: `/nutritionist/records/:id/progress` (`ProgressReport`) — the
      goal, a chart for each measurement with two or more readings and a table of the
      change from visit to visit, under the letterhead, in Greek or English. Made to be
      handed to the client: no visit notes, conditions, allergies, date of birth or
      contact details. Linked from the Progress trend card and the printable record
      (also for a past client). Print CSS repaints the charts for white paper. No
      migration. See `client_records.md` → "Printable progress report".)*
- [x] **C-10** **Logo on the letterhead.** Text only today. — S
      *(Done 2026-12-20: a "Practice logo" picker in Contact & location on
      `/nutritionist/profile` (JPG/PNG/WebP, 2 MB, stored under `practice_logos/`,
      migration `20261220110000` `logo_url`); printed above the name on the meal-plan
      handout and the client record. Letterhead only — not on the public profile, the
      directory or `/api/v1`. See `professional_profiles.md` → "Practice logo".)*

### Found while building Phase C (not caused by it)

- [ ] **C-11** **Guard deleting a paid appointment.** `Professionals.delete_appointment/1`
      has no guard of its own; the payment row is deleted with the appointment
      (`on_delete: :delete_all`). The calendar refuses only a no-show with a card payment
      and the purchase session of a package in use. Move the guard into the context. — S · security
- [ ] **C-12** **Profile photo URL from a crafted form post.** `photo_url` accepts any URL,
      and a crafted post can delete another profile's stored photo by adopting its URL.
      Accept only objects this profile uploaded (as the logo does). — S · security
- [ ] **C-13** The client file page scrolls sideways at phone width. — S
- [ ] **C-14** Appointment dialog: for a session at :35 past the hour, the From/Until
      selects both show 06:00. — S
- [ ] **C-15** `GET /api/v1/me/payments` (client payment history) and a package balance
      field for the mobile app, reusing `list_client_payments/2` and `ClientPackages`. — S–M

---

## Phase D — Larger builds

- [x] **D-1** **Attachments on the client file** (lab results, referrals), in the private
      bucket with signed URLs; later in messages. Already open in the usability worklist,
      Phase 4. — L
      *Shipped as "Documents" on the Record tab (see `client_records.md` § "Documents"). Limits:
      no HEIC, no client uploads or message attachments;
      `application/pdf` must be added to the `mehungry-private` bucket before deploy.*
      *2026-12-22: in the client's Download a copy of a file (owner decision, GDPR Art. 15).
      Lab values with their visit, documents as private links that work 7 days (the file says
      so); per file, linked for past nutritionists' files.*
- [x] **D-2** **Structured lab values with trends.** Labs and medications are free text.
      Usability worklist 9-H. — L
      *Shipped as "Lab values" on the Record tab (see `client_records.md` § "Lab values"): 15
      markers in fixed Greek conventional units, by date, optional visit, a trend per marker, adult
      ranges as text only, Timeline + access log + CSV; never on client surfaces or printouts. Not
      done: medications stay free text; no SI units for UK/Ireland; no time of day on a reading.*
      *2026-12-22: in the client's Download a copy of a file (owner decision, GDPR Art. 15).
      Lab values with their visit, documents as private links that work 7 days (the file says
      so); per file, linked for past nutritionists' files.*
- [x] **D-3** **Adherence.** A planned-vs-eaten figure per week on the client file. Needs
      the client's "eaten" ticks and day notes to reach the nutritionist first (day notes
      need the client's consent). — M–L
      *Shipped as "Planned meals marked eaten" on the Plan tab (see `client_records.md`
      § "Planned meals marked eaten"):* for each of the last 8 weeks, how many of the meals the
      nutritionist planned with a recipe (past days only) the client ticked "I ate this" in the
      phone app, as plain text ("9 of 14 planned meals marked eaten") with a caveat that an
      unticked meal is not an uneaten one; hidden when nothing was planned, its own lines for
      "nothing marked" and a client with no login. Counted only for the assigned nutritionist
      and only their own meals (`added_by_id`). Found in the code: the ticks were **already**
      reaching the assigned nutritionist (`consumed` on `/api/v1/nutritionist/clients/:id/meals`)
      with no consent gate, so the figure follows the calendar's rule (assignment only;
      consent added by the follow-up below). Not
      done: day notes are not surfaced to the nutritionist at all; the figure counts phone-app
      ticks only — the web calendar has no tick, and meals of foods, exchanges or free-text
      foods cannot be ticked; a meal counts as eaten when any of its dishes is ticked; no
      `/api/v1` or client-side change.*
      *Follow-up (owner's decision, 2026-12-22): the figure, the client calendar and its ticks
      now need the client's **health-data consent**. Without it the card shows only "Shown
      once the client gives consent…" with Request consent, and every view of the client's
      week shows only the meals the nutritionist planned and the client never changed, with
      no ticks (`Professionals.ClientCalendarAccess`; `client_records.md` § "The client's
      calendar without consent"). `/api/v1/nutritionist/clients/:id/meals` gained an additive
      `client_consent` flag. Limits: a planned meal the client changed or swapped is hidden
      whole, not shown with its current food; replace modes clear only the nutritionist's own
      untouched meals; a "skipped N" count after a fill-gaps copy or draft can still hint that
      a hidden meal holds a slot; the consent text itself (version 2026-11) was not reworded.*
- [x] **D-4** **Progress photos shared with the nutritionist**, by explicit client choice
      per photo or per period. — M
      *Shipped:* per photo. In the photo viewer on `/profile?tab=progress` a client with a
      nutritionist gets **Share with my nutritionist** / **Stop sharing with my
      nutritionist** (separate from the public link; without the health-data consent it
      asks for it and links to `/my-nutritionist`); a shared photo has an eye badge in the
      diary. Rows in `progress_photo_shares` (`Progress.share_photo_with_nutritionist/2`).
      The client file's Overview shows **Progress photos the client shared with you**
      (newest first, date and caption, larger on click), read with a check of the link,
      the consent and the share on every call and ~10-minute signed URLs; an unshare
      removes it from an open page; viewing it writes "Viewed the progress photos the
      client shared" to the access log (once an hour). Shares are deleted when the client
      stops sharing, ends the link, is removed, accepts another nutritionist or withdraws
      the consent. Also fixed: a **period** shared with one nutritionist is no longer
      shown to the next (period sharing ends on unassignment or a switch). `/api/v1`:
      `POST`/`DELETE /me/progress/photos/:id/nutritionist_share` and
      `shared_with_nutritionist` on every photo (spec §19). Not done: a client linked to
      a nutritionist cannot add new photos (the aligned period takes no entries), so only
      photos from earlier self periods can be shared; nutritionists see shared photos on
      the web only (nothing in `/api/v1/nutritionist`); no notification; per-period photo
      sharing (the period share stays measurements only). See `progress_journal.md`
      § "Sharing with the nutritionist" and `client_records.md`.
- [x] **D-5** **Plan version history.** Old drafts are kept in `plan_drafts` but nothing
      lists them, and "Replace week" overwrites the calendar. List past sent weeks per
      client and let one be reopened. — M
      *Shipped:* a week is copied when it is sent — an approved draft, or "Send to
      client" — into `nutritionist_sent_plans` (`Professionals.SentPlans`), holding only
      the meals the nutritionist put on the calendar. The client file's Plan tab lists
      them under **Weeks sent to the client** (newest first; the Plan's "Week" menu
      links there); a week opens read-only as it stood when sent, and **Reopen as a
      draft** makes a pending draft for this week or one of the next five, which goes
      through the normal review before it reaches the client. A reopened draft is not
      called an AI draft. Not done: weeks sent before this release are not listed (they
      cannot be rebuilt); a deleted recipe or a free-text food is shown in the history
      but not copied on reopen; no de-duplication of repeated sends; nothing on the
      client's side or in `/api/v1`. See `client_records.md` § "Plan history".
- [x] **D-6** **Chained onboarding.** Invitation → consent → questionnaire are each
      triggered by hand. Offer one "invite and send questionnaire" action. — M
      *Shipped:* `/nutritionist/invitations` has **Invite and send questionnaire**
      (email form and the booked-people search), and "Accept & invite as client" on a
      booking request sends it too. The invitation is stamped
      (`questionnaire_requested_at` on `tutor_invitations` / `client_join_invitations`);
      its email, notification and push say so. When the client accepts on the website
      — or claims the account made for them — they land on the questionnaire, which
      asks for the health-data consent before any question. The client file shows
      "Questionnaire sent on …", allows one resend a day, and the answers panel says
      how many are answered. Not done: the mobile app does not jump to the
      questionnaire after accept (it gets a `questionnaire` flag); no per-row state
      on the clients roster. See `client_connection.md`.
- [x] **D-7** **Follow-up and reminders**, each one a setting the nutritionist turns on:
      a note after a session, a nudge when the client has logged nothing for N days, a
      monthly progress summary, a message to clients not seen for 30+ days (the "quiet
      clients" list exists on Today). — L · push types need the mobile spec
      *Shipped:* a **Follow-up reminders** block on the Availability page, all off by
      default, saved with the page: (1) **visit-note reminder** to the nutritionist 2 / 6 /
      24 / 48 hours after an accepted session with a connected client that has no visit note
      (linked, or unlinked on the session's local date) — one email per run listing the
      sessions with "Log visit" links, only for reminder times in the last 48 hours, claimed
      per session (`note_reminder_sent_at`, cleared when the session moves); (2) **logging
      nudge** to a client with nothing on their calendar for 3 / 5 / 7 / 14 days
      (`History.last_logged_at/3`; the nutritionist's own untouched meals do not count), once
      per quiet spell (`logging_nudge_sent_at`), in the client's language, 09:00–19:59 in the
      nutritionist's timezone; (3) a **monthly email to the nutritionist** listing every
      client with no visit in 30+ days (`list_quiet_clients/2`, uncapped; Today keeps 5),
      first run from 09:00 local each month (the first right after it is turned on), nothing sent when empty. Hourly
      `FollowUpRemindersWorker` (`:mailers`, cron `50 * * * *`); Pro subscription and a real
      address required; migration `20261221180000`. See `appointments_booking.md`,
      `client_connection.md`, `professional_profiles.md`.
      Decisions taken (owner to confirm): **email only** — no new notification type, no
      phone push, no `/api/v1` or mobile-spec change (every emitted notification is pushed
      and the app shows unknown types as a generic row with no route); the **monthly
      progress summary to the client is not built**; "message to clients not seen for 30+
      days" is a **digest to the nutritionist**, not an automatic message to clients; the
      client nudge goes **only to clients who gave health-data consent** (owner's decision,
      2026-12-22, replacing the first "no consent gate" choice: it rests on what they log);
      **no self-service opt-out** for the client — the email says to tell the
      nutritionist, and it goes at most once per quiet spell; **fixed choices** (2/6/24/48 h,
      3/5/7/14 days) and the 09:00–19:59 window in the nutritionist's timezone; the
      nutritionist is **not told who was nudged** and the nudge is not on the Timeline; the
      settings live on the profile row (saving the Availability page creates it).
      *Follow-up (2026-12-22): `clients_due_logging_nudge/1` checks the client's consent first,
      before reading their logging; no consent → no email and no claim stamp; the Availability
      page's help text says so.*
- [x] **D-8** **Audit log** of who opened or changed a client file. — M
      *Shipped:* an **Access log** card under the client file's Timeline (and at the foot
      of a past client's record page), read on demand, 30 lines a page: when the file or
      one of its printable pages was opened, when it was changed (details, assessment,
      visits, conditions, allergies, diet settings, food notes, questionnaire answers,
      CSV import, deletion), when a plan was approved or sent, when it was exported, and
      by which account — "You", "The client", "Someone else". Table
      `client_file_access_events`, written by `Professionals.AccessLog`; it never fails
      the action it records and stores no health value, condition or answer (a visit's
      date or a plan's week at most). Kept 24 months (`ClientAccessLogPurgeWorker`).
      Decisions taken (owner to confirm): the client does not see the log; "opened" is
      once per account, kind of page and clock hour; printing cannot be seen, so the line
      is "opened the printable page"; the actor defaults to the file's owner (D-13 must
      pass the real one); not logged — meal-by-meal plan edits, AI draft runs, messages /
      appointments / payments (the Timeline has them), the file becoming "past", the
      client's deletion request, background jobs, and the operator's database or console
      access; a deleted file's lines stay until they age out. See `client_records.md`
      § "Access log".
- [x] **D-9** **Two-step login (2FA)**, at least for nutritionist accounts. — M
      *Shipped:* optional two-step login with an authenticator app (TOTP) for **every**
      account, nobody forced. Turned on from the Account page (`/users/settings#two-factor`,
      now linked from the workspace sidebar for Google/Facebook accounts too): QR code + typed
      key, first code confirms, ten one-time recovery codes shown once (stored hashed);
      turning it off needs a code; both changes are emailed (EN/EL). Every browser login
      (password, Google, Facebook, account claim) then stops at `/users/two_factor` with no
      session until the code or a recovery code is given (10-minute step, Cancel); the mobile
      login and OAuth answer `401 two_factor_required` and the new
      `POST /api/v1/auth/two_factor` finishes them. 5 code checks per account per 10 minutes;
      a code step is used once, the previous step is accepted for clock drift. The Today
      checklist has a last, optional step **Turn on two-step login**. Code:
      `Accounts.TwoFactor`, `user_totps`, `UserAuth.log_in_user/4` + `complete_log_in/4`.
      Decisions taken (owner to confirm): the secret is stored unencrypted (redacted; no
      encryption helper yet); the current mobile app cannot finish a two-step login yet (it
      shows the message; it needs a code screen); sessions and tokens from before it was turned
      on stay valid (no "log out other devices"); a lost phone *and* lost codes is removed by
      support by hand (see `docs/implementation/users/accounts.md`); the code limit is per
      machine (≈ 10 per 10 minutes on 2 machines); nutritionists who had finished setup see the
      checklist again as one line; password login itself is still not rate-limited (out of
      scope). New dependencies: `nimble_totp`, `eqrcode`.
- [x] **D-10** **One merged client timeline** (visits, plans, messages, appointments). — M
      *Shipped:* the client file has a fifth tab, **Timeline** (`?tab=timeline`): visits
      (with the first measurements), past appointments (status, who moved them, "From
      package", "Visit note recorded"), weeks sent, messages (one row per day: how many,
      how many from the client, the start of the newest), payments (amount, method,
      refund — never the fee or net), packages opened, and questionnaire and
      health-data consent events — one list, newest first, under month headings, with
      **Load older**. Read-only: each row links to where the thing lives. Data in
      `Professionals.client_timeline/3` (`Professionals.ClientTimeline`), scoped by
      nutritionist and client. Decisions taken (owner to confirm): a fifth tab, so the
      phone tab bar holds five tabs in one row; not on the printable record and not for past
      clients; upcoming appointments stay on the Overview; messages are one row per day
      and opening the tab is **not** a read receipt (following the row to Messages is);
      consent given / withdrawn is listed only from the day the client joined this
      practice; intake assessments and "became your client" are not listed; "Moved by
      you" depends on the client's notification still existing and the old time is not
      shown; the questionnaire row is the last save of a day (a count, never the
      answers). Nothing on the client's side or in `/api/v1`. See `client_records.md`
      § "Timeline".
- [x] **D-11** **Client meal swap with equivalents** from the exchange lists. Usability
      worklist P1-09 covers swapping in the AI draft. — L
      *Shipped on the web calendar (see `exchange_lists.md` § "Client swaps"):* a **Swap**
      button on a food their current nutritionist planned (today or later) opens the other
      foods of the same exchange group in the amount that counts the same ("≈ 60 g", with
      the household measure at exactly one exchange), and "Back to the planned food" after
      a swap. Only when the client file has daily exchange counts, and only for a food in
      exactly one group of the practice's lists. Left out, without a reason shown: recorded
      allergies and hard avoids, the client's own allergens, intolerances, "never" foods and
      avoid list, off-diet foods, pregnancy-unsafe foods in pregnancy mode, and foods the
      dietary phase excludes. The server recomputes the list and the grams on every swap.
      The row keeps what was planned (`history_ingredient_user_meals.swapped_from` /
      `swapped_at`, migration `20261221200000`); nutrients and the shopping list follow the
      new food; the meal leaves its group and is marked changed by the client; the
      nutritionist's Plan chip shows ⇄ "Swapped by the client · was … (50 g)". Fixed next to
      it: `/calendar/ingredient/:id` loaded any user's logged food by id — it is now
      owner-scoped (404 otherwise). Decisions taken (owner to confirm): gated on positive
      daily exchange counts; only the current nutritionist's meals; foods in two groups
      (the legumes counted "+1 starch") are excluded; no email, notification or push to the
      nutritionist; whole recipes are not swapped (P1-09); no `/api/v1` endpoint, so the
      phone app has no Swap; fasting days are not applied; undoing a swap keeps the
      "changed by the client" pencil.*
- [x] **D-12** **Cancellation rules per nutritionist.** The 24h / 4h tiers are
      platform-wide. — M
      **Done:** each nutritionist picks Flexible (12h/2h), Standard (24h/4h, default) or
      Strict (48h/12h) on the availability page; every booking keeps the hours it was made
      under, the refund reads only those; shown at the booking step (a paid booking under a
      rule changed since is refused), on the client hub, in the accepted email, in the
      session dialog, on the Terms page and in `/api/v1` (409 for a paid booking under a rule
      the app did not show). See `appointments_booking.md` § "Cancellation rule per nutritionist".
- [ ] **D-13** **Staff accounts** (an assistant with limited access to a practice). — L

---

## Phase E — Owner decisions before any work

Large, and not justified by this review alone.

- [ ] **E-1** **Invoices, receipts and Greek myDATA.** No code today; the open question
      is in `docs/implementation/professionals/payments/accountant_commission_invoicing_note.md`.
      Options: build nothing and say so; issue plain receipts; integrate a myDATA provider.
- [ ] **E-2** **Subscriptions a nutritionist sells to their own clients** (monthly
      follow-up plans). Only the platform's own subscriptions exist.
- [ ] **E-3** **Greek food-composition data.** Greek names today are translations of USDA
      foods, plus 77 dishes. A Greek composition table is a data-licensing question.
- [ ] **E-4** **Video beyond Google Meet** (Zoom, in-app). A pasted link works today.
- [ ] **E-5** **SMS or Viber reminders.** Email and push only today.
- [ ] **E-6** **Field-level encryption of health data** and an external security test.

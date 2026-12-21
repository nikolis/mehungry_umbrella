# Nutritionist workspace — usability worklist

> **What this is.** The to-do list that came out of the 2026-12-04 usability test of
> the whole nutritionist experience. Three reviewers took part: a practising clinical
> dietitian persona who used the local app in a browser, a product developer who read
> the code and docs, and a front-end developer who read the code and screenshots. In a
> second round they reconciled their findings into one agreed list.
>
> **Verdict at test time:** the nutritionist would **not** pay €29.90/mo yet. They would
> pay once **Phase 1** ships and research returns real results for type 2 diabetes,
> PCOS and IBS. They would switch from Athlisis once Phases 2–3 follow, together with
> Greek PDF plan export and appointment reminders.
>
> **Picking this up?** Read [`workspace_usability_handover.md`](workspace_usability_handover.md)
> first: where the branch is, what's merged, how to ship and test it.
>
> **How to use this list**
> - Tick `[x]` an item only when it is merged, and add the commit hash after it:
>   `- [x] **P1-01** … (abc1234)`.
> - Make each item, or a tightly related group, on its own branch from `origin/master`.
> - Follow the doc-sync rule in `CLAUDE.md`: when an item changes behaviour, update the
>   matching feature or implementation doc in the same change. When it changes
>   `/api/v1`, also update `docs/implementation/new_dec_specs/mobile_api_spec.md`.
> - The `file:line` references below are as of 2026-12-04. Re-check them before editing.
> - Effort: **S** ≈ under a day · **M** ≈ 1–3 days · **L** ≈ a week or more.
> - Items marked *(verify on prod)* were seen against the thin local database
>   (13 recipes, little research data). Confirm them against production before
>   building anything.

---

## Practitioner decisions (inputs, already settled)

The reviewer nutritionist answered these product questions. Build to these answers unless
the owner overrides them.

| Question | Decision |
|---|---|
| Client disconnects: what happens to the nutritionist's notes? | Keep them read-only in a **"Past clients"** archive (Greek record-keeping duty). The client can download a copy and request deletion; the client cannot delete clinical notes. |
| Booking model | Requests need approval (the default). Instant booking for returning clients is a nice-to-have. **Unanswered requests expire after 48h**, and the client is told. |
| Free 15-minute intro | **Optional, off by default** (today it is mandatory: payments.ex:370-373). |
| What the nutritionist needs first each morning | Today's appointments (with Log visit), then new requests, then unread messages and questionnaire answers. One screen, on a phone. |
| How a week is planned | Mostly by adapting last week or a template. One **Plan** panel: *copy last week / apply template / AI draft → edit*. |
| More than one nutritionist per client? | No — one per client is fine. |
| When the questionnaire is filled | **Before the first session**, sent automatically when a booking is accepted. |
| Credentials on the profile | ΠΣΔΔ membership, degree, Ministry of Health licence number. A "verified" badge only once credentials are actually checked. Drop "as stated by the nutritionist". |
| Prices while online payment is off | **Show them**, labelled **"pay at the practice"**. |
| Availability | **Split shifts** (e.g. 09–14 and 17–21) plus **holidays / blocked dates**. |
| Research findings | For the nutritionist's own preparation; **never shown to clients automatically**. The nutritionist chooses what to share. |

---

## Phase 1 — Must fix before charging

In the agreed order. These are correctness, trust and workflow fixes, not looks.

### P1-01 · Local times everywhere — S · ✅ `6c07fd0c5` (deployed v165)
- [x] `NutritionistAuthLive` assigns `@tz` once; shared display helper `MehungryWeb.LocalTime` over `Mehungry.Time`.
- [x] Public booking widget: slots grouped by the nutritionist's local day, local times, zone named; the submitted value stays UTC.
- [x] Dashboard, client file (session ribbon, appointment history, visit-form picker and pre-filled date) and message timestamps use local time.
- [x] The client's `/my-nutritionist` hub read the timezone from the consumer `user_profile` (always UTC); it now reads the `professional_profile`.
- [x] "Set your timezone" dashboard setup step; new profiles fall back to `Europe/Athens` for Greek when the browser's zone can't be read.
- [ ] Follow-up: existing prod profiles with `timezone IS NULL` still read their availability as UTC. Find them and have those nutritionists set it.

### P1-02 · The client summary tells the truth — S · ✅ `494271b76`
- [x] BMI, BMR and TDEE come from the **latest measurement**, not the intake: one core rule, `Professionals.get_current_intake/1` / `Anthropometrics.current/3`.
- [x] *(widened while fixing)* The AI planner's calorie band and calorie target (`ClientMealContext`) use the same current figures, so the Energy card and a draft's calorie range can't disagree.
- [x] Visits dated after today (in the nutritionist's timezone) are never the "Last visit", don't feed the cards, and stay out of the progress trend. `ConsultationNote` rejects a `visit_date` more than a day past today's UTC date; the visit form's date picker stops at today.
- [x] "Log measurement" is hidden on appointments whose day hasn't come, and the event is refused. The measurement's pre-filled date is now the appointment's local day (it used the UTC day).
- [x] "Next steps" comes from the newest visit that recorded some, so a measurement-only visit doesn't wipe it.
- [x] The Overview's appointment list is split into **Upcoming** (soonest first, with times) and **Past**.
- **Done when:** the weight, BMI and trend cards agree, and logging a measurement from tomorrow's appointment changes neither "Last visit" nor "Next steps". Guarded by `anthropometrics_test.exs` (`current/3`), `consultation_note_test.exs`, and the P1-02 tests in `client_detail_test.exs` and `appointment_calendar_test.exs`.

### P1-03 · Connection-lost indicator — S · ✅ `8fc55b49d`
- [x] A connection-lost bar in the nutritionist layout ("Connection lost — reconnecting. Keep this page open; anything you were typing is kept."). It is shown only after a live connection drops, never on first load, and is translated.
- [x] Unsaved text survives a reconnect. `phx-auto-recover` alone couldn't do it: the remount closes the modal or edit mode, so LiveView's form recovery has no form to restore into. The visit form, the intake form and the appointment measurement form now keep a draft in the tab's `sessionStorage` (`Hooks.DraftKeeper` + `MehungryWeb.DraftKeeper`). It is restored, with a notice, when the form opens again, and cleared on a successful save. Pattern: `docs/reference_architecture/form_draft_keeper.md`.
- **Checked in a browser** (DevTools offline): the bar shows while offline and hides on reconnect, and the note typed before the drop comes back. Server half guarded by `connection_lost_test.exs`.

### P1-04 · Clinical printout — S–M · ✅
- [x] Print CSS moved to `app.css`, scoped with `:has(#printable)`: black on white whatever the theme, only the record printed, the sidebar offset removed, no blank first page.
- [x] Letterhead: practitioner name, specialization, registration line, practice contact; client name, date of birth with age, "Printed on"; "page / pages" numbers from a named `@page record`.
- [x] The placeholder `managed-…@clients.m3hungry.invalid` address is never shown (`Accounts.placeholder_email?/1`), and `ensure_client_record/2` no longer copies it into new files. The "m3hungry client" pill is gone.
- [x] Every visit is a compact row: number, date, modality, a measurement line (weight, BMI, body fat, waist, muscle mass, BMR), notes, to-do. Conditions are a plain line, not paprika pills.
- **Checked** by printing the demo client's record to PDF with headless Chrome (3 pages, all text on white). Still open: existing rows already holding the placeholder email in `professional_clients.email` are hidden, not cleaned; a one-off `UPDATE … SET email = NULL WHERE email LIKE '%@clients.m3hungry.invalid'` would tidy them.

### P1-05 · An accepted booking becomes a client — M · ◐ mostly done
- [x] A non-client booker's appointment offers **"Invite as client"** (`80dc47b1c`), and their request offers **"Accept & invite as client"** in one click (next to "Accept only").
- [x] The questionnaire opens before a client file exists (`Professionals.questionnaire_access/2`), and `/my-nutritionist` shows a questionnaire card (`b1c286505`).
- [x] **The questionnaire is sent automatically** with the booking-accepted email when it hasn't been started (`Professionals.questionnaire_request/2`: client → link to it; invited booker → accept first, link to the hub). The client file's Record tab has a **"Send questionnaire"** card while it's unanswered (email via `ClientConnectionMailerWorker`, kind `"questionnaire"`; a login-less client is told to fill it in together). `questionnaire_status/2` moved from the hub into the core.
- [x] "Log measurement" is hidden (and refused) for a non-client booker (`80dc47b1c`).
- [x] The dashboard's "View client" link shows only for actual clients (`Professionals.client_ids/1`).
- [ ] Hide clinician-only questions (Observations, Reason justification, Expectations assessment) from the client form; make "Age" a number field.
- [ ] Redirect the legacy `/notifications/invitations` page ("Tutor Invitations", `user_invitations.ex`) to `/my-nutritionist`.

### P1-06 · Invitation privacy and tracking — M · ◐ web done
- [x] The name search reaches **only people who booked with this nutritionist**, with no email lookup (`search_invitable_users/3`). It is kept for bookers whose email isn't known (Facebook/Google logins). A share link / QR is not built yet.
- [x] One invite path, `Professionals.invite_by_email/4`, gives the same "Invitation sent to …" whether or not the address has an account; the "No m3hungry account found" step is gone.
- [x] An invitation to join (no account yet) is recorded in the new `client_join_invitations` table, listed under "Sent invitations" ("Waiting for them to join" / "Joined"), and counted on the dashboard (`count_pending_invitations/1`).
- [ ] Merge the four add-client paths (Create, Invite, CSV, the Invitations page) into one "Add client" entry with three options.
- [x] `Integer.parse` instead of `String.to_integer` on ids from the URL and from events (client file, invitations page); a malformed client id is "Client not found".
- [ ] **Mobile API still leaks:** `POST /api/v1/nutritionist/invitations` answers `client_not_found` (422) for an unknown address. Moving it to `invite_by_email/4` changes the mobile contract (and needs a claim-URL builder on the API side), so it waits for a coordinated mobile change; update `mobile_api_spec.md` with it.

### P1-07 · A "Today" dashboard — M · ✅
- [x] `/nutritionist` leads with **Sessions** (today and tomorrow, local times, "Open file" for clients) and **Needs your attention** (booking requests, drafts to approve, unread messages per client, clients quiet for 30+ days), phone-first, from one core call `Professionals.today_overview/2`.
- [x] Only `accepted` appointments are sessions, and the "ahead" count is a real count query (the old list mixed requests and was capped at 5).
- [x] Vanity tiles (Blueprints, the 5-capped "Upcoming") and the sales tagline are gone; small counts remain (clients, pending invitations of both kinds, net earnings while payments are on).
- [x] Setup checklist: "n of m done", completed steps marked "Done" instead of struck through, timezone step included (photo/bio/availability/services steps are still to add).
- [x] Sidebar badge on **Appointments** with the number of requests waiting. (Keeping the badges live via PubSub instead of a query per layout render is front-end debt C5.)
- **Checked** in a browser at desktop and phone width on the demo practice.

### P1-08 · A lapsed subscription is not bookable — S–M · ✅
- [x] One filter, `Professionals.listable_profiles_query/0`: published **and** the Pro subscription hasn't ended (`Subscriptions.lapsed_nutritionist?/1`). Used by the directory and its city list, `/nutritionists/:slug`, `/@handle`, published articles, the sitemap, and through them the `/api/v1/nutritionists*` routes; `mobile_api_spec.md` updated.
- [x] `request_appointment/4` refuses a lapsed nutritionist (`{:error, :not_found}`), so a connected client's hub and the API can't book them either.
- [x] A lapsed nutritionist opening the workspace goes to `/upgrade?plan=pro` with "Your Pro subscription has ended. Your public profile is hidden and clients can't book you until you renew — your clients and records are kept." (a read-only workspace is not built).
- Note: "lapsed" means a subscription record exists and is not on Pro. A profile with no subscription record at all (only possible for seeded or hand-made data — the workspace that creates profiles requires Pro) stays listed.

### P1-09 · AI draft review a nutritionist can judge — M *(verify on prod)* · ◐ review UI done
- [x] For each day: kcal, protein, carbs and fat (`PlanDrafts.day_nutrition/1`, the calendar's own math), flagged against the client's calorie range shown at the top; portions show as "×2" on the recipe; each recipe links to its page.
- [x] Undo a removal (one step); the ✕ buttons already had screen-reader labels.
- [ ] Swap a meal (re-search that slot) — needs a planner call per slot; not built.
- [x] **"Approve and add to calendar"** is the primary button; "View Plan" in the client header is now secondary.
- [x] The calendar below the draft opens on the draft's week. *(P2-05: the client calendar, and the Plan panel, open on a pending draft's week.)*
- [x] The failure message was already readable ("The planner could not build a plan from the available recipes. Try loosening the preferences or adding more recipes."); the repeated progress log now collapses ("Searching recipe catalog… ×12").
- [x] Hide the empty "Meal plan history" and "Ratings" cards. *(P2-05.)*
- [ ] **On prod:** judge the drafts' clinical quality against the real catalogue. *(The rules themselves were built in P2-05.)*

### P1-10 · Research that shows results — M *(verify on prod)*
- [ ] Tune the biomed-fact-miner prompt so each fact states the study's **result**, not its methods. This is upstream; see `docs/implementation/fact_mining.md`.
- [ ] Apply the relevance filter (`FactRelevanceWorker`) to the nutritionist view, so off-topic papers (other conditions, drug-only trials) are excluded.
- [ ] Study-type badges and evidence ordering on **free claims** too (today only on licence-cleared publications, `fact_mining.ex:671-687`), to match the "meta-analyses first" promise.
- [ ] Move the verified / contradicted / unverified counts out of the lead position.
- [ ] Mine and verify coverage for type 2 diabetes, PCOS and IBS on prod.

### P1-11 · Notify the client — M · ✅
- [x] Invitation, message and moved-appointment notifications plus emails (`300c14833`); 24h `appointment_reminder` to both sides, sent once (`0275e6f78`).
- [x] `plan_published` (on draft approval: notification + email linking to the calendar) and `questionnaire_requested` (on "Send questionnaire": notification + the existing email).
- [x] Booking requests expire after **48h** (or once their time has passed): declined, card hold released, client notified + emailed "lapsed unanswered" with a rebook link (`AppointmentRequestExpiryWorker`, hourly).
- [x] Unread client messages already email the nutritionist (first unread per thread, v165); a separate daily digest isn't needed for now.
- [x] The Messages tab warns when the client has no login and can't read messages yet.
- [x] `notifications_system.md` and the mobile spec list the three new types. **The mobile app must handle them** (or at least ignore them, which the spec already requires).

### P1-12 · Public booking a visitor can use — S–M · ✅
- [x] Visitors who aren't logged in see the whole booking wizard and free times; they sign in (or create an account) only to confirm, and come back to the profile with that time still selected (`?return_to=` on the login and registration pages, local paths only; `?slot=` reopens the booking).
- [x] No slots on public holidays: 25 Dec and 1 Jan everywhere, plus the Greek holidays (fixed and Orthodox-Easter based) for practices on Athens time (`Professionals.Holidays`). A nutritionist's own days off (blocked dates) are P2-08.
- [x] "Cancel & refund" only on appointments with a held or taken payment; otherwise "Cancel appointment". Requests are labelled with the person's name (or profile alias), never their email or a placeholder address.

---

## Phase 2 — High-value next

### P2-01 · Greek everywhere — M *(done on branch `nutritionist-p2-01`)*
- [x] Add a `MehungryWeb.DateFmt` helper (short / long / day) with Greek month names. Replace the 25 `Calendar.strftime` calls that use `%b`/`%a`/`%B`. *(`DateFmt.strftime/2` takes the same formats; in Greek: Greek names, genitive month after a day, day-before-month order. Used across the workspace, the measurement charts, the public booking widget, the client's "My nutritionist" page and public articles; `LocalTime.strftime` goes through it.)*
- [x] Greek number and currency format (77,3 kg · 1,66 m · 60,00 €); translate "pt"; readable week labels in analytics instead of ISO dates. *(`MehungryWeb.NumFmt.num/euros`; analytics axes read "5 Δεκ" / "Δεκ 2026" and keep chronological order. Whole numbers drop ".0": "80 kg".)*
- [x] Measurement inputs use `inputmode="decimal"` and accept a comma. *(`DecimalComma.normalize/2` in the intake and visit changesets, so every caller of those changesets takes "77,3"; no `/api/v1` route writes them today.)*
- [x] The language switch keeps you in the workspace: pass `return_to` and don't rewrite paths without a language prefix. *(`swap_path` leaves a path alone when it has no localized twin route.)*
- [x] Greek placeholders: ΠΣΔΔ / licence instead of HCPC / CORU / Dublin. *(City/region were already Greek; the register now suggests ΠΣΔΔ and the number field says "μητρώου ή άδειας άσκησης".)*
- [x] Check that `<html lang>` is `el` on `/nutritionist` when the session language is Greek. *(It was; now covered by a test.)*
- [ ] Not done: the admin pages and consumer screens outside the workspace still use `Calendar.strftime`; number inputs in Payments (price) still need a dot.

### P2-02 · Navigation — S *(done on branch `nutritionist-p2-01`)*
- [x] Group the sidebar: **Today** (Dashboard, Appointments) · **Clients** (Clients, Invitations, Questionnaire) · **Knowledge** (Research, My notes, Blueprints) · **Get found** (Public profile, Articles) · **Business** (Analytics, Payments). *(Entries in `MehungryWeb.NutritionistNav.sections/0`; "My Profile" is now "Public profile".)*
- [x] `<.link navigate>` plus `aria-current` and an active-item style (`layout_view.ex` `nutritionist_link/1`). Rename "Onboarding Qs" to "Questionnaire". *(The current path comes from a `handle_params` hook in `NutritionistAuthLive`; longest matching entry wins, so `/research/notes` is "My notes". The page heading is now "Client questionnaire".)*
- [x] Remove the duplicate "Back to dashboard" (`nutritionist_live.heex:51-57`) and use breadcrumbs (Clients › Name). *(`NutritionistNav.breadcrumbs/1` on the client file, printable record, client meal plan, research condition and paper, article editor and blueprint editor.)*
- [x] Remove or merge the orphan `/nutritionist/conditions` into Research. *(Removed: `HealthLive` and `ConditionDetailLive` deleted; the URLs 301 to `/nutritionist/research[/:id]`.)*
- [x] Phone: top app bar with the page title and a menu button (`aria-label`, `aria-expanded`, closes on Esc), replacing the orange floating button that covers "+ New". *(The bar shows the section's name; opening moves focus into the menu; the menu closes on navigation, Esc, the backdrop or ✕.)*
- [x] *(The My Clients header overflowing on a phone was fixed in P2-03.)*

### P2-03 · Client roster as a table — M *(done on branch `nutritionist-p2-01`)*
- [x] From the `md` width up, a table with columns: name (avatar + status) · conditions · last visit · next appointment · weight trend sparkline · unread · a ⋯ menu. Cards below `md` (`clients.ex:446`). *(Data from `Professionals.roster_overview/1`; the sparkline is `MeasurementChart.trend/2`, so its colours match the client file's cards. Since 3-C 5 the table starts at `lg` and Conditions at `xl`.)*
- [x] Search by name; sort by next appointment, last seen, or name. *("Last seen" is the last visit: we don't record when a client was last active.)*
- [x] The main action is **Open file**; "View plan", "Get claim link" and "Remove" go in the menu. Remove goes through the confirm dialog, not the bare ✕ (`clients.ex:517-565`). *(Also "Printable record" in the menu. `page_header` actions now wrap on a phone, which fixes the cut-off "Invite client".)*
- [ ] Not done: weight change is coloured by the client-file rule (loss green, gain red), which is wrong for a client who should gain; a per-client goal direction would fix both places.

### P2-04 · Past clients archive — M *(decision made: read-only archive; done on branch `nutritionist-p2-01`)*
- [x] A disconnect keeps the `ProfessionalClient` and the nutritionist's notes, read-only, under **Past clients**. Messaging, plans and calendar access stop (`professionals.ex:552-565`). *(Migration `20261205150000` adds `archived_at` and `deletion_requested_at` to `professional_clients`. "Past" = file without an assignment; `/nutritionist/clients?view=past`, read-only record page, Delete file.)*
- [x] The client can download a copy and request deletion. *(On the web "My nutritionist" hub: JSON download, and a request that notifies the nutritionist (`record_deletion_requested`). The nutritionist decides, because of record-keeping duties.)*
- [x] Bring the landing-page copy in line with this ("Who owns my clients and their records?", `for_nutritionists_live.ex:800-803`).
- [ ] Not done: download and deletion request on the mobile app; the mobile app doesn't show `record_deletion_requested` yet.

### P2-05 · One Plan panel — M–L *(done on branch `nutritionist-p2-05`)*
- [x] On the client's Planning tab: **Copy last week · Apply template · Draft with AI**, then edit. Fold in Blueprints, "Assign a saved plan" and direct calendar editing. *(One week-scoped panel: the week's meals, the three methods as tabs, "Edit in calendar" opens the calendar on that week. `History.copy_week/4` (fill gaps or replace) and `week_summary/2`. Blueprints stay their own page for building templates.)*
- [x] The AI draft respects dietary phases and clinical rules (e.g. low-residue: no raw salads or nuts), no same meal at lunch and dinner on the same day, and includes snacks. *(Built: `dietary_phase` on the client file (Low-residue / Low-FODMAP, migration `20261206090000`) enforced through the planner's guards (`Professionals.DietaryPhase`); `:no_repeat_in_day` (no leftover dinners) and `:snacks_required` for client plans. Deployed v172 2026-12-05. Prod dry run (the owner's test client, next week, replace mode, nothing saved): no phase and low-residue both gave 7 full days, both snacks every day, no dish twice in a day, no calorie warnings; the low-residue week had no salads, nuts or legumes (snacks: baked banana, melon, peach, Greek yogurt, cheese). The catalogue is the limit: 45 public recipes, low-residue keeps 25 (5 mains, so breakfasts and dinners repeat across the week) and low-FODMAP keeps 14 with no main at all (onion/garlic everywhere), so a low-FODMAP draft can't fill Lunch/Dinner until low-FODMAP mains are added. Borderline low-residue picks to review: mushroom risotto, moussaka, fruit cocktail.)*

### P2-06 · Conditions and measurements that look clinical — M *(built on branch `nutritionist-p2-06`)*
- [x] Clean the condition registry:
  - merge duplicates (IBS / Irritable Bowel Syndrome, Kidney Stones / Renal Calculi);
  - keep diets out of the client-condition picker (filter `category: "dietary_pattern"`, `client_detail.ex:89`);
  - fix capitalisation, remove junk and test rows, add ICD-10 codes.
  *(`Health.RegistryCleanup` — run by hand per environment, dry run by default; references move with the merge. ICD-10 codes for 141 of 194 catalogue conditions (migration `20261206120000` adds the column). The picker is grouped by category and shows the code. **Production run still to do.**)*
- [x] Standard measurement sites: mid-upper arm, hip, thigh / calf instead of Hands / Glutes / Feet. Add waist-to-hip ratio. *(Hip reuses `glutes_cm` (same WHO site); new `arm_cm`, `thigh_cm`, `calf_cm`; WHR computed. Hands/feet only where old readings exist. Mobile API additive, spec updated.)*
- [x] Show conditions on the client Overview, not only on the Record tab. *(In the client-file header on every tab, with ICD-10 and the dietary phase.)*
- [x] Group the visit form into Session · Anthropometrics (unit suffix inside the input, live change since the last visit) · Notes / Plan. Email and phone fields get `type="email"` and `type="tel"` (`client_detail_components.ex:1312-1399, :1492-1495`).
- [x] *(Added after the food-preferences work landed:)* a food the client loves that their **dietary phase** excludes is flagged on the food-preferences card, like a condition conflict.
- [ ] Open: the registry still has allergy and intolerance conditions (Peanut Allergy, Lactose Intolerance…) that the client's food preferences now also record as allergens; decide which one is the record of truth.

### P2-07 · Fuller public profile — M *(built on branch `nutritionist-p2-07`, on top of P2-06)*
- [x] Structured specialties (reuse the waitlist topics), languages, online / in-person, and services with prices labelled "pay at the practice" (`professional_profile.ex:15-45`). *(`specialties` / `languages` / `consults_in_person` / `consults_online`, migration `20261206140000`; "Your practice" section in the editor; chips + modality on the profile header and directory cards; a "Services and prices" list on the profile.)*
- [x] Credentials: ΠΣΔΔ membership, degree, licence number, linked to the register lookup where one exists. Drop "as stated by the nutritionist". *(`degree`, `licence_number` + the existing register fields, in a Credentials block. Only HCPC has a known lookup link so far; ΠΣΔΔ has none we could confirm — add it in `PracticeLabels` when there is one.)*
- [x] Filter the directory by condition, language and modality; match waitlist entries to profiles automatically. *("Condition" is the waitlist topic. Matches show on each waitlist request in the admin page; the introduction email is still sent by hand. Web + `/api/v1/nutritionists` filters.)*
- [x] Fix the JSON-LD `url`: use the canonical `https://www.m3hungry.com/<locale>/nutritionists/<slug>`, not the endpoint host. *(Profile and article pages.)*
- [x] Normalise city names on save (title case, remove duplicates). Exclude empty or test bios from the directory. *(Same rule applied to existing rows by the migration; placeholder bios also leave the sitemap.)*
- [x] Nutritionists need to fill the new fields (existing profiles start with no specialties or languages, so the filters find nobody until they do): a setup-checklist step on the Today dashboard, "Say what you help with and which languages you speak".

### P2-08 · Availability that matches a Greek clinic — M *(built on branch `nutritionist-p2-08`, on top of P2-07)*
- [x] Several windows per day (split shifts) (`profile_edit.ex:177`). *(`NutritionistLive.WeeklyHours`: "+ Add hours" / "Remove" per day; overlapping or reversed windows refused on save.)*
- [x] Holidays and blocked dates; the service duration sets the slot length. *(Public holidays were P1-12. Days off: `professional_blocked_dates`, migration `20261206160000`, a "Days off" section saved straight away. Slots follow the chosen service's length in the booking widget and `/api/v1/.../slots?service_id=`; the appointment's end comes from the service; the profile length becomes the default.)*
- [x] The free 15-minute intro is **optional, off by default** (`payments.ex:370-373`). *(Seeded inactive; an on/off switch on Payments. Intros that already existed were left on — say if they should be switched off on production too.)*
- [x] Time picker: a native `<select>` 06:00–22:00 in 15-minute steps, or `input type="time" step="900"`, instead of the 96-entry grid that opens at 00:00. Unchecked days are dimmed and disabled. *(Native selects; a saved time outside 06–22 still shows as itself.)*
- [x] "View public profile" button after saving. *(A "Saved. This is what clients see now." banner with the button, for a public profile.)*

### P2-09 · Appointments calendar — M–L *(built on branch `nutritionist-p2-09`)*
- [x] Week and agenda views (today there are only month and day views). *(Day / Week / Agenda switch with ‹ › stepping; Agenda = the next two weeks as a list.)*
- [x] Status tokens plus an icon (clock for requested, check for confirmed) instead of amber/basil colour alone (`appointment_calendar.ex:747-763, 807, 1063, 1231`). *(Icons with screen-reader names on blocks, agenda rows and the legend; month markers differ in shape.)*
- [x] Online / in-person field on the appointment. *(`modality`, migration `20261206180000`; chosen by the client when the practice offers both, set in the form; in-person invites carry the office address and no Meet link; `/api/v1` additive, spec updated.)*
- [x] Phone: the day schedule comes above the fold, before the month grid.
- [x] "Connect Google Calendar" becomes a secondary button.
- [x] *(Added:)* days off (P2-08) and public holidays are marked on the Day and Week views ("Day off · no times are offered to clients"; the week column is greyed and its availability not shaded).

### P2-10 · Research notes connected to clients — M *(built on branch `nutritionist-p2-10`)*
- [x] On the client file: "Your saved findings for ‹condition›" plus an "Open research for ‹condition›" link. *(Overview → "Research for this client" card.)*
- [x] Insert a note into a message or plan **only when the nutritionist chooses to**, rewritten in the nutritionist's own words. *("Use in a message" / "Use in the plan brief" put it in as an editable draft with a reminder; nothing is sent.)*

---

## Phase 3 — Professional look ("clinical paper")

Agreed by all three reviewers. Ship the **cheap wins (3-A)** at any time. Do the **full
re-skin (3-B onward)** after Phase 1, together with the single form layer, so forms
are rebuilt only once.

> **Update 2026-12-04:** a light mode landed on `master` the same day (commit `7a83a87f5`):
> theme tokens are CSS variables in `assets/css/theme.css`, redefined under
> `[data-theme="light"]`, with a `<.theme_toggle />` in the nutritionist sidebar. **Dark is
> still the default.** So 3-B no longer has to build the token layer. What remains is:
> deciding whether the workspace defaults to light, adding status tokens and a compact
> density, and checking the light palette against the spec below. See
> `docs/features/appearance_light_dark.md` and `design_system.md` → Themes before starting.

**Visual spec**

| Token | Hex | Use |
|---|---|---|
| `bg` | `#F7F5F0` | page |
| `surface` | `#FFFFFF` | cards, tables |
| `surface-2` | `#F1EEE6` | table header, inputs |
| `rule` | `#E2DDD1` | borders |
| `text` | `#1C1A16` | body |
| `muted` | `#5E5849` | secondary text |
| `action` | `#B8461A` (hover `#9C3B15`) | buttons and links, passes AA contrast on white |
| `brand` | `#E8622C` | logo and active-nav marker only |
| `data` | `#17695D` | numbers, chart line |
| `ok` / `warn` / `crit` / `info` | `#2E7A4B` / `#9A6410` / `#B42318` / `#2B5F9E` | status only, always with an icon or text |
| `focus` | `#2B5F9E` | 2px ring, offset 2 |
| `nav` | `#17140F`, text `#F4EEDD` | sidebar (the one brand-dark element) |

- **Type:**
  - Literata (already self-hosted, has Greek) for H1 and the client name only; Inter (self-hosted, Latin and Greek subsets) for everything else.
  - Numbers use equal-width digits (tabular).
  - Sizes 12/13/14/16/20/24: body 14px, table rows 13px, nothing under 12px.
- **Density:** 8px grid, 16px card padding, 40px table rows, content `max-w-7xl` aligned left.
- **Settings:** light is the default; **dark mode** and **compact density** are user settings, using the same CSS variables.
- **Component rules:**
  1. One primary button per screen, and it is the next clinical step (Log visit, Accept, Approve draft).
  2. Brand orange never carries meaning; status uses status tokens plus an icon or text.
  3. People, appointments, visits, questions and notes are **tables** from `md` up; cards only below.
  4. Numbers: data colour, tabular digits, unit in muted text, signed change coloured by whether it moves toward the goal.
  5. Destructive actions go through `<.confirm_dialog>` with a red button naming the verb; no native `confirm()`.
  6. Modals size to their content (sm/md/lg), have a required title, and become full-screen sheets on phones.
  7. No scrolling box inside a scrolling page, and no horizontal page scroll.
  8. No emoji; icon-only controls need an `aria-label`; dates and numbers always go through the locale formatter.

**Risks:**
- `docs/implementation/infrastructure/design_system.md` treats ink/paprika as the brand. Add the workspace theme as a **scoped token layer**, not a fork, and update that doc.
- Re-theming shared components (e.g. `SelectComponent`) also reaches consumer pages.
- The two workspace screenshots on `/for-nutritionists` (`priv/static/images/landing/pro-*.webp`) must be recaptured afterwards (`scripts/landing/seed_demo_practice.exs`).

### 3-A · Cheap wins (any time) — S each *(built on branch `nutritionist-p3a`)*
- [x] Put Literata first in `fontFamily.display` and remove the `.landing-page` scoping. Card headings use sans 600 (headings currently fall back to Times on Linux and Android).
- [x] *(chips, pills, badge and Publish done; "one primary per screen" is enforced screen by screen in 3-C)* One primary button per screen. "Visit N" chips, condition pills and the "Pending claim" badge stop using paprika (`client_detail_components.ex:1233`, `client_record.ex`). "Publish" in the article editor stops using basil.
- [x] Focus ring from the `focus` token, replacing the default blue from `@tailwindcss/forms` and the `.input` `focus:outline-none` (`core_components.ex:1299`).
- [x] Form errors show only after the field has been used, with `used_input?/1` (`core_components.ex:1240, 1288-1311, 1333`; see `waitlist_form.ex:196`).
- [x] Flash messages: bottom right, a labelled close button, info auto-hides after 5s, errors stay (`nutritionist_live.heex:11-45`).
- [x] Message bubble timestamp readable (≥12px, AA contrast) (`core_components.ex:1989-1993`).
- [x] *(titles were already set; the questionnaire icon buttons got labels)* Every workspace page sets its own title (onboarding questions shows "Discover & Analyze Recipes"; the article editor shows "My Articles"). Icon buttons get `aria-label`s.
- [x] *(native search input + one shared `<datalist>`; the separate paragraph Saves stay — each paragraph is its own form)* Article editor: the 713-entry Compound `<select>` becomes a searchable combobox; fix the overflow and the clipped "Ad"; one Save button; a visible cover-image control (N18).
- [x] Remove the 14 `text-[10px]` uses (minimum 11–12px).

### 3-B · Token layer and form foundation — L *(built on branch `nutritionist-p3a`, ships with 3-A)*
- [x] *(`[data-workspace]` light palette from the spec, status tokens `status-ok/warn/crit/info`, `.workspace-nav` dark sidebar, `data-density="compact"`; workspace defaults to light — user decision 2026-12-06)* Workspace CSS variables plus a Tailwind mapping; a dark variant through the same variables; a compact-density class.
- [x] *(`<.field>` in core; the three `labeled/1` copies are gone; one `[data-workspace]` CSS layer styles every input/select/textarea from the tokens, so the hand-written inputs no longer need their colour classes or `.profile-form`; the empty floating `<label>` is no longer rendered. Per-input markup clean-up continues screen by screen in 3-C.)* One `<.field label hint errors>` plus a token-styled `<.input>`. Migrate the 62 hand-written inputs, remove the nested labels and the three copies of `labeled/1` (`client_detail_components.ex:1910`, `payments.ex:577`, `profile_edit.ex:586`). Remove the workspace's dependence on `.profile-form` and the floating-label CSS (`essentials.css:490`).
- [x] *(one dialog in the workspace layout handles every `data-confirm`; the red button is named after the clicked control)* `<.confirm_dialog>` replacing the 16 `data-confirm` uses; make `:danger` red by default (`core_components.ex:850`).
- [x] *(`size` :sm/:md/:lg, optional `title` — required in practice: workspace modals carry `<id>-title`; phone = full-screen sheet)* `.modal` sizes plus a required title slot that sets `aria-labelledby`; remove `min-h-64` (`core_components.ex:586-592`).
- [x] *(all five in core; avatar + copy button in use, stat card / status badge / data table adopted screen by screen in 3-C)* Shared `<.avatar>` (show the email initial instead of "?"), `<.stat_card>`, `<.status_badge>`, `<.data_table>`, and one copy-to-clipboard pattern through the `Copy` hook.

### 3-C · Apply screen by screen (one PR each, in this order)
- [x] 1. Layout chrome: sidebar, top bar, flash messages, connection-lost bar. *(Sidebar and the phone top bar are the one dark element, in both themes — user confirmed 2026-12-06; language switch and count badges off brand orange; compact toggle has its own icon; menu shadow only while open; skip-to-content link; content `max-w-7xl` aligned left; flash and connection-lost bar on status tokens.)*
- [x] 2. Client file (Overview, Record) and the visit modal: *(done 2026-12-06 — weight only in the Progress cards; BMI with WHO class badge; axis from the readings, band/goal noted at the edge when outside; horizontal thinned dates; point tooltips + "Show as table"; `<.show_more>` instead of inner scroll boxes, message thread uncapped; tab bar `overflow-y-hidden`; visit date column widened.)*
  - weight shown once;
  - BMI with its WHO class ("Obesity I");
  - chart y-axis clamped to the data, with the healthy band shown as an annotation (`measurement_chart.ex`);
  - horizontal, thinned date labels;
  - point tooltips and a "Show as table" toggle;
  - no nested scroll boxes (`:753, :1214, :1800, :1833`);
  - fix the tab-bar scrollbar (`:116`).
- [x] 3. Dashboard ("Today" view from P1-07). *(Sessions as a table from `md` — `<.data_table>`, cards below; in person / online from the appointment itself; counts neutral, not orange; practice numbers via `<.stat_card>` in the data colour; the sidebar active marker is a left bar instead of an inset shadow that drew an orange outline.)*
- [x] 4. Appointments (P2-09). *(Day and week timelines show the whole 06:00–22:00 day in the page — no 70vh scrolling box; the selected day is a ring, not orange; the client-type toggle and copy button off brand orange; the restored-draft notice on the info token.)*
- [x] 5. Client roster (P2-03). *(The table starts at `lg`, not `md`: beside the 256px sidebar a 7-column table overflowed and scrolled the page sideways at 768–1023px; cards below `lg`. The Conditions column joins at `xl`. "Pending claim" is neutral with a clock icon and never wraps.)*
- [x] 6. Printed record (P1-04 letterhead). *(One date format (dd/mm/yyyy) throughout; empty intake measurements take no space instead of printing "—"; BMI carries its WHO class; values tabular in the data colour. The print stylesheet from P1-04 is unchanged and still hides the new chrome — skip link, flash, connection bar.)*
- [x] 7. AI draft review (P1-09). *(The draft panel and its "not visible to the client" label move from brand orange to the warn status with an eye-slash icon; day calories within / outside the client's range use the ok / warn tokens, outside also with a warning icon beside the "(below range)" words. Approve stays the one primary button.)*
- [x] 8. Public profile and directory in their **own minimal layout** (logo, "Find a nutritionist", log in, language): *(`directory_live` layout set per LiveView in mount — directory, profile and article stay in the `:maybe` session, so auth, locale and the crawler render (200, one H1, canonical, JSON-LD) are unchanged; small footer; the recruit banner stays on the directory only; map-pin icon; the phone is plain text with a phone icon and a digits-only `tel:` link.)*
  - no consumer sidebar;
  - no "Are you a nutritionist?" banner on the practitioner's own page (`public_nutritionist_live/show.ex:334`);
  - `hero-map-pin` instead of 📍 (`show.ex:211`);
  - the phone number as plain text with a `tel:` link.
- [x] 9. Research. *(The ~190-condition catalog is compact rows in two columns (the page went from >16,000px to ~6,000px); research H1s in the display face; a fact's verified / contradicted / unverified state is icon + word on the ok / crit / dim tokens (`ResearchFormatting.verification_label/1`), not basil / paprika; My notes kind badge neutral with an icon.)*
- [x] 10. Profile editor: sticky save bar showing unsaved changes, Draft/Public toggle in the header, handle prefix from the canonical host (not `localhost/@`), optional fields collapsed into "Add…" rows. *(Sticky bar: "Unsaved changes" / "All changes saved" + Save; the header (inside the form) carries the Draft / Public switch with icon and word; the handle link is `SeoUrls.base_url()/@handle`; Education, Scientific contributions, Professional achievements and Website are "+ Add …" rows while empty — opening one is remembered server-side, and the input stays in the form either way.)*
- [x] 11. The rest: articles, onboarding questions (one dense table instead of 25 cards), invitations, payments, analytics. *(Questionnaire: one `<.data_table>` — order, question, answer type, required, shown (icons), edit/delete — shared by the admin and nutritionist editors. Invitation and article states are `<.status_badge>`s with icon + translated word (invitations printed the raw English status); analytics range/dimension selection and the payments kind badges neutral; "Accepting payments" on the ok token; refunded/released amounts no longer orange. Hiding revenue panels while payments are off stays in Phase 4.)*

---

## Phase 4 — Later

- [ ] Structured lab results (HbA1c, glucose, lipids) and medications, with trends.
- [x] Greek PDF export of a meal plan; exchange lists. *(2026-12-06: `/nutritionist/clients/:id/plan/print?week=&lang=el|en` — "Print plan" on the Plan panel; exchange lists: standard groups, per-client daily exchanges on the Planning tab, printed with the plan; portions computed from USDA nutrients — see `exchange_lists.md`.)*
- [ ] Invoices and receipts for Greek myDATA; packages; cancellation policy; no-show tracking.
- [ ] Credential verification badge (admin checks `registration_number`); reviews from clients who completed an appointment.
- [ ] A messages inbox across all clients (`/nutritionist/messages`), with attachments (lab PDFs).
      *(Documents on the client file — lab results, referrals — shipped as outside review
      D-1; attachments in messages are still open.)*
- [ ] Client reminders by SMS or Viber.
- [x] Drag-to-reschedule in the calendar; instant booking for returning clients. *(2026-12-06 — drag in day/week views with a confirm dialog; per-practice "Returning clients book instantly" setting, free bookings only. See `appointments_booking.md`.)*
- [ ] Practice analytics: profile views, booking-widget opens, requests, acceptance rate, response time. Hide revenue panels while payments are off (`analytics_live.html.heex`).
- [ ] Body-composition (InBody) import; consent records, GDPR export, an audit trail of who viewed or edited a file.
- [ ] Encrypt the Google OAuth tokens (`appointments_booking.md` → Token storage).
- [ ] *(2026-12-08 review)* Plan-PDF extras: general instructions, signature, next appointment.
- [ ] *(2026-12-08 review)* Low-FODMAP and low-GI dietary phases for the planner.
- [ ] *(2026-12-08 review)* ~~Greek dishes in the food database~~ (promoted to **6-B**); import clients from Athlisis.

## Phase 5 — Review round 2 (2026-12-08)

> **Where this came from.** A second review of the whole workspace on 2026-12-08: a
> practising-dietitian persona used the local app in the browser, and a product designer
> reviewed it at phone and desktop widths. **Verdict:** still "won't pay yet" — the blockers
> are now clinical trust (absurd inputs accepted, allergies not reliably enforced, a draft
> far below target can be approved) and Greek gaps, not looks. Full reports were kept out of
> the repo; the findings are folded in below.
>
> Groups are in the order to build them. Each group is one branch from `origin/master`
> (`nutritionist-p5-<letter>`). Items already listed elsewhere are not repeated: research
> quality stays under **P1-10**, draft swap-a-meal under **P1-09**, labs / myDATA / Viber /
> inbox / credential badge under **Phase 4**.

### 5-A · Clinical safety — S–M · ◐ `3314665de` (branch `nutritionist-p5-a`)
Numbers the nutritionist and the AI planner act on must never be absurd or contradict each other.
- [x] **Height in cm.** Typing 165 into "Height (m)" gave BMI 0, BMR 103,619 kcal and a plan range of ~114k–128k kcal. The intake field is now "Height (cm)" and shows cm; the changeset takes cm or m (> 3 ⇒ cm), refuses heights outside 0.5–2.5 m and weights outside 2–400 kg, and `Anthropometrics.bmi/2`·`bmr_kcal/4` return nil for out-of-range inputs.
- [x] **One calorie target.** The daily-exchanges panel showed the bare TDEE (ignoring a weight-loss goal); it now shows the `CalorieBand` plan range and flags totals outside it. (The client calendar already coloured against the band's aim.)
- [x] **Approve gate on drafts.** `PlanDrafts.check/3` + `issues/1`: each remaining day as it will be once approved (fill-gaps drafts count the meals already there) vs. the band, plus missing breakfast/lunch/dinner. Failing days are listed, Approve becomes "Approve anyway" with a confirm, and the server refuses a plain approve. The AI summary's own kcal claim is not parsed — the panel says it is unchecked.
- [x] **A failed draft stays visible.** `NutritionistAgentWorker.last_failure/2` reads the last failed run (last hour, no draft stored since) on mount — client file Planning tab and client calendar — since the one-off `{:error, _}` broadcast is lost on a closed/reconnecting page.
- [x] **Appointment end after start.** "Until" follows "From" (keeps the length); `Appointment.changeset/2` refuses `ends_at <= scheduled_at` and shifts `ends_at` when only `scheduled_at` changes.
- [ ] Offer a service/length choice when the nutritionist creates a session. *(not built)*
- [x] **Own appointments are accepted.** `Professionals.create_professional_appointment/1`: status `accepted`, pushed to Google Calendar; a platform client gets the accepted email + `.ics`.

### 5-B · Allergies the nutritionist records, enforced — M · ◐ 34333ebc8 (branch nutritionist-p5-b)
- [x] Structured allergens/intolerances on the **client file** (the EU-14 list from `Food.Allergens`, plus free-text "other"), editable by the nutritionist **before the client has an account**.
- [x] Hard rule in `NutritionistMealPlanAgent`: structured allergens exclude recipes the same way the client's own `user_profiles.allergens` do. Today intake allergy text is split on commas (`client_meal_context.ex:289`), so "Peanut allergy (anaphylaxis, carries EpiPen)" yields terms that never match — and Aoife's draft contains a peanut salad.
- [x] Free-text allergy entries that can't be matched are shown as "not checked automatically" on the draft review.
- [x] Food & safety card: show the nutritionist's own recorded allergies and limits even without consent; for the client's self-reported data, add a "Request consent" action (notification + email) instead of a dead consent wall. A client without a login gets the nutritionist's own fields only.
- [x] Print allergies on the plan PDF.
- [x] **Decided (owner, 2026-12-08): yes.** ~~Decision needed:~~ may the nutritionist's own recorded allergies feed the AI draft without the client's health-data consent? (The nutritionist is the controller of their own record; the consent gate today covers the client's self-reported data.)
- Done as: `professional_clients.allergens/intolerances/allergy_notes` + `Professionals.ClientAllergies` (ticked codes ∪ codes named in the file note and the intake's free text, bracket-aware split → "Peanut allergy (anaphylaxis, carries EpiPen)" = peanuts). New `allergen_terms` guard also checks **every ingredient name** of a recipe, for the client's own allergens too. `PlanDrafts.allergen_hits/2` flags drafted dishes and gates Approve like 5-A. "Request consent" = `consent_requested` notification + email. A file always has a platform account (never headless), so "before the client has an account" means before they have filled in anything.

- Review fixes (2026-12-09, independent review): tree nuts now include mixed/Brazil/pine nuts, pesto and Nutella; Greek "φιστίκια"/"φυστίκια" count as peanuts and tree nuts; a severity word no longer hides an unknown food ("Kiwi (severe)" is reported and its word "kiwi" screened by name in titles, ingredients and the draft check); entries split on and/και/slash so a known allergen doesn't hide the next food; "Approve anyway" carries a fingerprint of what the page showed and is refused when the checks have changed (and saving allergies refreshes the draft panel); consent requests at most once a day; a visit's measurements get plausible ranges (5-A). The client calendar now flags meals with the client's allergies however they got there (by hand, copies, adapted recipes, swaps after approving) — a list above the calendar and a warning on save (`Professionals.CalendarAllergens`). Still open: allergens inside a compound food (hummus, pesto as one USDA item) and severity on the printout.

### 5-C · Greek throughout — M · ◐ ac9a68d1a (branch nutritionist-p5-c)
P2-01 covered the workspace; these newer surfaces regressed.
- [x] Plan PDF (`/clients/:id/plan/print?lang=el`) renders fully in the `lang` param's language, independent of the workspace locale (headings, labels, meal names).
- [◐] Food names on the plan PDF and in the meal dialog use the ingredient/recipe translation for the locale ("Yogurt, Greek, plain, lowfat" → Greek).
- [x] Ingredient search matches Greek input: "φέτα" returns nothing while "feta" finds an item named "φέτα" (`MehungryWeb.IngredientSearchFns`).
- [x] Condition names in Greek (conditions picker, research list, client chips).
- [x] Questionnaire prompts in Greek (EL prompts of the seeded `client_default` template).
- [◐] Public profile `<title>` on `/el/nutritionists/:slug`; better Greek for "Pending claim" (once 5-D renames it).
- Done as (details in `docs/implementation/localization.md` → *Greek throughout*):
  - PDF: already rendered in `?lang`; the only English left was untranslated food names (next item). Allergy list joined with `·` (`;` is the Greek question mark).
  - Food names: the code already used the translation; the gap is data — dev has a Greek name for 1,156 of 13,435 ingredients. Printing a plan in Greek or opening a client's calendar week in Greek now queues AI drafts for that week's foods/recipes with no Greek name (`History.request_week_translations/3`). Recipe drafts show at once; **ingredient names stay English until an admin verifies them** at `/professional/translations` (existing gate) — open question for the owner whether the nutritionist workspace may show unverified drafts.
  - Search: core search already handled Greek; the meal-blueprint picker used the English-only search — now uses `IngredientSearchFns`.
  - Conditions: `MehungryWeb.ConditionNames` on every workspace surface + Greek-name condition search. Needs the Greek names generated in the translation hub ("AI-translate all missing", resource `conditions`; dev has none).
  - Questionnaire: migration `20261208130000` heals blank/English `prompt_el` (incl. "Age").
  - `<title>` translated; "Pending claim" waits for 5-D's renaming.

### 5-D · Client identity and connection — M · ◐ e6ce5197e (branch nutritionist-p5-d)
The nutritionist can't tell whether a client sees what they send.
- [x] Use the full name the nutritionist entered everywhere (roster, header, calendar, dashboard), not the username `maria.k.test`.
- [x] Never show the placeholder `@clients.m3hungry.invalid` address, and never say "client emailed" when there is no real address.
- [x] Replace claim / invitation / connection wording with one status: **Connected** / **Not connected yet — can't see plans or messages**, with the one next action (send link / resend).
- [x] One "Add client" entry point (sheet with: create, invite by email, import CSV) instead of three buttons plus a separate Invitations page.
- [x] "Get claim link" returns the existing valid link instead of invalidating it each time.
- Done as: `MehungryWeb.ClientNames` + `Professionals.client_full_names/1` everywhere a client is named; header status Connected / Not connected yet + "Get their link"; "Add client" menu (create / invite by email / import), Invitations off the sidebar (still the invite page, with a breadcrumb back); a pending-invitations line on My Clients; earlier claim links stay valid (tokens are stored hashed, so the old link can't be shown again — instead it's no longer revoked; review fix: "Cancel earlier links" under the link, removing the client cancels them, and appointment emails to a placeholder address are skipped). Not done: the invitations page itself is still a separate page (reached only from the menu).

### 5-E · Today dashboard on a phone — S–M · ✅ (25348c53c)
- [x] Session rows show the client's name (or the booker's name, never the raw email) and the session title from the client, not "Consultation with <nutritionist>"; add the row actions (Open file · Log visit · Join call). *(Rows instead of a table, so they read on a phone. `MehungryWeb.SessionTitle.for_professional/1`: a title the nutritionist wrote wins; the booking default (EN or EL) gives way to the service booked, else "Consultation" — also in the calendar, the client file's appointment list and its visit form. "Log visit" is offered for today's sessions with actual clients and opens `/nutritionist/clients/:id?tab=record&log_visit=<appointment id>`: the visit form linked to that meeting, or the note already logged for it; another nutritionist's appointment id does nothing. "Join call" when the appointment has a meeting link.)*
- [x] The "Set up your practice" card collapses to one line once dismissed or ≥ 5 of 6 done. *(A `<details>` that opens on a tap; the folded line shows the next step's link. "Hide for now" stores `professional_profiles.setup_hidden_at` (migration `20261209090000`), so it stays folded on every device.)*
- [x] Show tomorrow's sessions under today's. *(Already the case since P1-07 — "Today" then "Tomorrow".)*
- [x] Analytics "active clients" uses the same definition as the dashboard (dashboard 4, analytics 0). *(Both already used `count_clients/1`; Analytics showed its 0 placeholder until the page connected. It is now counted on the first render.)*
- Note: the sidebar entry is still called "Dashboard" while the page is "Today"; that is left for the navigation rework (5-K).

### 5-F · Pickers and the questionnaire — S–M · ✅ (db618896f)
- [x] Conditions picker: searchable combobox, de-duplicated ("Diabetes Mellitus" ×2), food-poisoning / non-clinical entries excluded; common conditions (T2D, PCOS, IBS, hypertension, dyslipidaemia, obesity) first. Same for the research condition list. *(`Health.ClinicalConditions`: `for_picker/2` drops "Foodborne Illness" and dietary patterns, de-duplicates by the shown name (accents/case ignored, the coded entry kept), puts 19 common conditions first by their English name (`Condition.base_name`, a virtual field `localize_conditions/2` now fills); `search/3` matches either language, the English name, synonyms or the ICD-10 code. The client file's picker is a search box showing the common ones until you type; the research list uses the same rules.)*
- [x] Questionnaire: a per-question **audience** (client / clinician-only) so items like "Observations" are never shown to the client; typed answers (Age → number, yes/no → choice). *(`onboarding_questions.audience` (migration `20261209120000`); "Only for me" in the editor; clinician-only questions are filled in on the client file under "Your assessment"; every client path reads `Onboarding.list_client_questions/1`. Template: Observations / Notes / Expectations assessment / Reason justification are clinician-only; Age is a number; Smoking and Alcohol are choices — applied to existing copies only while still the template's wording; an earlier text answer is kept when a choice is saved.)*

### 5-G · Exchange lists a dietitian trusts — M · ✅ (058c688a5)
- [x] Fix portion anchors: cheese portions by protein/fat (feta 30 g, not 50 g); raw leafy vegetables by volume (1 cup raw), not carbs (today "4 cups" spinach); review the fat group (olives). *(Conventions in `Exchanges.standard_portion/2`: cheese as a meat exchange 30 g; spinach 30 g, rocket/kale 20 g, lettuce 50 g = 1 cup raw. Fat group reviewed: walnuts "2 halves" was half an exchange → "4 halves"; olives (8 Kalamata ≈ 45 g), almonds, avocado, tahini, butter checked and kept. Migration `20261209140000` fixes the existing rows.)*
- [x] De-duplicate ingredients that appear twice with different values (two "feta"). *(A food whose name repeats one above it in its group is listed once to nutritionists and on printouts, and flagged on the admin page to remove.)*
- [x] Let the practice edit an item's portion (override per practice), with "reset to standard". *(`exchange_food_overrides`; "Change" / "Reset to standard" on `/nutritionist/exchange-lists`; their printouts use it.)*
- [x] Split the daily exchanges per meal (breakfast / snack / lunch / snack / dinner) on the plan and the printout. *(Groups × meals grid on the client file, the day derived from a split group; `professional_clients.exchange_meals`; the printout gets a column per meal used.)*
- Docs: `exchange_lists.md`.

### 5-H · Consistency and accessibility — S–M · ✅ (1b859ba59, 8bf71e5e5)
- [x] One date format per locale across the workspace (today "07/12/2026", "Dec 05, 2026", "THU, DEC 10" on one screen). *(`MehungryWeb.DateFmt.canonical/1`: every format maps to the one form of its kind, day first in both languages — "5 Dec 2026", "5 Dec", "Sat 5 Dec", "Saturday 5 December 2026", with a time kept where one follows; the ~70 call sites didn't need touching. The calendar's own day numbers lost their leading zero; a cancellation line that bypassed DateFmt now goes through it.)*
- [x] Appointment blocks are buttons (keyboard-openable); drag-to-reschedule gets a touch/keyboard alternative ("Move…" in the appointment dialog). *(Hour-grid blocks are `role="button"` + `tabindex="0"`, Enter opens them — a `<div>`, since Firefox can't drag a `<button>`; agenda rows are real buttons. "Move…" in the dialog takes a day and time and goes through the drag's confirmation, which tells the client.)*
- [x] Meal dialog on phone: full-screen sheet, recipe picker with placeholder + search hint, explain "Cook / Eat portions" and "Unsorted", live kcal preview; the 7-day strip must not cut off Sunday. *(The dialog was already full-screen on a phone. The recipe search box says "Search recipes — e.g. lentil" (`SelectComponent` `placeholder`); a line explains Cook / Eat; choosing Unsorted explains it; "This meal ≈ N kcal" totals the rows live; the day picker is seven equal columns.)*
- [x] Client file on phone: the Planning tab reachable without horizontal scroll; header actions in one overflow menu. *(Tabs are four equal columns (icon over label) on a phone; View Plan / Schedule Appointment / Edit details are one "Actions" menu there. Checked at 390 px: no sideways scroll. Since outside review D-10 there are **five** tabs in that row — Timeline was added — each as wide as its label needs plus a share of the rest, with a smaller label (11 px); checked at 360 and 390 px in English and Greek.)*
- [x] Visit notes shown once; the empty "24-hour recall" heading not printed; the progress-chart caption names only measurements the visit form records. *(The visit's summary preview hides once the visit is open; the printable record prints the recall only when something was recorded; the caption lists `VisitMeasurements.form_labels/0`.)*
- [x] Profile handle field shows the real host, not `localhost/@`. *(From `SeoUrls.base_url/0`, like the link under it.)*

### 5-I · Public profile and directory that convert — M · ✅ (682aff82b)
- [x] Sticky Book button on the profile (phone and desktop); show paid session prices ("pay at the practice" while payments are off), the next free slot, specialty chips and the photo above the fold. *(`Professionals.booking_summary/2` + `MehungryWeb.BookingSummary`: "Book a session · From €50 · pay at the practice · Free intro call · Next free: …" under the name; the booking card is `#booking`, sticky on desktop; a bottom bar with Book on a phone. Photo, chips and the services list were already there.)*
- [x] Directory cards: price from, next free slot, Book button; no 📍 emoji. *(Card footer with price, next free time and Book → `#booking`; map-pin icon, also on the hub's card.)*
- [x] Listing quality: only profiles with a dietitian/nutritionist profession and a complete profile appear under "certified dietitians" (an unverified "Life Coach" with a joke bio is listed today); add PCOS to the topic list. *(The title must say dietitian / nutritionist (EN or EL) and at least one credential must be stated; the editor explains what's missing (`directory_gaps/1`). Note: the owner's own "Life Coach" test profile leaves the directory. PCOS added to the topics.)*
- [x] Public pages follow the same light/dark default as the workspace. *(The nutritionists' public pages open light; the visitor's own choice still wins. The rest of the consumer site stays dark by default — changing that is a separate product decision.)*

### 5-J · One Plan surface per client — L · ✅ (4ea38b15c, d22c1b225, 9ebf4eda1, 44e21b056)
Planning is split: the Planning tab's draft card sits above a panel saying "Nothing planned this week"; the client calendar repeats the draft card with different actions; blueprints, exchanges and the macro adapter live elsewhere.
- [x] One per-client **Plan** view: the week grid shows draft meals inline (marked "draft"), with the approve gate from 5-A; copy last week / apply template / AI draft / exchanges / print in one toolbar; the macro adapter opens from a meal. *(The client calendar is the Plan: its toolbar has Copy last week, Apply template (moved here, `PlanTemplates`), AI draft week, Exchanges and Print; a pending draft's meals show as dashed Draft chips in the grid, with the review card (and its gate) above; the macro adapter already opened from a meal. The Planning tab keeps the week at a glance, Open the plan, a one-line "draft waiting", exchanges and history. Not carried over: the Planning tab's preview of a template's meals before applying it.)*
- [x] One name for it everywhere ("Plan"), replacing "View Plan", "…'s Meal Plan", "Meal plan" and `/calendar`. *(`/nutritionist/clients/:id/plan`; the `/calendar` routes still answer for old links. The printed document keeps "Meal plan" as its heading for the client.)*
- [x] Merge blueprints, "apply template" and starter diet patterns into one **Templates** concept. *(Sidebar and page "Templates" (the page is now translated), starter diet patterns on it, "Apply template" on the Plan picks from them.)*
- [x] A "delivered / seen by client" state on an approved week. *("Sent to … on … · Seen …" / "Not opened yet" on the Plan; `client_seen_at`, migration `20261209160000`, set when the client opens the week on the web or the app.)*
- Docs: `client_records.md`, `docs/implementation/ai/meal_plan.md`.

### 5-K · Navigation — M · after 5-J · ✅ (084dc2c67) · regrouping open (review round 3)
- [x] Sidebar from 15 items to 7: **Today · Schedule · Clients · Messages · Library** (Research + My notes, Templates, Articles) **· Grow** (Public page, Analytics) **· Settings** (Profile, Availability, Services & payments, Questionnaire, Exchange lists, Invitations). Today it overflows at 900 px height. *(`NutritionistNav.entries/0`; Library / Grow / Settings fold out, open on the current page's group. Messages is a new page listing every conversation. "Public page" in Grow is the profile editor, so Settings has no separate "Profile". Payments is now "Services & payments".)*
- [x] Phone: bottom tab bar Today · Schedule · Clients · Messages · More. *(More opens the sidebar; the profile and template editors' sticky save bars sit above it.)*
- [x] Split the 5,700 px profile editor into Profile / Availability / Services (prices move here from Payments). *(Public page `/nutritionist/profile` and Availability `/nutritionist/availability` — one LiveView, two pages; services and prices were already on the Payments page, now "Services & payments". The dashboard's "Set your timezone" step goes to Availability.)*

**Regrouping (review round 3, 2026-12-09).** The designer agreed with Today · Schedule · Clients · Messages and with the phone tab bar ending in More. It disagreed with Library and Grow: Templates is a planning tool, not reading; Articles is how a nutritionist gets found; "Analytics" here is earnings. Settings also mixes weekly tasks (exchange lists, questionnaire) with set-once ones, and folded groups hide what exists.
- [ ] Seven entries: **Today · Schedule** (Availability as a tab of it) **· Clients** (Invitations folded in) **· Messages · Plans & tools** (Templates, Exchange lists, Questionnaire) **· Research** (with My notes) **· Practice** (Public page, Articles, Services & prices, Earnings, Account).
- [ ] Each page's title matches its nav label. Today: Schedule → page "Appointments"; Public page → "My Professional Profile"; Services & payments → "Payments"; Analytics → "Earnings & pipeline"; the client file's "Planning" tab vs the "Plan" page and "Open the plan" button (rename the tab to **Plan**).
- [ ] Invitations has one home (today the breadcrumb says Clients and the sidebar highlights Settings).
- [ ] "Schedule" is untranslated in the Greek phone tab bar.

### Verify on prod (no code)
- [x] Re-run a client AI draft against the real catalogue after 5-A/5-B (P1-09's prod check). *(2026-12-09: the run on the owner's test client (peanut allergy, low-FODMAP, 1,800 kcal) stopped with `:max_tokens_reached` — the week no longer fits 4,096 output tokens. Fix 8d32a63c8 (12,000) deployed v187; **re-run passed**: a full week (35 meals), no peanut anywhere, allergen check clean. **But the low-FODMAP phase was not followed**: apples, pears, cashews, lentil soup ×3, black-bean burrito, wheat pita and tortilla pizza, and the summary calls the legumes "well-tolerated" — the 45-recipe catalogue has no low-FODMAP mains (P2-05), and the phase rules let high-FODMAP fruit, nuts and legumes through. Test settings removed again.)* *(Correction, same day: that run read the wrong file — prod has **two files for the owner's test client** (ids 1 and 2) and the planner reads the newest, which had no phase or allergy. Re-run on the right file with no brief: **no high-FODMAP ingredient, no peanut**; fruit orange/grapes/tangerine/banana, low-FODMAP nuts. Left: wheat isn't capped (3 pizzas + 2 pitas), dinners repeat (omelette ×4). List gaps filled on branch `low-fodmap-rules`; duplicate files are 6-N.)*
- [x] Research coverage for T2D, PCOS, IBS, hypertension (P1-10). *(2026-12-09: Hypertension, PCOS and Dyslipidemia had 0 studies; mined through the owner's miner from the dev machine and loaded with the same wipe-and-insert as "Mine facts" (no `condition_fact_mining_runs` row): Hypertension 97 studies / 1,426 facts, PCOS 88 / 1,125, Dyslipidemia 93 / 1,179 — level with T2D 98 and IBS 90. The miner at `nikolishome.duckdns.org:8001` is unreachable from Fly (inbound ports on the home IP blocked), so the admin "Mine facts" button fails until the router forwards it.)*
- [x] Exchange-list starter foods loaded in prod 2026-12-09: 44 of 45 (Kalamata olives not found in the catalogue).
- [x] Greek condition names: 193 of 193 translated in prod.

---

## Phase 6 — Review round 3 (2026-12-09)

> **Where this came from.** A third review on 2026-12-09, against the build with 5-A..5-K:
> a practising-dietitian persona (Athens, T2D / PCOS / IBS caseload) used the local app in the
> browser, mostly in Greek and partly at phone width, and a product designer captured every
> screen at 1440 px and 390 px, logged in and out. **Verdict:** "not yet, but close". Clinical
> safety now holds (approve gate, recorded allergies enforced, implausible measurements
> refused, exchanges per meal, Greek printout); 5-G and 5-I read as done. What stops payment
> now is the **food the plans are built from** (not Greek, not searchable in Greek), a
> **handout that contradicts its own allergy box**, and **planning that still shows the same
> week two ways**. Full reports were kept out of the repo; the findings are folded in below.
>
> Groups are in the order to build them, one branch each from `origin/master`
> (`nutritionist-p6-<letter>`). Already listed elsewhere and not repeated: research quality
> and coverage (**P1-10**), swap-a-meal (**P1-09**), labs + medications, myDATA invoices,
> message attachments, Viber reminders (**Phase 4**), the nav regrouping (**5-K**).

### 6-A · Allergies agree everywhere — M · ✅ (40e060e70)
The draft check and the calendar enforce allergies; the printout and the inferred list don't.
- [x] **Filter printed exchange lists by the client's allergies.** On `/nutritionist/clients/80/plan/print` the allergy box says "Αράπικα φιστίκια · Ξηροί καρποί · Λακτόζη" while the fat list offers Αμύγδαλα / Καρύδια and the milk list Γάλα 1%/2%. Drop (or mark ⚠) every exchange item matching the client's allergens, on screen and in print.
- [x] **Peanuts are not tree nuts.** "αράπικα φιστίκια" also matches tree nuts, because the token `φιστίκ` is in both lists in `Food.Allergens` (peanuts and tree nuts). "Αράπικα" means peanuts only; keep the double match only for bare "φιστίκια".
- [x] **Inferred allergies are suggestions, not facts.** An allergen derived from free text is shown as "Suggested — confirm" on the file and is never printed until the nutritionist ticks it.
- [x] **Free-text allergy parsing:** split on full stops too ("έχει EpiPen. Ακτινίδιο (σοβαρή)" is one screened term today), and map Greek food words to catalogue names (ακτινίδιο → kiwi) before the by-name check, since the catalogue names are English.
- [x] Mark the allergen meal's own cell in the Plan grid (today only the banner above), and mark allergen recipes in the meal-dialog picker before one is chosen.
- [x] **One allergy record.** Allergies live in three places: the file's structured card, free-text questionnaire answers and the client's own food preferences. The card is the one record, questionnaire/preference answers feed it as suggestions, and each entry shows its source.
- [x] **Compound foods** (open from 5-B): a food logged as one item hides its allergens. Add the common ones to `Food.Allergens` terms, each with a test: hummus → sesame; pesto → tree nuts, milk; baklava → tree nuts, gluten; tzatziki → milk; Worcestershire → fish; soy sauce → soy, gluten; satay → peanuts; nougat → tree nuts; granola / muesli → tree nuts, gluten; beer → gluten; spanakopita / tiropita → gluten, milk, eggs.
- [x] **Severity on the printout** (open from 5-B): print the allergy note in the nutritionist's own words next to the allergen ("Peanuts — anaphylaxis, carries an EpiPen").
- *Done 2026-12-09 (branch `nutritionist-p6-a`, migration `20261209180000`). Pending suggestions stay enforced (only dismissing stops it); the client's own answers can't be dismissed. Exchange items are left out (with a note listing them), not marked ⚠. The Greek → English lookup is by ingredient translation stems — best effort, by name.*

### 6-B · Greek food in plans — L · ◐ built, recipes not generated yet (branch `nutritionist-p6-b`)
The persona's #1 reason not to pay; promotes Phase 4's "Greek dishes in the food database".
- [x] **Greek recipe search in the meal dialog.** "φακές" (the placeholder's own example) and "κοτόπουλο" return an unfiltered list (Anytime Pizza, Apple Banana Salad, Apple Cake); "chicken" finds 2 recipes, "lentil" none. Search recipe titles in both languages (Greek translation + English), and show "no matches" instead of the unfiltered list.
- [◐] **A Greek everyday-dish catalogue** the planner and the meal dialog draw from (φακές, φασολάδα, γεμιστά, ψάρι πλακί, χόρτα…, with the meal roles set), so an AI draft doesn't offer Ambrosia and Anytime Pizza to a UC client in a low-residue phase. ~~Source and licence to decide~~ **Decided (owner, 2026-12-09): AI-written from a reference recipe on argiro.gr / gastronomos.gr / akispetretzikis.com, reviewed before publishing; no dish without a reference. Plus 20–30 low-FODMAP dishes and 5 with sweet potato.**
- [x] Fuller exchange lists: whole-grain bread, γραβιέρα, κεφίρ, legumes as a protein exchange.
- *Built 2026-12-09:*
  - The search box dropped every non-Latin letter, so a Greek query was empty and listed the first recipes. It now keeps any script, ignores accents and final sigma, and matches the recipe's title in both languages; the picker shows the title in the workspace language.
  - 77 dishes (47 everyday, 25 low-FODMAP, 5 sweet potato), each with a reference page that carries a structured ingredient list, are on `/professional/reference-dishes`. Each recipe keeps the reference's ingredients and amounts (matched to our food database, so nutrition is computed), with the method reworded and a "Source" link. Low-FODMAP versions use the usual swaps and are checked against the low-FODMAP phase. Each recipe stays private until approved.
  - akispetretzikis.com blocks automated reading, so the references are from the other two sites.
  - See `docs/implementation/food/reference_dishes.md`.
  - **Still to do in production:**
    - generate the recipes;
    - review and approve them;
    - run "Load starter list" again for the new exchange foods.

### 6-C · One Plan story — M · ✅ (aed5d91e2)
5-J put the draft in the grid on desktop; the client file and phone still disagree.
- [x] The client file's Planning tab counts draft meals: no "Nothing planned for this week yet" under a banner saying a draft for that week is waiting; one "Review draft" button.
- [x] On a phone the Plan's day view shows draft meals (today "No meals" while the desktop grid shows them).
- [x] The Plan page shows the draft once: drop the separate day list when the grid shows it, or collapse it.
- [x] Draft review: label past days (a 279 kcal Tuesday that has passed isn't flagged while later days are) and flag all days by the same rule; fill the grid's Totals row (shows "—" for every day).
- [x] On a phone, the five Plan tool buttons go into one menu so content comes first.
- [x] "Save this week as a template"; "Copy last week" says how many meals it will copy.
- [x] "Apply template" previews the template's seven days and "replaces N meals" before Apply (the Planning tab had this before 5-J).
- [x] Remove the client file's fill-the-week handlers left unreachable by 5-J (`copy_week*`, `preview_assign`, `assign_plan`, `ai_assist*`, `plan_method`, `assign_plan_panel`, `ai_assist_panel`) and their assigns.
- *Done 2026-12-10. Past days are labelled rather than flagged: approval skips them, so checking them would flag days nothing will be added to. The draft's day list is folded (not dropped) because removing / adapting a meal happens there. "Copy last week" now always confirms with the count (a copy onto an empty week used to run at once).*

### 6-D · 5-D slips — S · ✅ (068ba7ac0)
- [x] The edit-details form shows `managed-…@clients.m3hungry.invalid`.
- [x] The Move… confirmation names "maria.k.test" instead of the client's full name.
- [x] The Move toast says "Ο πελάτης ενημερώθηκε" for a client with no real address.
- [x] Messages still says "Get claim link" / "Σύνδεσμος διεκδίκησης" (pre-5-D wording).
- [x] Session titles repeat the name ("Aoife Byrne / Aoife Byrne — follow-up").
- *Done 2026-12-10: the edit form shows a stand-in address as empty and the file never stores one (`ProfessionalClient.changeset`; prod had none); the appointment calendar names clients with the nutritionist's full names everywhere (`client_display/2`, `appt_party_label/2`); "Moved. The client has been told…" only with a real address; Messages / Add client / invitation-error texts use 5-D's "Get their link"; `SessionTitle.for_professional/2` drops a leading copy of the name shown beside it (Today and the calendar).*

### 6-E · Scheduling guards — M · ✅ (ad5de1b8a)
- [x] Warn when a new or moved session overlaps another (the same client was booked twice for overlapping times on 16 Dec).
- [x] Warn when time off covers a confirmed appointment, and list the sessions to move.
- [x] Service / length choice when the nutritionist creates a session (moved here from 5-A's open item).
- [x] Repeating follow-ups ("every 2 weeks, 4 times").
- *Done 2026-12-10. Overlaps are warnings (Save anyway), not refusals — a nutritionist may book a call over a lunch slot on purpose. A repeating series sends one confirmation email per session.*

### 6-C / 6-E / 6-H · Browser check (2026-12-09, branch `nutritionist-browser-check`)
Checked on screen (Greek, phone width and desktop) after v192; tests had not caught these.
- New-session dialog: changing the time, service or repeat re-rendered the dialog and **cleared the chosen client, title, notes and repeat**. All are now kept on every change.
- "+ New" on a day opened from a link (`?date=`) booked **today**, not the day on screen.
- "Save anyway" on a session starting at the same minute as another failed silently (the booking guard allows one active session per start time). It now says so.
- A series that couldn't save every date names the dates not saved.
- "Times" shows only once a repeat is chosen; the repeat box no longer cuts off "Doesn't repeat".
- "Copy last week" with nothing to copy still offered "Replace the whole week", which would have emptied the week. It now offers only Cancel. The range shows weekdays ("Wed 2 – Sun 6 Dec") since past days are skipped.
- On a phone the plan tools sit in an even two-column grid.
- The template preview lists dishes with the client's allergies before applying. A template saved from a week shows its name once.
- The visit card shows blood pressure beside the weight, and every measurement when opened.
- Visit-form check messages (blood pressure, cm, muscle mass) are now in Greek.

### 6-F · Payments taken at the practice — M · ✅ (branch `nutritionist-p6-f`)
Earnings counts only Stripe, so with payments off it always shows €0.
- [x] Record a payment per session (amount, method: cash / card / transfer, paid / unpaid), defaulting to the service price.
- [x] Earnings includes recorded payments with a monthly total; unpaid sessions listed.
- [x] One currency format per locale ("€50.00" next to "50,00 €").
- *Done 2026-12-10:*
  - Payments are recorded on the session (`practice_*` columns, migration
    `20261210150000`), from the session dialog or from Earnings' "Unpaid sessions" list.
  - Every Earnings figure reads Stripe and practice payments through one combined
    query, so the €0 is gone.
  - Three places that built "€50.00" by hand now use `NumFmt.euros`: the
    nutritionist fee on the client hub, the "my nutritionist" page, and the
    booking form's service prices. The mobile API's price text is unchanged, since
    the app reads it.

### 6-G · Public pages that don't block — S–M · ✅ (4e027bf61)
- [x] Replace the full-screen "Choose your language" popup that logged-out visitors get on `/nutritionists` and profile pages with a banner that doesn't block the page (a visitor from Google sees a wall first).
- [x] One label for the booking button on the profile (three different ones today).
- [x] On a phone the sticky Book bar is hidden behind the cookie banner — stack them.
- [x] Greek city names in the Greek directory ("Rethymno" → "Ρέθυμνο").
- *Done 2026-12-10: language strip above the header on directory/profile/article pages; "Book a session" everywhere; Book bar above the cookie banner; `MehungryWeb.CityNames` for city display. Found on the way: the cookie banner never showed on unprefixed `/nutritionists` pages (the workspace check matched them) — fixed.*

### 6-H · Client file layout and visit form — M · ✅ (e4fcacb95)
- [x] Visits move to the Record tab (today "Client Record — Visits" sits on Overview, while Record holds conditions, questionnaire and assessment); Overview becomes the summary plus the latest visit.
- [x] Blood pressure (systolic / diastolic) on the visit form, in the progress trend. *(Labs and medications stay in Phase 4.)*

### 6-I · Research list — S · ✅ (47fe05520)
- [x] Conditions with studies first; fold the ~190 with "0 studies" behind "Show all". *(Coverage itself is P1-10.)*

### 6-J · Phone polish — S · ✅ (0ddc7ab2c)
- [x] Padding under the bottom tab bar (it covers the last card on Today).
- [x] Progress chart axis text is ~5 px at 390 px — scale it.
- [x] The Plan's 7-day strip still cuts off Sunday (5-H item not met there).

### 6-L · Test runs that don't collide — S–M · ✅ (branch `nutritionist-p6-f`)
*(The boxes below were ticked when the item was written; the work was done 2026-12-10.)*
- [x] Each checkout gets its own test database and endpoint port (`config/test.exs` reads a suffix, e.g. from the worktree name), so two sessions testing at once stop starving each other (60–230 "connection not available" failures per full run).
- [x] Zero the network-retry backoff in tests that hold a sandbox connection for 3–6 s (`IngredientReconciliationWorkerTest`, `LiteratureCrawlWorkerTest`, `PubTatorAnnotationWorkerTest`, `FdcHttpTest`, `EnrichmentTest`). Docs: `docs/implementation/infrastructure/operations.md`.

### 6-M · A listed practice (not code)
- [x] Production has no public profile, so `/nutritionists` shows only the waitlist. Publish a real or demo practice end to end (profile → credential → availability → services → publish) and confirm it lists with price, next free time and Book — the Google Ads test needs somewhere to land.

### 6-N · One file per client — S · ✅ (0cbe29dd1)
- [x] **Duplicate client files** for one nutritionist + client: prod practice 2 / user 1 has files 1 and 2, created 6 minutes apart on 2026-10-25. Everything (planner, client file, print) reads the newest, so whatever is set on the older one is silently ignored. Merge duplicates (intakes, visits, conditions, notes onto one) and add a unique index on `(professional_id, user_id)`. *(Done 2026-12-10, migration `20261210090000`: merged into the newest file, unique index added. Cause: the CSV importer always inserted a new file — it now adds to the existing one.)*
- [x] **Low-FODMAP wheat:** only limited in the prompt; a prod draft had 3 pizzas + 2 pitas in a week. *(Owner chose: drop big wheat dishes by title — pizza, pita, pasta, lasagne, pastitsio, couscous, bulgur, orzo… — unless the title says gluten-free. Branch `low-fodmap-wheat`.)*
- *Done 2026-12-10: the tab-bar padding was already right after 5-K (measured: last card ends 40 px above the bar); it now adds the iPhone safe area. Chart axis text 6 → 10 px at 390 px, no label clipped (`mh-axis-chart`). Day strip: a 7-column grid — Sunday measured at 389 px against a 362 px strip before, fits at 44 px wide now (Plan editor and calendar reader).*

### 6-K · Greek leftovers — S · ✅ (4ef646fd4)
- [x] Condition names still English in places, the AI draft summary is English, and food names on the printout (5-C's open data gap — needs the translation hub runs on prod).
- *Done 2026-12-10. Condition names: production has all 193 Greek names; the review ran on the **local dev database, which has none** (0 of 199) — so most "English" names were data. Code gaps fixed: the template editor's condition list, the template card's condition chip, the legacy paper reader. The AI draft summary is written in the workspace language (rationale by the model, the fixed lines in Greek). Printout food names: no code — `History.request_week_translations/3` (5-C) translates a week's missing names when it is printed; they appear on the next print.*
- *Follow-up: the template editor's own labels ("Condition (disease)", "None", …) are not translated at all.*

## Phase 7 — Review round 4 (2026-12-09)

> **Where this came from.** A fourth review on 2026-12-09 against master `6f5be4c60`
> (6-A..6-N, 6-B built but its recipes not generated): a practising-dietitian persona
> (Athens, T2D / PCOS / IBS / UC caseload) worked through a full week in the browser, mostly
> in Greek and partly at 390 px, and a product designer reviewed every workspace and public
> screen at 1440 px and 390 px, EN and EL, light and dark. **Verdict:** "not yet", closer
> than round 3. Allergy enforcement, the honest AI review, the visit form (BP, hips, WHR),
> the scheduling guards, the roster and the clinical printout now hold. What stops payment:
> **the calendar crashes on a 15-minute session**, **plans are still not Greek enough to
> hand over**, and **payments taken at the practice can't be recorded** (6-F). Full reports
> were kept out of the repo; the findings are folded in below.
>
> **Data caveat.** The local database had 28 recipes (11 public), research for 3
> conditions, no Greek condition names and none of 6-B's 77 reference dishes, so items marked
> *(verify on prod)* may be data, not code.
>
> Groups are in the order to build them, one branch each from `origin/master`
> (`nutritionist-p7-<letter>`). Already listed elsewhere and not repeated: payments taken at
> the practice (**6-F**, now the top non-bug item), research relevance and coverage
> (**P1-10**), labs + medications, myDATA receipts, Viber sharing (**Phase 4**), VegaLite →
> server SVG and Alpine removal (**Front-end debt**).

### 7-A · Calendar crash on short sessions — S · blocker · ✅
- [x] `/nutritionist/appointments` crashes for any session shorter than ~25 min, including the seeded "Free 15-minute intro". `appointment_calendar.ex:1407` — `max((bottom - top) / 60 * @hour_px, 22)` returns the **integer** 22, and `Float.round(22, 1)` (line 1413) raises `FunctionClauseError`. Saving shows no toast, clicking that day bounces back to today, a full load gives the 500 page. Use `22.0`; check the other `Float.round` at line 1506. Test with a 15-minute session in day and week views.
  *Done:* both minimums are floats now (`22.0` for appointment blocks, `0.0` for availability blocks); regression test in `calendar_views_test.exs` renders a 15-minute session in the day and week views.

### 7-B · Allergies on every surface — S–M · ✅ (branch `nutritionist-p7-b`)
6-A made the check agree; the display still doesn't.
- [x] ⚠ + allergen name on **every** view of a meal: the client file's Planning-tab week glance (Maria's "Apple Banana Salad with Peanuts" is unflagged there, red on the Plan), the AI-draft grid chips (only the card above lists them) and the print preview.
- [x] Allergy chips use the `crit` token and a ⚠, not action orange (3-C rule 2).
- [x] The intake "Αλλεργίες" field and the clinical record printout (`/nutritionist/records/:id`) read from the structured card, with the free text as a note beneath. Today the intake shows English free text "Peanut allergy (anaphylaxis, carries EpiPen)" and the record printout omits lactose and kiwi, while the plan printout has them.
- [x] Explain a deliberate pass: plain strained yogurt for a lactose-intolerant client passes unflagged while milk is dropped from her exchange list — say "low lactose" so it doesn't read as a miss.
- [x] Fold the card's two system notices ("AI drafts always exclude them…", "The client has no login yet…") into one line with ⓘ, below the nutritionist's notes.
- *Done 2026-12-10:* one mark (`MehungryWeb.AllergenMarks.allergen_mark/1`, ⚠ + names in `status-crit`) on the Plan grid's meals and draft chips, the draft's day list, the week glance and the plan printout, from per-item marks (`ClientAllergies.item_mark/2` → `CalendarAllergens.marks_for/4`, `PlanDrafts.item_marks/2`). "Low lactose" is a muted tag (strained yogurt, kefir, hard/brined cheeses) plus a sentence on the Food & safety card; it never blocks approval. Intake + record printout read `AllergenMarks.card_lines/2`, the intake text as "intake note". Tests: `allergies_everywhere_test.exs`, `allergen_marks_test.exs`.

### 7-C · Greek food in plan and print — M–L · ◐ code done, production steps open (branch `nutritionist-p7-c`)
- [x] Food and recipe names in the Plan grid, the allergy banner and the printout in the workspace language (the meal dialog already shows "Σαλάτα Κοτόπουλου"; the grid shows "Chicken Salad", "Yogurt, Greek, plain, lowfat"). *(verify on prod — 6-K's translate-on-print may cover the printout once run)*
- [x] Ingredient search finds nothing for γραβιέρα, κεφίρ, χόρτα (βλίτα, ραδίκια), ψωμί ολικής άλεσης, παξιμάδι κριθαρένιο, αράπικα φιστίκια as a food. "ελαιόλαδο" should lead with extra-virgin; "αυγό" ranks "Παστα σπιτική… με αυγό" above the egg. *(verify on prod)*
- [x] Wrong emoji: "κοτόπουλο κνήμη" 🌾, "κοτόπουλο μπούτι" 🌿.
- [x] Exchange lists in Greek units: grams, κ.σ./κ.γ., pieces — not "1/3 φλιτζάνι (55 g)". Greek dairy in the milk group (στραγγιστό 2%, κεφίρ, γάλα χωρίς λακτόζη; a lactose-intolerant client is left with one item) instead of the US reduced-fat exchange.
- [ ] Production: 6-B's reference dishes generated, approved and public; "Load starter list" re-run (6-B's open steps). The persona's searches for φακές, φασολάδα, γεμιστά, μουσακάς, μπριάμ, πλακί, τζατζίκι, γλυκοπατάτα all returned nothing locally.
- *Done 2026-12-10 (code):* **names** — Plan grid, draft chips, day list, allergy banner, week glance and printout in the workspace language; per the owner, the workspace and printouts show a food's AI-draft Greek name until it is verified (`Food.workspace_ingredient_names/2`; public pages stay verified-only); opening a Greek Plan queues missing names. **Search** — curated everyday Greek words (`Food.GreekKitchenNames`: χόρτα/βλίτα/ραδίκια, γραβιέρα, κεφίρ, παξιμάδι κριθαρένιο, αράπικα φιστίκια, ψωμί ολικής, ελαιόλαδο extra-virgin first, αυγό…), every word in any order at word starts, the food before dishes holding it, English fallback; shared with consumer pickers and `/api/v1`. **Emoji** — the part of the name before the first comma first. **Exchanges** — milk group as household portions (owner: 200 g yogurt / 250 ml milk, real macros in a footnote), strained yogurt + lactose-free milk added (lactose-free passes a lactose intolerance), Greek measures or grams instead of cups; migration `20261210170000`.
- [ ] Production: run "Load starter list" again (adds strained yogurt 2%/0%, lactose-free milk); 6-B's reference dishes are generated and approved (v195) — re-check the persona's recipe searches (φακές, φασολάδα, γεμιστά, μουσακάς, μπριάμ, πλακί, τζατζίκι, γλυκοπατάτα) on production.

### 7-D · AI draft: running, failed, brief — M · ✅ (branch `nutritionist-p7-d`)
- [x] A run that fails is invisible: the PCOS draft was discarded after ~2 min with `:max_iterations_reached` and the Plan, Planning tab and Today showed nothing. Show "drafting…" and "failed" on all three.
- [x] The failure message is English and dumps internal stems ("Foods excluded for this client: peanut, groundnut, satay, αράπικ, αραπικ, φυστικοβουτυρ… (+27 more)"). Write it in the workspace language and make it actionable ("Too few lactose- and peanut-free lunches; add dishes or relax …").
- [x] A free-text brief in the AI-draft dialog ("low GI, 1700 kcal, legumes twice a week, fasting Wed/Fri").
- [x] The dialog says "covers from today on" even when another week is open.
- *Done 2026-12-10:* the client file had kept the failure in an assign it no longer rendered (since 5-J), the Plan showed it only as a passing flash, Today not at all. Now `NutritionistAgentWorker.status/3` / `run_statuses/2` read the job table and `AiDraftStatus` shows drafting / failed on all three (Today: an "AI drafts" entry under "Needs your attention", live). Failures are worded per reason in the workspace language with the client's limits in words; "Try again" reopens the form. The brief is a labelled field with a clinical example; the form says which days it covers. Why the PCOS run hit `max_iterations_reached` (likely a thin catalogue for its limits) is not addressed here.

### 7-E · Draft review on the Plan — M · ✅ (branch `nutritionist-p7-e`)
The screen where the nutritionist signs off food for a patient is the busiest in the product.
- [x] "Approve anyway" / "Reject" render as bare text in the light theme (dark has a border; light border token missing — WCAG 1.4.11). Approve = primary, or danger with a confirm naming the flagged meals; Reject = bordered secondary.
- [x] Drop the per-chip "ΠΡΟΣΧΕΔΙΟ" label (35 repeats + every day total); the dashed border and one legend item say it.
- [x] Flatten the three nested cards (draft → kcal warning → allergens) into one panel with a checklist (⚠ 5 days under the minimum · ⚠ 3 meals contain peanuts), each row expandable.
- [x] Standard page header with an H1 ("Plan — Aoife Byrne"), not the green breadcrumb strip; single-chevron week nav in it (the floating shadowed « » pill is the only one of its kind).
- [x] Toolbar: AI draft week as the primary; Apply template / Copy last week / Save as template under "Week ▾"; Exchanges and Print at the right.
- [x] Grid text ≥ 12 px (day headers 9.6, slot labels 9.9, chip meta 9.8, chip text 11.5 px).
- [x] Cells: one neutral background, today marked in the header (not salmon brand colour), past days dimmed.
- [x] Past days: decide whether a draft covers them at all (the reviewer saw Mon/Tue drafted, 279 kcal, while 6-C labels them). Lean: don't draft past days.
- [x] Don't show the model's calorie claim ("around 1,800 kcal") above day totals of 600–714 kcal; show the computed range.
- *Done 2026-12-10:* all nine. Past days: not shown at all (approval already skipped them). The secondary-button border fix (`border-parchment-dim/70`, ~3.4:1 on white) applies app-wide. The grid component is only used by the Plan, so its week pill and handlers were removed.

### 7-F · Greek and wording — S–M · ✅
- [x] `/upgrade` is entirely English ("Your Pro plan", "Current plan", "Manage subscription"…) — the paywall page.
- [x] The questionnaire's 30 seeded prompts are English in the Greek workspace ("Reason for visit", "GI function"…) — seed EN+EL in `client_default` or translate on snapshot; check existing snapshots.
- [x] Claim page `/claim/:token` English for a Greek client and shows the username ("take over the account maria.k.test").
- [x] "Νέο session" (new-service dialog, `/nutritionist/payments`); seed the free intro in Greek ("Δωρεάν γνωριμία 15′").
- [x] One profession term: "Βρείτε διαιτολόγο" vs "Είστε διατροφολόγος;", and both inside one paragraph on the profile editor. These are different regulated titles in Greece; use the profile's stated title.
- [x] Cancel dialog buttons "Ακύρωση" | "Ακύρωση ραντεβού" → "Πίσω" | "Ακύρωση ραντεβού".
- [x] "Διατροφική φάση: Κανένα" → "Καμία"; "Ο/Η Sarah Murphy θα επιβεβαιώσει" → "Θα λάβετε επιβεβαίωση με email"; "Προτεινόμενα" on a single saved research item.
- [x] English leaks: "Έσοδα & pipeline", "Office:" on the public profile, "Greece" in the country select, "Dublin" in the Greek directory, the theme-toggle `aria-label`, the template editor labels (6-K follow-up).
- [x] Research: a Greek query ("ινοσιτόλη", "ψευδάργυρος") finds nothing while English does — translate the query or say "search in English".
- *Done 2026-12-10. The questionnaire prompts were already Greek in the database (healed on every deploy); the list page showed `prompt_en`. The claim page and its invite email follow the nutritionist's language and name the nutritionist. The free intro's default name is shown localized ("Δωρεάν γνωριμία 15′") rather than re-seeded. Generic Greek copy uses "διαιτολόγος-διατροφολόγος". "Dublin" in the Greek directory is data (Irish test profiles), not a string. Research: Greek queries go through a curated Greek→English term list (no AI; the search runs per keystroke); unknown words get "search with the English term". See `docs/implementation/localization.md` → Greek wording.*
- *Follow-up: the other client emails (shopping-list invite, questionnaire, consent request, connection) still say "Ο/Η %{name}"; the Templates list (`MealBlueprintLive.Index`) is still English — 7-G rebuilds it.*

### 7-G · One name, one frame (finishes 5-K) — M · ✅
- [x] Nav label = H1 = `<title>`: Schedule → "Appointments", Clients → "My Clients", Public page → "My Professional Profile", Analytics → "Earnings & pipeline" / "Αναλυτικά στοιχεία" (three names).
- [x] Client tab "Planning" → "Plan".
- [x] Invitations has one home (nav: Settings; breadcrumb: Clients).
- [x] Regroup the nav: Today · Schedule (+Availability, booking link) · Clients (+Invitations) · Messages · Plans & tools (Templates, Exchange lists, Questionnaire) · Research (+My notes) · Practice (Public page, Articles, Services & prices, Earnings, Payouts, Account); groups expanded on desktop; "Back to app" → "Consumer site" in the account menu.
- [x] One `<.page_header>` (breadcrumb, H1, subtitle, actions) and one left-aligned frame. Today there are four: left 7xl (Today, Clients, client file, Plan…), centred 3xl (Payments, Profile, Availability, Templates), centred 5xl (Research, My notes, Invitations), Analytics with extra top padding.
- [x] Templates (`/nutritionist/blueprints`) still uses the consumer `MealBlueprintLive` skin (buttons wrapping to three lines); empty state gets the two actions.
- [x] Body text renders in `system-ui`; the spec says Inter with a Greek subset — ship it or change the spec.
- *Done 2026-12-10. Names: Schedule, Clients, Public page, Earnings ("Έσοδα"), Questionnaire, My notes, Articles — nav = H1 = title (test walks every page). Nav: Schedule › Availability, Clients › Invitations, Research › My notes, then the *Plans & tools* and *Practice* headings; nothing folds; footer has Account (`/users/settings`) and Consumer site. Payouts and Services stay one page ("Services & payments") — there is no separate payouts page. The "booking link" lives on the Public page, not in the nav. `<.page_header>` gained `breadcrumbs`; Today, Messages, Invitations, Exchange lists, Questionnaire, Research, Payments, Templates and the template editor use it; Schedule, Analytics and the profile editor keep their own header row (controls beside the title) in the same frame. Frames: `max-w-6xl` / `max-w-3xl`, left-aligned everywhere. Templates rebuilt on workspace components and translated. Inter 4 shipped (workspace only). On a window under ~950 px tall the fully expanded sidebar scrolls; its footer stays in place.*

### 7-H · Accessibility — S–M · ✅
- [x] **No focus ring on any link** (sidebar, logo, EN/EL switch, breadcrumb, chips): `:focus-visible` with `outline-style: none`. Buttons use three colours (`#2B5F9E`, `#B8461A`, `#E8622C`). One `--c-focus` ring everywhere; find what overrides `assets/css/app.css:55` for `<a>`. WCAG 2.4.7; 3-A not met.
- [x] Nothing under 12 px (3-A): besides the Plan grid, Analytics axis 10 px, eyebrow labels (ΣΤΟΧΟΣ, BMI, ΑΥΡΙΟ) and phone tab labels 11 px.
- [x] Programmatic labels: booking-link input, invitation email/message/query, Android app link, research `q`, the clients-table messages column header.
- [x] Status legend and appointment badges read twice ("Accepted Accepted") — `aria-hidden` the icon.
- [x] Touch targets ≥ 44 px at 390 px: "+ Add hours" 16 px, research "source" 16 px, note delete 16×24, questionnaire arrows 20×24, Plan week nav 20×20, visit Edit/Delete 20–28 px, Schedule view switch 24 px; whole-chip toggles instead of 16 px checkboxes (profile topics/languages, availability days).
- *Done 2026-12-10. The override was an inline `a:focus { outline: none }` in `head.html.heex` (now mouse-only via `:focus:not(:focus-visible)`); the token ring is `!important` so component `focus:outline-none` / coloured rings can't hide or recolour it. Workspace text ≥ 12 px (incl. tab bar, badges, eyebrows, Analytics axes, SVG charts). Labels: invitation query/email/message, Android link, booking link, research `q`; the clients-table messages header already had an sr-only name. Legend and agenda badge icons are `aria-hidden` (`status_icon decorative`). `.tap-target` (44 px under 768 px) on + Add hours, research "source", note delete, questionnaire arrows, visit Edit/Delete, Schedule view switch; day / topic / language toggles are 44 px chips. The Plan week arrows were already 44 px (7-E). See `docs/implementation/infrastructure/design_system.md`.*

### 7-I · Visit form and clinical numbers — S–M
- [x] Implausible weight (900): the error is drawn over the input on desktop, and "γράψτε το βάρος σε kg" is wrong — say "outside the plausible range (20–350 kg)". The live "▲ 819.1 kg" delta needs warning styling. Errors below the field, left, in `crit`.
- [x] Sticky save on the visit modal (~1,400 px) and the Record "Your assessment" form; modality select truncates ("Με φυσική πα…").
- [x] WHR tile rounds to 0,8 while the visit says 0,85 — the female cut-off; 2 decimals.
- [x] Deltas on progress tiles are "since first record" but unlabelled (fat ▲0,1 after a drop this visit); hips show "– 0 cm" on a first value. Label them, "first measurement" for a first value.
- [x] BP as "128/84 mmHg" everywhere (Greek printout and trend list show two items).
- [x] Record printout: "(1–3 ημέρες/εβδ,)" — the decimal localiser runs over a text cell.
- [x] Progress chart: plain line with markers, a minimum Y span (81.4–82.7 kg axis for a 1 kg change), the healthy band drawn as a band when in range, its label not over the last point, the latest point's colour in the legend; BMR out of the KPI row (to the Energy card).
- [x] Weight colour by the client's goal, not direction (client list: Niamh, iron-deficiency anaemia, ▲0.7 kg in red).

### 7-J · Scheduling slips — S
- [ ] Time-off warning shows "maria.k.test · Δευ 14 Δεκ" (`/nutritionist/availability`) — the 6-D fix missed it.
- [ ] Picking a service in "+ Νέο" doesn't fill the title, so save fails with a tiny overlapping "δεν μπορεί να είναι κενό"; the placeholder "Αρχική συνεδρία" looks like a value.
- [ ] Phone: Schedule defaults to Agenda, the mini-month collapses into the date header, the day grid starts at the first available hour; short date header ("Τετ 9 Δεκ").
- [ ] "Connect Google Calendar" leaves the header after the first visit (into Availability).
- [ ] Availability: "Copy Monday to weekdays"; the "existing clients book instantly" policy at the top.
- [ ] Europe/Athens near the top of the timezone list.

### 7-K · Public path and profile editor — M
- [ ] `/for-nutritionists` and `/welcome` (the Google Ads landing) open with the language modal stacked over the cookie banner. Default from `Accept-Language`, switch in the header (as 6-G did for the directory).
- [ ] Profile editor: flag missing topics / languages / paid service as gaps (`directory_gaps/1`) — the demo practice is public with none, so its card looks unfinished. The 16 px "Public" checkbox becomes a labelled switch with a state line and a confirm on turning off; sticky save bar aligned with the form.
- [ ] Services & payments leads with Services (empty state "Add your first paid session"), then Stripe; "Free 15-minute intro" appears twice there.
- [ ] Directory card holds its height and shows "Free intro call" with no paid price; one booking label ("Κράτηση" vs "Κλείστε ραντεβού").
- [ ] Profile: hero CTA only, the side card becomes a 3-slot preview; "You'll be asked to log in" moves to the last step; booking day strip gets a scroll affordance; summary in the 5-H format ("Fri 11 Dec", not "Friday Dec 11, 09:00 GMT") plus the visitor's local time.
- [ ] Landing is dark while public pages and the workspace are light — decide.

### 7-L · Screen polish — M
- [ ] Today: the attention card sizes to its content ("Nothing waiting" when empty) and sits above Sessions; "Set up your practice · 5 of 6" names the missing step; €0.00 earnings shown as "No paid sessions yet · Set prices".
- [ ] Clients: "Not connected yet" only where it blocks something, as a warn badge; whole phone card as the link.
- [ ] Client file: Overview's upcoming list shows status and modality and doesn't duplicate the next-appointment banner; phone notes row stacked; "Printable record →" once on Record; one primary of Edit / New assessment.
- [ ] Planning tab exchanges grid: computed figures read-only, inputs only where set directly, with a caption; "Save exchanges" primary; explanation behind ⓘ.
- [ ] Meal-dialog deep link `/plan/:date/:slot` keeps the slot on reload (opens "Χωρίς κατηγορία").
- [ ] Messages: unread dot/bold, "Message a client" action. Research: the practice's client conditions first; My notes link a note to its client. Invitations: Invite before "Share the Android app"; helper text muted, not orange.
- [ ] Questionnaire: show only "Hidden" exceptions; compact phone list. Exchange lists: one table (aligned columns), edit on row instead of 51 "Change" links.
- [ ] Analytics: "New vs returning" segmented control wraps.

### 7-M · Review setup (not code) — S
- [ ] A seeded **connected** demo client with a login, so the next round can see the client's hub and calendar (nobody could this round).
- [ ] Reviewers can't share the chrome-devtools browser, and the account-level language switch makes two reviewers override each other — give each its own practice login or run them one after another.
- [ ] Local DB lacks 6-B's dishes and Greek condition names; seed them (or review against a prod snapshot).

## Phase 8 — Review round 5 (2026-12-10)

> **Where this came from.** A fifth review on 2026-12-10 against `938fa36d1` (master plus
> 7-A..7-D, stacked on `nutritionist-p7-d`, not yet merged), served from a separate worktree
> with Oban off. Two reviewers:
> - **A clinical dietitian persona.** Thessaloniki, ~60 clients, half online. Caseload:
>   obesity/pre-diabetes, T2D, **CKD stage 3**, **gestational diabetes**, **children**,
>   food allergies. Worked a full practice week in Greek at 1440 and 390 px, then logged in
>   as the client.
> - **A product designer.** Every workspace and public screen at 1440 and 390 px, light and
>   dark, and the client's side.
>
> For the first time a reviewer saw **the client's side** (`usability.client@example.com`,
> connected during the test).
>
> **Verdict:** "not yet". The workspace is mostly Greek and allergy-safe. What stops payment:
> - **What clients see is English and partly broken.** Their calendar shows USDA names, the
>   questionnaire can't be saved on a phone, and they see the nutritionist's login email as
>   the nutritionist's name.
> - **Children, CKD and pregnancy aren't supported clinically.**
> - **Online sessions save as in person.**
>
> The designer adds that the product's core loop (book → visit → plan → send → follow up)
> isn't visible. The client's week lives on three surfaces that disagree, and the
> relationship ends at the booking.
>
> **Last round's items on this build:**
> - **7-A holds.**
> - **7-B holds**, except the meal dialog (8-I).
> - **7-C is partial** (8-J).
> - **7-D holds**, with rough edges (8-J).
>
> **Still open, re-confirmed:** 7-E, 7-F, 7-G, 7-H, 7-I, 7-J, 7-K, 7-L, P1-10. Items below
> that extend them say so.
>
> **Data caveat.** The local DB had ~28 recipes, research for 3 conditions, English
> condition names, and "Load starter list" not re-run after 7-C. Items marked *(data)* may
> not reproduce on prod.
>
> Groups are in the order to build them, one branch each from `origin/master`
> (`nutritionist-p8-<letter>`). 8-A..8-D are small, confirmed bugs on the client's side and
> come first. 8-F and 8-G needed a clinical decision from the owner; it was made on 2026-12-10 and is recorded under each.

### 8-A · The client sees their nutritionist — S · blocker · ✅ (46558a3cd)
- [x] **The client sees the nutritionist's login email as their name.** The invitation reads "Ο/Η demo.practice@example.com σε προσκάλεσε…", and the same email heads the messages and appointments on `/el/my-nutritionist`, while the card above says "Sarah Murphy".
  - Cause (confirmed): `invitation_name/1` and `professional_name/1` in `my_nutritionist_live/index.ex` (~:637, ~:676) check `user_profile.display_name`, then `user.name`, then the email. They never read the professional profile's display name. The same fallback is at ~:386 and in `messages_component.ex:98`.
  - Fix: one shared `professional_display_name/1`, professional profile first, used on every client-side surface. Never fall back to the email.
- [x] **Times are shown in UTC or GMT.** Messages read "09:35" for 11:35 Athens on both sides (client hub and `/nutritionist/messages`). The client's appointment reads "10:00 GMT". Render in the viewer's timezone (5-H format). *Done:* the client side reads the browser's zone (LiveView connect param `timezone`) and names the zone only when it differs from the practice's. Not a regression: the demo practice's zone is Europe/Dublin, which is UTC in December, so the workspace was right for that practice.
- [x] **Appointments on `/my-nutritionist` aren't split by time.** Split them into upcoming and past, with status shown. A connected or booked client gets the H1 "Η διατροφολόγος σας" and the practitioner card, not "Βρες διατροφολόγο".
- [x] **The client side mixes σου and σας** ("ο διατροφολόγος σου" next to "Ο διατροφολόγος σας"; "σε προσκάλεσε να συνδεθείτε"). Use one register, σας. The English client nav says "Tutor Invitations"; it should say "Nutritionist invitations".

### 8-B · Online sessions save as in person — S · blocker · ✅ (765e60023)
- [x] **Online sessions save as in person.** In "+ Νέο" on `/nutritionist/appointments`, picking "Διαδικτυακά" flips back to in person on the next form change, even on its own change, and the session saves as "Με φυσική παρουσία".
  - Cause (confirmed): `sync_form_fields/2` (`appointment_calendar.ex:1310`) carries date, times, client, typed text and repeat, but not `modality`.
  - Fix: keep it like the client id, and add a test that changes the time after picking online.
- [x] **The week-view block of a 15-minute session shows only "12:00 🏢".** Add the name, or a tooltip, when the block is short.

### 8-C · Questionnaire and client-reported allergies — S–M · blocker · ✅ (fccb0ad55)
- [x] **On a phone the client can't save the questionnaire.** At `/el/nutritionist-onboarding/:id` (390 px), "Αποθήκευση απαντήσεων" sits under the fixed bottom nav (button 776–812 px, nav 787–844 px, even fully scrolled). Fix: bottom padding equal to the nav height, or a sticky save above the nav.
- [x] **An allergy the client reports never reaches the safety card.** The client wrote "Γαρίδες (κνίδωση) και ακτινίδιο" in the questionnaire. The Overview card still says "Δεν έχει επιλεγεί καμία", and the AI never knows.
  - Fix: when an answer to an allergy question is non-empty, show "Ο πελάτης ανέφερε: …" on the card with a one-click "Προσθήκη στις αλλεργίες", and count it as an unconfirmed allergy until the nutritionist decides.
- [x] **The card's label is doubled:** "Ο/Η Ο/Η πελάτης δεν έχει συμπληρώσει…". *Already fixed on master by 7-F.*
- [x] **Clinician jargon reaches the client with no help text** ("Ασυνείδητη κατανάλωση", "Υπερκατανάλωση", "Γεγονότα-σταθμοί"). Add a client-facing hint per question, or client wording in the `client_default` seed.

### 8-D · The client's calendar in Greek — M · blocker · ✅ (a41d85dbd)
- [x] **The client's calendar shows foods by their English USDA names.** A planned "Γιαούρτι στραγγιστό 2%" 200 g reads on the client's `/el/calendar` as **"Yogurt, Greek, plain, lowfat" / "200.0" / "prepare"**. Apply 7-C's workspace-language names, and units, on the client's calendar and meal cards. Show "200 g", not "200.0". Translate "prepare".
- [x] **Labels on the client's calendar are in English:** "Message your nutritionist →", "Rate this week's meal plan".
- [x] **Consumer page titles are English in Greek:** "Meal planner" (`calendar_live/index.ex:54`), "Browse Recipes", "Profile".
- [x] **The nutritionist's meals aren't marked as theirs on the client's calendar.** Mark them as from the nutritionist and carry the same allergy and "low lactose" notes the nutritionist saw.
- [x] **Clients can edit or copy the nutritionist's plan items** (pencil icon). Decide whether that's intended. If it is, show the nutritionist what changed. *Decided 2026-12-11: keep them editable. Done: a planned meal the client changes is stamped (`user_meals.client_changed_at`) and shows a pencil "changed by the client" on the nutritionist's calendar.*

### 8-E · From booking to a connected client, and "Send to client" — M–L · ✅
The product's foundation is the relationship, and today it ends at the booking.
- [x] **A booking doesn't lead to a client.** The client who booked and attended a session wasn't on the roster. An accepted booking from a logged-in user should offer "Προσθήκη ως πελάτη" on Today and on the appointment (extends P1-04's one-click invite). *Done:* "Booked, not yet your client" on Today (accepted bookings, last 60 days or ahead) and on the session row.
- [x] **The Messages inbox doesn't warn that a client can't read the thread.** Rows for unconnected clients should show the "δεν μπορεί να διαβάσει" badge, as the client-file Messages tab does. The test nutritionist wrote "σας στέλνω το πλάνο" into a thread nobody could read. *Done.*
- [x] **Approval ends silently.** It writes to a calendar that, for every client in the practice, nobody can see. After approval, offer "Αποστολή: εφαρμογή / PDF / email". When the client has no login, say "θα σταλεί ως PDF". *Done:* approval says how it reached the client; "Send to client" on the Plan for a week planned by hand; no login → the Plan says so and offers Print / PDF. Email is the existing plan email, now linking to the hub.
- [x] **The client's hub doesn't open on the plan.** It should lead with "Το πλάνο σας αυτή την εβδομάδα": days at a glance, "Λήψη PDF", the exchange list read-only. Then the next appointment, then messages. Today the plan reaches the client only as meals in the generic calendar, and exchanges never reach the client at all. *Done:* "Το πλάνο σας αυτή την εβδομάδα" leads the hub (days with meals + today, Λήψη PDF at `/my-nutritionist/plan`, exchanges read-only), then upcoming appointments, then messages.
- [x] **The nutritionist can't see what the client sees.** Add a "Προβολή ως πελάτης" preview to the client file. *Done:* `/nutritionist/clients/:id/client-view`.
- [x] **The cookie banner still covers the bottom of the client's 390 px view.** *Done:* on a phone the banner sits above the bottom nav and is shorter (119 px, was 163); the page can scroll its last line clear of it.

### 8-F · Children — M–L · decided 2026-12-10 · ✅
**Decisions (owner, 2026-12-10)**
- **Growth reference:**
  - WHO 2007 BMI-for-age for ages 5–19, WHO 2006 below 5.
  - Show the z-score and the category.
- **Energy:** IOM 2005 EER (by age, sex and activity, with the energy for growth) instead of adult BMR/TDEE.
- **No automatic deficit for a child:**
  - The default goal is "maintain weight while growing".
  - Only the nutritionist can set a lower target, by hand.
- **Ages:**
  - Paediatric rules apply below 18.
  - Below 2: a "not supported" notice and no computed numbers.
- **AI drafts for a child** only once the nutritionist has entered the kcal target, never from a computed range.
- **Order:** 8-F together with the CKD phase of 8-G first; gestational diabetes after.

- [x] **Children get adult numbers.** A 10-year-old boy at 140 cm / 45 kg (`/nutritionist/clients/82`) is shown "BMI 23 · Φυσιολογικό βάρος". By IOTF/WHO cut-offs that is overweight, near obese. He also gets adult BMR 1280 / TDEE 1984 and an adult "Εύρος πλάνου 1587–1786 kcal · απώλεια", which also feeds the AI draft.
  - Fix: below 18, classify by BMI-for-age (WHO, decided) with a z-score, and use paediatric energy equations (e.g. Schofield or IOM by age and sex).
  - Don't offer a weight-loss range by default for a child. Say "weight maintenance while growing", or leave the target to the nutritionist.
  - Hide adult cut-offs (WHR, healthy weight band) on the progress chart.
  - *Done (2026-12-11):* `Professionals.Paediatrics` — WHO 2006/2007 BMI-for-age z-score + category (the boy reads z +2.41, obesity), IOM 2005 EER (2281 kcal) in place of BMR/TDEE, no computed range or goal type for a child, AI drafts refused until a kcal target is typed, under 2 "not supported", adult bands off the chart, printable record likewise. No waist-to-hip cut-off was drawn anywhere. See `client_records.md` → Children.

### 8-G · Kidney disease and pregnancy — L · decided 2026-12-10 · ✅
**Decisions (owner, 2026-12-10)**
- **Phases, in this order:**
  1. CKD 3–4, not on dialysis.
  2. Gestational diabetes.
  3. Low salt.
  4. Dialysis, later and as its own phase (protein goes the other way).
  5. Healthy pregnancy.
- **Limits are per client, entered by the nutritionist**, with guideline values pre-filled as suggestions:
  - protein 0.55–0.6 g/kg (0.6–0.8 with diabetes) and sodium < 2.3 g/day (KDOQI 2020);
  - potassium and phosphorus left blank, since KDOQI says individualise.
- **Enforcement:**
  - The AI aims within the limits.
  - Days over a limit are flagged in `crit` on the Plan and the printout.
  - Hand edits warn, never block.
- **Missing nutrient data is never read as 0.** Totals read "≥ X (2 foods without data)" and are never presented as complete.
- **Pregnancy record:**
  - Fields: weeks or trimester, pre-pregnancy weight, GDM yes/no, breastfeeding.
  - Weight gain is tracked against the IOM 2009 ranges by pre-pregnancy BMI.
  - No weight-loss range.
  - GDM: at least 175 g carbohydrate/day (ADA), spread over 3 meals + 2–3 snacks.
- **Food notes:**
  - A note can carry an "avoid these foods" list.
  - The nutritionist marks each food **hard** or **soft**:
    - hard: enforced like allergies (⚠ on every view, excluded by the AI);
    - soft: the AI avoids it, hand edits warn.
- **Exchange foods:**
  - A practice can add and remove foods on top of the standard list, in its own overrides.
  - A client's hard "avoid" foods also drop out of that client's exchange printout.

- [x] **Dietary phase offers only none, low-residue and low-FODMAP.** *(Done 2026-12-11: renal CKD 3–4, gestational diabetes, low salt — each with its limits pre-filled and fed to the AI. Dialysis and healthy pregnancy later, as their own phases.)* Add renal (CKD 3–4: protein g/kg, K, P, Na limits), low-salt, and pregnancy/GDM (carbohydrate distribution, no weight-loss target). Each phase should feed the AI draft rules the way low-FODMAP does (`Professionals.DietaryPhase`).
- [x] **Plan totals show only kcal and P/C/F.** For the phases above, add K, P, Na and protein g/kg per day on the Plan and the printout, with the limit. *Done 2026-12-11 for limits set on the file (renal): Plan row + printout, over in crit, "≥ … (n foods without data)".*
- [x] **The intake has no pregnancy field.** Add pregnancy (trimester or weeks) and breastfeeding to the intake. The goal type then offers "healthy gain for pregnancy", and weight-loss ranges are withheld. *Done 2026-12-11:* weeks/trimester, pre-pregnancy weight, GDM, breastfeeding; IOM 2009 gain card; no loss range; IOM extra energy; GDM phase with a 175 g carbohydrate floor.
- [x] **Nutritionists can't add or remove exchange foods.** On the exchange list they can change a portion, but adding and removing foods is admin-only (`:manage`). So a low-potassium fruit list can't be built. Let the practice add or remove foods in its own overrides. *Done 2026-12-11:* practice foods (`exchange_foods.professional_id`) and removals (`exchange_food_overrides.hidden`) on `/nutritionist/exchange-lists`.
- [x] **Food notes aren't enforced.** "Χαμηλό κάλιο — όχι μπανάνα" didn't stop a banana from being added to the CKD client's plan by hand, with no warning. Either let a note name foods to exclude (enforced like allergies: a mark on the grid, and the AI excludes them), or warn when an added food matches a note. *Done 2026-12-11:* "avoid" notes, hard (enforced like an allergy: ⚠, AI guard, draft review, printout, exchange list) or soft (AI keeps out, hand edits warn); typed Greek words match by stem and their English catalogue names.
- [x] **The CKD condition is hard to find.** It's findable only by "CKD"/"N18". "νεφρ", "χρόνια νεφρική", and the placeholder's own "διαβήτης" and "ΣΠΩ" return "Καμία πάθηση δεν ταιριάζει". The "ΣΥΧΝΕΣ" list (all English) lacks CKD and GDM. Search Greek names and aliases. *(partly data — Greek condition names, 7-M)* *Done 2026-12-11:* built-in Greek names + abbreviations for the 19 common conditions (matched always, shown until translated); the blank list offers all 19.

### 8-H · One Plan surface per client — L · extends 7-E and 5-J · ✅ (branch `nutritionist-p8-h`)
- [x] **The client's week lives on three surfaces that disagree:** the Planning tab, the Plan and the Print. Each has its own status banner, buttons and calorie number: the Overview says "Εύρος πλάνου 1660–1868", the Plan grid says "Στόχος 1772", the exchanges say "1690 kcal".
  - Make the Plan page the one place for the week: grid, draft review, exchanges, print.
  - The client-file tab becomes a one-line status ("Εβδομάδα 7–13 Δεκ · προσχέδιο προς έλεγχο · 1660–1868 kcal → Άνοιγμα πλάνου"), or goes away.
  - Show one calorie expression, the range, everywhere.
- [x] **Exchange lists have three homes:** the Planning-tab editor, the Plan toolbar "Ισοδύναμα", and Settings → Exchange lists. Give them one per client, on the Plan. The practice's food list goes under "Plans & tools" (7-G).
- [x] **The best review view is hidden.** The per-day draft review, with remove per meal, is a closed disclosure under the summary. Open it by default, or make it what clicking a day does.
- [x] **Every client file has equal-weight buttons.** Give each one a single next step from its state ("Στείλτε σύνδεσμο" / "Καταγράψτε επίσκεψη" / "Ελέγξτε προσχέδιο" / "Στείλτε πλάνο"), shown as the page's one primary button. Today Πλάνο, Προγραμματισμός and Επεξεργασία are equal outlined buttons, and an orange "Λήψη συνδέσμου πελάτη" text link competes with them (3-C rule 1).
- *Done 2026-12-11:* all four. The client file's Plan tab is one status line (week · state · range · Open the plan →) above history and ratings; the week-at-a-glance panel is gone. The Plan grid, its phone day total, the status line and the printout's exchange line all give the range (`client_calorie_band`), "in range / n kcal under / over" instead of "% of target"; a person's own calendar keeps its single target. Exchanges are edited on the Plan only (toolbar → panel; `?exchanges=1`); the practice's food lists stay under Plans & tools. The draft's day list opens unfolded. The header's one primary button: Send their link → Log a visit (no visit and no assessment) → Review draft → Send the plan → Open the plan; Today's draft links go to the draft's week on the Plan. Left: the Plan page itself still has two filled buttons (AI draft week, Send to client — 8-E).

### 8-I · Plan bugs — S–M
- [ ] **The phone day total says "Χωρίς γεύματα" under four draft meals** (`/nutritionist/clients/76/plan`, 390 px). Desktop shows "688 ΠΡΟΣΧΕΔΙΟ" for the same day. Use the same draft-aware sum.
- [ ] **The draft review panel shows the wrong week.** It showed week 7 Dec while week 14 Dec was open, so the chips it describes weren't on screen. Scope the panel to the open week, or say which week and link to it.
- [ ] **Past-day meal dialogs look editable.** The dialog says "Αυτή η μέρα πέρασε… δεν μπορεί να αλλάξει", but shows an active quantity input, unit ×, trash, and "+ Προσθήκη υλικού". Render it read-only with one "Κλείσιμο". The Συνταγή/Υλικό switch uses a filled brand-orange segment; make it neutral. Also fix the wording "που τρώγονται".
- [ ] **The meal dialog is the one view with no allergy or low-lactose mark (7-B gap).** Its ingredient names are also English ("Yogurt Greek, plain, lowfat") while the grid beside it is Greek.

### 8-J · 7-C and 7-D leftovers — M
Greek food:
- [ ] **Dishes with no Greek name pass into a Greek plan silently.** About half the chips on Aoife's draft: "Ambrosia", "5 A Day Salad", "Anytime Pizza", "Apple Carrot Soup". Flag them in the draft checklist ("2 πιάτα χωρίς ελληνικό όνομα") and translate on approval, or block print until translated.
- [ ] **The AI's week summary is English in a Greek workspace** ("A balanced Mediterranean week at around 1,800 kcal…"). Generate it in the workspace language, or drop it. The kcal-claim part is 7-E.
- [ ] **Ingredient names copy the USDA wording word for word** ("Γιαούρτι, ελληνικό, σκέτο, χαμηλών λιπαρών"). Prefer the everyday Greek name where a curated one exists ("Γιαούρτι στραγγιστό 2%").
- [ ] **Search gaps:** "τραχανάς" finds nothing; "φέτα" returns 3× "ζαμπόν χοιρινό φέτα" (slice, not feta). Rank the cheese.
- [ ] **Duplicate ingredients with the same Greek name and different values:** "μπανάνα" ×3 (85/97/97 kcal), "καπνιστός σολομός" ×3 (345/141/209 kcal), "σολομός" ×2. Merge them, or tell them apart in the picker (raw/cooked, source).
- [ ] **Fat shows as "Λ 0 g"** on κρόκος αυγού (334 kcal) and φυστίκια αιγύπτια ωμά (561 kcal). Check the fat nutrient mapping for these ingredients.
- [ ] **Wrong emoji:** "Πικραλίδα" 🧂.
- [ ] **Milk portion shows in grams:** "1 ποτήρι (250 g)" should read 250 ml.
- [ ] **A garbled food name** on the print's removed-foods line: "Κότατζ".
- [ ] **Free-text allergies stay English:** "kiwi" appears untranslated on every allergy line (overview, Plan banner, print, record, failure banner). Translate free-text allergy entries, or keep one language and drop the duplicate ("ακτινίδιο · kiwi"). The intolerance chip in warn-ochre is a third chip style; align it with the other two.
- [ ] **The milk-group footnote promises "γάλα ή κεφίρ" but kefir isn't listed.** The footnote must only name listed foods. *(data: re-run "Load starter list" — the practice's milk group still has the US items, so a lactose-intolerant client gets one item)*

AI draft status:
- [ ] **Drafting, failed and pending use three visual languages.** One status component, used the same on Plan, the client file and Today. It shows the week, when the run started or failed, and the actions: Retry, Dismiss, and Cancel while running.
- [ ] **A failed run stays on screen.** It shows on every week, and stays under the new-draft dialog once a new attempt starts. Once a newer draft exists, it disappears from the Plan but Today still says "δεν ολοκληρώθηκε".
- [ ] **Today's status line is cut off at 1440 and 390** ("…(test) δεν ολ…"). Let it wrap, and make it a clear link.
- [ ] **The brief is wiped on submit.** Keep it, show it on the running and failed states, and prefill it on retry.
- [ ] **The AI-draft dialog is an inline panel with a green submit**, a fourth button colour. Use the standard modal (`core_components`), with a Cancel button.

### 8-K · Client file, lists and research — S–M
- [ ] **"Προηγούμενα" lists cancelled future appointments as past** (14 and 18 Dec on 10 Dec), with no status. Split by time, not status (`client_detail_components.ex:~2685`); give cancelled rows an "Ακυρώθηκε" badge or hide them behind a toggle.
- [ ] **The weight chart draws a vertical drop when two visits share a date.** Aggregate same-day points. The red end dot is unexplained, and the "υγιές εύρος" label floats over the line; move it to the axis edge (7-I family).
- [ ] **The sent-invitations list shows "Άγνωστο"** instead of the email typed.
- [ ] **Research silently corrects "fibre" to "fibrin".** Don't spell-correct to a different concept; treat fibre/fiber as synonyms.
- [ ] **Small steps:**
  - after creating a client file, open it;
  - after saving an appointment, go to its day;
  - prefill the unpaid-session amount from the service price;
  - "Αξιολογήθηκε στις" defaults to today.
- [ ] **Labs and medications are collapsed** ("Ιατρικό υπόβαθρο 0/6"). For a CKD or diabetes client they're the first thing needed. Open the section when a related condition is linked.
- [ ] **The food-note target select offers only "Γενική σημείωση".** Either explain it or add targets (see 8-G food notes).

### 8-L · Review setup (not code) — S
- [ ] **Shared dev DB lets reviews trigger real AI calls.** The user's own dev server on :4000 runs Oban against the shared dev DB, so an AI draft queued from a review server with Oban off *does* run there and calls the model. Either pause the :4000 server's `:ai_agents` queue during reviews, or give review servers their own database.
- [ ] **No demo client with a client login (7-M still open).** This round set a password on `usability.client@example.com` (dev, user 79, `review-client-2026!`) and the persona connected it. Make that part of the seed script.
- [ ] **Data left in the local dev DB by this round:**
  - clients 81 "Γιώργος Π. (ΧΝΝ)" (CKD, shellfish allergy, food note, banana meal on 14 Dec, 15-min online session 11 Dec) and 82 "Νίκος Δ. (10 ετών)";
  - a failed AI draft for client 80, week 14 Dec;
  - a draft job queued for client 82;
  - service "Πρώτη συνεδρία (60′)" €50;
  - usability.client invited, accepted, with questionnaire answers and a message;
  - a yogurt meal on 10 Dec;
  - a €40 cash payment for the 8 Dec session.
---

## Phase 9 — Review round 6 (2026-12-11)

> **Where this came from.** A sixth review on 2026-12-11 against master `47aff111b`
> (8-A..8-G kidney part, deployed as v202), served from a separate worktree with Oban off.
> Two reviewers:
> - **A clinical dietitian persona.** Athens, ~50 clients, half online. Caseload:
>   obesity/pre-diabetes, T2D, IBS, **CKD stage 3**, **gestational diabetes**, a
>   10-year-old with obesity, food allergies. Worked a practice week in Greek at 1440 and
>   390 px, then logged in as the client. Checked the clinical numbers by hand.
> - **A product designer.** Workspace, public and client screens at 1440 and 390 px, light
>   and dark, in Greek only (the language setting is per account, and the persona was on it).
>
> **Verdict (both):** "not yet, but closer". The clinical numbers check out by hand: BMI,
> Mifflin BMR/TDEE, the child's WHO z-score (+2.41) and IOM EER (2281 kcal), the exchange
> totals, and the CKD protein g/kg, K and P flags. What stops payment:
> - **Pregnancy gives unsafe numbers** on this build: a weight-loss range, "Υπέρβαρος" and a
>   50–68 kg healthy band for a pregnant client. Built on `nutritionist-p8-g3` (e90c48ba9), which
>   was not merged at review time (9-A).
> - **Hand planning is a trap:** cow's milk can't be found in Greek, default units are English
>   or garbled, and the chosen Greek name is replaced by the USDA one (9-C).
> - **The Greek `/for-nutritionists` hero is broken on desktop.** This is the Google Ads
>   landing page (9-B).
>
> The designer adds that the loop is now visible on the **client's** side (the hub is "the
> best screen in the product"). It isn't yet visible on the nutritionist's side: 8-H is not
> done and has drifted, and the client file has no next step.
>
> **Round-5 items on this build:**
> - **Hold:** 8-A, 8-B, 8-C, 8-F.
> - **8-D holds,** but food names are still USDA wording.
> - **8-E is partial:** Send has no preview; the client view shows only the current week's plan card.
> - **8-G:** the kidney part holds; pregnancy and low salt were unmerged.
> - **8-H is not done,** and is worse on the Plan tab.
> - **8-K is mostly not done.**
> - **7-E** holds on the Plan, but regresses on the Plan tab.
> - **7-F, 7-G, 7-H** hold, with leftovers below.
> - **7-I** partial; **7-J, 7-K, 7-L** not done.
>
> **Not tested this round:**
> - "Send to client" end to end.
> - AI draft quality: the one draft, for a GDM client, failed with "couldn't compose a whole
>   week", likely because the local catalogue is small *(data)*.
> - The English pass.
>
> Items that extend an open Phase 7/8 item say so; don't do them twice. Groups are in build
> order, one branch each from `origin/master` (`nutritionist-p9-<letter>`). Screenshots and
> full reports were left in that session's scratchpad (not in the repo).

### 9-A · Pregnancy: merge and re-check — S · blocker
- [ ] **Merge `nutritionist-p8-g3`** (pregnancy, GDM, low salt; migration `20261211170000`), then re-check against what the persona saw:
  - Client 83 (26 weeks, 78.5 kg, pre-pregnancy 68 kg) reads "28,8 Υπέρβαρος" from her pregnancy weight. IOM 2009 classifies by pre-pregnancy BMI (25.0). The BMI badge, not only the pregnancy card, must use it, or be replaced by the gain-vs-IOM line.
  - The progress chart drew "▼ υγιές εύρος 50,4–67,8 kg". It must show the IOM gain band, not the adult band.
  - BMR/TDEE must include the trimester increment.
  - A connected client who wrote "Έχω διαβήτη κύησης" in Messages and in a booking note (client 79) had a weight-loss range. Nothing will infer pregnancy from text, but the questionnaire should ask it (next item).
- [ ] **The client questionnaire has no pregnancy question.** Add one (pregnant / weeks / breastfeeding) to the `client_default` seed, and surface a "yes" on the file as a suggestion to fill the pregnancy fields, the way 8-C does for allergies.
- [ ] **GDM needs a bedtime snack.** The Plan has 5 slots; GDM is 3 meals + 2–3 snacks, one before bed. Add a "Πριν τον ύπνο" slot, at least for the GDM phase.
- [ ] **"ΔΚ"**, the usual Greek abbreviation for gestational diabetes, isn't found by condition search.

#### 9-A plan (2026-12-11)

**What master does today.** 8-G is merged (`nutritionist-p8-g3`, migration `20261211170000`).

- **Storage:** pregnancy lives on `ClientIntake`: `pregnancy_weeks`, `pregnancy_trimester`, `pre_pregnancy_weight_kg`, `gestational_diabetes`, `breastfeeding`.
- **Logic:** `Professionals.Pregnancy` holds it: `pregnant?/1`, `trimester/1`, the IOM 2009 `expected_gain/2`, `status/3` and `extra_kcal/2` (0 / +340 / +452, +330 while breastfeeding).
- **Overview:** shows a Pregnancy card in place of the BMI badge.
- **Weight chart:** `MeasurementChart.band/2` draws no adult band in pregnancy.
- **Kcal range:** `CalorieBand.band/2` adds the trimester increment and turns a "lose" goal into "pregnancy".

**What's missing.** Pregnancy switches on **only** when weeks or a trimester are typed. A file that records gestational diabetes some other way stays non-pregnant. Client 83 and client 79 show it (re-check round 6):

- **Client 83 (GDM recorded):** "Υπέρβαρος", a −156 kcal target, a 50–68 kg healthy band, and phase "Καμία".
- **Even with the fields filled,** the Energy card shows the non-pregnant TDEE with a deficit.
- **Client 79 (pregnant):** goal "Απώλεια βάρους" and no warning.

Children's mode (client 82) already behaves the way pregnancy should, and it is the model.

**Steps.** One branch each, in this order:

1. ✅ *(branch `nutritionist-p9-a1`; the Energy card part of step 3 is included)* **One pregnancy switch** (blocker). `Pregnancy.pregnant?/1` is true on any sign:
   - weeks or a trimester;
   - the GDM box;
   - a linked gestational-diabetes condition;
   - a "pregnant" questionnaire answer (step 5).

   In pregnancy mode:
   - the Pregnancy card asks for what's missing ("Weeks unknown — add them", the weight before pregnancy) and opens `#intake-pregnancy`;
   - no weight-loss target: the "lose" goal reads "pregnancy", and the Overview warns "Weight loss isn't set as a goal in pregnancy";
   - with gestational diabetes recorded and the phase "None", "Apply gestational-diabetes phase" is offered.

   Mirror the child path everywhere the child path branches. **Due date:** add `due_date` (optional), so the file leaves pregnancy mode after it (today weeks cap at 42 and it never ends). *(Decided 2026-12-11: yes.)*
2. ✅ *(branch `nutritionist-p9-a2`, with the rest of step 3: record TDEE and the AI brief)* **BMI before pregnancy, everywhere.**
   - The Record tab (`client_record.ex:219-227`) and the printable record show the pre-pregnancy BMI and the gain-vs-IOM line, not the current-weight class.
   - The intake's BMI field is labelled "current — not for classification in pregnancy".
3. ✅ *(done across steps 1–2; `CalorieBand` still uses `Date.utc_today()`)* **Energy with the trimester increment, where it is read.**
   - The Energy card (`client_detail_components.ex:569-581`) and the Record tab show "TDEE 2,050 + 340 (2nd trimester) = 2,390 kcal".
   - The AI brief's `tdee_kcal` (`client_meal_context.ex:375`) gets the same figure.
   - With weeks unknown, it says the increment can't be set.
   - `CalorieBand` should take the client's date, not `Date.utc_today()`.
4. ✅ *(branch `nutritionist-p9-a4`)* **IOM gain band on the weight chart.**
   - The band becomes date-dependent: pre-pregnancy weight + `expected_gain(class, weeks_at(date))`. `MeasurementChart.band` returns a function or a list of points instead of a `{lo, hi}` tuple.
   - The context carries `pre_pregnancy_weight_kg`, `pregnancy_weeks` and `assessed_on`.
   - The adult ideal-weight goal line is hidden in pregnancy.
   - Applies to the client file and to the client's own "My progress".
5. ✅ *(branch `nutritionist-p9-a5`, migration `20261211210000`)* **The client is asked.**
   - New questionnaire question, `source_key "pregnancy"`: single choice No / Pregnant / Breastfeeding, plus "How many weeks?". The key also goes in `DietaryHistory.Fields` and `@detail_groups`.
   - **Data step:** a migration or seed inserts the question into `client_default` **and** every nutritionist's `client` snapshot that lacks it. Today `seed_defaults/0` and `ensure_client_questions/1` never reach an existing practice.
   - On the file, a "yes" shows as "The client says: pregnant, 26 weeks — Fill in the pregnancy details / Dismiss", like the 8-C allergy suggestions (consent-gated, through `Onboarding.answer_texts/4`). It also switches pregnancy mode on (step 1).
6. ✅ *(with step 1)* **"ΔΚ" finds gestational diabetes.** Add it to the `@greek` aliases in `Health.ClinicalConditions` and to the condition's `synonyms`. Small; goes with step 1.
7. ✅ *(branch `nutritionist-p9-a7`)* **"Πριν τον ύπνο" slot for gestational diabetes.** A sixth `MealType` value (`bedtime_snack`). It is shown only for clients on the GDM phase (grid, printout, client calendar, AI draft), or where a meal already sits in it. *(Decided 2026-12-11: GDM-only.)*

   The slot list is hard-coded in 10+ places:
   - `meal_plan_core.ex` `@slots`, its tool enums and prompts ("35 meals", "up to 5 slots");
   - `nutritionist_meal_plan_agent.ex`;
   - AI-bot configs (kept in sync by a test);
   - `MacroAdapter @meal_shares` (must sum to 1);
   - `MealRoles @slot_roles`;
   - blueprint presets;
   - `PlanPrint.meal_label`;
   - `meal_type_labels.ex`;
   - the mobile API spec.

   So it lands last, on its own branch. The AI gets the slot list per context (from the phase), rather than one global list.

**Check after each step:** client 83 (GDM, 26 weeks, 78.5 kg, pre-pregnancy 68 kg) and client 79 (pregnant, "lose" goal) in the dev data, at 1440 and 390 px.

### 9-B · Public landing and booking — S–M · blocker (landing) · extends 7-K · ✅ (branch `nutritionist-p9-b`)
- [x] **The Greek `/for-nutritionists` hero is broken at every desktop width** ✅ *(branch `nutritionist-p9-b`: side track is `minmax(0,26rem)` on all three landing heroes, buttons keep their labels on one line and wrap as a whole, Greek prices via `Pricing.display/4`, "ιατρείο" → "γραφείο" in every Greek string; the test checks the grid class, not a measured 400 px, since there are no browser tests — checked by hand at 1024/1440)* (1024/1280/1440, both themes). The intro paragraph gets a 136 px column, ~20 lines tall. This is the Google Ads landing page.
  - Cause (confirmed): `lg:grid-cols-[1fr_auto]` (`for_nutritionists_live.ex:187`). The `auto` track holds the pricing line `pro_terms(...)`, which has no max-width, so it grows to the line's full length.
  - The same pattern is in `landing_live.ex:131` and `self_guided_live.ex:140` (fine today only because those lines are shorter).
  - Fix: `lg:grid-cols-[minmax(0,1fr)_minmax(0,26rem)]` or `max-w-sm` on the terms line. Add a test that the hero paragraph is ≥ 400 px wide at 1440 in EL.
  - Write the price the Greek way: "29,90 €", not "€29.90".
- [x] **The booking modal promises a card pre-authorisation for a pay-at-practice service.** The service says "50,00 € · πληρωμή στο γραφείο", the modal says "Η κάρτα σας προεγκρίνεται μόνο τώρα…". Show the card and refund text only when the service is paid online. ✅ *(shown only when the service is paid online: payments live and `payable?`; otherwise prices read "· πληρωμή στο γραφείο" in the modal too)*
- [x] **"50%%" in the booking modal.** Cause (confirmed): the msgid in `priv/gettext/el/LC_MESSAGES/default.po:7931` (and its source string) uses `%%`, which Gettext doesn't treat as an escape. Use a single `%`. ✅
- [x] **Booking dates and times are English-shaped:** "Τρίτη Δεκ 15", "Δευτέρα Δεκ 14, 09:00 GMT", "Ζητήσατε συνάντηση στις Τρίτη Δεκ 15 at 10:00 GMT". Use "Τρ 15 Δεκ · 12:00 (ώρα σας) · 10:00 ώρα Δουβλίνου". Slots are shown only in the practice's zone; show the visitor's too. ✅ *(day first, Greek names, no "at"; times on the visitor's clock with the practice's beside the chosen one when they differ: "Τρί 15 Δεκ · 12:00 (ώρα σας) · 10:00 στο γραφείο (GMT)" — zone abbreviation, not the city)*
- [ ] **The client is never asked in person or online** when booking, even though the practice offers both. — *not a bug: the modal asks when the profile offers both; Sarah's dev profile has online **off** (`consults_online: false`) while she runs online sessions from the workspace. The prompt to turn it on belongs to 7-K's gap prompts.*
- [x] **Four "Κλείστε ραντεβού" buttons on the profile.** The hero one only jumps to `#booking`, where a third must be pressed; at 390 a sticky one adds a fourth. The hero CTA opens the modal; drop the side card's duplicate. ✅ *(hero and phone bar open the modal; hero button phone-only; card hidden on a phone)*
- [x] **English on the Greek profile:** "15 min" (also in the appointment service select and Services & payments), and the seeded intro description "A short no-cost call to see if we're a good fit." (modal, Services & payments, directory). Localize the seeded description, as 7-F did for the name. ✅ *("15′" / "λεπτά" in the profile, modal, Services & payments and the appointment service select; seeded intro description shown in Greek)*
- [x] **The booking day strip is clipped** with no scroll affordance. Add an edge fade or arrows. ✅ *(right-edge fade while more than 4 days)*
- [x] **The directory on a phone opens with the nutritionist sales pitch,** with no practitioner on the first screen. Sarah's card has no topics and says only "Με φυσική παρουσία" (extends 7-K's gap prompts). ✅ *(pitch moved below the list; Sarah's missing topics stay with 7-K)*
- [x] **The language modal is still stacked over the cookie banner on first visit** to `/for-nutritionists` and `/welcome`, even with `Accept-Language: el-GR` and the page already in Greek (7-K, re-confirmed). Default from `Accept-Language` and skip the modal. ✅ *(no chooser when the page is already in the browser's `Accept-Language`)*

### 9-C · Hand planning you can trust — M–L · blocker · extends 8-J · ✅ code (branch `nutritionist-p9-c`)
- [x] **Cow's milk can't be found in Greek** (plan ingredient search): ✅ *(curated milk entries; formula last unless asked; "γάλα σόγιας" etc. excluded)*
  - "γάλα" → soy milk, coconut cream, banana cream, feta;
  - "γάλα αγελάδος", "γάλα 1,5%", "γάλα ημιαποβουτυρωμένο" → five kinds of **infant formula**;
  - "γάλα πλήρες" → feta only.
  - Only "γάλα χωρίς λακτόζη" or English "milk" finds milk. Rank everyday staples first, and rank infant formula down unless asked for.
- [x] **Each food has its own default unit, often English or garbled.** ✅ *(grams by default in the nutritionist's dialog; Greek unit names come from the unit translations — "γραμμάρια")*
  - Bread defaulted to "slice": typing 40 (meant as grams) gave 40 slices, 3,226 kcal, on 5 days.
  - Tomato defaulted to "μέτρια ολόκληρη (διάμετρος - ")": 150 → 150 tomatoes, K 45 g on the CKD client.
  - Fix: grams by default for every food, with Greek unit names.
- [x] **No check on implausible quantities.** The red totals caught both cases above, but only after saving. Ask before saving a quantity that is implausible for the unit or blows the day past, say, 150% of target. ✅ *(asked before saving: >1,200 kcal of one food, >20 of a counted unit, or a day past 150% of target; "Save anyway")*
- [x] **The printout shows English units:** "1 slice", "150 medium whole ( - " dia)". ✅ *(a unit with no Greek name is written in grams on the Plan, printout and client calendar; measures in parentheses dropped)*
- [x] **The Greek name picked is lost.** Picking "Φακές βρασμένες", "Ελαιόλαδο" or "Γιαούρτι στραγγιστό 2%" shows "Lentils mature seeds…", "Oil olive…", "Yogurt Greek, plain, lowfat" in the dialog, and "Φακές, ώριμοι σπόροι, μαγειρεμένες, βρασμένες, χωρίς αλάτι" on the grid and printout. Keep the curated Greek name on the dialog, grid, printout and every client surface (hub, plan, calendar: "Γιαούρτι στραγγιστό 2% · 200 g"). ✅ *(the curated label wins on the dialog, grid, printout and client calendar)*
- [ ] **Still open from 8-J** (re-confirmed): "τραχανάς" finds nothing; oats show "Λ 0 g" (real ≈ 7 g/100 g); "χυμός πορτοκαλιού" appears three times. Feta ranking is now fixed. — *still open (data): no trahanas in the USDA catalogue (needs a new food); oats fat and the orange-juice duplicates are catalogue rows to fix, not search code.*

### 9-D · Send and print safely — M · extends 8-E · ✅ (branch `nutritionist-p9-d`)
- [x] **"Αποστολή στον πελάτη" sends immediately, with no preview.** It is offered for a week holding one 146 kcal snack and no kcal target (`client_calendar.ex:1160-1171`, `handle_event("send_week")` ~615). Clicking it opens a confirm: "Θα σταλεί: 1 ημέρα με γεύματα · 6 κενές · χωρίς στόχο θερμίδων", with the client-view card as preview. ✅ *(preview modal: summary line + the client's card; Send confirms)*
- [x] **Two filled primaries in the Plan toolbar** ("Πρόχειρο εβδομάδας με AI" and "Αποστολή στον πελάτη"). Send is the primary once the week has meals; AI draft only while it's empty. ✅
- [x] **A hard-avoid food prints on the client's sheet with a warning beside it.** `/nutritionist/clients/81/plan/print`: "Πρωινό — μπανάνα — 100 γραμμάρια ⚠ μπανάνα" under a banner "Αποφυγή: μπανάνα". ✅ *(send and print blocked with "Remove them and send/print"; the client's copy has no marks; no repeated name; banner reworded)*
  - Block print and send of a week holding hard-avoid or confirmed-allergy items, with an "Αφαίρεση και εκτύπωση" escape.
  - At minimum, keep the ⚠ annotations off the client's copy and on the nutritionist's.
  - The chip reads "μπανάνα / ⚠ μπανάνα"; don't repeat the name.
  - The Plan banner calls a food-note avoid "πιάτα με αλλεργίες". Use "Πιάτα που ο πελάτης πρέπει να αποφεύγει".
- [x] **Anaphylaxis gets the same soft handling as any allergy.** "Καρύδια (αναφυλαξία 2019)" was confirmed as generic "Ξηροί καρποί" with no severity kept. Adding walnuts by hand was allowed, with a toast only after saving. Keep the severity, ask for confirmation **before** adding the item, and print the severity. ✅ *(the reaction is kept in the note on confirm and printed; the meal dialog asks before saving, naming the reaction)*
- [x] **The client view shows only the plan card** (`/nutritionist/clients/:id/client-view`). It doesn't show the appointments, messages or questionnaire the client sees. ✅ *(plus the questionnaire card, appointments and the latest messages)*

### 9-E · The client's side of the week — M · extends 8-D, 8-E · ✅ (branch `nutritionist-p9-e`)
- [x] **The client's hub shows only the current week.** On a Friday the week already planned and sent is invisible ("Τίποτα προγραμματισμένο τις άλλες 6 ημέρες"). Show next week as soon as it's sent. The client view and the Planning tab do the same. ✅ *(hub and View as client show next week once sent; the Planning tab is unchanged)*
- [x] **The client's weekly average is wrong.** On `/el/calendar`, "Ημερήσιος μέσος όρος σε 7 ημέρες": ✅ *(every nutrient divided, over the days with meals)*
  - kcal, protein, fat and carbs are divided by 7, but sugars, saturated fat and sodium aren't (7.1 g sugars vs 1.1 g carbs; 2.5 g saturated vs 0.5 g fat);
  - one 146 kcal snack shows as a 21 kcal average.
  - Fix: divide every nutrient the same way, and average only over days with meals, or hide the average under 3 planned days.
- [x] **The client isn't told that a session is online, and gets no video link.** On `/el/my-nutritionist`: "Τετ 16 Δεκ 2026 · 13:00 EET · Επιβεβαιωμένο", with no "Διαδικτυακά" and no link. ✅ *(Online / In person on every appointment; "the video link will be sent" until there is one — the link itself still depends on the nutritionist adding it or Google Meet)*
- [x] **The questionnaire card says "26 από 26 απαντημένες" when 4 of 23 text fields are filled.** Cause (likely): `Professionals.questionnaire_status/2` counts `map_size(get_answers(...))`, which includes saved blank answers (`professionals.ex:~4086`). Count non-blank answers only, and say "Απαντήσατε 6 από 26 — συνεχίστε". ✅
- [x] **"Αποσύνδεση" ends the relationship.** It sits beside "Ραντεβού" and "Μήνυμα" on the practitioner card, and in Greek UIs it means "log out". ✅ *("Διακοπή συνεργασίας" in a ⋯ menu with the consequences; Message/Appointments were already anchors; bottom room for the feedback button)*
  - Rename it "Διακοπή συνεργασίας", move it into a "⋯" menu, and confirm with the consequences.
  - Drop the duplicate "Ραντεβού" and "Μήνυμα" (the list and composer are below), or make them anchors.
  - A floating feedback bubble covers the last past-appointment card at 390.
- [x] **Numbers on the client calendar use a decimal point** ("2.8g πρωτεΐνη", "0.0g φυτικές ίνες"). The client also still gets a copy icon on the nutritionist's meal; check that's intended alongside 8-D's edit pencil. ✅ *(decimal comma; the copy icon is the client's own "Log this again today" and stays)*

### 9-F · Every client has a name and a next step — M · extends 8-H · ✅ (branch `nutritionist-p9-f`)
- [x] **A connected client with no name shows as an email everywhere:** client list, inbox, file H1 (twice), Plan H1, the view-as-client banner ("Τι βλέπει ο/η usability.client@example.com…"), appointments, booking requests. Every self-registered client will look like this. ✅ *(no-name check; header chip + details form; hub asks the client; banner/list/card say "the client" / "No name yet". The Plan header and Today still show the email as the identifier.)*
  - When a file has no display name, show the email small, with a warn chip "Χωρίς όνομα · Προσθήκη" that opens the PII modal.
  - Prefill from the account's profile name.
  - Ask the client's name at invitation acceptance or in the questionnaire.
- [x] **The appointment title on the nutritionist's side reads "Συνεδρία με Sarah Murphy"** — the nutritionist's own name — for a client's booking. ✅ *(no name in new booking titles; Google event names the client; edit form cleans old ones)*
- [x] **No next step outside session days** (8-H fourth bullet, new detail). Client 79 has four equal outlined buttons (Πλάνο · Προγραμματισμός ραντεβού · Προβολή ως πελάτης · Επεξεργασία στοιχείων), the competing orange "Λήψη συνδέσμου πελάτη" link, and five empty KPI cards. "Πλάνο" is both a button (Plan page) and a tab (planning tab) that go to different screens. ✅ *(header: one filled button with add-name / confirm-allergies / book-first-visit added, the rest in Actions ▾ on every width; Clients rows show the next step. Today not yet.)*
  - Generalize the session-day banner ("ΣΗΜΕΡΑ 12:00 · Γνωριμία 15′" + one "Καταγραφή επίσκεψης"), which works: no login → "Στείλτε σύνδεσμο"; no name → "Προσθήκη ονόματος"; no visit → "Κλείστε πρώτη επίσκεψη"; reported allergies → "Επιβεβαιώστε αλλεργίες"; pending draft → "Ελέγξτε προσχέδιο"; approved, not sent → "Στείλτε πλάνο"; sent → "Επόμενο ραντεβού σε …".
  - Make it the header's only filled button, the rest under "Ενέργειες ▾" as on the phone. Show the same line on the Clients row and Today.
- [x] **The card contradicts itself:** "Ο/Η πελάτης: δεν έχουν συμπληρωθεί ακόμη … αλλεργίες" sits directly under two allergies the client reported. Say what's actually missing (the profile's food preferences). ✅

### 9-G · One Plan surface, drifted further — L · this is 8-H; do it there
New detail for 8-H, not a separate build:
- [ ] **The Plan tab shows the AI draft on all 7 days, past days included,** with 21 "Προσχέδιο · Πρωινό" labels and two filled primaries ("Έλεγχος προσχεδίου", "Άνοιγμα πλάνου"). The Plan page shows the same draft on Fri–Sun only (7-E rule). A nutritionist who reviews on the tab believes Mon–Thu are covered.
- [ ] **The Print ignores a pending draft:** "Δεν υπάρχει ακόμη πλάνο για αυτή την εβδομάδα". Say "Υπάρχει προσχέδιο προς έλεγχο → Έλεγχος".
- [ ] **Four calorie expressions for one week:** Overview "Εύρος πλάνου 1744–2132", Plan "Στόχος 1938", draft card "εύρος 1628–1832", tab footer "0 kcal · … · εύρος πλάνου 1628–1832". Use one: the range, with the target as its midpoint.
- [ ] **The Plan's "Ισοδύναμα" button navigates back** to `?tab=planning#exchange-plan` (`client_calendar.ex:~1143`). Make exchanges a drawer on the Plan.
- [ ] **Three stacked notices above the grid** (failed AI draft, no account, the inline AI panel). One status strip (with 8-J's AI status component).

### 9-H · Clinical data: labs, minerals, CKD details — M–L
- [x] **Labs per visit, trended like weight.** For GDM, T2D and CKD: glucose (fasting / 1-h postprandial), HbA1c, eGFR, K, P, lipids. Today they're free text in the intake, and the persona typed self-monitoring readings into the visit's notes.
  *Done in outside review D-2 ("Lab values" on the Record tab, `client_records.md`).*
- [ ] **Banana has no K, P or Na data,** so a CKD day reads "K ≥ 0 / 2 g (1 τρόφιμο χωρίς στοιχεία)". Audit mineral completeness for the ~50 foods that matter in renal diets (banana, potato, orange, tomato, dried fruit, legumes, dairy, chocolate, coffee). *(verify on prod)*
- [ ] **Show K, P and Na in mg,** the unit the limits are typed in. "K 2 / 2 g" hides 1.95 vs 2.0. The phosphorus limit re-displays as "800.0".
- [ ] **K and P per exchange portion,** so a low-potassium fruit list can be built from the exchange lists.
- [ ] **CKD limit line crammed into the day cell** on the print ("Πρωτ. 1 g (0,01 g/kg) / 46–51 g / Na ≥ 0 / 2,3 g (1 τρόφιμο χωρίς στοιχεία)"). Put the limit in the row label ("Πρωτ. ≤ 51 g · Na < 2,3 g") and the per-day value in the cell, `crit` when over.
- [ ] **CKD details:**
  - protein g/kg uses actual weight (84.6 kg, BMI 28.6), with no adjusted or ideal-weight option;
  - the file lists metformin but no diabetes condition, so the 0.6–0.8 g/kg suggestion isn't offered (suggest it when a diabetes drug is listed);
  - the energy target equals TDEE, with no 25–35 kcal/kg hint;
  - Na totals exclude cooking salt; say so.
- [ ] **A child's age is in whole years** (no date of birth on the intake), so at 10y11m the z-score is computed as at 10y0m. Take the date of birth.
- [ ] **The soft-avoid note matches food words inside a whole sentence**, with no way to see which words became foods ("Υδατάνθρακες μοιρασμένοι σε 3 γεύματα" sits in the same note). Show the parsed foods as chips. The toast says "Το χυμός πορτοκαλιού…" (wrong article).
- [ ] **The AI failure lists only the allergy as a constraint.** It doesn't show the soft-avoid note or the target, so it's unclear whether they were applied. List every constraint the run had.
- [ ] **The AI panel for a child offers "Δημιουργία"** and explains the kcal-target rule only after the click. Disable it with the reason shown up front.

### 9-I · Research — M · extends 8-K
- [ ] **Greek queries return nothing** ("φυτικές ίνες").
- [ ] **"fibre" returns nothing while "fiber" returns 8.** The fibrin correction is gone (8-K), but the synonym isn't handled.
- [ ] **Relevance is weak.** The UC list leads with azathioprine, upadacitinib and mirikizumab drug trials, endometriosis and male reproductive health. Most "findings" are methods trivia ("Stool samples were analyzed by 16s rRNA sequencing"); 820 of 1,141 are unverified. Rank diet-related, verified findings first. *(partly data: only 3 conditions have research locally, none CKD or GDM)*

### 9-J · Consistency and wording — S–M · extends 7-F, 7-G, 7-L
- [ ] **One macro and number format.** The Plan grid uses English "P 20 · C 8 · F 4"; print and planning tab "Πρωτ. / Υδατ. / Λίπος"; meal dialog "Π 14 g · Υ 6 g · Λ 8 g"; client calendar "2.8g". One formatter: Π · Υ · Λ with "g" and a Greek comma.
- [ ] **One duration format:** "15 min" / "60 min" → "15′" or "15 λεπτά" everywhere.
- [ ] **The appointment hour select shows "09:00"** beside a minutes select ":15", reading as "09:00:15". Show "09".
- [ ] **"+ Νέο" appointment doesn't fill the title from the service** (7-J, re-confirmed); the placeholder "Αρχική συνεδρία" looks like a value. Cancel is "Κλείσιμο" here and "Ακύρωση" in the visit modal.
- [ ] **The account page leaves the workspace frame** (`/users/settings` from the sidebar's "Λογαριασμός"): no sidebar, the consumer font, filled-beige inputs. The cookie banner showed again for an account that had already accepted. Render it in the workspace layout for nutritionists, and check why consent isn't seen on that layout.
- [ ] **Earnings:**
  - the charts are still VegaLite (default teal, rotated labels, "⋯" menus, weak axis contrast in dark; front-end debt);
  - Today's "Καθαρά έσοδα" doesn't name its period, while Earnings says "Καθαρά κέρδη · Αυτόν τον μήνα" — one word (έσοδα), period stated;
  - "Πληρώθηκε" is a fifth button colour (filled basil), repeated four times;
  - the unpaid-session amount isn't prefilled from the service price (8-K, re-confirmed by the designer; the persona saw it prefilled on the appointment form — check both paths).
- [ ] **Terminology:**
  - "διατροφολόγος" on the client side and landing, "διαιτολόγο-διατροφολόγο" in the directory, "Clinical Dietitian" on the profile. Follow the profile's stated title on client surfaces (7-F's rule).
  - "Ξεκινήστε το ιατρείο σας" (a doctor's practice) while the headline says "γραφείο". Use "γραφείο".
- [ ] **Slash forms remain:** "Ο/Η πελάτης: …", "του/της Sarah Murphy", "Υπενθύμιση στον/στην πελάτη". Use the file's sex, or rephrase without an article.
- [ ] **Free-text English on the Greek print:** "ακτινίδιο · kiwi", "Anaphylaxis · carries an EpiPen" (8-J, still open).
- [ ] **Phone "Περισσότερα"** opens the same full drawer as the hamburger; two controls do one thing.
- [ ] **The profile editor links "Πληρωμές"**, but the nav item is "Υπηρεσίες & πληρωμές" (7-G).
- [ ] **Profile-editor topic and language chips** are 44 px but still show a 16 px checkbox inside; the "Δημόσιο" switch is a 16 px checkbox in a pill (7-H/7-K).

### 9-K · Re-confirmed open, no new build
These are already listed; the round re-confirmed them. Build them where they are:
- **8-I:** the phone day total says "Χωρίς γεύματα" under four draft meals (and the phone day strip has no dot for draft days); past-day meal dialogs look editable, with the filled orange "Συνταγή (1)" segment and "μερίδες που τρώγονται".
- **8-J:** the AI-draft panel is inline with no Cancel; a failed-run banner stays underneath it and shows on weeks it doesn't belong to; the brief is wiped on submit.
- **8-K:**
  - past appointments carry no status or modality ("Συνεδρία · 8 Δεκ 2026 · 10:00");
  - creating a client stays on the list, and saving an appointment stays on today.
- **7-J:**
  - "Σύνδεση Google Calendar" is still in the Schedule header;
  - the phone Schedule still defaults to the Day view.
- **7-K:**
  - Services & payments leads with Stripe, and the free intro appears twice;
  - "Κράτηση" vs "Κλείστε ραντεβού";
  - no gap prompts for topics, languages or online.
- **7-L:**
  - Today's "5 από 6 ολοκληρώθηκαν" doesn't name the missing step;
  - Clients shows "Δεν έχει συνδεθεί ακόμη" on 6 of 7 rows;
  - the client-file upcoming list duplicates the session banner;
  - "Εκτυπώσιμος φάκελος →" appears twice on Record;
  - Messages has no unread styling.

### 9-L · Review setup (not code) — S
- [ ] **One practice account can't host two reviewers in two languages.** The designer skipped the English pass so as not to flip the persona's screens. Seed a second demo practice login for the designer (extends 7-M / 8-L).
- [ ] **The only connected client was off-limits for writes**, so "Send to client" wasn't tested end to end. Seed a second connected demo client, with a name, that reviewers may write to.
- [ ] **Data left in the local dev DB by this round:**
  - **Client 83 "Ελένη Σ. (ΔΚ)":**
    - intake, GDM condition, nut allergy, a soft-avoid note, visit 1, kcal target 1900, an exchange plan;
    - meals 14–18 Dec;
    - a **failed** AI draft for 21–27 Dec, left on the Plan.
  - **Client 81:** renal limits (protein 0.6–0.8 g/kg, Na 2300, K 2000, P 800 mg) and meals on 15 Dec.
  - **Appointment 62:** booked as user 79, accepted, moved to 16 Dec, online.
  - **Client 79:** two reported allergies confirmed on the file.
  - **Appointment 63:** client 80, 17 Dec, online, with a €45.50 bank-transfer payment.
  - **One saved research note.**

---

## Phase 10 — Review round 8 (2026-12-11)

> **Where this came from.** An eighth review on 2026-12-11 against master `d26eebeb5`
> (9-B..9-E and 9-A steps 1–5), served from a separate worktree with Oban off. Round 7's
> findings were never filed as a phase; they are re-checked here and folded in. Two reviewers:
> - **A clinical dietitian persona** (Athens; T2D, GDM, PCOS, IBS, CKD, some children). Worked
>   a practice day in Greek, planned and **sent** a GDM day to client 79, then logged in as her.
>   Checked the clinical numbers by hand.
> - **A product designer.** Workspace, print and client screens at 1440 and 390 px, light and
>   dark, Greek only.
>
> **Verdict (both):** "not yet, but very close". The persona would start a trial now and pay
> once the GDM exchange sheet and the pregnancy handout are right.
>
> **What now holds** (checked by hand):
> - **Pregnancy:**
>   - a GDM diagnosis switches pregnancy mode on;
>   - pre-pregnancy BMI 24,9 is "Φυσιολογικό";
>   - IOM 2009 "5–8,5 kg" at week 26;
>   - "TDEE 2056 + 340";
>   - the below-need warning ("Στην εγκυμοσύνη δεν συνιστάται ενεργειακό έλλειμμα").
> - **Send:** preview plus one primary button.
> - **Client side:** the client sees next week once it's sent, with online/in-person marked.
> - **Questionnaire:** the count is honest.
> - **Hand planning in Greek:** milk, lentils and greens are found, the Greek name is kept, and grams are the default.
> - **One kcal figure:** client 79's day came to 1938 kcal, the same on grid, print, send preview, client hub, client calendar and client PDF.
>
> **What stops payment:**
> - the clinician's limit line prints on the client's paper (10-A);
> - the GDM exchange sheet prints a kcal range its own grams don't add up to (10-B);
> - pregnancy handouts carry no food-safety advice (10-A);
> - the food data has wrong values (10-E).
>
> **Still open from Phase 9, re-confirmed** (build there, not here):
> - **9-F:** the client is shown by email, now also in the Send dialog title and the handout header; at 390 px the Plan title overflows.
> - **9-G / 8-H:** the Plan tab is one line and now misleading (see 10-D).
> - **9-H:** GDM self-monitoring glucose is still in the visit's free text.
> - **9-I:** research still lists only three English rare conditions.
> - **9-J:** macro labels, Earnings, the appointment dialog and slash forms.
> - **Phase 4:** no myDATA receipts.
> - **9-A step 7:** the bedtime slot (built on its own branch; not on the reviewed build).
>
> Groups are in build order, one branch each from `origin/master` (`nutritionist-p10-<letter>`).
> The full reports and screenshots were left in that session's scratchpad (not in the repo).

### 10-A · Nothing clinical on the client's paper — S · blocker · extends 9-D · ✅ (branch `nutritionist-p10-a`)
- [x] **The limit line prints on the client's handout.** "⚠ Υδατ. 8 g / τουλάχιστον 175 g" (client 79, Thu 10 Dec) shows in red on `/nutritionist/clients/79/plan/print`. It also shows on the client's own `/el/my-nutritionist/plan` print. A GDM patient reads "at least 175 g carbohydrate", or "your plan is wrong", with no context. ✅
  - Cause: `plan_print.ex:302-313` renders `@limit_days` with no `@viewer` check and no `print:hidden`.
  - Fix: show it only for `@viewer == :professional`, and keep it off the paper (`print:hidden`). Add a screen-only banner above the sheet: "1 ημέρα εκτός ορίων — ελέγξτε πριν την εκτύπωση".
- [x] **A no-login client's print still carries the allergy mark.** Client 80 has no account, so the PDF *is* her plan, and it prints "Γάλα 2% — 250 γραμμάρια ⚠ Αλλεργία ή τρόφιμο προς αποφυγή: Λακτόζη" (`/nutritionist/clients/80/plan/print?week=2026-12-14`). 9-D kept marks off the client's own copy. The nutritionist's print is what such a client takes home, so apply the same rule there (or give the print a "copy for the client" mode). Lactose was listed as an avoid but neither blocked print nor was hidden. ✅
- [x] **Pregnancy handouts have no food-safety section.** Neither 79's nor 83's print mentions listeria (deli meats, soft cheeses), raw eggs/fish/meat, liver (vitamin A) or caffeine. 83's exchange list still offers "Γαλοπούλα, φέτες — 45 g". ✅
  - Add a fixed Greek/English "Ασφάλεια τροφίμων στην εγκυμοσύνη" block to the print and the client hub in pregnancy mode, written from EFSA / ΕΦΕΤ guidance.
  - In pregnancy, mark or drop deli meats in the exchange lists.
- [x] **The printable record** (`/nutritionist/records/:id`): ✅
  - has no space between number and unit ("32έτη", "165cm", "78,5kg", "2396kcal");
  - prints "Στόχος 1900kcal" with no below-need note, although the Overview warns.

### 10-B · One exchange-plan number, allocated to meals — M · blocker · extends 8-H · ✅ mostly (branch `nutritionist-p10-b`)
- [x] **The GDM exchange print contradicts itself.** For client 83 there are four figures for the same plan: ✅
  - **Print:** "1710–2090 kcal την ημέρα · Υδατ. 194 g · Πρωτ. 80 g · Λίπος 52 g". The grams work out to ~1564 kcal.
  - **Exchange editor:** "1530 kcal … εκτός εύρους".
  - **Client view:** "Περίπου 1530 kcal την ημέρα".
  - **Need:** "2396 kcal".

  Fix: print the kcal computed from the counts (the same number as the client view). The range stays a clinician-only screen note. When the counts sit more than 10% outside the range or the pregnancy need, flag it on the Exchanges panel: "Τα ισοδύναμα δίνουν ~1550 kcal — 2396 οι ανάγκες".
- [x] **Daily exchanges aren't given to any meal.** On `prm80`, Φρούτα 3, Λαχανικά 5, Άπαχο κρέας 6 and Λιπαρά 7 per day have "–" in every meal column, and the Πρωινό σνακ column is missing. ✅ *(daily counts only + screen note; fully split shows every meal column)*
  - Either block print with "3 ομάδες δεν έχουν μοιραστεί σε γεύματα",
  - or drop the per-meal columns when allocation is incomplete.
- [x] **An almost-empty week prints with no check.** Client 80's whole week holds two ~150 kcal snacks. Add a screen-only pre-flight before print, as Send has: "5 ημέρες χωρίς γεύματα — εκτύπωση μόνο των ισοδυνάμων;". ✅
- [ ] **No carbohydrate per meal for GDM.** Day totals and the floor are there, but the nutritionist can't see that a breakfast holds ~57 g, and there's no upper limit or distribution. For the GDM phase: ◐ *(carbs per meal on grid and print; a per-meal carb target and the "3+3" note are not built)*
  - show carbs per meal in the grid and print;
  - allow a per-meal carb target (breakfast lowest);
  - show "3+3" against the bedtime slot (9-A step 7).

### 10-C · Pregnancy and GDM: one fact, everywhere — M · extends 9-A · ✅ (branch `nutritionist-p10-c`)
- [x] **GDM is recorded three ways for client 79:** ✅ *(ticking the intake box links O24.4; the phase is offered whenever GDM shows)*
  - the header chip and Pregnancy card say "Διαβήτης κύησης" (intake box);
  - Φάκελος says "ΠΑΘΗΣΕΙΣ ΥΓΕΙΑΣ: Δεν έχει καταγραφεί ακόμη τίποτα" with phase "Καμία";
  - the clients list shows "—".

  Client 83 (condition linked) is offered "Εφαρμογή φάσης διαβήτη κύησης"; 79 isn't. Make the intake box and the O24.4 link one fact: ticking the box links the condition, or offers to. Offer the phase whenever pregnancy mode plus GDM is on.
- [x] **The IOM band is in the legend but never drawn.** With one reading, `measurement_chart.ex:513-541` builds a zero-width polygon (`d0 == d1`). The y-range (75,6–81,4) also clips the band (~73–76,5), with no edge note. ✅ *(drawn across the plot for one date, included in the y-range; the one-reading KPI line is not built)*
  - With fewer than two readings, show a KPI line instead of the chart: "78,5 kg · IOM για την 26η εβδ.: 73–76,5 kg · πάνω κατά 2 kg".
  - Otherwise widen the band to ±2 weeks around the readings and include it in the y-range.
  - Hide the legend item when nothing is drawn.
- [x] **Current BMI still shows in pregnancy:** the KPI tile "BMI 28,8 πρώτη μέτρηση" and the visit line "BMI 28,8". Hide them, or show the pre-pregnancy BMI. ✅
- [x] **"Τύπος στόχου Απώλεια βάρους" is still listed** under the warning that says weight loss isn't a goal in pregnancy (client 79). Show "Απώλεια βάρους → εγκυμοσύνη", or strike it through. The "ΣΤΟΧΟΣ — Ορίστε στόχο" card beside "1900 kcal στόχος" uses "στόχος" for two things. ✅
- [x] **A soft-avoided food has no mark on the grid.** Client 83's note says "όχι χυμοί, μέλι, ζάχαρη", yet "χυμός πορτοκαλιού 200 γραμμάρια" sits on 14 Dec unflagged. Only the walnut allergy is flagged. Fix: ✅
  - mark soft-avoid matches with a quiet amber tag (not the red allergy style);
  - list them in the send and print pre-flight.
- [ ] **The questionnaire diagnosis question** asks "Έχετε διαγνωστεί με ΣΠΩ, διαβήτη ή ινσουλινοαντίσταση;" but offers only "ΣΠΩ / Διαβήτης τύπου 2". Add gestational diabetes and insulin resistance (data step for existing snapshots, as 9-A step 5). — *not code: the demo practice wrote that question (`onboarding_questions` 121, nutritionist 75); the practice adds the options in its questionnaire editor.*
- [x] **The child's EER uses the normal-weight equation** for an obese child (client 82: "2281 kcal EER"). Use the IOM 2005 overweight equations when BMI-for-age is ≥ +2 z, or say which equation was used. ✅ *(IOM 2005 overweight equation above +1 z, IOM's own cut-off)*

### 10-D · One week, one status, one clock — M · extends 8-H / 9-G, 8-J · ✅ (branch `nutritionist-p10-d`)
- [x] **Overview and Plan disagree after two visits on the same day.** After visit 6 (78,6 kg), client 80's Overview reads "Εύρος πλάνου 1634–1839". The Plan tab, Plan page and print still say "1643–1849", from visit 5 (79,4 kg) of the same date. Pick the latest visit by `inserted_at` (or visit number) in every reader, not by date alone. ✅
- [x] **A failed AI draft shows on every week.** Client 83's "Το προσχέδιο AI δεν ολοκληρώθηκε" (for 21–27 Dec) shows on 7–13 and 14–20 Dec too. On the Plan tab it reads as if *this* week failed. Scope it to its week. ✅
- [ ] **Notices stack above the grid:** the failed draft, no account, and the avoid warning, which fill the first screen at 390. Merge them into one status strip. ✅ *(one status strip; details fold under one line each)*
- [x] **The AI failure lists only "Ξηροί καρποί"** as a constraint. List every constraint the run had: the GDM note, the phase, the kcal target. The AI panel names the phase but not the kcal range it will aim for. ✅
- [x] **"Προβολή ως πελάτης" shows other times than the client sees.** The client view says "11:00" and the message "09:35"; the client's hub says "13:00 EET · Διαδικτυακά" and "11:35". The client view also omits "Διαδικτυακά". Fix: ✅ *(client view on the client's clock, with "Online"; Today, the session ribbon and booking requests name the client's time when it differs)*
  - render the client view in the client's zone, with the hub's appointment component;
  - in the nutritionist's own lists, name the zone when the client's differs.

### 10-E · Food data you can plan with — M · mostly data, verify on prod first · ✅ mostly (branch `nutritionist-p10-e`)
- [x] **Fat is 0 g on everyday foods** in the ingredient search: ✅ *(the hierarchy builder dropped a total fat with no fatty-acid rows — 117 foods on dev; stored meals and recipes need the recalculation after deploy)*
  - "κοτόπουλο μπούτι 130 kcal · Λ 0 g";
  - "Κοτόπουλο φτερό, με δέρμα, ωμό 173 kcal · Λ 0 g";
  - "μηρός κοτόπουλου με πέτσα 193 kcal · Λ 0 g";
  - "κρόκος αυγού 334 kcal · Λ 0 g" (real ≈ 27 g);
  - "βρώμη 379 kcal · Λ 0 g" (real ≈ 7 g; noted in 9-C as data).

  Fat and saturated-fat totals are understated for T2D and CKD clients. Audit: an ingredient with kcal ≫ 4·P + 4·C has missing fat. Find which nutrient row is missing (likely a USDA "Total lipid" id mismatch) and fix it at import. Add a sweep that flags kcal vs 4/4/9 mismatches over 15%.
- [x] **Raw and cooked share one name:** ✅ *(qualifier from the USDA name; identical names offered once)*
  - "ρύζι λευκό μακρύκοκκο" appears at both 370 and 130 kcal; 150 g of the wrong one is 555 kcal instead of 195;
  - "πορτοκάλι" appears ×3 and "μήλο" ×2.

  Add "ωμό / μαγειρεμένο" (or the USDA distinguishing word) to the curated Greek name, or merge the duplicates.
- [ ] **Search details:** ◐ *(🧂 fixed; first letter capitalised; olive oil and butter map to USDA records with energy; USDA foods with no energy hidden. Not done: the "3 5%" rendering, τραχανάς (⚑ deferred by decision 2026-12-11: no hand-made τραχανάς is published until real nutrient values are sourced), feta ranking re-check)*
  - "Γάλα πλήρες 3 5%" loses its comma, and "5%" renders smaller;
  - "φέτα" lists three "ζαμπόν χοιρινό φέτα" before "Τυρί φέτα" (rank the whole-word noun first);
  - "τραχανάς" finds nothing (9-C noted it's not in USDA; add it by hand);
  - "Ελαιόλαδο έξτρα παρθένο" has no nutrition line;
  - "Ραδίκια βραστά" still has a 🧂 icon;
  - curated names mix lower and upper case ("βρώμη", "μήλο" next to "Γιαούρτι στραγγιστό 2%"). Capitalise the first letter in display.
- [ ] **Liquids in grams:** "Γάλα 1% — 250 γραμμάρια" and "1 ποτήρι (250 g)". The meal dialog defaults milk to "100 γραμμάρια". Use ml for liquids (open as a polish item since Phase 8). ◐ *(a drink starts in ml when it has an ml unit; dev milk has none until "Generate derived portions" runs)*
- [ ] **No Greek dishes in recipe search on the dev server:** φακές, φασολάδα, γεμιστά, μουσακάς, σπανακόπιτα, ρεβύθια and others return "Δεν βρέθηκε τίποτα"; only American dishes come back. Prod has the 77 reference dishes (6-B). Seed them into dev (extends 9-L), and confirm prod search finds them by Greek name. — *dev data, not code*

### 10-F · A search box that survives phone keyboards — S · extends 9-C · ✅ (branch `nutritionist-p10-f`)
- [x] **Typed text is lost under text-only input** (IME / Android-style: input events with no keydown). The ingredient search box ends empty and focus goes to BODY. With full key events it works. Cause (traced twice): `select_component_deep.ex:173` makes a new `unique_id` on every `update/2`, so the re-render after `validate` replaces the input. ✅ *(the id is set once; the box searches on `phx-change` (input events), not `phx-keyup`, which composing keyboards don't send. Still to do: a check on a real Android phone with Gboard Greek)*
  - Assign the id once in `mount/1`.
  - Test on an Android phone with Gboard Greek.
  - Longer term: an inline combobox instead of a modal on a modal.

### 10-G · Smaller fixes — S each
- [ ] **The client calendar uses a decimal point** again: "P 120.9 · C 261.8 · F 46.9" (`/el/calendar`, Mon 14). 9-E fixed the per-meal numbers but not the day total.
- [ ] **English leaks:**
  - the client calendar button "Προσθήκη γεύματος για **Friday**";
  - the print header "Clinical Dietitian" (seed profile; follow the profile's title, 9-J);
  - the meal-dialog URL `/plan/2026-12-14/Meal`;
  - "Follow-up" titles in Today.
- [ ] **Phone: the client file scrolls sideways** (506 px at 390). The "Γενική σημείωση" select sizes to its longest option. Fix with `w-full sm:w-auto max-w-full` at `food_preferences_components.ex:617`.
- [ ] **Plan cells cut off the kcal** at 1440 ("200 γραμμάρια · …", "Φακές βρασμέ…"). Put kcal on its own line, and use "g" in the grid.
- [ ] **An empty "ΗΜΕΡΗΣΙΑ ΟΡΙΑ" row** shows on a week with no meals. Hide it.
- [ ] **The send preview and the client hub's plan card show no quantities**, only food names. The preview also doesn't mention a day that is out of range ("107 kcal κάτω", "Υδατ. 8 g / τουλάχιστον 175 g"). Add both; the preview has no message field.
- [ ] **The client hub has three filled buttons on one screen** ("Λήψη PDF", "Προσθήκη προτιμήσεων", cookie "Αποδοχή"). Make "Λήψη PDF" an outline button. The hub also repeats the questionnaire count ("Απαντήσατε 4 από 28" and "4 από 28 απαντημένες").
- [ ] **"Επόμενα βήματα" is "—"** for client 79 (no visit, no name, no target), though the header's state-driven primary now works. Fill it from the same state list (9-F third bullet).
- [ ] **The free 15′ intro is listed as an unpaid session** ("Δωρεάν γνωριμία 15′" with an amount field, "0,00"). Leave 0 € sessions out of "Απλήρωτες συνεδρίες".
- [ ] **Today's "Χρειάζεται την προσοχή σας"** lists only AI drafts. Add unpaid sessions and unanswered client messages.
- [ ] **The appointment dialog:**
  - opens in edit mode with four mixed buttons;
  - offers "Πληρωμή / Πληρώθηκε" on a future session;
  - titles a client's booking "Συνεδρία με Sarah Murphy", the nutritionist's own name (9-F second bullet).

### 10-H · Review setup (not code) — S
- [ ] **Data left in the local dev DB by this round:**
  - **Client 80:** visit #6 on 11 Dec (78,6 kg, 35,5 %, waist 91, hip 108, BP 124/80). It is the second visit that date, and causes 10-D's first item.
  - **Client 79:** Mon 14 Dec filled with 5 meals (GDM day, 1938 kcal), and that week **sent** to the client.
  - **Client 83:** the gestational-diabetes phase applied (was "Καμία").
- [ ] **One practice account still hosts both reviewers** (9-L). The English pass was skipped again.

## Phase 11 — Review round 9 (2026-12-11)

> **Where this came from.** A ninth review on 2026-12-11 against master `721de8385`
> (10-A..10-E), served from a separate worktree with Oban off. Two reviewers:
> - **A clinical dietitian persona** (Athens; T2D, GDM, PCOS, IBS, CKD, some children). Worked
>   a practice day in Greek: hand-planned a six-meal GDM day for client 83 and a weight-loss day
>   for client 80, copied a day and **re-sent** client 79's week, then logged in as 79. Checked
>   the clinical numbers by hand.
> - **A product designer.** Walked the core jobs at 1440 and 390 px, light and dark, Greek only.
>   Created test client 84 and hand-planned one item for it.
>
> **Verdict:**
> - **Persona: "yes, I'd pay now"** for GDM, weight-loss and T2D clients. That's the first yes.
>   She'd hold back on CKD clients and on clients without a login until 11-A and 11-B are done.
> - **Designer: "not yet, closer".** The client's paper is now safe for allergies and limits,
>   but the build wouldn't pass a design review for a paid launch.
>
> **What now holds** (checked by hand):
> - **Pregnancy:**
>   - pre-pregnancy BMI 24,9 is normal;
>   - IOM 5–8,5 kg at week 26;
>   - Mifflin 1495 → TDEE 2056 → +340 = 2396;
>   - the IOM band is drawn, and there's no current-BMI tile;
>   - the goal reads "Απώλεια βάρους → εγκυμοσύνη".
> - **The child's EER** names the IOM 2005 overweight equation (2409 kcal, reproduced to within 2 kcal).
> - **CKD:** the phase pre-fills the KDOQI limits.
> - **GDM planning:** a hand-planned GDM day's per-meal carbs (23/30/67/24/49/26 g) match the grid to the gram.
> - **Paper:**
>   - nothing clinical prints on the client's copy;
>   - the pre-flight blocks allergens ("Αφαίρεση και εκτύπωση") and lists soft-avoids, out-of-range days and empty days;
>   - the pregnancy food-safety block is on the print and the hub, and deli turkey drops out of the exchange list.
> - **Exchanges:** one figure (1530) on the panel, print and client view; the range is screen-only; unallocated groups fold to a daily table.
> - **One number everywhere:** client 80's 1634–1839 is the same on Overview, Plan and print. Client 79's 1938 kcal days are the same on hub, calendar and PDF.
> - **Food data in search:** fat is right (chicken thigh, egg yolk, oats, olive oil); raw and cooked rice are split; "Φέτα" ranks first.
> - **Clocks:** View as client, the hub and Today all show the client's clock.
> - **Status:** a failed AI draft shows only on its own week, and the notices fold into one strip.
> - **Speed:** a new client can be hand-planned in about 30 s.
>
> **Landed on master after the reviewed build (re-check next round, not reviewed here):**
> - 10-F, the search id;
> - client vitamin & mineral limits and the nutritionist's focus nutrients;
> - the PubMed research library;
> - dismissable client allergy answers.
>
> **Still open from Phase 10, re-confirmed** (build there, not here):
> - **10-B:** no per-meal carb target (moved to 11-B).
> - **10-E:**
>   - "Γάλα πλήρες 3 5%";
>   - τραχανάς (deferred);
>   - milk opens in grams ("Γάλα 1% — 250 γραμμάρια").
> - **10-G:** every item, re-seen by both reviewers. The client-calendar decimals and "Friday", phone overflow, Today/attention, the appointment dialog, the hub buttons and the free intro under unpaid are all **extended below** in 11-E, 11-F and 11-G. Build them there and tick both.
> - **9-F:** the client is still shown by email (11-D finishes it).
> - **9-H, 9-I, 9-J;** Phase 4 myDATA.
>
> Groups are in build order, one branch each from `origin/master` (`nutritionist-p11-<letter>`).
> The full reports and screenshots were left in that session's scratchpad (not in the repo).

### 11-A · Intolerances in the print pre-flight — S · blocker · extends 10-A
- [ ] **An intolerance food prints on a no-login client's plan with no warning.** Both reviewers found it.
  - On `/nutritionist/clients/80/plan/print?week=2026-12-14`, client 80's sheet says "Αλλεργίες και δυσανεξίες: … Δυσανεξία: Λακτόζη", then "Γάλα 2% — 250 γραμμάρια".
  - On screen the ⚠ shows. On paper it is (rightly, after 10-A) hidden.
  - But the pre-flight lists soft-avoids and empty days, and **not** intolerances. Intolerances are the only class that neither blocks the print nor shows before it, and client 80 has no account, so the PDF is her whole plan.
  - Fix: in `plan_print.ex:571-598`, collect marks whose codes are all intolerances, the way `blocked` collects allergens. List them in the amber box beside `@soft_avoid` (`plan_print.ex:290`): "Στη λίστα δυσανεξιών: Δευ 14 Δεκ · Γάλα 2% (λακτόζη)".
  - Offer "Αφαίρεση και εκτύπωση", and where one exists a swap ("Γάλα χωρίς λακτόζη").
  - Keep 7-B's low-lactose exemption, so a lactose-free food stays silent.
  - Apply the same list to the Send preview.
- [ ] **The print preview turns dark in dark mode.** A preview of paper should stay light.
- [ ] **The print page is 609 px wide at 390** (the exchange table). Clients open it on a phone. Wrap the table in `overflow-x-auto`.

### 11-B · The GDM exchange plan, 3+3 — M · extends 10-B
- [ ] **The exchange editor and the exchange print have no "Πριν τον ύπνο" column.** The GDM Plan grid has the bedtime row (`/nutritionist/clients/83/plan/2026-12-14?exchanges=1`), but the columns stop at Βραδινό, so a 3+3 plan's bedtime starch or milk can't be allocated. Show the bedtime column whenever the slot is on, on the panel and the print.
- [ ] **A per-meal carbohydrate target** (carried over from 10-B). Allow a target per meal with breakfast lowest, show it against the per-meal "Υ … g", and show "3+3" against the bedtime slot.
- [ ] **The exchange kcal doesn't match its own grams:**
  - client 83 prints "Περίπου 1530 kcal · Υδατ. 194 g · Πρωτ. 80 g · Λίπος 52 g", but 4/4/9 gives 1564;
  - client 80 prints "1690" against 1728.

  Clinicians check this by hand. Compute the kcal as 4/4/9 from the printed grams, or print the grams that give the kcal. The panel, print and client view keep one figure.

### 11-C · Food tags that hit the right food — S–M · extends 10-C
- [ ] **The soft-avoid tag fires on the wrong foods.** Client 83's only note is "Διαβήτης κύησης: όχι χυμοί, μέλι, ζάχαρη. Υδατάνθρακες μοιρασμένοι σε 3 γεύματα + 3 σνακ.", yet a whole "πορτοκάλι" (Sat 19 Dec) is tagged "προς αποφυγή", and the print pre-flight repeats it. Whole fruit is advised in GDM, and false tags teach the nutritionist to ignore the tag.
  - Cause: `client_food_notes.ex:78-91` (`typed_words/1` at :126) makes **every word** of the free text a match term ("διαβήτης", "κύησης", "όχι", "γεύματα", "σνακ"…), plus stems and English catalogue words ("juice", "orange").
  - Fix: take only the listed items after "όχι" or "αποφυγή" (comma-separated), or only the curated `preference_food`, and drop stop-words.
  - Add an English translation only when the stem matches the whole food name.
  - Test: "χυμός πορτοκαλιού" is tagged, "πορτοκάλι" is not.
- [ ] **"χαμηλή λακτόζη" is stamped on non-dairy items in the Plan grid.** On client 80's Tue 15 Dec, "βρώμη", "μήλο" and "Ψωμί ολικής άλεσης" all carry it. It seems to go on every item in a meal that holds yogurt or feta. The print gets it right. Tag per ingredient, not per meal.

### 11-D · Every client has a name, everywhere — M · finishes 9-F
- [ ] **The client is still an email address on the screens that matter:**
  - the Plan H1 "Πλάνο — usability.client@example.com", and the breadcrumb;
  - the Send title "usability.client@example.com: αποστολή αυτής της εβδομάδας;";
  - the handout header;
  - Messages;
  - the appointment list and the dialog's client select.

  The chip, the header primary and the hub prompt ("Πώς σας λένε;") exist. Until a name exists, outward surfaces should say "Πελάτης χωρίς όνομα" (or the email's local part on the nutritionist's own screens), and paper never prints the address. Use one `display_name/1` helper in `client_calendar.ex`, `plan_print.ex`, `messages.ex` and `appointment_calendar.ex`.
- [ ] **At 390 the Plan H1 pushes the page to 402 px.** Add `break-words`.
- [ ] **"Επόμενα βήματα" is still "—"** (clients 79, 81, 82) while the header says "Προσθήκη ονόματος". Fill it from the same state list: name → visit → target → plan. (Also in 10-G; tick both.)
- [ ] **Two GDM chips in the header:** "Διαβήτης κύησης O24.4" and "Διαβήτης κύησης" (79, 83). Hide the intake chip once the condition is linked.
- [ ] **Gender slashes and a grammar bug:**
  - "Τι βλέπει ο/η **ο πελάτης**" and the breadcrumb "Πελάτες › ο πελάτης" (`priv/gettext/el/LC_MESSAGES/default.po:16180`, `client_view.ex:106`);
  - "Ο/Η πελάτης:", "Υπενθύμιση στον/στην πελάτη", "Πείτε στον/στη διατροφολόγο σας";
  - "Αντιγραφή των γευμάτων της Δευτέρα" should be "της Δευτέρας".

  Without a name, write "Τι βλέπει ο πελάτης σας". Extends 9-J's slash forms.

### 11-E · The client's side agrees with the plan — M · extends 10-G
- [ ] **The client calendar:** `/el/calendar/ondate/2026-12-14`, client 79.
  - **The day strip shows meal counts where the dates belong:** "ΔΕΥ 5 · ΤΡΙ 0…", and the 14 appears nowhere, so the client reads "Monday the 5th". Show the date number large and the count as a small badge.
  - **The day total has decimals and English letters:** "P 120.9 · C 261.8 · F 46.9", against "Πρωτ. 121 g · Υδατ. 262 g · Λίπος 47 g" on the print. Round it and use the print's macro formatter (`calendar_live/calendar/reader.ex:389`). This is 10-G's decimals item; tick both.
  - **"Προσθήκη γεύματος για Friday"** (10-G).
  - **English on the page:** the "Optional comment..." placeholder and the "Cookie consent" label.
- [ ] **The hub's "Άνοιγμα ημερολογίου" drops the locale** (`/calendar/…`, not `/el/calendar/…`). Build it with the localized path.
- [ ] **Stored meals carry old nutrient values.** Client 79's Mon 14 and the copied Tue 15 hold the same foods but show "F 47" and "F 50", on the grid and on the client's PDF. This is pre-10-E fat in stored meals.
  - Fix on deploy: press both recalculation buttons on `/professional/maintenance` (see 11-H).
  - Then re-check that copied days agree.
- [ ] **The client hub at 390:**
  - seven filled buttons;
  - "Κλείστε ραντεβού" is filled although a session is booked;
  - Messages and the appointment sit at the very bottom, after food safety and the questionnaire;
  - "Απαντήσατε 4 από 28" and "4 από 28 απαντημένες" both still show.

  Order it: next appointment, plan, messages, then the rest. One filled button. (Extends 10-G.)
- [ ] **The send preview and the hub's plan card show no quantities.** The preview doesn't say a day is below range (1938 against 2045–2499) and has no message field (10-G).
- [ ] **The seed profile shows in English** on the hub and print ("Clinical Dietitian", "Dublin", English bio). Seed the demo practice in Greek (data), and make sure the print follows the profile's title (9-J).

### 11-F · What needs the nutritionist's attention — S–M · extends 10-G
- [ ] **Unanswered client messages show nowhere.** Client 79's "μπορούμε να κλείσουμε ραντεβού αυτή την εβδομάδα;" (10 Dec) is the top row in Μηνύματα, with no unread or unanswered mark. Today doesn't list it, and the clients list has an empty speech-bubble column. An unanswered booking question is lost revenue.
  - Add "Αναπάντητα μηνύματα (1)" to "Χρειάζεται την προσοχή σας" (`dashboard.ex:422-430`), next to unpaid sessions (10-G).
  - Bold the row and add an "Αναπάντητο · 1 ημέρα" chip in `messages.ex`.
- [ ] **Appointment times without the client's clock.** The client file's Ραντεβού card, the appointment list and the dialog show "11:00" only. Today already says "13:00 για τον πελάτη (EET)", so use the same note everywhere.
- [ ] **The appointment dialog** opens in edit mode with filled "Αποθήκευση ραντεβού", red "Ακύρωση ραντεβού", "Κλείσιμο" and green "Πληρώθηκε" on a session five days away (10-G). Open it read-only, and offer payment only once the session has started.
- [ ] **Earnings:**
  - the free intro "0,00" is under "Απλήρωτες συνεδρίες (5)" (10-G);
  - there are five filled green "Πληρώθηκε" buttons;
  - Earnings says "Καθαρά κέρδη" and Today says "Καθαρά έσοδα".

  Leave 0 € out, prefill the service price, use outline buttons and one term ("Καθαρά έσοδα").

### 11-G · Phone layout and focus — S · extends 10-G
- [ ] **Four screens scroll sideways at 390:**
  - client file 506 px (`food_preferences_components.ex:617`: `w-full sm:w-auto max-w-full`);
  - Earnings 448 px (the period switch in `analytics_live.html.heex`: wrap, or a select under `sm`);
  - Φάκελος 395 px ("Επεξεργασία / Νέα αξιολόγηση": `flex-wrap`);
  - print 609 px (11-A).

  Add a test that checks `scrollWidth <= 390` on these pages.
- [ ] **The booking modal truncates the service at 390** ("Πρώτη συνεδ…").
- [ ] **Dialogs return focus to BODY on Esc,** not to the cell or button that opened them. Return focus to the opener (meal, appointment and send dialogs).
- [ ] **Plan cells cut off the kcal** at 1440 ("200 γραμμάρια · …"). Use "g" in the grid and put the kcal on its own line (10-G).
- [ ] **Macro letters are mixed on one screen:**
  - grid cells "Υ 29 g";
  - the totals row "P 52 · C 135 · F 16";
  - search "Π 10 g · Υ 4 g · Λ 2 g";
  - print "Πρωτ. · Υδατ. · Λίπος".

  Use Greek "Π · Υ · Λ" everywhere (`client_calendar.ex` totals, `calendar_live/calendar/editor.ex:800`). Extends 9-J.

### 11-H · Data and deploy steps — S · do with the next deploy
- [ ] **After 10-E is deployed:** press both recalculation buttons on `/professional/maintenance` (logged food and recipes). Until then, two identical days show different fat (11-E).
- [ ] **Old GDM intakes aren't linked to O24.4.** 10-C links the condition only when an intake is saved. Client 79 showed "ΠΑΘΗΣΕΙΣ ΥΓΕΙΑΣ: Δεν έχει καταγραφεί ακόμη τίποτα" and "—" in the clients list until the persona re-saved it unchanged. Add a one-off backfill (a data migration or a Maintenance button) that links O24.4 for every intake with the GDM box ticked.
- [ ] **Food names:**
  - machine Greek: "Ρύζι καστανό, μεσοκόκκορο", "βραχυκόκκορο", "Ηλιακή πατάτα Χαβάης";
  - raw single items with no qualifier: "Ρύζι κοντόσπυρο 358 kcal", "Πατάτα 72 kcal";
  - the generic "Γιαούρτι — 100 g: 50 kcal · Λ 0 g", which reads as a fat-free yogurt.

  Fix the curated names, and mark the raw ones "(ωμό)".
- [ ] **Capitals only in search:** search shows "Μήλο (ωμό)", but the plan, print and client show "μήλο", "πορτοκάλι", "βρώμη", "μαρούλι", "στήθος κοτόπουλου". Capitalise at the display chokepoint the plan and print share.

### 11-I · Smaller fixes — S each
- [ ] **One BMI rounding rule.** Pre-pregnancy BMI rounds down (22,77 → "22,7"), while adult BMI rounds normally (28,87 → "28,9"). The persona hand-calculates with normal rounding.
  - 9-A rounded down on purpose so 24,98 isn't "25,0 Υπέρβαρος". Classify on the unrounded value and display it rounded normally.
  - Decide which; this is the open question from Phase 9.
- [ ] **CKD:**
  - protein per kg uses actual weight (84,6 kg, BMI 28,6). Say which weight is used, or offer adjusted body weight;
  - phosphorus shows "800.0".
- [ ] **Weight chart:**
  - the axis ticks aren't round ("79,2 / 77,5 / 75,8…");
  - the legend lists "αρχική καταγραφή / επίσκεψη" with one point;
  - a single reading still gets a ~600 px chart. Show the KPI line instead (10-C's unbuilt part).
- [ ] **Plan tab:** "Εβδομάδα 7 Δεκ – 13 Δεκ · τίποτα προγραμματισμένο" while next week is full. Show the nearest week with meals and its send state (9-G / 8-H).
- [ ] **The meal dialog:**
  - three filled paprika controls (slot chip, segment, Save);
  - offers "Χωρίς κατηγορία";
  - has a `/plan/…/Meal` URL (10-G).
- [ ] **After creating a client** you stay on the list with a link dialog. Offer "Άνοιγμα φακέλου" or "Ξεκινήστε πλάνο" there.
- [ ] **The public profile says only "Με φυσική παρουσία",** yet client 79 booked "Διαδικτυακά". Show every modality the services offer.
- [ ] **The landing:** "Κρατήστε το δικό σας." with ~250 px of empty space above the eyebrow. In the new-client card, the "Δημιουργία" button sits lower than the input.

### 11-J · Review setup (not code) — S
- [ ] **Data left in the local dev DB by this round:**
  - **Client 79 (professional_clients 17):** the intake was re-saved unchanged, which linked O24.4 (`professional_client_conditions` id 15). Mon 14 Dec was copied to Tue 15 Dec, and the week of 14–20 Dec was **re-sent**.
  - **Client 80:** Tue 15 Dec planned with 5 meals (1664 kcal).
  - **Client 83:** Sat 19 Dec planned with 6 meals, including "Πριν τον ύπνο" (1941 kcal).
  - **New test client 84,** "Δοκιμή R9 (σχεδιαστής)" (no account): one breakfast item on Mon 14 Dec.
  - The maintenance recalculation buttons were **not** pressed on dev.
- [ ] **One practice account still hosts both reviewers** (9-L). The English pass was skipped again. Next round, re-check what landed after `721de8385` (see above).

---

## Front-end debt (pick up alongside Phase 3)

- [ ] Remove Alpine from the workspace (`research_condition.ex:428, 556`, `appointment_calendar.ex:821`, `profile_edit.ex:554`) in favour of `<details>` / `JS.toggle`.
- [ ] Rewrite the analytics charts from VegaLite to server-rendered SVG. `MeasurementChart` takes colours from tokens / `currentColor` and gets a translated `aria-label` (`measurement_chart.ex:27-32, :301, :512, :547-560`).
- [ ] Sidebar unread count assigned on mount and kept live via PubSub, not queried in the layout on every render.
- [ ] Nested `<main>` (`client_detail.ex:1187`); scope `snap-y snap-mandatory` to the landing page only (`root.html.heex:2`).
- [ ] Deprecate the legacy `.button/1` (`absolute right-5`, `core_components.ex:748-777`); `.action` defaults to `type="button"`.

---

## Test-run notes

- Login used: `demo.practice@example.com` / `demo-practice-2026!` (fictional practice, seeded by `scripts/landing/seed_demo_practice.exs`).
- Data the test left in the **local dev** database:
  - client account `usability.client@example.com` (user 79), with a booking request that was accepted;
  - an invite to `maria.k.test@example.com`;
  - visit 7 for Aoife;
  - a measurement logged from an appointment;
  - a draft article;
  - a new onboarding question;
  - a saved research finding and a note.
- The one AI draft run (Oban job 32118, for Liam) failed with `no_plan_submitted` against the 13-recipe local catalogue.
- The end-to-end journey is covered by `apps/mehungry_web/test/mehungry_web/live/nutritionist_live/practice_journey_test.exs`. Extend it as Phase 1 items land (accept + invite, questionnaire sent automatically, notifications).

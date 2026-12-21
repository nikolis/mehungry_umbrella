# Nutritionist Features

The consolidated catalogue of everything the **professional nutritionist** — the
product's primary, paying audience — can do in M3Hungry, and where each feature
lives in the code.

> **Why this audience leads:** M3Hungry is nutritionist-led. The pitch, the
> landing page, and the roadmap all put the professional first; the consumer
> food layer is a top-of-funnel *channel* into nutritionist discovery, not a
> second product. The authoritative statement of purpose, audience, positioning,
> and non-negotiable principles is **[`product_foundation.md`](product_foundation.md)** —
> read it first; every feature below traces back to it. This file is the *how*
> (the shipped surface); `product_foundation.md` is the *why*.

Deeper design docs are linked inline; this page is the index, not a replacement
for them.

---

## Who is a "nutritionist" here

A nutritionist is any user on the **`pro`** subscription tier (€29.90/mo), or the
owner. The gate everywhere is `Mehungry.Subscriptions.nutritionist?/1`
(owner-email OR `tier == "pro"`); `grant_nutritionist/1` comps access without
Stripe. The gated LiveView surface lives under `/nutritionist/**`
(`live_session :nutritionist`, `on_mount: NutritionistAuthLive`), which bounces
non-pros to `/home`. Business model detail: [`subscriptions_billing.md`](subscriptions_billing.md).

## Two faces of the product

| Face | Audience | Chrome |
|---|---|---|
| **Public** — profile, directory, articles | Anyone (SEO-indexed) | consumer layout |
| **Workspace** — `/nutritionist/**` | The pro only | dedicated nutritionist sidebar (`layout_view.ex` `nutritionist_sidebar/1`) |

A logged-in pro now **lands on the workspace dashboard** on login
(`HomePageController.home` branches on `nutritionist?/1` → `/nutritionist`); the
consumer menu also hoists a **"Your practice"** group (Dashboard · Clients ·
Appointments) to the top for pros, on both the desktop sidebar
(`menu/main_menu.html.heex`) and the mobile bar (`menu/mobile_menu.html.heex`).

---

## 1. Get discovered (reach)

- **Public profile** — `/nutritionists/:slug` (`PublicNutritionistLive.Show`):
  photo, specialization, city/region, bio, contact, and a weekly-availability
  **booking wizard** (request → nutritionist accepts → email + `.ics`).
- **Directory** — `/nutritionists` (`PublicNutritionistLive.Index`): SEO
  `ItemList`, city + free-text filter driving local-intent queries
  ("nutritionist Rethymno").
- **Recruitment CTAs** — the public directory, profiles, and the consumer
  proof-engine pages (`/foods`, `/foods/:slug`) carry a
  `nutritionist_recruit_cta` component inviting professionals into the Pro
  pitch (hidden for existing pros).
- **Scientific articles** — `/nutritionists/:slug/articles/:article_slug`
  (public) authored at `/nutritionist/articles` (draft → published, per-paragraph
  images + references to PubMed studies / food species / compounds / diseases).
  See [`professionals/articles.md`](professionals/articles.md).

Design + honest-preview rules (no fabricated metrics): [`professionals/professional_profiles.md`](professionals/professional_profiles.md).
Booking/ICS flow: [`professionals/appointments_booking.md`](professionals/appointments_booking.md).

## 2. Run the practice (workspace)

- **Dashboard ("Today")** — `/nutritionist` (`NutritionistLive.Dashboard`), built
  for the first look of the morning, phone-first, from one core call
  `Professionals.today_overview/2` (in the nutritionist's timezone):
  **Sessions** — accepted appointments today and tomorrow with local times, as
  rows that fit a phone: the client's name (from the file, else the booker's),
  the session named the nutritionist's way (`MehungryWeb.SessionTitle`: a
  title the nutritionist wrote, else the service booked, else "Consultation" —
  never the client-facing "Consultation with <you>" title, which stays in the client's emails; the same name is used
  in the calendar and on the client file), and the actions **Open file** and
  **Log visit** (today's sessions; opens the client file with
  `?log_visit=<appointment id>`, the visit form already linked to that meeting,
  or the note already logged for it) for actual clients, and **Join call** when
  the session has a meeting link — plus the total confirmed ahead (5-E);
  **Needs your attention** — booking requests to answer, AI meal-plan drafts to
  approve (`PlanDrafts.list_pending_for_professional/1`, each linking to the
  draft's week on the client's Plan, 8-H), unread messages per client (to the Messages tab), and
  clients with no visit in over 30 days (or none since joining that long ago);
  then small counts (active clients, pending invitations of both kinds, net
  earnings while payments are on). The sidebar's **Appointments** link carries a
  badge with the number of requests waiting. Above it all, an **activation
  checklist** (create profile → set timezone → publish → first client → draft a
  client's week with AI → turn on two-step login; completed steps marked "Done")
  self-ticks until the practice is set up. It folds to one line ("Set up your practice · 6 of 7
  done", with the next step's link) once at most one step is left or the
  nutritionist pressed **Hide for now** (`Professionals.hide_setup_checklist/1`,
  `professional_profiles.setup_hidden_at`); it opens on a tap (5-E). The last
  step is the advertised feature: it opens the first client's Plan (the
  client list when there is none) and ticks once any client draft exists
  (`PlanDrafts.any_for_professional?/1`). The step after it, last and optional (D-9), is
  **Turn on two-step login** (to `/users/settings#two-factor`; ticks when
  `Accounts.two_factor_enabled?/1`): nobody is forced to use it, but a nutritionist who had
  finished setup sees the checklist again, folded to one line, until they turn it on. The "Net Earnings" tile shows only
  while consultation payments are on. The workspace **sidebar** (worklist 7-G, 2026-12-10; regrouped from 5-K):
  **Today** · **Schedule** (appointments, with the pending-requests badge) › Availability ·
  **Clients** › Invitations · **Messages** (every conversation, newest first, with unread
  counts — `NutritionistLive.Messages`, `/nutritionist/messages`,
  `Professionals.message_threads/1`) · **Research** › My notes · *Plans & tools* (Templates,
  Exchange lists, Questionnaire) · *Practice* (Public page, Articles, Services & payments,
  Earnings). Sub-pages sit indented under their page and the two headings are always open —
  nothing folds away. The footer holds the theme, density and language switches, **Account**
  (`/users/settings`, for every account — Google/Facebook ones too, for two-step login and
  account deletion) and **Consumer site** (was "Back to app"). Every page has **one name**:
  its nav label, its H1 and its `<title>` match (Schedule, not "Appointments"; Clients, not
  "My Clients"; Public page, not "My Professional Profile"; Earnings, not "Analytics" /
  "Earnings & pipeline"), and the client file's tab is **Plan**. Every page uses
  `<.page_header>` (optional `breadcrumbs`, H1, subtitle, actions) in one **left-aligned**
  frame — `max-w-6xl` for wide pages, `max-w-3xl` for forms and reading, never centred.
  The profile editor is two pages: **Public page** (`/nutritionist/profile`) and
  **Availability** (`/nutritionist/availability` — timezone, weekly hours, days off; same
  LiveView, `:availability` action). On a phone a **bottom tab bar** has Today · Schedule ·
  Clients · Messages · More (More opens the sidebar). The entries live in
  `MehungryWeb.NutritionistNav` (`entries/0`, `items/0`, `tabs/0`);
  links are live `navigate`s, and the entry for the current page is marked
  (`aria-current="page"`, paprika bar) from the `:nav_path` that
  `NutritionistAuthLive` assigns on every `handle_params`. On a phone the
  sidebar is a slide-in menu opened from a top app bar that shows the
  section's name (menu button with `aria-expanded`; Esc, the backdrop or ✕
  close it). Pages below an entry show breadcrumbs instead of a "Back"
  link — Clients › Maria › Plan, Research › condition › Paper,
  Articles › title, Templates › name. A client the
  nutritionist created (no login yet) shows "No login yet — created by you"
  in the client-file header, never the internal placeholder address.
- **Clients / records** — `/nutritionist/clients` (`NutritionistLive.Clients`):
  the unified roster, record list, and record editor. A client is a
  nutritionist-owned "patient file" (`ProfessionalClient` + `ClientIntake` +
  `ConsultationNote`) **always linked to a platform `User`**, created by CSV
  import (`DietaryHistory.{CsvParser,Importer}`) or by hand. Per-client calendar
  at `/nutritionist/clients/:id/calendar` (`NutritionistLive.ClientCalendar`):
  saving or deleting a meal closes the dialog with a confirmation ("Meal
  saved." / "Meal deleted.", delete asks first) and pokes the client's open apps;
  an edit link to a meal that no longer exists returns to the calendar with
  "Meal not found." instead of an error page. The week grid
  (`CalendarLive.Calendar.Editor`) shows on every meal card what is eaten and
  its kcal ("0.5 portions · 454 kcal", "30 g · 219 kcal", "leftovers") — each
  item run alone through the day totals' summariser, so a day's cards add up to
  its total — and totals each day as kcal against the client's **calorie range**
  (8-H: one calorie expression, the range, on the client file, the Plan, the
  draft review and the printout — `Professionals.client_calorie_band/2`, the
  `CalorieBand` the AI draft is held to): "in range", "320 kcal under" or
  "80 kcal over" with a thin bar (in range basil, over paprika ▲, under
  neutral) plus rounded "P · C · F" grams; under "Totals" it shows
  "Range 1660–1868 kcal" (a person's own calendar keeps its single target and
  "% of target"), or a
  "Set a calorie target" link to the client file's Overview when there is
  none. A **"Vitamins & minerals"** row under Totals counts each day's low
  nutrients against the client's EFSA reference ("● 3 low"), and a day opens
  its full list with bars in a modal — see
  [`professionals/vitamins_minerals.md`](professionals/vitamins_minerals.md). "Copy last week" (beside "AI draft week") copies the previous week onto
  this one from today on (past days stay read-only), and each day header with
  meals has a "Copy day" button that asks which day to copy onto (today or
  later); onto days that already have meals both ask "fill the gaps" or
  "replace" (the shared `MealPlanModePrompt`, with day wording for a day).
  Both run `History.copy_days/5`. Each meal-row label (Breakfast … Dinner, not
  "Unsorted") has an "Add to several days" button (on phones: "several days" in
  each meal section's header) that opens the meal dialog with the slot fixed and
  a Mon–Sun day picker instead of the slot buttons — past days disabled,
  "Weekdays" / "Every day" shortcuts over the days still open, a dot on days
  that already have that meal. Saving ("Add to 3 days") puts the meal on
  each chosen day next to what is there, recorded as the nutritionist's. On two
  or more days the days form a **group** (`History.MealGroups`,
  `user_meals.meal_group_id`): each day shows a link icon, the meal-row label
  shows "🔗 N" with a list of the slot's groups that week (on phones: chips
  under the section header), and a grouped day opens its group
  (`/nutritionist/clients/:id/calendar/group/:id`, `:edit_group`) — the same
  dialog filled with the group's meal and days, "Update N days", "Delete group"
  (removes the days that haven't happened) and "Ungroup" (back to separate
  meals). A grouped day is changed **only** through its group on this screen
  (single edit, delete and adapt are refused). Past days and days the client
  already marked as eaten are locked (shown with a check) and never rewritten.
  If the client changes a grouped day on their own calendar or in the app, that
  day leaves the group (it becomes their change). "Copy last week" gives copied
  groups a new group of their own; "Copy day" copies an ordinary meal. Route
  `/nutritionist/clients/:id/calendar/:monday/add/:meal_type` (`:add_days`), so
  a reload keeps the slot. Empty slots show "+ add" on hover or keyboard focus (always on touch
  screens). Away from the current week a "This week" button returns to it; a
  week that is over has no "AI draft week" and no add buttons, but its meals
  open in a read-only dialog (a note says the day has passed; no Save, Delete
  or Adapt — the page also refuses those for past days). The meal dialog keeps
  a recipe and an ingredient picked on different tabs (both tabs are always in
  the form; each tab shows its count), shows "≈ N kcal eaten" per recipe row,
  and its recipe search filters as you type (arrow keys / Enter / Escape).
  The page scrolls as one (no inner scroll area). From the `md` width up the roster is a
  table (worklist P2-03): client (avatar, "Not connected yet" / "No file yet") ·
  conditions · last visit · next appointment (clock = requested, check =
  confirmed, in the nutritionist's timezone) · weight with change and sparkline ·
  unread messages · a ⋯ menu; below `md` the same data as cards with an **Open
  file** button. Search by name; sort by next appointment (default), last visit
  or name. The name opens the file; View plan, Printable record, Get their link
  and Remove sit in the ⋯ menu, and Remove asks in a dialog first. The columns
  come from `Professionals.roster_overview/2` (four queries for the whole
  practice; condition names in the workspace language). **One way to add a
  client** (5-D): the **Add client** menu offers *Create a client file* (no
  account needed — plan now, send them their link later), *Invite by email*
  (the Invitations page) and *Import from CSV*; a line under the header counts
  invitations not yet accepted.
- **Plan history (outside review D-5).** Every week sent to a client (an approved
  draft, or "Send to client") is kept as it stood, on the client file's Plan tab
  under "Weeks sent to the client"; a past week can be read and reopened as a draft
  for another week. Only the nutritionist's meals are kept, from December 2026 on —
  see [`professionals/client_records.md`](professionals/client_records.md) § "Plan history".
- **Client identity and connection (5-D).** Every workspace surface (roster,
  client header, client calendar, dashboard, appointments, AI-draft panel,
  printout) names a client by the **full name on their file**, then the
  account's name, then a real email — `MehungryWeb.ClientNames.name/2` over
  `Professionals.client_full_names/1`. The internal `@clients.m3hungry.invalid`
  address of a client with no login is never shown, and no message says the
  client was emailed when they have no real address (`ClientNames.email/1`). The
  client header carries one status: **Connected** (with the email) or **Not
  connected yet — can't see plans or messages** with **Get their link**. A new
  link no longer revokes earlier ones (`Accounts.build_managed_client_claim_token/2`,
  `revoke: false` by default); claiming the account revokes them all, and so do
  **"Sent one to the wrong person? Cancel earlier links"** under the link
  (`regenerate_claim_token(pid, cid, revoke: true)`) and removing the client
  (`Accounts.revoke_claim_tokens/1`). Appointment emails to a client with no real
  address are skipped (`AppointmentMailerWorker`). A disconnected client's file moves to **Past clients**
  (`?view=past`), read-only, where it can be printed or deleted; the client can download a copy
  and ask for deletion (P2-04). See [`professionals/client_records.md`](professionals/client_records.md).
- **Invitations** — `/nutritionist/invitations` (`NutritionistLive.Invitations`):
  invite a client by email **or** by name-search (reaches OAuth users whose only
  email is a synthetic placeholder).
- **Appointments** — `/nutritionist/appointments`
  (`NutritionistLive.AppointmentCalendar`): accept/manage bookings; accepted
  requests send an email + `.ics` invite.
- **Payouts** — Stripe Connect onboarding from the profile editor (authorize /
  capture lifecycle, 5% + €0.50 platform fee, `professional_payments` ledger). See
  [`payments/nutritionist_payments_stripe_connect.md`](../implementation/professionals/payments/nutritionist_payments_stripe_connect.md).
- **Health conditions** — *retired 2026-12-05 (worklist P2-02).* The
  condition→compound advice pages at `/nutritionist/conditions` were unlinked
  and half-built; their LiveViews (`HealthLive`, `ConditionDetailLive`) were
  deleted and the URLs now 301 to Research (`/nutritionist/research[/:id]`,
  `NutritionistRedirectController`). The YMYL boundary still holds: condition
  advice is never public (`product_foundation.md` principle 4).

## 3. Do the busywork (AI leverage)

- **Meal-plan blueprints** — `/nutritionist/blueprints` (`MealBlueprintLive`):
  author reusable meal-plan templates, AI-drafted and nutritionist-approved,
  assignable to clients.
- **AI drafting principle** — AI *drafts*; the nutritionist reviews, adjusts, and
  approves. The assistant never sends advice to a client on its own
  (`product_foundation.md` principle 1). Agents: `AI.Agents.{UserMealPlanAgent,
  NutritionistMealPlanAgent}` — only `NutritionistMealPlanAgent` drafts **for a
  client** (client file "AI Assist" + client calendar "AI draft week"; both ask
  fill-gaps vs replace-week when the week has meals, run as an Oban job, and
  never touch the client's past days). Quotas: Pro tier = 30 AI recipes / 10 own
  meal plans / **40 client meal-plan drafts** per month.
- **Exact nutrition moat** — every recipe/meal is computed from real USDA
  FoodData Central ingredients → full 168-nutrient profile per serving
  (calculated, not estimated). This is the professional-credibility
  differentiator; see `product_foundation.md` → *The differentiator*.

---

## Route map (nutritionist-facing)

| Path | Module | Surface |
|---|---|---|
| `/nutritionist` | `NutritionistLive.Dashboard` | workspace home |
| `/nutritionist/profile` | `NutritionistLive.ProfileEdit` | profile + availability + Stripe |
| `/nutritionist/clients[...]` | `NutritionistLive.{Clients,ClientDetail,ClientCalendar,ClientRecord}` | roster / records / per-client calendar |
| `/nutritionist/invitations` | `NutritionistLive.Invitations` | invite clients (email / name search) |
| `/nutritionist/appointments` | `NutritionistLive.AppointmentCalendar` | bookings |
| `/nutritionist/articles[...]` | `NutritionistLive.{Articles,ArticleEditor}` | authoring |
| `/nutritionist/blueprints[...]` | `MealBlueprintLive.{Index,Editor}` | meal-plan templates |
| `/nutritionist/conditions[...]` | `NutritionistRedirectController` | retired — 301 to `/nutritionist/research[/:id]` |
| `/nutritionists`, `/nutritionists/:slug` | `PublicNutritionistLive.{Index,Show}` | public directory + profile |
| `/nutritionists/:slug/articles/:article_slug` | `PublicNutritionistLive.Article` | public article |
| `/upgrade` | `UpgradeLive.Index` | become Pro |

Domain context: `Mehungry.Professionals` (facade over profiles, invitations,
assignments, appointments, ratings, articles, client records).

## Related docs

- **[`product_foundation.md`](product_foundation.md)** — purpose, audience,
  positioning, and the non-negotiable principles every feature above serves.
- [`professionals/professional_profiles.md`](professionals/professional_profiles.md) — profile + directory + nutritionist-led landing.
- [`professionals/appointments_booking.md`](professionals/appointments_booking.md) — booking + ICS.
- [`professionals/articles.md`](professionals/articles.md) — scientific articles.
- [`professionals/client_records.md`](professionals/client_records.md) — client records / dietary history.
- [`payments/nutritionist_payments_stripe_connect.md`](../implementation/professionals/payments/nutritionist_payments_stripe_connect.md) — payouts.
- [`subscriptions_billing.md`](subscriptions_billing.md) — tiers + quota enforcement.

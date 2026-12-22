# Client Records & Dietary History

How a nutritionist keeps a **client file** (a "patient record" / ΔΙΑΤΡΟΦΟΛΟΓΙΚΟ ΙΣΤΟΡΙΚΟ)
inside m3hungry — the person's identity, a baseline **intake** assessment, and a chronological
timeline of **consultation notes**. Records are created two ways: by **importing** an existing
Google-Sheet CSV export, or **by hand** in-app when onboarding a fresh client. Profiles, booking,
and articles are documented separately in the sibling docs.

> **Localized.** Like the rest of the nutritionist workspace, the client-file editing surfaces and
> timeline render in the nutritionist's language (EN/EL) — the surface is fully `gettext`-wrapped
> and translated. See `docs/implementation/localization.md` ("Done: the nutritionist workspace").

## What this is (and isn't)

A `ProfessionalClient` is **not** the same as a `TutorClientAssignment`. The assignment
(`docs/professionals/professional_profiles.md`, the "My Clients" flow) links a nutritionist to a
registered platform `User` via invitation. A `ProfessionalClient` is a nutritionist-owned file
that **holds the client's PII directly** on top of that link. It **always references a platform
`User`** via `user_id` (**required** — a record is *never headless*); the PII columns carry the
dietary-history detail the bare `User` doesn't.

## Data model (`apps/mehungry/lib/mehungry/professionals/`)

Three schemas, owned by the flat `Professionals` context (migrations `20260904000001..003`):

### `ProfessionalClient` — table `professional_clients`
- `belongs_to :professional, User` (required, the owning nutritionist) and
  `belongs_to :user, User` (**required** — the linked m3hungry account; a record is never
  headless. FK `on_delete: :delete_all` — deleting the user removes the record. Enforced by
  `validate_required` + a `NOT NULL` column, migration `20260920000004`, which also deleted any
  pre-existing headless rows).
- PII: `full_name` (required), `date_of_birth`, `email`, `phone`, `address`, `postal_code`,
  `work_schedule`.
- Recorded allergies (5-B, migration `20261208120000`): `allergens` and `intolerances`
  (`{:array, :string}` of `Food.Allergens` codes, default `[]`) and `allergy_notes` (text) —
  set by `Professionals.set_client_allergies/2`, enforced by every AI draft
  (`Professionals.ClientAllergies`). `allergy_dismissed` (6-A, migration `20261209180000`,
  `{:array, :string}`, default `[]`): the suggestions the nutritionist dismissed
  (`"allergen:nuts"`, `"entry:<text>"`).
- `email` never holds a login-less client's internal `@clients.m3hungry.invalid`
  stand-in: the changeset drops it, and the edit form shows an older one as empty (6-D).
- **Owners are set only on create** (security worklist S1-04): `ProfessionalClient.create_changeset/2`
  is the only changeset that casts `professional_id`/`user_id` (used by `create_client_record/1`
  ← `ensure_client_record/2`, and the CSV importer); the edit `changeset/2` ignores them, so a
  forged id in the client-file form cannot move the file. The same split applies to
  `ConsultationNote` (`professional_client_id`, set by `create_visit` / the appointment form; an
  update derives BMI/BMR from the note's own file) and `Article` (`professional_profile_id`).
- `has_many :intakes`, `has_many :consultation_notes`.
- Visits (`ConsultationNote`) also record **blood pressure** (6-H, migration `20261210110000`):
  `bp_systolic` / `bp_diastolic`, integer mmHg, 60–260 / 30–160 with systolic above diastolic;
  on the visit form (`MehungryWeb.VisitMeasurements`) and in the progress trend
  (`Professionals.measurement_metrics/0`). The **visits list lives on the Record tab**; Overview
  shows the latest visit with "All visits (N)" and "+ New visit". A visit card shows weight and blood
  pressure ("128/84 mmHg") when closed, and every measurement the visit recorded when opened.
- **One file per nutritionist + client** (6-N, migration `20261210090000`): a unique
  index on `(professional_id, user_id)`. The migration merged existing duplicates into
  the newest file (the one every page already read): visits, intakes, food notes,
  condition links and questionnaire answers moved over, empty fields were filled from
  the older file, allergy codes united. The CSV import adds to an existing file (fills
  only its empty fields) instead of creating a second; `ensure_client_record/2` returns
  the winner when two requests create the file at once.
- **`focus_micronutrients`** (string array, NULL = default; migration `20261211230000`):
  the vitamins/minerals the nutritionist watches on the Plan — only these are
  reported as low (`vitamins_minerals.md`).

### `ClientIntake` — table `client_intakes`
A baseline assessment (the intake form filled at the first appointment); `has_many` off the
client keyed by `assessed_on`, so a client can be re-assessed over time.
- **Typed, queryable columns:** `assessed_on`, `height_m`, `weight_kg`, `bmi`,
  `usual_weight_kg`, `ideal_weight_kg`, `adjusted_weight_kg` (floats), `bmr_kcal`, `tdee_kcal`,
  `target_kcal` (ints), `sex`, `activity_level` (strings), `age` (int), `goal`, `goal_type`.
- **Prescribed calorie target (`target_kcal`).** TDEE is an *estimate of expenditure*; when the
  nutritionist chooses to prescribe a different daily intake (a deficit for weight loss, a
  surplus for gain) they record it as `target_kcal`. It is **optional and never auto-filled** —
  nil means "plan to TDEE". Set it inline on the Overview's Energy card (saving it empty clears
  it) or in the intake form; a new assessment carries it forward. Every nutritionist-side surface
  resolves the client's target through one function, `Professionals.client_calorie_target/2`
  (`ClientMealContext.calorie_target/2`): **`target_kcal` → `tdee_kcal` → the client's own
  `UserProfile.daily_calorie_target`** — read by the AI client-plan draft and by the
  nutritionist's client calendar (`/nutritionist/clients/:id/calendar` totals-vs-target), so the
  two can't disagree. On the client's **own** surfaces a prescribed `target_kcal` **overrules —
  never overwrites —** their self-set `daily_calorie_target` for the duration of the
  coordination (`Professionals.effective_calorie_target/2` → `%{kcal, source}`): their
  `/calendar` scores against it and labels it "Target set by your nutritionist", `/api/v1/me`
  exposes it as `effective_calorie_target` + `calorie_target_source`, and the profile form
  explains why their own number isn't the one applied. Only an explicit `target_kcal` overrules
  (an estimated TDEE does not); clearing it, or ending the assignment, restores the client's own
  target untouched.
- **Macro targets (`target_protein_pct` / `target_carbs_pct` / `target_fat_pct`, outside review
  C-8).** Beside the calorie target the nutritionist can set the day's split of protein,
  carbohydrate and fat as **% of energy** — three nullable integers on `client_intakes`. All
  three or none; each 1–98 and the three add up to exactly 100 (`ClientIntake` changeset).
  Edited in the same two places as the calorie target: the Energy card's inline form (one form,
  one save — a wrong sum gets its own message and nothing is saved) and the intake form; a new
  assessment carries them forward. **Grams are never stored**: `Professionals.MacroTargets`
  works them out at the aim of the plan range (4 / 4 / 9 kcal per gram, whole grams), so they
  follow the range when the goal type, the trimester or the TDEE moves. The Energy card shows
  "P 25% · C 45% · F 30%" and "113 · 203 · 60 g at 1800 kcal"; with no range to aim at (no
  target and no TDEE) only the percentages. On the client calendar (Plan) the Totals row shows
  the target grams under the calorie range, and each planned day reads "P 82 / 113", "C 190 /
  203", "F 71 / 60▲": green within ±10% of the target grams, ▲ above, dim below (also on the
  phone's Day total; a day with no targets keeps the plain "P · C · F" line). A pending draft's
  days show kcal only until approved. The printable record prints the split; the client-list
  CSV has the three columns. These are **targets, not limits**: the protein range (CKD) and the
  carbohydrate floor (GDM) in `nutrient_limits` stay separate and keep their own "Daily limits"
  row — when a target comes to more protein than the file's protein limit, or fewer
  carbohydrates than its minimum, the Energy card says so (a warning; nothing is blocked). An
  AI draft is told the split as a soft aim (see `meal_plan.md`); it is not enforced. The client
  does not see macro targets (own calendar, mobile app, printed plan) — nutritionist-only, no
  `/api/v1` field.
- **Goal type and the plan range (`goal_type`).** Next to the free-text goal the nutritionist
  picks **Lose / Maintain / Gain** (`client_intakes.goal_type`, nullable — unset is treated as
  Maintain; carried forward by a new assessment). It sets the daily calorie **range** an AI
  draft's days must land in, resolved by the pure `Professionals.CalorieBand`:

  | Client's goal | Range (share of TDEE) |
  |---|---|
  | Lose weight | 20% to 10% **under** TDEE |
  | Maintain weight (or unset) | within 10% of TDEE |
  | Gain weight | 10% to 20% **over** TDEE |

  A typed `target_kcal` **wins**: the range is ±10% of that number and the goal type is
  ignored (a typed 1,600 for a weight-loss client already *is* the deficit). The Overview's
  Energy card shows the resulting range ("Plan range 1,596–1,796 kcal · lose") so the
  nutritionist sees what the planner will be held to before drafting; the single target the
  client calendar colours against is the range's aim. The AI draft validates every planned day
  against it and reports any day it could not fit — see
  `docs/implementation/ai/meal_plan.md` → *The calorie band*.
- **Height in cm, plausible values only (worklist 5-A).** The intake form asks for height in
  **cm** (Greek forms use cm) and shows a stored height in cm; the column stays `height_m`. The
  changeset accepts either unit — any value above 3 is centimetres and is divided by 100 — and
  refuses heights outside 0.5–2.5 m and weights outside 2–400 kg. `Anthropometrics.bmi/2` and
  `bmr_kcal/4` return `nil` for out-of-range inputs, so a typo can no longer produce "BMI 0" and
  a 100,000 kcal plan range.
- **Children (2026-12-11, worklist 8-F, `Mehungry.Professionals.Paediatrics`).** Below 18 a
  client gets no adult figures. **Growth:** BMI is read as **BMI-for-age** — a WHO z-score and
  category (WHO Child Growth Standards 2006 for 2–5 years, WHO Growth Reference 2007 for
  5–19; LMS tables from WHO's own files in `apps/mehungry/priv/growth/who_bmi_for_age.json`,
  scores beyond ±3 by WHO's restricted method). Categories: 5–19 thinness < −2 (severe < −3),
  overweight > +1, obesity > +2; 2–5 risk of overweight > +1, overweight > +2, obesity > +3.
  Age is in months from the client file's date of birth when set, else the intake's whole
  years. **Energy:** the IOM 2005 Estimated Energy Requirement (age, sex, height, weight,
  activity, plus 20/25 kcal for growth) is stored in `tdee_kcal` and labelled **EER**; no BMR
  (an adult figure an older save stored is dropped: `Anthropometrics.current/3` always
  re-derives a child's figures). The app's activity levels map onto IOM's PAL bands by their
  factor (sedentary and light → sedentary, moderate → low active, active → active, very
  active → very active). **No automatic deficit:** the Energy card says "Weight maintenance
  while growing", the goal type is not shown and has no effect, and the plan range — and an
  AI draft — come only from a kcal target the nutritionist types. **Under 2** nothing is
  computed and the BMI card says the age isn't supported. The progress chart drops the adult
  healthy bands (BMI, weight, body fat) for a child, and the printable record prints
  BMI-for-age and EER. *(The 2023 National Academies DRI for Energy replaces the 2005
  equations; the owner chose IOM 2005 on 2026-12-10.)*
- **Auto-calculated energy figures.** `bmi`, `bmr_kcal` (Mifflin–St Jeor) and `tdee_kcal`
  (BMR × activity factor) are derived from `height_m`/`weight_kg`/`sex`/`age`/`activity_level`
  by the pure `Mehungry.Professionals.Anthropometrics` calculator (also the single source of
  the sex + activity-level `<select>` vocab and factors). The intake `changeset/2` fills any of
  the three that are **blank** on write (safety-net for CSV import / API / first save, never
  overwriting a supplied value); the manual editors recompute them live as the nutritionist
  edits a source field (`phx-change` keyed on `_target`) while leaving a hand-typed override
  alone. `age` is prefilled from the client's `date_of_birth` when a new intake is opened.
- **`details` (JSONB map)** holds the free-form questionnaire (medical history, lifestyle,
  eating behavior) plus a nested `recall_24h` map (the 24-hour recall). The canonical key set +
  display labels live in one place — `Mehungry.Professionals.DietaryHistory.Fields`
  (`detail_labels/0`, `recall_labels/0`) — shared by the read-only view, the editor, and aligned
  with what the CSV parser routes, so imported and hand-authored records carry the same shape.

### `ConsultationNote` — table `consultation_notes`
A clinical progress note for a visit (distinct from `Appointment`; may optionally reference one).
It also carries the per-visit **body measurements** that drive the client progress chart.
- `visit_number` (intentionally not unique — real histories skip/repeat), `visit_date`,
  `modality` (`in_person | phone | online`, via `ConsultationNote.modalities/0`), `body`, `todo`,
  `details`.
- **Measurements** — directly entered: `weight_kg`, `body_fat_percentage` (validated 0–100),
  `waist_cm`, `muscle_mass_kg`, and the optional circumference sites — **hip** (stored as
  `glutes_cm`: the WHO hip site is the widest part of the buttocks), `arm_cm` (mid-upper arm),
  `thigh_cm`, `calf_cm` — all floats, each validated `> 0` (P2-06). The **waist-to-hip ratio** is
  computed (`Anthropometrics.waist_hip_ratio/2`), never stored. `hands_cm`/`feet_cm` (offered
  before P2-06) are kept for the readings already taken: the forms show them only on a visit that
  has a value. The field list, labels and units live in one place, `MehungryWeb.VisitMeasurements`,
  used by the visit form, the appointment "Log measurement" form, the reference pane and the
  printed record. **Auto-computed on save**: `bmi` (float) and
  `bmr_kcal` (integer), derived from the note's `weight_kg` + the client's **latest `ClientIntake`**
  (`height_m`/`sex`/`age`) via `Anthropometrics.compute/1`, filling only blanks the nutritionist
  left (never overwriting a typed value; both stay `nil` when the client has no intake). The fill
  lives in `create_consultation_note/1`/`update_consultation_note/2` (context), not the changeset,
  because the inputs span two rows.

### `ClientCondition` — table `professional_client_conditions`
The **structured client↔condition link**: a join row connecting a `ProfessionalClient` to an
existing `Health.Condition`. A client can carry **several** conditions, each only once (unique on
`[:professional_client_id, :condition_id]`). This is the FK association the research layer wanted —
previously a client's conditions lived only as free text inside `ClientIntake.details`
(`hereditary_conditions` etc.), which couldn't be joined on.
- `belongs_to :professional_client` and `belongs_to :condition` (both FKs `on_delete: :delete_all`
  — deleting the client record or the registry condition removes the link; the condition registry
  row itself is untouched).
- Exposed on `ProfessionalClient` as `many_to_many :conditions, Health.Condition` +
  `has_many :client_conditions`.
- **Existing conditions only** — the link always points at a `Health.Condition` picked from the
  registry (`Health.list_conditions/0`); this layer never creates a condition.
- **Nutritionist-only** — the only write path is the nutritionist-gated client Overview (below).
  Consumers/clients never see or edit it (stays inside the YMYL boundary).

### `ClientAccessEvent` — table `client_file_access_events`
One line of a file's **access log** (outside review D-8; see § "Access log" below). Written only
by `Professionals.AccessLog`, never updated.
- `professional_id`, `client_id` (both → users, `delete_all`, required) — the log is keyed on the
  nutritionist ↔ client **pair**, because a file is created lazily (an "opened" can come first).
- `professional_client_id` (→ professional_clients, `nilify_all`) — the file, when there was one;
  the lines outlive a deleted file.
- `actor_id` (→ users, `nilify_all`) and `actor_role` (`professional` / `client` / `other`, worked
  out when the line is written and kept after the actor's account is deleted).
- `action` (the list is `ClientAccessEvent.actions/0`), `details` (at most `"on"`, a visit's
  or a document's date, or `"week"`, a plan week's Monday — **no health value, condition, field name or answer**),
  `bucket` (the clock hour, set only for the "opened" actions), `inserted_at` (UTC).
- Indexes: `[professional_id, client_id, id]` (the read), `[inserted_at]` (the purge), and a
  unique `[actor_id, professional_id, client_id, action, bucket] WHERE bucket IS NOT NULL`
  (one "opened" per hour).

### `ClientAttachment` — table `professional_client_attachments`
A **document** on a client file (outside review D-1; see § "Documents" below).
- `professional_client_id` (→ professional_clients, `delete_all`) and `professional_id` (→ users,
  `delete_all`), both required.
- `title` (trimmed, 1–200 characters), `kind` (`lab_result` / `referral` / `other`),
  `document_date` (optional).
- `storage_key` — the object's key in the **private** bucket, under
  `client_files/<professional_id>/<client_user_id>/`; never a URL. Unique.
- `content_type` (`application/pdf`, `image/jpeg`, `image/png`, `image/webp`), `byte_size`
  (1 byte to 10 MB). The original file name is **not** stored (it can carry personal data).
- Indexes: `[professional_client_id, inserted_at]`, `[professional_id]`, unique `[storage_key]`.

### `ClientLabValue` — table `professional_client_lab_values`
One **lab reading** on a client file (outside review D-2; see § "Lab values" below).
- `professional_client_id` (→ professional_clients, `delete_all`) and `professional_id` (→ users,
  `delete_all`), both required; `consultation_note_id` (→ consultation_notes, `nilify_all`),
  optional — the visit it was recorded at.
- `marker` (one of `Professionals.LabMarkers.keys/0`), `value` (float, within the marker's
  plausibility bounds), `unit` (set by the server from the marker, never from the form),
  `measured_on` (date, at most tomorrow).
- No unique key: several readings of one marker on one day are allowed (GDM self-monitoring).
- Indexes: `[professional_client_id, marker, measured_on]`, `[professional_id]`,
  `[consultation_note_id]`. No `has_many` on `ProfessionalClient`, so nothing preloads the values
  by accident (the client's copy, the AI planner's context).

## Context API (`professionals.ex`)

- **Records:** `list_client_records/1`, `get_client_record!/2` (scoped to owner),
  `create_client_record/1`, `update_client_record/2`, `delete_client_record/1`,
  `change_client_record/2`.
- **Intakes:** `get_latest_intake/1`, `list_intakes/1`, `create_intake/1`, `update_intake/2`,
  `change_intake/2`.
- **Notes:** `list_consultation_notes/1` (chronological), `create_consultation_note/1`,
  `update_consultation_note/2`, `delete_consultation_note/1`, `change_consultation_note/2`.
- **Progress / measurements:** `measurement_history/1` (per-client dated points, each carrying every
  metric present — `weight_kg`, `body_fat_percentage`, `waist_cm`, `glutes_cm` (hip),
  `waist_hip_ratio`, `muscle_mass_kg`, `arm_cm`, `thigh_cm`, `calf_cm`, `bmi`, `bmr_kcal`, and the
  legacy `hands_cm`, `feet_cm` — merged from intakes + consultation notes, sorted by date);
  `weight_history/1` (the legacy weight-only slice, still used where only weight is plotted);
  `measurement_history_for_user/1` (a **user-scoped**, cross-nutritionist aggregation powering the
  client's own "My progress" chart — pass only the viewer's own id); `measurement_metrics/0`.
- **Lazy file:** `ensure_client_record/2` — fetches the professional's record for a user, creating a
  minimal one if none exists (the single lazy-create shared by the client file and appointment
  measurement logging).
- **Conditions:** `list_client_conditions/1` (linked `Health.Condition`s, name-ordered),
  `add_client_condition/2` (idempotent — a duplicate pair is a no-op via `on_conflict: :nothing`),
  `remove_client_condition/2` (no-op if unlinked, returns `{:ok, count}`).
- **Import:** `import_dietary_history/2` → `DietaryHistory.Importer`.
- **Export (C-7):** `client_roster_export/2` (one map per current or past client) and
  `client_visits_export/3` (`{:ok, %{record, notes, child?, pregnant?}} | :error`, looked up by file id
  **and** owner) → `Professionals.ClientExport`. See "CSV export for the nutritionist" below.
  `client_labs_export/2` (`{:ok, %{record, values}} | :error`, values oldest first, same owner
  lookup; logs "exported_labs").
- **Lab values (D-2):** `list_client_lab_values/2`, `create_client_lab_values/3`,
  `delete_client_lab_value/2`, `client_lab_markers/0`, `client_lab_adult_ranges?/1` → facade over
  `Professionals.ClientLabs`. See "Lab values" below.
- **Planned meals marked eaten (D-3):** `plan_adherence(professional_id, client_id, today, weeks \\ 8)`
  → `Professionals.PlanAdherence.weekly/4` (`{:ok, %{weeks, any_planned?, any_eaten?}} |
  :not_assigned`), counted by `History.planned_meals_marked_eaten/4`. See "Planned meals marked
  eaten" below.

## CSV import — migrating an existing history

`DietaryHistory.CsvParser` (pure) parses a "ΔΙΑΤΡΟΦΟΛΟΓΙΚΟ ΙΣΤΟΡΙΚΟ" Google-Sheet export (Greek
labels, EU comma-decimals, Greek dates) into `%{client, intake, consultation_notes}`;
`DietaryHistory.Importer` writes it as a new record + intake + notes in one transaction. Because a
record is never headless, `Importer.import_csv/3` **requires** a `:user_id` opt (returns
`{:error, :user_required}` otherwise). UI: `/nutritionist/clients/import` (folded into
`NutritionistLive.Clients`, **pick the m3hungry client** → upload → preview → confirm); the client
is chosen from the nutritionist's assigned clients (`list_clients/1`) and its account name is the
fallback when the sheet's identity row is blank. `ClientDetail` deep-links here with the client
preselected via `?client_id=`.

## Manual authoring — everything edits on the client Overview

There is **no separate record editor, no "new client" page, and no user picker**: a record is
always reached from a client, so its platform-user association is implied by which client you
opened, and **all editing happens on the client Overview** (`ClientDetail`,
`/nutritionist/clients/:id`). The record is created by `ClientDetail.ensure_record/1` lazily on
the first write (intake, visit, condition, or PII edit). The editable pieces:

- **Client details (PII)** — the header's **Edit details** button opens a modal
  (`client_details_modal`) with the record's own PII fields (full name, date of birth, email,
  phone, postal code, address, work/schedule) → `Professionals.update_client_record/2`.
  `professional_id`/`user_id` are already set and untouched by a details save; `date_of_birth`
  feeds the age prefill on a new intake.
- **Intake** — edited inline in the Dietary History card (typed anthropometrics via `<.input>`;
  questionnaire + 24h recall as plain `intake[details][…]` textareas so the `details` map casts
  as-is — create if absent, else update the latest), with live BMI/BMR/TDEE recompute on source
  edits (typed outputs are overrides). The schema is `has_many` keyed on `assessed_on`, so a client
  is **re-assessed over time**: **"New assessment"** opens a fresh intake dated today **prefilled
  from the latest** (`prefilled_assessment/2` carries the stable picture forward; its `id` is nil so
  the save creates a second row rather than overwriting). An **assessment-history switcher** (one
  dated chip per assessment, `list_intakes/1`) lets the nutritionist view any past assessment
  **read-only** — only the latest is editable; `@intake` (used by the summary/progress/AI) stays the
  latest.
- **Visits (consultation notes)** — the **+ New visit** modal creates; each expanded visit row
  has **Edit** (reopens the same modal prefilled, covering the full measurement set + appointment
  link) and a confirm-gated **Delete**.
- **Health conditions** — picked from the registry in the Dietary History card; each condition
  pill carries a visible, confirm-gated **Remove** control (to undo a mistaken pick; flash
  "Condition removed.") → `Professionals.remove_client_condition/2`. Ticking gestational diabetes
  on an intake re-links that condition on the next intake save.

The record page (`NutritionistLive.ClientRecord`, `/nutritionist/records/:id`) is the **printable
clinical document**, with a **Print / Save as PDF** action (`window.print()`) and an **Edit on
client overview** button. It opens with a **letterhead**: the practitioner (the practice logo when one is uploaded —
`professional_profiles.logo_url`, see `professional_profiles.md` → "Practice logo" — then name, specialization,
"Registered with ΠΣΔΔ · 1234" from the profile's registration fields, practice address / phone /
email) and the client (name, date of birth with age, their own contact details, "Printed on"
date). Conditions follow as one plain line, then the intake, then every visit as a compact row:
"Visit N · date · modality", a measurement line (weight, BMI, body fat, waist, muscle mass, BMR),
notes and to-do. **The internal placeholder address of a login-less managed account is never
shown** (`Accounts.placeholder_email?/1`), and `ensure_client_record/2` no longer copies it into
a new file. The print styles live in `assets/css/app.css` (`#printable`, all scoped with
`:has(#printable)` so no other page's printing changes): only the record prints, black on white
whatever the screen theme, margins and "page / pages" numbers from the named `@page record`. Client-file links to it are labelled **"Printable record →"**. Ownership is
enforced on its mount via `get_client_record!(current_user.id, id)` in a rescue (redirect to
`/nutritionist/clients` on miss); the Overview enforces it via the assignment check.

(The former standalone editor, `ClientRecordEditor` at `/nutritionist/records/:id/edit`, was
removed 2026-11-10 — it duplicated the intake form and condition picker, and its note form had
drifted behind the visit modal's measurement set. Note the Overview resolves the **most recent**
record per user, so older duplicate records from repeated CSV imports are read-only.)

## Health conditions — recording the structured link

*(P2-06.)* The client's conditions show under their name in the client-file header on every tab,
with the ICD-10 code (`conditions.icd10_code`), next to the dietary phase. The picker on the Record
tab (`Health.list_client_conditions_options/0` → `Health.ClinicalConditions.for_picker/2`, 5-F)
is a **search box**, not a select: before anything is typed it offers the common conditions
(type 2 diabetes, PCOS, IBS, hypertension, dyslipidaemia, obesity, prediabetes…, in that order);
typing filters the rest — in either language with accents ignored ("διαβητης"), by the English
name, a synonym or the ICD-10 code ("E11") — up to eight matches, each one click to add, shown
with the code: "Irritable Bowel Syndrome (K58)". *(8-G)* The blank list now offers **every** common
condition (19, so chronic kidney disease and gestational diabetes are there), and the common ones
carry built-in Greek names and the abbreviations Greek clinicians type
(`ClinicalConditions.greek_name/1`: "νεφρ", "χρόνια νεφρική", "ΧΝΝ", "ΣΠΩ", "ΣΔ2", "διαβήτης"…),
matched in any workspace language and shown in Greek until the catalogue has a translation.
Dietary patterns (diets, not diagnoses) and the
"Foodborne Illness" entries (botulism, lead poisoning…) are left out, and two entries showing the
same name (e.g. two rows translated to the same Greek) appear once, the coded one kept. The
nutritionist's research condition list follows the same rules. A food the client loves that their conditions or
their dietary phase exclude is flagged on the food-preferences card.


A nutritionist links conditions on the **User Overview** (`ClientDetail`,
`/nutritionist/clients/:id`), driven by the `add_condition` / `remove_condition` events
(→ `Professionals.add_client_condition/2` / `remove_client_condition/2`, reassigning the chip
list — no changeset round-trip). Conditions render as **one more basic field in the Dietary
History card**: a "Conditions" label, the linked conditions as chips, and the condition search
box (`#condition-picker`, `condition_search` event). Adding the first condition **lazily creates** the
`ProfessionalClient` record (via `ensure_record/1`) just like recording the first visit.

Because the picker is a fixed list of registry conditions (`Health.list_conditions/0`, minus the
already-linked ones), a nutritionist can only ever link **existing** conditions, never type a new
one. The read-only record page (`ClientRecord`) renders the linked conditions as read-only chips.

**The payoff — per-condition research notes.** Each condition chip in the overview carries a
**"Notes"** deep-link to `/nutritionist/research/notes?condition_id=<id>`, which scopes the
nutritionist's **"My notes"** page (`MyResearchNotes`) to just that condition's saved notes
(`ResearchNotes.list_for_user_and_condition/2`), with an empty state that links straight to the
condition's research when nothing is saved yet. This is the Phase 3 payoff of the research layer's
**Suggested Notes** feature, which was blocked on exactly this structured link (see
[`research_notes.md`](research_notes.md) §6).

**Research for this client (P2-10).** The Overview also shows a **"Research for this client"** card:
for each linked condition, the nutritionist's own saved findings (newest 3) and an **"Open research
for ‹condition›"** link. A finding reaches the client only when the nutritionist picks **"Use in a
message"** or **"Use in the plan brief"** — it lands in the composer / AI brief as an editable draft
with a "put it in your own words" reminder; nothing is sent automatically.

**Printable meal plan (2026-12-06, worklist Phase 4).** "Print" on the Plan toolbar opens `/nutritionist/clients/:id/plan/print?week=YYYY-MM-DD&lang=el|en`
(`NutritionistLive.PlanPrint`): the practice letterhead (shared with the printable record,
`NutritionistLive.PracticeLetterhead`; it opens with the practice logo when one is uploaded), the client's name and week, and each day's meals in calendar
order with portions (recipe servings, ingredient quantity + unit, free-food grams) and the day's
kcal / protein / carbs / fat; the exchanges table's energy line gives the client's calorie range
(8-H), not the exchanges' own total. The data is `History.week_plan/3` — the calendar's own view-model
(`format_user_meals/2`, localized) and nutrient pipeline, so names and numbers match the calendar.
The language is picked on the page (Ελληνικά / English, default the workspace language) so a Greek
plan prints from an English workspace; "Print / Save as PDF" uses the browser, with the same
`#printable` print styles as the record. Only the nutritionist's own (current) clients. The client
prints the same page themselves from their hub (`/my-nutritionist/plan`, 8-E), in the page's
language, without the workspace controls.

**Sending the week (2026-12-11, worklist 8-E).** Approving a draft says how it reached the client
("told in the app and by email" / "in the app" / "no login yet — it will be sent as a PDF",
`PlanDraftReview.sent_message/1`). A week planned by hand is sent with **"Send to client"** on the
Plan toolbar (`PlanDrafts.send_week/3`: the same notice and email as an approved draft; "Send
again" once sent, with a confirm). For a client with no login the Plan says so and offers
"Print / PDF" instead of the button. A planned meal the client later changes shows a pencil,
"changed by the client" (8-D, `user_meals.client_changed_at`). **"View as client"** on the client
file shows what the client's hub shows: the week's plan card, the questionnaire card
(`MehungryWeb.ClientQuestionnaireCard`, shared with the hub), upcoming appointments and the latest
three messages (9-D).

**Questionnaire: sent and answered (D-6, 2026-12-20).** While the client has answered nothing, the
Record tab's card reads "Your questionnaire hasn't been answered yet" with **Send questionnaire**;
once it has gone out — with the invitation ("Invite and send questionnaire") or from this button —
it reads "Questionnaire sent on <date> — no answers yet", and the date is still there after a
reload (`Professionals.questionnaire_progress/2`: the invitation's `questionnaire_requested_at` or
the newest `questionnaire_requested` notification). It can be sent again once 24 hours have passed
("Send again"; within the day the card shows "Sent" and a second request sends nothing). The
"Onboarding answers" panel's header says "n of m answered" or "All answered" — a count only, since
the nutritionist can enter answers too and optional questions may stay empty.

**Send and print safely (9-D, 2026-12-11).** "Send to client" opens a **preview** first: "Will send:
1 day with meals · 6 empty · no calorie target" (or the aim), and the client's own plan card for
the week; **Send** confirms. The toolbar has one filled button: the AI draft while the week is
empty, Send once it holds meals. A week holding a food the client **must avoid or is allergic to**
(`CalendarAllergens.blocking/1`: any allergen or hard-avoid mark; an intolerance alone does not
block) can't be sent or printed: the preview and the nutritionist's printout list the items and
offer **"Remove them and send"** / **"Remove them and print"** (`CalendarAllergens.remove_items/2`
deletes those rows from the client's meals, and a meal left empty); the printout's Print button is
disabled and the sheet doesn't print while they remain. The client's own printout
(`/my-nutritionist/plan`) carries no ⚠ marks. A mark beside an item no longer repeats the item's
name ("μπανάνα ⚠", not "μπανάνα ⚠ μπανάνα" — `AllergenMarks.shown_labels/2`). The Plan banner reads
"This week has dishes the client must avoid".

**From booking to client (8-E).** Today (`today_overview/2` → `:bookers`,
`Professionals.bookers_not_clients/1`) lists people with an account who booked an accepted session
in the last 60 days (or ahead), are not clients and have no pending invitation, each with **"Invite
as client"**; a session row for such a person offers it too ("Invitation sent" once invited). The
Messages inbox marks a thread the client can't read yet (no login), as the client file's Messages
tab does.

**Daily exchanges (2026-12-06, Phase 4).** The Plan's toolbar **Exchanges** opens a "Daily
exchanges" panel (how many exchanges of each group a day, with the kcal and macros they add up to,
against the plan range; on the Plan since 8-H); they print with the plan, followed by the food lists
for those groups. See [`exchange_lists.md`](exchange_lists.md).

**One Plan surface, one next step (2026-12-11, worklist 8-H).** The week lives on the Plan only:
grid, draft review (its day-by-day list, where meals are removed or adapted, now opens unfolded),
exchanges, sending and print. The client file's **Plan** tab is one status line —
"Week 7–13 Dec · draft to review · 1660–1868 kcal · Open the plan →" (drafting / draft to review /
the AI draft did not finish / *n* meals planned · not sent / sent … · seen … / nothing planned;
`ClientDetailComponents.plan_status/1`) — above the plan history and ratings. Every calorie number is
the range (`Professionals.client_calorie_band/2`). The file's header has **one primary button**, the
next step from the client's state (`ClientDetail.next_step/1`): **Send their link** (no login yet) →
**Log a visit** (no visit and no assessment) → **Review draft** → **Send the plan** (the week has
meals and wasn't sent) → else **Open the plan**; Plan, Schedule appointment, View as client and Edit
details are secondary. The orange "Get their link" text link is gone.

**One week, one status, one clock (10-D, 2026-12-11).**
- **Two visits on one date:** the later one (by visit number, then when saved) is "the latest"
  everywhere (`Anthropometrics.current/3`), whatever order the list came in. The Overview and
  the Plan had read it in different orders and disagreed on the plan range.
- **A failed AI draft** shows only on the week it was for (`NutritionistAgentWorker.latest_week/2`,
  `AiDraftStatus.for_week?/2`). This applies on the Plan and on the client file's Plan tab.
- **What a failed draft lists:** every constraint the run had: allergies, the soft avoids, the
  phase and the daily kcal range. The AI panel also says the range each day aims for.
- **"View as client"** shows times on the client's clock (from their profile's country,
  `Mehungry.Time.country_zone/1`, else the practice's), with the zone, and marks online
  sessions.
- **One status strip** above the Plan grid (`#plan-status-strip`): the AI run, what was sent, a
  client with no login and the dishes they must avoid are one line each. The details of a failed
  draft and of the dishes fold under their line ("3 dishes the client must avoid ▾").
- **The client's clock in the nutritionist's lists:** when the client's zone (from their profile
  country, `Professionals.client_zones/1`) differs from the practice's, Today's sessions, the
  client file's session ribbon and the booking requests add "13:00 for the client (EET)"
  (`MehungryWeb.ClientClock`). Booking requests now show the practice's local time and zone;
  they used to print UTC.

**Pregnancy and GDM, one fact (10-C, 2026-12-11).**
- **Gestational diabetes:** ticking it on the intake also links the gestational-diabetes
  condition (O24.4), so the conditions, the Clients list and the phase offer agree.
- **The IOM band** is drawn even when the readings share one date (across the plot), and the
  y-axis includes it.
- **BMI in pregnancy:** today's BMI is no progress card, and the printable record's visit lines
  leave it out.
- **The goal type:** a "lose" goal type reads "Weight loss → pregnancy". The Energy card's target
  is "kcal ημερήσιος στόχος θερμίδων", no longer the same word as the Goal card.
- **Foods to avoid that aren't allergies** (the client file's soft avoids): a quiet amber "to
  avoid" tag on the Plan grid, and listed in the send preview and before printing (screen only).
- **A child's energy:** an overweight child (BMI-for-age > +1 z) gets the IOM 2005
  weight-maintenance equation (`Paediatrics.eer_overweight_kcal/5`), and the card says which.

**One exchange-plan number, given to meals (10-B, 2026-12-11).**
- **The kcal figure:** the printed exchange sheet says what its counts add up to ("About 1530 kcal
  a day…"), the same figure as the client's hub. The plan range is a screen-only note for the
  nutritionist.
- **Meals not filled in:** when a group isn't given to meals (`Exchanges.allocation_gaps/2`), the
  sheet prints the daily counts only, with no per-meal columns, and the nutritionist is told on
  screen. Fully split, every meal has a column.
- **The exchange editor** says when the counts are more than 10% off the energy need in
  pregnancy, and which groups aren't split into meals yet.
- **An almost-empty week:** a week with 4+ days without meals is warned before printing, with
  **Print only the exchanges** (`?exchanges_only=1`).
- **Gestational diabetes** (phase or pregnancy): carbohydrate per meal shows in the Plan grid's
  cells and beside each meal on the printout. History's week plan carries per-meal totals.

**Nothing clinical on the client's paper (10-A, 2026-12-11).**
- **What stays on screen:** the plan printout's daily limit line ("Carbs 8 g / at least 175 g")
  and the allergy marks are for the nutritionist on screen. They never print (`no-print`), and
  the client's own copy doesn't show them at all. The nutritionist's paper is what a client with
  no login takes home.
- **The pre-print warning:** a screen-only banner says how many days are outside the limits
  before printing.
- **Pregnancy food safety:** in pregnancy mode, every copy of the printout and the client's hub
  carry a **"Food safety in pregnancy"** block (`Professionals.PregnancyFoodSafety`, from EFSA /
  ΕΦΕΤ guidance). It covers deli meats and pâté, unpasteurised and mould-ripened cheese, raw or
  undercooked meat, fish and eggs, liver, high-mercury fish, caffeine up to 200 mg and no
  alcohol.
- **Exchange lists in pregnancy:** deli meats, pâté, liver and cold-smoked fish are left out,
  with a note.
- **The printable record:** it spaces numbers from units ("78,5 kg"), and a target below the
  need in pregnancy says by how much.

**Every client has a name and a next step (9-F, 2026-12-11).**
- **What "no name" means:** a client "has no name" when neither the file nor the account holds
  one, only an email or "Client" (`ClientNames.missing?/2`). Every self-registered client's
  file is made with their email as its name. Once the account has a name, it wins over an email
  on the file (`ClientNames.name/2`).
- **On the client file:** the header shows the email small with a **"No name · Add"** chip,
  which opens the details form with the name empty or prefilled from the profile alias, never
  the email.
- **Elsewhere in the workspace:** "View as client" says "the client", the Clients list marks
  "No name yet", and the food-preferences card says "The client".
- **On the client's side:** the hub asks a connected client with no name "What's your name?"
  (`Accounts.set_user_name/2`).
- **The next step:**
  - The header's **one filled button** now runs: Send their link → **Add their name** →
    **Confirm allergies** (the client reported some, unconfirmed) → **Book a first visit** (no
    visit, nothing booked) / Log a visit → Review draft → Send the plan → Open the plan.
  - Plan, Schedule appointment, View as client and Edit details sit in one **Actions ▾** menu on
    every width.
  - Each Clients row shows its next step ("Next: add their name", "Next appointment: Tue 16
    Dec", "Next: book a first visit").
- **Booking titles:** a booking no longer stores "Consultation with <nutritionist>". It is
  named by the service, else "Consultation". The nutritionist's Google Calendar event reads
  "Consultation — <client>", and the edit form shows an old booking's title without the
  nutritionist's name.
- **Food-preferences card:** "not filled in" names the profile's food preferences, not
  allergies the client may have reported in the questionnaire.

## The client file — tabbed by job

The per-client file (`NutritionistLive.ClientDetail`, `/nutritionist/clients/:id`, keyed on the
platform **`User` id**, reached from the client's name, or **Open file** on a phone, in the clients roster) is organised into five
tabs (`?tab=`, driven by `handle_params`, each one a distinct nutritionist job — `patch` links so
back/forward/deep-links work):

- **Overview** (today's work) — the **session ribbon**, the summary strip, the progress trend, the
  shared journal, the visits accordion, and appointment history.
- **Record** (the clinical file) — the Dietary History intake + conditions, the file's
  documents (D-1, § "Documents"), its lab values (D-2, § "Lab values"), and the client's
  onboarding answers.
- **Messages** — the full-height thread (its tab label carries the unread badge).
- **Timeline** (`?tab=timeline`, the fifth tab, after Plan — outside review D-10) — visits,
  past appointments, weeks sent, messages, payments, packages, documents added, lab values
  recorded, and questionnaire and consent events in one read-only list, newest first; see § "Timeline" below.
- **Plan** (`?tab=planning`) — (worklist P2-05, reshaped in 5-J and 8-H) one status line for the
  week (`?week=` Monday; default: the pending AI draft's week, else this week): where it stands,
  the calorie range and **Open the plan** — then the plan history and ratings. Until 8-H it held
  a week-at-a-glance panel and the Daily exchanges; both now live on the Plan only.
  Filling the week happens on the client's **Plan** (`/nutritionist/clients/:id/plan`): its
  toolbar has **Copy last week** (`History.copy_week/4`), **Apply template** (a finished
  template — a blueprint plan, the starter diet patterns included —
  `NutritionistLive.PlanTemplates`), **AI draft week** (with the client's dietary phase shown),
  **Exchanges** and **Print**; the week grid shows a pending draft's meals as **Draft** chips
  and an approved week says whether the client has opened it. "Use in the plan" on a research
  note opens the Plan's AI panel with the note in its brief (`?brief=`). The review checks
  every remaining day of the week as it will be once approved (`PlanDrafts.check/3`: the draft
  plus, in fill-gaps mode, the meals already on the calendar) against the calorie range and for
  missing breakfast / lunch / dinner. When any day fails, the problems are listed and **Approve**
  becomes a secondary **"Approve anyway"** with a confirmation; a plain approve is refused
  server-side too (worklist 5-A). A run that **failed** while the page was closed or reconnecting
  still shows on return — on the Plan, the Plan tab's status line and Today, for a day unless a draft was
  stored since, with why in the workspace language and what to do (7-D,
  `NutritionistLive.AiDraftStatus` over `NutritionistAgentWorker.status/3`). The draft form takes a
  labelled **brief** ("low GI, 1700 kcal, legumes twice a week, fasting Wed and Fri") and names the
  days it covers (the week open, or the rest of this week).

  **One Plan story (6-C, 2026-12-10).** The Plan shows a draft once: in the grid (and the
  phone's day view) as Draft chips, with the draft's day totals in the Totals row; the review's
  day-by-day list — where a meal is removed or adapted — is folded under "Show the draft day by
  day". Days that passed while the draft waited are not shown (7-E; approval skips them). On a phone the five tools sit behind one **Plan
  tools** button. **Copy last week** first says how many meals it copies ("Copies 6 meals from
  1–7 Dec onto 8–14 Dec"; or that last week has none). **Save as template** keeps the viewed
  week as a new template for any client (`MealBlueprints.save_week_as_template/4`: a blueprint
  with one completed plan; leftovers kept; a client's private adapted recipe saved as its
  original; no client name). **Apply template** previews the template's seven days from the
  chosen date and how many meals it replaces before Apply. The client file's own
  fill-the-week handlers and panels (unreachable since 5-J) were removed.
  The meal-plan history and ratings cards show only when they have something in them.

  **The draft review, tidied (7-E, 2026-12-10).** The Plan opens with a standard page header —
  breadcrumb, "Plan — name" and the week navigation (‹ dates › · This week) — instead of the green
  strip and a floating « » pill. One toolbar: **AI draft week** is the primary action, Apply
  template / Copy last week / Save as template sit under **Week ▾**, Exchanges and Print at the
  right (all behind **Plan tools** on a phone). The review is one panel with a **checklist** —
  days within range / main meals, then allergens — each row opening to its details, the
  **computed** day range under it ("Computed from the recipes: 1,650–1,790 kcal a day"), and the
  AI's own notes folded as "not checked" (they may state calories the recipes don't add up to).
  **Approve anyway** is the danger action and its confirm names the flagged meals; **Discard** is
  a bordered button (every secondary button's border now reads in the light theme). The grid's
  text is at least 12 px, cells share one background, today is marked in its header (not a
  brand-coloured column) and past days are dimmed; draft chips are dashed with one legend line,
  not "Draft" on every chip; days of a draft that have passed are not shown at all.
  The **visit form** is grouped as a session runs (P2-06): *Session* (date, visit number, modality,
  linked appointment) · *Measurements* (unit inside each field; under it, the change since the last
  visit as you type, e.g. "▼ 1.5 kg since last visit"; the waist-to-hip ratio computed live) ·
  *Notes and plan*. The client-details form uses `type="email"` / `type="tel"` inputs.
  An AI draft for a client never serves the same dish twice in a day (no leftover dinners),
  always includes both snacks, and follows the client's **dietary phase**: a choice under
  *Health conditions* on the Record tab (None · Low-residue · Low-FODMAP,
  `ProfessionalClient.dietary_phase`). The phase's excluded foods are removed from everything
  the planner is offered and the Draft with AI tab shows which phase applies; see
  `docs/implementation/ai/meal_plan.md` → *Client-plan rules* / *Dietary phase*.
- **Low salt (2026-12-11, worklist 8-G).** The `low_salt` phase pre-fills a sodium limit of
  2,000 mg a day (WHO 2012, adults) in *Daily limits*, shown on the Plan and printout like the
  kidney limits; AI drafts leave out stock cubes, soy and fish sauce, anchovies, capers, pickles
  and cured or salted meats by name (`DietaryPhase`), see each recipe's sodium per serving, and are
  told to add no salt.
- **Pregnancy and gestational diabetes (2026-12-11, worklist 8-G, `Professionals.Pregnancy`).** The
  intake records a pregnancy (*Pregnancy and breastfeeding*, not shown for a man): weeks — or, when
  unknown, the trimester — at the assessment (`pregnancy_weeks`, `pregnancy_trimester`; weeks move
  on with the date), the **weight before pregnancy**, **gestational diabetes** and **breastfeeding**.
  While pregnant the Overview's BMI card becomes a **Pregnancy** card: week and trimester, the
  weight **gained** against **IOM 2009** for this week by pre-pregnancy BMI (underweight 12.5–18 kg,
  normal 11.5–16, overweight 7–11.5, obese 5–9 in total; 0.5–2 kg over the first 13 weeks, then
  the IOM weekly rates), "Within / Below / Above the range", and the pre-pregnancy BMI. **No
  weight-loss range:** a "lose" goal reads as *Healthy gain for pregnancy* (a new goal type), and
  the range adds IOM 2005's extra energy (2nd trimester +340, 3rd +452 kcal; breastfeeding +330,
  where a deficit is still allowed) — `CalorieBand`. The progress chart drops adult bands; the
  printable record has a pregnancy line; the AI is told the week, GDM, "no weight-loss target" and
  pregnancy food safety. **GDM:** the card offers *Apply the GDM phase*; the
  `gestational_diabetes` phase pre-fills a **carbohydrate floor** (`carbs_g_min` 175 g, ADA) in the
  *Daily limits* form, the Plan / printout show "Carbs 56 g / at least 175 g" (flagged under the
  floor only when every food has data — a total with gaps is a lower bound), the AI gets each
  recipe's carbohydrate per serving and is told to spread it over 3 meals and 2–3 snacks.
  **One pregnancy switch (9-A step 1).** `Pregnancy.pregnant?/2` is true on **any** sign:
  - weeks or a trimester;
  - a **due date** not yet past (`client_intakes.due_date`). It also dates the pregnancy, at 40
    weeks on the due date, and ends pregnancy mode two weeks after it;
  - *Gestational diabetes* ticked;
  - a linked **gestational-diabetes condition** (`Professionals.with_pregnancy_signal/2` sets the
    virtual `pregnancy_signal` wherever the client's intake is loaded: the file, the kcal range,
    the AI brief, the chart context).

  What's missing is asked for: "Weeks unknown — Add the weeks or the due date", "Add it" for the
  weight before. A "lose" goal shows a warning on the card. The Energy card shows the **need in
  pregnancy**, "TDEE 2,050 + 340 (trimester 2, IOM 2005)", and compares a prescribed target with
  that, not with the non-pregnant TDEE; a typed target below the need is said in words ("The
  target is 496 kcal below the energy need in pregnancy (2396 kcal), and so is the plan range"),
  with the same breakdown under it. Condition search finds gestational diabetes by "ΔΚ".
  **BMI is rounded down (2026-12-11).** Every BMI the app computes (`Anthropometrics.bmi/2`, and
  the BMI before pregnancy) is rounded **down** to one decimal, so the value shown stays in its
  WHO class: 24.98 shows 24.9, healthy weight, not "25,0 Overweight". A child's BMI-for-age
  z-score reads the exact BMI. BMIs already stored on older intakes and visits keep their old
  rounding until re-saved.
  **BMI before pregnancy (9-A step 2).** The printable record (`/nutritionist/records/:id`)
  shows *BMI before pregnancy* with its class, or the current BMI marked "not classified in
  pregnancy", never a class from today's weight. It also shows the *Need in pregnancy* (TDEE +
  the trimester's extra). The intake form's BMI field reads "current, not for classifying in
  pregnancy" while pregnancy is recorded. The AI brief gets `energy_need_kcal`.
  **IOM gain band on the weight chart (9-A step 4).** In pregnancy the weight chart draws the
  IOM 2009 range for each week: the weight before pregnancy plus the expected gain
  (`Pregnancy.gain_band/2`, `weeks_at/2`, which works back over earlier readings too). It is
  drawn as a band that widens and rises along the dates, legend "IOM 2009 gain range for the
  week". The adult ideal-weight goal line is not drawn. This applies to the client file and the
  client's own "My progress" (`measurement_context*`, `context.pregnancy`). The `/api/v1`
  progress context is unchanged.
  **The client is asked (9-A step 5).** The client questionnaire asks "Are you pregnant or
  breastfeeding?" (No / Pregnant / Breastfeeding, `source_key "pregnancy"`) and "If you are
  pregnant: how many weeks?" (`pregnancy_weeks`).
  - **Where the questions come from:** they are in the seeded template, and migration
    `20261211210000` added them once to the existing template and to every nutritionist's copy.
    They are not re-added on deploy, so a deleted question stays deleted.
  - **How the answer is read:** with clinical-data consent, `Professionals.reported_pregnancy/1`
    reads the answer. "Pregnant" makes it a pregnancy signal (`pregnancy_signal
    "questionnaire"`).
  - **What the Overview shows:** while the intake doesn't record it, "The client says: pregnant,
    26 weeks — Fill in the pregnancy details / Dismiss". *Fill in* opens the intake form on the
    Record tab with the weeks (or breastfeeding) filled in; *Dismiss* stores `pregnancy:<answer>`
    in `allergy_dismissed`, so a changed answer comes back.
  - **Record tab:** the Overview's "Add the weeks…" buttons now go to the Record tab, where the
    intake form is.
- **Kidney disease (CKD 3–4, not on dialysis), 2026-12-11, worklist 8-G.** A fourth phase,
  `renal_ckd`, holds the plan to **per-client daily limits** (`professional_clients.nutrient_limits`,
  `Professionals.NutrientLimits`): protein g/kg (a range), sodium, potassium and phosphorus (mg),
  **entered by the nutritionist** in a *Daily limits* form under the phase. Choosing the phase with
  no limits set pre-fills KDOQI 2020 (protein 0.55–0.6 g/kg, 0.6–0.8 when the client has a diabetes
  condition; sodium < 2,300 mg; potassium and phosphorus blank — individualise); limits already
  entered are kept (`Professionals.set_dietary_phase/2`, `set_nutrient_limits/2`). Protein per kg is
  counted on the intake's adjusted weight, else the current weight. **Each day against the
  limits** shows on the Plan (a *Daily limits* row under Totals, and under the day total on a
  phone) and on the printed plan: "Protein 40 g (0.57 g/kg) / 39–42 g · Na ≥ 3 / 2.3 g (1 food
  without data)", a day over a limit in red with ⚠ — flagged, never blocked
  (`MehungryWeb.NutrientLimitLines`). **Missing data is never read as 0:** a day counts only the
  foods with a value and says how many have none ("≥"); a recipe counts as without data for a
  nutrient when any of its ingredients lacks it (`NutrientLimits.recipes_missing/2`; the same
  missing-aware totals, over any nutrient list, feed the Plan's *Vitamins & minerals* —
  `vitamins_minerals.md`, where these limits replace the EFSA values on their rows). The AI is
  given the limits and each recipe's per-serving protein / sodium / potassium / phosphorus
  ("unknown" for gaps) and aims within them (see `meal_plan.md`).

When an **appointment with this client falls within the next ~48h** (`next_session/1`, derived
in-memory from the already-loaded appointment list), the Overview opens with a paprika-edged
**session ribbon**: when it is / what kind (online if the appointment has a meeting link) / the last
visit's date + agreed next-steps / a **Log visit** button — the whole pre-session prep compressed to
one glance. No upcoming appointment → no ribbon.

### Overview — summary strip + visits accordion

The Overview opens with a
single **at-a-glance summary strip**: six KPI cards — Goal, Weight (latest reading + since-baseline
delta vs. the intake's ideal weight), BMI (healthy-band dot), **Energy** (TDEE headline with BMR
underneath — one card, since they are one concept; when a prescribed `target_kcal` is set it leads
instead, with TDEE and the signed gap underneath, and the card edits the target inline), Last visit, and **Next steps** (the
`todo` of the newest visit that recorded one — a later measurement-only visit doesn't wipe it —
surfaced for pre-session prep instead of being buried in the timeline) — plus a compact
**reference line** underneath with the latest intake's anthropometrics (sex, age, activity, height,
weight at intake, ideal/usual/adjusted weight; only filled fields show). The **Goal card edits
inline** (`edit_goal`/`save_goal`): one sentence shouldn't open the whole intake form, so the save
writes just `goal` onto the latest intake (lazily creating the record + a goal-only intake on first
use).

**The cards agree with the trend.** BMI, BMR and TDEE are the client's *current* figures, not the
intake's: `Professionals.get_current_intake/1` / `Anthropometrics.current/3` take the latest intake
and bring weight, BMI, BMR (and TDEE, from the intake's activity level) up to date from the newest
visit that measured weight since it. The same figures feed the AI planner's calorie band
(`ClientMealContext`), so the Energy card and a draft's calorie range can't disagree. **Dates after
today don't count:** a visit dated in the future is never the "Last visit", never feeds the cards,
and stays out of the progress trend until its day comes (judged in the nutritionist's timezone).
`ConsultationNote` rejects a `visit_date` more than a day past today's UTC date, and the visit
form's date picker stops at today. The appointment list on the Overview is split into
**Upcoming** (soonest first, with times) and **Past**. A session that is not confirmed carries a
small status chip next to its date — Requested, Declined, Cancelled or No-show
(`MehungryWeb.AppointmentStatusLabels`, shared with the calendar); a confirmed one carries none.

**Nothing typed is lost to a dropped connection.** The workspace shows a "Connection lost —
reconnecting" bar while the LiveView is disconnected. The visit form, the intake form and the
appointment "Log measurement" form keep a draft of what was typed in the browser tab
(`Hooks.DraftKeeper`). A reconnect remounts the page and closes the form, so when the form is
opened again the text is put back with a "We restored what you typed before" notice. A
successful save clears the draft. See `docs/reference_architecture/form_draft_keeper.md`.

This is the **one**
metrics overview on the page — the Dietary History card (on the **Record** tab) deliberately repeats
none of it and holds only the qualitative record (assessed date, conditions, goal, questionnaire,
24h recall). The **Record** tab surfaces the client's dietary-history record **grouped by lifecycle**
(`Fields.detail_groups/0` — unit-tested to cover every questionnaire key): conditions and the
**clinical-flag chips** (allergies, intolerances, aversions, medications — the every-visit safety
layer) stay always visible at the top of the card, and everything else folds into native
`<details>` sections with filled-field counts — **Lifestyle & eating habits**, **Medical
background**, **Story & goals** (opens with the full goal text), **24-hour recall**. The intake
edit form and the read-only record page mirror the same group headings
(`ClientDetailComponents.detail_field_groups/0`). While the intake is being **edited**, the client's
own **onboarding answers sit beside the form** with a per-answer **Copy** button (the `Copy` hook) so
the nutritionist lifts the client's exact words into the matching field instead of re-typing them.
`get_client_record_by_user/2` resolves the
`ProfessionalClient` for `(professional_id, user_id)` (most recent if several); its consultation
notes render as a **"Client Record — Visits"** accordion inside a scrollable
(`max-h-96 overflow-y-auto`) container — each row is a native `<details>` disclosure
(keyboard/screen-reader accessible) showing basic info (visit number, date, modality, weight), with
the full body/todo revealed on expand; the newest visit opens by default. A **View full dietary history**
link deep-links to `/nutritionist/records/:id`. A **+ New visit** button opens a `<.modal>` form
(`save_visit`) that **lazily creates** the `ProfessionalClient` (from the client `User`'s
name/email) on the first visit if none exists, then `create_consultation_note/1`. The visit form
captures the full measurement set (weight, body fat %, waist, muscle mass); BMI/BMR are filled
automatically from the client's latest intake. The modal never covers its own context: the
**previous visit** rides along in a read-only reference pane (its measurements, note excerpt and
agreed to-dos) and every measurement input carries a **"last: X"** hint — the delta is the point of
measuring, so a new value is typed against a reference, not into a void (when editing an existing
visit, the reference is the latest *earlier* visit, never the one being edited). New visits are
numbered **`max(visit_number) + 1`**, not `count + 1`, so deleting a middle visit never re-issues a
duplicate "Visit N". Linking an appointment stamps the visit date from it and, when that appointment
carries a meeting link, also prefills the **online** modality (`prefill_from_appointment`).

## Progress tracking — measurement chart

The overview renders a **Progress dashboard** below the visits (shared `MehungryWeb.MeasurementChart`,
reused on the client's own `/profile`). `measurement_history/1` feeds a row of **KPI cards** — one per
metric with **≥2 dated readings** — each showing the current value, the change since the first reading
with the date it counts from ("since 8 Dec 2026"; "first measurement" when every reading is on one day;
"no change" for a zero change) and a sparkline. The change is tinted good/bad/neutral by the right
direction for that metric; **weight follows the client's goal** (`goal_type` of the latest intake: lose,
gain, or maintain = within 1 kg; else toward the ideal weight; else not judged — 7-I). BMR is not a card
(the Energy card shows it), and blood pressure is **one card, "128/84 mmHg"** (the diastolic is drawn as
a dashed second line on its chart and the table rows read "128/84"); the waist-to-hip ratio shows two
decimals. Clicking a card focuses the **detail trend chart** below it for that metric (one metric at a
time — the units are incompatible). The detail chart is a **hand-built server-side SVG** (a plain line
with markers, intake vs. visit points distinguished, latest reading in the legend's colour; the y-axis
spans at least 6% of the value so a 1 kg change doesn't fill the height) — **not VegaLite**; it draws a
dashed **goal line** and a shaded **healthy-range band** (named with its numbers in the legend) when `measurement_context/1` supplies the grounding intake values (`ideal_weight_kg`
→ weight goal; `height_m` → healthy weight range via BMI 18.5–24.9; `sex` → body-fat band; BMI uses the
universal 18.5–24.9 band). The dashboard is gated on ≥2 points for at least one metric; otherwise an
empty state shows.

**Readable chart (2026-12-06, worklist 3-C 2).** The y-axis follows the readings; a healthy band or
goal that falls outside them is written at that edge ("▼ healthy range 51–68.6 kg") instead of
stretching the axis flat. Date labels are horizontal and thinned so they never overlap; every point has a
tooltip (date · value · intake/visit/client); **"Show as table"** lists the same readings newest first
(`MeasurementChart.table_rows/2`). Each number appears once: the summary strip no longer has a Weight
card (weight lives in the Progress cards) and the chart no longer repeats the selected card's value.
The summary's **BMI** shows its **WHO class** as a badge — Underweight / Healthy weight / Overweight /
Obesity I–III (`Anthropometrics.bmi_class/1`). Long lists (visits, past appointments, ratings) show the
newest 5 with "Show N more" (`<.show_more>`) — no scrolling box inside the page.

Measurements can be logged two ways, both writing a `ConsultationNote`:
1. **From the client file** — the **+ New visit** form (above).
2. **From the meeting** — a **"Log measurement"** button in the appointment detail modal on
   `/nutritionist/appointments` (`NutritionistLive.AppointmentCalendar`). It resolves the appointment's
   client `User` → `ProfessionalClient` via `ensure_client_record/2` (lazy-create) and opens a
   measurement form whose saved note is pre-linked to that `appointment_id`. The button is **hidden
   for external-client appointments** (no `client_id` → no platform user → no clinical file possible)
   **and for a booker who is not this nutritionist's client yet** (the handler refuses it too, so no
   record is created for a non-client — the appointment offers "Invite as client" instead),
   and **for appointments whose day hasn't come yet** in the nutritionist's timezone (the event is
   refused too) — a measurement logged ahead would read as the client's latest visit. The visit
   date is pre-filled with the appointment's local day.
   This surface enforces **one note per meeting**: re-logging the same appointment re-opens the form
   **pre-filled** with the existing note and **updates** it on save (not a new row), via
   `Professionals.upsert_consultation_note_for_appointment/1`, which also consolidates any pre-existing
   duplicates down to the latest note (deleting the rest in the same transaction).

Either way, a note's `appointment_id` is **ownership-validated at write time**
(`Professionals` create/update → `validate_note_appointment/1`): the linked appointment must belong
to the same professional **and** be booked with the record's platform user — a crafted form payload
can't attach (and therefore render, via the `:appointment` preload) another professional's
appointment.

**Client-facing view.** The client sees their own progress on their profile (`/profile` →
**My progress** tab, owner-only). Since 2026-11-07 that tab is the period-based **progress
journal** (`Mehungry.Progress`, see [`../progress_journal.md`](../progress_journal.md)): the
nutritionist-recorded history renders inside the client's **nutritionist-aligned period**
(date-filtered `measurement_history_for_user/1` — still aggregated across all nutritionists,
`source: intake | visit`), alongside their own past self-tracked periods. The read path uses only
`current_user.id` and the tab is rendered only on the owner's own `:index` profile (never on a
`:show` of someone else) — a client only ever sees their own body data. The
nutritionist-recorded history is shown only after the client has given the **clinical-data
consent**; until then the aligned period shows the consent request instead (see
[`client_connection.md`](client_connection.md) → *Health-data consent*).

**Shared self-tracking journal (read-only).** When the client opts to **share** one of their own
journal periods, the client file shows a **"Client's own journal (shared with you)"** dashboard
(`shared_journal_panel`, above the clinical panels): the client's self-logged measurements on the
same `MeasurementChart`, `source: self`. Strictly read-only; the client can revoke at any time;
`Progress.shared_history_for_professional/2` verifies the viewer is the assigned nutritionist.
A shared period stops being shared when the link ends or the client moves to another
nutritionist (outside review D-4).

**Progress photos the client shared (outside review D-4).** Under the shared journal, the Overview
shows **"Progress photos the client shared with you"** (`shared_photos_panel`) when the client
shared at least one photo from their journal (see
[`../progress_journal.md`](../progress_journal.md) → *Sharing with the nutritionist*): a grid of
thumbnails, newest first, each with its date and caption; a click opens it larger. Only photos
shared with *this* nutritionist, only while they are the client's nutritionist and the client's
health-data consent is in force — `Progress.shared_photos_for_professional/2` checks all three on
every read and signs ~10-minute URLs (on the live page only, never the first HTTP render). When
the client stops sharing, ends the link or moves to another nutritionist, the photos leave an
open page at once (PubSub). Showing the photos (or
opening one) writes **"Viewed the progress photos the client shared"** to the access log, at most
once an hour. Never on the printable record, the progress report, the printable plan, "what the
client sees" or a past client's record.

**Printable progress report (outside review C-9).** `/nutritionist/records/:id/progress`
(`NutritionistLive.ProgressReport`, keyed by the file id like the printable record) is a page
the nutritionist prints or saves as PDF and hands to the client. Under the practice letterhead
(`PracticeLetterhead`) it shows:

- the **goal** — the intake's goal in words, the goal type (not for a child or in pregnancy) and
  the goal weight (the same number the weight chart draws as its goal line; none in pregnancy);
- a **chart for each measurement** with at least two readings (`MeasurementChart.cards/2` decides
  which, so BMR, the separate diastolic chart and BMI in pregnancy are left out), the first at
  full width and the rest two to a row, each under a heading that names the measurement and its
  unit (the chart's own rotated axis title is hidden on this page — it runs into the tick labels
  at the larger text size), and with its legend written out in words (healthy
  range, goal line, systolic/diastolic, IOM 2009 gain range) because colour swatches do not
  survive on paper;
- a **"Change between visits" table** (`MeasurementChart.change_table/2`): a row per date, a
  column per measurement with at least one reading, under each value the change since the
  previous reading of that measurement, and a last row "Since the first measurement". An intake
  and a visit on the same date make one row (the visit's value wins) and the changes are worked
  out from the rows, so the table agrees with itself. Blood pressure is one column ("128/84").
  No good/bad colouring.

*What is left out, and why:* the paper goes to the client, so the page is client-safe by
construction — the LiveView never loads visit notes (`body`/`todo`), conditions or allergies,
reads only `goal` from the intake, and prints no date of birth, email, phone or address, nor
BMR/TDEE. Only nutritionist-recorded readings are in it (`measurement_history/1`), not the
client's own shared journal. A visit dated in the future is left out, as on the Overview.

*Language:* chosen on the page (`?lang=el|en`, an EL/EN switch as on the plan handout). The
default is the client's saved language when they have a login of their own, and the workspace's
language for a login-less managed client. *Empty rule:* with fewer than two readings of every
measurement the page says so and the print button is off — nothing else is shown. *Access:* the
owning nutritionist only (`get_client_record!/2`; any other id redirects to the client list);
it stays readable for a **past client**. *Links:* "Progress report →" on the Overview's Progress
trend card (once there is a chart) and in the toolbar of the printable record (current and past
clients). *Print:* the charts draw with dark-theme colours in SVG attributes, which the
`#printable` colour rules do not reach, so `app.css` repaints them for white paper inside
`@media print` (`#printable .mh-chart […]`), whichever theme the screen is in. No migration, no
`/api/v1` surface.

## Messages — honest read receipts

The **Messages** tab carries the client↔nutritionist thread (shared `<.message_thread>`). The thread
is **not** marked read when the client file is opened on another tab — a nutritionist glancing at a
weight must never fire a "seen" receipt they didn't earn. The read receipt is **opening the Messages
tab**: `handle_params` runs `mark_thread_read/3` when `tab == "messages"`, gated on
`connected?(socket)` (so the disconnected HTTP render / link-prefetch / reconnect reload never fires
it) and skipped when nothing is unread. While the nutritionist is on another tab, an incoming message
appends and **increments the unread badge** (on the Messages tab label, plus a paprika chip in the
client header that patches to `?tab=messages`); while the Messages tab is open, new messages are read
as they arrive (`messages_visible?`, set true by `apply_tab`, gates the live `handle_info`). The
unread count for the thread is `Professionals.count_unread_in_thread/3`.

## Food & safety — the client's own food preferences (2026-12-05)

The Overview tab carries a **Food & safety** card: the client's own allergens,
intolerances, Orthodox fasting, kitchen and the foods they love / would try / never
eat (`Accounts.FoodPreferences`), shown **only once the client has granted
health-data consent**. Loved foods that a linked condition says to avoid are flagged.
The client's answers are read-only; the nutritionist adds their own **limits** (on a
food) and **notes** (`client_food_preference_notes`, `Professionals.ClientFoodNotes`),
which AI drafts follow. Empty state → **Remind client** (`food_preferences_requested`
notification). See `docs/features/food_preferences.md`.

**Foods to avoid (8-G, 2026-12-11).** A note can also be **"Avoid always (like an allergy)"**
(`kind: "avoid"`, `strength: "hard"`) or **"Avoid in AI drafts, warn on hand edits"**
(`strength: "soft"`), with the foods typed ("μπανάνα, πορτοκάλι") or a curated food.
`ClientFoodNotes.avoid_foods/2` turns each into match terms: the typed words, their Greek
stem (`GreekFoodNames.stem/1`: "μπανάνα" also matches "μπανάνες"), the English catalogue words
they translate to (`GreekFoodNames.english_words/1`) and a curated food's own match stems.
**Hard** foods join the file's enforced allergies (`ClientAllergies.with_avoid_foods/2`, in
`Professionals.client_allergies/2` and `ClientMealContext.resolve/2`): the ⚠ mark on every
view of a meal (labelled with the food, e.g. "⚠ μπανάνα"), the AI's name guard, the draft
review's "Approve anyway", the printed allergy line ("Avoid: μπανάνα") and the exchange
printout, which drops them. **Soft** foods join only the AI's name guard; a hand edit on the
Plan that adds one shows a warning (`ClientFoodNotes.soft_avoid_check/2`), never a block. The
model is also told "Never use (nutritionist's instruction): …". Matching is by name, as for a
food named in the allergy note.

**Allergies the nutritionist records (5-B, 2026-12-08).** The card leads with
**Allergies you recorded**: the EU-14 allergens and intolerances ticked on the file
plus an "other allergies or details" note (`professional_clients.allergens`,
`intolerances`, `allergy_notes`; `Professionals.set_client_allergies/2`), editable
before the client has filled in anything. Allergens named in the intake's
free-text allergy / intolerance fields are shown as "also found", and entries that
name no known allergen as **Checked by dish and ingredient name only** (their food
words — "kiwi" from "Kiwi (severe reaction)" — keep matching dishes and
ingredients out of AI drafts and are flagged in the review). These are the
nutritionist's own record, so AI drafts always keep them out — no consent needed
(`Professionals.ClientAllergies`). Without the client's consent the card offers
**Request consent** (`Professionals.request_clinical_consent/2`: a
`consent_requested` notification + email, at most once a day per client) instead of a dead end, and the
nutritionist's notes stay usable. The draft review flags dishes holding an
allergen, and the plan printout (`/nutritionist/clients/:id/plan/print`) lists the
allergies under the header.

**One allergy record, with suggestions (6-A, 2026-12-09).** What the nutritionist
ticked is the record. Everything inferred — an allergen named in their own note or in
the intake's free text, the client's own answers (with consent: their food-preference
allergens, their intolerance note and — 8-C — what they wrote in the nutritionist's
questionnaire under the questions seeded from `allergies` / `food_intolerances`, read
through `Onboarding.answer_texts/4` and `Professionals.client_reported_allergies/2`), a
food named only in the intake or the client's answers — is listed under **Suggested — confirm** with its source ("your note",
"intake", "the client's answers"). **Confirm** ticks it (a food with no allergen code is
copied into the note); **Dismiss** stops it being suggested and enforced
(`Professionals.confirm_allergy_suggestion/3`, `dismiss_allergy_suggestion/2`); a suggestion that
names a reaction ("Καρύδια (αναφυλαξία 2019)") also keeps its words in the note, so the printout
says "Tree nuts — αναφυλαξία 2019" and the meal dialog, before saving a food holding it, says
"⚠ Walnuts: the client must avoid Tree nuts (anaphylaxis 2019)" (`ClientAllergies.reaction_for/2`,
9-D). Pending
suggestions are still enforced by drafts and checks — a missed allergen costs safety —
and the client's own answers can be dismissed too (2026-12-11), after a confirm dialog: the
dismissal stores what the client said ("allergen:nuts|Φυστίκια", `ClientAllergies.dismiss_key/1`),
so if they change the answer the suggestion comes back. Every dismissal is listed under
**"Dismissed suggestions (n)"** with **Restore** (`Professionals.restore_allergy_suggestion/2`), so a
wrong dismissal can be undone. The printout prints
only the record: each recorded allergen with what the note says about it ("Tree nuts —
anaphylaxis, carries an EpiPen"), then the rest of the note in the nutritionist's
words (`ClientAllergies.print_lines/2`); unconfirmed suggestions are listed on screen
only. Its **exchange lists leave out** foods holding an enforced allergy and say which.
On the Plan, a meal holding an allergy is marked ⚠ in its own cell, and the meal
dialog's recipe picker marks such recipes ("⚠ Contains: Peanuts") before one is chosen
(`CalendarAllergens.recipe_hits/2`).

**Allergies on every surface (7-B, 2026-12-10).** Every view of a meal names the
allergy — "⚠ Peanuts" in the critical colour (`MehungryWeb.AllergenMarks`): the Plan
grid's calendar meals **and** draft chips, the draft's day-by-day list, the client
file's Planning-tab week glance and the printed plan. A low-lactose dairy food
(strained yogurt, kefir, hard or brined cheese — `Food.Allergens.low_lactose_dairy?/1`)
in the plan of a lactose-intolerant client who isn't milk-allergic is marked a muted
"low lactose", so it doesn't read as a missed allergen. Allergy chips on the file use
the `status-crit` token with ⚠ (not the action orange). The intake's "Allergies" field
and the record printout (`/nutritionist/records/:id`) read the **allergy card**
(`AllergenMarks.card_lines/2` = `ClientAllergies.print_lines/2`, the same lines as the
plan printout), the intake's free text shown beneath as an "intake note". The Food &
safety card's system notices ("AI drafts always keep these out…", "no login yet…",
the low-lactose rule) are one ⓘ line below the nutritionist's notes.

Matching (6-A): "αράπικα φιστίκια" / "φιστικοβούτυρο" are peanuts only and "φιστίκια
Αιγίνης" tree nuts only (bare "φιστίκια" stays both); common compound foods carry their
allergens (hummus → sesame, pesto → tree nuts + milk, baklava, tzatziki, Worcestershire,
soy sauce, satay, nougat, granola / muesli, beer, spanakopita / tiropita / moussaka /
pastitsio); free text also splits on full stops; Greek food words in an allergy note
are looked up through the Greek ingredient translations as English catalogue words
("ακτινίδιο" → "kiwifruit", `Food.GreekFoodNames`).

## The payoff — the client file feeds the AI meal-plan draft

The record is not just a filing cabinet: when the nutritionist clicks **"Draft 7-day Plan"** on the
Planning tab (for the week the Plan panel shows), the `NutritionistMealPlanAgent` reads the whole file so the draft honours it. The finished draft is **not** put on the client's calendar: it appears as a review panel at the top of the Planning tab (and on the client calendar) where the nutritionist removes meals, then approves it onto the calendar or discards it (`PlanDraftReview`, see `docs/implementation/ai/meal_plan.md` → *Client drafts wait for approval*). Progress streams
live over PubSub; if the nutritionist navigates away and re-mounts mid-draft, the panel **resumes
its running state** (`NutritionistAgentWorker.running?/2` checks Oban for an active job for this
professional+client on mount) instead of flashing the idle form. Its
`get_client_record` tool merges the latest **intake** (goal, prescribed `target_kcal` else TDEE → the plan's `calorie_target`),
the linked **conditions**, the latest **consultation note**, and the client's own `UserProfile`
(diet, `avoid_foods`) into one brief with a unified **`avoid` list** — personal avoid foods +
intake allergies/intolerances + **condition-implicated foods** (via `Health.ingredients_for_condition/2`).
Where the client's self-entered profile and the nutritionist's file overlap, the **nutritionist's
value wins** (the clinician's prescribed target, else their intake TDEE, beats the client's own calorie target; the avoid list
unions both) — the same precedence drives the calendar's "AI draft week", since both share one
resolver (`Professionals.resolve_client_meal_context/2`).
The same resolved context also drives **deterministic guards** (diet, avoid terms,
condition-implicated ingredient ids): matching recipes/ingredients are filtered out of the agent's
search results, not merely discouraged in the prompt.
When the chosen week already has meals, the nutritionist is **asked** what to do: **fill the gaps**
(every assigned meal stays) or **replace the week** (meals from today on are deleted and redrafted).
Either way the client's **past days are never touched**. A second tool, `get_assigned_plan`, shows
the agent those meals with the matching instruction. Drafts are metered under the Pro
`"nutritionist_meal_plan"` quota (40/month; drafts still running count against it).
**Intake free text is enforced carefully:** allergies / intolerances / aversions are typed prose,
so non-answers ("no", "-", "όχι") and fragments under three characters are ignored and the rest
match only at the start of a word ("oil" excludes "Olive oil", not "Boiled eggs"). The draft's
result — or its failure message — lists the **foods excluded for this client**, so a loose intake
entry is visible and fixable. So filling in a client's
intake/conditions and assigning part of a week both directly shape (and constrain) the AI draft —
see [`../../implementation/ai/ai_agents.md`](../../implementation/ai/ai_agents.md) §NutritionistMealPlanAgent.

## Past clients — the file outlives the connection (P2-04)

When either side ends the connection (`Professionals.remove_client/2` from the roster's ⋯ menu,
`unassign_nutritionist/1` from the client's hub or `DELETE /api/v1/me/nutritionist`), the
assignment row goes but the `ProfessionalClient` file stays, stamped with `archived_at`. A file is
**past** for as long as its nutritionist and client have no assignment
(`Professionals.past_client?/1`); reconnecting makes it current again.

- **Nutritionist:** `/nutritionist/clients?view=past` (`list_past_clients/1`) lists the files with
  "client until", last visit and any deletion request. **Open file** goes to the read-only record
  page (`/nutritionist/records/:id`, with a "Past client — read-only" notice and no edit button);
  the client-file URL `/nutritionist/clients/:user_id` redirects there. Messaging, meal plans, the
  client calendar and new visits already require the assignment, so they stop. **Delete file**
  (`delete_past_client_record/2`, confirm dialog) deletes the file with its intakes, visits and
  condition links; a current client's file can't be deleted this way.
- **Client:** the "My nutritionist" hub lists *Files kept by past nutritionists*
  (`past_files_for_client/1`) with **Download a copy** — `GET /my-nutritionist/files/:id/download`,
  a JSON of the file, every intake, every visit, the linked conditions, the **lab values** (marker,
  localized name, value, unit, date, the visit they belong to) and the **documents** (title, kind,
  dates, type, size and a private download link that works **7 days**; a `notice` in the reader's
  language says until when and to download the file again for new links)
  (`client_record_export/2`, only for the person the file is about; sent with
  `cache-control: private, no-store` because it carries links). Nothing the nutritionist wrote is
  held back: visit notes and to-dos are in it in full, as before; only internal ids are dropped.
  The copy is **per file** and is
  linked only for **past** nutritionists' files — and **Request deletion**
  (`request_record_deletion/2`: stamps `deletion_requested_at` once and sends the nutritionist a
  `record_deletion_requested` notification). Deletion stays the nutritionist's decision, because
  health records may have to be kept for a legal period.
- Not on mobile yet: the download and the deletion request are web-only.

## Plan history — the weeks sent to the client (outside review D-5)

The Plan tab has a card **Weeks sent to the client**, under the week's status line
(`MehungryWeb.NutritionistLive.PlanHistory`, data in `Mehungry.Professionals.SentPlans`,
table `nutritionist_sent_plans`). The Plan page's "Week" menu links to it ("Sent weeks").

- **What is kept, and when.** The calendar cannot answer "what did I give them in March":
  replacing a week deletes the earlier meals, and a week built by hand leaves no draft. So a
  copy is taken at both send points — when a draft is approved (`PlanDrafts.approve/1`,
  `source: "draft"`) and when a week is sent with "Send to client" (`PlanDrafts.send_week/3`,
  `source: "calendar"`). The copy is the week as it stands on the client's calendar at that
  moment, **only the meals the nutritionist put there** (`added_by_id`) — nothing the client
  logged is copied. Each meal keeps its day, slot, the names of its dishes and foods, portions,
  the leftover mark and any free-text food. A week sent twice has two rows, each a version.
  A failed copy is logged and never blocks the send.
- **Where it starts.** With this release (December 2026): weeks sent earlier cannot be rebuilt
  and are not listed; the card says so. During the deploy, a week sent through a machine still
  on the old release is not copied.
- **Reading.** A row reads "Week 7 – 13 Dec 2026 · sent 5 Dec 2026, 14:10 · 21 meals ·
  approved draft / sent from the plan". **View** shows the week day by day, read-only, as it
  stood when sent (later calendar changes are not shown); a recipe deleted since appears under
  the name it had.
- **Reopen as a draft.** The nutritionist picks a week (this one or one of the next five) and
  how to treat existing meals (fill only empty slots — the default — or replace the week from
  today). `SentPlans.reopen/5` stores a pending `PlanDraft` with `reopened_from_id` and opens
  the Plan on that week; it is reviewed and approved like any draft, so today's allergy and
  calorie checks apply. Not copied: a recipe or food deleted since (an adapted meal-only copy
  falls back to the recipe it was adapted from; a food whose unit or portion was removed counts
  as deleted), free-text foods, meals outside the meal slots,
  and days of the target week that are already over — the flash says how many were left out.
  Meal groups are not kept. An older pending draft is discarded (the button asks first).
  Refused while an AI draft is being written for the client (its result would replace the
  reopened draft). No AI runs and no quota is spent; the sent week itself is never changed.
  The review and the Plan call it "the reopened week" / "Draft", not an AI draft.
- **Who sees it.** Only the nutritionist who sent it, for that client: every read and event is
  scoped by both ids (`SentPlans.get/3`). A past client's history is kept but not shown; the
  rows go when either account is deleted. Nothing is shown to the client, and there is no
  `/api/v1` surface.

## Planned meals marked eaten (outside review D-3)

The Plan tab has a card **Planned meals marked eaten**, between the week's status line and
"Weeks sent to the client" (`MehungryWeb.NutritionistLive.PlanAdherence`, data from
`Mehungry.Professionals.PlanAdherence` → `History.planned_meals_marked_eaten/4`). No new table.

- **What is counted.** For each of the last 8 weeks (Monday to Sunday, newest first, the
  current week marked "(so far)"), the meals the nutritionist put on the client's calendar
  (`history_user_meals.added_by_id` = the nutritionist — by hand, from a template, or from an
  approved draft) that have at least one recipe, on **past days only** (up to yesterday in the
  workspace's zone), and how many of them the client marked eaten. A row reads "Week of 7 Dec
  2026 — 9 of 14 planned meals marked eaten"; a week with nothing planned reads "No planned
  meals". Plain text: no percentages, bars or colours.
- **Where the ticks come from.** The only "eaten" mark is the phone app's per-dish tick
  (`POST /api/v1/meals/:id/consume` → `History.toggle_recipe_consumed/2`, a
  `ConsumeRecipeUserMeal` row). A meal counts as eaten when **any** of its dishes is ticked; a
  ticked leftover dinner counts. Meals with only foods, exchanges or free-text foods cannot be
  ticked and are not counted. The web calendar has no tick. The card always says: marked in the
  phone app, one tick per dish; unmarked does not mean uneaten; only meals planned with a recipe;
  past days only.
- **States.** No planned recipe meal in the 8 weeks → the card is hidden. Planned but nothing
  ticked → "Nothing marked eaten in the last 8 weeks." A client with no login (a managed,
  unclaimed account) → "This client has no login, so they can't mark meals as eaten."
- **Who sees it.** Only the nutritionist the client is currently assigned to
  (`Professionals.get_assignment/2` in the context, and the query is scoped to that client **and**
  `added_by_id` = that nutritionist — the client's own meals and a previous nutritionist's meals
  are never counted), and **only with the client's health-data consent**
  (`Professionals.clinical_consent_granted?/1`, the same rule as the client calendar — see
  "The client's calendar without consent" below). Without consent `plan_adherence/4` returns
  `{:consent_required, %{any_planned?}}`: the card shows its heading and "Shown once the client
  gives consent to share health information." with **Request consent** (the shared
  `NutritionistLive.ConsentNeeded` line), only when this nutritionist planned a recipe meal in
  those weeks; the no-login line wins for a client with no login. A past client's record page
  shows no figure. The client's day notes are never read. Nothing changes for the client, and
  there is no `/api/v1` change.

## The client's calendar without consent (D-3/D-7 follow-up)

What the nutritionist sees of the client's own eating follows the client's **health-data
consent** (`Professionals.clinical_consent_granted?/1`, global per user, the current consent
version). With it, nothing changes. Without it the nutritionist sees and touches **only the
meals they planned and the client never changed** — `added_by_id` = that nutritionist and
`client_changed_at` empty (`History.planned_untouched?/2`) — and never an "I ate this" tick:

- Hidden: meals the client added, meals another nutritionist (or nobody) added, and a planned
  meal the client changed or swapped (hidden entirely, not shown with its current food; undoing
  a swap keeps `client_changed_at`, so it stays hidden). A ticked planned meal stays visible
  without its tick.
- One scope, `Professionals.client_calendar_scope/2` → `%{consent?, opts}` (`opts` is `[]` or
  `[planned_by: id]`), read again on every week load and on every single-meal guard, so a
  withdrawal applies on the next load. `Professionals.client_calendar_meals/5` is the one loader
  the web Plan (`:calendar`) and `GET /api/v1/nutritionist/clients/:id/meals` (`:full`) share; it
  also empties every recipe's ticks without consent.
- Every view of the week uses it: the Plan grid and its kcal, allergy / soft-avoid marks, limit
  lines, vitamins & minerals and "changed / logged by the client" legends; the client file's plan
  status (`week_summary/4`); the nutritionist's printout (`week_plan/4`, `NutrientLimitLines.week/5`,
  allergy marks — the client's own printout `/my-nutritionist/plan` is unchanged); the plan
  history snapshot (`SentPlans.record/5`); "Save week as template"; the counts before copying,
  applying a template and drafting; and the AI draft (recent meals, the week's assigned meals,
  existing kcal, the draft check's `existing_kcal`).
- Guards: opening, deleting or adapting a hidden meal, or editing a hidden group, gives "Meal not
  found."
- Replace never deletes what the nutritionist cannot see: copy day/week in replace mode,
  applying a template and approving a "replace week" AI draft clear only the nutritionist's own
  untouched meals (`delete_user_meals_in_date_range/4` `:planned_by`). A new meal may then sit
  beside a hidden one in the same slot. Fill gaps (copy, AI) still skips every taken slot,
  seen or not.
- A banner over the Plan says "Only the meals you planned are shown. Meals the client logs
  themselves and changes they make to your meals show once they give consent to share health
  information." with **Request consent** (`Professionals.request_clinical_consent/2`; already
  granted reloads the week). No banner for a client with no login.
- The client's swap flash says "Swapped." instead of "Your nutritionist will see the change."
  while they have not consented; the withdraw-consent confirmation now names the meals they log.

## Timeline — everything in one list (outside review D-10)

The client file's fifth tab, **Timeline** (`?tab=timeline`), is one read-only list of what
happened with the client, newest first, under month headings
(`MehungryWeb.NutritionistLive.ClientTimeline`, data in
`Mehungry.Professionals.ClientTimeline`, facade `Professionals.client_timeline/3`). No new
table: it reads what the other tabs already store.

| Row | Shows | Opens |
|---|---|---|
| Visit | "Visit N · modality" and the first three readings (weight first), "+N more" | Record tab, visits |
| Appointment (past only) | the session's name; a chip for any status but accepted; "Moved by the client" / "Moved by you"; "From package"; "Visit note recorded" | that day on the calendar |
| Week sent | "Week of 14 Dec sent · N meals" | Plan tab, plan history |
| Messages | one row per day: "N messages", how many from the client, the start of the newest ("You:" when the nutritionist wrote it) | Messages tab |
| Payment | "Online payment · €60.00" / "Payment recorded · €40.00", the service, the method, "refunded €X" | the session's day on the calendar (Earnings when there is no session) |
| Package | "Package opened: name · N sessions" | Overview, packages card |
| Document (D-1) | "Document added: title", chips for the kind and the document's date | Record tab, documents card |
| Lab values (D-2) | one row per date measured: "N lab values recorded", chips for the first three readings ("HbA1c 6.1 %"), "+N more" | Record tab, lab values card |
| Questionnaire | "Questionnaire sent"; "Questionnaire: N answers last saved" | Record tab |
| Health-data consent | requested / given / withdrawn | — (plain text) |

- **Dates.** A visit is dated, not timed: it shows its date as written and sits at the end of
  that day, above the day's appointment. Everything else shows the practice's local time.
- **Paging.** 30 rows, then **Load older**. Each source is asked for the rows after the last
  one of its own already shown (a place kept on the server — the browser sends nothing), the
  results are merged and cut, so nothing is shown twice or skipped and a client with few
  entries far apart needs no empty pages. The tab is read again each time it opens.
- **Read receipts.** Opening the Timeline does **not** mark the thread read, although a row
  shows the start of the day's newest message (the Messages inbox already does the same). A
  message that arrives while the tab is open stays unread. Following the messages row to the
  Messages tab marks it read, as that tab always has.
- **What is not shown.** No visit note text, no questionnaire answers (a count only), no
  platform fee, net or client email on a payment. Upcoming appointments (they are on the
  Overview), intake assessments and the day the client joined are not listed. A deleted
  document leaves the list (the access log keeps its deletion). Health-data
  consent given or withdrawn is listed only from the day the client joined this practice —
  consent is the client's own and earlier history belongs to a time before it.
- **Limits.** "Moved by you" is read from the notification the client got, so it goes if that
  notification is removed, and the earlier time is not shown. The questionnaire row is the
  last save of a day: saving again moves it. A payment at the practice that is later cleared,
  or a package that is removed, leaves the list. Message days are UTC days.
- **Who sees it.** Only the nutritionist, for a current client: the tab is inside the client
  file (which requires the connection) and `ClientTimeline.list/3` checks it again and scopes
  every source by both ids. It is not on the printable record (`/nutritionist/records/:id`),
  not shown for a past client, never shown to the client, and has no `/api/v1` surface.

## Access log — who opened or changed the file (outside review D-8)

Under the Timeline (`?tab=timeline`), and at the foot of a **past** client's record page
(`/nutritionist/records/:id`, off the paper), a card **Access log** lists who opened, changed or
exported the file, newest first. It starts collapsed ("Show access log" reads it), shows 30
lines per page with **Load older**, and has no links. Each line says what happened, who did it
("You", "The client", "Someone else", or "Deleted account") and when, in the practice's
timezone. A visit's line carries the visit's date and a plan's line its week; nothing else.
UI in `MehungryWeb.NutritionistLive.ClientAccessLog`, data in `Professionals.client_access_log/3`
(`Professionals.AccessLog`).

**What writes a line**

| Line | Written when |
|---|---|
| Opened the file | the client file, the client's plan (calendar) or "what the client sees" is opened; the app reads the client's meals (`GET /api/v1/nutritionist/clients/:id/meals`) |
| Opened the printable record / progress report / printable plan | that page is opened by the nutritionist |
| Viewed the progress photos the client shared | the Overview shows the photos the client shared (D-4), or one is opened large |
| Opened a document | a document on the file is opened (D-1) — once per hour, like the other "opened" lines |
| Added a document · date / Deleted a document · date | a document is added or deleted (D-1); the line carries the document's date, never its title |
| Added lab values · date / Deleted a lab value · date | lab values are saved (one line per save) or one is deleted (D-2); the line carries the date measured, never a marker or a value |
| File created | the file is first created (by the nutritionist, or by the client's first questionnaire save — then the line names the client) |
| Edited the client's details | `update_client_record/2` (also dismissing the client's pregnancy answer) |
| Added / edited an assessment | `create_intake/1`, `update_intake/2` |
| Added / edited / deleted a visit | `create_consultation_note/1`, `update_consultation_note/2`, `delete_consultation_note/1` |
| Changed the conditions | a condition is linked or unlinked (also the link made by ticking gestational diabetes on the intake) |
| Changed the allergies | the allergy card is saved; a suggestion is confirmed, dismissed or restored |
| Changed the diet settings | dietary phase, nutrient limits, watched vitamins/minerals, exchanges |
| Changed the food notes | a food note is added or deleted |
| Changed the questionnaire answers | `Onboarding.upsert_answers/5` for the file — by the nutritionist ("Your assessment") or by the client (web or app) |
| Imported from a CSV file | one line per import, whatever it held |
| File deleted | the file is deleted (the lines stay, without the file's id) |
| Approved a plan for the week of … / Sent the week of … | `PlanDrafts.approve/1`, `PlanDrafts.send_week/3` |
| Exported the visits (CSV) / Exported the lab values (CSV) / Included in the client list export (CSV) | the C-7 downloads (the list writes one line per client in it, with or without a file) |
| Downloaded a copy of the file | the client's own download of a past file |

**Rules**

- **Only what was written.** A save that changes nothing, a failed save, linking a condition
  that is already linked or unlinking one that is not, write no line.
- **"Opened" is once per account, kind of page and clock hour** (a unique index on the hour and
  `ON CONFLICT DO NOTHING`), so reloads and the page's second mount add nothing.
- **Printing cannot be seen** (it is the browser's `window.print()`): the log says the printable
  page was *opened*, never that it was printed.
- **The log never fails the action.** `AccessLog.log/4` always returns `:ok`; a line that cannot
  be written is dropped with a warning that names the action only. Inside a caller's transaction
  it is written under a savepoint; if the caller's transaction rolls back, the line goes with it.
- **The actor.** Every nutritionist-side write is made by the file's owner today, so the actor
  defaults to the owner; client-side callers pass `actor_id:`. Staff accounts (D-13) must pass
  the real actor.
- **Kept for 24 months**, then deleted by `ClientAccessLogPurgeWorker` (daily, 03:45 UTC).
  Deleting the client's or the nutritionist's account deletes their lines; deleting only the
  file keeps them (action names and dates, nothing clinical) until they age out.
- **Who reads it.** Only the file's nutritionist: `AccessLog.list/3` filters by both ids taken
  from the logged-in user and the page's already-authorised client; events take no id from the
  browser. The client does not see it; there is no `/api/v1` surface.

**Not logged:** meal-by-meal edits of a plan (only approve and send), AI draft runs, messages,
appointments, payments and packages (the Timeline has them), the file becoming "past" when the
connection ends, the client's deletion request, reads by background jobs, reading the log
itself, a file left without a client account — and access to the database or the server console
by the platform's operator, which no log inside the app can record. No admin or support page
opens a client file.

## Documents (outside review D-1)

The nutritionist keeps lab results, referrals and other documents with the client file. Data in
`Mehungry.Professionals.ClientAttachments` (schema `ClientAttachment`), UI in
`MehungryWeb.NutritionistLive.ClientDocuments`.

- **Where.** A **Documents** card on the client file's **Record** tab, after "Your assessment"
  (hidden while the assessment is being edited, like the questionnaire cards). Each row: an icon
  (PDF or image), the title, the kind ("Lab result", "Referral", "Other document"), the document's
  date when given, the size, **Open** and **Delete** (with a confirmation). Below the list, **Add a
  document**: a file (PDF, JPG, PNG or WebP, up to 10 MB — no HEIC), a title, the kind and an
  optional date; **Upload** stays disabled until there is one valid file and a title.
- **Upload.** The bytes go from the browser straight to the **private** bucket
  (`allow_upload(:client_document, auto_upload: false, external: …)`, `MehungryWeb.Uploads.meta/4`
  with `bucket: :private`), under a key the server builds:
  `client_files/<professional_id>/<client_user_id>/<uuid>.<ext>`. The context checks the prefix
  again before the row is written, and derives the content type from the extension. A client with
  no file yet gets one on the first document (`ensure_client_record/2`). If the title is blank or
  the row cannot be written, the uploaded object is deleted at once.
- **Open.** `GET /nutritionist/client-documents/:id` (`NutritionistDocumentController`, Pro only)
  looks the document up **by id and owner**, signs a **10-minute** link to the private object and
  redirects to it (`cache-control: private, no-store`). Nothing is signed while a page renders;
  another nutritionist's id is answered "Document not found."
- **Who.** Only the file's nutritionist: every read is scoped by `professional_id`. Adding and
  deleting need a **current** client (`{:error, :not_current}` otherwise). A **past** client's
  record page (`/nutritionist/records/:id`) lists the documents read-only to open (no upload, no
  delete), off the paper (`no-print print:hidden`).
- **Not on client surfaces.** Not on the client's hub, not on any printout (record, plan, progress
  report), no `/api/v1` surface.
- **In the client's own copy.** The client's "Download a copy" of the file
  (`client_record_export/2` → `ClientAttachments.export_entries/1`, GDPR Art. 15) lists each
  document with a private link signed for **7 days** (`export_url_ttl/0`, one bulk
  `Storage.signed_urls/3` call; no storage key in the file; a signing failure leaves the link
  `null` and the copy still downloads). The copy's own `client_downloaded_copy` access-log line
  covers it; no line per document.
- **Timeline and access log.** The Timeline lists "Document added: title" (D-10). The access log
  writes "Added a document" and "Deleted a document" with the document's date, and "Opened a
  document" once per hour (D-8) — never the title.
- **Deleting.** Deleting a document removes the row, then the object (best effort: a failure is
  logged with the document id only). Deleting the whole file (`delete_client_record/1`, also
  via `delete_past_client_record/2`) and deleting an account (`Accounts.Admin.delete_user/1`,
  the client's or the nutritionist's) remove the rows by FK cascade and the objects after the
  delete succeeds. There is no sweep for an object whose delete failed.
- **Context API:** `list_client_attachments/2`, `get_client_attachment/2`,
  `create_client_attachment/3`, `client_attachment_url/2`, `delete_client_attachment/2`,
  `client_attachment_kinds/0` (facade over `ClientAttachments.{list,get,create,signed_url,delete,kinds}`).
- **Storage setup.** The `mehungry-private` bucket must allow `application/pdf` (see
  `docs/implementation/infrastructure/object_storage.md`).

## Lab values (outside review D-2)

The nutritionist records lab results as numbers by date and sees how each one moves, like weight
(usability worklist 9-H: GDM, type 2 diabetes, CKD). Data in `Mehungry.Professionals.ClientLabs`
(schema `ClientLabValue`, marker list `LabMarkers`), UI in `MehungryWeb.NutritionistLive.ClientLabs`
and `MehungryWeb.LabLabels`, trend drawn by `MehungryWeb.MeasurementChart.lab_trend_svg/4`.

- **Where.** A **Lab values** card on the client file's **Record** tab, after Documents (hidden while
  the assessment is being edited), with "Only you see them; the client does not." One summary row
  per marker that has values: the marker, its latest reading with unit and date, and — only for an
  adult who is not pregnant — "Usual adult range: …". Clicking a row shows that marker's trend
  (when its readings span two dates or more), then a table (date · value + unit · visit · Delete
  with a confirmation) and "Reference ranges differ between labs; the report's own range applies."
- **Adding.** "Add lab results" (a collapsed section; it stays open while typing and after a failed
  save): the date of the results (default today on the practice's clock), an optional visit
  ("Visit N · date" / "No visit"), and one box per marker with its unit beside it
  (`inputmode="decimal"`, a decimal comma accepted). Blank boxes are skipped; nothing typed is
  "Enter at least one value." A blank date takes the chosen visit's date. Everything is saved or
  nothing is: an error shows under its box ("Enter it in mmol/L (1.5–9).", "Enter a number.",
  "The date cannot be in the future.", "Choose one of this client's visits."). A client with no file
  yet gets one on the first save.
- **Markers and units** (Greek conventional units, one fixed unit each): fasting glucose and
  glucose 1 h after a meal (mg/dL), HbA1c (%), total cholesterol, LDL, HDL, triglycerides (mg/dL),
  creatinine (mg/dL), eGFR (mL/min/1.73 m²), potassium (mmol/L), phosphorus (mg/dL), ferritin
  (ng/mL), vitamin D (25-OH) (ng/mL), TSH (µIU/mL), haemoglobin (g/dL). Each marker has
  **plausibility bounds**: they catch typos and **most** values typed in another unit (SI glucose and
  lipids, creatinine in µmol/L, HbA1c in mmol/mol, haemoglobin in g/L) — **not all** (vitamin D in
  nmol/L and phosphorus in mmol/L fall inside the bounds), which is why the unit is shown at every
  box and every row.
- **Ranges.** Text only, never a flag, a colour or advice, and only when the latest assessment says
  an adult (18+) who is not pregnant (`Pregnancy.pregnant?/1`, including a linked gestational-diabetes
  condition): fasting glucose 70–99 mg/dL, HbA1c below 5.7 %, triglycerides below 150 mg/dL,
  potassium 3.5–5.0 mmol/L, phosphorus 2.5–4.5 mg/dL. The others show none. No range for a child,
  in pregnancy, or with no age on file.
- **Trend.** Every reading is a dot; the line runs through one point per date (that date's last
  reading entered); the latest reading is marked. No band, no goal, no good/bad colour.
- **Who.** Only the file's nutritionist: every read and write is scoped by `professional_id`; the
  marker and unit come from the server's list; a visit id must belong to the file; a delete id is
  re-checked with its file's owner. Adding and deleting need a **current** client. A past client's
  record page (`/nutritionist/records/:id`) shows the card read-only (no form, no delete), off the
  paper (`no-print print:hidden`), with "Download lab values (CSV)".
- **Not on client surfaces.** Not on the client's hub or `/my-nutritionist`, not on any printout
  (record, plan, progress report), not in the AI planner's context, no `/api/v1` surface. They
  **are** in the client's own "Download a copy" of the file (`client_record_export/2`, GDPR
  Art. 15): marker, localized name, value, unit, date measured, the visit's number and date, and
  when it was recorded. The intake's free-text medications and
  blood-test fields stay as they were.
- **Timeline and access log.** The Timeline has one row per date measured (D-10). The access log
  writes "Added lab values" (one line per save) and "Deleted a lab value", each with the date
  measured — never the marker or value — and "Exported the lab values (CSV)" (D-8).
- **Deleting.** A visit deleted keeps its values, without the link (the card re-reads). Deleting the
  file or either account removes the values (FK cascade); there is nothing in storage.
- **Not built:** structured medications, SI units for UK/Ireland practices, time of day on a reading (pre- vs post-meal GDM readings are told
  apart only by the marker).

## Packages on the client file (outside review C-4)

The Overview tab has a **Packages** card above the appointments.
- Each package the client has with this nutritionist: "name · N sessions" and
  "X used · Y booked · Z left".
- **Add package** — pick one of the nutritionist's own package services and, optionally, the
  number of sessions (1–200; empty = the service's count). For a package sold outside the
  app or paid before balances existed. It records no money.
- **Remove** — after a confirm box; the sessions counted against it read as unpaid again.
- With no package on the price list, the card links to `/nutritionist/payments`.
- Sessions counted against a package carry a "From package" chip in the appointments list.
- The read-only record page of a past client does not show the card.

Sessions are counted against a package in the session dialog on the calendar; the rules
are in `appointments_booking.md` → "Package balance". A counted session the client moves
(C-5) stops counting as booked while it waits for the nutritionist again, and counts again
once accepted.

## CSV export for the nutritionist (outside review C-7)

A nutritionist can take their own client files out as two CSV files. Both are plain downloads
(`NutritionistClientExportController`, outside the live session, like the payments CSV), need the
nutritionist subscription, and only ever hold the signed-in nutritionist's files.

- **Client list** — "Download clients (CSV)" on `/nutritionist/clients`
  (`GET /nutritionist/exports/clients.csv`, shown when there is a current or past client). One line
  per client — current clients with or without a file, and past clients whose file is kept. Columns:
  full name, status (current / past client), date of birth, email, phone, address, postal code, sex,
  height (m), goal, goal notes, daily calorie target (kcal), the macro targets (protein,
  carbohydrate, fat as % of energy), health conditions, recorded allergies,
  recorded intolerances, allergy notes, then from the latest assessment the reason for visit and the
  four safety answers (allergies, food intolerances, food aversions, medications), then weight (kg),
  body fat (%), waist (cm), hip (cm), muscle mass (kg) with "measured on", the number of visits and
  the last visit.
  - **Latest measurements are the values of one date**: the newest dated visit or assessment, not in
    the future, that measured anything. A value not taken that day is empty — the file never puts an
    older body fat beside a newer weight.
  - **No BMI in the client list.** Weight and height are there; BMI depends on the child and
    pregnancy rules, which the visits file applies per client.
  - **Allergies are the nutritionist's own record**: the codes and notes on the file plus the latest
    assessment's free text. This is narrower than the printed record (`client_allergies/2`): the
    client's own answers (shown only with their consent) and unconfirmed suggestions are not written
    to the file.
  - **Email**: the file's address, else the account's. The internal stand-in address of a client
    with no login is never exported.
  - Two files for one person (old data): the newest file is shown, counts and conditions are per
    person — the same as the roster on screen. A past client who asked for deletion is exported
    while the file exists.
- **One client's visits** — "Download visits (CSV)" on the record page `/nutritionist/records/:id`
  (`GET /nutritionist/exports/clients/:record_id/visits.csv`, shown when the file has a visit; works
  for a past client's file too). One line per visit, oldest first: visit number, date, visit type,
  every measurement the visit form records (and the old hands / feet), waist-to-hip ratio, BMI, BMR
  (kcal), notes, next steps. **BMI is empty for a child and in pregnancy, BMR for a child** — the
  adult figures do not apply. The assessment's baseline weight is not a line; undated visits come
  last with an empty date. The file is looked up by id **and** owner: another nutritionist's id gets
  the same "Record not found." redirect as a missing one. The file name holds the file id and the
  date, never the client's name.
- **One client's lab values (D-2)** — "Download lab values (CSV)" on the record page
  (`GET /nutritionist/exports/clients/:record_id/labs.csv`, shown when the file has a value; works for
  a past client's file too). One line per reading, oldest first: date, marker, value, unit, visit
  number. Same owner lookup, "Record not found." redirect and Pro gate as the visits file; file name
  `m3hungry-lab-values-<id>-<date>.csv`; logged as "Exported the lab values (CSV)".
- **Format** (`MehungryWeb.Csv`, shared with the payments CSV): UTF-8 with a byte-order mark, CRLF
  line ends, every field quoted; in Greek `;` between fields and a decimal comma, in English `,` and
  a dot; headers in the page's language. A text cell that starts with `=`, `+`, `-` or `@` gets a
  leading `'` so a spreadsheet never runs it as a formula — so a phone written `+30…` shows as
  `'+30…`. Responses are `cache-control: private, no-store`.
- **Not re-importable.** The CSV import above reads a one-client vertical Greek sheet; these files
  are for reading, backup and moving to other software by hand.
- No payment columns, so nothing here breaks revenue down by age, sex or condition.

## Files

**Core (`apps/mehungry`)**
- `lib/mehungry/professionals/{professional_client,client_intake,consultation_note,client_condition}.ex`
- `lib/mehungry/professionals/dietary_history/{csv_parser,importer}.ex`,
  `dietary_history/fields.ex` (shared label lists)
- `lib/mehungry/professionals/client_export.ex` — rows for the nutritionist's CSV downloads (C-7)
- `lib/mehungry/professionals/{sent_plan,sent_plans}.ex` — plan history (D-5);
  web: `live/nutritionist_live/plan_history.ex`
- `lib/mehungry/professionals/plan_adherence.ex` + `History.planned_meals_marked_eaten/4` —
  planned meals marked eaten (D-3); web: `live/nutritionist_live/plan_adherence.ex`; tests
  `apps/mehungry/test/mehungry/professionals/plan_adherence_test.exs`,
  `apps/mehungry_web/test/mehungry_web/live/nutritionist_live/plan_adherence_test.exs`
- `lib/mehungry/professionals/{client_access_event,access_log}.ex`,
  `oban_workers/client_access_log_purge_worker.ex` — access log (D-8);
  web: `live/nutritionist_live/client_access_log.ex`; tests
  `apps/mehungry/test/mehungry/professionals/access_log_test.exs`,
  `apps/mehungry_web/test/mehungry_web/live/nutritionist_live/client_access_log_test.exs`
- `lib/mehungry/professionals/{client_attachment,client_attachments}.ex`,
  `priv/repo/migrations/20261221140000_create_professional_client_attachments.exs` — documents
  (D-1); web: `live/nutritionist_live/client_documents.ex`,
  `controllers/nutritionist_document_controller.ex`; tests
  `apps/mehungry/test/mehungry/professionals/client_attachments_test.exs`,
  `apps/mehungry_web/test/mehungry_web/live/nutritionist_live/client_documents_test.exs`,
  `apps/mehungry_web/test/mehungry_web/controllers/nutritionist_document_controller_test.exs`
- `lib/mehungry/professionals/{client_lab_value,client_labs,lab_markers}.ex`,
  `priv/repo/migrations/20261221160000_create_professional_client_lab_values.exs` — lab values
  (D-2); web: `live/nutritionist_live/client_labs.ex`, `lab_labels.ex`,
  `measurement_chart.ex` (`lab_trend_svg/4`); tests
  `apps/mehungry/test/mehungry/professionals/client_labs_test.exs`,
  `apps/mehungry_web/test/mehungry_web/live/nutritionist_live/client_labs_test.exs`
- `lib/mehungry/professionals.ex` — record/intake/note/condition/message context functions
  (`list_intakes/1`, `count_unread_in_thread/3`, …)
- `lib/mehungry/oban_workers/nutritionist_agent_worker.ex` — `running?/2` (AI-draft resume on re-mount)
- `priv/repo/migrations/20260904000001_*`, `..002_*`, `..003_*`,
  `20261027150000_create_professional_client_conditions.exs`

**Web (`apps/mehungry_web`)**
- `lib/mehungry_web/live/nutritionist_live/client_detail.ex` — the client file: tabbed
  (Overview/Record/Messages/Planning via `?tab=`), session ribbon, inline goal, intake re-assessment,
  visits modal, messages (tab-activation read receipt), plan assign + preview, AI draft
- `lib/mehungry_web/live/nutritionist_live/client_detail_components.ex` — its presentational components
- `lib/mehungry_web/live/nutritionist_live/progress_report.ex` — printable
  `/nutritionist/records/:id/progress` (C-9); test
  `apps/mehungry_web/test/mehungry_web/live/nutritionist_live/progress_report_test.exs`
- `lib/mehungry_web/live/nutritionist_live/client_record.ex` — printable `/nutritionist/records/:id`
- `lib/mehungry_web/csv.ex` (file format), `client_files_csv.ex` (columns),
  `controllers/nutritionist_client_export_controller.ex` — the CSV downloads (C-7)
- `assets/js/hooks.js` — `Copy` (onboarding-answer copy), `EnterToSend`
- `lib/mehungry_web/router.ex`

**Tests**
- `apps/mehungry_web/test/mehungry_web/live/nutritionist_live/client_detail_test.exs`
- `apps/mehungry/test/mehungry/professionals/client_export_test.exs`,
  `apps/mehungry_web/test/mehungry_web/controllers/nutritionist_client_export_controller_test.exs`,
  `apps/mehungry_web/test/mehungry_web/live/nutritionist_live/client_export_links_test.exs` (C-7)

**Visit form (7-I).** A weight or muscle mass outside 2–400 kg is refused with "outside the plausible
range (2–400 kg)"; field errors in the workspace sit below the field, left, in the critical colour; the
live change under a measurement turns into a ⚠ warning when the typed value is implausible. The visit
modal, the dietary-history form and "Your assessment" keep Save in a sticky bar. On the printout and in the
visit history, blood pressure reads "128/84 mmHg" and free text keeps its full stop in Greek
(`NumFmt.num/2` only localises numbers).

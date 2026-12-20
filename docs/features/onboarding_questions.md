# Onboarding Questions (database-driven, admin/nutritionist-editable)

Both onboarding questionnaires in the app are stored in the database and editable
through the UI — no code change is needed to add, edit, reorder, or retire a
question. One generic engine (`Mehungry.Onboarding`) serves two surfaces.

## 1. Normal-user onboarding questions

- The first-run wizard (`MehungryWeb.Onboarding.FormComponent`) keeps its fixed
  **essentials** steps typed on `Accounts.UserProfile`: 1 diet / language, 2 daily
  calorie target + country + kitchen, 3 allergens / intolerances / Orthodox fasting
  (lactose moved here), 4 "Foods you enjoy" (optional) — see
  [`food_preferences.md`](food_preferences.md). The admin questions below are step 5.
- **Admins** add extra questions in `/professional/onboarding-questions/user`.
  Each is either a **value** input (free text or number) or a **multiple-choice**
  question (pick-one / pick-many) whose choices the admin edits. Prompts and
  choice labels are authored in **English and Greek**.
- When any `user`-scope questions exist, the wizard appends a final step rendering
  them; the answers are saved as `Onboarding.Answer` rows against the user
  (`subject_type: "user"`). With no admin questions the wizard is unchanged.
- **The nutritionist sees these answers** on the client's file
  (`MehungryWeb.NutritionistLive.ClientDetail` → "Onboarding answers" panel),
  because a client's `ProfessionalClient.user_id` is the same platform user.

## 2. Nutritionist client onboarding questionnaire

- **Admins** curate a default template in
  `/professional/onboarding-questions/client-default`. It is seeded from the
  legacy `Professionals.DietaryHistory.Fields` list (see `seed_defaults/0`), and
  is **separate** from the user-onboarding set above.
- **Each nutritionist controls their own set** at
  `/nutritionist/onboarding-questions`. The first time they open it, the admin
  default is **snapshotted** into questions they fully own (add / edit / delete /
  reorder). Later admin edits to the template do **not** disturb an existing
  nutritionist's copy (`ensure_client_questions/1`).
- **The client self-fills** the questionnaire at
  `/:locale/nutritionist-onboarding/:professional_id`. It is reachable by that
  nutritionist's clients — connected, or already on file
  (`Professionals.questionnaire_access/2`) — so a new client can answer before the
  first session. A card on the client's hub (`/my-nutritionist`) links to it and
  shows how many questions are answered; the `/notifications/invitations` page
  links to it too. Answers are stored against the `ProfessionalClient`
  (`subject_type: "professional_client"`), which the first save creates when the
  nutritionist has not started a file yet.
- **It can come with the invitation (D-6).** "Invite and send questionnaire" on
  `/nutritionist/invitations` stamps the invitation; when the client accepts on
  the website (or claims the account made for them) they are taken straight to
  this page, which asks for the health-data consent before it shows a question.
  See `professionals/client_connection.md` → *Connecting*.
- **The client reads plain language (8-C).** Under a seeded clinical prompt
  ("Γεγονότα-σταθμοί", "Υπερκατανάλωση") the page shows a one-line explanation of
  what is asked (`MehungryWeb.QuestionnaireHints`, keyed by `source_key`). It is shown
  only while the prompt is still the seeded one; a nutritionist who rewords a question
  gets no hint under it. On a phone the page leaves room below "Save answers" for the
  fixed bottom bar.
- **Allergies the client writes here reach the safety card.** An answer to the
  questions seeded from `allergies` / `food_intolerances` is read as free text and
  listed on the client file under *Suggested — confirm* ("the client's answers"); it
  is enforced in AI drafts until the nutritionist confirms it, and can't be dismissed
  (see `docs/features/professionals/client_records.md`).
- The answers are health data: the page asks for the client's **clinical-data
  consent** first and shows/saves the questions only once it is given (see
  `docs/features/professionals/client_connection.md` → *Health-data consent*).
- **The nutritionist reads these answers** on the client's file, in the same
  "Onboarding answers" panel, listed after the client's sign-up answers
  (`Onboarding.answers_for_client/1`).
- **Who a question is for** (`questions.audience`, 5-F): `"client"` (default) or
  `"clinician"` — **"Only for me"** in the question editor, marked "only for you"
  in the list. A clinician-only question is never shown to the client (web form,
  `/api/v1`, the hub's answered count — all read `Onboarding.list_client_questions/1`)
  and is filled in by the nutritionist on the client file's Record tab, in **"Your
  assessment"** (`clinician_questions_panel`, `save_clinician_answers`), kept out of
  the "Onboarding answers" panel. The template's assessment items — Observations,
  Notes, Expectations assessment, Reason justification — are clinician-only.
- **Typed answers** (5-F): the template asks Age as a number, and Smoking (No /
  Yes / Used to) and Alcohol (Never / Now and then / Every week / Every day) as
  choices. Migration `20261209120000` applies this (and the audience) to existing
  templates and each nutritionist's copy while the question is still the
  template's. Saving a choice keeps any text answered before the question became
  one.
- This is **additive** to the nutritionist's clinical `ClientIntake`
  (anthropometrics / energy); it does not change energy calc or the CSV importer.

## Data & code

- Context: `Mehungry.Onboarding` (`apps/mehungry/lib/mehungry/onboarding.ex`).
- Schemas: `Onboarding.Question` (+ embedded `QuestionOption`) and
  `Onboarding.Answer` — see `docs/implementation/entities/onboarding.md`.
- Scopes: `"user"`, `"client_default"` (both admin-owned, `professional_id` nil),
  `"client"` (per-nutritionist, `professional_id` set).
- Answers are rows keyed on `(question_id, subject_type, subject_id)` (upsert
  target); `prompt_snapshot` keeps an answer readable if its question is deleted.
- Saving a client file's answers (`Onboarding.upsert_answers/5`, `"professional_client"`)
  writes one "questionnaire answers changed" line in that file's access log (D-8) — by the
  nutritionist, or by the client when the caller passes `actor_id:`; never the answers.
- Admin + nutritionist editors share `MehungryWeb.OnboardingQuestionLive.{Shared,
  FormComponent}`; choices are edited with the repo's `sort_param`/`drop_param`
  add/remove convention.

## Out of scope (v1)

- Not exposed over the mobile `/api/v1` yet (the wizard essentials still are via
  `preferences_controller`). Extend the mobile spec in the same change if added.
- The nutritionist's clinical `ClientIntake`/`Fields` questionnaire is **not** yet
  migrated onto this engine — the two coexist.

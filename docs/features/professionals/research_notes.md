# Design — Suggested Notes (per-nutritionist research notes)

> Status: **Phases 1–2 SHIPPED (2026-10-27); Phase 3 client card SHIPPED (P2-10); saved papers (any PubMed paper, §6a) 2026-12-12.** Builds
> directly on the nutritionist research search (`docs/features/professionals/research_search.md`).
> Phasing in §7; §6 (surfacing) is deliberately left open — the user asked to "evaluate later where
> this is surfaced."

## 1. Goal

Turn the research search's read-only **extracted findings** into a lightweight, personal
**notes** workflow for the nutritionist:

1. **Rename** the per-paper "Show N extracted findings" disclosure to **"Suggested notes (N)"**.
2. **Clicking a suggested note opens the paper text** at the exact passage (the in-app reader,
   scrolled + highlighted), instead of the current PubMed-abstract link.
3. Each suggested note has a **Save** action; the nutritionist can also **write their own note**
   in a text box.
4. **Saved notes (suggested or custom) persist per nutritionist** and are shown back to them later
   — the first concrete case named: *when one of their clients has this condition*. Exactly where
   that surfacing lives is **TBD (§6)**.

## 2. Current state (what we're changing)

- `MehungryWeb.NutritionistLive.ResearchCondition` renders each paper card with a native
  `<details class="group/claims">` labelled **"Show N extracted findings"** (`show_findings_label/1`),
  listing `visible_claims/1` — each claim as `subject → predicate → object` + the verbatim
  `evidence[].quoted_text`, with a **"source"** link to **PubMed**
  (`pubmed_url/1`). Claims come from `StudyAnalysis.claims` (jsonb; see shape below).
- `MehungryWeb.NutritionistLive.ResearchPaper` (the reader) already renders the full text with
  per-paragraph anchors `#par-<paragraph_id>` and inline `<mark>` highlighting of claim evidence
  spans (`Literature.full_text_for_reader/1`). **The deep-link target already exists** — we just
  don't point the findings at it yet.
- Nothing about claims is persisted per user today; the page is read-only.

**Claim jsonb shape** (one element of `StudyAnalysis.claims`), the raw material of a suggested note:

```
%{
  "claim_id"       => "…",          # stable id within the paper's analysis
  "subject_label"  => "Dietary fiber",
  "predicate"      => "improves",
  "object_label"   => "Remission",
  "polarity"       => "positive" | "negative",
  "certainty"      => "asserted" | "hedged",
  "position"       => "food_related" | "general_science" | "wrong" | "ignore" | nil,  # admin curation
  "evidence"       => [%{"quoted_text" => "…", "paragraph_id" => "…", "section_id" => "…",
                         "start_char" => _, "end_char" => _}]
}
```

## 3. UX

### 3a. The card (`ResearchCondition`)
- Disclosure relabelled **"Suggested notes (N)"** / "Hide suggested notes" (the `group/claims`
  `<details>` stays; only copy + per-row affordances change).
- Each **suggested note** row:
  - prose line (subject → predicate → object, polarity tint) + the verbatim quote — as today;
  - **"Open in text"** → the reader at the claim's first `evidence[].paragraph_id`
    (`/nutritionist/research/:condition_id/paper/:study_id#par-<paragraph_id>`), falling back to
    PubMed only when the paper has no full text;
  - **Save** (bookmark/star toggle) → persists it as the nutritionist's note (§4). Reflects a
    "Saved" state when already saved.
- A **"+ Write your own note"** row → a `<textarea>` + Save → persists a **custom** note attached
  to this study + condition.

### 3b. The reader (`ResearchPaper`) — ✅ SHIPPED 2026-10-27
- A **floating, independent notes widget** (fixed bottom-right, collapsible) sits over the full-text
  reader. The paper's **suggested notes** are always present as a **collapsed-by-default, expandable
  `<details>` list** ("Suggested notes (N)") — each row a Save bookmark toggle + a same-page `#par-`
  jump to its highlighted span — and it offers **"Write your own note"**.
- "Write your own note" enters a **selection mode**: the article gets a text cursor
  (`data-note-mode="true"` + a `ring` affordance), and the next passage the nutritionist highlights
  is captured by the `NoteSelection` JS hook (`assets/js/hooks.js`) — it reads `window.getSelection()`
  + the enclosing `[id^="par-"]` / `[id^="sec-"]` anchors and pushes `select_passage`. The selected
  passage becomes the note's **sub-text** (`quoted_text`); the nutritionist types the **title**
  (`body`) by hand and saves. Persisted as a `custom` note carrying the paragraph/section anchor so
  "My notes" can deep-link back.
- The widget also shows a **"Your notes (N)"** section — the nutritionist's existing notes for *this
  paper* (`ResearchNotes.list_for_user_and_study/2`, both saved suggestions + custom), each with its
  sub-text and an inline delete. It refreshes from the DB after every save/delete
  (`refresh_notes/1`), so a just-written note appears immediately instead of only via a flash. Each
  note's **title is itself a link** (`note_anchor/1` → `#par-<paragraph_id>`) that scrolls the reader
  to its marked paragraph, where the passage is highlighted (below).
- **Deep-link + inline highlight back to the marked text.** A custom note from a selection stores the
  enclosing `paragraph_id` (+ `section_id`) — enough for the `#par-<paragraph_id>` deep-link ("My
  notes" → "Open in text"). On the reader, each such note's marked passage is **highlighted inline
  the same way claims are** (an `<mark>`, accent-tinted `bg-accent-400/30` to stand apart from the
  basil/paprika claim spans): the reader re-locates the stored `quoted_text` within its paragraph
  with a **whitespace-tolerant** search (`locate/2` — the quote is whitespace-collapsed by the
  `NoteSelection` hook at save, the paragraph keeps original spacing) and unions those note spans
  with the claim spans in the shared segment builder. So no character offsets are stored (robust to
  re-rendering) and no schema change was needed.

### 3c. The nutritionist's notes (new surface — Phase 2)
- A **"My notes"** list (route under the `:nutritionist` live_session) of saved notes, grouped by
  condition then study, each linking back to the source passage. This is the always-available
  "present to them at different times" home, independent of any client.
- **Condition scope (Phase 3 hook).** `MyResearchNotes` accepts a `?condition_id=` query param
  (via `handle_params`) that filters the page to one condition's notes
  (`ResearchNotes.list_for_user_and_condition/2`), names it in the header, offers a "View all
  notes" reset, and — when nothing is saved for it yet — an empty state linking to that condition's
  research. This is what a client's condition chip in the overview deep-links to (see below).

## 4. Data model (proposed)

A per-user note, either a saved suggestion (provenance into a claim) or a free-text custom note.
Owned directly by the nutritionist `User` (mirrors the `user_recipes` per-user pattern, but richer).

**New table `research_notes`** → `Mehungry.Professionals.ResearchNote`
(context `Mehungry.Professionals.ResearchNotes`; alternative home: a new `Mehungry.ResearchNotes`):

| Field | Type | Notes |
|---|---|---|
| `user_id` | FK `users` | **owner** (the nutritionist); required |
| `kind` | string | `"suggested"` (saved from a claim) \| `"custom"` (authored) |
| `body` | text | the note text — for suggested, the rendered claim prose (editable copy); for custom, free text |
| `condition_id` | FK `conditions`, nullable | the condition context it was saved under — **the key for §6 surfacing** |
| `study_id` | FK `scientific_studies`, nullable | source paper (suggested notes; custom may attach one) |
| `claim_id` | string, nullable | the source claim's id within that study's analysis (provenance; not a FK — claims are jsonb) |
| `section_id` / `paragraph_id` | string, nullable | reader deep-link anchor, captured at save so "open text" works from the saved note too |
| `quoted_text` | text, nullable | the verbatim evidence snapshot at save time (survives later re-analysis) |
| `details` | map | extensibility |
| timestamps | | |

- **Dedup:** partial unique index on `(user_id, study_id, claim_id)` where `claim_id IS NOT NULL`
  (saving the same suggestion twice is a no-op/toggle). Custom notes (`claim_id` null) are never
  deduped.
- **Reads:** `notes_for_user/1`, `notes_for_user_and_condition/2`, `saved_claim_ids/2`
  (`{user_id, study_id} → MapSet` so the card can show "Saved" state), `save_suggested/2`,
  `create_custom/2`, `delete/2`.
- **Privacy:** notes are **private to the owning nutritionist** (per-user). No sharing in v1.

## 5. Context / reuse

- Build the save/open affordances in `ResearchCondition` (the claim rendering already lives there:
  `visible_claims/1`, `endpoint/2`, `first_quote/1`). Point "Open in text" at `reader_url/3` with a
  **paragraph** anchor (new `#par-` variant alongside the existing `#sec-` one).
- The reader already resolves anchors + highlights — no reader-side work needed for Phase 1 beyond
  the per-note Save (Phase 2).
- Follow the `user_recipes` convention for the join/ownership; follow the existing
  nutritionist-gated route + `on_mount` for the "My notes" page.

## 6. Surfacing — **OPEN (evaluate later)**

The user wants saved notes shown back "at different times… for example when a client of his has this
condition." Two things to resolve before building this:

1. **Prerequisite — ✅ RESOLVED (2026-10-27): the structured `client ↔ Health.Condition` link now
   exists.** A `ProfessionalClient` can be linked to several existing `Health.Condition`s via the
   `professional_client_conditions` join (`Mehungry.Professionals.ClientCondition`,
   `many_to_many :conditions`), recorded nutritionist-only on the client Overview — see
   [`client_records.md`](client_records.md) § Health conditions. Phase 3 can now join a client's
   linked conditions against this nutritionist's `research_notes` (`notes_for_user_and_condition/2`)
   directly, rather than resolving the intake's free-text conditions. *(The free-text
   `hereditary_conditions` fields in `ClientIntake.details` remain as narrative history; they are no
   longer the only condition signal.)*
2. **Where it appears** — ✅ **first surface shipped (2026-10-27): the client User Overview**
   (`NutritionistLive.ClientDetail`). Each of the client's condition chips (in the Dietary History
   card) carries a **"Notes"** deep-link to `/nutritionist/research/notes?condition_id=<id>`, which
   scopes the standalone "My notes" page (§3c) to that condition. This reuses the always-available
   page rather than building a bespoke inline panel — the lightest honest version of "present the
   notes when a client has this condition."
3. **Inline on the client file — ✅ SHIPPED 2026-12-06 (worklist P2-10).** The client Overview has a
   **"Research for this client"** card (`ClientDetailComponents.research_panel/1`): per linked
   condition, "Your saved findings for ‹condition›" (the newest 3 of the nutritionist's own notes,
   `ResearchNotes.list_for_user_and_conditions/2`, with a PubMed "Source" link), an
   **"Open research for ‹condition›"** link to `/nutritionist/research/:condition_id`, and "All N saved
   findings" when there are more. Each note offers **"Use in a message"** and **"Use in the plan
   brief"**: the note's text is put into the Messages composer or the "Draft with AI" brief as an
   **editable draft** (nothing is sent), with a reminder to put it in their own words first. The
   note is looked up by id **scoped to the owner** (`ResearchNotes.get_note/2`). Still open:
   - the **consultation-note composer** (`ConsultationNote`) — suggested notes offered as the
     nutritionist writes up a visit.

## 6a. Saved papers — notes on any PubMed paper (2026-12-12)

Notes are no longer limited to the mined research. The nutritionist can find **any** PubMed paper
(PubMed tab on `/nutritionist/research`, by title, PMID, PMCID, DOI or PubMed link — see
[`research_search.md`](research_search.md) § "Any PubMed paper"), **save** it, tag it with
**conditions** and write notes on it, on its page `/nutritionist/research/papers/:study_id`
(`SavedPaperLive`). The library is `/nutritionist/research/papers` (`SavedPapersLive`).

- **Licence rule (same as the miner's quote rule).** When Europe PMC confirms the paper is Open
  Access under CC0 / CC BY / CC BY-SA, saving it stores its **full text** (`StudyFullText`,
  `source: "europepmc"`) and the page shows it in the reader, where a highlighted passage becomes
  the note's quote (the same `NoteSelection` flow as §3b, shared through
  `NutritionistLive.ResearchReader`). Every other paper keeps only its PubMed record (title,
  authors, journal, **abstract**) and links; the nutritionist's notes are kept either way.
- **The abstract is markable too (2026-12-17).** A paper shown as its abstract only uses the same
  "Add note → select a passage" flow (`ResearchReader.abstract/1`, the `NoteSelection` hook on
  `#reader-abstract`). Only the passage is stored (`quoted_text`, no `paragraph_id`), so it is found
  again by its words: highlighted in the abstract (`place_in_abstract/2`), and in the full text if we
  later hold it (`place_notes/2`). Passages marked on PubMed with the browser extension show in the
  abstract the same way.
- **Data.** `research_saved_papers` (`Professionals.SavedPaper`, unique per user × study) and
  `research_saved_paper_conditions` (`SavedPaperCondition`, existing conditions only); context
  `Professionals.SavedPapers` (`save/2` idempotent, `unsave/2`, `set_conditions/3`, `list_for_user/1`
  with note counts, `list_for_user_and_conditions/2`, `saved_pmids/2`). Owner-scoped throughout.
  Notes stay in `research_notes` (`kind: "custom"`, `study_id` set; `condition_id` set when the paper
  is tagged with exactly one condition). Unsaving a paper keeps its notes.
- **Writing a note on an unsaved paper saves it**; tagging a condition saves it too.
- **"My notes" is grouped by paper (2026-12-17).** Under each condition, one block per paper: the
  title once as a heading (linked to the paper's page, with journal, date, PMID and the note count),
  its notes listed under it; papers ordered by their newest note, notes without a paper last.
- **"My notes"** links every note with a study to that paper's page ("Open paper", with the `#par-`
  anchor when the note marked a passage) — for mined papers as well.
- **Client file.** The "Research for this client" card lists, under each of the client's
  conditions, the saved papers tagged with it (newest 3, then "All N saved papers"), next to the
  saved findings.

## 6b. Notes from the browser extension (2026-12-16)

The **research notes browser extension** ([`research_extension.md`](research_extension.md)) writes the
same notes from PubMed, PubMed Central, Europe PMC or a journal's page. They are ordinary
`research_notes` rows (`kind: "custom"`, `study_id`, `quoted_text`), made by the same
`ResearchNotes.create_paper_note/3` the paper page uses (a note saves the paper; it is filed under the
paper's single tagged condition). What is different:

- **`details`** holds where the passage is on the web page:
  `%{"source" => "extension", "page_url" => "https://…", "prefix" => "…", "suffix" => "…"}`
  (`ResearchNotes.page_anchor_details/1`; http/https URLs only, prefix/suffix ≤ 200 characters).
  `paragraph_id` is nil — the passage was not picked in our reader.
- **"Open on the page"** (`ResearchNotes.page_url/1`) is shown on *My notes* and in the paper page's
  notes list, next to "Open paper".
- When we hold the paper's full text, `ResearchReader.place_notes/2` finds the paragraph that
  contains the quote, so the passage is marked in the in-app reader as well.

> **YMYL / scope caution** (from `CLAUDE.md` Health context): condition-specific content stays inside
> the nutritionist-gated panel; do not surface notes to consumers / anonymous users.

## 7. Phasing

- **Phase 1 — rename + deep-link (presentational, no persistence). ✅ SHIPPED 2026-10-27.** The
  per-card `<details>` is relabelled **"Suggested notes (N)"** / "Hide suggested notes"
  (`show_findings_label/1` in `ResearchCondition`); each note's former PubMed "source" link is now
  **"Open in text"** → the reader at the claim's first `evidence[].paragraph_id`
  (`#par-…` via `claim_target/3` + `reader_paragraph_url/3`), falling back to a PubMed "source" link
  when the paper has no full text or the claim carries no paragraph anchor. No schema; the reader
  already resolved `#par-` anchors. Tests in `research_test.exs`.
- **Phase 2 — persistence. ✅ SHIPPED 2026-10-27.** `research_notes` table (migration
  `create_research_notes`, partial-unique `(user_id, study_id, claim_id) WHERE claim_id IS NOT NULL`)
  → `Mehungry.Professionals.ResearchNote` + context `Mehungry.Professionals.ResearchNotes`
  (`save_suggested/2` idempotent, `delete_suggested/3`, `create_custom/2`, `delete_note/2`,
  `list_for_user/1`, `list_for_user_and_condition/2`, `saved_claim_keys/2`). In `ResearchCondition`:
  a per-claim **Save** bookmark toggle (snapshots body/section/paragraph/quote server-side from the
  in-memory groups — never trusting client input; "Saved" state from `saved_claim_keys/2`) and a
  per-paper **"Write your own note"** composer (single-at-a-time, `:composing_study_id`). New
  standalone **"My notes"** page `NutritionistLive.MyResearchNotes` at `/nutritionist/research/notes`
  (route precedes `/research/:condition_id`), grouped by condition, each note deep-linking back to
  the reader (PubMed fallback) + delete. Linked from the search landing + condition headers. Tests:
  `professionals/research_notes_test.exs` + `research_test.exs`. Notes are private per user.
  **Follow-up (same day):** the reader (`ResearchPaper`) also gained the §3b floating notes widget
  (Save suggested notes + select-a-passage → sub-text custom notes via the `NoteSelection` hook);
  the claim-snapshot logic is shared across both surfaces via
  `ResearchNotes.suggested_attrs_from_claim/3`.
- **Phase 3 — client surfacing. ✅ FIRST SURFACE SHIPPED 2026-10-27.** §6.1 is resolved (the
  `professional_client_conditions` link — see [`client_records.md`](client_records.md)). A
  nutritionist assigns a client's conditions from the **User Overview**,
  and each condition chip deep-links to the condition-scoped "My notes"
  (`/nutritionist/research/notes?condition_id=<id>`, §3c). Richer surfaces (inline overview panel,
  consultation-note composer suggestions) remain open (§6.2).

## 8. Open questions
- Editable suggested notes? (Proposed: Save copies the claim prose into `body`, editable thereafter.)
- Do custom notes attach to a **client** directly (bridging toward `ConsultationNote`), or only to a
  condition/study? (Proposed: condition/study in Phase 2; client in Phase 3.)
- Should hidden-by-curation claims (`wrong`/`ignore`) remain unsavable? (Proposed: yes — keep the
  existing `visible_claims/1` gate.)
- Naming: "Suggested notes" for the generated ones vs "My notes" for the saved collection — confirm
  the copy with the user.

## 9. Files a future session will touch
- `apps/mehungry_web/.../nutritionist_live/research_condition.ex` (+ heex) — relabel, Save/open
  affordances, write-your-own box.
- `apps/mehungry/lib/mehungry/professionals/research_note.ex` + `research_notes.ex` (new) and a
  migration `create_research_notes`.
- `apps/mehungry_web/.../nutritionist_live/` — new "My notes" LiveView + route (Phase 2).
- `docs/features/professionals/research_search.md` — cross-link; this doc owns the feature.

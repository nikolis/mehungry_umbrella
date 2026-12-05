# Nutritionist workspace worklist: handover

> Written 2026-12-05 for whoever continues
> [`workspace_usability_worklist.md`](workspace_usability_worklist.md): a person or another
> Claude session. The worklist says **what** to do; this page says **where the work stands, how
> to pick it up, and what to watch for**. Update both as items land.

## Where the work is

| | |
|---|---|
| Worktree | `/home/nikolis/git/mehungry_umbrella-nutritionist-local-times` (the main checkout is used by other sessions; don't switch its branch) |
| Branch | **`nutritionist-worklist`**, fast-forwarded into `master` (`e0c70fec5`) and **deployed to production as v167 on 2026-12-05** (migration `20261205120000` confirmed applied). New work: branch off `origin/master`. |
| Discard | *(Deleted 2026-12-05.)* Local branch `nutritionist-p1-on-master`: another session copied the worklist + P1-02/03 onto master there; `nutritionist-worklist` has all of it and more. Also stale: `nutritionist-local-times`, `nutritionist-client-summary`, `nutritionist-connection-lost` (pre-rebase stack). |

Commits on `nutritionist-worklist`, oldest first:

| Commit | Item | What |
|---|---|---|
| `6cf84ec9b` | — | The worklist doc |
| `494271b76` | P1-02 | Client summary agrees with the trend; future-dated visits never "last visit" |
| `8fc55b49d` | P1-03 | Connection-lost bar; `DraftKeeper` keeps typed notes across a drop |
| `22e2b89f9` | — | Worklist: record what master shipped in v165 |
| `97b0ab9d7` | P1-04 | Printable clinical record (letterhead, measurements, prints black on white) |
| `a969d9ea1` | P1-05 | "Accept & invite as client"; questionnaire sent on accept; "Send questionnaire" |
| `a9efafb30` | P1-06 | Invite privacy (booker-only search, no account-existence leak), tracked join invitations |
| `227f8aa22` | P1-07 | The "Today" dashboard |
| `1550ae014` | P1-08 | A lapsed Pro subscription leaves every public surface and can't be booked |
| `850ab14e3` | — | This handover |
| "AI draft review: …" (the commit after the handover) | P1-09 | AI draft review: daily kcal/macros vs the calorie range, recipe links, undo, Approve primary, collapsed progress log |
| "Client updates: …" (after P1-09) | P1-11 | `plan_published` + `questionnaire_requested` notifications and emails; booking requests lapse after 48h; no-login warning on Messages |
| "Public booking: …" (after P1-11) | P1-12 | Visitors pick a time before signing in and come back to it; no slots on holidays; cancel/request wording |

P1-01 (local times) landed on master from another session (`6c07fd0c5`, deployed v165), as did
parts of P1-05 and P1-11. The worklist marks which.

## Shipping it

1. Rebase on the latest `origin/master` (`git fetch && git rebase origin/master`). Expect conflicts
   only where another session touched the same nutritionist files; resolve toward keeping both.
2. Full test run from the worktree root: `mix test` (see *Tests* below for the known noise).
3. Merge per `CLAUDE.md` → *How to deploy*: fast-forward master, `fly deploy --depot=false`.
4. **The deploy runs one new migration**, `20261205120000_create_client_join_invitations`
   (additive table). Confirm it applied (the `schema_migrations` check in `CLAUDE.md`).
5. After the deploy, on production:
   - *(Checked 2026-12-05 after v167: only the owner's private test profile had none.)* **Profiles with no timezone** still read their availability as UTC (P1-01 follow-up):
     `select user_id, display_name from professional_profiles where timezone is null;` and ask
     those nutritionists to set it on their profile page.
   - *(Done 2026-12-05: 1 row cleared.)* **Placeholder emails stored in client files** are hidden on the printout but still in the
     table (P1-04 follow-up). One-off tidy-up, only with the owner's go-ahead:
     `update professional_clients set email = null where email like '%@clients.m3hungry.invalid';`
   - **Check the AI draft and research quality** against the real catalogue (P1-09 / P1-10 are
     marked *verify on prod*; locally there are 13 recipes and thin research data).

## What is still open, by item

Done items keep their open sub-points ticked `[ ]` in the worklist; the important ones:

- **P1-05:** hide clinician-only questions ("Observations", "Reason justification", "Expectations
  assessment") from the client's form and make "Age" a number; redirect the legacy
  `/notifications/invitations` page to `/my-nutritionist`.
- **P1-06:** the **mobile** `POST /api/v1/nutritionist/invitations` still answers
  `client_not_found` for an unknown address (the web no longer leaks). Fixing it means moving it to
  `Professionals.invite_by_email/4` and agreeing the new response with the mobile app; update
  `mobile_api_spec.md`. Merging the four "add a client" routes is left for the navigation work.
- **P1-07:** more setup-checklist steps (photo and bio, availability, services, questionnaire
  reviewed); sidebar badges are queried per layout render, not live (debt C5).
- **P1-08:** no read-only workspace for a lapsed nutritionist; they are sent to renew.
- **P1-09:** swapping a single meal, opening the calendar on the draft's week, hiding the empty
  history/ratings cards, and the clinical-quality check on prod.
- **P1-11:** the mobile app should show the three new notification types (`plan_published`,
  `questionnaire_requested`, `appointment_request_expired`); until then it ignores them.
- **Next up:** Phase 1 is done except P1-10 (research shows results, not methods — mostly the
  external biomed-fact-miner's prompt; needs prod) and the open sub-points above. Then Phase 2
  (`workspace_usability_worklist.md`). P2-01 to P2-04 are deployed (v171) and P2-05 (one Plan panel + clinical rules for AI
  drafts, migration `20261206090000`) is deployed as v172 (2026-12-05). Next is P2-06
  (conditions and measurements). The catalogue limits phase drafts — see P2-05 in the worklist.

## Things built that later work should reuse

| Need | Use |
|---|---|
| A stored-UTC time on screen | `@tz` (assigned in `NutritionistAuthLive`) + `MehungryWeb.LocalTime` |
| The client's current weight / BMI / BMR / TDEE | `Professionals.get_current_intake/1`, `Anthropometrics.current/3` (also feeds the AI calorie band) |
| Keep text typed into a modal form across a reconnect | `DraftKeeper` hook + `MehungryWeb.DraftKeeper` — `docs/reference_architecture/form_draft_keeper.md` |
| Never show a managed client's internal address | `Accounts.placeholder_email?/1` |
| A date, number or price a person reads (Greek-aware) | `MehungryWeb.DateFmt.strftime/2`, `MehungryWeb.NumFmt.num/1`, `NumFmt.euros/1` (P2-01) |
| A breadcrumb or a new sidebar entry in the workspace | `MehungryWeb.NutritionistNav` (`breadcrumbs/1`, `sections/0`; the current path is `@nav_path`) (P2-02) |
| A typed measurement that may use a decimal comma | `Mehungry.Professionals.DecimalComma.normalize/2` before `cast` |
| Whether / how to ask a person for the questionnaire | `Professionals.questionnaire_status/2`, `questionnaire_request/2` |
| Invite someone by email without revealing if they have an account | `Professionals.invite_by_email/4` |
| What needs the nutritionist today | `Professionals.today_overview/2` |
| Is this a past client? Their files; the client's copy | `Professionals.past_client?/1`, `list_past_clients/1`, `past_files_for_client/1`, `client_record_export/2` (P2-04) |
| What a dietary phase excludes from AI drafts | `Professionals.DietaryPhase` (`ingredient_ids/1`, `title_terms/1`, `guidance/1`), `Professionals.set_dietary_phase/2` (P2-05) |
| A visit's measurement fields, labels, units and readings (with waist-to-hip ratio) | `MehungryWeb.VisitMeasurements` (P2-06) |
| Merge duplicate conditions / tidy the registry | `Health.RegistryCleanup.run/1` (dry run by default), `merge/2` (P2-06) |
| Copy a week of meals; a light summary of a week | `History.copy_week/4`, `History.week_summary/2` (P2-05) |
| Per-client roster columns (conditions, last visit, next appointment, weights) | `Professionals.roster_overview/1` (P2-03) |
| "Is this profile public?" | `Professionals.listable_profiles_query/0`, `Subscriptions.lapsed_nutritionist?/1` |
| Actual clients of a nutritionist | `Professionals.client_ids/1` |

## How to work in this worktree

- **Check master before each item:** `git fetch && git log HEAD..origin/master`. Another session
  has already built the same item in parallel once (P1-01); if master has it, take master's.
- **Branch rule:** keep working on `nutritionist-worklist` (or a branch off it); never on the
  main checkout's branch.
- **Formatting:** `mix format <only the files you edited>`, then `git diff --stat` — formatting a
  whole folder reflows other people's files; restore any you didn't mean to touch.
- **Greek:** every new UI string gets a hand-written entry appended to
  `apps/mehungry_web/priv/gettext/el/LC_MESSAGES/default.po` (no `gettext --merge`). Use a new
  msgid for plurals rather than reusing a singular one.
- **Docs in the same commit:** the feature doc, `mobile_api_spec.md` for any `/api/v1` change, and
  the worklist (tick it, note the commit).

### Tests

- Run from the worktree root. The full run is ~6 minutes.
- **Known noise:** `BasketChannelTest` fails intermittently in full runs (passes alone), and
  under load the shared test DB sometimes answers "DBConnection.ConnectionError: connection not
  available" for dozens of unrelated tests. Re-run; only assertion failures count.
- **Wallaby feature tests need built assets:** in a fresh worktree link
  `apps/mehungry_web/assets/node_modules` to the main checkout's and run `mix assets.build` from
  the umbrella root, or three feature tests fail and look like a master bug.

### Seeing it in a browser

`config/dev.exs` ignores `PORT` and the main checkout's server holds 4000 (others' worktrees may
hold 4012). Start this worktree's server on 4013 with background jobs off:

```bash
mix run --no-start --no-halt -e '
ep = Application.get_env(:mehungry_web, MehungryWeb.Endpoint) |> Keyword.delete(:https) |> Keyword.put(:http, [ip: {127,0,0,1}, port: 4013]) |> Keyword.put(:url, [host: "localhost", port: 4013])
Application.put_env(:mehungry_web, MehungryWeb.Endpoint, ep)
Application.put_env(:phoenix, :serve_endpoints, true)
Application.put_env(:mehungry, Oban, Keyword.merge(Application.get_env(:mehungry, Oban), queues: false, plugins: false))
{:ok, _} = Application.ensure_all_started(:mehungry_web)'
```

Log in as the fictional demo practice `demo.practice@example.com` / `demo-practice-2026!`. Don't
add data to its clients Aoife, Liam and Niamh (the landing-page screenshots use them); the test
client `maria.k.test` is fine to write to. The dev database already has the P1-06 migration.

To check a printout: fetch the page with a logged-in `curl`, then
`google-chrome --headless=new --print-to-pdf=out.pdf file://…` and `pdftoppm` to look at it —
the browser's print preview can't be driven from DevTools here.

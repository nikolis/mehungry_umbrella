# Video tutorials: where they are linked

The nutritionist workspace has a series of short video tutorials on YouTube,
recorded in English and in Greek:

- **English**: playlist "M3hungry english tutorials", 29 videos, sections:
  public presence, booking, clients, client file, meal planning, research,
  practice.
- **Greek**: playlist "Εκπαιδευτικά βίντεο m3hungry", 32 videos: the same 29
  plus three recorded in Greek only so far ("Send your intake questionnaire",
  "Stay on top of notifications", "Light, dark and compact").

A page links the recording in its own language: Greek pages the Greek video
and the Greek playlist, English pages the English ones.

One module holds the list and decides where each video shows:
`MehungryWeb.Tutorials` (`apps/mehungry_web/lib/mehungry_web/tutorials.ex`).

## Where a nutritionist meets them

| Place | What is shown | Code |
|---|---|---|
| Top right of a workspace page | **"Watch how"**: one tutorial is a plain link; several open as a short list. Pages without a tutorial show nothing. Hidden in print. | `Tutorials.watch_how/1`, rendered once by the `nutritionist_live` layout from `:nav_path` (`Tutorials.for_path/2`) |
| Sidebar, bottom | **"Tutorials"**: the whole playlist | `nutritionist_sidebar/1` (`#nav-tutorials`) |
| Today, "Set up your practice" | "Watch how" next to an open step (profile, timezone, first client, AI draft) | `Dashboard.setup_steps/4` (`:tutorial` key) |
| `/:locale/for-nutritionists#features` | "See it in action: …" under a feature group, and a link to the playlist under the list | `Tutorials.for_feature_group/2`, `playlist_url/1`, `feature_list/1` |
| `/:locale/features`, `/llms.txt` | The `tutorials` product fact | `ProductFacts` |

## Page → tutorials

| Page | Tutorials |
|---|---|
| Today | Start your day on Today |
| Schedule | A client books a session · Run your day from the calendar · Sync with Google Calendar |
| Availability | Set your weekly hours and days off |
| Clients | Invite a client · Import client records · Open a client file |
| Invitations | Invite a client |
| Messages | Message your client |
| Questionnaire | Send your intake questionnaire (Greek only) |
| Client file | Dietary history · Conditions · Allergies · Vitamins and minerals · Dietary phase · Visit and progress · Client view and print |
| Client plan | Plan by hand · AI draft · Exchange lists · Adapt a recipe · Print the plan |
| Plan print | Print the plan and share it |
| Client view, printable record | See what your client sees and print the file |
| Exchange lists | Plan with exchange lists |
| Research | Find the evidence · Save any PubMed paper · Keep research notes |
| Saved papers / My notes | Their own tutorial |
| Public page | Build and publish your profile · A visitor asks to be matched |
| Articles | Write and publish an article |
| Services & payments | Get paid |
| Earnings | Read your earnings and pipeline |

"Your Pro plan" has no page link; it is in the playlist. So are the two
Greek-only workspace videos (notifications; light, dark and compact).
Templates and Browser extension have no tutorial yet.

## Rules

- **Links, never embeds.** A YouTube embed sets cookies before consent. Every
  link opens YouTube in a new tab (`target="_blank" rel="noopener"`).
- **Each language links its own recording.** `@tutorials` holds an English
  and a Greek video id per tutorial; `Tutorials.all/1`, `get/2`, `for_path/2`,
  `for_feature_group/2` and `playlist_url/1` take the locale. A tutorial with
  no recording in a language (`nil` id) is not listed in that language.
- **A tutorial of a switched-off feature is not listed.** "Sync with Google
  Calendar" follows `:google_calendar_sync`.
- **Re-recording a video** gives it a new YouTube id: change the id in
  `@tutorials` (the id of that language). A new tutorial is added there and to `keys_for/1` for its page;
  update the tables above and the count in this file.

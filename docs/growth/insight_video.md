# Animated recipe insight video (Reels / TikTok / Pinterest video)

The moving version of the recipe insight graphic
([`../implementation/ai/recipe_insight_graphics.md`](../implementation/ai/recipe_insight_graphics.md)):
the recipe's real photo, the headline, the macro donut sweeping in, the grams counting
up, and up to three nutrient claims. Same data and colours as the static card, so the
numbers are always the recipe's own per-serving nutrition. After the insights it shows
the recipe itself: the **ingredients** slide in one by one, then the **method** steps
the same way, stacked one under the other so a paused frame shows them all (see
*Ingredients and method* below).

Format: **vertical 9:16, 1080×1920, 30 fps, H.264, with a silent AAC stereo track**
(Facebook Reels asks for an audio track; silence satisfies it). The length depends on
the recipe: 6 s for the insights alone (7.7 s with the outro), about 15–30 s with the
ingredients, steps and outro,
**at most 90 s** (Facebook Reels' limit). The insights — photo, headline, donut,
macros and claims — are all on screen by **3 s** (`INSIGHTS_PACE`: the animations in
`seek` play at double speed). Videos made before 2026-12-07 are the 9 s
insights clip; **Make again** gives the new one.

**Private for now.** Two triggers:

- **Make video** on `/professional/recipes` (admin);
- **Make video** on the owner's **Created** tab posting ledger
  (`ProfileLive.CreatedStudio`, `make_video` event in `ProfileLive.Index`), for
  the people video posting is on for (`Social.video_posting_enabled?/1` — while
  `:owner_only`, the owner account and its recipe partners). It appears on each
  public recipe with a cover photo, on the person's own recipes and their
  partners'. The row says "Making the video…" while the job runs (it subscribes to
  `InsightVideo.topic/1`; after a reload `InsightVideo.making_ids/1` finds the
  running job), then "Video ready" + "Make again" (`InsightVideo.current_video_ids/1`
  — a video from the current cover), or the reason it failed. An unreachable
  render service is refused up front with a flash.

The result is a file to download — the ledger's **Download** / **No logo**
links (`RecipeVideoDownloadController`, see `social_publishing.md` → *Posting by
hand*), next to **Post text** for the caption — and these people can post it from the
recipe's share dialog: as a Reel to **Instagram** and to **Facebook Pages**, as
a video pin to **Pinterest**, and to **TikTok** (see
[`social_publishing.md`](social_publishing.md) → *Posting the insight video* and
*TikTok*).

## How it fits together

The app never renders. It works like the biomed-fact-miner integration: the app builds
the data, an **external render service** does the heavy work, the app stores the result.

```
/professional/recipes  "Make video"
   → InsightVideo.reachable?/0, enqueue/1      (refused up front if the service is down)
   → ObanWorkers.RecipeInsightVideoWorker      (:default queue, one job per recipe)
   → InsightVideo.card/1                       recipe → card (plain data)
   → InsightVideo.Client  POST /render  ───►   scripts/insight_video/server.mjs
                                               headless Chrome + ffmpeg → MP4
   → Storage.put  recipe_insight_videos/<id>-<ts>.mp4  and  …-plain.mp4 (rendered again without the mark)
   → recipe_insight_videos row  → PubSub → the page shows the video + download link
```

| Piece | Where |
|---|---|
| Context: connection, card, generate, latest video | `Mehungry.InsightVideo` |
| HTTP client + behaviour (test seam `:insight_video_client`) | `Mehungry.InsightVideo.{Client, ClientBehaviour}` |
| Stored video | `Mehungry.InsightVideo.Video` (`recipe_insight_videos`) |
| Job | `Mehungry.ObanWorkers.RecipeInsightVideoWorker` |
| Render service + template | `scripts/insight_video/{server,renderer,render}.mjs`, `template.html` |

A render takes well under a minute (measured 2026-12-07 on the home machine: a 14 s
video with 11 ingredients and 6 steps, a 24 s one with 22 ingredients and 14 long
steps). The service does **one at a time** and answers 429
(with `Retry-After`) to a second request; the job then snoozes without counting a
failure. The client waits up to 10 minutes (`:insight_video_timeout_ms`).

## Run the render service

```bash
INSIGHT_VIDEO_TOKEN=<a long random string> node scripts/insight_video/server.mjs
```

Needs Node 22+, `google-chrome` (or `CHROME=/path/to/chrome`) and `ffmpeg`. No npm
packages. Env: `PORT` (default 8822), `HOST` (default `127.0.0.1`),
`INSIGHT_VIDEO_TOKEN` (when set, `/render` requires `Authorization: Bearer <token>`).

| Request | Answer |
|---|---|
| `GET /health` | `200 {"status":"ok","busy":false}` |
| `POST /render` (the card as JSON) | `200 video/mp4`; `401` bad token; `422` unusable card; `429` busy; `500` render failed |

The service only fetches `photo` over http(s) and never reads local files on request.

### Point the app at it

On `/professional/recipes`, open **Video render service**, enter the URL and token, and
press **Save and check**. The values are stored in `app_settings` (`Mehungry.Settings`),
so they apply on both machines and survive deploys. Without saved values the app uses
`INSIGHT_VIDEO_BASE_URL` / `INSIGHT_VIDEO_AUTH_TOKEN`, then `http://127.0.0.1:8822`.

Production can only reach a service that has a public address. While the service runs
on a home machine that means a tunnel (the same arrangement as the fact-miner); always
set a token then. To move it later, run the same three files on any host with Chrome
and ffmpeg and change the URL in the form. Nothing in the app changes.

## The card

`InsightVideo.card/1` builds it; the service draws exactly what it is given.

| Key | What |
|---|---|
| `headline` | The headline on the recipe's newest insight graphic, else the top insight candidate. When that is only the "balanced" fallback, the **recipe title** is the headline instead (a "balanced" headline above a lopsided chart reads as wrong). |
| `title` | The recipe title, shown small above the headline (absent when the title is the headline). |
| `photo` | `recipes.image_url`. A recipe without one gets no video. |
| `macros` | **Per serving**, from `Mehungry.AI.RecipeInsight.macros/1`: the numbers the static graphic shows. |
| `standout` | `"protein"` when the recipe is high in protein; that number pulses once. |
| `claims` | Up to three `recipes.badges` of level `high`, highest first, shown as "High in …". A badge above 300% of the reference value is treated as a data error and left out. |
| `credit` | `Mehungry.Social.RecipeCredit.short/1` ("by Maria"). |
| `brand` | `true`, or `false` for the render without the m3hungry mark (see *Two files per video*). |
| `servings` | `recipes.servings`, shown as "Ingredients · 4 servings". |
| `ingredients` | `RecipeCaption.ingredient_lines/1` — the lines the captions use ("400 g chickpeas"), whole-recipe quantities. At most 40. |
| `steps` | `RecipeCaption.step_lines/1` — the author's steps, whitespace collapsed. At most 30, each cut to 800 characters. |

The service answers 422 beyond those limits, so `card/1` applies them first. Both lists
are optional: without them the video is the 6 s insights clip.

Optional keys the template also understands, not sent by the app today: `focus`
(`{x, y}` 0–1, the point of the photo to keep in view) and `labels` (Greek or other
label text for `protein`, `carbs`, `fat`, `per_serving`, `kcal`, `high_in`).

## By hand, without the app

```bash
node scripts/insight_video/render.mjs --data card.json --out reel.mp4
node scripts/insight_video/render.mjs --data card.json --still 8 --out frame.png   # one frame
node scripts/insight_video/render.mjs --data card.json --serve                     # watch in a browser
```

Here `photo` may also be a path relative to the JSON file.

## How the rendering works

`template.html` draws the card and exposes `seek(t)`, which sets every element to its
state at second `t` (no CSS animations, no timers). `renderer.mjs` serves the template,
the brand fonts and the photo from a local port, opens the page in headless Chrome,
calls `seek` once per frame, and pipes each screenshot into ffmpeg. The same card
always gives the same video. To change the look or the timing, edit `template.html`;
the insights timing is in `seek`, the recipe scenes' in `buildRecipeScenes`.

**Safe area.** The file is 9:16, but Instagram shows only the centre 4:5 of a Reel in
the feed (and roughly the centre 3:4 on the profile grid). Everything that must be read
therefore sits between y=285 and y=1635; above and below is photo and plain background.
The lower-right corner is also kept clear, where Instagram and TikTok draw their buttons. The
ingredient and method lists are the exception: they run down to y=1760, because a
full-screen Reel (checked on Instagram) shows that band above the caption, and a list
that fits one screen reads better than one that pages. Their column ends at x=960, left
of the buttons.

**Cover.** When posted, the cover is the frame at **3.3 s** (`InsightVideo.cover_ms/0`):
the complete nutrition card — headline, donut, macros, claims. Instagram gets it as
`thumb_offset`, TikTok as `video_cover_timestamp_ms`, Pinterest as
`cover_image_key_frame_time` (whole seconds, so 3 s). The Facebook Reels API takes no
cover frame, so Facebook picks its own. Moving the insights' timing in the template
means moving this too.

**First frame.** The photo is fully visible on frame one (no fade-in from dark), for
players and networks that use the first frame as the thumbnail.

## Ingredients and method

All timing is computed in `init` (`buildRecipeScenes`) from the card; the constants are
at the top of the script.

- **4 s** — when the card has ingredients or steps, a panel rises over the insights,
  below the brand lockup and the credit (the photo stays visible above it).
- **Ingredients** — header "Ingredients · N servings", then one row every 0.28 s,
  sliding in from the right. Rows are measured and split into pages that fit the safe
  area (about 12 one-line rows at full size). A list that would spill onto a second
  page is first drawn smaller (`LIST_SCALES`, down to 80 %) and stays on one page when
  that is enough; only a list too long even then pages, at full size. A page is held
  1 s after its last row, then slides away for the next.
- **Method** — the panel slides to the method, and the steps stack like the
  ingredients: a numbered row each, the author's full text at 33 px, paged the same
  way (shrunk to stay on one page when it can, else paged), at the same pace: one row every 0.28 s.
  A full page is held 1 s — a beat to pause on; the viewer pauses the video to read
  it.
- **Outro** — the branded take (`video_url`) ends on a 3.2 s m3hungry.com
  presentation: fade to ink, the mark, "m3hungry.com" and the tagline **"Know what’s
  on your plate"** (`labels.tagline`). The `brand: false` take (`plain_video_url`,
  TikTok) has no outro and ends on the last step. Without recipe scenes the outro
  starts at 4.5 s.
- **90 s cap** — the outro is counted in it; steps are added while they fit (at this pace only an extreme recipe
  reaches it); when they don't all fit, the video
  ends on a "Full method in the recipe" screen (no link and no brand, so the TikTok
  file can carry it too).

Labels (`ingredients`, `serving`, `servings`, `method`, `more_in_recipe`) have English
defaults and can be overridden through `labels` like the others.

**Render time.** Frames are captured as JPEG, and a frame in which nothing moves (the
holds) reuses the previous screenshot: `seek(t, prev)` tells the
renderer whether anything animates between the two times.

## Two files per video

Every video is rendered twice, one after the other, from the same card: with the
m3hungry mark (`video_url`) and with `brand: false` (`plain_video_url` — the
template hides the mark and the outro, and the author's credit moves up into the
mark's place). The
second is what TikTok is sent, because TikTok does not allow an app's own brand
name, logo or link on what it posts (`social_publishing.md` → *TikTok*). Both
are rendered before either is stored, so a failed render leaves nothing behind.
Making a video therefore takes twice as long, and the job's time limit is 22
minutes. Videos made before 2026-12-03 have no `plain_video_url`; make them
again to post them to TikTok.

## Not built

- Any surface for other users, a Greek version, quota metering.

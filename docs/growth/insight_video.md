# Animated recipe insight video (Reels / TikTok / Pinterest video)

The moving version of the recipe insight graphic
([`../implementation/ai/recipe_insight_graphics.md`](../implementation/ai/recipe_insight_graphics.md)):
the recipe's real photo, the headline, the macro donut sweeping in, the grams counting
up, and up to three nutrient claims. Same data and colours as the static card, so the
numbers are always the recipe's own per-serving nutrition.

Format: **vertical 9:16, 1080×1920, 30 fps, H.264, 9 seconds, with a silent AAC
stereo track** (Facebook Reels asks for an audio track; silence satisfies it).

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

The result is a file to download, and these people can post it from the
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

A render takes about two minutes. The service does **one at a time** and answers 429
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
every start time and duration is in `seek`.

**Safe area.** The file is 9:16, but Instagram shows only the centre 4:5 of a Reel in
the feed (and roughly the centre 3:4 on the profile grid). Everything that must be read
therefore sits between y=285 and y=1635; above and below is photo and plain background.
The lower-right corner is also kept clear, where Instagram and TikTok draw their buttons.

**First frame.** The photo is fully visible on frame one (no fade-in from dark), because
networks use that frame as the default thumbnail.

## Two files per video

Every video is rendered twice, one after the other, from the same card: with the
m3hungry mark (`video_url`) and with `brand: false` (`plain_video_url` — the
template hides the mark and the author's credit moves up into its place). The
second is what TikTok is sent, because TikTok does not allow an app's own brand
name, logo or link on what it posts (`social_publishing.md` → *TikTok*). Both
are rendered before either is stored, so a failed render leaves nothing behind.
Making a video therefore takes twice as long, and the job's time limit is 22
minutes. Videos made before 2026-12-03 have no `plain_video_url`; make them
again to post them to TikTok.

## Not built

- Any surface for other users, a Greek version, quota metering.

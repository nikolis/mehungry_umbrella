# Social publishing

How recipes reach Facebook, Instagram, Pinterest and TikTok, who may post what,
and how the app remembers and measures each post. TikTok takes the recipe's
video only — see [*TikTok*](#tiktok).

Two publishers share the same network clients (`Mehungry.Social.{Facebook,
Instagram, Pinterest}`):

- **People posting their own recipes** — this document.
- **The managed bot pipeline** (`Mehungry.Social.Publisher`, scheduled recipes,
  `social_media_post_logs`) — see [`../implementation/ai/ai_bot.md`](../implementation/ai/ai_bot.md),
  which also covers connecting accounts (Instagram connects through Facebook).

## The sharing policy

Two different actions, kept apart in the UI and in the code:

| Action | Who | What leaves the site |
|---|---|---|
| **Share link** | Anyone who can see the page, signed in or not | A link to the canonical page (`/<locale>/browse/:id`, `/<locale>/nutritionists/:slug[/articles/:slug]`, `/meal-plans/:slug`). The author's credit travels with the link, and it dies when the author unpublishes. |
| **Post to my Facebook Page / Pinterest / Instagram** | The recipe's author only | A copy of the recipe (photo + caption) on the author's own account. |

There is no in-app repost. Private content is never shareable by anyone: a
private recipe shows no share control, cannot be posted (below), and is a 404
for everyone who may not see it (`Food.can_view_recipe?/2` — see
[`../implementation/entities/recipe.md`](../implementation/entities/recipe.md)).

**Link sharing** is the `share_links/1` function component (`CoreComponents`):
a Web Share / copy-link button (the `WebShare` hook, labels passed in as
`data-*-label` so they are localized), a Facebook share link and, when the page
has an image, a Pinterest pin link. It is on the recipe detail view, the public
nutritionist profile and the article page; the latter two also set `og_image`
(profile photo / article cover) so the link preview has a picture. Every URL
comes from `MehungryWeb.SeoUrls.url/2`, so it is the same locale-prefixed URL
the page declares as canonical.

## The rule: people post only their own recipes

`Mehungry.Social.share_recipe(user, recipe, platform, opts)` is the single entry
point for a person's post. It refuses a recipe the person did not create
(`{:error, :not_owner}`), a recipe that is private (`{:error, :private_recipe}`
— its link would lead nowhere) and a network that is off for them
(`{:error, :platform_disabled}`), posts through the network client, and records
every successful post. Options: `:pages` (Facebook Page maps), `:board_id` /
`:board_name` (Pinterest), `:text` (the author's edited post text — see
*Editing the text* below).

The web layer repeats the rule so nothing is offered that would be refused:

| Where | Behaviour |
|---|---|
| `/share_social_media/:id/:network` (`HomeLive.Index`) | Opens the share dialog only for the logged-in author of a public recipe; otherwise flashes "You can only post your own recipes." (or the private-recipe message). `?return_to=profile` sends the person back to their Created tab on close. |
| Feed card share menu (`post_card.html.heex`) | "Share link" for everyone; "Post to my Facebook Page / Pinterest / Instagram" only on the viewer's own recipes. |
| `CoreComponents.share_links/1` | Link sharing only (recipe detail, nutritionist profile, article). |
| `CoreComponents.share_button/1` | Copy-link for a person's profile. |
| Profile → Created (post tracking on) | A "Post" action per recipe and network, opening the dialog over the profile. |

## The share dialog

`MehungryWeb.SocialMediaPostComponent` is one dialog for every network:
pick the image, pick where the post goes, read the post as it will be sent,
then post. (On TikTok there is no image to pick, and there are settings to
choose — see [*TikTok*](#tiktok).)

**Two layers.** What the dialog knows and does lives in the core app,
`Mehungry.Social.ShareDialog`, so the web dialog and the mobile API share it:

| Function | Answers |
|---|---|
| `targets/2` | Where can this person post on a network, is the connection still good (`:ok` / `:not_connected` / `:expired`), and what is preselected |
| `preview/3`, `apply_edit/3` | The post as it will be sent, with the author's text applied, the image in effect, and the credit note |
| `post/4` | Sends it through `share_recipe/4` and reports each destination as `%{name, ok, message}` |
| `create_board/2`, `select_instagram_account/2` | The two things a person can change from inside the dialog |

The component holds only the dialog's state, its events and its words.

**Mobile.** The app's dialog is built on the same module through
`MehungryWeb.Api.V1.SocialShareController` — open, preview, post, create a
board, switch Instagram account, and read what was already posted
(`RecipePosts.latest_by_recipe/1`, behind the same `:social_post_tracking`
rollout as the web ledger) (`mobile_api_spec.md` §21). Posting there is
synchronous (the request waits for the networks) and limited to 10 a minute per
person; accounts are still connected on the website only.

```
┌ Post to Facebook · <recipe title> ──────────┐
│ IMAGE                     │ PREVIEW         │
│ [cover] [insight graphic] │ Page name       │
│                           │ caption text…   │
│ POST TO                   │ (editable text) │
│ [x] M3hungry              │ [ image ]       │
│ [ ] Maria's Table         │ 506 characters  │
├─────────────────────────────────────────────┤
│                        [ Post to M3hungry ] │
└─────────────────────────────────────────────┘
```

Two columns from `md` up, one column on phones (controls, then preview). The
footer with the post button is sticky, so it stays in view when the dialog is
taller than the screen. The image choice appears only when the recipe has both
a cover photo and an insight graphic; with one image the preview already shows
it.

**The pieces** are function components in `MehungryWeb.SocialShareComponents`,
shared by every network: `header/1`, `notice/1`, `share_image/1`,
`target_option/1` and `post_preview/1`.

**Where it goes.** Every destination is the same row (`target_option/1`):
thumbnail or initial, name, one line of detail, and a check mark.

| Network | Destinations | Choice | Preselected |
|---|---|---|---|
| Facebook | The person's Pages (`users.facebook_token`) whose token Facebook still accepts, keyed by Page id; detail = category and the linked Instagram handle | Several (checkboxes) | The Page, when there is only one |
| Instagram | `Instagram.linked_accounts/1`; choosing one switches the account in use (`Instagram.connect_from_facebook_pages/2`) | One (radio) | The account in use |
| Pinterest | The person's boards (`Pinterest.get_boards/1`), with "New board" | One (radio) | None; a board just created is selected |

The post button names the destination ("Post to M3hungry", "Post to 2 Pages",
"Pin to Weeknight dinners") and stays disabled until one is chosen, or when the
recipe has no photo (all three networks post an image).

**A connection that stopped working.** When the dialog opens, Facebook is asked
whether each stored Page token is still valid (`Facebook.page_connection/1`, all
Pages at once, 4 seconds at most). A Page whose token is dead (Graph error 190:
expired, password changed, app removed) is left out; when none is left the
dialog shows "reconnect" instead of a list, as it already did for Pinterest. A
check that fails for any other reason — a timeout, Facebook being down — counts
as working, so a flaky check never locks anyone out. The same dead-token error
at posting time reads "The connection to this account has expired. Reconnect it
…" in the result, not Facebook's raw message.

**Timeouts.** Instagram and Pinterest fetch the image from our storage before
they answer a new post, so those calls wait 25 seconds for a reply
(`Instagram.Client`, `Pinterest.create_pin/4`) instead of HTTPoison's 5-second
default, which reported "the network did not answer" on posts that were going
through.

**Several Pages are posted to at the same time** (`Social.share_recipe/4`), so
choosing five costs about as long as the slowest one. Results keep the Pages'
order, and one Page failing does not affect the others.

**The preview.** `Mehungry.Social.PostPreview` (`Social.preview_recipe/2`) is one
struct for every network — `platform`, `image_url`, `title`, `text`, `link`,
`length`, `limit` — and `post_preview/1` draws it: Facebook as Page + text +
photo, Instagram as account + square photo + caption, Pinterest as a tall pin
with title, description and link. The character count is shown against the
network's limit (Instagram 2,200, Pinterest 800; Facebook has none).

**Editing the text.** The text in the preview is a text box: it starts as the
generated caption and the author can rewrite it ("Reset text" brings the
generated one back). The Pinterest title, the link and the image are not
editable. An untouched text is not sent at all — the network client builds it as
always. An edited one is passed to `share_recipe/4` as `:text` and goes out as
`PostPreview.final_text/3` makes it:

**Instagram waits for the image.** An Instagram post is two calls: create a
media container (image URL + caption), then publish it. Instagram fetches and
prepares the image in between and refuses a publish that arrives too early
(`code 9007`, `error_subcode 2207027`, "The media is not ready for
publishing"). `Instagram.post_recipe/3` therefore reads the container's
`status_code` (`Client.container_status/3`) every 2 s, up to 15 times, and
publishes once it is `FINISHED`; a publish that still gets the "not ready"
answer is retried up to 5 times. `ERROR` / `EXPIRED` → `{:error,
{:media_failed, status}}`; never ready → `{:error, :media_not_ready}` — both
shown in plain words in the dialog and the bot's post log. Timings:
`config :mehungry, :instagram_publish_wait` (`interval_ms`, `checks`, `tries`;
0 ms in tests). The same function serves the share dialog and the bot
publisher.

**One root element.** The component has three states — the form
(`#share-form`), "Posting…" with the loading mark (`#share-posting`) and the
results (`#share-results`) — and all three render inside the same
`<div id="share-dialog">`. Keep it that way: when the states were three
different root elements (one with an id, two without), the browser patched the
dialog to an empty element while a post was being sent.

- trimmed; a blank text cannot be posted (the button is disabled);
- for a recipe that came from somewhere else (`author`, `original_url` or
  `license` set — `RecipeCredit.required_text/1`), the source credit is put
  back at the end if the author removed it, and the dialog says so before
  posting. This is what the CC BY-SA imports require. A person's own
  "Recipe by …" line is theirs to drop;
- cut to the network's limit (the body gives way to the credit).

The count under the preview is the length of that final text
(`PostPreview.put_text/3`). Edits are not saved: they apply to this one post.

**The rule: a preview is only ever built by the function that builds the
post.** `PostPreview.build/2` calls `Facebook.caption/1`,
`Instagram.Caption.build/1` and `Pinterest.pin_content/1` — the same functions
`post_recipe_container/4`, `Instagram.post_recipe/3` and `create_pin/4` send —
and the previewed image comes from `Food.share_image_url/3`, the rule behind
`Food.recipe_with_share_image/2`. `post_preview_test.exs` asserts that what
Instagram and Pinterest are sent equals the preview.

**Adding a network** takes one `PostPreview.build/2` clause over its own text
builder, one `preview_card/1` clause for its layout, a `load/2` and
`target_opts/3` clause in `ShareDialog`, and a `copy/1` clause in the dialog.
No new picker or preview markup. The bot review screens can reuse `PostPreview` and `post_preview/1`
as they are (neither checks ownership, since they perform nothing).

**Where the dialog opens.** From the feed it is a route on `HomeLive.Index`
(over the feed); from Profile → Created it opens over the profile via the
`open_share` event, with no page change. Both host the same component and hand
results to `SocialMediaPostComponent.show_results/1`.

### What a post says

The text is built for what each network does with it
(`Mehungry.Social.RecipeCaption` for Facebook / Instagram / TikTok,
`Social.Pinterest.pin_content/2` for pins; both read the same
`Mehungry.Social.RecipeFacts`).

| | Instagram (and TikTok) | Facebook | Pinterest |
|---|---|---|---|
| First line | Title · strongest attribute · time | same | Pin title: `Title – Attribute, 20 min` |
| Second line | Up to two more attributes · kcal per serving | same | Opening of the description: the recipe's description, the attributes, where the recipe lives |
| Ingredients | yes | yes | yes |
| Method | yes, numbered, one line a step | no — the link in the first comment leads to it | yes |
| Nutrition | one line per serving | one line | one line |
| Closing | save / send prompt, onboarding sentence, credit | "Full method in the first comment 👇", onboarding sentence, credit | credit |
| Link | none (not clickable): the site is named in the text | in the **first comment**, not the text: locale page + `utm_source=facebook` (see *The link in the first comment*) | locale page + `utm_source=pinterest` |
| Hashtags | up to 5, brand tag last | up to 2 | none |

```
Greek Salad · Vegan · 20 min
High in fibre · 250 kcal per serving

A fresh summer salad

🛒 Ingredients (2 servings)
• 2 pieces tomato

👩‍🍳 Method
1. Chop everything.

📊 Per serving: 250 kcal · 5 g protein · 12 g fat · 30 g carbs · 6 g fibre

Save this for later 📌
Got your own recipe? Add it at m3hungry.com and get its nutrition calculated.
Recipe by Maria
#vegan #greeksalad #m3hungry
```

Rules:

- **Why the method is on Instagram and not on Facebook.** The goal of a post is
  a save or a share, and the recipes are not hidden. A caption link cannot be
  clicked on Instagram, so a complete recipe is what earns the save; on Facebook
  the link works, so the post gives the ingredients and sends people to the
  method through the link in the first comment.
- **Only earned attributes.** "High in protein" / "High in fibre" follow the EU
  conditions (`Food.NutritionTags`), diet words come from the recipe's linked
  (earned) diet tags. The vitamin and mineral badges (`recipes.badges`) are
  **not** printed in posts: they are judged per serving, and the EU condition is
  per 100 g. Never a health or disease claim.
- **Per-serving numbers need a servings count.** Without one the nutrition line
  and the calories are left out (the only figure would be the whole pot).
- **Language.** Labels and the fixed sentences are English or Greek: the
  publishing pipeline passes the post's language, an author's own share uses the
  recipe's language (`RecipeFacts.language/2`).
- **Links** are the locale-prefixed canonical page with
  `utm_source=<network>&utm_medium=social&utm_campaign=recipe`, so a sign-up is
  attributed to the network (`Accounts.Acquisition`). The page's canonical tag is
  path-only, so the labels don't make a duplicate.
- **The two closing sentences rotate by recipe id** (save / send; "add your own
  recipe" / "plan a week"), so a recipe always gets the same text and the
  dialog's preview equals the post.
- **Fitting Instagram's 2200 characters:** the description goes first, then the
  method is replaced by "Full method at m3hungry.com", then the ingredient list
  is cut short. The first two lines, the nutrition line and the closing block
  (credit included) are always kept. A pin (800 characters) drops nutrition, then
  the method, then the ingredients.

Hashtag selection is described in [`hashtags.md`](hashtags.md) → *Social captions*.

### The link in the first comment (Facebook)

A Facebook photo post never shows a preview card for a link in its own text, and
posts with a link in the text tend to reach fewer people. So the Facebook text
carries no link — it ends with "Full method in the first comment 👇" ("Όλη η
συνταγή στο πρώτο σχόλιο 👇") — and right after the post the Page comments the
link itself, where Facebook shows the full card (the recipe page's `og:image`,
`og:title`, `og:description`):

```
Full recipe and nutrition 👉 https://www.m3hungry.com/en/browse/42?utm_source=facebook&utm_medium=social&utm_campaign=recipe
```

(`RecipeCaption.link_comment/2`; Greek: "Όλη η συνταγή και η διατροφική της αξία 👉 …".)

`Mehungry.ObanWorkers.FacebookLinkCommentWorker` (`:default`, one job per post,
unique on the post id) does it for **every** Facebook post of a recipe — the
share dialog's photo posts (`Social.share_recipe/4`), its Reels
(`Social.VideoPosts`) and the AI bot's posts (`Social.Publisher`). It comments as
the Page (`Facebook.comment/3`, `POST /{post-id}/comments`), which needs
`pages_manage_engagement` — already in the connect scope, so nobody has to
reconnect. The comment's id is not stored; the Oban job is the record.

**Why a comment link sometimes shows no card, and what the job does about it:**

| Cause | What the job does |
|---|---|
| Facebook has not read the page yet — it reads a new URL and fetches its `og:image` in the background, after the comment is up, so the first share shows a bare link or a card without the picture (Facebook says so explicitly when `og:image:width/height` are missing, which ours are) | Asks Facebook to read the URL **first** (`Facebook.scrape_url/2`, `POST /?id=<url>&scrape=true`), then comments. If that reading has no picture yet it waits a minute and asks again (twice), then comments anyway. A failed reading never stops the comment. |
| The page cannot be read — a private recipe's page is not public | A private or deleted recipe gets no comment (the job cancels). |
| The post is not ready — a Reel keeps processing after it is published | Photo posts are commented ~20 s after posting, Reels ~2 min after; a failed comment is retried (5 attempts). |
| The Page was disconnected, or its token expired | The job cancels — retrying cannot help. |

A card can also come out **small** (thumbnail beside the text) rather than
large: Facebook shows the large card for a ~1.91:1 image, and recipe covers are
square. Not addressed yet; a 1200×630 `og:image` variant per recipe would fix it.

**Mobile hand-off.** Screenshots of every state, the design tokens and the
endpoints the app still needs are in
[`../implementation/new_dec_specs/social_share_dialog_mobile_guide.md`](../implementation/new_dec_specs/social_share_dialog_mobile_guide.md).

### Posting the insight video

Where a recipe has an insight video ([`insight_video.md`](insight_video.md)), the
dialog offers it as a third choice beside the cover and the graphic ("Video"),
and the preview becomes a player. It is never preselected.

**Photo and Reel in one go** (Facebook, Instagram — `ShareDialog.photo_and_video_platforms/0`).
With a photo chosen (cover or graphic) and a video available, the dialog shows
"Also post the video as a Reel" (off by default). Ticked, Post sends
`ShareDialog.post/4` with `with_video: true`: the photo post is made at once and
the video is queued as a Reel, to the same destinations with the same text. The
results list both; if one half is refused up front (no video from the current
cover, a Reel still on its way…) it shows as a failed "Photo post" / "Reel" row
beside the other half's results. Both land in the ledger with their own numbers.
Web only; the mobile share endpoints post one or the other.

**What will be posted is always spelled out.** Above the Post button the dialog
says it in words (`#share-what`: "A photo post with the cover photo. No video." /
"A Reel — the recipe's video." / "Two posts: a photo post with …, and a Reel
with the video."), and the button names it ("Post photo to …", "Post Reel to …",
"Post photo + Reel to …"; "Pin video to …" on Pinterest). In the ledger every
Facebook / Instagram post carries a tag — **Photo** or **Reel** — so the two kinds
of the same recipe on the same network are never confused.

| | |
|---|---|
| Networks | **Instagram Reels**, **Facebook Reels**, **Pinterest video pins** and **TikTok** (`Social.video_platforms/0`). |
| Who | Behind `config :mehungry, :social_video_posting` (`true` / `false` / `:owner_only`; now `:owner_only` = the owner account and its recipe partners). The usual rules still apply: own (or a recipe partner's) recipes only, not private, the network enabled. |
| Which video | The newest one made from the recipe's **current** cover (`InsightVideo.current_video/1`). A video made from an earlier cover is not offered. |

**A video post is queued, not made while the dialog waits.** The network fetches
and processes the video first (seconds to a few minutes), so
`ShareDialog.post/4` with `image: :video` only queues it and answers
`ok: true, pending: true`; the dialog says "Posting in the background".

```
ShareDialog.post(user, recipe, "instagram", image: :video, text: …)
   → Social.VideoPosts.queue/5        one social_video_post_attempts row per destination ("pending")
   → ObanWorkers.SocialVideoPostWorker  (:default queue, max_attempts 1, 15-minute timeout)
   → VideoPosts.run/1                 "posting" → Instagram.post_reel/4
        create a REELS container (video_url, caption, share_to_feed, cover at 3.3 s — `InsightVideo.cover_ms/0`)
        ask for its status every 5 s for up to 5 minutes → publish
   → RecipePosts.record (media_type "video") → attempt "posted" → {:social_posts_updated, user_id}
```

On Facebook there is one attempt, and one job, per chosen Page
(`opts[:target_ids]`), and the job runs `Facebook.post_reel/3` instead:

```
POST /{page}/video_reels  upload_phase=start                      → video_id, upload_url
POST upload_url           headers Authorization: OAuth <page token>, file_url: <the MP4's public URL>
POST /{page}/video_reels  upload_phase=finish video_id video_state=PUBLISHED description=<text>
GET  /{video_id}?fields=status   every 4 s for up to 3 minutes
```

Facebook downloads the file itself (`file_url`), so nothing is uploaded from the
app. After `finish` the Reel is on its way and cannot be taken back, so the
status reads only look for Facebook rejecting the video (`video_status:
"error"` → the attempt fails with Facebook's reason); a video still processing
when the wait ends is recorded as posted. The recorded `remote_id` is the
`post_id` from `finish` (what reactions and insights hang off), else the video
id. The wait is `config :mehungry, :facebook_reel_wait, interval_ms:, checks:`.

On Pinterest the job runs `Pinterest.create_video_pin/5` for the chosen board.
Pinterest does not fetch a video by address, so this is the one network where
the app downloads the MP4 from storage and uploads it:

```
GET  <the MP4's URL>                                   the file, into memory (a few MB)
POST /v5/media  {"media_type": "video"}               → media_id, upload_url, upload_parameters
POST upload_url  multipart: every upload_parameter, then the file
GET  /v5/media/{media_id}   every 10 s for up to 8 minutes, until status "succeeded"
POST /v5/pins   title, description, link, board_id,
                media_source {source_type "video_id", media_id, cover_image_key_frame_time 3}
```

Nothing is public before the last call, so a video not processed in time
(`:media_not_ready`) or one Pinterest cannot process makes no pin. If Pinterest
refuses the frame-as-cover form (a 4xx), the pin is asked for once more with the
recipe's photo as `cover_image_url`. The wait is `config :mehungry,
:pinterest_video_wait, interval_ms:, checks:`. Video upload works on the live
API only (`PINTEREST_ENV=live`); the sandbox refuses it.

On TikTok the job runs `TikTok.post_video/3` — see [*TikTok*](#tiktok) for the
calls, the settings the person chooses, and what TikTok allows before it has
audited the app.

`social_video_post_attempts` (`Mehungry.Social.VideoPostAttempt`) keeps the
outcome for when the dialog is long closed: `status` `pending` → `posting` →
`posted` (with `recipe_social_post_id`) or `failed` (with `error`, in words).
Opened again, the dialog shows the last attempt when it is still on its way,
failed, or was interrupted (`ShareDialog.video_status/3`).

Rules worth knowing before changing this:

- **Never retried.** A job that died after Instagram accepted the Reel would
  post it twice, so the job has one attempt and only a `pending` row is ever
  posted. An attempt stuck in `posting` for 20 minutes is reported as "may or
  may not have been made" (`VideoPosts.state/1` → `:unknown`).
- **Never published blind (Instagram, Pinterest).** An image that is slow to
  prepare is published anyway; a video that is not ready after the wait fails
  with `:media_not_ready`. (Facebook has no separate publish call to hold back.)
- One video post per recipe and destination at a time (`:already_posting`).
- **TikTok is told apart when the wait runs out.** Its upload is already in, so
  the post may still appear: the attempt fails with "check your TikTok profile
  before posting again" (`:tiktok_still_processing`), not "post it again".
- The mobile API (`SocialShareController`) passes only `cover` / `graphic`, so
  video is posted from the web only — and it does not know TikTok at all. Its posts listing does say which posts
  were videos (`media_type`, spec §21).
- The wait is `config :mehungry, :instagram_reel_wait, interval_ms:, checks:`.

## TikTok

TikTok is a fourth network for one thing: posting a recipe's insight video to
the person's own account (`Mehungry.Social.TikTok`, Content Posting API, "Direct
Post"). There is no image post and the bot pipeline does not use it
(`Social.video_only_platforms/0`; `Social.all_platforms/0` and
`share_recipe/4` do not include it).

**Connecting.** `/auth/connect/tiktok` → `Ueberauth.Strategy.TikTok` → TikTok's
consent screen (scopes `user.info.basic,video.publish`) → `/auth/tiktok/callback`
→ `TikTok.connect_account/2`, which stores the token in `users.tiktok_token`
with the account's name. Connect-only, never a login. A connection made without
the permission to post is not kept. TikTok's OAuth uses `client_key` where the
standard says `client_id`, so the two requests are made by `Social.TikTok`
itself rather than the `oauth2` library. Disconnecting also revokes the token at
TikTok.

**Tokens.** An access token lives about two hours; the refresh token, months.
Every call reads the stored token again and exchanges it first when it has
under 20 minutes left. TikTok may answer with a new refresh token, and the one
it returns is the one stored. A refused refresh token marks the connection
stale ("reconnect") — unless another process refreshed meanwhile, in which case
that newer token is used. `TikTokTokenRefreshWorker` (01:15 UTC) renews
connections whose refresh token ends within 30 days, so an account nobody posts
from does not lapse.

**The posting screen.** TikTok's Content Sharing Guidelines say what a person
must see and choose before a post, and its audit checks it. The dialog's TikTok
block (`SocialShareComponents.tiktok_settings/1`, fed by
`ShareDialog.post_settings/2` → `TikTok.creator_info/1`) therefore has:

| Required by TikTok | In the dialog |
|---|---|
| The account's nickname | "Posting as …" |
| Who can see the post: a list from the account's own options, **no default** | The select starts on "Choose…"; Post stays disabled until one is picked |
| Comment / Duet / Stitch: off until turned on, greyed where the account has them off | Three unticked boxes |
| Commercial content disclosure, off by default; when on, "Your brand" and/or "Branded content" must be ticked | The switch, the two boxes, and the "Promotional content" / "Paid partnership" label line |
| Branded content cannot be "Only me" | That option is disabled and a chosen "Only me" is cleared |
| The agreement next to the button | "By posting, you agree to TikTok's Music Usage Confirmation" (plus the Branded Content Policy for branded content) |
| A preview, an editable text, and word that processing takes a few minutes | The video player, the text box, the "Posting in the background" result |

The choices are checked again on the server against a fresh `creator_info`
(`TikTok.PostSettings.validate/2`, called by `VideoPosts.queue/5`) and kept on
the attempt (`social_video_post_attempts.options`).

**Posting** (`TikTok.post_video/3`, in the job):

```
GET  <the MP4's URL>                                   the file, into memory (a few MB)
POST /v2/post/publish/video/init/    post_info {title, privacy_level, disable_comment, disable_duet,
                                                disable_stitch, brand_organic_toggle, brand_content_toggle,
                                                video_cover_timestamp_ms 3300}
                                     source_info {source "FILE_UPLOAD", video_size, chunk_size, total_chunk_count 1}
                                     → publish_id, upload_url
PUT  upload_url                      Content-Type video/mp4, Content-Range bytes 0-(n-1)/n
POST /v2/post/publish/status/fetch/  every 10 s for up to 8 minutes, until PUBLISH_COMPLETE or FAILED
```

The file is uploaded rather than fetched by TikTok (`PULL_FROM_URL`) because
TikTok only fetches from an address whose ownership has been proven to it, and
the videos live on the storage host. TikTok reports most refusals in the body
(`error.code`, sometimes with HTTP 200); they become `{:tiktok, code, message}`
and are worded for a person by `TikTok.error_message/2`. The wait is
`config :mehungry, :tiktok_video_wait, interval_ms:, checks:`.

The recorded post (`recipe_social_posts`, `platform "tiktok"`, `media_type
"video"`) has TikTok's public video id as `remote_id`, with a `permalink`, when
TikTok gives one — it does only for a post others can see, after moderation.
Otherwise the `publish_id` stands in and there is no link. No statistics are
read for TikTok (that needs the `video.list` scope).

**Before TikTok has audited the app** (`config :mehungry, :tiktok_audited,
false`; the dialog says so):

- every post goes out as "Only me" (`SELF_ONLY`), whatever is chosen;
- the TikTok account itself must be set to private, or TikTok refuses the post
  (`unaudited_client_can_only_post_to_private_accounts`);
- at most 5 accounts may post through the app in 24 hours.

**Setting it up** (done once, at developers.tiktok.com):

1. Create the app with the products *Login Kit* and *Content Posting API*
   (Direct Post on), scopes `user.info.basic` and `video.publish`, and the
   redirect address `https://www.m3hungry.com/auth/tiktok/callback` (TikTok
   takes https addresses only, so the connect flow cannot be tried on plain
   `http://localhost`).
2. Verify `m3hungry.com` there (TikTok gives a DNS record to add).
3. Set `TIKTOK_CLIENT_KEY` and `TIKTOK_CLIENT_SECRET`.
4. For the audit, send a screen recording of the whole flow (connect → the
   posting screen → the post in TikTok). When TikTok approves, set
   `:tiktok_audited` to `true` and open `:social_platforms` `tiktok:`.

**No m3hungry branding on a TikTok post.** TikTok's Content Sharing Guidelines
("Watermark Guidelines") say an app must not "superimpose or otherwise include
any brand name, logo, watermark, other promotional branding, link or
promotional text" on or in what it posts. So TikTok gets its own form of both
halves of the post (`Social.plain_video_platforms/0`):

- **The video** is the one without the m3hungry mark:
  `recipe_insight_videos.plain_video_url`, picked by `Social.video_url/2` in the
  dialog's preview and in the job. A video made before that file existed has
  none, and the dialog asks for the video to be made again.
- **The text** is `RecipeCaption.build(recipe, network: :tiktok, brand: false)`:
  no link, no invitation to the site, no `#m3hungry` (all five hashtags are the
  recipe's own), and a method too long to fit is dropped instead of replaced by
  "Full method at m3hungry.com". The recipe's own credit ("Recipe by …") stays —
  it names the author, not the app.

## Credit on everything that leaves the site

`Mehungry.Social.RecipeCredit` is the one rule for who is credited, the same
one the recipe page shows (`recipe_source/1`):

- an **imported** recipe (`recipes.author` set) is credited to its source, with
  the source link (`original_url`) and the licence (`license`) — "Source:
  UniTools — theunitools.com · Licensed under CC BY-SA 4.0". This is what the
  CC BY-SA imports require wherever they are reproduced;
- any other recipe is credited to the person who created it ("Recipe by
  Maria", `Accounts.display_name/1`).

Where it is applied:

| Artifact | How |
|---|---|
| Facebook / Instagram caption (`RecipeCaption`) | Credit lines in the closing block, above the hashtags. That block is never trimmed, so Instagram's 2200-character cut keeps it. |
| Pinterest description (`Social.Pinterest`) | Credit in the always-kept suffix; sections are dropped and the body cut before the credit is. |
| Insight card (`MehungryWeb.InsightGraphic`) | A short "by …" line under the wordmark (`RecipeCredit.short/1`). |

The bot pipeline uses the same builders, so its posts carry the same credit.

## Remembering posts: `recipe_social_posts`

`Mehungry.Social.RecipePost` / context `Mehungry.Social.RecipePosts`. One row per
post, written for **every** user from the moment this shipped (there is no
history for earlier posts).

| Column | Meaning |
|---|---|
| `user_id`, `recipe_id` | Author and recipe (rows go with either) |
| `platform` | `facebook` · `instagram` · `pinterest` |
| `media_type` | `image` (default) or `video` (an insight video posted as a Reel) |
| `remote_id` | The network's id: Facebook `post_id`, Instagram media id, Pinterest pin id. Unique per platform |
| `target_id`, `target_name` | Page / Instagram account / board it went to |
| `permalink` | Link to the post, filled in with the first statistics read |
| `posted_at` | When it was posted |
| `stats` | Whichever of `likes comments shares saves reach views clicks` the network returned |
| `stats_fetched_at`, `stats_error` | Last read, and why it failed if it did (last good numbers are kept) |

## Statistics

`Mehungry.Social.PostStats.refresh/2` reads one post through the
`PostStats.Fetcher` behaviour (`:social_post_stats_fetcher`; real implementation
`PostStats.Http`, stubbed in tests). Each number is requested on its own and left
out when the network refuses it, so a missing permission or a retired metric
degrades to the counts that are available.

| Network | Always | With insights | Permissions |
|---|---|---|---|
| Facebook Page post | reactions, comments, shares | reach, views | `pages_read_engagement`, `read_insights` |
| Instagram media | likes, comments | reach, saves, shares, views | `instagram_basic`, **`instagram_manage_insights`** |
| Pinterest pin | — | impressions, saves, clicks (last 90 days) + reactions, comments (lifetime totals); none in the sandbox | `pins:read` |

**Video posts** (`media_type: "video"`) are read the same way, from the same
ids. The one difference: a Facebook Reel's `views` asks for `post_video_views`
(its plays) first, then the image post's metrics. Instagram's `views` and
Pinterest's impressions already cover a Reel and a video pin. No Reel had been
published when this was written, so the Facebook Reel numbers are untested
against the real API; a metric Facebook refuses is left out like any other.

Pinterest reactions and comments come from the same `GET /pins/:id/analytics`
call (`TOTAL_REACTIONS`, `TOTAL_COMMENTS` → `lifetime_metrics`); if Pinterest
answers 400 to the request with them in it, the 90-day numbers are read alone.

On the Created tab every network's line reads in one order — Instagram's:
reached, views, likes/reactions, comments, saves, shares, then Pinterest's
clicks — each under the network's own word (Pinterest's `views` is
"impressions"). A figure that is zero is left out, and a post with nothing but
zeros reads "No activity yet". A Pinterest line that shows impressions, saves
or clicks carries the note "Impressions, saves and clicks: last 90 days",
because its reactions and comments are lifetime totals.

Known limits: Facebook reach exists only for Pages with 100+ likes; Instagram
insights can lag up to 48 hours; an account connected before
`instagram_manage_insights` was requested must reconnect once to grant it.
**Not yet verified against the live API:** whether Instagram insights accept the
Page token the connection stores (Meta's reference names a user token) — if they
are refused the post shows likes/comments only.

`Mehungry.ObanWorkers.SocialPostStatsWorker` (`:default` queue, one job per
person, de-duplicated for 10 minutes) refreshes posts from the last 90 days whose
numbers are older than 30 minutes, then broadcasts `{:social_posts_updated,
user_id}` on PubSub `social_posts:<user_id>`. It is enqueued when the owner opens
the Created tab, after each post, and by "Refresh numbers" (forced, 30-second
de-duplication). No cron.

## Profile → Created as a posting ledger

`MehungryWeb.ProfileLive.CreatedStudio`, rendered by `ProfileLive.Index` for the
owner on `/profile` when **both** hold:

1. post tracking is rolled out to them (`Mehungry.Social.post_tracking_enabled?/1`,
   see *Rollout switches*), and
2. they have switched their profile to **content creator**
   (`user_profiles.profile_type = "content_creator"`,
   `Accounts.content_creator?/1`).

The switch is a two-option control ("Normal" / "Content creator") at the top of
the owner's Created tab, shown only where (1) holds. It is the person's own
setting, saved with `Accounts.set_profile_type/2`, and `"normal"` is the default
— so nobody gets the ledger without choosing it, and switching back restores the
card grid exactly as it was. Posting itself does not depend on the switch: the
share dialog and the feed's "Post to my …" actions work for a normal profile too;
only the ledger and its statistics are the content creator's view.

One row per recipe with a fixed slot per enabled network: the latest post (target,
date, numbers, link), earlier posts folded away, "Post again"; or "Not posted" +
"Post"; or "Account not connected" + "Connect". A video post carries a small tag
("Reel", or "Video pin" on Pinterest). A slot also says where a background video
post stands (`VideoPosts.open_by_recipe/1`): "Posting the video to …" while it
runs, and a failed or interrupted one stays there with its reason until the next
video post to that destination goes through. The line updates by itself when the
job finishes (`{:social_posts_updated, user_id}`). A summary line totals recipes,
posted recipes, people reached and likes; filters: All / Posted / Not posted.
Everyone else — a normal profile, anyone outside the rollout, and every visitor
on `/profile/:id` — sees the plain card grid.

**Recipe partners.** Accounts grouped as recipe partners
(`Mehungry.Accounts.RecipePartners`, `RECIPE_PARTNER_GROUPS`) share one Created
list, and the ledger follows it: it shows every partner's recipes and the posts
each partner made from their own accounts (`RecipePosts.list_for_user/1` and
`VideoPosts.open_by_recipe/1` take the list of partner ids), opening the tab or
"Refresh numbers" enqueues a `SocialPostStatsWorker` job per partner (each
re-reads its own posts with its own tokens), and the tab subscribes to every
partner's `social_posts:<id>` topic. Partners may **post each other's recipes**
(`Social.check_share/3` / `share_recipe/4` accept the author or a recipe partner,
via `RecipePartners.partner?/2`; video posts go through the same check), each
from their own connected accounts, so the post is recorded under the poster.
They may also make a partner recipe's insight video ("Make video",
[`insight_video.md`](insight_video.md)) and its insight graphic ("Make graphic":
`RecipeSocialGraphicWorker` with no `user_id`, so the admin/bot path that does
not charge the `graphic_generation` quota; `Food.current_social_graphic_ids/1`
marks the rows that already have a graphic from the current cover). Both
controls are on each public recipe with a cover photo, for the people video
posting is on for. So on Instagram and Facebook each of them can post the plain
photo, the photo with the insight graphic, or the video (Reel), and the ledger
reads the numbers of all of them — image posts and Reels alike
(`PostStats.Http`: Facebook counts + reach/views, a Reel's views being its
plays; Instagram likes/comments + reach/saves/shares/views). Only the author deletes a recipe: a
partner's row has no Delete. `/api/v1/me/social/posts` returns the same shared
set, and the API share endpoints accept a partner's recipe too. The feed's
"Post to my …" menu stays author-only.

**Posting by hand.** For networks that are not connected (TikTok while it is
unaudited, or any other app), every ledger row has **Post text**
(`show_post_text` in `ProfileLive.Index`): a dialog with the caption in its
Instagram form (`Social.Instagram.Caption.build/1` — the whole recipe, no links,
≤ 2,200 characters), a character count and a **Copy text** button (the `Copy`
JS hook). A ready video (`Video ready`) has **Download** and **No logo** links to
`GET /profile/recipes/:id/video/download[?plain=1]`
(`MehungryWeb.RecipeVideoDownloadController`): it checks
`Social.video_posting_enabled?/1` and `RecipePartners.partner?/2`, then
redirects to the stored MP4 of the current video (`video_url`, or
`plain_video_url` without the m3hungry mark) with Supabase's `?download=<name>`
so the browser saves it as `<recipe-title>.mp4` instead of playing it. Same
people, same recipes as the ledger; nothing is proxied through the app.

## Rollout switches

| Setting | Values | Now |
|---|---|---|
| `config :mehungry, :social_platforms` | per network `true` / `false` / `:owner_only` | Instagram and TikTok `:owner_only` |
| `config :mehungry, :tiktok_audited` | `true` / `false` — whether TikTok has audited the app (the dialog's "Only me" note) | `false` |
| `config :mehungry, :social_post_tracking` | `true` / `false` / `:owner_only` | `:owner_only` |
| `config :mehungry, :social_video_posting` | `true` / `false` / `:owner_only` | `:owner_only` |
| `SOCIAL_PLATFORMS_DISABLED` (runtime) | comma list, only turns networks off | unset |

`:owner_only` means the account in `config :mehungry, :admin_email` **and its
recipe partners** (`RecipePartners.grouped_with?/2`, the group set by
`RECIPE_PARTNER_GROUPS`) — for every switch above: Instagram, TikTok, post
tracking and video posting. Both are
`true` in dev. Flip them to `true` once Meta's App Review approves
`instagram_basic`, `instagram_content_publish`, `instagram_manage_insights`,
`pages_show_list`, `pages_read_engagement`, `read_insights` and
`business_management`. The ownership rule and post recording are **not** behind
a switch.

Opening post tracking does not put the ledger in front of everyone: it only
makes the content-creator profile switch available. Until then the switch is
shown to the owner account alone.

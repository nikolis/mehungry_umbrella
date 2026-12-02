# Social publishing

How recipes reach Facebook, Instagram and Pinterest, who may post what, and how
the app remembers and measures each post.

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
`:board_name` (Pinterest).

The web layer repeats the rule so nothing is offered that would be refused:

| Where | Behaviour |
|---|---|
| `/share_social_media/:id/:network` (`HomeLive.Index`) | Opens the share dialog only for the logged-in author of a public recipe; otherwise flashes "You can only post your own recipes." (or the private-recipe message). `?return_to=profile` sends the person back to their Created tab on close. |
| Feed card share menu (`post_card.html.heex`) | "Share link" for everyone; "Post to my Facebook Page / Pinterest / Instagram" only on the viewer's own recipes. |
| `CoreComponents.share_links/1` | Link sharing only (recipe detail, nutritionist profile, article). |
| `CoreComponents.share_button/1` | Copy-link for a person's profile. |
| Profile → Created (post tracking on) | A "Post" action per recipe and network, opening the dialog over the profile. |

`SocialMediaPostComponent` (the share dialog) only collects the target (Pages,
board, Instagram account) and calls `share_recipe/4`.

**Which image is posted.** The share dialog shows the image that will go out
(`Food.share_image_options/1`). A recipe with a generated insight graphic offers
both the graphic and the cover photo; the graphic is the default only when it
was built from the recipe's current cover (`recipe_social_graphics.source_image_url`
equals `recipes.image_url`). A graphic made from an earlier cover — or before the
source was recorded — is still selectable but flagged, so a replaced cover never
goes out with its old photo unnoticed. The pick is applied by
`Food.recipe_with_share_image/2`.

**Where the dialog opens.** From the feed it is a route on `HomeLive.Index`
(over the feed); from Profile → Created it opens over the profile via the
`open_share` event, with no page change. Both host the same component and hand
results to `SocialMediaPostComponent.show_results/1`.

The caption is shared across networks: `Mehungry.Social.RecipeCaption`
(see [`hashtags.md`](hashtags.md)).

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
| Facebook / Instagram caption (`RecipeCaption`) | Credit lines in the footer, above the link. The footer is never trimmed, so Instagram's 2200-character cut keeps it. |
| Pinterest description (`Social.Pinterest`) | Credit in the always-kept suffix, before the hashtags; sections are dropped and the body cut before the credit is. |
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
owner on `/profile` when `Mehungry.Social.post_tracking_enabled?/1` is true.
One row per recipe with a fixed slot per enabled network: the latest post (target,
date, numbers, link), earlier posts folded away, "Post again"; or "Not posted" +
"Post"; or "Account not connected" + "Connect". A summary line totals recipes,
posted recipes, people reached and likes; filters: All / Posted / Not posted.
Everyone else — and every visitor on `/profile/:id` — sees the plain card grid.

## Rollout switches

| Setting | Values | Now |
|---|---|---|
| `config :mehungry, :social_platforms` | per network `true` / `false` / `:owner_only` | Instagram `:owner_only` |
| `config :mehungry, :social_post_tracking` | `true` / `false` / `:owner_only` | `:owner_only` |
| `SOCIAL_PLATFORMS_DISABLED` (runtime) | comma list, only turns networks off | unset |

`:owner_only` means the account in `config :mehungry, :admin_email`. Both are
`true` in dev. Flip them to `true` once Meta's App Review approves
`instagram_basic`, `instagram_content_publish`, `instagram_manage_insights`,
`pages_show_list`, `pages_read_engagement`, `read_insights` and
`business_management`. The ownership rule and post recording are **not** behind
a switch.

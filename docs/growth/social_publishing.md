# Social publishing

How recipes reach Facebook, Instagram and Pinterest, who may post what, and how
the app remembers and measures each post.

Two publishers share the same network clients (`Mehungry.Social.{Facebook,
Instagram, Pinterest}`):

- **People posting their own recipes** — this document.
- **The managed bot pipeline** (`Mehungry.Social.Publisher`, scheduled recipes,
  `social_media_post_logs`) — see [`../implementation/ai/ai_bot.md`](../implementation/ai/ai_bot.md),
  which also covers connecting accounts (Instagram connects through Facebook).

## The rule: people post only their own recipes

`Mehungry.Social.share_recipe(user, recipe, platform, opts)` is the single entry
point for a person's post. It refuses a recipe the person did not create
(`{:error, :not_owner}`) and a network that is off for them
(`{:error, :platform_disabled}`), posts through the network client, and records
every successful post. Options: `:pages` (Facebook Page maps), `:board_id` /
`:board_name` (Pinterest).

The web layer repeats the rule so nothing is offered that would be refused:

| Where | Behaviour |
|---|---|
| `/share_social_media/:id/:network` (`HomeLive.Index`) | Opens the share dialog only for the logged-in author; otherwise flashes "You can only post your own recipes." `?return_to=profile` sends the person back to their Created tab on close. |
| Feed card share menu (`post_card.html.heex`) | Network entries appear only on the viewer's own recipes. Copy-link / Web Share stay for everyone. |
| `CoreComponents.share_button/1` | Copy-link only. |
| Profile → Created (post tracking on) | A "Post" action per recipe and network. |

`SocialMediaPostComponent` (the share dialog) only collects the target (Pages,
board, Instagram account) and calls `share_recipe/4`.

The caption is shared across networks: `Mehungry.Social.RecipeCaption`
(see [`hashtags.md`](hashtags.md)).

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
| Pinterest pin | — | impressions, saves, clicks (last 90 days; none in the sandbox) | `pins:read` |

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

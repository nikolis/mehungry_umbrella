# TikTok video posting: handover (2026-12-03)

Where the work stands and what to do next. The design itself is in
[`social_publishing.md`](social_publishing.md) → *TikTok*; this file is the
to-do list and can be deleted once TikTok is live.

## State

- Merged into `master` on 2026-12-04 (merge commit `f5ab8f2dd`) and deployed
  the same day. The TikTok credentials are **not** set in production yet, so
  the connect link does nothing useful until step 4 below.
- Full suite passes (core 2280, web 1169). `BasketChannelTest` fails now
  and then in the full run only and passes alone (known).
- **Never run against the real TikTok API.** Everything is tested against a stub
  (`Mehungry.Social.TikTokHttpStub`). There is no TikTok developer app yet, so
  there are no credentials.
- The commit also carries caption work that was already uncommitted on
  `seasonality-app` before the TikTok work started (`Social.RecipeFacts`, the
  reworked `RecipeCaption`, Pinterest/Facebook/Instagram caption changes,
  `docs/growth/hashtags.md`). The TikTok caption is built on it, so the two
  could not be split.
- Left out of the commit: the untracked `m3hungry.com-audit/` folder (an SEO
  audit, unrelated).

## What was built

| Piece | Where |
|---|---|
| Client: OAuth, token refresh, creator info, Direct Post upload, status polling | `Mehungry.Social.TikTok`, `TikTok.Token` |
| The per-post settings and TikTok's rules for them | `Mehungry.Social.TikTok.PostSettings` |
| Connect flow | `Ueberauth.Strategy.TikTok`, `AuthController` (`provider: :tiktok`), Profile → Connections card |
| Posting screen | `SocialShareComponents.tiktok_settings/1` + `tiktok_consent/1`, `SocialMediaPostComponent` |
| Queue and job | `Social.VideoPosts` (`options` on the attempt), existing `SocialVideoPostWorker` |
| Nightly token renewal | `TikTokTokenRefreshWorker`, cron `15 1 * * *` |
| Video without the m3hungry mark | `recipe_insight_videos.plain_video_url`, `InsightVideo.generate/1` renders twice, `Social.video_url/2` picks the file, `scripts/insight_video/template.html` (`brand: false`) |
| Caption without the brand | `RecipeCaption.build(…, network: :tiktok, brand: false)` via `TikTok.caption/1` |
| Migrations | `20261203200000_add_tiktok_video_posting`, `20261203210000_add_plain_video_url_to_recipe_insight_videos` |

Switches: `config :mehungry, :social_platforms` `tiktok: :owner_only`;
`config :mehungry, :tiktok_audited, false`.

## Next steps, in order

1. **Locally:** `mix ecto.migrate` (production ran both migrations on deploy).
2. **Restart the render service** (`scripts/insight_video/server.mjs`) so it
   uses the changed template. Not checked whether it reads the template fresh on
   every render.
3. **Create the TikTok developer app** (owner only, developers.tiktok.com →
   Manage apps). Portal labels may differ slightly:
   - app name without "TikTok" in it, icon, category, description;
   - Terms of Service and Privacy Policy URLs on `www.m3hungry.com`;
   - platform Web, website `https://www.m3hungry.com`;
   - products **Login Kit** (redirect URI
     `https://www.m3hungry.com/auth/tiktok/callback`) and **Content Posting
     API** with **Direct Post** on;
   - scopes `user.info.basic`, `video.publish`;
   - verify the domain `m3hungry.com` with the DNS TXT record TikTok gives;
   - copy the Client key and Client secret.
4. `fly secrets set TIKTOK_CLIENT_KEY=… TIKTOK_CLIENT_SECRET=…`
5. Setting the secrets restarts the machines; no new deploy is needed for
   them.
6. **First real test** (TikTok takes https redirects only, so this cannot be
   done on localhost):
   - set the TikTok account to **private**;
   - Profile → Connections → connect TikTok;
   - on `/professional/recipes`, "Make video" for one recipe (existing videos
     have no unmarked file and are not offered on TikTok);
   - open the share dialog → TikTok, check Post is disabled until privacy is
     chosen, post as "Only me";
   - watch the ledger line go from posting to posted and find the video in the
     TikTok app.
7. **Submit for audit** with a screen recording of step 6 (connect → posting
   screen → the post in TikTok). On approval set `:tiktok_audited` to `true`
   and widen `tiktok:` in `:social_platforms` when wanted.

## Not verified — check these first when something fails

- **Whether the key and secret work before the app is submitted.** They may
  only work in TikTok's sandbox mode. If connecting is refused: create a sandbox
  for the app in the portal, add the TikTok account as a target user, use the
  sandbox's key and secret.
- **The real API's answers.** Field names and error codes follow TikTok's
  documentation as read on 2026-12-03; none were seen live. The first real post
  is the test of `TikTok.post_video/3` (init → upload → status).
- **Legal notice.** The TikTok row gives the processing location as "EU / US /
  Singapore" — a guess, to be confirmed
  (`controllers/legal_notice_html/index.html.heex`).
- **The audit's view of the video.** The m3hungry mark and brand text are gone
  from what TikTok gets, but the nutrition card itself is app-generated
  content; TikTok's page says nothing either way about that.

## Known limits (by choice)

- Before the audit every post is "Only me", the account must be private, and at
  most 5 accounts can post in 24 hours.
- No TikTok statistics in the ledger (needs the `video.list` scope).
- The mobile share endpoints do not know TikTok (404; never listed in
  `platforms`). The approved plan said 422; changed so the shipped app is not
  offered a network it cannot post to. `connected_accounts` does list `tiktok`.
- Making a video takes about twice as long (two renders); the job's time limit
  is 22 minutes.
- A private post has no public id, so the ledger has no link for it.

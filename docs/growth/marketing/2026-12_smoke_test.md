# December 2026 smoke test — €150 / 7 days

**Status:** ready to launch (tracking live since prod v123, 2026-12-01).
**Launch date (day 1):** `____-__-__` · **Review date (day 8):** `____-__-__`

## What this test is for

Tell us **within one week** whether the setup works: do ads reach the right people, do they click,
do they engage with the page, and does anyone register? It is a **sanity check, not a verdict**:
with ~€150, each channel produces roughly 0–8 sign-ups, which is too few to compare channels, price a
sign-up, or say anything about ROI. Day 8 is for **fixing what's broken and choosing the next step**.

| | Google Search — primary | Facebook/Instagram — secondary |
|---|---|---|
| Audience | Nutritionists / dietitians looking for practice software | People who want to manage their own diet (self-guided) |
| Market | UK + Ireland | UK + Ireland |
| Budget | **€100** (~€14/day) | **€50** (~€7/day) |
| Goal setting | Maximise clicks, max CPC €3 | Traffic → landing page views (no Pixel) |
| Destination | `/en/for-nutritionists` → "Start your practice" → `/register?plan=pro` | `/en/eat-well` (self-guided page) → `/register` |
| Build sheet | [`google_ads_nutritionists.md`](google_ads_nutritionists.md) | [`meta_ads_self_guided.md`](meta_ads_self_guided.md) |
| `utm_campaign` | `uk_nutri_search_test` | `uk_selfguided_test` |

Expected volume: Google ~35–50 clicks → 0–3 sign-ups. Facebook ~50–120 clicks → ~2–8 sign-ups.

**Judge the Google test on click-through rate, cost per click, search-term quality and on-page
engagement, not on registrations** — 0–3 sign-ups is noise. Treat any sign-up as a bonus and write to
that person yourself. The ads and the page sell practice tooling plus a public profile page; they do
not promise client discovery, because the directory is still empty (see [`strategy.md`](strategy.md)).

## Pre-launch checklist

- [ ] **GA4:** Admin → Events → mark `sign_up` as a key event.
- [ ] **GA4 ↔ Google Ads:** link the accounts; in Google Ads import the GA4 `sign_up` conversion
      (secondary conversion for now — we bid on clicks).
- [ ] **GA4 internal traffic:** your own visits are already suppressed when signed in as a team account;
      also avoid clicking your own ads (it spends budget and skews CTR).
- [x] **Clarity:** create a project at clarity.microsoft.com → `fly secrets set CLARITY_PROJECT_ID=<id>`
      (restarts machines, no deploy) — done 2026-12-02. Still to check by hand: Clarity's form masking
      is on (Settings → Masking, default "balanced" is fine).
- [ ] **End-to-end tracking test:** in a private window, open
      `https://www.m3hungry.com/en/welcome?utm_source=test&utm_medium=test&utm_campaign=tracking_check`,
      register a throwaway account → `/professional/analytics` shows a `test / test` row. Delete the
      throwaway user afterwards.
- [ ] **Walk both funnels in English as a stranger** on a phone: ad destination → registration → confirm
      email → first useful screen. Note anything Greek, broken, or paywalled.
- [ ] **Moat check** (from [`../growth_plan.md`](../growth_plan.md)): the conditions a UK dietitian would
      try first (e.g. type 2 diabetes, IBS, hypertension, PCOS, high cholesterol) have research behind them;
      an AI draft for a test client looks credible.
- [ ] Google Ads: campaign built per build sheet, **end date set to day 7**, billing added.
- [ ] Meta: campaign built per build sheet, **end date set to day 7**, ads approved.

## Daily routine (5 minutes)

| Day | Do | Don't |
|---|---|---|
| 1 | Confirm both campaigns are spending and ads are approved; click-through visible in Google Ads | Panic about day-1 numbers |
| 2–3 | Google → Insights / **Search terms**: add irrelevant searches as negatives | Edit Meta ads (resets its learning) |
| 4–5 | Glance at Clarity recordings (5–10 sessions); note where people stop | Raise budgets |
| 6–7 | Let it run; campaigns end on day 7 | Start new creatives mid-test |

Write anything notable in the log below the same day.

## Day-8 review

### Where to look

| Number | Where |
|---|---|
| Impressions, clicks, CTR, CPC, spend (Google) | Google Ads → Campaigns |
| Search terms that triggered ads | Google Ads → Insights and reports → Search terms |
| Reach, link clicks, landing page views, CTR, CPC, spend (Meta) | Meta Ads Manager → Campaigns |
| Sign-ups / confirmed / paid per campaign | `/professional/analytics` → "Sign-ups by source" (counts everyone, consent or not) |
| What visitors did on the page | Clarity → Recordings + Heatmaps (filter by URL contains `utm_campaign=…`) |
| Engagement and conversions of consented visitors | GA4 → Reports → Acquisition → Traffic acquisition (session campaign) |
| Trials started (Pro) | `/professional/analytics` "Paid / trial" column; Stripe dashboard |

### Signs to read — per channel

**Google (nutritionists)**

| Sign | Healthy | Weak | Means |
|---|---|---|---|
| CTR | ≥ 3% | < 2% | Ads / keywords don't match what searchers want |
| Avg CPC | ≤ €3 | > €4 | Market is expensive; tighten keywords or test cheaper markets later |
| Search terms | Mostly practitioners looking for software | Students, jobs, consumer diet apps | Add negatives; adjust match types |
| Clarity | Scrolling past the hero, reaching practice / pricing | Leaving in < 10 s | Landing page message mismatch |
| Sign-ups | ≥ 1 | 0 with good engagement | Registration or offer friction |
| Trial started | any | — | Strong early signal; follow that user personally |

**Facebook (self-guided)**

| Sign | Healthy | Weak | Means |
|---|---|---|---|
| Link CTR | ≥ 1% | < 0.6% | Creative doesn't stop the scroll / wrong audience |
| CPC (link) | ≤ €1 | > €1.50 | Creative or audience too broad/narrow |
| Landing page views / link clicks | ≥ 70% | < 50% | Page too slow on mobile, or accidental clicks |
| Clarity (`/en/eat-well`) | Scrolling through the benefits, reaching pricing | Bounce from the hero | Hero message doesn't match the ad |
| Sign-ups | ≥ 3 | 0 | Offer / registration friction |
| Confirmed emails / sign-ups | ≥ 60% | < 40% | Confirmation email friction (check spam, wording) |

### Decision options on day 8

1. **Google healthy-ish** (CTR ≥ 3%, engaged visitors, any sign-up) → continue Google to ~€200 total
   before judging (strategy Phase 1). Apply search-term negatives first.
2. **Google clicks but nobody engages** → pause, fix the nutritionist landing message, relaunch.
3. **Google CTR < 2%** → rewrite ads once (new headlines from the build sheet), relaunch for 7 days.
4. **Facebook meets CTR + CPC + engagement** → keep it at ~€7/day; add the Meta Pixel (consent-gated)
   so it can later optimise for sign-ups.
5. **Facebook misses** → stop it; rework the `/eat-well` hero and the ad angle together before trying again.
6. **Both fail on engagement** → the problem is the page/offer, not the channel. Fix before spending more.

Record the decision and why in the log.

## Results log

> **Tracking caveat (found 2026-12-01).** Until the consent-redirect fix is deployed, clicking
> "Accept" on the cookie banner reloaded the page **without** its `utm_*` / `gclid` parameters. For
> visits before that deploy: GA4 shows consented ad visitors as *direct*, Google Ads cannot link the
> `sign_up` conversion to the click, and no Clarity recording URL contains `utm_campaign=`. The
> server-side "Sign-ups by source" table is unaffected — trust it for those days. Write the deploy
> date here when it ships: 2026-12-01 (in production by v129).

> **Funnel fixes (deployed 2026-12-01, v129).** From
> the walk-through of `/for-nutritionists` → register → `/upgrade` → Stripe: the page after checkout
> now links to the nutritionist profile and hides the subscribe buttons while the plan activates;
> the registration page links Terms + Privacy and can be scrolled clear of the cookie banner; the
> landing page says a card is required for the free month; prices carry a "billed in euros" note;
> "Priority support" is gone from the Plus card. `CLARITY_PROJECT_ID` was set on Fly on 2026-12-02
> (Clarity project `m3hungry`; the tag is served only after the visitor accepts cookies — checked on
> `/en/eat-well`). **Still open:** check the Turnstile widget on a real phone.

### Day-by-day

| Day | Date | Google spend | G clicks | G CTR | Meta spend | M link clicks | M CTR | Sign-ups (G / M / other) | Notes |
|---|---|---:|---:|---:|---:|---:|---:|---|---|
| 1 | | | | | | | | | |
| 2 | | | | | | | | | |
| 3 | | | | | | | | | |
| 4 | | | | | | | | | |
| 5 | | | | | | | | | |
| 6 | | | | | | | | | |
| 7 | | | | | | | | | |

### Day-8 summary

| | Google | Facebook |
|---|---|---|
| Spend | | |
| Impressions | | |
| Clicks | | |
| CTR | | |
| Avg CPC | | |
| Sign-ups (from `/professional/analytics`) | | |
| Confirmed | | |
| Trials / paid | | |
| Clarity observations | | |
| Top wasted search terms / audience notes | | |

**Decision:**

**Why:**

**Next test file:**

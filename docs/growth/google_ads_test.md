# Google Ads — first registration test (€100–140)

**Status (2026-12-01):** tracking built, campaign not yet launched.
**Question this test answers:** do English-speaking nutritionists click, and does the landing page
turn clicks into registrations? It does **not** measure ROI — the budget buys ~40–60 clicks and
the nutritionist plan has a 30-day trial, so trials/payments come later (see "After the test").

## Who and where

- **Audience:** nutritionists / dietitians (Pro tier, €29.90/mo, 30-day trial). Not consumers —
  the public directory is empty outside Greece, so consumer ad clicks would land on the waitlist.
- **Markets:** UK + Ireland only. US deferred (HIPAA/BAA question for client records).
- **Pre-check:** the moat gates in [`growth_plan.md`](growth_plan.md) (condition coverage, AI plan
  quality) should be green — a trial that opens an empty condition churns.

## Campaign setup

- One **Search** campaign, one tight ad group; **exact + phrase match** only — e.g.
  "dietitian software", "nutritionist practice management software", "meal plan software for
  dietitians", "nutrition client management software". Bid on both "dietitian" and
  "nutritionist" (protected title in the UK vs not).
- **Negatives from day one:** jobs, course, degree, salary, free, download, near me, NHS, career.
- Schedule weekdays ~08:00–20:00 local; **~€7/day for 2–3 weeks**, not burned in 4 days.
- No Display / Performance Max. Check the account for a new-advertiser credit offer.
- Final URL: the English nutritionist landing page (`/en/welcome` → "Start your practice" →
  `/register?plan=pro`), always with UTMs:
  `?utm_source=google&utm_medium=cpc&utm_campaign=uk_nutritionists_test&utm_term={keyword}`.
  Keep auto-tagging on too.

## Tracking (built 2026-12-01)

Details in [`../implementation/infrastructure/google_analytics.md`](../implementation/infrastructure/google_analytics.md#sign-up-attribution).

| Piece | What it gives you | Setup left to do |
|---|---|---|
| Server-side sign-up attribution (`user_acquisitions`) | Sign-ups / confirmed / paid per campaign, **all** visitors incl. cookie-decliners — `/professional/analytics` | none (deploy) |
| GA4 `sign_up` event (already existed) + Consent Mode `ad_storage`/`ad_user_data` | Google Ads conversion import + bidding signal | GA4: mark `sign_up` as key event; link GA4 ↔ Google Ads; import the conversion |
| Optional Ads tag `GOOGLE_ADS_ID` | Ads-native conversion tags | only if not importing from GA4 |
| Microsoft Clarity `CLARITY_PROJECT_ID` (consented visitors only) | Heatmaps + replays of what ad visitors do | create project at clarity.microsoft.com, `fly secrets set CLARITY_PROJECT_ID=…` |

## Decision at ~€120 spent

| Result | Meaning | Action |
|---|---|---|
| CTR < 2% | Ads/keywords don't connect | Rewrite ads once, retest |
| Good CTR, Clarity shows fast exits, 0 sign-ups | Landing page doesn't convince | Fix page before more spend |
| ≥1 sign-up per ~50 clicks, visitors scroll | Basic machine works | Phase 1: ~€300 Google, then add a small Meta test |
| A sign-up that starts a trial | Strong early signal | As above + follow that user's activation closely |

Never raise spend to get past a failed gate.

## After the test (if it passes)

Phase 1 (~€300–400, optimise toward `trial_start`) → Phase 2 conversion validation (cost per trial
≤ €80, trial→activated ≥ 40% in 7 days) → ROI check ~30 days after the first trials
(trial→paid ≥ 25%, CAC ≤ ~€120 ≈ 4-month payback) → scale ≤ 20–30%/week, add Meta, AU/CA.
Server-side Stripe-webhook conversions (trial started / first payment → GA4 Measurement Protocol,
Google Ads offline import, Meta CAPI) are the next tracking step, needed before optimising to trials.

## Log

| Date | Spend | Clicks | CTR | Sign-ups | Trials | Notes |
|---|---:|---:|---:|---:|---:|---|
| | | | | | | |

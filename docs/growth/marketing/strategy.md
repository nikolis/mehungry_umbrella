# Paid acquisition strategy

Written 2026-12-01. Ties to the product foundation
([`../../features/product_foundation.md`](../../features/product_foundation.md)): the product brokers
a relationship between a person changing how they eat and a professional nutritionist. Paid
acquisition serves that by (1) landing **nutritionists** — the paying, supply side — and (2) bringing
**people who manage their own diet** onto the content and tools, the future clients.

## Audiences

| Audience | What they buy | Price | Why / role |
|---|---|---|---|
| **Nutritionists / dietitians** (primary) | Pro: client files, booking + calendar sync, progress charts, graded PubMed research per condition, AI meal-plan drafts they approve, public SEO profile | €29.90/mo or €290/yr, **30-day free trial** (card up front) | Highest value per user; each one brings clients (B2B2C). The research→client loop is the differentiator vs Healthie / Practice Better / Nutrium. |
| **Self-guided** (secondary) | Free: nutrition across all tracked nutrients, recipes with nutrition worked out, meal calendar, shareable shopping lists, 2 AI meal plans to try. Plus €9.99/mo for more AI | Free → €9.99 | Cheap to reach, measures the consumer funnel; future clients for nutritionists. Low revenue per user — don't expect ads here to pay back soon. |
| Clients of a nutritionist | Free | — | Not advertised to; they arrive via their nutritionist. |

**Not advertised yet:** "find a nutritionist" to consumers, and "clients find you" to nutritionists.
The directory has **no public profiles at all** yet (2026-12-01), so both would be promises we can't
keep: consumer clicks would land on the waitlist, and a nutritionist would be listed in an empty
directory with almost no traffic. Nutritionist ads sell the practice tooling and the public profile
page as a feature. `/for-nutritionists` and `/eat-well` therefore carry no link of their own to the
directory, and the directory's empty state says it is just opening. Restore a discovery claim per
market once it has real public profiles (about 5) and Search Console impressions on `/nutritionists/*`.

## Markets

- **Now:** UK + Ireland (English, GDPR like home, close time zone, EUR/GBP via Stripe).
- **Next:** Australia, Canada. Terminology: UK "dietitian" is a protected title, "nutritionist" isn't;
  AU uses "APD" (Accredited Practising Dietitian).
- **Deferred:** US — client records hold health data; practitioners will ask for HIPAA readiness / a BAA.
- **Greek market:** paused until translations are verified with clients across the feature set.

## Channels

| Channel | Use | Status |
|---|---|---|
| Google Search | High-intent nutritionist searches ("dietitian software") | Testing (smoke test) |
| Meta (FB/IG) | Self-guided consumers now; nutritionist profession/interest targeting later | Testing (smoke test), Traffic goal — no Pixel yet |
| LinkedIn | Nutritionists | Skip — €8–15 per click |
| Google Display / Performance Max | — | Skip until conversions are proven |

## Tooling

GA4 + Search Console (installed) · server-side sign-up attribution → `/professional/analytics`
(installed) · Microsoft Clarity (consented visitors; needs `CLARITY_PROJECT_ID`) · Stripe (revenue
truth) · Google Ads / Meta Ads Manager. **Not yet built:** Meta Pixel (needed only when Meta must
optimise for sign-ups) and Stripe-webhook server-side conversions (trial started / first payment →
GA4 Measurement Protocol, Google Ads offline import, Meta CAPI) — needed before optimising for trials.

## Phases and gates

Each phase has a gate. **A failed gate means stop and fix the failing funnel step — never raise
spend to get past it.**

| Phase | Budget | Goal | Gate to continue |
|---|---|---|---|
| 0. Smoke test (current) | €150 / 7 days | Do ads get relevant clicks, and do visitors engage and register? | See [`2026-12_smoke_test.md`](2026-12_smoke_test.md) day-8 review |
| 1. Signal | ~€300–400 / 3–4 weeks | Stable click-through, cost per click, landing → sign-up rate | Search CTR ≥ 3%, CPC ≤ €3, landing → sign-up ≥ 8%, sign-up → trial ≥ 30% |
| 2. Conversion | ~€600–800 / 4 weeks, optimise to trial_start | Cost per trial, activation | Cost per trial ≤ €80; trial → activated ≥ 40% in 7 days (profile published + 1 client + 1 research note or AI draft) |
| 3. ROI check | — (~30 days after first trials) | Paying users | Trial → paid ≥ 25%; CAC ≤ ~€120 (≈ 4-month payback) |
| 4. Scale | +20–30%/week max | Grow while CAC holds | CAC stays under cap; add AU/CA, retargeting, lookalikes of payers |

**Unit economics (Pro):** €29.90/mo; at 5% monthly churn ≈ 20-month lifetime ≈ €600 revenue before AI
costs. Early CAC cap €120; above €250 or zero payers at the ROI check → stop and do founder-led outreach.

## Where the funnel breaks — diagnosis

| Symptom | Fix |
|---|---|
| Impressions, few clicks | Ads / keywords / audience |
| Clicks, no sign-ups | Landing page (message match, proof) |
| Sign-ups, no trials | Onboarding / pricing page |
| Trials, no activation | Product (empty conditions, weak AI drafts) |
| Activation, no payment | Value vs price |

Change one variable at a time.

## Compliance

- Google healthcare ad policy: no disease-treatment claims; sell the practice workflow.
- Meta: no targeting by health condition; copy must not assert personal attributes
  ("Are you diabetic?"). Talk about the product.
- Consent Mode v2 is live: ad measurement only after cookie consent; `ad_personalization` always denied
  (no remarketing until the privacy policy is updated for it).

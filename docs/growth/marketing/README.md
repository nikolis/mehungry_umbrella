# Marketing

Paid and owned marketing for M3Hungry: who we target, with what message, on which channel, and
how we decide whether it works. Part of [`../`](../README.md) (growth / go-to-market).

**Current status (2026-12-01):** tracking deployed (prod v123). First paid test — **€150 over 7
days, Google (nutritionists) + Facebook (self-guided)** — is ready to launch. Site structure: `/en/welcome` is the neutral front door (story + one way in per audience); Google ads land on the nutritionist page `/en/for-nutritionists`, Facebook ads on the self-guided page `/en/eat-well`. Review on **day 8**.

| Doc | What it is |
|---|---|
| [`strategy.md`](strategy.md) | The overall paid-acquisition strategy: audiences, markets, phases, budget gates, unit economics. Read first. |
| [`2026-12_smoke_test.md`](2026-12_smoke_test.md) | **The current test.** Budget, schedule, pre-launch checklist, daily routine, and the **day-8 review** (what to look at, thresholds, decisions, results log). |
| [`google_ads_nutritionists.md`](google_ads_nutritionists.md) | Google Search campaign build sheet: settings, ad groups, keywords, negatives, ad copy, assets, URLs. |
| [`meta_ads_self_guided.md`](meta_ads_self_guided.md) | Facebook/Instagram campaign build sheet: audience, creatives, copy, destination, rules. |
| [`linkedin_outreach_nutritionists.md`](linkedin_outreach_nutritionists.md) | Founder-led LinkedIn messages (UK + Ireland): how to find practitioners, message templates per country, per-person tracking, and the query for what each sign-up did in the app. |
| [`email_outreach_ireland.md`](email_outreach_ireland.md) | Founder-led personal email, **Republic of Ireland only**: who qualifies, sending rules, the email, opt-out + suppression list, legitimate-interests note. |

How tracking works (sign-up attribution, consent, Clarity):
[`../../implementation/infrastructure/google_analytics.md`](../../implementation/infrastructure/google_analytics.md#sign-up-attribution).
Results land on `/professional/analytics` → "Sign-ups by source".

**Convention:** one file per test, named `YYYY-MM_<name>.md`, with its results log filled in at the
review. Build sheets are living docs — update them when the live campaign changes.

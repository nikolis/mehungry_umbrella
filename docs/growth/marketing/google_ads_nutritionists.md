# Google Ads — nutritionists (Search)

Build sheet for the Google Search campaign aimed at nutritionists and dietitians. Used by the
[`2026-12_smoke_test.md`](2026-12_smoke_test.md). Keep this file in sync with the live campaign.

## Campaign settings

| Setting | Value |
|---|---|
| Campaign name | `UK-IE · Nutritionist software · Search · test` |
| Objective | Website traffic (or "Create a campaign without a goal's guidance") |
| Networks | **Search only** — untick Search Partners and Display Network |
| Locations | United Kingdom, Ireland — option **"Presence: people in or regularly in"** (not "interest in") |
| Languages | English |
| Budget | €14/day (~€100 over 7 days); **end date = day 7** |
| Bidding | Maximise clicks, **max CPC limit €3** |
| Ad schedule | Mon–Fri 07:00–21:00, Sat–Sun 09:00–17:00 (UK time) |
| Auto-tagging | On (Account settings) — adds `gclid` |
| Final URL suffix (campaign level) | `utm_source=google&utm_medium=cpc&utm_campaign=uk_nutri_search_test&utm_content={adgroupid}&utm_term={keyword}` |
| Conversions | GA4 `sign_up` imported as **secondary** (observe only during the test) |

## Ad groups and keywords

Two ad groups so the ad text matches the search. Use **phrase** (`"…"`) and **exact** (`[…]`) match
only — no broad match at this budget.

### Ad group 1 — Practice software

Final URL: `https://www.m3hungry.com/en/for-nutritionists`

```
[dietitian software]
"dietitian software"
[nutritionist software]
"nutritionist software"
"software for dietitians"
"software for nutritionists"
"dietitian practice management software"
"nutritionist practice management software"
"nutrition practice management software"
"nutrition client management software"
"dietitian client management"
"practice software for nutritionists"
```

### Ad group 2 — Meal-plan software

Final URL: `https://www.m3hungry.com/en/for-nutritionists#practice`

```
"meal plan software for dietitians"
"meal planning software for nutritionists"
"meal plan software for nutritionists"
"dietitian meal plan software"
"nutritionist meal plan software"
[diet plan software]
"meal plan creator for dietitians"
"ai meal plan for clients"
```

## Negative keywords (campaign level, phrase match)

```
job, jobs, career, careers, salary, vacancy, vacancies, hiring
course, courses, degree, diploma, certification, certificate, training, university, student, how to become
free download, pdf, template, excel, spreadsheet, printable
nhs, near me, appointment near
calorie counter, weight loss app, myfitnesspal, noom, fitness app
login, log in, sign in
reddit, review, reviews
```

Add more from the **Search terms** report on days 2–3. (Competitor names — Nutrium, Practice Better,
Healthie — are left out of the test; revisit in Phase 1 with an honest comparison page.)

## Responsive search ads

One RSA per ad group, from the pools below. **Pin** "Software for Nutritionists" / "Meal Plan
Software" to position 1 in their group; leave the rest unpinned. Character counts checked (headlines
≤ 30, descriptions ≤ 90).

### Headlines

| # | Headline | Chars | Group |
|---|---|---:|---|
| 1 | Software for Nutritionists | 26 | 1 (pin 1) |
| 2 | Dietitian Software | 18 | 1 |
| 3 | Nutritionist Practice Software | 30 | 1 |
| 4 | Run Your Practice in One Place | 30 | both |
| 5 | 30-Day Free Trial | 17 | both |
| 6 | Client Files & Appointments | 27 | 1 |
| 7 | AI Meal Plans You Approve | 25 | both |
| 8 | PubMed Research per Condition | 29 | both |
| 9 | Your Own Public Profile Page | 28 | 1 |
| 10 | Booking With Calendar Sync | 26 | 1 |
| 11 | Track Client Progress | 21 | 1 |
| 12 | €29.90 a Month, Cancel Anytime | 30 | both |
| 13 | Start Your Practice Today | 25 | 1 |
| 14 | Built for Dietitians | 20 | both |
| 15 | Meal Plan Software | 18 | 2 (pin 1) |
| 16 | AI Drafts, Your Final Say | 25 | 2 |
| 17 | Plan a Client's Week Faster | 27 | 2 |
| 18 | Condition-Aware Meal Plans | 26 | 2 |

### Descriptions

| # | Description | Chars | Group |
|---|---|---:|---|
| 1 | Client files, booking, progress charts and AI meal-plan drafts in one workspace. | 80 | 1 |
| 2 | Search graded PubMed findings by condition and save notes to the clients who need them. | 87 | both |
| 3 | AI drafts the week; nothing reaches your client until you review and approve it. | 80 | both |
| 4 | Client files, booking and a public profile page of your own. First 30 days free. | 80 | 1 |
| 5 | Draft a client's week in minutes, check every meal's nutrition, then approve and send. | 86 | 2 |
| 6 | USDA-backed nutrition for every recipe, with the client's conditions and dislikes in mind. | 90 | 2 |

**Claims check** — every line is true of the product today: 30-day Pro trial (card collected up front),
€29.90/mo, Google Calendar two-way sync, AI drafts held for the nutritionist's approval, research
grouped by research type per condition, condition/avoid-aware AI drafts, public SEO profile.
**Do not** promise client discovery ("clients find you", "get more clients"): the directory has no
public profiles yet and almost no traffic outside Greece. The profile page is a true feature (public,
indexable, shareable, with booking); being found through it is an outcome we can't promise today.
Restore a discovery line for a market only when it has real public profiles and search impressions.
**Do not** advertise paid online consultations / payouts — `consultation_payments_enabled` is still off in prod.

## Assets (extensions)

| Type | Content |
|---|---|
| Sitelinks | **Pricing** → `/en/for-nutritionists#pricing` · **Research search** → `/en/for-nutritionists#literature` · **For your practice** → `/en/for-nutritionists#practice` · **FAQ** → `/en/for-nutritionists#faq` |
| Callouts | 30-Day Free Trial · Cancel Anytime · AI Drafts You Approve · Public Profile Included |
| Note | Google may reject sitelinks that differ only by `#fragment` as duplicates. If so, keep **Pricing** (`/en/for-nutritionists#pricing`) and drop the other three: the callouts and structured snippet carry the same points. **Do not** use `/en/nutritionists` as a sitelink until it lists public profiles (it is empty today and shows the client waitlist). |
| Structured snippet (Types) | Client Records, Appointments, Research Search, AI Meal Plans, Progress Charts |

## After the test

If Google passes day 8: keep the same campaign, raise the daily budget only after applying negatives,
and add an exact-match-only ad group for the 3–4 search terms that produced engaged visitors.

## Pounds for UK visitors

Once `SUBSCRIPTION_CURRENCIES=eur,gbp` is live (see `docs/features/subscriptions_billing.md` → Currencies), a UK browser (`en-GB`) sees and pays Pro at **£25.90/mo · £249/yr**; Irish visitors stay on €29.90 / €290. To force pounds for every click of a UK-only ad group regardless of browser language, add `currency=gbp` to that ad group's final URL suffix. Price headlines ("€29.90 a Month, Cancel Anytime") should then get a UK variant ("£25.90 a Month, Cancel Anytime") in UK-only ad groups; keep the euro one for Ireland.

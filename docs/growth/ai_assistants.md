# What AI assistants say about M3Hungry

ChatGPT, Gemini, Claude and Perplexity are asked "does M3Hungry have an iOS
app / online payments / calendar sync?" and have answered "no" to features that
exist. This doc records why, what the site does about it, and the work outside
the site that only the owner can do.

## Why they get it wrong (checked 2026-12-19)

1. **No other site writes about M3Hungry.** A web search for "m3hungry"
   returned no page about the product: no Capterra, G2 or AlternativeTo
   listing, no review, no article. An assistant with nothing to read fills the
   gap from what is typical of a small, new product — "probably no iOS app,
   probably no payments".
2. **The site itself only hinted at these features.** The iOS app was a store
   badge (an image) and a structured-data node; consultation payments were not
   described on any marketing page ("Payments processed securely by Stripe"
   reads as the subscription only); Google Calendar was half a sentence on
   `/for-nutritionists`.
3. **The features are new.** The iOS links went live 2026-12-15 and Google
   Calendar opened to every nutritionist 2026-12-19. Answers given from a
   model's training data describe the product of months ago and change only
   when the model is retrained; answers given from a live web search change
   within days or weeks of the pages changing.

## What the site does

- **`MehungryWeb.ProductFacts`** (`apps/mehungry_web/lib/mehungry_web/seo/product_facts.ex`)
  is the one list of statements: a question, a self-contained answer and a
  short feature line each, in English and Greek. A fact that depends on a
  switch reads it — online payments appear only while
  `:consultation_payments_enabled` is true, Google Calendar two-way sync only
  while `:google_calendar_sync` is `true` — so nothing switched off is claimed.
- **Extended 2026-12-20** (outside-review worklist A-1a to A-1f): a new
  **progress** fact (measurement history and charts, goals, the client's logged
  meals against the calorie target); **plans** now names templates, the five
  dietary phases, vitamins and minerals, the letterhead on the handout (logo optional, C-10) and
  Greek dishes; **records** names diagnoses, intolerances and the editable
  questionnaire; **payments** (still behind its switch) names the price list
  with packages, payments taken at the practice and the unpaid-sessions list;
  **privacy** names the recorded consent and its withdrawal, and the download
  of a past nutritionist's file; **clients** names messages with push and
  email notices. Since C-4 it says the app keeps a package's balance (the
  nutritionist counts each session; both sides see used and left). It says nothing about where data is hosted until the
  region is settled (a test in `trust_live_test.exs` holds that).
- **`/:locale/features`** ("What M3Hungry does", `TrustLive` `:features`)
  renders the list as headings that are the questions themselves, with
  `FAQPage` and `SoftwareApplication` (`featureList`, `operatingSystem`
  "Web, iOS, Android", both store links) structured data. It is in the sitemap,
  in the trust-page tabs and in the landing and directory footers.
- **`/llms.txt`** (`LlmsController`) serves the same list as Markdown. No large
  assistant has confirmed it reads this file; it costs nothing and cannot
  disagree with the page. It is English only. It is linked from "Where to go
  next" on `/features` (the Greek link says the text is in English) and named
  in a comment at the end of `/robots.txt`. Its "Pages" list has two pricing
  entries: `/en/for-nutritionists#pricing` and `/en/eat-well#pricing`.

- **`/:locale/for-nutritionists#features`** (`ForNutritionistsLive`,
  added 2026-12-20, worklist A-3) lists the practice features in six groups:
  client records, appointments, meal planning, progress and messages,
  payments, privacy. The rows are `ProductFacts.practice_features/1`: short
  lines that restate the facts, in English and Greek. Each heading links
  to its fact on `/features`. A group whose fact is not stated is left out, so
  the payments group appears only while payments are switched on; the Google
  Meet and two-way sync rows follow `:google_calendar_sync`.

- **Tutorials fact** (added 2026-12-20): `tutorials` states that a series of
  video tutorials for the nutritionist's workspace is on YouTube, in English
  and in Greek, with both playlist links. The count and the link come from
  `MehungryWeb.Tutorials`, which also places the links in the workspace and on
  `/for-nutritionists#features`; see
  `docs/features/professionals/tutorial_videos.md`.

**Keeping it true:** when a feature ships, changes or is withdrawn, edit its
fact in `ProductFacts` and bump `@updated` in the same change. A fact and the
groups in `practice_features/1` that restate it change together: a group line
may add a detail checked in the code (the measurement sites, one client per
CSV file) but never contradict a fact or claim what the code does not do. A wrong claim here is worse than a missing one.

## What has to happen outside the site (owner)

Assistants weigh what others say more than what a product says about itself.
In rough order of effect:

1. **Software directories** — create free vendor listings on Capterra /
   GetApp / Software Advice (one submission covers the three), G2,
   AlternativeTo and SourceForge, in the "nutritionist software" category,
   with the feature boxes ticked for mobile apps, payment processing and
   calendar sync. These pages are what assistants cite for "nutritionist
   software" comparisons.
2. **Store listings** — the App Store and Google Play descriptions should say
   in words: online payments, Google Calendar sync, booking, client records.
   Both are crawled and trusted.
3. **A few real reviews** on those listings from nutritionists who use it.
4. **Identity profiles** — a LinkedIn company page, a Crunchbase entry and a
   Wikidata item, each added to `config :mehungry_web, :social_profiles` so
   they appear as `sameAs` on the Organization node (one profile today).
5. **Search engines** — after a deploy, request indexing of `/en/features` and
   `/el/features` in Google Search Console and submit them in Bing Webmaster
   Tools (ChatGPT search and Copilot read the Bing index).
6. **Report wrong answers** with the thumbs-down in ChatGPT and Gemini, with
   the `/en/features` link in the comment.

## How to check

Ask each assistant, with web search on: "Does M3Hungry (m3hungry.com) have an
iOS app, online payments and Google Calendar sync?" Record the date and the
answer below. Expect search-backed answers to change first.

| Date | Assistant | iOS app | Payments | Calendar | Notes |
|---|---|---|---|---|---|
| | | | | | |

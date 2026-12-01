# Meta Ads — self-guided (Facebook + Instagram)

Build sheet for the Facebook/Instagram campaign aimed at people who want to manage their own diet.
Used by the [`2026-12_smoke_test.md`](2026-12_smoke_test.md). Keep in sync with the live campaign.

## Campaign settings

| Setting | Value |
|---|---|
| Campaign name | `UK-IE · Self-guided · Traffic · test` |
| Objective | **Traffic** |
| Performance goal | Maximise number of **landing page views** (not link clicks — filters accidental taps) |
| Budget | €7/day at ad-set level (~€50 over 7 days); **end date = day 7** |
| Special ad category | None (not credit/employment/housing/politics) |
| Pixel / conversion | None during the test (no Meta Pixel installed — see strategy) |
| Placements | Advantage+ placements (Facebook + Instagram feeds, Stories, Reels) |
| Ad set | **One** ad set, **two** ads. Don't add more — €50 can't feed more |

## Audience

| Setting | Value |
|---|---|
| Locations | United Kingdom, Ireland — "People living in this location" |
| Age | 25–55 |
| Gender | All |
| Language | English (UK), English (US) |
| Detailed targeting (OR) | Healthy diet · Nutrition · Meal preparation · Cooking · Healthy eating habits *(use whichever of these Ads Manager offers — names vary)* |
| Advantage+ audience | Off for the test (keeps the audience interpretable) |

**Rules (Meta personal-attributes policy):** never target or address a health condition. No "Are you
diabetic?", "your IBS", "lose 10 kg". Talk about what the product does.

## Destination

**`https://www.m3hungry.com/en/eat-well`** with URL parameters
`utm_source=facebook&utm_medium=paid_social&utm_campaign=uk_selfguided_test&utm_content={{ad.name}}`.

`/eat-well` (`MehungryWeb.SelfGuidedLive`, built 2026-12-01) is the page written for self-guided
visitors, in the same Clefer-style shape as the other landing pages (shared `MehungryWeb.LandingComponents`): hero "Know what's on your plate. Then plan
around it." → 5-beat story (plate ring) → 4 pinned benefits (foods, recipes, meal calendar, shared
shopping list) → statement → "When you want a professional" (for people who already work with a nutritionist — no directory link while it is empty — + Android app) →
Free vs Plus pricing → questions → "Start with one meal." Every sign-up button is a plain `/register`
(never the Pro flow); "Explore foods" goes to `/foods`. The hero headline matches Ad A's headline on
purpose (message match). The Greek version is `/el/eat-well`.

If Facebook gets good clicks but no sign-ups, check Clarity on `/en/eat-well` first: where do people
stop scrolling, and do they reach the pricing cards?

Do **not** send ads to the Google Play app: a Play install loses the campaign tags, so app sign-ups
would show up as "Direct / organic".

## Ads

Two ads, two different angles, so day 8 tells us which message works.

### Ad A — "Know what's on your plate" (image or carousel)

- **Visual:** a phone-width screenshot of a `/en/foods/<food>` page showing the nutrient breakdown
  (pick a familiar food — salmon, lentils, spinach). Carousel option: 3 food pages.
- **Primary text (≤ 125 chars visible):**
  > See what's really in your food. Nutrition worked out for every food and recipe, and a calendar that adds up your day.
- **Headline (≤ 40):** `Know what's on your plate` (25)
- **Description (≤ 30):** `Free to start` (13)
- **Call to action button:** Learn more
- `ad.name`: `A_plate`

### Ad B — "Plan the week" (short vertical video, 10–20 s)

- **Visual:** a screen recording on a phone: meal calendar → a day's nutrition totals → shopping list.
  Record it with the promo recorder (`mix promo.record`, see [`../promo_video.md`](../promo_video.md));
  English take, no music needed, captions burned in.
- **Primary text:**
  > Changing how you eat? Plan your week, see each day's nutrition add up, share the shopping list. 2 AI meal plans free.
- **Headline:** `Plan your week around your goals` (32)
- **Description:** `Free account` (12)
- **Call to action button:** Sign up
- `ad.name`: `B_week`

**Claims check:** free tier includes nutrition tracking, recipes with nutrition, meal calendar,
shareable shopping lists; a confirmed free account gets **2 AI meal plans to try** (in total, not per
month). Don't promise weight loss or medical outcomes.

## Ad assets (made 2026-12-01)

All in `~/Videos/mehungry_promo/2026-12_smoke_test_ads/` (local, not in git):

| File | Use |
|---|---|
| `adA_avocado_4x5_1080x1350.png` | Ad A, single image (feed) |
| `adA_avocado_4x5…`, `adA_broccoli_4x5…`, `adA_kale_4x5…` | Ad A, carousel option |
| `adA_avocado_9x16_1080x1920.png` | Ad A, Stories / Reels placement |
| `adB_week_18s_1080x1920.mp4` | Ad B: 18 s English cut of the `20261124-181852` take (plan prompt → AI loader → day totals → week → shopping list → end card), captions burned in, silent |

The food pages have no salmon / lentils / spinach yet, so Ad A uses avocado, broccoli and kale.
Re-shoot a food page with `scripts/promo/food_screenshot.py` (headless Chrome against the live site,
cookie banner declined, feedback pill and bottom nav hidden):

```bash
python3 scripts/promo/food_screenshot.py OUT_DIR Avocado:448x560:124:avocado   # SLUG:CSS_WxH:SCROLL_Y:NAME
ffmpeg -i OUT_DIR/avocado.png -vf scale=1080:1350:flags=lanczos avocado_4x5.png
```

## During the test

Don't edit ads, audience or budget for the 7 days — every edit restarts Meta's learning and makes the
day-8 numbers unreadable. If an ad is rejected, fix the copy and resubmit; note it in the log.

## If Facebook passes day 8

1. Add a "Create a free account" prompt on `/foods` pages (the best self-guided content has none).
2. Add the Meta Pixel, consent-gated like GA, plus the privacy-policy text.
3. Keep the winning ad, replace the loser with a new angle, then move to the Sign-ups goal once the
   Pixel has a few weeks of data.

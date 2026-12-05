# Visual audit - m3hungry.com (2026-12-02)
Captured with Playwright (desktop 1440x900, mobile 390x844 touch). Screenshots: m3hungry.com-audit/screenshots/<page>-{desktop,mobile}-atf.png, <page>-mobile-full.png, welcome-{mobile,desktop}-bottom-after-scroll.png
Pages: welcome, for-nutritionists, eat-well, nutritionists, foods, food-acerola, browse, trial, el-welcome. All 18 ATF + 9 full captures succeeded. No horizontal overflow on any (scrollWidth == clientWidth, 390 and 1440).

## Medium
1. /en/welcome and /el/welcome, mobile, welcome-mobile-full.png / el-welcome-mobile-full.png: in the full-page capture the dark story sections ("A doctor tells you to watch what you eat", "So you search", "The right nutritionist is hard to find", "Between visits, it slips") render as dim grey-on-black (headline ~30% opacity, body text near-invisible); only "This is where M3Hungry comes in" is brighter. Text IS in the DOM (not empty), but it is scroll-reveal-faded and sits in tall (~500px) mostly-empty blocks with a plate-ring graphic. Crawlers/screenshot tools and anyone who stops mid-scroll see low-contrast text. Fix: render text at full opacity by default, apply fade only as progressive enhancement (e.g. via a JS-added class), and cut the dead vertical space.
2. Mobile, all three landing pages (welcome/for-nutritionists/eat-well, *-mobile-atf.png): cookie banner (~140px, 17% of viewport, fixed bottom) overlaps the lower CTA. On /en/welcome the second CTA "I'm changing how I eat" is cut in half behind the banner; on /en/for-nutritionists the "First 30 days free, then EUR 29.90" line is hidden behind it. Primary CTA is fully visible and clickable on all (orange button at y~560-650). Fix: compact the banner (one-line text + buttons, or shrink padding), or make it a slim bar; keep Accept/Decline.
3. Mobile, inner app pages (nutritionists, foods, food-acerola, browse; m_atf shots): header shows only the centred logo, no hamburger/sign-in/lang control visible, so no obvious nav to other sections or Sign in. (DOM shows 40px-high nav links exist, presumably in an off-canvas drawer with no visible trigger.) Fix: add a visible menu button like the landing pages have.
4. /en/nutritionists (desktop+mobile): directory is empty - "The directory is just opening. No profiles are public yet." Visually fine, but a dead-end for visitors sent here; mention for content owner.

## Low
5. Small tap targets on landing: desktop header links 20px high (For nutritionists/Eat well/Find a nutritionist), EN/EL toggle 32-35px wide, mobile EN/EL toggle 32-35 x 44, Cookie Policy link 19px high, cookie Decline/Accept 38px high (under 44-48px). Footer links are fine (44px high). Fix: min 44px height on header/cookie links and buttons.
6. Mobile foods listing: "Nutrition Lens" chip row is cropped at right ("High ..."), apparently a horizontal scroller with no scroll affordance (foods-mobile-atf.png). Page itself does not overflow.
7. /en/foods/Acerola mobile: photo credit line sits directly against the "Nutrition" heading with no spacing (food-acerola-mobile-atf.png).
8. /en/trial: the page exposes a personal Gmail address as a mailto in body copy (desktop+mobile atf). Consider a role address.
9. Body copy on hero is mid-grey on near-black (approx 4.5:1, readable); tertiary text like "Card illustrations are examples", footer copyright, and "Know what's on your plate" tagline is small (~11-12px) and low contrast.

## Greek (/el/welcome)
Fully translated, no overflow or clipped strings on mobile; long Greek headings wrap cleanly; cookie banner and buttons translated. Only "PRO" label is left in English (plausibly intentional). Same dim story-section issue as English (#1).

## Scroll-snap
html has scroll-snap-type: y mandatory. Scrolling programmatically on mobile (touch viewport) and with mouse wheel on desktop both reached max scroll (7304px / 5979px) and the footer (For nutritionists, Eat well, Nutritionists, Browse, Foods, About, Privacy, Terms, Cookies, Legal Notice, Android app, Feedback; 44px targets) was visible (welcome-*-bottom-after-scroll.png). Not tested with a real finger fling; no trap found.

## Looks good
- H1 + value prop + orange primary CTA above the fold on mobile on welcome, for-nutritionists, eat-well, el-welcome (CTA fully visible on for-nutritionists/eat-well; welcome has CTA 1 visible, CTA 2 partly covered).
- for-nutritionists desktop: strong hero, CTA "Start your practice" in both nav and hero, price/trial line visible, banner only lightly overlapping.
- No horizontal overflow anywhere; images (Acerola photo, recipe photo, Google Play badges) loaded; no broken layout/overlaps beyond banner.
- Footer, FAQ accordions, pricing cards on for-nutritionists render cleanly; trial page leads with Play badge as intended.

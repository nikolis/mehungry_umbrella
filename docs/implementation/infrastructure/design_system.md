# Design system

Status as of 2026-07-20: rolled out across the entire customer-facing app —
`/profile` (the original pilot), the nav shell (desktop sidebar + mobile bottom
nav + top bar), `/basket`, `/calendar`, `/create_recipe` + `/stepper`,
`/browse` + `/search`, `/home` (feed and post cards), `/foods` +
`/foods/:slug`, recipe detail (`/home/:id`, `/browse/:id`, `/show_recipe/:id`,
including the social-media share flow), `/feedback`, `/upgrade`, `/welcome`
(landing), and the login/register pages. The sidebar/root layout's DOM
structure was deliberately left alone per the original scope notes below (only
its colors changed where it inherited from the shell).

**`recipe_card` + `/browse` redesigned (2026-11-05):** `RecipeComponents.recipe_card`
and the `/browse` discovery chrome were brought into the shipped "mini-dossier"
card language of the home feed (`post_card`) and the recipe-detail page — a mono
`cuisine · ●difficulty` eyebrow, serif title, basil per-serving nutrient-claim
badges over a tabular-nums macro line, a bookmark save (replacing the red heart),
and the dropped social furniture (author strip, comment/share bar, the fabricated
saves count). `/browse`'s signature is the **Nutrition Lens** — the crawlable
`/search/nutrient/:slug` chip rail reframed as a framed basil instrument that
narrows the grid to proven "high in X, per serving" recipes (a left-hairline marks
the results when a lens is engaged). Token semantics held the line: **basil =
nutrition truth (claim badges + the lens only); paprika = action/brand** (mode
switch, search focus, saved bookmark, links). The shared `card_difficulty/1`
helper and `high_badges/2` + `AI.RecipeInsight.macros/1` are reused so the card
never drifts from the feed.

**Nutritionist surfaces are now migrated** (2026-08-27): the whole
`/nutritionist/**` workspace (dashboard, profile editor, appointment calendar,
clients, client detail, client meal-plan calendar, invitations, tutor
invitations), the public `/nutritionists` directory + `/nutritionists/:slug`
profile, and the `nutritionist_live.heex` shell + `nutritionist_sidebar` all
use the `ink`/`paprika`/`basil`/`parchment` tokens. The nutritionist profile
editor reuses the shared `.profile-form` CSS seam to retheme the core
`<.input>`/`<textarea>` components; `basil` carries the section's teal identity
(dashboard stat numbers, "current nutritionist" banner, accepted-appointment
chips) while `paprika` is the single primary action per screen.

**Not yet migrated (still old navy/slate/orange):** everything under
`/professional/**` (admin tools — AI bot review, analytics, ingredients, S3
browser, SEO, maintenance, etc.). These are internal/lower-visual-priority
screens on separate layout templates (`admin_root.heex`/`admin_live.heex`) and
were explicitly deferred — see "Next candidates" below. This doc exists so the
next pass picks up the same direction instead of drifting.

## Why this direction

Mehungry's own pitch is *"168 nutrients tracked, from real USDA data, not
estimated."* That claim showed up once, on `/welcome`, and nowhere inside the
actual product. Meanwhile `tailwind.config.js` already defined a `primary`
(orange), `secondary` (teal), and `accent` (purple) — but every screen only
ever drew from orange, so every button (Save, Upgrade, Delete Account) carried
identical visual weight and nothing signaled hierarchy.

Two changes follow from that:

1. **Give the unused teal a real job.** It's now the dedicated color for *any
   number in the app* — recipe meta, profile stats, nutrient values, quota
   counters. Orange means action/social. Teal means data. Numbers are the one
   thing Mehungry can say nobody else can, so they get their own consistent
   visual identity instead of blending into body text.
2. **Warm the base palette.** Blue-black (`slate-900`) reads as generic SaaS
   dashboard, not food. Swapped for a warm charcoal so the app reads as a
   kitchen, not a ticketing tool.

Full writeup and before/after component mockups:
[Mehungry Visual Identity Proposal](https://claude.ai/code/artifact/da653f54-b9fc-446a-8bc5-ead5a833394a)
(Claude artifact — palette rationale, type pairing, button-hierarchy and
recipe-card comparisons).

## Tokens (`tailwind.config.js`)

Additive only — nothing existing was removed, so old classes (`bg-slate-800`,
`text-primary-500`, etc.) still work unchanged on pages not yet migrated.

| Token | Hex | Role |
|---|---|---|
| `ink` | `#17140F` | Page background |
| `ink-panel` | `#211D16` | Card / panel surface |
| `ink-panel2` | `#2B2619` | Raised surface, borders, chip backgrounds |
| `paprika` | `#E8622C` | **Action only.** One solid `bg-paprika` primary button per screen |
| `paprika-soft` | `#F0906B` | Hover state for paprika, secondary ghost-link accent |
| `basil` | `#45C4AE` | **Data only.** Every number: stats, recipe meta, nutrient values |
| `basil-soft` | `#8FDDCE` | Basil hover/emphasis variant |
| `parchment` | `#F4EEDD` | Primary text on dark |
| `parchment-dim` | `#A9A08C` | Secondary text, labels, de-emphasized nav links |

`fontFamily.display`: `"Iowan Old Style", "Palatino Linotype", "Book Antiqua",
Georgia, serif` — a system serif stack (no webfont, no CDN, nothing to load).
Use `font-display` for recipe titles, card/section headings, anything that
should read like a recipe card rather than a form label. Body copy, form
inputs, and UI chrome keep the existing system sans (`font-family: var(--ff-base)` /
Tailwind default) — don't introduce a second body face.

**Landing page display face (2026-11-30): Literata.** The system stack renders a
different serif on every OS (Iowan on macOS, Palatino on Windows, a generic serif
on Android/Linux) and has no guaranteed Greek. On `/welcome` only, `font-display`
resolves to **Literata** (variable 400–700, OFL, full Greek), self-hosted as two
subset files — `priv/static/fonts/literata-{latin,greek}.woff2` (~86 KB + ~32 KB),
`@font-face` + the scoping rule `.landing-page .font-display` in
`assets/css/app.css`, `font-display: swap`, and a `<link rel="preload">` for the
page's locale subset emitted by `head.html.heex` on `/welcome` only. `priv/static`
is git-ignored, so the two font files must be **force-added** (`git add -f`), the
same way `priv/static/images` is tracked.

**Literata everywhere (2026-12-06, worklist 3-A).** `'Literata'` is now first in
`fontFamily.display` and the `.landing-page` scoping rule is gone, so every
`font-display` uses it (the font preload is still `/welcome`-only; other pages load it
on demand with `swap`). In the nutritionist workspace the display face is kept for
**H1s and the client name only** — card headings and KPI numbers use the sans face at
600.

**Inter in the workspace (2026-12-10, worklist 7-G).** The 3-A spec's body face is now
shipped: **Inter 4.001** (variable 100–900, OFL), self-hosted as the Fontsource
(`@fontsource-variable/inter@5.1.0`, Google Fonts build) Latin and Greek subsets —
`priv/static/fonts/inter-latin.woff2` (48 KB) and `inter-greek.woff2` (19 KB),
force-added to git like Literata. (Inter 3.x, as bundled by oban_web, draws the Greek
ω narrower than its advance — "σημει ώ σεις" — so don't use it.) `app.css` applies it to
`[data-workspace] body` (and to the workspace's sans card headings) only; the consumer
site keeps the system stack. No preload: `font-display: swap`.

**Focus ring (2026-12-06).** One `focus` token (`--c-focus`: `#7AA7E0` dark,
`#2B5F9E` light, Tailwind `ring-focus` / `outline-focus`). `app.css` gives every
`:focus-visible` a 2px outline offset 2, and overrides the blue ring/border of
`@tailwindcss/forms` on inputs, selects and textareas. `<.action>` uses `ring-focus`.
**Focus, sizes and targets (2026-12-10, worklist 7-H).** An inline `a:focus { outline:
none }` in `head.html.heex` beat the ring on every link; it is now
`:is(input, textarea, select, a):focus:not(:focus-visible)` (mouse focus only). In
`app.css` the token outline is `!important` on `:focus-visible` (except form fields,
which turn their border the focus colour), so a component's `focus:outline-none` or
paprika / blue `focus:ring-*` no longer hides or recolours it; in the workspace the
Tailwind ring colour is forced to the token too. Nothing in the workspace is set under
12 px (`text-xs` is the floor; the Analytics Vega-Lite charts set
`label_font_size: 12`; the SVG charts use `font-size="12"`). `.tap-target` gives a
small control a 44 × 44 px hit area under 768 px without changing its look; toggles
are whole chips at least 44 px tall (`min-h-11`).

**Form errors (2026-12-06).** `<.input field={…}>` shows errors only once the field
has been used (`Phoenix.Component.used_input?/1`); the old `phx-feedback-for` /
`phx-no-feedback` classes do nothing on LiveView 1.x.

**Workspace flash (2026-12-06).** In the nutritionist layout flashes sit bottom right,
with a labelled close button; info hides itself after 5 s (`AutoDismissFlash` hook),
errors stay until closed.

**Workspace theme layer (2026-12-06, worklist 3-B).** The head script marks
`/nutritionist…` pages with `<html data-workspace>` and reads their theme from their own
key, `mh-theme-workspace` (default **light**; consumer pages keep `mh-theme`, default
dark; `assets/js/theme.js` uses the same rule). The nutritionists' public pages
(`/nutritionists…`, `/:locale/nutritionists…` — directory, profiles, articles) default to
**light** too (worklist 5-I) but keep the visitor's `mh-theme` choice when there is one;
`theme.js` re-applies the page's default after a live navigation in or out of them. `theme.css` then layers, without
forking the token names:
- `[data-theme="light"][data-workspace]` — the spec's "clinical paper" values (bg
  `#F7F5F0`, surface `#FFF`, rule `#E2DDD1`, text `#1C1A16`, muted `#5E5849`, action
  `#B8461A`, data `#17695D`);
- `.workspace-nav` — re-declares the dark tokens so the sidebar and the phone top bar
  stay dark in either theme (the spec's one brand-dark element; confirmed 2026-12-06);
- status tokens `--c-ok/warn/crit/info` (both themes) → Tailwind `status-ok`,
  `status-warn`, `status-crit`, `status-info` — for status only, always with an icon or word;
- `[data-workspace][data-density="compact"]` — root font-size 14px, so every rem shrinks
  (toggle `[data-density-toggle]`, key `mh-density`).

**Workspace form layer.** `app.css` styles every input, select and textarea under
`[data-workspace]` from the tokens (surface, rule, text, focus); its specificity beats
the templates' colour utilities, so no `.profile-form` wrapper is needed. Fields use
`<.field label hint errors for>` (core); without `for` the label wraps the control.

**Confirm dialog.** `<.confirm_dialog />` (core, rendered once by the nutritionist
layout) + `assets/js/confirm_dialog.js`: a window capture-phase click listener catches
any `data-confirm` control before phoenix_html / LiveView, shows the dialog, and on
confirm replays the click with the attribute removed. The red button takes the
control's own text (or `aria-label`, or `data-confirm-verb`). Pages without the dialog
keep the native `confirm()`. `<.action variant={:danger}>` is red by default.

**Modals.** `<.modal size={:sm | :md | :lg} title={…}>` — `:md` keeps the old width;
`title` renders the heading `aria-labelledby` points at (otherwise the caller's heading
needs `id="<modal id>-title"`); on phones the modal is a full-screen sheet; no
`min-h-64`.

**Shared building blocks (core).** `<.avatar name email size>` (the email's initial
before "?"), `<.status_badge tone icon>`, `<.stat_card label value unit delta good?>`,
`<.data_table>` (a table from `md`, cards below), `<.copy_button text label>` (the
`Copy` hook now takes `data-text` and a localized `data-copied-label`).

**Minimum text size.** Nothing under 11px in the workspace (`text-[10px]` removed;
dense calendar cells and count badges use 11px, everything else ≥12px).

**Landing page motion (2026-11-30 redesign).** `MehungryWeb.LandingLive` is organised
around three audiences (nutritionists, their clients, the self-guided) and its motion lives
in `assets/css/landing.css` + the `LandingScroll` hook (`assets/js/hooks.js`), as
**progressive enhancement over a complete static page** (the dead render search engines
index has nothing hidden):

- the hero plays a pure-CSS load sequence (masked line rise, eyebrow rule draw, an arc on
  the background rings), so the first screen never waits on JS;
- the hook adds `lp-enhanced` to the root, which turns on `[data-reveal]` reveals
  (IntersectionObserver → `is-in`), and `lp-reduced` under `prefers-reduced-motion`,
  which forces everything visible and static. Elements **already on screen** when the
  hook mounts are marked `is-in` *before* `lp-enhanced` is added, so nothing blinks out
  and fades back in on connect (or when arriving at an anchor);
- `[data-track="pin"]` sections get `--p` (scroll progress 0..1) and their `[data-step]`
  children `is-active` / `is-lit`. The **story** uses it for the signature: a **plate
  ring** in a sticky column that draws itself (`stroke-dashoffset: calc(1 - var(--p))`)
  and lights one rim tick per story beat. The **practice** slider pins and cross-fades its
  four slides only when the screen is wide **and tall** enough
  (`min-width: 1024px` and `min-height: 760px` — the tallest slide is ~540px plus the nav
  and progress bar; a shorter screen would clip a pinned slide with no way to scroll to
  the rest); everything else gets the plain stacked list. Inactive slides are **faded,
  not hidden** (`opacity: 0; pointer-events: none`, never `visibility: hidden`), so all
  four stay in the accessibility tree and the tab order; a `focusin` listener in the hook
  scrolls to a slide's step when focus enters a slide that is not on screen. When adding
  a slide, keep its visual under ~540px or raise the `min-height` gate;
- `[data-track="words"]` (the statement) lights each word with
  `opacity: clamp(.14, calc(var(--p) * (var(--n) + 3) - var(--i)), 1)`.

The section rhythm is ink → ink (story) → **parchment** (the one light section, the
audience cards) → ink → ink-panel (practice) → ink (pricing) → ink-panel (FAQ). The old
`rung-in` / `note-land` keyframes in `tailwind.config.js` are no longer used by the landing.

**Landing nav.** The fixed bar is 72px tall (64px on phones); anything pinned or anchored
below it clears that height (`.lp-benefits-stage` `padding-top: 5rem`, `scroll-mt-20/24`).
From `lg` it shows **three** links (For nutritionists, Pricing, Find a nutritionist) — the
most that fit beside the logo and buttons **in Greek**, inside the same `max-w-6xl` column
as the content; the other two anchors live in the phone/tablet `<details>` menu, which lists
all five (`nav_links/1` tags each `:bar` or `:menu`). The logo tagline shows from `xl` only,
where it is large enough to read. Check both locales at 1024px before adding a nav item.

**Story pacing.** Each story beat is `min-h-[60svh]` (the first is 40svh on phones, where
the ring is only a backdrop), so the five beats take about three screens.

**Landing pricing + examples.** The three plan cards are equal height with their buttons
on one line (`flex h-full flex-col`, feature list `flex-1`). Markup and desktop order is
cheapest → dearest (so "Everything in …" always refers back); on phones the Pro card is
`order-first`, because it is the plan the page is about. Illustrative mocks that sit in a
slide are a `<figure>` whose `<figcaption>` is the visible "Example…" line — not an
`aria-label` on a `<div>`, which assistive tech ignores. The phone/tablet menu closes on
Escape or an outside tap (handled in `LandingScroll`).

**Tap targets.** Every link on the landing page is at least 44px tall on phones: footer
links via `footer_link_class/0`, the EN/ΕΛ switch via a 44px anchor around the small
pill, and inline text links via `inline-flex min-h-[44px] items-center`.

**Browse page and the shared recipe card (2026-12-01).** The same floors apply there:

- **Type floor:** mono eyebrows and nutrient-claim badges are at least `0.7rem` (about 11px);
  they were 9.9px. Nothing a reader needs is set smaller than `0.65rem`.
- **Tap targets:** the card's save button is 44px, the nutrient-lens chips are about 36px tall,
  and the mobile feedback bubble is a 44px icon button (it used to be a labelled pill that
  covered card text).
- **Chip rails:** a sideways-scrolling rail takes `.rail-scroll` (`assets/css/app.css`), which
  draws no scrollbar, plus a narrow right-edge fade as the overflow hint.
- **Mode switch below `sm`:** the three browse modes are an equal three-column grid so long
  Greek labels wrap inside their own third.
- **Card nutrition block:** two fixed rows — energy with "per serving", then the three macros.
- **Headings:** card titles are `h2` (the page title is the only `h1`).

The cookie-consent banner (`LayoutView.cookie_consent_banner/1`)
is on the ink/parchment tokens with a filled parchment **Accept** and an outlined
**Decline** of equal size.

Numbers get `[font-variant-numeric:tabular-nums]` + `text-basil` +
`font-bold`, consistently, wherever they appear.

## Component rules

**One primary action per screen.** Everything that isn't the primary action
is a ghost/text-level control (`text-parchment-dim hover:text-parchment`, no
border, no fill). Destructive actions (Delete Account) are quiet — small,
muted red text, never a prominent pill. See `show.html.heex` action row for
the reference implementation.

**Cards, not floating fields.** Group related inputs/rows inside a bordered
container (`border border-ink-panel2`, subtle `bg-black/20` fill) rather than
letting them sit directly on the page background. See
`form_category_component.ex` for the dietary-restriction row pattern.

**Don't force scroll containers around anything that can pop out a dropdown
or tooltip.** `overflow` on an ancestor clips absolutely-positioned
descendants regardless of z-index. If a list is realistically short, let it
flow with the page instead of boxing it in `max-h-*/overflow-y-auto`.

**Scrollbars are themed app-wide.** A universal `*` / `*::-webkit-scrollbar`
rule in `apps/mehungry_web/assets/css/app.css` styles every scroll container to
the warm-charcoal theme: a muted `parchment-dim` (`rgba(169,160,140,0.35)`)
thumb on a transparent track, **paprika** (`#E8622C`) on hover, `thin` width.
`.custom-scrollbar` and `.m3-scrollbar` are explicit opt-in classes kept in sync
with the same look (they predate the universal rule). Don't reintroduce the old
emerald/gray-800 browser-ish scrollbar — it reads as unthemed.

## Retheming a shared component without breaking its other call sites

`SelectComponent` (`apps/mehungry_web/lib/mehungry_web/components/select_component/select_component.ex`)
is used on `/profile`, `/create_recipe`, ingredient search, and more. It
cannot be reskinned by editing its Tailwind classes directly — that would
change every page it's used on.

The pattern used instead: swap the hardcoded color class for an arbitrary
value bound to a CSS custom property with the original color as fallback —

```heex
class="... bg-[var(--sc-bg,#334155)] border-[var(--sc-border,#475569)] ..."
```

— then set that variable only inside the container that wants the new look:

```css
/* profile.css */
.profile-form {
  --sc-bg: rgb(var(--c-ink-panel2));   /* theme-aware: see Themes below */
  --sc-border: rgb(var(--c-line));
  /* ... */
}
```

Everywhere else, the variable is unset, so the component falls back to its
original slate colors. Same technique for the shared `<.input>` /
`<.textarea>` core components: they're scoped under `.profile-form` in
`apps/mehungry_web/assets/css/profile.css` rather than edited directly in
`core_components.ex`.

**Rule of thumb:** if a component is used on more than one page, retheme it
via a scoped CSS variable override, not by editing its base classes. If it's
only used on one page (like `FormCategoryComponent`, `ProfileLive.Show`,
`ProfileLive.Form`), edit it directly.

## What's deliberately unchanged

- `RecipeComponents.recipe_card` — **redesigned 2026-11-05** into the
  "mini-dossier" grammar (see the status note at the top); no longer unchanged.
- `SelectComponent`'s DOM structure, JS hook (`Hooks.SelectComponent`), and
  event handlers — colors only, via the CSS variable seam above.
- The admin (`admin_root.heex`/`admin_live.heex`) and nutritionist
  (`nutritionist_live.heex`) layout templates — separate from the customer
  nav shell, out of scope until the admin/nutritionist rollout below happens.
- Admin (`/professional/**`) and dev layouts are **locked dark** — see
  *Themes (light / dark)* below.

## Themes (light / dark)

Added 2026-12-04. Dark stays the default; light is opt-in.

**Tokens are CSS variables.** `assets/css/theme.css` defines every design token
as an RGB triplet (`--c-ink: 23 20 15`) on `:root` / `[data-theme="dark"]` and
again under `[data-theme="light"]`; `tailwind.config.js` maps each Tailwind color
to `rgb(var(--c-…) / <alpha-value>)`, so opacity modifiers (`bg-paprika/10`)
keep working. Extra role tokens: `line` (borders), `hover`, `sunken`, and
`shade` (the tint for recessed wells — use `bg-shade/20`, not `bg-black/20`,
which turns grey on a light page).

**Token names are roles, not colours.** `ink*` = surfaces, `parchment*` = text,
`paprika` = action, `basil` = data, `*-soft` = the hover / emphasis shade. In
light mode the same names hold swapped values — the page is the old parchment,
text is the old ink, and the accents deepen so text passes WCAG:

| Token | Dark | Light |
|---|---|---|
| ink / ink-panel / ink-panel2 | #17140F / #211D16 / #2B2619 | #F4EEDD / #FBF8EF / #ECE4CF |
| line / hover / sunken | #3A3323 / #45392A / #332C1E | #DCD2B8 / #E3D9C1 / #E8E0CA |
| parchment / parchment-dim | #F4EEDD / #A9A08C | #17140F / #665D4B |
| paprika / paprika-soft | #E8622C / #F0906B | #B04318 / #9E3A14 |
| basil / basil-soft | #45C4AE / #8FDDCE | #146E61 / #0E5A4D |

Every light text pair is ≥ 4.5:1 (body text ~16:1, dim ~5:1, paprika/basil
~5:1 on the page and on panels; the surface colour on a paprika button ~5:1).
So `bg-paprika text-ink` buttons keep working in both themes, and an inverted
`bg-parchment text-ink` block becomes a dark block on the light page — by design.

**Switching.** An inline script in `head.html.heex` sets `data-theme` on
`<html>` before first paint from `localStorage["mh-theme"]` (`light` | `dark` |
`system`, default `dark`), so there is no flash. `assets/js/theme.js` handles
changes with document-level delegation (works in dead views and LiveViews):
`<.theme_toggle />` (sun/moon button, `[data-theme-toggle]`) in the desktop
sidebar, the nutritionist sidebar and the landing nav; `<.theme_select />`
(Dark / Light / System radios, `[data-theme-select]`) on `/profile` for phones.
`<meta name="theme-color">` follows. The choice is per browser (localStorage);
a server-side `user_profiles.theme` column is a possible later step.

**Locked dark:** `admin_root.heex` and `dev_root.html.heex` set
`data-theme="dark" data-theme-locked`, so `/professional/**` stays dark (its
~1,000 hardcoded slate/gray classes were not migrated).

**Compatibility layers in `theme.css`** (for templates written before themes):
- Pale status text (`text-red-400`, `text-amber-300`, `text-teal-400`…, shades
  100–400 of every hue) reads as the hue's 700 shade in light mode.
- Server-rendered SVG charts carry class `mh-chart` (`MeasurementChart`,
  `ProgressOverlayChartIndexed`, calendar `PieChart`); their token-hex
  `fill`/`stroke` attributes are repainted with the tokens in light mode
  (presentation attributes can't take `var()`, but CSS beats them).
- The progress charts (`MeasurementChart`, `ProgressOverlayChartIndexed`) also carry
  `mh-axis-chart`: their 11-unit axis text in a 680-unit viewBox is ~5 px on a phone, so
  below 640 px `theme.css` sets it to 18 units (≈ 8–9 px; 6-J).
- Phone day strips (Plan editor, calendar reader) are `grid grid-cols-7` with `min-w-0`
  buttons — a minimum width per day made them scroll and cut off Sunday (6-J). The
  workspace `<main>` pads the bottom by `6rem + env(safe-area-inset-bottom)` for the tab bar.
- `--sc-*` (SelectComponent) get token values in light mode on every page.

**Writing new UI:** use the tokens only — `text-parchment` (not `text-white`)
on surfaces, `border-line` (not `border-slate-600`), `bg-shade/20` for wells,
and `rgb(var(--c-…))` in inline styles. Keep `text-white` only on a solid
colour fill. The brand logo mark and the social graphic PNG
(`InsightGraphic`) intentionally keep fixed brand hex values.

## Loading feedback (2026-12-12)

Every wait on the server shows something, app-wide, with no per-page code:

- **Page progress bar** — `#mh-progress`, a 3 px brand-teal bar (the orbit colour of the
  loading mark) along the top of the window while LiveView navigates or patches (week ‹ ›,
  opening a meal dialog, tabs, links). `assets/js/page_loading.js` listens to
  `phx:page-loading-start/stop`, shows the bar only after 120 ms (fast patches don't flash),
  creeps it towards 90 % and completes it on stop; styles in `assets/css/loader.css`.
- **Busy buttons** — LiveView puts `phx-click-loading` on the clicked element and
  `phx-submit-loading` on the button that submitted a form. A `button`, `a` or
  `[role=button]` carrying either gets a small spinner after its label, in its own text
  colour, fading in after 150 ms, plus a progress cursor. Other clickable elements (grid
  cells, rows) get only the cursor and a soft dim. Add `.no-busy` to opt an element out.
- Reduced motion: the bar doesn't slide and the spinner doesn't turn (a dotted ring instead).
- Larger areas that wait (a panel, a list) still use the branded mark,
  `SvgComponents.get_loading/1` (`compact` for small spots), or the `.m3-skeleton` shimmer.

## Rollout order (suggested) — done

`/profile`, `/basket`, `/calendar`, `/create_recipe`/`/stepper`, `/browse` +
`/search`, `/home`, `/foods` + `/foods/:slug`, recipe detail (the "168
nutrients" panel now lives in `NutritionAccordion`/`AccordionComponent`, using
the `basil` token as originally intended), `/feedback`, `/upgrade`,
`/welcome`, and the login/register pages are all migrated. The **recipe detail
page** (`RecipeDetailsComponent`) was further redesigned into the nutritionist
"Dark Chart" layout (2026-11-05): un-tabbed sections (hero → at-a-glance macro
tiles → regulated nutrient-claim %NRV panel → ingredients + method → full
`NutritionAccordion` → comments), evidence foregrounded in `basil`/`paprika`.
See `docs/implementation/food/nutrient_badges.md` (Recipe detail). The nav shell
(`live.html.heex`, `main_menu.html.heex`, `mobile_menu.html.heex`) went first
so every subsequent page picked up a consistent shell immediately, instead of
last as originally suggested — this worked fine because the nav shell's own
DOM/JS wasn't touched, only its colors, and it doesn't share markup with the
admin/nutritionist layouts (they're separate `admin_root.heex`/
`admin_live.heex`/`nutritionist_live.heex` templates). **Update (mobile bar
reshape):** `mobile_menu.html.heex` was recut to **five flat labeled tabs**
(Browse · Foods · Calendar · Nutritionist · You) with a `paprika` active state
(icon/label + top indicator + `aria-current`), replacing the old invisible
black-span `.current` rule — so the paprika accent now also owns the mobile
nav's selected state, not just `/profile`. The persona-resolved nutritionist
"Practice" tab keeps its `basil` accent when active via `a.nav_tab_basil.current`.
Recipe creation was pulled off the bar entirely and surfaced contextually
(Browse header + Profile "Created" tab) — a FAB over-weighted an occasional
action in a nutritionist-led product.

## Next candidates

1. **`/professional/**`** — the only remaining unmigrated surface,
   internal/admin-only (`/nutritionist/**` was migrated 2026-08-27). Lower
   visual priority since the audience is the app owner, not general customers,
   but worth doing for a consistent internal-tool experience.
   `Professional.IngredientLive` and friends still use
   `SelectComponent`/`SelectComponentDeep` on the old slate palette — safe to
   migrate independently of the customer app since they're on a separate layout
   template.
2. Anything under `apps/mehungry_web/lib/mehungry_web/live/professional_live/ai_bot_live/`
   in particular touches `nutrition_accordion.ex`/`accordion_component.ex`
   (now on the new palette, since recipe detail uses it) — confirm the
   AI-bot recipe review screen still reads fine now that this shared
   component changed under it (a like-for-like dark-palette swap, not
   expected to look broken, but not visually verified in this pass).

## Improvement opportunities found during this pass

Things noticed while migrating the whole app that are worth fixing but were
out of scope for a colors-only pass:

- **`get_logo` SVG has no intrinsic size, so `w-auto` doesn't compute
  correctly.** `SvgComponents.get_logo/1`
  (`apps/mehungry_web/lib/mehungry_web/components/svg_components.ex`) renders
  `<svg viewBox="0 0 450 120">` with no `width`/`height` attributes. On
  `/welcome`, `<.get_logo class="h-6 w-auto" />` measures ~774px wide in a
  real browser instead of the expected ~90px (24px height × 3.75 aspect
  ratio), squeezing the nav's "Browse Recipes" / "Sign in" links into
  overlapping two-line text at both mobile and desktop widths. Pre-existing —
  confirmed via `git diff` that this exact line was untouched by the
  migration. Fix: add explicit `width="450" height="120"` attributes to the
  `<svg>` (or set them via the `viewBox` values) so all browsers compute
  `width: auto` correctly from the intrinsic ratio.
- **No shared `<.card>`, `<.button>`, or `<.section_header>` component.**
  Every migrated page inlines the same handful of class strings
  (`bg-ink-panel border border-ink-panel2 rounded-2xl`, the paprika primary
  button, the basil numeric span) directly in `.heex`/`~H` blocks — the same
  pattern `/profile` already established. It works, but ~15 pages now repeat
  these strings verbatim. Worth extracting into `core_components.ex` once the
  admin rollout (below) is done and the full set of variants is known, so a
  future palette tweak is a one-file change instead of a repo-wide find/replace.
- **`SelectComponentDeep` lacks the CSS-variable seam `SelectComponent` has.**
  `SelectComponent` reads colors via `var(--sc-*, <old-slate-default>)`, which
  is what let every page retheme it with a scoped CSS block. `SelectComponentDeep`
  (used for the ingredient-search modal in `/create_recipe` and elsewhere)
  hardcodes `bg-slate-700`/`border-slate-600`/etc. directly, so it had to be
  rethemed via scoped utility-class overrides (`.create-recipe-page .bg-slate-700 { ... }`)
  instead — a less robust pattern that breaks if the component's own classes
  ever change. Worth giving it the same `--sc-*` variable treatment as
  `SelectComponent` for consistency.
- **Dead/commented-out markup found in several `.heex` files** —
  `recipe_browser_live/index.html.heex` (a commented-out sort-options block
  still referencing `bg-primary-500`/`bg-slate-800`), `shopping_basket_live/index.html.heex`
  (a commented-out USDA search input/loading state), and
  `calendar_live/meal_form_component.html.heex` (a commented-out "log
  consumption" block). None of it renders, so it was left alone rather than
  migrated, but it's stale enough (still on the pre-`ink`/`paprika` palette)
  that it's a candidate for deletion rather than resurrection.
- **`/stepper` routes to a module that doesn't exist.** `router.ex` has
  `live "/stepper", CreateRecipeLive.Show, :show`, but no
  `CreateRecipeLive.Show` module exists anywhere in
  `apps/mehungry_web/lib/mehungry_web/live/create_recipe_live/` — it would
  crash if visited. Unrelated to this migration; flagging since it surfaced
  during the `/create_recipe` pass.
- **Nutrient unit labels look wrong in places** — e.g. recipe ingredient
  amounts render as "1.0 Edible" or "200.0 grammar" (should presumably be a
  unit name and "grams"). This is a data/seed labeling issue in the
  `Food.Measurements`/USDA import layer, not a template bug, but it's now much
  more visible with the basil numeric styling drawing the eye to these
  values — worth a look independent of this design system work.

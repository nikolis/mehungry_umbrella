# Appearance: light and dark theme

**Status:** shipped on branch `light-mode` (2026-12-04). Dark is the default for the
consumer app; the **nutritionist workspace defaults to light** (2026-12-06, worklist 3-B).

## What the user gets

- A **sun / moon button** in the desktop sidebar (consumer app), the nutritionist
  sidebar and the landing-page navigation switches between dark and light.
- On **/profile** (the only place on phones, where there is no sidebar) an
  **Appearance** choice: *Dark*, *Light* or *System* (follows the phone or
  computer setting and changes with it).
- The choice is remembered in that browser and applied before the page is
  drawn, so pages never flash the wrong theme.
- **The nutritionist workspace (`/nutritionist…`) has its own setting**, which
  starts on **light** — the "clinical paper" look: white cards on a warm off-white
  page, with the sidebar always dark. Switching it there doesn't change the
  consumer app, and the other way round.
- **Compact layout** (workspace only): the button next to the sun / moon makes
  everything — text, spacing — about 12% smaller, for people who want more on
  screen. Also remembered per browser.

## What stays the same

- The look of the dark theme.
- The palette: light mode reuses the same four colours, rearranged — the warm
  parchment becomes the page, the charcoal becomes the text, paprika still marks
  actions and basil still marks numbers (both a shade deeper so they stay
  readable on a light page).
- The admin tools (`/professional`) are always dark.

## Not yet

- The choice does not follow the user across devices or into the mobile app
  (it is stored per browser, not on the account).
- Default is still dark; switching the default to *System* is planned once
  remaining less-visited pages have been checked in light mode.

Implementation: `docs/implementation/infrastructure/design_system.md` →
*Themes (light / dark)*.

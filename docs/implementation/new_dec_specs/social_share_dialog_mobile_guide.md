# Social share dialog — mobile implementation guide

> Hand-off for building the "post my recipe to Facebook / Instagram / Pinterest"
> dialog in the React Native client so it looks and behaves like the web one.
> Screenshots are in [`social_share_dialog/`](social_share_dialog/) (captured
> 2026-12-02 from the web app at 1280×900 and 390 pt wide). Server feature doc:
> [`docs/growth/social_publishing.md`](../../growth/social_publishing.md).

**Read this first:**

1. **The API is built.** Every call the dialog needs exists; §9 maps each
   dialog moment to its call, and §21 of
   [`mobile_api_spec.md`](mobile_api_spec.md) is the contract. The server side
   is the same module the web dialog uses, so the two behave alike.
2. **Accounts are connected on the web only** (a browser-session OAuth flow).
   The app shows the "not connected" / "expired" state and opens the
   `connect_url` the API returns; it cannot connect an account itself.
3. **What was already posted comes from `GET /api/v1/me/social/posts`**: per
   recipe, the latest post on each network, so the app can show "Posted" and
   "Post again" like the web's Created tab. It answers `enabled: false` with an
   empty list while post tracking is not on for the person (owner-only for
   now); then show a plain **Post** action and nothing about earlier posts.
   Posting the same recipe again is always allowed and makes another post.
4. **Which networks to offer comes from the server.** Instagram posting is
   currently owner-only in production (pending Meta App Review); Facebook and
   Pinterest are on for everyone. Do not hard-code this: `share_platforms`
   already leaves out a network that is off for the signed-in person.

---

## 1. What the dialog is

One dialog for all three networks. The recipe's **author** picks the image,
picks where the post goes, reads (and may rewrite) the post text exactly as it
will be sent, then posts. Only the destinations, a few words and the preview
layout differ per network.

![Facebook dialog, phone](social_share_dialog/phone-facebook-02-target-selected.jpg)

Rules that hold everywhere:

- Only the author of a **public** recipe may post it. Never offer the action on
  someone else's recipe or on a private one.
- Every network posts an image. A recipe without a photo cannot be posted.
- The preview text is the real post text, built by the server. **Never compose
  the caption on the client.**
- Edits to the text apply to this one post and are not saved.

## 2. Where it opens from

| Entry point | Web behaviour |
|---|---|
| Profile → **Created** tab | Each recipe row has a slot per network: "Not posted" + **Post**, or the latest post + **Post again**, or "Account not connected" + **Connect**. Tapping Post opens the dialog over the profile. |
| Feed card share menu | "Post to my Facebook Page / Pinterest / Instagram", shown only on the viewer's own recipes. |

![Created tab, phone](social_share_dialog/phone-viewport-00-created-ledger.jpg)

All three slot states come from one call, `GET /api/v1/me/social/posts`:
`platforms` says which networks to draw and whether each has an account
connected ("Account not connected" + Connect opens `connect_url`), `recipes`
carries the latest post and its numbers ("Post again"). Draw slots on every
card with `private: false`; a private recipe gets none. Refreshing the numbers
on demand is web-only.

There is no capture of a posted slot (the ledger screenshot shows "Not posted"
everywhere). It is the same slot with, in place of "Not posted": the destination
name and the day it was posted ("M3hungry · 1 Dec") in parchment 14, below it
the numbers in parchment-dim 14 with each figure in bold basil ("24 likes",
"812 reach") — or "Numbers are on their way" until the first read — a link to
the post when `permalink` is set, and **Post again** where **Post** was.

On the phone the dialog should be a full-height modal screen or bottom sheet
with the post button pinned to the bottom (see §4).

## 3. Design tokens

The dialog uses the app's warm-charcoal theme. It is dark only; there is no
light variant.

### Colour

| Token | Hex | Used for |
|---|---|---|
| `ink` | `#17140F` | Page background; text and icons **on** the orange button; scrim at 80% |
| `ink-panel` | `#211D16` | Dialog surface, sticky footer |
| `ink-panel2` | `#2B2619` | Borders, dividers, thumbnail placeholder, disabled button, text-box fill at 40% |
| `paprika` | `#E8622C` | Primary button, selected border, check mark fill, text-box focus border |
| `paprika-soft` | `#F0906B` | Text links ("Reset text", "Reconnect…"), button pressed/hover |
| `parchment` | `#F4EEDD` | Primary text |
| `parchment-dim` | `#A9A08C` | Secondary text, section labels, unselected control outline (60%) |
| `basil` | `#45C4AE` | Not used in the dialog itself; it is the spinner/logo accent |
| black at 20% | `rgba(0,0,0,0.2)` | Fill of unselected rows, notices, preview card |
| paprika at 10% | `rgba(232,98,44,0.10)` | Fill of a selected row or image tile |
| success | green-500 at 20% fill, green-400 icon (`#4ADE80`) | Result row: posted |
| error | red-500 at 20% fill, red-400 icon and text (`#F87171`) | Result row: failed; board-form error |
| warning | amber-400 (`#FBBF24`) | Icon of the "connection expired" notice |

Network marks (header only): Facebook `#2563EB` circle, Pinterest `#DC2626`
rounded square, Instagram a purple→pink→orange gradient
(`#A855F7 → #EC4899 → #FB923C`, top-left to bottom-right) rounded square. All
40×40 with a white glyph.

### Type

| Role | Font | Size / line | Weight | Colour |
|---|---|---|---|---|
| Dialog title | Serif display: Iowan Old Style → Palatino → Georgia | 18 / 28 | 500 | parchment |
| Recipe name under title | System sans | 14 / 20 | 400 | parchment-dim, one line, truncated |
| Section label ("IMAGE", "POST TO", "BOARD", "PREVIEW") | Monospace (SF Mono / Menlo) | 11.2 / 16.8, letter-spacing 0.14em (≈1.6), UPPERCASE | 400 | parchment-dim |
| Row name | System sans | 14 / 20 | 600 | parchment |
| Row detail | System sans | 12 / 16 | 400 | parchment-dim |
| Post text (editable) | System sans | 14 / 22.75 | 400 | parchment |
| Helper lines, counter | System sans | 12 / 16 | 400 | parchment-dim; counter uses tabular numbers |
| Post button | System sans | 16 / 24 | 700 | ink on paprika |
| Notice text | System sans | 14 / 20 | 400 | parchment-dim |

The serif title against sans body and mono uppercase labels is the signature of
the app's look — keep all three.

### Shape and spacing

| Element | Value |
|---|---|
| Dialog | radius 16, padding 24, 1 px `ink-panel2` ring, large black shadow; max width 720 on desktop, screen width − 32 on phone |
| Scrim | `ink` at 80% |
| Vertical gap between sections | 20 |
| Gap between a label and its content | 8 |
| Header | mark + text, gap 12, 16 bottom padding, 1 px `ink-panel2` bottom border; leave 32 on the right for the close button |
| Close button | top-right, 16 from edges, 20 px ✕ icon in parchment-dim, 6 padding, radius 8 |
| Destination row | height 62, padding 10, radius 12, 1 px border, gap 12; rows 8 apart; list scrolls after 256 |
| Row thumbnail | 40×40, radius 8, `ink-panel2`; image, or the name's first letter (14/600, parchment-dim; a leading `@` is skipped) |
| Row check control | 20×20, 1 px border; radius 6 for multi-select, full circle for single-select; selected = paprika fill + 16 px ink check |
| Image tile | 112 wide, radius 12, 1 px border; square image on top, label strip (12 px text, padding 8×6) below; tiles 12 apart |
| Image tile check | 20×20 paprika circle, top-right inset 6, ink check |
| Preview card | radius 12, 1 px `ink-panel2` border, black-20% fill, clips its content |
| Text box | radius 8, 1 px `ink-panel2` border, `ink-panel2` 40% fill, padding 8×10; border turns paprika on focus |
| Post button | height 40, padding 8×20, radius 8, icon 16 + label, gap 8; long labels truncate |
| Footer | sticky, `ink-panel` fill, 1 px `ink-panel2` top border, padding 16 top / 24 sides and bottom, content right-aligned |
| Touch targets | minimum 44 high for text actions |

Icons are Heroicons (outline unless noted): `x-mark` (close),
`paper-airplane` (post button), `check` mini (selected), `plus` ("New board"),
`plus-circle` (board form title), `exclamation-circle` (notices),
`arrow-top-right-on-square` mini (pin link), `check` / `x-mark` (results).

Motion: colour transitions only on selection, and none when the system asks
for reduced motion.

## 4. Layout

**Desktop (≥ 768):** two equal columns, gap 24. Left: image choice, then
destinations. Right: preview. Footer spans both.

![Desktop, in context](social_share_dialog/desktop-in-context.jpg)

**Phone:** one column in this order — header, IMAGE, POST TO / BOARD, PREVIEW —
with the footer pinned to the bottom of the screen while the content scrolls
under it.

![Phone viewport with pinned footer](social_share_dialog/phone-viewport-facebook-02-target-selected.jpg)

## 5. The parts

### 5.1 Header
Network mark, title ("Post to Facebook" / "Post to Instagram" / "Pin to
Pinterest"), recipe title beneath.

### 5.2 Image choice
Shown **only when the recipe has both** a cover photo and an insight graphic.
Two tiles: "Cover photo" and "Insight graphic". Exactly one is selected. With a
single image this section is absent and the preview simply shows that image.

- Default: the insight graphic if it was generated from the current cover
  photo, or if there is no cover; otherwise the cover photo.
- If the graphic was made from an older cover, show under the tiles: *"The
  insight graphic may show an earlier cover photo. Generate a new one to use
  the current photo."*
- Changing the choice changes the preview image at once.

### 5.3 Destinations
The same row for every network: thumbnail or initial, name, one detail line,
check control.

| Network | Label | Rows | Detail line | Selection | Preselected |
|---|---|---|---|---|---|
| Facebook | POST TO | The person's Pages, A→Z | Page category, then the linked Instagram handle: `Food Hall · @m3hungryapp`; "Facebook Page" when neither | **Several** (square check boxes) | The Page, when there is only one |
| Instagram | POST TO | Instagram accounts linked to their Pages; name is `@handle` | The Facebook Page name | **One** (round radio) | The account currently in use, or the only one |
| Pinterest | BOARD | Their boards, with the board cover as thumbnail | `24 pins · Public` (`1 pin`; `Secret` / `Protected`) | **One** (round radio) | None; a board just created is selected |

Choosing a different Instagram account also switches the account the person's
connection uses from then on (a server-side setting), so it is a write, not
only a local selection.

### 5.4 Preview
A card that imitates the network's post, with the text editable in place.

| Network | Order inside the card |
|---|---|
| Facebook | Identity row (32 px initial circle + Page name) → text box (6 lines) → image, full width, max height 224, cropped to fill |
| Instagram | Identity row (`@handle`) → image, full width, 224 high, cropped → text box (4 lines) |
| Pinterest | Card padding 12 → tall image, 2:3, max width 160, centred, radius 16 → pin title (14/600) → text box (4 lines) → link line (icon + `www.m3hungry.com/browse/325`) → "Saved to **Board name**" |

Identity placeholder before anything is chosen: "Choose a Page" (Facebook),
"Your Instagram account" (Instagram), "Choose a board" (Pinterest), in
parchment-dim. With several Facebook Pages chosen, the first is named and a
second line reads "and 1 more, same post".

Under the card: `736 characters · you can edit the text. The layout on Facebook
may differ.` For networks with a limit the counter reads `736 / 2,200
characters` (Instagram 2,200, Pinterest 800, Facebook none). The text box
enforces the limit. Once the text differs from the generated one, a **Reset
text** link appears on the right of that line.

The Pinterest title, the link and the image are not editable.

| Facebook | Instagram | Pinterest |
|---|---|---|
| ![](social_share_dialog/phone-facebook-02-target-selected.jpg) | ![](social_share_dialog/phone-instagram-02-target-selected.jpg) | ![](social_share_dialog/phone-pinterest-02-board-selected.jpg) |

### 5.5 Footer
Hint text (when something is missing) and the post button, right-aligned. The
button label names the destination:

| Selection | Label |
|---|---|
| Nothing | "Post to Facebook" / "Post to Instagram" / "Pin to Pinterest" (disabled) |
| One Page or account | "Post to M3hungry", "Post to @m3hungryapp" |
| Several Pages | "Post to 2 Pages" |
| A board | "Pin to Weeknight dinners" |

Disabled button: `ink-panel2` fill, parchment-dim text. It is enabled only
when there is a destination, an image and non-blank text. The hint shows the
first of these that applies:

1. "This recipe has no photo. Add one before posting."
2. "Create a board to pin to." (Pinterest, no boards)
3. "The post has no text. Write some, or reset it."
4. "Choose at least one Page." / "Choose an account." / "Choose a board."

### 5.6 Pinterest: new board
Under the board list, a "＋ New board" text button opens an inline form (it is
open by default when there are no boards): name (required, max 180),
description (optional, max 500), privacy (Public / Secret), and a small paprika
"＋ Create Board" button ("Creating…" while it runs). On success the new board
goes to the top of the list and is selected; an error shows in red under the
fields. Use the board the create call returns — Pinterest's own list lags for a
short while.

![New board form](social_share_dialog/phone-pinterest-05-new-board-form.jpg)

## 6. States

| State | What shows | Screenshot (phone) |
|---|---|---|
| Nothing chosen | Rows unselected, placeholder identity, disabled button, hint | `phone-facebook-01-default`, `phone-pinterest-01-default` |
| Chosen | Selected rows, named button | `phone-*-02-*` |
| Other image chosen | Tile selection and preview image swap | `phone-*-03-image-cover-chosen` |
| Text edited | Counter updates, "Reset text" appears | `phone-*-04-text-edited` |
| Text empty | Placeholder "Write the post text", disabled button, hint 3 | `phone-*-05-text-empty` |
| Source credit removed | Note under the counter (see §7) | `phone-facebook-08-credit-note` |
| No photo | Dim box in place of the image: "This recipe has no photo. Add one before posting."; no image tiles; disabled button | `phone-no-photo` |
| Not connected | Header + one notice + link to connections; no columns, no footer. Instagram adds a "Connect Instagram" button | `phone-*-07-not-connected` |
| Facebook connection expired | Amber-icon notice: "Facebook no longer accepts the connection to your Pages. It has expired or was removed. Reconnect it in your profile settings." Same layout as the Pinterest one | — |
| Pinterest connection expired | Amber-icon notice: "Could not load your Pinterest boards. The connection has probably expired. Reconnect it in your profile settings." | `phone-pinterest-00-connection-expired` |
| Pinterest, no boards | Notice "No Pinterest boards found. Create your first board below." + the board form | `phone-pinterest-06-no-boards` |
| Posting | Dialog content replaced by the app's loading mark (64 px animated orbit logo) centred above "Posting…" in parchment-dim 14 | `phone-state-posting` |
| Result | Title "Post Results", one row per destination (green check + "Posted successfully", or red ✕ + the network's error message), "Done" text button bottom-right | `phone-state-result` |

![Posting](social_share_dialog/phone-state-posting.jpg)

![Result](social_share_dialog/phone-state-result.jpg)

Not-connected copy:

- Facebook: "No Facebook Pages connected. Connect Facebook in your profile settings."
- Instagram: "No Instagram account connected. It connects through Facebook and
  needs a Business or Creator account linked to one of your Facebook Pages. See
  your connections."
- Pinterest: "No Pinterest account connected. Connect it in your profile settings."

Posting errors that are not from the network:

- "You can only post your own recipes."
- "This recipe is private. Make it public before posting it."
- "Posting to this network is currently unavailable."

## 7. Text rules (server-side — do not reimplement)

- The text box starts with the generated text. If the author leaves it
  untouched, send **no text** and the server builds the post as always. If they
  change it, send their text.
- What the server does to an edited text: trims it; refuses blank; for a recipe
  that came from elsewhere (it has a source, a source link or a licence) puts
  the source credit back at the end if it was removed; cuts to the network's
  limit, shortening the body rather than the credit.
- When the credit will be re-added, the dialog says so before posting: *"The
  source credit is required and will be added at the end: "Source: UniTools —
  theunitools.com (CC BY-SA 4.0) https://theunitools.com/en/data""*. The
  counter shows the length of the final text, not of what was typed. A person's
  own "Recipe by …" line may be removed freely.
- The web sends the edit to the server 200 ms after typing stops and redraws
  the counter and the note from the answer. The app should do the same against
  the preview endpoint rather than guess.

Example of a generated Facebook / Instagram text:

```
🍽️  5 A Day Salad
This nutrient-packed salad uses ten different vegetables, and each serving is equal to five cups of vegetables!

📋  Ingredients  (4 servings)
  • 4 cup  Spinach, fresh, cooked with oil
  …

📊  Nutrition per serving
  • Energy: 258 kilocalorie
  • Protein: 11.3 gram
  • Total Fat: 11.4 gram

Recipe by nikolisgal
🔗  https://www.m3hungry.com/browse/325
#m3hungry #recipe
```

A Pinterest pin has a separate title (the recipe title, max 100) and link; its
description is plainer (summary, Ingredients, Instructions, credit, hashtags)
and at most 800 characters.

## 8. Accessibility (as on the web)

- Destination list is a checkbox group (Facebook) or a radio group (Instagram,
  Pinterest), labelled by its section label; each row reports its checked state.
- Image tiles are toggle buttons reporting pressed state.
- The text box has the label "Post text".
- The close button is labelled "close". Escape / back and tapping the scrim
  close the dialog.

## 9. Endpoints

All built. The contract — request and response shapes, errors, timeouts — is
**§21 of [`mobile_api_spec.md`](mobile_api_spec.md)**; this is the map from
dialog moment to call.

| Dialog moment | Call |
|---|---|
| Show a "Post" action per network on the author's own recipe | `share_platforms` on `GET /api/v1/recipes/:id` |
| The dialog opens: connection state, destinations, images, first preview | `GET /api/v1/recipes/:id/share/:platform` |
| The author picks the other image, or edits the text | `POST /api/v1/recipes/:id/share/:platform/preview` |
| "New board" (Pinterest) | `POST /api/v1/me/social/pinterest/boards` |
| The author picks another Instagram account | `PUT /api/v1/me/social/instagram/account` |
| Post | `POST /api/v1/recipes/:id/share/:platform` |
| Show what was already posted; refresh after a successful post | `GET /api/v1/me/social/posts` |
| Not connected / expired | Open `connect_url` in the browser; accounts are connected on the website |

Posting waits for the networks (a few seconds, up to about 40): keep the
"Posting…" state up, use a 60-second timeout, and never retry automatically.
The answer has one result per destination; some may fail while others succeed,
which is the mixed result screen.

## 10. Screenshot index

All files are in `social_share_dialog/`. `phone-*` are the whole dialog at
390 pt wide; `phone-viewport-*` are a 390×844 screen showing the pinned footer;
`desktop-*` are the dialog at 720 wide.

| File suffix | State |
|---|---|
| `facebook-01-default`, `instagram-01-default`, `pinterest-01-default` | As opened |
| `facebook-02-target-selected`, `instagram-02-target-selected`, `pinterest-02-board-selected` | Destination chosen (Facebook: two Pages) |
| `*-03-image-cover-chosen` | Cover photo chosen instead of the insight graphic |
| `*-04-text-edited` | Text rewritten, "Reset text" visible |
| `*-05-text-empty` | Text cleared (Facebook, Instagram) |
| `pinterest-05-new-board-form` | Inline board form open |
| `pinterest-06-no-boards` | No boards yet |
| `pinterest-00-connection-expired` | Boards could not be loaded |
| `*-07-not-connected` | No account connected |
| `facebook-08-credit-note` | Imported recipe, credit removed from the text |
| `no-photo` | Recipe without a photo |
| `state-posting` | While the post is being sent |
| `state-result` | One success, one failure |
| `desktop-in-context` | Dialog over the profile, with scrim |
| `desktop-entry-created-tab`, `phone-viewport-00-created-ledger` | Where the dialog opens from |

Capture notes: the Facebook and Instagram destinations are the real connected
accounts of the dev owner account. The Pinterest boards ("Weeknight dinners",
"Salads & bowls", "Family favourites"), the not-connected states and the result
screen were produced by feeding sample state to the real component, because the
dev Pinterest connection had expired and nothing was actually posted. The
Pinterest link reads `localhost/…` only because it was captured in dev.

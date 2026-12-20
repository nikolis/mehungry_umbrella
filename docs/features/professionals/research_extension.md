# Research notes browser extension

> **Status:** built 2026-12-16 on branch `research-browser-extension`. Works when loaded unpacked in
> Chrome. **Not in the Chrome Web Store yet** (the owner submits it — checklist in
> [`extension/README.md`](../../../extension/README.md), listing texts in
> [`extension/STORE_LISTING.md`](../../../extension/STORE_LISTING.md); the privacy policy describes it at
> `/privacy_policy#browser-extension`, 2026-12-20). Chrome, Edge and Brave (Manifest V3).

## What it is for

A nutritionist reads most papers on PubMed, PubMed Central or the journal's own site, not in our
reader (we may only store the full text of CC0 / CC BY / CC BY-SA papers — see
[`research_notes.md`](research_notes.md) §6a). The extension brings the same "mark a passage, write a
note" workflow to the page they are already reading. Notes go to their existing research library.

## What the nutritionist does

1. **Connect once.** Opens the extension's side panel and presses *Connect to m3hungry*. A m3hungry
   window opens (log in there if needed, Google/Facebook included), shows what the extension may do,
   and they press *Connect*. No password is typed into the extension.
2. **Read a paper, wherever its text is.** On PubMed, PubMed Central (both addresses) and Europe PMC
   the extension runs by itself. On any other site (the journal's own page, a publisher platform)
   Chrome has to be asked once: the side panel shows **Allow on all journal sites** (one permission
   for every https site, after which it runs by itself everywhere) or **Only this site**. The paper
   is recognised by its DOI or PMID, so notes made on the journal's page and on PubMed belong to the
   same paper and show together.
3. **Mark and write.** Select a passage → an *Add note* button appears next to it → the side panel
   opens with the passage quoted → they write the note and save. *Write a note* in the panel makes a
   note with no passage.
4. **Come back later.** The saved passages are marked on the page again. A note in the panel scrolls
   to its passage when clicked. A note whose passage is not on this page (the abstract page vs. the
   full text) is still listed, with "This passage is not on this page".
5. **In the app.** The paper is in *Saved papers*, the note in *My notes* and on the paper's page,
   each with an **Open on the page** link back to where it was written. When we hold the paper's
   full text, the passage is also marked in the in-app reader. Tagging the paper with a condition
   (in the app) puts it on the client file's research card, as before.

The side panel also has *Save paper* / *Saved* (toggle), *Open in m3hungry*, edit and delete for
each note, and *Disconnect*.

The workspace page **Research → Browser extension** (`/nutritionist/research/extension`,
`NutritionistLive.ResearchExtensionLive`) explains it, links to the store (when
`:browser_extension_store_url` is set), shows how many browsers are connected and has
**Disconnect all**.

**Pointing it out.** Once the store link is set (`:browser_extension_store_url`) and while no browser is connected, the pages whose paper titles open PubMed carry
a banner — "Paper titles open on PubMed. Keep your notes there as you read. Get the browser
extension →" — linking to that page: the Research page (under the search box, always), the
condition's research page and the paper page (`ResearchFormatting.extension_hint/1`, `extension_hint?/1`). It never gets
in the way of the link, and disappears once a browser is connected.

## Which pages count as a paper

A page is a paper when it exposes a PMID, PMCID or DOI: in its address (PubMed, PMC, Europe PMC,
`doi.org`, `/doi/10.…` journal paths) or in its `citation_pmid` / `citation_pmcid` / `citation_doi` /
`dc.identifier` meta tags. The paper must exist in PubMed — a DOI PubMed does not know cannot be
kept (the panel says so). **Not supported:** PDFs (Chrome's PDF viewer cannot be scripted), pages
with no identifier, Firefox and Safari, tagging conditions from the extension.

## Privacy and limits

- The extension's token reaches **only** `/api/v1/extension/*`: saved papers and research notes.
  It cannot read clients, messages, appointments or anything else, and the mobile API refuses it.
- Nutritionist plan only (the connect page and every call check it).
- A connection ends after 90 days, on *Disconnect* / *Disconnect all*, or on a password change.
- A quoted passage is the nutritionist's private note: capped at 2000 characters, with up to 200
  characters of the text before and after it (to find it again), and shown to nobody else. Note
  text is capped at 4000 characters.
- The page script sends the page's paper identifiers to our server on load (to fetch the notes),
  only while connected, and only on the sites listed above or ones the nutritionist switched on.
  It does not send the page's text or browsing history.

## How it is built

```
page (PubMed / PMC / journal)          extension                         server
 content.js ── identifiers ──▶ background.js / sidepanel.js ─ Bearer ─▶ /api/v1/extension/*
 "Add note" button                (api.js: every server call;            ExtensionAuthPlug
 CSS Custom Highlight marking      extension pages, so no CORS)          RequireNutritionistPlug
```

**Server**
- **Token:** its own `users_tokens` context `"browser_extension"`, 90 days
  (`Accounts.generate_extension_token/1`, `get_user_by_extension_token/1`,
  `delete_extension_token/1`, `delete_extension_tokens/1`, `count_extension_tokens/1`);
  `MehungryWeb.Api.ExtensionAuth` + `ExtensionAuthPlug`.
- **Connect (authorization code + PKCE):** `GET/POST /extension/connect`
  (`ExtensionConnectController`, logged-in browser session). `redirect_uri` must be
  `https://<extension id>.chromiumapp.org/…` with the id in
  `config :mehungry_web, :browser_extension_ids` (env `BROWSER_EXTENSION_IDS` adds more). The code is
  a `Phoenix.Token` valid 120 s holding the user and the S256 challenge;
  `POST /api/v1/extension/token` swaps code + verifier for the token (rate-limited per IP).
- **API:** `Api.V1.ExtensionController` — the contract is in
  [`mobile_api_spec.md`](../../implementation/new_dec_specs/mobile_api_spec.md) §22.
- **Shared core functions (REST ↔ LiveView parity):** `Literature.resolve_paper/1` (PMID / PMCID /
  DOI → the study, asking PubMed only when we do not hold it, and only accepting a single match),
  `Literature.find_stored_paper/1` (database only — used on every page load),
  `ResearchNotes.create_paper_note/3` (also used by the in-app paper page), `update_note_body/3`,
  `page_anchor_details/1`, `page_url/1`.
- **Data:** no new table. A note is a `research_notes` row (`kind: "custom"`, `study_id`,
  `quoted_text`) with the page anchor in `details`:
  `%{"source" => "extension", "page_url" => …, "prefix" => …, "suffix" => …}`.
- **In the app:** `ResearchReader.place_notes/2` finds the paragraph of a note that has a quote but
  no `paragraph_id`, so it is marked in the reader; "Open on the page" on *My notes* and the reader's
  notes list.

**Extension** (`extension/`, plain JavaScript, no build step)
- `src/identify.js` — which paper a page is (pure). `src/anchor.js` — describe a passage as
  quote + text before/after with whitespace collapsed, and find it again (pure). Both tested with
  `node --test` (`cd extension && npm test`).
- `src/content.js` — page script: marks saved passages with the CSS Custom Highlight API (the
  page's own DOM is not changed), shows *Add note* in a shadow root, scrolls to a passage.
- `src/background.js` — toolbar button (opens the panel, starts the page script on a journal site),
  the right-click "Add note in m3hungry" menu, and one registered page script for the sites the
  person allowed (`syncGrantedSites`, rebuilt from the granted permissions),
  answers the page script's lookup, carries *Add note* to the panel.
- `src/sidepanel.*` — the panel. `src/api.js` — server calls and the connect flow
  (`chrome.identity.launchWebAuthFlow`).
- `_locales/en`, `_locales/el` — English and Greek.
- The manifest's `key` fixes the extension id (`mceddkmdpdkgejhflbbmnjpffpjlmama`) for unpacked
  installs. A Web Store listing gets its own id, which must be added to `BROWSER_EXTENSION_IDS`.

## Checked

Server tests (`extension_test.exs`, `extension_connect_test.exs`, `extension_token_test.exs`,
`resolve_paper_test.exs`, `research_notes_test.exs`, `research_library_test.exs`), the extension's
unit tests, and a scripted run in Chromium with the extension loaded against a local server:
connect page → token → select a passage on a live PubMed page → note saved → reload → passage marked
→ click scrolls → edit → delete → paper unsaved. **Not checked in a browser yet:** the
`launchWebAuthFlow` window itself (the script walked the same pages by hand), a PMC full-text page,
a journal site with *Always on this site*, Edge and Brave.

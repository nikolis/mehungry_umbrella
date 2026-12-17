# m3hungry Research Notes — Chrome extension

Keep notes while reading a paper on PubMed, PubMed Central, Europe PMC or a journal's site. Notes go
to the nutritionist's research library on m3hungry. What it does and how the server side works:
[`docs/features/professionals/research_extension.md`](../docs/features/professionals/research_extension.md).
API contract: `docs/implementation/new_dec_specs/mobile_api_spec.md` §22.

Manifest V3, plain JavaScript, no build step. Chrome 116+ (also Edge and Brave).

## Files

| File | Job |
|---|---|
| `manifest.json` | permissions, the sites it runs on, the fixed extension id (`key`) |
| `src/identify.js` | which paper a page is (PMID / PMCID / DOI from the address and meta tags) |
| `src/anchor.js` | describe a passage (quote + text around it) and find it again |
| `src/content.js` | page script: mark saved passages, the "Add note" button |
| `src/background.js` | toolbar button, lookups for the page script, hands a selection to the panel |
| `src/api.js` | server calls and the connect flow |
| `src/sidepanel.*` | the side panel |
| `_locales/` | English and Greek |
| `test/` | unit tests for `identify.js` and `anchor.js` |

## Run it

1. `chrome://extensions` → switch on **Developer mode** → **Load unpacked** → choose this folder.
   The id is `mceddkmdpdkgejhflbbmnjpffpjlmama` (fixed by `key` in the manifest; the server allows
   it in `config :mehungry_web, :browser_extension_ids`).
2. Open a PubMed paper, press the extension's toolbar button, press **Connect to m3hungry**.

**Against a local server:** a developer install shows a *Server* field at the bottom of the panel.
Type e.g. `http://localhost:4000`, press *Set* and allow the site when Chrome asks. Clear the field
and press *Set* to go back to production. Changing it disconnects.

## Tests

```bash
cd extension && npm test     # node --test, no dependencies
```

## Publishing to the Chrome Web Store (not done yet)

1. `./package.sh` writes `dist/m3hungry-research-notes-<version>.zip` (no developer files, no
   `"key"` — the store assigns its own key and id, no localhost access).
2. Upload the zip at https://chrome.google.com/webstore/devconsole (one-time 5 USD developer fee).
3. Listing: single purpose "keep research notes on scientific papers"; justify `identity` (connect),
   `sidePanel`, `storage` (the connection), `activeTab` + `scripting` + optional host access (journal
   sites, only when the person switches one on). Privacy: it sends the paper's identifiers and the
   person's own notes to m3hungry; no browsing history, no page text beyond the marked passage.
4. After the listing exists, put its id in the server's `BROWSER_EXTENSION_IDS` and its link in
   `BROWSER_EXTENSION_STORE_URL`, then redeploy.

# Backlink / authority check - m3hungry.com (2026-12-02)

Tier 0 only (Common Crawl web graph + verify crawler). No Moz/Bing/DataForSEO: no DA/PA, spam score, referring-domain count or anchor data. Health score NOT computed (INSUFFICIENT DATA: <4 factors).

## Measured (Common Crawl, release cc-main-2026-jan-feb-mar; confidence 0.50, domain-level; CC graphs are quarterly)
| Domain | in crawl | in rankings | PageRank / rank | Harmonic centrality / rank |
|---|---|---|---|---|
| m3hungry.com | no | no | null | null |
| www.m3hungry.com (tool normalises to m3hungry.com) | no | no | null | null |
| athlisis.com (queried as www.athlisis.com; direct run timed out at 300s, second run) | no | no | null | null |
| athlisis.gr | NOT MEASURED (two runs terminated by 300s/170s timeout) | | | |
Apex 301s to www (verified: curl). athlisis.com is live (HTTP 200) yet absent from the same graph, so the graph is not a usable discriminator at this scale: the "gap" is not measurable like-for-like. Only conclusion: neither site registers in the Jan-Mar 2026 CC host graph; our own site is also <1 year indexed (and the crawl predates recent growth).

## Verified referring domains
None. No referring pages were discoverable from free sources (CC graph has no entry; no Moz/Bing). verify_backlinks.py not run: nothing to verify. Referring-domain count = unknown, not zero.

## Outbound / own-profile signals (fetched 2026-12-02; Parsed 0.95)
- www.m3hungry.com/en/welcome: links Google Play listing twice (hero + footer, with utm referrer params) and Facebook page https://www.facebook.com/profile.php?id=61571545670703 (also JSON-LD Organization sameAs: Facebook only).
- NOT linked from homepage HTML: Instagram, Pinterest (only OAuth/share-button code in app). sameAs omits Instagram, Pinterest, Play app.
- Play listing (HTTP 200, public): contains www.m3hungry.com and /privacy_policy links -> listing links back (nofollow/redirect status not checked; Play outlinks are normally redirect-wrapped, little SEO value).
- Facebook page (200, ~585KB, page "M3hungry"): no m3hungry.com URL found in fetched HTML; likely JS-rendered/login-gated, so UNVERIFIED either way.
- Instagram (/m3hungry/) and Pinterest (/m3hungry/) return 200 but are JS shells (title "Instagram"/empty); handle names were guessed, not confirmed to be ours; link-back UNVERIFIED. Blocked/unrenderable without login.
- Social profile links are nofollow/UGC anyway: brand-signal and discovery value, not ranking equity.

## What free data cannot tell us
Referring domain count, link quality, anchors, spam/toxicity, velocity, follow ratio, geography, whether any blog/forum/directory links exist, true competitor gap. Absence from CC means "not seen in a quarterly sample", not "no links". Next real data: Google Search Console Links report (free, owner-verified) and Bing Webmaster Tools (free) - recommended over any paid key.

## Realistic link opportunities
1. Nutritionists' own sites/Instagram bios/email signatures linking their /nutritionists/:slug profile (easiest first links; give a "copy my profile badge/link" snippet in the nutritionist dashboard).
2. Greek professional bodies/directories: Πανελλήνιος Σύλλογος Διαιτολόγων-Διατροφολόγων (PSDD), regional associations, Greek health directories - member/partner listings.
3. Google Play listing + Facebook/Instagram/Pinterest bios: set website field to https://www.m3hungry.com and add Instagram/Pinterest/Play to sameAs (brand entity consolidation).
4. Data-citation / linkable assets: food species pages (/foods/:slug) with USDA-backed nutrients and PMID-cited facts, seasonality data per country; pitch to food bloggers, dietetics students/university nutrition departments, Wikipedia/Wikidata editors (cite where licence permits).
5. Public-domain/CC recipe sources you credit (USDA MyPlate, Gutenberg, UniTools CC BY-SA) - their "who uses this data" pages/GitHub awesome-lists.
6. Product directories: Product Hunt, AlternativeTo (vs Athlisis-type tools), Greek startup directories, Greek app-review blogs, Android app listing sites.
7. Guest articles / data stories to Greek health/lifestyle sites using Articles feature (per-nutritionist scientific articles) with author profile link.
Avoid: bulk directories/paid links.
Note: YMYL condition pages are deliberately non-public, so do not seek links to them.

# Agent-readiness audit: www.m3hungry.com (2026-12-02)

Lighthouse Agentic Browsing: NOT MEASURED. PSI returned HTTP 429 (daily quota, no API key) for mobile and desktop. Retry with a Google API key.
Agent-UX heuristic (separate from Lighthouse): /en/nutritionists 100, /en/for-nutritionists 100, /en/trial 97 (complete). 
Agent-readiness score (judgement, not Lighthouse): 78/100.

## Verified
- Server-rendered: 704 words without JS on /en. 404s are real 404s. robots.txt 200, single `User-agent: *` group, Sitemap declared; no Content-Signal; no AI-specific groups.
- A11y tree: 0 div onclick widgets on the 3 pages, 0 unlabeled inputs, 0 unnamed interactive on directory and for-nutritionists. Landmarks 7/14/1.
- /en/trial: 1 unnamed interactive node (-3). Forms use phx-submit; the cookie-consent forms are plain POST. Trial form `<form phx-submit method=post>` has no `action`, so it needs the websocket (and Turnstile JS) to submit.
- /llms.txt, /llms-full.txt, /en.md: 404. Accept: text/markdown -> 406. /.well-known/ai-catalog.json, agent-card.json, mcp.json, security.txt: all 404. No WebMCP (0 registerTool; 2 unannotated forms = cookie consent).
- /en/nutritionists currently shows the waitlist state ("first-profiles" heading) with no profile links in the HTML, so the find-and-book journey cannot be completed yet (no profiles to link to).
- Static scan of source: 6 phx-click handlers on non-button elements, e.g. components/core_components.ex lines 43, 258, 310 (`<div class="cursor-pointer" phx-click="save_user_follow">`) and components/select_component/select_component_deep.ex:22 (`<div phx-click="open_modal">`).

## Not tested / inferred
- Agent user-agent status codes (ChatGPT-User, Claude-User, Perplexity-User, Google-Agent): not run, UA testing was not authorized by the user. No WAF challenge was seen on plain requests (Fly edge only). Inferred: the * group allows them; documented behaviour per vendor-matrix (checked 2026-09-23): Claude-User honours robots, ChatGPT-User may not apply, Perplexity-User and Google-Agent generally ignore.
- /en/nutritionists/:slug booking form, /en/foods/:slug, /en/browse, /en/search: not individually inspected (could not run for lack of profile links; others not probed).
- Turnstile on /en/trial will block automated agents by design (inferred); accessibility of the widget not checked.

## Access policy
- Training: allowed by default (no named group, no Content-Signal)
- Search: allowed by default
- User-triggered agents: allowed by default
All three are unstated; it is a policy choice, not a defect.

## Findings
P2 (do now, small)
1. Unnamed interactive node on /en/trial. Likely the Turnstile container/iframe or the cookie-banner control. Add an accessible name. Source: apps/mehungry_web/lib/mehungry_web/live/trial_live/index.ex (and the layout).
2. phx-click on divs (follow toggle in core_components.ex:43,258,310; select_component_deep.ex:22) have no role or keyboard access, so an agent's a11y tree sees generic nodes. Change to `<button type="button">`. Affects logged-in/recipe surfaces more than the key public journeys.
3. Trial signup requires websocket + Turnstile with no plain-POST fallback. Acceptable (anti-abuse is intended); note that agents will not complete it. Optional: give the form an `action` fallback.

P3 (opportunity, low effort)
4. Add named robots groups and a Content-Signal line stating your intent (e.g. `Content-Signal: search=yes, ai-input=yes, ai-train=no`). Draft proposal (Cloudflare/IETF, checked 2026-09-23); a preference, not enforcement. Source: robots.txt generator in the web app (grep "Disallow: /profile").
5. /.well-known/security.txt (RFC 9116) is the only well-known file worth adding now; cheap.
6. /llms.txt: a valid one (H1, > summary, Markdown links) would add a counted Lighthouse pass. Community spec, Google ignores it. Low value; ~15 minutes.

Speculative, skip for now: WebMCP (W3C CG draft; WebKit opposes), ai-catalog.json (draft), agent cards, Markdown negotiation, Web Bot Auth. No consumer agent is confirmed to use them. No ranking, citation or traffic effect should be promised.

Biggest practical item: the directory has no nutritionist profiles yet, so the core journey is empty; agent-readiness work matters less than content there.

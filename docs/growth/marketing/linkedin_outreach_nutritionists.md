# LinkedIn outreach — nutritionists and dietitians (UK + Ireland)

Written 2026-12-01. Founder-led, one-to-one messages on LinkedIn to practitioners who run their own
practice. Runs beside the paid test ([`2026-12_smoke_test.md`](2026-12_smoke_test.md)); the email
counterpart for Ireland is [`email_outreach_ireland.md`](email_outreach_ireland.md).

**Goal:** conversations first, trials second. Ten real replies teach more than the whole ad test.

## Rules before you start

Not legal advice; check anything you rely on.

- **By hand only.** LinkedIn's terms forbid scraping and automation tools (auto-connect, auto-message
  extensions). They restrict accounts for it. Everything below is manual.
- **Ireland:** a message about practice software to someone who presents themselves on LinkedIn as a
  practising dietitian is, as we read the Irish ePrivacy Regulations (S.I. 336/2011, reg. 13), allowed
  on an opt-out basis because it relates only to their professional activity. Say who you are and stop
  on any "no".
- **UK is stricter.** The ICO treats social-media direct messages as "electronic mail" under PECR.
  Unsolicited *marketing* to a **sole trader** needs consent; to a **limited company / LLP** it does
  not. Most freelance dietitians are sole traders. So in the UK:
  - Prefer people whose practice is a limited company (check the name on
    [Companies House](https://find-and-update.company-information.service.gov.uk/)) — the direct
    template is fine for them.
  - For sole traders use the **conversation-first** path: connect without a pitch, and send product
    details only when they ask for them.
- **Everyone:** one follow-up at most. A "no thanks" or no reply after the follow-up ends it — mark
  them `closed` in the log and never message again.
- **Claims:** only what is true today (see the claims check in
  [`google_ads_nutritionists.md`](google_ads_nutritionists.md)). The trial is 30 days and takes a card
  up front — say so if asked. Don't mention paid online consultations (not live).

## How to find them

### LinkedIn search

Search → **People**, then filter **Locations** (Ireland; or United Kingdom) and put one of these in
the search box (LinkedIn supports `AND` / `OR` / `NOT` and quotes):

```
(dietitian OR dietician OR nutritionist) AND ("private practice" OR freelance OR "clinic" OR founder OR owner OR "self-employed")
("registered dietitian" OR "CORU registered") AND (founder OR owner OR "private practice")        ← Ireland
("registered dietitian" OR "HCPC registered" OR "registered nutritionist" OR ANutr OR RNutr) AND (freelance OR founder OR owner)   ← UK
```

Add `NOT (student OR intern OR NHS OR HSE OR recruiter)` if the results fill with employees.

**Good fit:** runs their own practice or small clinic, sees clients one-to-one, posts about their
work. **Skip:** hospital/NHS/HSE-only staff, students, food-industry and research roles, people whose
profile says "no sales messages".

### Google, when LinkedIn search runs out

```
site:linkedin.com/in "dietitian" "private practice" Dublin
site:linkedin.com/in "registered nutritionist" "freelance" Manchester
```

### Check they are who they say (and learn one true thing about them)

| | Register / directory |
|---|---|
| Ireland — dietitians | CORU register (protected title); INDI "Find a Dietitian" |
| UK — dietitians | HCPC register (protected title); BDA Freelance Dietitians directory |
| UK — nutritionists | AfN register (ANutr / RNutr) |

Use these to **verify and personalise**, not to harvest lists. Read the person's profile and website
for two minutes: what they specialise in, how clients book today. That detail goes in the message.

### Pace

10–15 new people a day, 3–4 days a week. LinkedIn caps connection requests at roughly 100 a week and
free accounts get only a few *personalised* invitation notes a month — when the notes run out, send
the plain request and put the message after they accept.

## Messages

Replace every `[…]`. Keep the first line about them, not about us.

### Connection note (≤ 300 characters) — Ireland and UK

> Hi [First name] — I build M3Hungry, practice software for dietitians and nutritionists (I'm the
> founder). I saw you run [practice name / specialise in X] and would value connecting with people
> who do this work day to day.

(No link, no pitch. 244 characters before you fill the brackets — check the count after.)

### Ireland — message after they accept

> Thanks for connecting, [First name].
>
> I'll be direct about why I got in touch: I'm the founder of M3Hungry, a workspace for dietitians and
> nutritionists — client files, booking with Google Calendar sync, progress charts, PubMed research
> grouped by condition, and AI meal-plan drafts that reach a client only after you approve them. You
> also get a public profile page that Google can index.
>
> We're new in Ireland, which means your profile would be among the first Irish ones in our directory.
> I noticed you [one specific, true thing: work mostly with IBS clients / take bookings by email /
> write your plans in Word] — that's the kind of week it's built for.
>
> If you'd like to look: [LINK]
> It's free for 30 days, then €29.90 a month. I'd also gladly take 15 minutes of blunt feedback
> instead — that helps me more than a sign-up.
>
> And if this isn't for you, just say so and I won't message again.

### UK — limited-company practice (direct)

Same as the Ireland message, with these changes: "We're new in the UK, which means your profile would
be among the first UK ones in our directory", and write "dietitian" only for HCPC-registered people
(it's a protected title in the UK; "nutritionist" is not).

### UK — sole trader (conversation first, no pitch)

> Thanks for connecting, [First name].
>
> I'm building practice software for dietitians and nutritionists and I'm trying to understand how
> people in private practice actually run their week before I assume anything. One question, if you
> have a minute: what do you use today for client notes and meal plans, and what annoys you most
> about it?
>
> No pitch attached — I'm happy to just hear the answer.

Only if they answer **and** ask what you're building, or say they'd like to see it:

> Happy to show you — it's here: [LINK]. 30 days free, then €29.90 a month; no obligation, and I'd
> still rather have your honest view than a sign-up.

This must be a real question you want answered. Asking "for feedback" as a cover for a sales message
is exactly what the rules are written against — if they don't ask, don't send the link.

### One follow-up (7 days later, only if no reply)

> Hi [First name] — no need to reply if the timing's wrong. If it's useful later, the page is here:
> [LINK]. I won't follow up again.

(For UK sole traders who never answered the question: no follow-up with a link. Leave it.)

## Tracking

### The link

Every person gets their own code in `utm_content`. Codes are opaque — never a name or email.

```
https://www.m3hungry.com/en/for-nutritionists?utm_source=linkedin&utm_medium=outreach&utm_campaign=ie_nutri_linkedin&utm_content=li-ie-001
https://www.m3hungry.com/en/for-nutritionists?utm_source=linkedin&utm_medium=outreach&utm_campaign=uk_nutri_linkedin&utm_content=li-uk-001
```

Always link to `www.m3hungry.com` (not the apex) so the tags survive without a redirect.

### The log (keep it private — a spreadsheet on your machine, not in git)

| code | name | country | company type | profile URL | connected | messaged | follow-up | replied | outcome |
|---|---|---|---|---|---|---|---|---|---|
| li-ie-001 | … | IE | sole trader | … | 12-02 | 12-03 | | yes | call booked / closed / signed up |

### What you can see, and where

| Question | Where | Limits |
|---|---|---|
| Did anyone from LinkedIn **sign up**? | `/professional/analytics` → "Sign-ups by source" → row `linkedin / outreach / ie_nutri_linkedin` (sign-ups, confirmed, paid/trial) | Counts everyone, cookie consent or not. Per campaign, not per person. |
| **Which person** signed up? | `user_acquisitions.utm_content` holds their code (query below) → look the code up in your log | Only if they sign up in the same browser they clicked in (first tagged landing is kept in the session cookie; first touch wins). |
| Did anyone **visit without signing up**? | GA4 → Reports → Acquisition → Traffic acquisition → "Session campaign" = `ie_nutri_linkedin`; add "Session manual ad content" to see the code. Clarity → Recordings, filter URL contains `utm_campaign=ie_nutri_linkedin` | **Only visitors who accepted cookies.** A visitor who declines is invisible until they sign up — there is no server-side visit count for tagged links today. |
| **What did they do in the app?** | The query below | — |

LinkedIn opens links in its in-app browser on phones. A person who clicks there and signs up later in
Chrome shows up as "direct / organic". Expect to under-count; ask people who reply how they found
the sign-up page.

### What each outreach sign-up did in the app

Run in the Supabase SQL editor (read-only). It covers both outreach channels.

```sql
select
  a.utm_campaign,
  a.utm_content                          as code,
  a.signup_method,
  u.inserted_at::date                    as signed_up,
  u.confirmed_at is not null             as confirmed,
  s.tier, s.status                       as sub_status,
  coalesce(p.is_public, false)           as profile_public,
  (select count(*) from professional_clients c      where c.professional_id = u.id) as clients,
  (select count(*) from research_notes r            where r.user_id = u.id)         as research_notes,
  (select count(*) from nutritionist_plan_drafts d  where d.professional_id = u.id) as ai_drafts,
  (select count(*) from professional_appointments t where t.professional_id = u.id) as appointments
from user_acquisitions a
join users u                     on u.id = a.user_id
left join user_subscriptions s   on s.user_id = u.id
left join professional_profiles p on p.user_id = u.id
where a.utm_medium = 'outreach'
order by u.inserted_at desc;
```

"Activated" (strategy Phase 2) = profile public + at least 1 client + 1 research note or AI draft,
within 7 days of the trial starting.

## What good looks like

Small numbers, so read them as signals only.

| Step | Healthy |
|---|---|
| Connection requests accepted | ≥ 30% |
| Accepted → replied | ≥ 20% |
| Replied → call or sign-up | ≥ 1 in 5 |

After 50 people: if fewer than 3 have replied, change the first line of the message (one variable at
a time) before sending more. Write down what people say they use today — that list is the input for
the comparison page deferred in the Google build sheet.

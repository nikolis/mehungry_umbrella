# Email outreach — dietitians and nutritionists in Ireland

Written 2026-12-01. Personal, one-to-one emails from the founder's own mailbox to practitioners in
the **Republic of Ireland only**. The LinkedIn counterpart (UK + Ireland) is
[`linkedin_outreach_nutritionists.md`](linkedin_outreach_nutritionists.md).

## Why Ireland only

Not legal advice; confirm before relying on it.

- **Ireland:** as we read the ePrivacy Regulations (S.I. 336/2011, reg. 13), an email address that
  reasonably appears to be used mainly for someone's **commercial or official activity** may receive
  an unsolicited email that relates **solely to that activity**, provided the sender is identified
  and an easy opt-out is given. Practice software sent to a practice's published contact address fits.
- **UK:** PECR requires consent for marketing email to sole traders, which most freelance dietitians
  are. **Do not use this document for UK addresses** — and Northern Ireland is UK. Check the address:
  a `.co.uk` practice in Belfast, Derry or Newry is out.
- **GDPR still applies** in Ireland: the address is personal data. We rely on legitimate interests,
  tell the person where we found their address, and stop for good when they object. The assessment is
  written down at the end of this file.

## Who qualifies — check all four for every recipient

- [ ] Practises in the Republic of Ireland (address or phone on their own site).
- [ ] The email is one **they published for professional contact** — on their practice website, or
      their own listing where they invite enquiries. Not a personal address found elsewhere, not a
      guessed address (`firstname@…`), not one from a bought or scraped list.
- [ ] They run a practice (private clients, own clinic). Not a hospital/HSE-only employee, not a student.
- [ ] They are not in the suppression list below, and you haven't already messaged them on LinkedIn.

## Where to find them

Find the **person** in a directory, then take the address from **their own website**. Directories'
terms usually forbid harvesting their listings for marketing; a practitioner's own contact page is
an address they chose to publish.

- INDI (Irish Nutrition & Dietetic Institute) "Find a Dietitian" — names and practices by county.
- CORU register — confirms a dietitian is registered ("dietitian" is a protected title in Ireland).
  It lists no email addresses.
- Google: `dietitian private practice Cork`, `nutritionist clinic Galway`, `"registered dietitian"
  Limerick book a consultation` — go to the practice site's Contact page.
- NTOI directory for nutritional therapists (a different profession — write "nutritional therapist",
  not "dietitian").

Spend two minutes on the site before writing: what they specialise in, how clients book, whether
they mention meal plans. One true detail goes in the email.

## Sending rules

| Rule | Why |
|---|---|
| **10–15 emails a day at most**, each written and sent by hand | Keeps it personal correspondence in fact, and keeps your mailbox out of spam filters |
| Plain text, no images, no tracking pixel, **one link** | Pixels are tracking that needs consent; plain text also lands better |
| No mail-merge or bulk-send tool, no BCC batches | Same reasons |
| Say you're the founder and it's about M3Hungry, in the first two lines | The sender must be identified; nobody should mistake it for a client enquiry |
| Say where you got the address | GDPR transparency (Art. 14) |
| Opt-out in every email: "reply 'no thanks' and I won't write again" | Required; a reply is the easiest opt-out there is |
| **One follow-up**, 7 days later, then stop | — |
| Record every opt-out the same day | — |

Your personal address is fine for this volume. The signature must still show the business behind it.

## The email

Replace every `[…]`.

**Subject** (pick one; no "RE:", no fake familiarity):

- `Practice software for dietitians — from the founder`
- `A question about how you run [Practice name]`
- `[First name], a tool for your client meal plans`

**Body:**

> Hi [First name],
>
> I'm [Your name], the founder of M3Hungry — practice software for dietitians and nutritionists. I
> found your address on the contact page of [practice website], and I'm writing because [one specific,
> true thing: you work mostly with IBS and coeliac clients / you take bookings by email / you offer
> meal plans with your follow-ups].
>
> What it does, in one place:
>
> - client files, visit notes and progress charts
> - booking with Google Calendar sync
> - PubMed research grouped by condition, with notes you can save against a client
> - AI drafts of a client's weekly meal plan — nothing reaches the client until you approve it
> - a public profile page that search engines can index
>
> We're new in Ireland, so your profile would be among the first Irish ones in our directory.
>
> You can look at it here: [LINK]
> It's free for 30 days (a card is asked for at the start), then €29.90 a month, cancel any time.
>
> If you'd rather not try anything but would give me ten minutes of honest feedback on whether this
> fits a practice like yours, I'd value that just as much.
>
> If this isn't of interest, reply "no thanks" and I won't write again.
>
> [Your name]
> Founder, M3Hungry — https://www.m3hungry.com
> [Registered business name and address]
> [Phone, optional]

**Follow-up (once, 7 days later, as a reply to your own email):**

> Hi [First name] — just making sure this reached you. If it's not relevant, no reply needed and I
> won't write again. The page, in case it's useful later: [LINK]

**If they ask "how did you get my email?"** — answer plainly: from the contact page of their website,
on [date]; you hold their name, practice and that address in a private outreach list; you'll delete
it now if they want.

## Tracking

### The link

One code per person in `utm_content` — opaque, never a name or address.

```
https://www.m3hungry.com/en/for-nutritionists?utm_source=email&utm_medium=outreach&utm_campaign=ie_nutri_email&utm_content=em-ie-001
```

Use `www.m3hungry.com`, and paste the full URL as plain text (no link shortener — shorteners look
like phishing and hide where the link goes).

### The log (private spreadsheet, not in git)

| code | name | practice | email | source URL | date found | sent | follow-up | reply | outcome |
|---|---|---|---|---|---|---|---|---|---|
| em-ie-001 | … | … | … | practice.ie/contact | 12-02 | 12-02 | | | |

`source URL` + `date found` are what you answer with if asked where the address came from.

### Suppression list (same spreadsheet, second tab)

Everyone who said no, plus anyone who replied angrily or whose email bounced. Check it before every
send. **Never delete this list** — it's what stops you writing to them again. Keep only the address
and the date.

### Results

| Question | Where |
|---|---|
| Sign-ups from email | `/professional/analytics` → "Sign-ups by source" → `email / outreach / ie_nutri_email` |
| Which person, and what they did in the app | The SQL query in [`linkedin_outreach_nutritionists.md`](linkedin_outreach_nutritionists.md#what-each-outreach-sign-up-did-in-the-app) (it covers every `utm_medium = 'outreach'` sign-up; `code` maps to this log) |
| Visits without a sign-up | GA4 Traffic acquisition (session campaign `ie_nutri_email`) and Clarity — **consented visitors only** |
| Opens | Not tracked, on purpose (no pixel). Replies are the signal. |

### What good looks like

| Step | Healthy |
|---|---|
| Replies (any) | ≥ 5% |
| Positive replies / calls | ≥ 2% |
| Opt-outs + annoyed replies | < 5% — above that, stop and rework the email |
| Bounces | < 3% — above that, the addresses are stale; re-check sources |

After 50 emails with fewer than 2 replies: change the subject and the first sentence, nothing else,
and try another 50.

## Legitimate-interests note (keep with the log)

- **Purpose:** tell practising dietitians/nutritionists in Ireland about software for running their
  practice, and ask for feedback.
- **Necessity:** there is no way to reach an independent practitioner about a professional tool that
  uses less data than their published professional contact address.
- **Balance:** the address was published by the person for professional contact; the message concerns
  only their professional activity; volume is one email plus at most one follow-up; no tracking pixel;
  an objection is honoured immediately and permanently. A practitioner would reasonably expect
  occasional supplier contact at that address.
- **Data held:** name, practice, professional email, source URL, dates, outcome. Private spreadsheet,
  founder access only.
- **Retention:** delete non-responders 6 months after the last email; keep the suppression list
  (address + date only) indefinitely.
- **Rights:** objection or deletion requests are actioned the same day by reply.

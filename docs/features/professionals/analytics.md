# Nutritionist Analytics — Earnings & pipeline

The nutritionist-gated analytics page at **`/nutritionist/analytics`**
(`MehungryWeb.NutritionistLive.AnalyticsLive`). It answers the three questions a
solo practice actually acts on: *am I getting paid, is my calendar full, and
where is money leaking?* — read straight from the Stripe Connect payments ledger
(`professional_payments`), never from Stripe directly, **plus payments taken at
the practice** that the nutritionist records on each session (6-F, 2026-12-10).

Reachable from the nutritionist sidebar ("Analytics", `hero-chart-bar`). Gated by
`NutritionistAuthLive` like the rest of `/nutritionist/**` (pro subscription
required; a non-nutritionist is redirected to `/upgrade?plan=pro`).

## What it shows

**Unpaid sessions (6-F).** Below the totals, the confirmed sessions that have
already taken place with no payment recorded and none online
(`PracticePayments.unpaid_sessions/2`, newest 50).
- Each row has the amount, defaulting to the service's price (typed "50" or
  "50,00"); how it was paid (cash / card / bank transfer); **Paid**; and **No charge**.
- Recording one takes it off the list and adds it to every figure below.
- The same control is in the session dialog on the calendar (**Payment**), which
  can also mark a session unpaid again.
- A session paid online can't be recorded twice.
- A session counted against a package the client bought (C-4) is not unpaid: it is not
  listed, gets no reminder, and no payment can be recorded on it. It carries no money, so
  no earnings figure changes. See `appointments_booking.md` → "Package balance".

**Reminder to the client (outside review C-6).** Under each unpaid row, **Send
reminder** emails the client that the session has no payment on record
(`PracticePayments.send_reminder/2` → `AppointmentMailerWorker` kind
`"payment_reminder"`).
- Sent only on the nutritionist's click, after a confirm box. Nothing is sent
  automatically.
- At most one every 7 days per session (`professional_appointments.payment_reminder_sent_at`).
  The row then reads "Reminder sent <date>" and the button comes back after 7 days.
- No button, and the row says so, when there is nobody to write to: an outside
  client (name only), a client with no login yet, or an account without a real
  address.
- No reminder line at all for a session whose card payment was refunded or is
  disputed. The session stays in the list.
- The email, in the client's language, says the nutritionist's name and the
  session's date and time, asks them to ignore it or tell the nutritionist if
  they have paid, and links to their nutritionist page. It has no amount, no
  service name and no payment link — payment is arranged between the two.
- It records nothing about money, and there is no in-app or push notification.
- The job checks again before sending: a session paid, refunded or disputed
  since the click gets no email.
- The reminder is on Earnings only, not in the calendar's session dialog.

A time-range control (**This week · This month** (default) **· All time ·
Custom**) scopes the whole page: tiles, charts and the payments list. **Custom**
shows two date boxes (From / To); it opens on this month so far. A period is made
of the practice's own days — see "Periods and the practice timezone" below.

**Payments list (outside review C-2).** Between "Unpaid sessions" and the charts,
every payment of the period, newest first, 25 at a time ("Show more"):
- the payment date, client, service, amount, platform fee, net, and a status —
  "Paid online", "Partly refunded €x", "Refunded €x", or "Paid at the practice ·
  cash / card / bank transfer";
- exactly the rows "Net earned" adds up (`Professionals.list_payments/3` reads the
  same `earning_rows` as the total), so the net column sums to the tile. Holds
  awaiting accept, released holds, failed or disputed payments and no-charge
  sessions are not listed;
- an online payment is dated when it was captured. **A payment taken at the
  practice is dated when the nutritionist recorded it** (that is the date the
  totals use); when the session was on another day the row also says
  "Session 2 Mar 2026";
- a fully refunded payment shows a negative net (minus the platform fee), as the
  tile counts it;
- a client is named as everywhere in the workspace (`ClientNames`); a client
  with no account by the name typed on the session; a deleted account reads
  "Client";
- from `xl` up it is a table-like grid (the service sits under the client's
  name); under it each payment stacks, each amount with its own small label,
  with no sideways scroll.

**CSV export (outside review C-3).** "Download CSV" on the Payments list hands the
accountant the list for the period on screen:
`GET /nutritionist/analytics/payments.csv` with the same `range=week|month|all` or
`from=…&to=…` params (`MehungryWeb.NutritionistPaymentsExportController`).
- **Own rows only.** The nutritionist is always the signed-in user; no id is read
  from the request. It needs the nutritionist subscription, like the page
  (otherwise a redirect to `/upgrade?plan=pro`).
- Columns: Date, Session date, Client, Service, Paid by, Amount, Refunded,
  Platform fee, Net, Currency, Status. Dates are `YYYY-MM-DD` on the practice's
  clock; "Session date" is blank when the session no longer exists.
- **Format follows the page language** (`MehungryWeb.PaymentsCsv`, file format in `MehungryWeb.Csv`): Greek gets `;`
  between fields and a decimal comma, English `,` and a dot — what the
  spreadsheet on that computer expects. UTF-8 with a byte-order mark, CRLF line
  ends, every field quoted. Amounts are plain numbers (no € sign, no thousands
  mark).
- **Formula guard.** A text cell starting with `=`, `+`, `-`, `@`, tab or carriage
  return gets a leading `'`, so a name such as `=HYPERLINK(…)` is never run by a
  spreadsheet. Amount cells are left alone (a refunded row's net is a real
  negative number).
- At most 10,000 rows (`Professionals.payment_export_cap/0`); a longer period is
  cut there and logged, with no notice in the file.
- File name: `m3hungry-payments-<from>_<to>.csv`, or `m3hungry-payments-all.csv`.
- Nothing here touches Stripe or changes a payment; it only reads.

**The client's side.** The client sees their own payments in a "Payments" section
at the end of `/my-nutritionist` (`Professionals.list_client_payments/2`) — see
`client_connection.md`.

- **Hero KPI tiles**
  - **Net earned** — captured earnings for the range, net of our platform fee
    (5% + €0.50) and any refunds, labelled "after the platform fee". Since
    2026-12-12 the fee is never returned on a refund, so a fully refunded
    booking (one the nutritionist cancelled) counts as **minus the fee** — it
    matches what Stripe actually took from their balance. Known limits: the
    **new vs returning** split ranks only bookings that brought money in (a
    cancelled first booking doesn't make the next one "returning"), so it and the
    **outcome** breakdown leave those −fee rows out and need not add up to the
    headline; and rows fully refunded **before** 2026-12-12 had the fee returned
    but count as −fee too (no column records it — in prod only the owner's €1
    test, −€0.05).
  - **In flight** — gross value of authorized-but-uncaptured holds (bookings
    awaiting the nutritionist's accept). Prompts a same-day action.
  - **Pending requests** — count of `requested` appointments, linking to the
    calendar to accept/decline.
- **Revenue over time** — net € per period (per-day within a week/month, per-month
  for all-time), plus a small appointments-per-week bar and the active-client count.
- **Where it came from** — a breakdown of net revenue by a selectable dimension:
  - **By service** — which `ProfessionalService` (intro / session / package) earned
    what. Top 6, remainder folded into "Other".
  - **New vs returning** — first-time vs repeat clients, classified by each client's
    lifetime-first captured payment.
  - **By outcome** — captured / no-show-retained / refunded / released.
    "No-show retained" is the net of a card payment kept on a session marked as a
    no-show, **plus a payment recorded at the practice on such a session**
    (`revenue_by_outcome/2` splits the practice sum by appointment status). Marking
    a no-show moves money between "Captured" and "No-show retained" only: net
    earnings, by-service and revenue-over-time do not change. The
    appointments-per-week bar counts confirmed sessions, so a no-show leaves it.
- **Outcome strip** (shown only when there's refund/release leakage) — the four
  outcome buckets as € figures: Captured · No-show retained · Refunded ·
  Released (declined/expired holds, €0 earned).

**Empty state is first-class.** With no captured or in-flight payments yet (the
common starting point, and the state while `:consultation_payments_enabled` is
off), the revenue panels show a "No revenue recorded yet" prompt instead of empty
charts; the client/appointment context stays live.

## Deliberately NOT included: demographic revenue cuts

The page does **not** break revenue down by client **age, gender, or condition**,
and this is an intentional product decision, not an omission:

- At the single-digit client counts a solo practice has, "revenue by gender/
  condition" effectively discloses **per-client earnings** (small-N
  re-identification).
- Condition is **GDPR Article 9 special-category health data**; building a revenue
  analytics product keyed on it is a new processing purpose with near-zero
  decision value for the nutritionist.
- It invites optimising a *health* practice toward a protected characteristic.

The breakdowns we ship instead (service / new-vs-returning / outcome) are the
decision-relevant, privacy-safe cuts. Do not add demographic revenue segmentation
without a specific, justified reason and the matching DPA/safeguards (minimum
bucket-size suppression at the very least).

## Where the numbers come from

All aggregation is **SQL `GROUP BY`/`sum` in `Mehungry.Professionals`**. The only
rows loaded are one page of the Payments list (or a capped CSV export). Every
figure except In flight reads one combined set of rows, `earning_rows/1`, which
is a `UNION ALL` of two sources:
- kept Stripe payments, net of fee and refunds, dated at capture;
- payments recorded at the practice (`professional_appointments.practice_amount_cents`
  > 0, dated `practice_paid_at`).

Each row carries a `client_key`, so new-vs-returning tells clients apart; an
external client is keyed by name. "Captured" in the outcome view includes the
practice payments. Net is the single shared formula
`amount_cents − platform_fee_cents − refunded_amount_cents` over rows the
nutritionist keeps money on (`paid` + `partially_refunded`), identical to
`AppointmentPayment.net_cents/1`, so the dashboard can never drift from the ledger.

| Figure | Function |
|---|---|
| Net earned (range) | `net_earnings_cents/2` (all-time alias: `professional_net_earnings_cents/1`) |
| In flight | `in_flight_cents/1` |
| Pending requests | `count_pending_requests/1` |
| Revenue over time | `revenue_per_period/4` (`:day`/`:week`/`:month`, then the practice timezone; UTC by default) |
| Payments list, CSV export | `list_payments/3` (`:limit`, `:offset`; `:client_id` keeps one client's rows and `:before` — a `{ts, row_id, source}` already listed — continues after it, both used by the client file's Timeline, D-10), `payment_export_cap/0` |
| A client's payment history | `list_client_payments/2` — no fee, no net |
| Appointments/week | `appointments_per_week/2` |
| By service | `revenue_by_service/2` |
| By outcome | `revenue_by_outcome/2` |
| New vs returning | `revenue_new_vs_returning/2` |

A `date_range` is `:all` or a `{start_ndt, end_ndt}` `NaiveDateTime` tuple (UTC). It
applies to each row's date (capture, or when the practice payment was recorded).

`earning_rows` takes a scope — `{:professional, id}` or `{:client, id}` — and also
carries what the list needs (gross, fee, refunded, status, method, currency, the
client and the session), so the list, the export and the client's history can
never show a row the totals don't count.

### Periods and the practice timezone

`MehungryWeb.EarningsRange` resolves the period for both the page and the CSV.
A period runs from local `00:00:00` of its first day to local `23:59:59` of its
last, in the nutritionist's profile `timezone`, converted to UTC for the query
(no timezone set = UTC). "This week" starts on Monday, "This month" on the 1st,
both up to today. The revenue chart's bars are cut on the same clock
(`revenue_per_period/4`): daily bars for a period of up to 62 days, monthly
beyond that and for all time. Unreadable params fall back to this month; dates
given the wrong way round are swapped.

Charts reuse the existing Vega-Lite pattern (`Hooks.VegaLite`, `width: :container`
so the three charts stay responsive), with basil (`#45C4AE`) marks to match the
nutritionist section.

## Caveats

- **Single currency.** Sums assume one currency (default `eur`); mixed-currency
  practices would need per-currency grouping before summing raw cents.
- **Practice-timezone periods (since 2026-12-20).** Periods and chart bars follow
  the nutritionist's profile `timezone`; before, they were cut in UTC, so a
  payment near midnight may now fall in the neighbouring day, week or month.
  The appointments-per-week bar is still cut in UTC.
- **A practice payment's date is when it was recorded**, not the session's; the
  list and the CSV show the session date beside it.
- **Mixed currency in the list.** A row carries its currency and the CSV has a
  Currency column, but the page prints every amount with a € sign.
- **Needs payments live.** The revenue half has data only when
  `:consultation_payments_enabled` is on (see
  `docs/implementation/professionals/payments/nutritionist_payments_stripe_connect.md`);
  otherwise it renders the empty state.

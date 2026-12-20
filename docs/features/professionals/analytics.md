# Nutritionist Analytics — Earnings & pipeline

The nutritionist-gated analytics page at **`/nutritionist/analytics`**
(`MehungryWeb.NutritionistLive.AnalyticsLive`). It answers the three questions a
solo practice actually acts on: *am I getting paid, is my calendar full, and
where is money leaking?* — read straight from the Stripe Connect payments ledger
(`professional_payments`), never from Stripe directly, **plus payments taken at
the practice** that the nutritionist records on each session (6-F, 2026-12-10).

Reachable from the nutritionist sidebar ("Analytics", `hero-chart-bar`). Gated by
`NutritionistAuthLive` like the rest of `/nutritionist/**` (pro subscription
required; a non-nutritionist is redirected to `/home`).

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

A time-range control (**This week · This month** (default) **· All time**) scopes
everything below it.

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

All aggregation is **SQL `GROUP BY`/`sum` in `Mehungry.Professionals`** — no payment
rows are loaded into the LiveView. Every figure except In flight reads one
combined set of rows, `earning_rows/1`, which is a `UNION ALL` of two sources:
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
| Revenue over time | `revenue_per_period/3` (`:day`/`:week`/`:month`) |
| Appointments/week | `appointments_per_week/2` |
| By service | `revenue_by_service/2` |
| By outcome | `revenue_by_outcome/2` |
| New vs returning | `revenue_new_vs_returning/2` |

A `date_range` is `:all` or a `{start_ndt, end_ndt}` `NaiveDateTime` tuple. It applies
to each row's date (capture, or when the practice payment was recorded).

Charts reuse the existing Vega-Lite pattern (`Hooks.VegaLite`, `width: :container`
so the three charts stay responsive), with basil (`#45C4AE`) marks to match the
nutritionist section.

## Caveats

- **Single currency.** Sums assume one currency (default `eur`); mixed-currency
  practices would need per-currency grouping before summing raw cents.
- **UTC period boundaries.** "This week"/"this month" are computed in UTC. Times
  are stored UTC end-to-end today; resolving boundaries in the nutritionist's
  profile `timezone` is a documented follow-up.
- **Needs payments live.** The revenue half has data only when
  `:consultation_payments_enabled` is on (see
  `docs/implementation/professionals/payments/nutritionist_payments_stripe_connect.md`);
  otherwise it renders the empty state.

# Consultation Payments — Go-Live Runbook

**Status: LIVE in production since 2026-12-12** (`CONSULTATION_PAYMENTS_ENABLED=true`). Built +
verified in test mode 2026-11-02; this doc was the ordered path from "built" to "charging real
clients." Companion to `nutritionist_payments_build_plan.md` (the build + obligations) and
`nutritionist_payments_stripe_connect.md`.

## Go-live record (2026-12-12)
- **Stripe platform review passed.** The create+delete probe ran the app's own
  `create_connect_account(nil, "GR")` on a prod machine → `{:ok, acct_…}` with the intended
  controller properties (Express dashboard, Stripe-liable losses, application pays fees), then the
  account was deleted. (The Stripe MCP cannot delete accounts — use `DELETE /v1/accounts/:id` with
  the app's key from `fly ssh console … eval`.)
- **Connect webhook endpoint** `we_1UiwR2…` was created through the Stripe MCP (it carries the MCP's
  `application`), but the dashboard shows it as "Events from: Connected accounts", which is what
  matters — kept.
- **Support email** `support@m3hungry.com` — a Zoho Mail (EU) mailbox; `m3hungry.com` got Zoho MX,
  SPF `include:zohomail.eu`, DKIM selector `zmail`, DMARC `p=none` (DNS at papaki.gr). Mailgun
  still sends app mail from `noreply.m3hungry.com`.
- **Flag flipped** with `fly secrets set CONSULTATION_PAYMENTS_ENABLED=true`; Terms §6 switched to
  the payment terms.
- **€1 live end-to-end test passed:** owner's own nutritionist account onboarded (`acct_1Ulkqh…`) →
  booked from another account (Greek Visa debit, 3DS frictionless) → hold → accept captured €1, 5c
  application fee, transfer to the connected account → client cancel ≥24h refunded €1, transfer
  reversed, fee refunded; ledger `authorized → paid → refunded`, all webhooks delivered.
- **Finding — Stripe's processing fee is the platform's.** On these destination charges Stripe
  billed its fee (€0.25 + 1.5%, €0.27 on €1) to the **platform** balance, not the nutritionist,
  despite `on_behalf_of`, and does not return it on a refund. With a bare 5% fee every
  cancellation and every booking under ~€15 lost money. → fee & refund policy below.

## Fee & refund policy (2026-12-12)
- **Fee = 5% + €0.50**, never more than the price (`:platform_fee_bps` 500 +
  `:platform_fee_fixed_cents` 50, `Professionals.platform_fee_cents/1`). VAT-inclusive as before.
- **The fee is never returned on a refund.**
  - Client cancels **≥24h** ahead → refund of `amount − fee` (partial refund, fee kept; Stripe
    reverses the nutritionist's transfer in proportion, which comes out exact because a
    destination charge transfers the full amount and takes our fee back separately — the
    nutritionist ends at €0). Ledger: `partially_refunded`, `refunded_amount_cents = amount − fee`.
  - Client cancels **4–24h** ahead → 50%, capped at `amount − fee`.
  - (Since D-12 these hours are the **standard** rule; a nutritionist may pick flexible 12h/2h
    or strict 48h/12h, and each booking keeps the hours it was made under — see
    `docs/features/professionals/appointments_booking.md` § "Cancellation rule per nutritionist".)
  - **Nutritionist cancels** → client refunded 100%, `refund_application_fee: false`: the
    nutritionist pays the fee. Their earnings show the booking as −fee; the "Cancel & refund"
    confirm names the amount (`nutritionist_cancellation_fee_cents/1`).
  - An uncaptured hold (not yet accepted / declined) is still released in full and costs nothing.
  - **A refund Stripe refuses no longer cancels the booking.** Before, the refund error was
    swallowed: the appointment became "cancelled", the client was told a refund was on its way (and
    on a nutritionist cancel, emailed "fully refunded"), but the money stayed taken. Now
    `cancel_appointment/1` and `cancel_appointment_by_professional/1` return
    `{:error, :refund_failed}`, leave the appointment and payment as they were, log the Stripe
    reason, and the web shows "…the appointment is still booked. Please try again" (API: `502
    refund_failed`).
- Per €50 booking the platform keeps ≈ €3.00 − €0.58 VAT − €1.00 Stripe ≈ **€1.42**, and ≈ €1.42
  on a cancelled one too, instead of −€1.00.
- Shown to the client at the booking step (the fee in money), in the cancel confirm ("€X of the €Y
  you paid"), and in Terms §6.

**What a nutritionist sees while the flag is off (2026-12-03):** `/nutritionist/payments` replaces
the "Get paid through M3Hungry" / "Connect payouts with Stripe" section with an "Online payment is
coming soon" notice (bookings are requests, nothing is charged through the platform, listed prices
still show on the public profile), the `connect_stripe` event is a no-op, and the dashboard hides
its "Net Earnings" tile. Before this, a nutritionist could finish Stripe's identity checks for
payouts that could not happen. Flipping the flag brings all three back with no other change.

**Go-live prep shipped (2026-12-04, branch `consultation-payments-go-live`):**
- **Two webhook secrets.** Stripe delivers events on connected accounts (`account.updated`,
  `account.application.deauthorized`) only to a separate **Connect** endpoint with its own signing
  secret. `StripeHandler.handle_webhook/2` now accepts an event signed by either
  `STRIPE_WEBHOOK_SECRET` (platform endpoint) or `STRIPE_CONNECT_WEBHOOK_SECRET` (Connect endpoint).
  Test mode never showed this: `stripe listen` signs everything with one secret.
- **Account country.** Express accounts can't change country during onboarding, and v1 creation sent
  none (so every account defaulted to the platform's GR). The nutritionist now picks the country
  their practice is registered in on `/nutritionist/payments` before connecting
  (`Mehungry.Professionals.PayoutCountries`: the 27 EU states, Greece first, **no UK** until
  cross-border `on_behalf_of` from a Greek platform is confirmed with Stripe), passed to
  `create_connect_account/2` for both v1 (`country`) and v2 (`identity.country`).
- **Production switch** is the env var `CONSULTATION_PAYMENTS_ENABLED` read in `config/runtime.exs`
  (only when set, so dev/test defaults stand): `fly secrets set CONSULTATION_PAYMENTS_ENABLED=true`
  turns it on, `=false` rolls back — no code change or build.
- **Terms §6** shows the Stripe Connect sentence and the cancellation & refunds subsection only while
  the flag is on; while off it says online payment is coming soon and nothing is charged through
  M3Hungry (`terms_payments_test.exs`).

**Live probe 2026-12-04 → account creation changed to controller properties.** With Connect set up,
production's v1 create (`type: express`) was refused with 400: *"You tried to create an Accounts v1
connected account using the legacy `type` field with your platform as the losses collector. Use
Accounts v2, remove `type`, and set `losses_collector` to `stripe`."* Stripe no longer lets a new
platform be liable for connected accounts' losses. Fix (stays on stable v1, no preview API):
`create_connect_account_v1` now sends **controller properties** — `controller[stripe_dashboard][type]=express`,
`controller[requirement_collection]=stripe`, `controller[losses][payments]=stripe`,
`controller[fees][payer]=application` — pinned to `Stripe-Version: 2026-11-18.endive` (the version that
added this Express + Stripe-liable combination to v1; config `:stripe_connect_accounts_api_version`, on
that request only). The dormant v2 path now sets `losses_collector: stripe` too. Money flow is
unchanged (destination charge + `on_behalf_of` + 5% application fee); Stripe now carries unrecoverable
negative balances on connected accounts. Managed Risk *protection* applies only to direct charges, so
disputes on our destination charges still hit the platform balance first, as before. The older
"enable Accounts v1 support" notes below are superseded by this.

The four tracks below are **independent and parallelisable**; only §4 (the flag flip) is gated on
all of them.

---

## 1. Accounts v1 → v2 migration plan

> **Status (2026-11-03): v2 code DONE, but behind a toggle defaulting to v1.** The account
> lifecycle (`Billing.StripeHandler.create_connect_account/1`, `create_account_link/3`,
> `get_connect_account/1`) now has **both** a v1 and a v2 implementation, selected by
> `config :mehungry, :stripe_accounts_api` (**default `:v1`**). **Launch on `:v1`** — the
> stable, live-verified path (requires "Accounts v1 support" enabled in the Stripe dashboard).
> Flip the toggle to `:v2` once Accounts v2 is GA; the v2 path runs on `/v2/core/*` (JSON body,
> `Stripe-Version` preview header pinned in `:stripe_accounts_api_version` = `2026-10-28.preview`).
> The webhook handles **both** v1 `account.updated` and v2 `capability_status_updated` regardless
> of the toggle. **Owner decision (2026-11-03): don't launch real money on the v2 preview API —
> launch on v1, keep v2 as the GA fast-follow.**
> **Decision (owner, 2026-11-03):** we **keep `on_behalf_of`** (nutritionist is
> merchant of record, bears Stripe fees, their name on receipts, full 5% stays
> net), so each account requests **both** `configuration.merchant`
> (`card_payments`) **and** `configuration.recipient`
> (`stripe_balance.stripe_transfers`). Money movement (Checkout/capture/cancel/
> refund) is unchanged. `create_login_link/1` stays on the v1 `login_links`
> endpoint (shared account id; works for v2 Express accounts). What's left before
> this track is "launch-ready" is **operational**: still verify in a fresh sandbox
> with *Accounts v1 support OFF* (so the test proves v2), and decide whether to
> stay on the pinned preview version for live money or wait for v2 GA (see the
> caveat below). The v1 `account.updated` webhook clause is kept alongside the v2
> one during transition.

### Why
Stripe now **defaults new Connect integrations to Accounts v2** (`POST /v2/core/accounts`) and
**rejects v1 account creation** in fresh sandboxes/accounts unless "Accounts v1 support" is enabled
in Dashboard → Developers → API policies. Our code is entirely **v1** (`@stripe_api =
https://api.stripe.com/v1`).

### Decision & sequencing
- **For launch:** enable **Accounts v1 support** on the prod account (one toggle) — our current
  code works unchanged, and the existing subscriptions account is older/likely grandfathered.
  This unblocks go-live **without** the migration.
- **Caveat on v2:** Accounts v2 is still delivered on **preview API versions** (e.g.
  `Stripe-Version: 2026-10-28.preview`). Shipping onto a preview version for money movement is a
  real risk. **Recommendation: launch on v1-support, migrate to v2 as a fast-follow** once v2
  leaves preview (or once we're comfortable pinning a preview version).
- Because **no live connected accounts exist yet** (pre-launch), the migration needs **no data
  backfill** — it's a pure code swap. Doing it before the first real nutritionist onboards avoids
  ever having to migrate account records.

### What actually changed (v1 → v2) — scoped to our `Billing.StripeHandler` (DONE)
| Area | v1 (before) | v2 (now, shipped) |
|---|---|---|
| Base/path | `POST /v1/accounts` (form-encoded) | `POST /v2/core/accounts` — **JSON body** + `Stripe-Version: 2026-10-28.preview` header (`post_v2/2` helper) |
| Account shape | flat `business_profile[...]`, `capabilities[...]` | nested `configuration.merchant.capabilities.card_payments` **and** `configuration.recipient.capabilities.stripe_balance.stripe_transfers` + `identity.country` + `dashboard: express` + `defaults.responsibilities.{fees,losses}_collector: application` |
| Onboarding link | `POST /v1/account_links` (`type: account_onboarding`) | `POST /v2/core/account_links` with `use_case.account_onboarding.{refresh_url,return_url,collection_options.fields: eventually_due}` |
| Status read (`get_connect_account/1`) | `account["charges_enabled"] / details_submitted / payouts_enabled` | `GET /v2/core/accounts/:id?include=configuration.merchant&…recipient&…requirements`; `charges_enabled` ⇔ **both** `merchant…card_payments.status` **and** `recipient…stripe_transfers.status` = `active` |
| Login link | `POST /v1/accounts/:id/login_links` | **unchanged** — v1 `login_links` works for v2 Express accounts (shared `acct_…` id) |
| account webhook | `account.updated` → `account["charges_enabled"]` | thin `v2.core.account[...].capability_status_updated` (merchant/recipient) + `[requirements].updated` → `related_object.id` → re-fetch + recompute via `Professionals.sync_stripe_account_status/1`. v1 clause kept during transition. |
| `account.application.deauthorized` | `event["account"]` | left as-is — platform-created Express/recipient accounts don't user-deauthorize; no v2 equivalent needed |
| **Charging flow** (Checkout session, PI capture/cancel, refunds, `transfer_data[destination]` + `on_behalf_of` + `application_fee_amount`) | — | **unchanged** — references the connected account id, not Accounts-version-specific. `on_behalf_of` is **kept** (nutritionist = MoR), which is why both merchant + recipient configs are requested |

**Key insight (held):** the migration stayed contained to the **account lifecycle**
(`create_connect_account/1`, `create_account_link/3`, `get_connect_account/1`, the account webhook
clause + the new `Professionals.sync_stripe_account_status/1`). The money-movement half is untouched.

### Steps — all code steps ✅ done (2026-11-03)
1. ✅ v2 HTTP layer: `post_v2/2` (JSON) + `get_v2/1` + `Stripe-Version` header; `:stripe_accounts_api_version` config. Subscriptions stay on the v1 form-encoded path.
2. ✅ `create_connect_account/1` → `POST /v2/core/accounts` with merchant (`card_payments`) + recipient (`stripe_transfers`) configs, `identity.country` (`:connect_account_country`, default `GR`), express dashboard, application fees/losses. Optional `:connect_account_mcc` nested under merchant.
3. ✅ `get_connect_account/1` reads the two v2 capability statuses; stored `stripe_charges_enabled` keeps "can be charged onto now" semantics (needs both active).
4. ✅ Onboarding link → `POST /v2/core/account_links`. Login link kept on v1 (works for v2 Express).
5. ✅ v2 `capability_status_updated` webhook clause → `Professionals.sync_stripe_account_status/1` (re-fetch, not inline); v1 `account.updated` kept during transition.
6. ✅ MCC/classification: industry chosen at onboarding; `business_profile` product/url **not** sent on v2 create (field shape differs) — config retained as reference.
7. ⏳ **Operational, not done:** verify in a **fresh sandbox with Accounts v1 support OFF** (so the test proves v2), re-running the full test-mode flow (onboard → book → authorize → capture → refund).
8. ✅ `stripe_handler_test.exs` covers v2 `capability_status_updated` dispatch (stubbed `get_connect_account`); `StripePaymentClientStub` gained `get_connect_account/1`.

### Caveat before live money
The pinned `2026-10-28.preview` version is a **preview** API. Moving real money on a preview version
is the one remaining judgement call: either accept the pin (it's isolated to the account-lifecycle
calls — money movement is on stable endpoints) or wait for Accounts v2 GA and bump the version string.
The §1 alternative — launch on **Accounts v1 support** and keep this v2 code dark — is also still open,
since the v1 `account.updated` clause remains.

---

## 2. Webhook endpoint + Connect dashboard setup (prod)

### Stripe dashboard (prod account, **live mode**)
1. **Enable Connect** (if not already) and complete the **platform profile** — business details,
   **branding** (name/logo/colour shown in Express onboarding + on client receipts), and **support**
   details.
2. Confirm **`debit_negative_balances`** is on for created connected accounts (dispute/refund
   recovery — build plan §4.2).
3. **Enable "Accounts v1 support"** (Developers → API policies) unless/until the §1 v2 migration ships.
4. Set the **MCC/industry** expectation for connected accounts to **Health & Wellness Coaching**
   (our `create_connect_account` already stamps `business_profile`); instruct nutritionists to pick
   that industry at onboarding.

### Webhook endpoints (Developers → Webhooks) — **two** endpoints, same URL
Stripe sends events on the platform account and events on connected accounts to different
endpoints, each with its own signing secret. Both point at
`https://www.m3hungry.com/webhooks/stripe`; the handler accepts either secret.

1. **Platform endpoint** ("Events on your account") — likely already exists for subscriptions; add
   the consultation events to it:
   - `checkout.session.completed`, `checkout.session.expired`
   - `payment_intent.canceled`, `payment_intent.payment_failed`
   - `charge.refunded`, `charge.dispute.created`
   - *(keep the subscription events: `customer.subscription.updated/deleted`)*
   - Secret → Fly secret **`STRIPE_WEBHOOK_SECRET`** (unchanged if the endpoint already existed).
2. **Connect endpoint** ("Events on connected accounts"):
   - `account.updated` (v1; on v2 the `v2.core.account[...]` events — see §1)
   - `account.application.deauthorized`
   - Secret → Fly secret **`STRIPE_CONNECT_WEBHOOK_SECRET`**.

### Secrets (Fly) — reuse the subscriptions account
- `STRIPE_SECRET_KEY`, `STRIPE_WEBHOOK_SECRET` already set for subscriptions — the **same platform
  account** handles Connect, so no new keys. Any new price IDs (none for consultations) via
  `fly secrets set` + redeploy.
- Config (compiled, not secrets): `:platform_fee_bps` 500, `:platform_fee_vat_bps` 2400,
  `:consultation_free_cancel_hours` 24, `:consultation_partial_refund_hours` 4 (the standard
  cancellation rule and the rule of bookings with no stored hours; D-12),
  `:connect_product_description` / `:connect_business_url` (set), `:connect_account_mcc` (unset —
  rely on industry auto-assignment).

### Verify (live mode, carefully)
Do one **real** low-value live booking end-to-end after the flag flip (§4) with a real card you
control, then refund it — confirming the live webhook signs + delivers to prod.

---

## 3. Refund/cancellation policy (publish) + privacy

### 3a. Consumer refund & cancellation policy — **draft copy** (owner to approve)

> **Consultation bookings — cancellation & refunds**
>
> When you book a paid consultation on M3Hungry, your card is **authorised (held), not charged**,
> at the time of booking. The nutritionist must **accept** the request before any money is taken —
> if they decline, or don't respond in time, the hold is released and **you are not charged**.
>
> Once a booking is **accepted and paid**, you can cancel from **My appointments**. Each
> nutritionist chooses one of three cancellation rules (D-12), shown to you before you pay and kept
> with that booking:
> - **Flexible:** 12h or more before → everything except the platform fee; 2–12h → 50%; under 2h
>   or a no-show → nothing.
> - **Standard** (default): 24h / 4h, same tiers.
> - **Strict:** 48h / 12h, same tiers.
>
> If the **nutritionist cancels** an accepted appointment, you receive a **full refund** regardless
> of timing — you're never charged for an appointment the nutritionist calls off.
>
> Refunds are issued to your original payment method and typically appear within 5–10 business days
> (Stripe's processing time). M3Hungry charges the nutritionist a small platform fee; all payments
> are processed securely by Stripe — we never see or store your card number.

**Where it's surfaced — WIRED 2026-11-03** (owner to review final wording; copy lives in the app now):
1. ✅ **Terms** (`terms_html/index.html.heex`, §6 Nutritionist marketplace) — a "Consultation
   bookings — cancellation & refunds" subsection carrying the copy above.
2. ✅ **At the paid-booking step** — a one-line summary + Terms link in the booking modal
   (`PublicNutritionistLive.Show`, Step-3 confirm form), shown only when payments are live
   (`:consultation_payments_enabled`) **and** a priced service is selected. The thresholds are
   the nutritionist's own rule (`Professionals.cancellation_policy_for_profile/1`, D-12) so this
   surface can never drift from the refund logic. Test:
   `public_nutritionist_live_test.exs` "cancellation-policy notice shows at the paid-booking confirm step".
3. ⏭️ Standalone `/refund-policy` page — **skipped** (the Terms subsection + in-flow notice cover it;
   add later if a footer link is wanted).

Since D-12 the Terms page prints the three rules' hours from
`Mehungry.Professionals.CancellationPolicy` (passed by `TermsController`), so no hours are typed in
the copy. Only the fee figures (5% + €0.50) are typed and must stay in sync with
`:platform_fee_bps` / `:platform_fee_fixed_cents`.

### 3b. Privacy policy — Stripe is **already** a listed sub-processor (§5)
`privacy_policy_live.ex` already lists Stripe under "Who we share data with" and under
international transfers (§6). For consultation payments we only need to **extend the Stripe line**
to cover: (a) connected-account onboarding data for nutritionists (identity/bank — collected by
Stripe, not us), and (b) client payment data for bookings. (This edit is made alongside this doc.)
No new sub-processor; card data still never touches our servers (PCI SAQ A).

### 3c. VAT invoicing (accountant — deferred to first income)
The 5% commission is **VAT-inclusive** (decided). Still to finalise with the accountant: the
**invoicing mechanism** for the commission (manual/myDATA vs Stripe Tax/Invoicing), cadence, and
EU cross-border reverse charge. The ledger already records `fee_vat_cents` per row.

> **Owner decision (2026-11-03):** this is **deferred to first income**. Platform commission income
> is currently **€0**, so no commission invoice is yet due; the obligation only bites when the first
> paid booking settles. The invoicing mechanism **must be agreed with the accountant before the first
> paid booking**, not before flipping the flag technically. A ready-to-send brief for the accountant
> is in `accountant_commission_invoicing_note.md`.

---

## 4. Go-live: flip the flag

**Hard prerequisites before the flag goes true** (§3c is the one that's been deferred — see below):

- **§2 done** — prod Connect enabled + webhook endpoint registered (live mode). Without the prod
  webhook endpoint the charge flow silently breaks: holds never capture, capability status never
  syncs. This is **owner dashboard work** and cannot be skipped.
- **§1 — launch on v1** (`:stripe_accounts_api = :v1`, the default). This is the live-verified path;
  just enable **"Accounts v1 support"** in the Stripe dashboard. The v2 path stays dark until
  Accounts v2 is GA, at which point flip the toggle to `:v2` and re-run the sandbox verify. (No need
  to accept preview-API risk for live money.)
- **§3a/§3b published** — ✅ done.
- **§3c — deferred to first income** (owner decision 2026-11-03): the flag may flip before the
  commission-invoicing mechanism is set, because income is €0 and no invoice is yet due — but the
  mechanism **must be agreed with the accountant before the first paid booking settles**.

Then:

1. Final **test-mode** pass green (onboard → book → authorize → capture → decline → refund tiers).
2. `fly secrets set CONSULTATION_PAYMENTS_ENABLED=true` (restarts the machines; no build).
3. **Prod smoke test** (§2 "Verify") — one real low-value live booking + refund with your own card.
4. Announce to nutritionists: connect payouts on `/nutritionist/payments`, pick **Health &
   Wellness Coaching** at Stripe onboarding, set their service prices.
5. **Watch for the first paid booking** → that's the trigger to have the accountant's invoicing
   mechanism live (§3c).

### Rollback
`fly secrets set CONSULTATION_PAYMENTS_ENABLED=false` — booking instantly reverts to
request-only (no charge), prices become display-only. In-flight authorized holds expire on Stripe
(~7 days) or are released by `AppointmentHoldExpiryWorker`. No data migration needed either way.

---

## Checklist

- [x] **§1** v2 code shipped behind `:stripe_accounts_api` toggle (default `:v1`). **Launch on v1** — enable "Accounts v1 support" in the Stripe dashboard. v2 is the GA fast-follow (flip toggle + sandbox-verify then).
- [x] **§2** Enable Connect + platform profile/branding/support; confirm `debit_negative_balances` — **done 2026-12-04**: live dashboard shows "Connect setup complete" (integration choices: prebuilt full-page Checkout); branding ink `#17140f` / paprika `#e8622c` + icon/logo; public name M3Hungry; `debit_negative_balances` on; Google Pay + Revolut Pay on (PayPal not available yet). Live create probe failed on the legacy `type` field → fixed with controller properties (see top, deployed v163). Re-probe then hit "You must complete your platform profile" → profile submitted; **Stripe shows "Your application is in review" (2026-12-04)** — no live connected accounts until approved. After approval, re-run the create+delete probe (`fly ssh console -C "bin/mehungry_umbrella eval …create_connect_account(nil, \"GR\")…"`), then the €1 live booking test. Support email still empty.
- [x] **§2** Platform webhook endpoint + consultation events on `https://www.m3hungry.com/webhooks/stripe`; `STRIPE_WEBHOOK_SECRET` — **fixed 2026-12-04**: the live endpoint `we_1TbpZa…` pointed at `https://m3hungry.com/stripe` (apex 301 + wrong path → every delivery failed, so no subscription could ever activate). URL corrected, secret unchanged.
- [~] **§2** Connect webhook endpoint (same URL, `account.updated` + `account.application.deauthorized`); `STRIPE_CONNECT_WEBHOOK_SECRET` — `we_1UiwEk…` created 2026-12-04 via the Stripe MCP, but it carries `application: ca_VYRx…` (the MCP's app). **Recreate it in the dashboard** ("Events on Connected accounts") to be sure it listens to *our* connected accounts, delete the MCP one, and set its secret on Fly.

### Stripe catalog cleanup (2026-12-04, live)
- "Mehungry Pro Yearly" default price was `price_1UGxV2…` — €290 / £249 **billed monthly**. Replaced by `price_1UiwEZJLUlPgZOH4jb7qzvfh` (€290 / £249, **yearly**), made the product default, old one archived. **`STRIPE_NUTRITIONIST_YEARLY_PRICE_ID` must point at the new id** (until set, yearly Pro checkout hits an archived price).
- Archived the legacy €59/mo and €599/yr Pro prices, and the unused "over 15 users" products (€99 monthly, €999 "yearly" that billed monthly).
- **Live subscription smoke test PASSED (2026-12-04, v161):** Pro yearly trial checkout (Revolut card) → `checkout.session.completed` + `customer.subscription.created` delivered (0 pending), app showed Pro; cancelled via API → `customer.subscription.deleted` delivered (0 pending). First end-to-end live subscription ever. Greek-issued cards (2 tried) were rejected at 3DS by the issuer — see `docs/features/subscriptions_billing.md`. Live checkout has **Google Pay, Revolut Pay and PayPal off** — turn them on (wallets avoid the issuer challenge).
- Prod still missing in the dashboard: Connect branding (logo/colour, display name is the owner's personal name not M3Hungry), support email.
- [x] Second webhook secret, per-account country (EU only), env-var switch, Terms §6 gated on the flag (2026-12-04)
- [x] **§3a** Refund copy wired into Terms + booking step (2026-11-03) — ⏳ owner reviews final wording
- [x] **§3b** Stripe sub-processor line in the privacy policy covers Connect onboarding + client card payments (verified 2026-12-04)
- [~] **§3c** Commission-invoicing mechanism — **deferred to first income** (income €0 now); brief drafted (`accountant_commission_invoicing_note.md`); agree with accountant **before the first paid booking**
- [x] **§4** `fly secrets set CONSULTATION_PAYMENTS_ENABLED=true` + €1 live smoke test (2026-12-12, see "Go-live record")

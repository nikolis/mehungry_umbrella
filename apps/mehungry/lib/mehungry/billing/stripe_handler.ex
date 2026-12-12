defmodule Mehungry.Billing.StripeHandler do
  @moduledoc """
  Thin wrapper around Stripe's REST API using HTTPoison.
  Handles checkout session creation, billing portal, and webhook event processing.

  Required env vars:
    STRIPE_SECRET_KEY       — sk_live_... or sk_test_...
    STRIPE_WEBHOOK_SECRET   — whsec_...
    STRIPE_PRO_PRICE_ID     — price_... (monthly Pro plan created in Stripe dashboard)
    STRIPE_PRO_YEARLY_PRICE_ID — price_... (yearly Pro plan)

  Optional:
    STRIPE_API_VERSION      — pins the v1 calls to one Stripe API version
                              (e.g. the account default shown in the dashboard)
  """

  require Logger
  alias Mehungry.Subscriptions

  @stripe_api "https://api.stripe.com/v1"

  # ── Checkout ──────────────────────────────────────────────────────────────────

  @doc """
  Creates a Stripe Checkout Session for a subscription.

  `tier` is the target subscription tier ("m3hungry_plus" or "pro") and is stored
  in the session metadata so the `checkout.session.completed` webhook can activate
  the correct tier. Defaults to "m3hungry_plus" (consumer premium).

  Options:
    * `:trial_days` — when > 0, the subscription starts with that many free days
      (`subscription_data[trial_period_days]`). The card is still collected up
      front (Checkout's default `payment_method_collection: always`), and Stripe
      charges it automatically when the trial ends. Callers decide eligibility
      (`Subscriptions.nutritionist_trial_days/1`).
    * `:currency` — the currency to charge in (`"eur"`, `"gbp"`). Sent as the
      session's `currency`, which makes Checkout use that currency option of the
      price instead of guessing one from the customer's location, so the charge
      always matches the price the page showed. Callers pass the visitor's
      currency (`Subscriptions.Pricing`); omitted, Stripe decides.

  Returns {:ok, checkout_url} or {:error, reason}.
  """
  def create_checkout_session(
        user_id,
        user_email,
        price_id,
        success_url,
        cancel_url,
        tier \\ "m3hungry_plus",
        opts \\ []
      ) do
    params = checkout_params(user_id, user_email, price_id, success_url, cancel_url, tier, opts)

    case post("/checkout/sessions", params) do
      {:ok, %{"url" => url}} -> {:ok, url}
      {:ok, body} -> {:error, "unexpected response: #{inspect(body)}"}
      {:error, reason} -> {:error, reason}
    end
  end

  @doc false
  # The form params for a subscription Checkout Session (public for tests).
  def checkout_params(user_id, user_email, price_id, success_url, cancel_url, tier, opts \\ []) do
    base = %{
      "mode" => "subscription",
      "customer_email" => user_email,
      # A full billing address gives the card issuer more data for its 3-D
      # Secure risk check, so more cards pass without a challenge (Greek issuers
      # rejected €0 trial card-saves outright — see subscriptions_billing.md).
      "billing_address_collection" => "required",
      "line_items[0][price]" => price_id,
      "line_items[0][quantity]" => "1",
      "success_url" => success_url,
      "cancel_url" => cancel_url,
      "metadata[user_id]" => to_string(user_id),
      "metadata[tier]" => tier,
      "subscription_data[metadata][user_id]" => to_string(user_id),
      "subscription_data[metadata][tier]" => tier
    }

    base =
      case Keyword.get(opts, :currency) do
        currency when is_binary(currency) and currency != "" ->
          Map.put(base, "currency", String.downcase(currency))

        _ ->
          base
      end

    case Keyword.get(opts, :trial_days, 0) do
      days when is_integer(days) and days > 0 ->
        Map.put(base, "subscription_data[trial_period_days]", Integer.to_string(days))

      _ ->
        base
    end
  end

  # ── Multi-currency prices ─────────────────────────────────────────────────────

  @price_config_keys %{
    {"m3hungry_plus", "monthly"} => :stripe_pro_price_id,
    {"m3hungry_plus", "yearly"} => :stripe_pro_yearly_price_id,
    {"pro", "monthly"} => :stripe_nutritionist_price_id,
    {"pro", "yearly"} => :stripe_nutritionist_yearly_price_id
  }

  @doc "The configured Stripe price id for a tier + interval (\"\" when unset)."
  def price_id(tier, interval) do
    case @price_config_keys[{tier, interval}] do
      nil -> ""
      key -> config(key)
    end
  end

  @doc """
  Make sure every non-euro amount in `Subscriptions.Pricing` exists as a
  currency option on its Stripe price (same price id, extra currency). Safe to
  re-run: an option that already has the right amount is left alone.

  Run once per Stripe account (test, then live) before enabling the currency
  with `SUBSCRIPTION_CURRENCIES`:

      bin/mehungry_umbrella eval 'Application.ensure_all_started(:hackney); IO.inspect(Mehungry.Billing.StripeHandler.ensure_currency_options())'

  Returns one `{tier, interval, currency, result}` per amount, where `result` is
  `:unchanged`, `:updated`, or `{:error, reason}`.
  """
  def ensure_currency_options do
    for {tier, interval, currency, cents} <- Subscriptions.Pricing.currency_options() do
      {tier, interval, currency,
       ensure_currency_option(price_id(tier, interval), currency, cents)}
    end
  end

  defp ensure_currency_option("", _currency, _cents), do: {:error, :price_not_configured}

  defp ensure_currency_option(price_id, currency, cents) do
    case get("/prices/#{price_id}?expand[]=currency_options") do
      {:ok, %{"currency_options" => %{^currency => %{"unit_amount" => ^cents}}}} ->
        :unchanged

      {:ok, %{"id" => _}} ->
        case post("/prices/#{price_id}", %{
               "currency_options[#{currency}][unit_amount]" => Integer.to_string(cents)
             }) do
          {:ok, %{"id" => _}} -> :updated
          {:ok, body} -> {:error, "unexpected response: #{inspect(body)}"}
          {:error, reason} -> {:error, reason}
        end

      {:error, reason} ->
        {:error, reason}
    end
  end

  @doc """
  Creates a Stripe Billing Portal session so subscribers can manage/cancel.
  Returns {:ok, portal_url} or {:error, reason}.
  """
  def create_billing_portal_session(stripe_customer_id, return_url) do
    params = %{
      "customer" => stripe_customer_id,
      "return_url" => return_url
    }

    case post("/billing_portal/sessions", params) do
      {:ok, %{"url" => url}} -> {:ok, url}
      {:ok, body} -> {:error, "unexpected response: #{inspect(body)}"}
      {:error, reason} -> {:error, reason}
    end
  end

  # ── Connect (nutritionist payouts — minimal onboarding slice) ─────────────────

  @doc """
  Create a connected account for a nutritionist (Express) so they can receive
  payouts. Returns `{:ok, account_id}` or `{:error, reason}`.

  Dispatches to the **v1** or **v2** Accounts API per `:stripe_accounts_api`
  (default `:v1`). v1 is the live-verified path and the one to launch on; v2
  (Accounts v2) runs on a **preview** API version and is the fast-follow — flip
  the toggle to `:v2` once Accounts v2 is GA.
  """
  def create_connect_account(email, country \\ nil) do
    country = connect_account_country(country)

    case accounts_api() do
      :v2 -> create_connect_account_v2(email, country)
      _ -> create_connect_account_v1(email, country)
    end
  end

  # v1 (stable): an Express-dashboard account requesting the `transfers` +
  # `card_payments` capabilities, described with **controller properties** rather
  # than the legacy `type: express`. Stripe no longer lets a new platform create
  # `type`-based accounts with the platform liable for losses (live 400,
  # 2026-12-04: "…using the legacy `type` field with your platform as the losses
  # collector"), so Stripe carries unrecoverable negative balances
  # (`controller[losses][payments]=stripe`) while the platform still pays Stripe's
  # processing fees (`controller[fees][payer]=application`) — destination charges
  # bill those to the platform anyway. Express dashboard + Stripe-collected KYC are
  # unchanged. This combination needs API version `2026-11-18.endive` or later, so
  # the request pins `:stripe_connect_accounts_api_version` (only this call).
  # Classification is left to the nutritionist's onboarding industry pick;
  # product_description/url/MCC reinforce it when set.
  defp create_connect_account_v1(email, country) do
    params = connect_account_v1_params(email, country)

    case post("/accounts", params, api_version: config(:stripe_connect_accounts_api_version)) do
      {:ok, %{"id" => account_id}} -> {:ok, account_id}
      {:ok, body} -> {:error, "unexpected response: #{inspect(body)}"}
      {:error, reason} -> {:error, reason}
    end
  end

  @doc false
  # The form params for a v1 connected account (public for tests).
  def connect_account_v1_params(email, country) do
    %{
      "controller[stripe_dashboard][type]" => "express",
      "controller[requirement_collection]" => "stripe",
      "controller[losses][payments]" => "stripe",
      "controller[fees][payer]" => "application",
      "country" => country,
      "email" => email,
      "capabilities[transfers][requested]" => "true",
      "capabilities[card_payments][requested]" => "true"
    }
    |> maybe_put("business_profile[product_description]", opt(:connect_product_description))
    |> maybe_put("business_profile[url]", opt(:connect_business_url))
    |> maybe_put("business_profile[mcc]", opt(:connect_account_mcc))
  end

  # v2 (Accounts v2, preview API). We keep the destination-charge + `on_behalf_of`
  # flow where the nutritionist is the merchant of record, so the account gets
  # **both** configurations: `merchant` (requests `card_payments` — MoR for the
  # charge) and `recipient` (requests `stripe_balance.stripe_transfers` — receives
  # the destination transfer). The platform pays Stripe's fees
  # (`fees_collector = application`); Stripe carries unrecoverable negative
  # balances (`losses_collector = stripe`) — Stripe refuses platform-liable new
  # accounts (see the v1 note above). MCC is
  # left to the onboarding industry pick unless `:connect_account_mcc` is set.
  defp create_connect_account_v2(email, country) do
    body =
      %{
        "contact_email" => email,
        "dashboard" => "express",
        "defaults" => %{
          "responsibilities" => %{
            "fees_collector" => "application",
            "losses_collector" => "stripe"
          }
        },
        "identity" => %{"country" => country},
        "configuration" => %{
          "merchant" => merchant_configuration(),
          "recipient" => %{
            "capabilities" => %{
              "stripe_balance" => %{"stripe_transfers" => %{"requested" => true}}
            }
          }
        },
        "include" => [
          "configuration.merchant",
          "configuration.recipient",
          "identity",
          "requirements"
        ]
      }

    case post_v2("/core/accounts", body) do
      {:ok, %{"id" => account_id}} -> {:ok, account_id}
      {:ok, body} -> {:error, "unexpected response: #{inspect(body)}"}
      {:error, reason} -> {:error, reason}
    end
  end

  # Merchant config requests card_payments; an optional numeric MCC is nested
  # under it when `:connect_account_mcc` is set.
  defp merchant_configuration do
    base = %{"capabilities" => %{"card_payments" => %{"requested" => true}}}

    case opt(:connect_account_mcc) do
      nil -> base
      mcc -> Map.put(base, "mcc", mcc)
    end
  end

  # The account's country is fixed by Stripe once the account exists, and an
  # Express account cannot change it during onboarding — so it is always sent,
  # never left to default to the platform's own country. The nutritionist's pick
  # wins when it is one of the countries we take payments in; otherwise the
  # configured default (GR).
  defp connect_account_country(country) do
    code = country |> to_string() |> String.trim() |> String.upcase()

    if code in Mehungry.Professionals.PayoutCountries.codes() do
      code
    else
      case Application.get_env(:mehungry, :connect_account_country) do
        c when is_binary(c) and c != "" -> c
        _ -> "GR"
      end
    end
  end

  # Optional config value — nil when unset or blank so maybe_put omits the param.
  defp opt(key) do
    case Application.get_env(:mehungry, key) do
      v when is_binary(v) and v != "" -> v
      _ -> nil
    end
  end

  @doc """
  Create an onboarding Account Link the nutritionist visits to complete KYC.
  `refresh_url` is used if the link expires; `return_url` when they finish.
  Dispatches v1/v2 per `:stripe_accounts_api`. Returns `{:ok, onboarding_url}`.
  """
  def create_account_link(account_id, refresh_url, return_url) do
    case accounts_api() do
      :v2 -> create_account_link_v2(account_id, refresh_url, return_url)
      _ -> create_account_link_v1(account_id, refresh_url, return_url)
    end
  end

  defp create_account_link_v1(account_id, refresh_url, return_url) do
    params = %{
      "account" => account_id,
      "refresh_url" => refresh_url,
      "return_url" => return_url,
      "type" => "account_onboarding"
    }

    case post("/account_links", params) do
      {:ok, %{"url" => url}} -> {:ok, url}
      {:ok, body} -> {:error, "unexpected response: #{inspect(body)}"}
      {:error, reason} -> {:error, reason}
    end
  end

  defp create_account_link_v2(account_id, refresh_url, return_url) do
    body = %{
      "account" => account_id,
      "use_case" => %{
        "type" => "account_onboarding",
        "account_onboarding" => %{
          "refresh_url" => refresh_url,
          "return_url" => return_url,
          # Collect eventually_due up front so the nutritionist isn't bounced
          # back through onboarding for incremental requirements later.
          "collection_options" => %{"fields" => "eventually_due"}
        }
      }
    }

    case post_v2("/core/account_links", body) do
      {:ok, %{"url" => url}} -> {:ok, url}
      {:ok, body} -> {:error, "unexpected response: #{inspect(body)}"}
      {:error, reason} -> {:error, reason}
    end
  end

  @doc """
  Fetch a connected account's onboarding/charge status. Dispatches v1/v2 per
  `:stripe_accounts_api`. Returns
  `{:ok, %{charges_enabled: bool, details_submitted: bool, payouts_enabled: bool}}`.

  `charges_enabled` keeps its stored meaning — "can be charged onto right now".
  """
  def get_connect_account(account_id) do
    case accounts_api() do
      :v2 -> get_connect_account_v2(account_id)
      _ -> get_connect_account_v1(account_id)
    end
  end

  defp get_connect_account_v1(account_id) do
    case get("/accounts/#{account_id}") do
      {:ok, account} ->
        {:ok,
         %{
           charges_enabled: account["charges_enabled"] == true,
           details_submitted: account["details_submitted"] == true,
           payouts_enabled: account["payouts_enabled"] == true
         }}

      error ->
        error
    end
  end

  # v2: `charges_enabled` needs **both** the merchant `card_payments` and the
  # recipient `stripe_transfers` capabilities `active` (destination + on_behalf_of
  # flow); `payouts_enabled` reflects transfers; `details_submitted` is best-effort
  # (true once there are no currently-due requirement entries).
  defp get_connect_account_v2(account_id) do
    query = "?include=configuration.merchant&include=configuration.recipient&include=requirements"

    case get_v2("/core/accounts/#{account_id}#{query}") do
      {:ok, account} ->
        card_payments? = capability_active?(account, ["merchant", "card_payments"])

        transfers? =
          capability_active?(account, ["recipient", "stripe_balance", "stripe_transfers"])

        {:ok,
         %{
           charges_enabled: card_payments? and transfers?,
           payouts_enabled: transfers?,
           details_submitted: no_currently_due_requirements?(account)
         }}

      error ->
        error
    end
  end

  # Walk configuration.<config>.capabilities.<...>.status and test for "active".
  defp capability_active?(account, path) do
    get_in(account, ["configuration" | capability_status_path(path)]) == "active"
  end

  defp capability_status_path([config | rest]), do: [config, "capabilities"] ++ rest ++ ["status"]

  # No requirement entry is currently due → the account has submitted everything
  # Stripe is asking for right now.
  defp no_currently_due_requirements?(account) do
    entries = get_in(account, ["requirements", "entries"]) || []

    not Enum.any?(entries, fn entry ->
      get_in(entry, ["minimum_deadline", "status"]) == "currently_due"
    end)
  end

  # ── Connect (consultation charging — destination charge + manual capture) ─────

  @doc """
  Open a manual-capture Checkout Session for a paid consultation booking.

  The client's card is **authorized** now (`capture_method: manual`); funds are
  captured in `capture_payment_intent/1` when the nutritionist accepts, or
  released via `cancel_payment_intent/1` on decline/expiry. The charge is a
  **destination charge** (`transfer_data[destination]` + `on_behalf_of` = the
  connected account, so the nutritionist is the merchant of record) with our
  platform fee (5% + €0.50) as `application_fee_amount`. Stripe's processing fee
  is billed to the **platform** on destination charges, whatever `on_behalf_of`
  says (seen live 2026-12-12: €0.27 on a €1 charge) — the fixed part of our fee
  covers it.

  `opts`: `:appointment_id`, `:destination_account`, `:currency`, `:amount_cents`,
  `:application_fee_cents`, `:success_url`, `:cancel_url`, and optional
  `:customer_email`, `:product_name`. Returns `{:ok, %{url, session_id}}`.
  """
  def create_consultation_checkout(opts) do
    appointment_id = Keyword.fetch!(opts, :appointment_id)
    account = Keyword.fetch!(opts, :destination_account)

    params = %{
      "mode" => "payment",
      "customer_email" => Keyword.get(opts, :customer_email),
      "line_items[0][price_data][currency]" => Keyword.fetch!(opts, :currency),
      "line_items[0][price_data][unit_amount]" => to_string(Keyword.fetch!(opts, :amount_cents)),
      "line_items[0][price_data][product_data][name]" =>
        Keyword.get(opts, :product_name, "Consultation"),
      "line_items[0][quantity]" => "1",
      "payment_intent_data[capture_method]" => "manual",
      "payment_intent_data[application_fee_amount]" =>
        to_string(Keyword.fetch!(opts, :application_fee_cents)),
      "payment_intent_data[transfer_data][destination]" => account,
      "payment_intent_data[on_behalf_of]" => account,
      "payment_intent_data[metadata][appointment_id]" => to_string(appointment_id),
      "metadata[appointment_id]" => to_string(appointment_id),
      "success_url" => Keyword.fetch!(opts, :success_url),
      "cancel_url" => Keyword.fetch!(opts, :cancel_url)
    }

    case post("/checkout/sessions", params, idempotency_key: "appt-#{appointment_id}-session") do
      {:ok, %{"id" => id, "url" => url}} -> {:ok, %{url: url, session_id: id}}
      {:ok, body} -> {:error, "unexpected response: #{inspect(body)}"}
      {:error, reason} -> {:error, reason}
    end
  end

  @doc """
  Capture a previously-authorized consultation PaymentIntent (on accept). Returns
  `{:ok, %{charge_id: id}}` or `{:error, reason}`.
  """
  def capture_payment_intent(payment_intent_id) do
    case post("/payment_intents/#{payment_intent_id}/capture", %{},
           idempotency_key: "#{payment_intent_id}-capture"
         ) do
      {:ok, %{"id" => _} = pi} -> {:ok, %{charge_id: latest_charge_id(pi)}}
      {:error, reason} -> {:error, reason}
    end
  end

  @doc "Cancel (void) an uncaptured consultation PaymentIntent — releases the hold."
  def cancel_payment_intent(payment_intent_id) do
    case post("/payment_intents/#{payment_intent_id}/cancel", %{}) do
      {:ok, %{"id" => _}} -> :ok
      {:error, reason} -> {:error, reason}
    end
  end

  @doc """
  Refund a captured consultation. A **full** refund (the default) reverses our
  application fee and the transfer so the client's money is returned end-to-end.
  A **partial** refund (`amount_cents:`) returns only that amount and reverses
  the transfer proportionally; by default it does **not** refund our platform fee
  (we keep our commission on the retained portion — pass `refund_application_fee:
  true` to override). Returns `{:ok, %{refund_id: id}}`.
  """
  def refund_payment(payment_intent_id, opts \\ []) do
    amount_cents = opts[:amount_cents]
    partial? = is_integer(amount_cents)

    params =
      %{
        "payment_intent" => payment_intent_id,
        "reverse_transfer" => "true",
        "refund_application_fee" =>
          to_string(Keyword.get(opts, :refund_application_fee, not partial?))
      }
      |> maybe_put("amount", partial? && to_string(amount_cents))

    case post("/refunds", params,
           idempotency_key: refund_idempotency_key(payment_intent_id, opts)
         ) do
      {:ok, %{"id" => id}} -> {:ok, %{refund_id: id}}
      {:ok, body} -> {:error, "unexpected response: #{inspect(body)}"}
      {:error, reason} -> {:error, reason}
    end
  end

  @doc "Create a one-time login link to a connected account's Express dashboard."
  def create_login_link(account_id) do
    case post("/accounts/#{account_id}/login_links", %{}) do
      {:ok, %{"url" => url}} -> {:ok, url}
      {:ok, body} -> {:error, "unexpected response: #{inspect(body)}"}
      {:error, reason} -> {:error, reason}
    end
  end

  # A PI's captured charge id lives under `latest_charge` (a string id).
  defp latest_charge_id(%{"latest_charge" => id}) when is_binary(id), do: id
  defp latest_charge_id(%{"charges" => %{"data" => [%{"id" => id} | _]}}), do: id
  defp latest_charge_id(_), do: nil

  defp maybe_put(map, _key, false), do: map
  defp maybe_put(map, _key, nil), do: map
  defp maybe_put(map, key, value), do: Map.put(map, key, value)

  # Distinct idempotency keys for full vs partial refunds so a later partial
  # refund isn't swallowed as a replay of the full-refund request.
  defp refund_idempotency_key(pi, opts) do
    case opts[:amount_cents] do
      n when is_integer(n) -> "#{pi}-refund-#{n}"
      _ -> "#{pi}-refund"
    end
  end

  # ── Webhook ───────────────────────────────────────────────────────────────────

  @doc """
  Verifies the Stripe webhook signature and dispatches the event.
  Returns :ok or {:error, reason}.

  Stripe signs events from two kinds of endpoint with different secrets: the
  platform's own endpoint (`:stripe_webhook_secret` — subscriptions and the
  consultation charge flow) and the **Connect** endpoint that carries events on
  connected accounts (`:stripe_connect_webhook_secret` — `account.updated`,
  `account.application.deauthorized`). Both point at the same URL, so an event
  is accepted when it verifies against either secret.
  """
  def handle_webhook(raw_body, signature_header) do
    case verify_any_signature(raw_body, signature_header, webhook_secrets()) do
      :ok ->
        case Jason.decode(raw_body) do
          {:ok, event} -> dispatch_event(event)
          {:error, _} -> {:error, :invalid_json}
        end

      error ->
        error
    end
  end

  # ── Private: event dispatch ───────────────────────────────────────────────────

  # A consultation booking's Checkout completed — the card is now authorized
  # (held). Record the PaymentIntent so accept/decline can capture/cancel it.
  # Matched ahead of the subscription clause by the `mode: "payment"` guard.
  defp dispatch_event(%{
         "type" => "checkout.session.completed",
         "data" => %{"object" => %{"mode" => "payment"} = session}
       }) do
    Mehungry.Professionals.mark_payment_authorized(session["id"], session["payment_intent"])
    :ok
  end

  # The client abandoned the consultation Checkout — release the pending booking.
  defp dispatch_event(%{
         "type" => "checkout.session.expired",
         "data" => %{"object" => %{"mode" => "payment"} = session}
       }) do
    Mehungry.Professionals.expire_payment_session(session["id"])
    :ok
  end

  defp dispatch_event(%{"type" => "payment_intent.canceled", "data" => %{"object" => pi}}) do
    Mehungry.Professionals.mark_payment_canceled_by_intent(pi["id"])
    :ok
  end

  defp dispatch_event(%{"type" => "payment_intent.payment_failed", "data" => %{"object" => pi}}) do
    reason = get_in(pi, ["last_payment_error", "message"])
    Mehungry.Professionals.mark_payment_failed(pi["id"], reason)
    :ok
  end

  defp dispatch_event(%{"type" => "charge.refunded", "data" => %{"object" => charge}}) do
    if charge["payment_intent"] do
      Mehungry.Professionals.mark_payment_refunded(
        charge["payment_intent"],
        charge["amount_refunded"],
        charge["amount"]
      )
    end

    :ok
  end

  # A client opened a dispute. We carry the dispute liability on destination
  # charges (even with on_behalf_of), so this is NOT log-only: alert + record it
  # on the ledger so support can respond with evidence before the deadline.
  defp dispatch_event(%{"type" => "charge.dispute.created", "data" => %{"object" => dispute}}) do
    Mehungry.Professionals.record_payment_dispute(dispute)

    Logger.error(
      "STRIPE DISPUTE opened on charge #{dispute["charge"]} (amount #{dispute["amount"]}, " <>
        "reason #{dispute["reason"]}) — platform liable, respond before the evidence deadline"
    )

    :ok
  end

  # The nutritionist disconnected their Stripe account from our platform — clear
  # the stored account id and mark them no longer chargeable.
  defp dispatch_event(%{
         "type" => "account.application.deauthorized",
         "account" => account_id
       })
       when is_binary(account_id) do
    Mehungry.Professionals.clear_stripe_connection(account_id)
    :ok
  end

  defp dispatch_event(%{"type" => "checkout.session.completed", "data" => %{"object" => session}}) do
    user_id = get_in(session, ["metadata", "user_id"]) |> parse_int()
    tier = get_in(session, ["metadata", "tier"])
    stripe_customer_id = session["customer"]
    stripe_subscription_id = session["subscription"]

    if user_id && stripe_subscription_id do
      %{period_end: period_end, status: status} = fetch_subscription_state(stripe_subscription_id)

      activate_tier(tier, user_id, stripe_customer_id, stripe_subscription_id, period_end, status)
    end

    :ok
  end

  defp dispatch_event(%{
         "type" => "customer.subscription.updated",
         "data" => %{"object" => sub}
       }) do
    status = map_stripe_status(sub["status"])
    period_end = sub |> subscription_period_end() |> unix_to_naive()
    Subscriptions.update_subscription_status(sub["id"], status, period_end)
    :ok
  end

  defp dispatch_event(%{
         "type" => "customer.subscription.deleted",
         "data" => %{"object" => sub}
       }) do
    Subscriptions.cancel_subscription(sub["id"])
    Logger.info("Cancelled subscription #{sub["id"]}")
    :ok
  end

  # Accounts v2 account event (thin `v2.core.event` envelope — the capability/
  # requirements change is carried in `related_object.id`, not an inline object).
  # Fires as `v2.core.account[configuration.merchant].capability_status_updated`,
  # the recipient equivalent, and `v2.core.account[requirements].updated`. Any of
  # them can flip chargeability, so we re-fetch the account and recompute rather
  # than trust the (delivery-mode-dependent) inline `changes` hash.
  defp dispatch_event(%{
         "type" => "v2.core.account" <> _,
         "related_object" => %{"id" => account_id}
       })
       when is_binary(account_id) do
    Mehungry.Professionals.sync_stripe_account_status(account_id)
    :ok
  end

  # Accounts v1 account.updated — kept during the v1→v2 transition. Existing v1
  # connected accounts still fire this; v2-created accounts fire the clause above.
  defp dispatch_event(%{"type" => "account.updated", "data" => %{"object" => account}}) do
    account_id = account["id"]
    charges_enabled = account["charges_enabled"] == true

    if account_id do
      Mehungry.Professionals.set_stripe_charges_enabled(account_id, charges_enabled)
    end

    :ok
  end

  defp dispatch_event(%{"type" => type}) do
    Logger.debug("Unhandled Stripe event: #{type}")
    :ok
  end

  # Routes checkout completion to the correct tier activation based on the tier
  # stored in session metadata. Unknown/missing tiers fall back to the consumer
  # premium tier so pre-existing checkout links keep working.
  defp activate_tier("pro", user_id, customer_id, subscription_id, period_end, status) do
    Subscriptions.activate_nutritionist(user_id, customer_id, subscription_id, period_end, status)
    Logger.info("Activated Pro (nutritionist, #{status}) for user #{user_id}")
  end

  defp activate_tier(_tier, user_id, customer_id, subscription_id, period_end, _status) do
    Subscriptions.activate_pro(user_id, customer_id, subscription_id, period_end)
    Logger.info("Activated m3hungry_plus for user #{user_id}")
  end

  # ── Private: signature verification ──────────────────────────────────────────

  defp webhook_secrets do
    [config(:stripe_webhook_secret), config(:stripe_connect_webhook_secret)]
    |> Enum.filter(&(is_binary(&1) and &1 != ""))
  end

  # Accept the event when any configured secret verifies it. A stale timestamp
  # is reported as such (it is the same for every secret); anything else that
  # fails every secret is an invalid signature.
  defp verify_any_signature(_body, _sig, []), do: {:error, :webhook_secret_not_configured}

  defp verify_any_signature(body, sig_header, secrets) do
    results = Enum.map(secrets, &verify_signature(body, sig_header, &1))

    cond do
      :ok in results -> :ok
      {:error, :missing_signature} in results -> {:error, :missing_signature}
      {:error, :timestamp_outside_tolerance} in results -> {:error, :timestamp_outside_tolerance}
      true -> {:error, :invalid_signature}
    end
  end

  defp verify_signature(_body, _sig, ""), do: {:error, :webhook_secret_not_configured}
  defp verify_signature(_body, nil, _secret), do: {:error, :missing_signature}

  defp verify_signature(body, sig_header, secret) do
    parts =
      sig_header
      |> String.split(",")
      |> Enum.reduce(%{}, fn part, acc ->
        case String.split(part, "=", parts: 2) do
          [k, v] -> Map.put(acc, k, v)
          _ -> acc
        end
      end)

    with timestamp when not is_nil(timestamp) <- Map.get(parts, "t"),
         expected_sig when not is_nil(expected_sig) <- Map.get(parts, "v1"),
         :ok <- check_timestamp_tolerance(timestamp),
         signed_payload = "#{timestamp}.#{body}",
         computed =
           :crypto.mac(:hmac, :sha256, secret, signed_payload) |> Base.encode16(case: :lower),
         true <- Plug.Crypto.secure_compare(computed, expected_sig) do
      :ok
    else
      {:error, :timestamp_outside_tolerance} = error -> error
      _ -> {:error, :invalid_signature}
    end
  end

  # Stripe's default replay-protection window
  @timestamp_tolerance_seconds 300

  defp check_timestamp_tolerance(timestamp) do
    case Integer.parse(timestamp) do
      {ts, ""} ->
        if abs(System.system_time(:second) - ts) <= @timestamp_tolerance_seconds do
          :ok
        else
          {:error, :timestamp_outside_tolerance}
        end

      _ ->
        {:error, :invalid_signature}
    end
  end

  # ── Private: HTTP ─────────────────────────────────────────────────────────────

  defp post(path, params, opts \\ []) do
    secret_key = config(:stripe_secret_key)

    if secret_key == "" do
      {:error, :stripe_not_configured}
    else
      # Drop nil values so optional params (e.g. customer_email) are simply absent.
      body = params |> Enum.reject(fn {_k, v} -> is_nil(v) end) |> URI.encode_query()

      headers =
        [
          {"Authorization", "Bearer #{secret_key}"},
          {"Content-Type", "application/x-www-form-urlencoded"}
        ] ++ api_version_header(opts[:api_version]) ++ idempotency_header(opts[:idempotency_key])

      case HTTPoison.post(@stripe_api <> path, body, headers, recv_timeout: 15_000) do
        {:ok, %HTTPoison.Response{status_code: code, body: resp_body}} when code in 200..299 ->
          Jason.decode(resp_body)

        {:ok, %HTTPoison.Response{status_code: code, body: resp_body}} ->
          Logger.warning("Stripe #{path} returned #{code}: #{resp_body}")
          {:error, "Stripe error #{code}"}

        {:error, %HTTPoison.Error{reason: reason}} ->
          {:error, "HTTP error: #{inspect(reason)}"}
      end
    end
  end

  defp get(path) do
    secret_key = config(:stripe_secret_key)

    if secret_key == "" do
      {:error, :stripe_not_configured}
    else
      headers = [{"Authorization", "Bearer #{secret_key}"}] ++ api_version_header()

      case HTTPoison.get(@stripe_api <> path, headers, recv_timeout: 15_000) do
        {:ok, %HTTPoison.Response{status_code: code, body: resp_body}} when code in 200..299 ->
          Jason.decode(resp_body)

        {:ok, %HTTPoison.Response{status_code: code, body: resp_body}} ->
          Logger.warning("Stripe GET #{path} returned #{code}: #{resp_body}")
          {:error, "Stripe error #{code}"}

        {:error, %HTTPoison.Error{reason: reason}} ->
          {:error, "HTTP error: #{inspect(reason)}"}
      end
    end
  end

  # ── Private: HTTP (Accounts v2 core) ──────────────────────────────────────────
  #
  # The v2 core API takes a JSON body (not form-encoded) and requires the
  # preview `Stripe-Version` header. Path is relative to the /v2 base, e.g.
  # "/core/accounts".

  @stripe_v2_api "https://api.stripe.com/v2"

  defp post_v2(path, body) when is_map(body) do
    secret_key = config(:stripe_secret_key)

    if secret_key == "" do
      {:error, :stripe_not_configured}
    else
      case HTTPoison.post(@stripe_v2_api <> path, Jason.encode!(body), v2_headers(),
             recv_timeout: 15_000
           ) do
        {:ok, %HTTPoison.Response{status_code: code, body: resp_body}} when code in 200..299 ->
          Jason.decode(resp_body)

        {:ok, %HTTPoison.Response{status_code: code, body: resp_body}} ->
          Logger.warning("Stripe v2 POST #{path} returned #{code}: #{resp_body}")
          {:error, "Stripe error #{code}"}

        {:error, %HTTPoison.Error{reason: reason}} ->
          {:error, "HTTP error: #{inspect(reason)}"}
      end
    end
  end

  defp get_v2(path) do
    secret_key = config(:stripe_secret_key)

    if secret_key == "" do
      {:error, :stripe_not_configured}
    else
      case HTTPoison.get(@stripe_v2_api <> path, v2_headers(), recv_timeout: 15_000) do
        {:ok, %HTTPoison.Response{status_code: code, body: resp_body}} when code in 200..299 ->
          Jason.decode(resp_body)

        {:ok, %HTTPoison.Response{status_code: code, body: resp_body}} ->
          Logger.warning("Stripe v2 GET #{path} returned #{code}: #{resp_body}")
          {:error, "Stripe error #{code}"}

        {:error, %HTTPoison.Error{reason: reason}} ->
          {:error, "HTTP error: #{inspect(reason)}"}
      end
    end
  end

  defp v2_headers do
    [
      {"Authorization", "Bearer #{config(:stripe_secret_key)}"},
      {"Content-Type", "application/json"},
      {"Stripe-Version", config(:stripe_accounts_api_version)}
    ]
  end

  @doc false
  # The `Stripe-Version` header for the stable v1 calls (public for tests). Set
  # `STRIPE_API_VERSION` to the version the integration was verified on so a
  # change of the account's default version can't alter response shapes under
  # us; unset, no header is sent and Stripe uses the account default.
  def api_version_header(override \\ nil)

  def api_version_header(override) when is_binary(override) and override != "",
    do: [{"Stripe-Version", override}]

  def api_version_header(_) do
    case config(:stripe_api_version) do
      version when is_binary(version) and version != "" -> [{"Stripe-Version", version}]
      _ -> []
    end
  end

  defp idempotency_header(nil), do: []
  defp idempotency_header(key), do: [{"Idempotency-Key", to_string(key)}]

  # The subscription fetcher can be overridden in tests via the
  # :stripe_period_end_fetcher app config key (a fun/1 returning either a
  # NaiveDateTime period end, or `%{period_end: _, status: _}`) so webhook
  # dispatch can be exercised without hitting the live Stripe API.
  #
  # During a free trial Stripe reports `status: "trialing"` and a period end
  # equal to the trial end (see `subscription_period_end/1` for where it lives).
  defp fetch_subscription_state(subscription_id) do
    result =
      case Application.get_env(:mehungry, :stripe_period_end_fetcher) do
        fun when is_function(fun, 1) -> fun.(subscription_id)
        _ -> fetch_subscription_state_via_api(subscription_id)
      end

    case result do
      %{period_end: _, status: _} = state -> state
      period_end -> %{period_end: period_end, status: "active"}
    end
  end

  defp fetch_subscription_state_via_api(subscription_id) do
    case get("/subscriptions/#{subscription_id}") do
      {:ok, %{"id" => _} = sub} ->
        # Only "trialing" changes the pre-trial behaviour (always "active") —
        # anything else at checkout completion is a paid, live subscription;
        # later transitions arrive via customer.subscription.updated.
        status = if sub["status"] == "trialing", do: "trialing", else: "active"
        %{period_end: sub |> subscription_period_end() |> unix_to_naive(), status: status}

      _ ->
        %{period_end: nil, status: "active"}
    end
  end

  @doc false
  # The unix timestamp a subscription's current period ends at (public for
  # tests). Older Stripe API versions carry `current_period_end` on the
  # subscription itself; newer ones (2025-03-31 "basil" onwards) moved it onto
  # each subscription item. Webhook payloads follow the webhook endpoint's
  # version and fetched objects the request's, so both shapes are read here —
  # otherwise a trial would be stored with no end date. With several items the
  # latest end wins.
  def subscription_period_end(%{"current_period_end" => ts}) when is_integer(ts), do: ts

  def subscription_period_end(%{"items" => %{"data" => items}}) when is_list(items) do
    items
    |> Enum.map(& &1["current_period_end"])
    |> Enum.filter(&is_integer/1)
    |> Enum.max(fn -> nil end)
  end

  def subscription_period_end(_), do: nil

  # ── Private: helpers ─────────────────────────────────────────────────────────

  defp config(key), do: Application.get_env(:mehungry, key, "")

  # Which Accounts API the connected-account lifecycle uses. Default `:v1` (the
  # live-verified path to launch on); set to `:v2` once Accounts v2 is GA. Only
  # the account lifecycle honours this — charging stays on the stable v1 endpoints.
  defp accounts_api, do: Application.get_env(:mehungry, :stripe_accounts_api, :v1)

  defp unix_to_naive(nil), do: nil

  defp unix_to_naive(ts) when is_integer(ts) do
    ts |> DateTime.from_unix!() |> DateTime.to_naive() |> NaiveDateTime.truncate(:second)
  end

  defp map_stripe_status("active"), do: "active"
  defp map_stripe_status("trialing"), do: "trialing"
  defp map_stripe_status("past_due"), do: "past_due"
  defp map_stripe_status(_), do: "canceled"

  defp parse_int(nil), do: nil

  defp parse_int(s) when is_binary(s) do
    case Integer.parse(s) do
      {i, ""} -> i
      _ -> nil
    end
  end

  defp parse_int(i) when is_integer(i), do: i
end

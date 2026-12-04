defmodule Mehungry.Billing.StripeHandlerTest do
  use Mehungry.DataCase, async: false

  alias Mehungry.Billing.StripeHandler
  alias Mehungry.Subscriptions
  alias Mehungry.AccountsFixtures

  @webhook_secret "whsec_test_secret"
  # Fixed value returned by the injected period-end fetcher so dispatch never
  # touches the live Stripe API.
  @period_end ~N[2026-08-01 00:00:00]

  setup do
    prev_secret = Application.get_env(:mehungry, :stripe_webhook_secret)
    prev_fetcher = Application.get_env(:mehungry, :stripe_period_end_fetcher)

    Application.put_env(:mehungry, :stripe_webhook_secret, @webhook_secret)
    Application.put_env(:mehungry, :stripe_period_end_fetcher, fn _sub_id -> @period_end end)

    on_exit(fn ->
      restore(:stripe_webhook_secret, prev_secret)
      restore(:stripe_period_end_fetcher, prev_fetcher)
    end)

    user = AccountsFixtures.user_fixture()
    %{user: user}
  end

  defp restore(key, nil), do: Application.delete_env(:mehungry, key)
  defp restore(key, value), do: Application.put_env(:mehungry, key, value)

  # Builds the Stripe-Signature header for a raw JSON body using the same
  # HMAC-SHA256 scheme the handler verifies against.
  defp sign(body, secret \\ @webhook_secret) do
    sign_at(body, Integer.to_string(System.system_time(:second)), secret)
  end

  defp sign_at(body, ts, secret \\ @webhook_secret) do
    sig = :crypto.mac(:hmac, :sha256, secret, "#{ts}.#{body}") |> Base.encode16(case: :lower)
    "t=#{ts},v1=#{sig}"
  end

  defp checkout_completed_body(user_id, metadata) do
    Jason.encode!(%{
      "type" => "checkout.session.completed",
      "data" => %{
        "object" => %{
          "customer" => "cus_#{user_id}",
          "subscription" => "sub_#{user_id}",
          "metadata" => Map.merge(%{"user_id" => to_string(user_id)}, metadata)
        }
      }
    })
  end

  describe "checkout.session.completed tier routing" do
    test "tier metadata \"pro\" activates the nutritionist tier", %{user: user} do
      body = checkout_completed_body(user.id, %{"tier" => "pro"})
      assert :ok = StripeHandler.handle_webhook(body, sign(body))

      sub = Subscriptions.get_subscription(user.id)
      assert sub.tier == "pro"
      assert sub.status == "active"
      assert sub.stripe_customer_id == "cus_#{user.id}"
      assert sub.stripe_subscription_id == "sub_#{user.id}"
      assert sub.period_end == @period_end
    end

    test "tier metadata \"m3hungry_plus\" activates the consumer tier", %{user: user} do
      body = checkout_completed_body(user.id, %{"tier" => "m3hungry_plus"})
      assert :ok = StripeHandler.handle_webhook(body, sign(body))

      assert Subscriptions.get_subscription(user.id).tier == "m3hungry_plus"
    end

    test "missing tier metadata defaults to the consumer tier", %{user: user} do
      body = checkout_completed_body(user.id, %{})
      assert :ok = StripeHandler.handle_webhook(body, sign(body))

      assert Subscriptions.get_subscription(user.id).tier == "m3hungry_plus"
    end
  end

  describe "signature verification" do
    test "rejects a tampered signature", %{user: user} do
      body = checkout_completed_body(user.id, %{"tier" => "pro"})
      bad_sig = sign(body, "whsec_wrong_secret")

      assert {:error, :invalid_signature} = StripeHandler.handle_webhook(body, bad_sig)
      # No subscription should have been created.
      assert Subscriptions.get_subscription(user.id).tier == "free"
    end

    test "rejects a missing signature header", %{user: user} do
      body = checkout_completed_body(user.id, %{"tier" => "pro"})
      assert {:error, :missing_signature} = StripeHandler.handle_webhook(body, nil)
    end

    test "rejects a replayed event with a stale timestamp", %{user: user} do
      body = checkout_completed_body(user.id, %{"tier" => "pro"})
      stale_ts = Integer.to_string(System.system_time(:second) - 600)

      assert {:error, :timestamp_outside_tolerance} =
               StripeHandler.handle_webhook(body, sign_at(body, stale_ts))

      assert Subscriptions.get_subscription(user.id).tier == "free"
    end

    test "accepts an event signed with the Connect endpoint's secret", %{user: user} do
      prev = Application.get_env(:mehungry, :stripe_connect_webhook_secret)
      Application.put_env(:mehungry, :stripe_connect_webhook_secret, "whsec_connect_secret")
      on_exit(fn -> restore(:stripe_connect_webhook_secret, prev) end)

      body = checkout_completed_body(user.id, %{"tier" => "pro"})

      assert :ok = StripeHandler.handle_webhook(body, sign(body, "whsec_connect_secret"))
      # The platform secret still works alongside it.
      assert :ok = StripeHandler.handle_webhook(body, sign(body))

      assert {:error, :invalid_signature} =
               StripeHandler.handle_webhook(body, sign(body, "whsec_wrong_secret"))
    end

    test "with only the Connect secret set, platform-signed events are rejected", %{user: user} do
      prev = Application.get_env(:mehungry, :stripe_connect_webhook_secret)
      Application.put_env(:mehungry, :stripe_webhook_secret, "")
      Application.put_env(:mehungry, :stripe_connect_webhook_secret, "whsec_connect_secret")
      on_exit(fn -> restore(:stripe_connect_webhook_secret, prev) end)

      body = checkout_completed_body(user.id, %{"tier" => "pro"})

      assert {:error, :invalid_signature} = StripeHandler.handle_webhook(body, sign(body))
      assert :ok = StripeHandler.handle_webhook(body, sign(body, "whsec_connect_secret"))
    end

    test "with no secret configured, every event is refused", %{user: user} do
      Application.put_env(:mehungry, :stripe_webhook_secret, "")
      body = checkout_completed_body(user.id, %{"tier" => "pro"})

      assert {:error, :webhook_secret_not_configured} =
               StripeHandler.handle_webhook(body, sign(body))
    end

    test "rejects a non-numeric timestamp", %{user: user} do
      body = checkout_completed_body(user.id, %{"tier" => "pro"})

      assert {:error, :invalid_signature} =
               StripeHandler.handle_webhook(body, sign_at(body, "garbage"))
    end
  end

  describe "malformed metadata" do
    test "non-numeric metadata.user_id is ignored instead of crashing", %{user: user} do
      body =
        Jason.encode!(%{
          "type" => "checkout.session.completed",
          "data" => %{
            "object" => %{
              "customer" => "cus_x",
              "subscription" => "sub_x",
              "metadata" => %{"user_id" => "not-a-number", "tier" => "pro"}
            }
          }
        })

      assert :ok = StripeHandler.handle_webhook(body, sign(body))
      assert Subscriptions.get_subscription(user.id).tier == "free"
    end
  end

  describe "Accounts v2 connected-account events" do
    setup %{user: user} do
      # Route the webhook's account re-sync through the stub instead of the live
      # v2 API, and capture what it was asked.
      prev_client = Application.get_env(:mehungry, :stripe_payment_client)

      Application.put_env(
        :mehungry,
        :stripe_payment_client,
        Mehungry.Billing.StripePaymentClientStub
      )

      Application.put_env(:mehungry, :stripe_stub_pid, self())

      {:ok, profile} =
        Mehungry.Professionals.create_professional_profile(%{
          user_id: user.id,
          specialization: "Dietitian",
          display_name: "Dr. V2"
        })

      {:ok, profile} =
        Mehungry.Professionals.update_professional_stripe(profile, %{
          stripe_connect_account_id: "acct_v2_test",
          stripe_charges_enabled: false
        })

      on_exit(fn ->
        restore(:stripe_payment_client, prev_client)
        Application.delete_env(:mehungry, :stripe_stub_pid)
        Application.delete_env(:mehungry, :stripe_stub_get_connect_account)
      end)

      %{profile: profile}
    end

    defp v2_capability_event(account_id) do
      Jason.encode!(%{
        "object" => "v2.core.event",
        "type" => "v2.core.account[configuration.merchant].capability_status_updated",
        "data" => %{"updated_capability" => "card_payments"},
        "related_object" => %{"id" => account_id, "type" => "v2.core.account"}
      })
    end

    test "capability_status_updated re-fetches status and flips the flag on", %{
      user: user,
      profile: profile
    } do
      Application.put_env(:mehungry, :stripe_stub_get_connect_account, fn _id ->
        {:ok, %{charges_enabled: true, payouts_enabled: true, details_submitted: true}}
      end)

      body = v2_capability_event(profile.stripe_connect_account_id)
      assert :ok = StripeHandler.handle_webhook(body, sign(body))

      # It re-fetched the authoritative status for that account id, not trusting
      # an inline payload.
      assert_received {:stripe, :get_connect_account, "acct_v2_test"}
      assert Mehungry.Professionals.get_professional_profile(user.id).stripe_charges_enabled
    end

    test "capability still restricted keeps the flag off", %{user: user, profile: profile} do
      Application.put_env(:mehungry, :stripe_stub_get_connect_account, fn _id ->
        {:ok, %{charges_enabled: false, payouts_enabled: false, details_submitted: false}}
      end)

      body = v2_capability_event(profile.stripe_connect_account_id)
      assert :ok = StripeHandler.handle_webhook(body, sign(body))

      refute Mehungry.Professionals.get_professional_profile(user.id).stripe_charges_enabled
    end

    test "an unknown account id is a no-op (no crash)", _ctx do
      body = v2_capability_event("acct_not_ours")
      assert :ok = StripeHandler.handle_webhook(body, sign(body))
    end
  end

  describe "nutritionist free month" do
    test "a trialing subscription activates pro as trialing and uses up the trial",
         %{user: user} do
      trial_end = ~N[2026-12-30 00:00:00]

      Application.put_env(:mehungry, :stripe_period_end_fetcher, fn _ ->
        %{period_end: trial_end, status: "trialing"}
      end)

      assert Subscriptions.nutritionist_trial_days(user.id) == 30

      body = checkout_completed_body(user.id, %{"tier" => "pro"})
      assert :ok = StripeHandler.handle_webhook(body, sign(body))

      sub = Subscriptions.get_subscription(user.id)
      assert sub.tier == "pro"
      assert sub.status == "trialing"
      assert sub.period_end == trial_end
      assert sub.nutritionist_trial_used_at

      # Cancel, then come back: no second free month.
      Subscriptions.cancel_subscription("sub_#{user.id}")
      assert Subscriptions.nutritionist_trial_days(user.id) == 0
    end

    test "v1 connected accounts use controller properties with Stripe as losses collector" do
      params = StripeHandler.connect_account_v1_params("n@x.y", "GR")

      refute Map.has_key?(params, "type")
      assert params["controller[stripe_dashboard][type]"] == "express"
      assert params["controller[requirement_collection]"] == "stripe"
      assert params["controller[losses][payments]"] == "stripe"
      assert params["controller[fees][payer]"] == "application"
      assert params["country"] == "GR"
      assert params["capabilities[card_payments][requested]"] == "true"
      assert params["capabilities[transfers][requested]"] == "true"
    end

    test "an explicit api_version overrides the configured Stripe-Version header" do
      assert StripeHandler.api_version_header("2026-11-18.endive") == [
               {"Stripe-Version", "2026-11-18.endive"}
             ]
    end

    test "subscription checkout always asks for the billing address" do
      args = [1, "a@b.c", "price_x", "https://s", "https://c", "pro"]

      assert apply(StripeHandler, :checkout_params, args)["billing_address_collection"] ==
               "required"
    end

    test "checkout params carry trial_period_days only when asked" do
      args = [1, "a@b.c", "price_x", "https://s", "https://c", "pro"]

      with_trial = apply(StripeHandler, :checkout_params, args ++ [[trial_days: 30]])
      assert with_trial["subscription_data[trial_period_days]"] == "30"

      for opts <- [[], [trial_days: 0]] do
        params = apply(StripeHandler, :checkout_params, args ++ [opts])
        refute Map.has_key?(params, "subscription_data[trial_period_days]")
      end
    end

    test "an admin-comped or current pro user is not offered a trial", %{user: user} do
      {:ok, _} = Subscriptions.grant_nutritionist(user.id)
      assert Subscriptions.nutritionist_trial_days(user.id) == 0

      {:ok, _} = Subscriptions.revoke_subscription(user.id)
      # A comp never went through Stripe, so the free month is still available.
      assert Subscriptions.nutritionist_trial_days(user.id) == 30
    end
  end

  describe "subscription lifecycle events" do
    setup %{user: user} do
      {:ok, _sub} =
        Subscriptions.activate_nutritionist(user.id, "cus_x", "sub_lifecycle", @period_end)

      :ok
    end

    test "customer.subscription.updated maps the status", %{user: user} do
      body =
        Jason.encode!(%{
          "type" => "customer.subscription.updated",
          "data" => %{"object" => %{"id" => "sub_lifecycle", "status" => "past_due"}}
        })

      assert :ok = StripeHandler.handle_webhook(body, sign(body))
      assert Subscriptions.get_subscription(user.id).status == "past_due"
    end

    test "customer.subscription.updated reads the period end from the subscription items",
         %{user: user} do
      # Newer Stripe API versions dropped the top-level `current_period_end`.
      body =
        Jason.encode!(%{
          "type" => "customer.subscription.updated",
          "data" => %{
            "object" => %{
              "id" => "sub_lifecycle",
              "status" => "trialing",
              "items" => %{"data" => [%{"current_period_end" => 1_798_761_600}]}
            }
          }
        })

      assert :ok = StripeHandler.handle_webhook(body, sign(body))

      sub = Subscriptions.get_subscription(user.id)
      assert sub.status == "trialing"
      assert sub.period_end == ~N[2027-01-01 00:00:00]
    end

    test "customer.subscription.deleted downgrades to free/canceled", %{user: user} do
      body =
        Jason.encode!(%{
          "type" => "customer.subscription.deleted",
          "data" => %{"object" => %{"id" => "sub_lifecycle"}}
        })

      assert :ok = StripeHandler.handle_webhook(body, sign(body))

      sub = Subscriptions.get_subscription(user.id)
      assert sub.tier == "free"
      assert sub.status == "canceled"
    end
  end

  describe "Stripe API version tolerance" do
    test "subscription_period_end/1 reads both the old and the new object shape" do
      assert StripeHandler.subscription_period_end(%{"current_period_end" => 100}) == 100

      assert StripeHandler.subscription_period_end(%{
               "items" => %{
                 "data" => [%{"current_period_end" => 100}, %{"current_period_end" => 250}]
               }
             }) == 250

      assert StripeHandler.subscription_period_end(%{"items" => %{"data" => []}}) == nil
      assert StripeHandler.subscription_period_end(%{}) == nil
    end

    test "the Stripe-Version header is sent only when a version is configured" do
      prev = Application.get_env(:mehungry, :stripe_api_version)
      on_exit(fn -> restore(:stripe_api_version, prev) end)

      Application.put_env(:mehungry, :stripe_api_version, "")
      assert StripeHandler.api_version_header() == []

      Application.put_env(:mehungry, :stripe_api_version, "2025-02-24.acacia")
      assert StripeHandler.api_version_header() == [{"Stripe-Version", "2025-02-24.acacia"}]
    end
  end

  describe "checkout currency" do
    test "checkout params carry the currency only when asked" do
      args = [1, "a@example.com", "price_x", "https://s", "https://c", "pro"]

      refute Map.has_key?(apply(StripeHandler, :checkout_params, args), "currency")

      assert apply(StripeHandler, :checkout_params, args ++ [[currency: "GBP"]])["currency"] ==
               "gbp"
    end
  end
end

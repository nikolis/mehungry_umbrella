defmodule Mehungry.Professionals.AppointmentPaymentsTest do
  use Mehungry.DataCase, async: false

  import Mehungry.AccountsFixtures

  alias Mehungry.Professionals

  @return_urls [success_url: "https://app.test/ok", cancel_url: "https://app.test/no"]

  setup do
    prev = Application.get_env(:mehungry, :stripe_payment_client)

    Application.put_env(
      :mehungry,
      :stripe_payment_client,
      Mehungry.Billing.StripePaymentClientStub
    )

    Application.put_env(:mehungry, :stripe_stub_pid, self())

    # Consultation payments are shadowed off by default; this suite covers the
    # (still-present) charge flow, so opt it back on for these tests only.
    prev_enabled = Application.get_env(:mehungry, :consultation_payments_enabled)
    Application.put_env(:mehungry, :consultation_payments_enabled, true)

    on_exit(fn ->
      if prev,
        do: Application.put_env(:mehungry, :stripe_payment_client, prev),
        else: Application.delete_env(:mehungry, :stripe_payment_client)

      if is_nil(prev_enabled),
        do: Application.delete_env(:mehungry, :consultation_payments_enabled),
        else: Application.put_env(:mehungry, :consultation_payments_enabled, prev_enabled)

      Application.delete_env(:mehungry, :stripe_stub_pid)

      for name <-
            ~w(create_consultation_checkout capture_payment_intent cancel_payment_intent refund_payment)a do
        Application.delete_env(:mehungry, :"stripe_stub_#{name}")
      end
    end)

    professional = user_fixture()
    client = user_fixture()

    rows =
      for dow <- 0..6, do: %{day_of_week: dow, start_time: ~T[09:00:00], end_time: ~T[11:00:00]}

    {:ok, _} = Professionals.replace_availabilities(professional.id, rows)

    %{professional: professional, client: client}
  end

  # A profile that can charge: Connect onboarding complete. The *amount* comes
  # from the booked service (per-service pricing), not the profile.
  defp payable_profile(professional) do
    {:ok, profile} =
      Professionals.create_professional_profile(%{
        user_id: professional.id,
        specialization: "Dietitian",
        display_name: "Dr. Pay"
      })

    {:ok, profile} =
      Professionals.update_professional_stripe(profile, %{
        stripe_connect_account_id: "acct_test_123",
        stripe_charges_enabled: true
      })

    profile
  end

  # A paid session service (price in cents).
  defp paid_service(professional, price_cents \\ 5000) do
    {:ok, service} =
      Professionals.create_service(%{
        professional_id: professional.id,
        kind: "session",
        name: "Initial consultation",
        price_cents: price_cents,
        currency: "eur",
        duration_minutes: 60
      })

    service
  end

  defp open_slot(professional) do
    today = Date.utc_today()
    [slot | _] = Professionals.available_slots(professional.id, today, Date.add(today, 7))
    slot
  end

  defp request_paid(ctx, service, opts \\ []) do
    slot = open_slot(ctx.professional)
    opts = Keyword.merge([professional_service_id: service.id] ++ @return_urls, opts)
    Professionals.request_appointment(ctx.professional.id, ctx.client.id, slot, opts)
  end

  test "platform_fee_cents is 5% plus €0.50 by default" do
    assert Professionals.platform_fee_cents(5000) == 300
    assert Professionals.platform_fee_cents(999) == 100
    assert Professionals.platform_fee_cents(1000) == 100
  end

  test "platform_fee_cents never exceeds the amount" do
    assert Professionals.platform_fee_cents(40) == 40
  end

  test "fee_vat_cents extracts the 24%-inclusive VAT slice from the fee" do
    # 300c fee, VAT-inclusive at 24%: net 242c, VAT 58c.
    assert Professionals.fee_vat_cents(300) == 58
  end

  test "requesting a payable slot for a paid service creates a pending payment + Checkout redirect",
       ctx do
    _profile = payable_profile(ctx.professional)
    service = paid_service(ctx.professional)

    assert {:ok, appt, url} = request_paid(ctx, service)

    assert url == "https://checkout.stripe.test/session"
    assert_received {:stripe, :create_consultation_checkout, opts}
    assert opts[:amount_cents] == 5000
    assert opts[:application_fee_cents] == 300
    assert opts[:destination_account] == "acct_test_123"

    payment = Professionals.get_payment_for_appointment(appt.id)
    assert payment.status == "pending"
    assert payment.stripe_checkout_session_id == "cs_test_123"
    assert payment.platform_fee_cents == 300
    assert payment.fee_vat_cents == 58
    assert payment.professional_service_id == service.id
    assert payment.stripe_account_id == "acct_test_123"
  end

  test "the free intro service never charges (2-tuple, no payment)", ctx do
    _profile = payable_profile(ctx.professional)
    {:ok, intro} = Professionals.set_intro_offered(ctx.professional.id, true)

    assert {:ok, appt} = request_paid(ctx, intro)
    assert Professionals.get_payment_for_appointment(appt.id) == nil
    refute_received {:stripe, :create_consultation_checkout, _}
  end

  test "a non-payable (not-onboarded) profile keeps the 2-tuple, no payment", ctx do
    {:ok, _profile} =
      Professionals.create_professional_profile(%{
        user_id: ctx.professional.id,
        specialization: "Dietitian"
      })

    service = paid_service(ctx.professional)

    assert {:ok, appt} = request_paid(ctx, service)
    assert Professionals.get_payment_for_appointment(appt.id) == nil
    refute_received {:stripe, :create_consultation_checkout, _}
  end

  test "accepting an authorized booking captures the hold", ctx do
    _profile = payable_profile(ctx.professional)
    service = paid_service(ctx.professional)

    {:ok, appt, _url} = request_paid(ctx, service)

    # Simulate the checkout.session.completed webhook.
    {:ok, _} = Professionals.mark_payment_authorized("cs_test_123", "pi_test_1")
    assert Professionals.get_payment_for_appointment(appt.id).status == "authorized"

    assert {:ok, accepted} = Professionals.accept_appointment(appt)
    assert accepted.status == "accepted"
    assert_received {:stripe, :capture_payment_intent, "pi_test_1"}

    payment = Professionals.get_payment_for_appointment(appt.id)
    assert payment.status == "paid"
    assert payment.stripe_charge_id == "ch_test_pi_test_1"
  end

  test "capturing a package booking opens the client's package; a single session opens none",
       ctx do
    _profile = payable_profile(ctx.professional)

    {:ok, package} =
      Professionals.create_service(%{
        professional_id: ctx.professional.id,
        kind: "package",
        name: "Five sessions",
        price_cents: 20_000,
        currency: "eur",
        duration_minutes: 60,
        session_count: 5
      })

    {:ok, appt, _url} = request_paid(ctx, package)
    {:ok, _} = Professionals.mark_payment_authorized("cs_test_123", "pi_test_1")
    assert Professionals.client_package_balances(ctx.professional.id, ctx.client.id) == []

    assert {:ok, accepted} = Professionals.accept_appointment(appt)
    assert accepted.status == "accepted"

    assert [%{name: "Five sessions", total: 5, booked: 1, left: 4, purchase_appointment_id: id}] =
             Professionals.client_package_balances(ctx.professional.id, ctx.client.id)

    assert id == appt.id

    # The package ends with a refund of the purchase.
    payment = Professionals.get_payment_for_appointment(appt.id)
    {:ok, _} = Professionals.mark_payment_refunded_full(payment)
    assert Professionals.client_package_balances(ctx.professional.id, ctx.client.id) == []
  end

  test "cannot accept a booking that is not yet authorized", ctx do
    _profile = payable_profile(ctx.professional)
    service = paid_service(ctx.professional)

    {:ok, appt, _url} = request_paid(ctx, service)

    # Still "pending" — client hasn't completed checkout.
    assert {:error, :payment_not_authorized} = Professionals.accept_appointment(appt)
  end

  test "failed capture blocks acceptance", ctx do
    _profile = payable_profile(ctx.professional)
    service = paid_service(ctx.professional)

    {:ok, appt, _url} = request_paid(ctx, service)
    {:ok, _} = Professionals.mark_payment_authorized("cs_test_123", "pi_test_1")

    Application.put_env(:mehungry, :stripe_stub_capture_payment_intent, fn _ ->
      {:error, :card_expired}
    end)

    assert {:error, {:capture_failed, :card_expired}} = Professionals.accept_appointment(appt)
    assert Professionals.get_appointment!(appt.id).status == "requested"
  end

  test "declining an authorized booking releases the hold", ctx do
    _profile = payable_profile(ctx.professional)
    service = paid_service(ctx.professional)

    {:ok, appt, _url} = request_paid(ctx, service)
    {:ok, _} = Professionals.mark_payment_authorized("cs_test_123", "pi_test_1")

    assert {:ok, declined} = Professionals.decline_appointment(appt)
    assert declined.status == "declined"
    assert_received {:stripe, :cancel_payment_intent, "pi_test_1"}
    assert Professionals.get_payment_for_appointment(appt.id).status == "canceled"
  end

  # ── Refund tiers (owner policy 2026-11-02; fee kept since 2026-12-12) ───────

  defp paid_appointment(ctx, scheduled_at, money \\ []) do
    {:ok, appt} =
      Professionals.create_appointment(%{
        professional_id: ctx.professional.id,
        client_id: ctx.client.id,
        scheduled_at: scheduled_at,
        ends_at: NaiveDateTime.add(scheduled_at, 3600),
        title: "C",
        status: "accepted"
      })

    {:ok, _} =
      Professionals.create_appointment_payment(%{
        appointment_id: appt.id,
        amount_cents: Keyword.get(money, :amount_cents, 5000),
        currency: "eur",
        platform_fee_cents: Keyword.get(money, :platform_fee_cents, 250),
        status: "paid",
        stripe_payment_intent_id: "pi_paid_#{appt.id}"
      })

    appt
  end

  test "cancelling >= 24h out refunds everything except the platform fee", ctx do
    appt = paid_appointment(ctx, NaiveDateTime.add(NaiveDateTime.utc_now(), 5 * 24 * 3600))

    assert {:ok, cancelled} = Professionals.cancel_appointment(appt)
    assert cancelled.status == "cancelled"
    assert_received {:stripe, :refund_payment, {pi, opts}}
    assert pi == "pi_paid_#{appt.id}"
    # A partial refund of amount − fee: the stub-facing opts carry the amount,
    # and the partial path never refunds our application fee.
    assert opts[:amount_cents] == 4750
    assert opts[:refund_application_fee] == false

    payment = Professionals.get_payment_for_appointment(appt.id)
    assert payment.status == "partially_refunded"
    assert payment.refunded_amount_cents == 4750
    # The nutritionist ends with nothing: amount − fee − refunded.
    assert payment.amount_cents - payment.platform_fee_cents - payment.refunded_amount_cents == 0
  end

  test "cancelling within 4h–24h refunds 50%", ctx do
    appt = paid_appointment(ctx, NaiveDateTime.add(NaiveDateTime.utc_now(), 10 * 3600))

    assert {:ok, _} = Professionals.cancel_appointment(appt)
    assert_received {:stripe, :refund_payment, {_pi, opts}}
    assert opts[:amount_cents] == 2500
    assert opts[:refund_application_fee] == false

    payment = Professionals.get_payment_for_appointment(appt.id)
    assert payment.status == "partially_refunded"
    assert payment.refunded_amount_cents == 2500
  end

  test "the 50% tier never refunds into the nutritionist's pocket on a tiny booking", ctx do
    appt =
      paid_appointment(ctx, NaiveDateTime.add(NaiveDateTime.utc_now(), 10 * 3600),
        amount_cents: 100,
        platform_fee_cents: 55
      )

    # Half would be 50c, but only 45c (amount − fee) can come back from the nutritionist.
    assert Professionals.client_cancellation_refund_cents(appt) == 45
  end

  test "a refund Stripe refuses leaves the booking in place (client and nutritionist)", ctx do
    Application.put_env(:mehungry, :stripe_stub_refund_payment, fn {_pi, _opts} ->
      {:error, :stripe_down}
    end)

    appt = paid_appointment(ctx, NaiveDateTime.add(NaiveDateTime.utc_now(), 5 * 24 * 3600))

    assert {:error, :refund_failed} = Professionals.cancel_appointment(appt)
    assert {:error, :refund_failed} = Professionals.cancel_appointment_by_professional(appt)

    assert Professionals.get_appointment!(appt.id).status == "accepted"
    assert Professionals.get_payment_for_appointment(appt.id).status == "paid"
  end

  test "cancelling inside 4h does not refund", ctx do
    appt = paid_appointment(ctx, NaiveDateTime.add(NaiveDateTime.utc_now(), 3600))

    assert {:ok, _} = Professionals.cancel_appointment(appt)
    refute_received {:stripe, :refund_payment, _}
    assert Professionals.get_payment_for_appointment(appt.id).status == "paid"
  end

  # ── No-show (outside review C-1) ─────────────────────────────────────────────

  test "marking a started, accepted booking as no-show keeps the payment", ctx do
    appt = paid_appointment(ctx, NaiveDateTime.add(NaiveDateTime.utc_now(), -3600))

    assert {:ok, ns} = Professionals.mark_no_show(appt)
    assert ns.status == "no_show"
    refute_received {:stripe, :refund_payment, _}
    assert Professionals.get_payment_for_appointment(appt.id).status == "paid"
  end

  test "a session that has not started cannot be marked as a no-show", ctx do
    appt = paid_appointment(ctx, NaiveDateTime.add(NaiveDateTime.utc_now(), 3600))

    assert {:error, :not_started} = Professionals.mark_no_show(appt)
    assert Professionals.get_appointment!(appt.id).status == "accepted"
    assert Professionals.get_payment_for_appointment(appt.id).status == "paid"
  end

  test "only an accepted session can be marked as a no-show", ctx do
    past = NaiveDateTime.add(NaiveDateTime.utc_now(), -3600)

    for {status, offset} <- [{"requested", 0}, {"cancelled", 7200}] do
      {:ok, appt} =
        Professionals.create_appointment(%{
          professional_id: ctx.professional.id,
          client_id: ctx.client.id,
          scheduled_at: NaiveDateTime.add(past, -offset),
          title: "C",
          status: status
        })

      assert {:error, :not_accepted} = Professionals.mark_no_show(appt)
      assert Professionals.get_appointment!(appt.id).status == status
    end
  end

  test "undoing a no-show confirms the session again and moves no money", ctx do
    appt = paid_appointment(ctx, NaiveDateTime.add(NaiveDateTime.utc_now(), -3600))
    {:ok, ns} = Professionals.mark_no_show(appt)

    assert {:ok, back} = Professionals.undo_no_show(ns)
    assert back.status == "accepted"
    refute_received {:stripe, :refund_payment, _}
    assert Professionals.get_payment_for_appointment(appt.id).status == "paid"

    assert {:error, :not_no_show} = Professionals.undo_no_show(back)
  end

  test "a no-show cannot be undone onto a time another session has taken", ctx do
    at = NaiveDateTime.add(NaiveDateTime.utc_now(), -3600) |> NaiveDateTime.truncate(:second)
    appt = paid_appointment(ctx, at)
    {:ok, ns} = Professionals.mark_no_show(appt)

    {:ok, _other} =
      Professionals.create_appointment(%{
        professional_id: ctx.professional.id,
        external_client_name: "Walk-in",
        scheduled_at: at,
        ends_at: NaiveDateTime.add(at, 3600),
        title: "Other",
        status: "accepted"
      })

    assert {:error, %Ecto.Changeset{}} = Professionals.undo_no_show(ns)
    assert Professionals.get_appointment!(appt.id).status == "no_show"
  end

  # ── Nutritionist-initiated cancellation = always a FULL refund ───────────────

  test "nutritionist cancel of a paid booking fully refunds even inside the <4h window", ctx do
    # 1h out would be 0% for a *client* cancel, but the nutritionist cancel is full.
    appt = paid_appointment(ctx, NaiveDateTime.add(NaiveDateTime.utc_now(), 3600))
    assert Professionals.nutritionist_cancellation_fee_cents(appt) == 250

    assert {:ok, cancelled} = Professionals.cancel_appointment_by_professional(appt)
    assert cancelled.status == "cancelled"
    assert_received {:stripe, :refund_payment, {_pi, opts}}
    refute Keyword.has_key?(opts, :amount_cents)
    # The client gets everything back, but our fee is not returned to the nutritionist.
    assert opts[:refund_application_fee] == false
    assert Professionals.get_payment_for_appointment(appt.id).status == "refunded"
  end

  test "nutritionist_cancellation_fee_cents is 0 when nothing was captured", ctx do
    _profile = payable_profile(ctx.professional)
    service = paid_service(ctx.professional)
    {:ok, appt, _url} = request_paid(ctx, service)
    {:ok, _} = Professionals.mark_payment_authorized("cs_test_123", "pi_test_1")

    assert Professionals.nutritionist_cancellation_fee_cents(appt) == 0
  end

  test "nutritionist cancel of an authorized (uncaptured) booking releases the hold", ctx do
    _profile = payable_profile(ctx.professional)
    service = paid_service(ctx.professional)
    {:ok, appt, _url} = request_paid(ctx, service)
    {:ok, _} = Professionals.mark_payment_authorized("cs_test_123", "pi_test_1")

    assert {:ok, _} = Professionals.cancel_appointment_by_professional(appt)
    assert_received {:stripe, :cancel_payment_intent, "pi_test_1"}
    assert Professionals.get_payment_for_appointment(appt.id).status == "canceled"
  end

  # ── Client refund preview (tiered) ──────────────────────────────────────────

  test "client_cancellation_refund_cents returns amount − fee / half / zero by window", ctx do
    full = paid_appointment(ctx, NaiveDateTime.add(NaiveDateTime.utc_now(), 48 * 3600))
    half = paid_appointment(ctx, NaiveDateTime.add(NaiveDateTime.utc_now(), 10 * 3600))
    none = paid_appointment(ctx, NaiveDateTime.add(NaiveDateTime.utc_now(), 3600))

    assert Professionals.client_cancellation_refund_cents(full) == 4750
    assert Professionals.client_cancellation_refund_cents(half) == 2500
    assert Professionals.client_cancellation_refund_cents(none) == 0
  end

  # ── Cancellation rule per nutritionist (D-12) ───────────────────────────────

  alias Mehungry.Professionals.{Appointment, ProfessionalProfile}
  alias Mehungry.Repo

  defp set_policy(%ProfessionalProfile{} = profile, key) do
    {:ok, profile} =
      Professionals.update_professional_profile(profile, %{cancellation_policy: key})

    profile
  end

  # A requested paid booking turned into an accepted, captured one `hours` out.
  defp capture_at(appt, hours) do
    at =
      NaiveDateTime.add(NaiveDateTime.utc_now(), hours * 3600) |> NaiveDateTime.truncate(:second)

    {1, _} =
      Repo.update_all(
        from(a in Appointment, where: a.id == ^appt.id),
        set: [scheduled_at: at, ends_at: NaiveDateTime.add(at, 3600), status: "accepted"]
      )

    payment = Professionals.get_payment_for_appointment(appt.id)

    {:ok, _} =
      payment
      |> Ecto.Changeset.change(status: "paid", stripe_payment_intent_id: "pi_rule_#{appt.id}")
      |> Repo.update()

    Professionals.get_appointment!(appt.id)
  end

  test "a booking keeps the rule it was made under, whatever the nutritionist picks later",
       ctx do
    profile = ctx.professional |> payable_profile() |> set_policy("strict")
    service = paid_service(ctx.professional)

    {:ok, appt, _url} = request_paid(ctx, service, expected_cancellation_policy: "strict")
    assert appt.cancel_full_refund_hours == 48
    assert appt.cancel_half_refund_hours == 12

    set_policy(profile, "flexible")
    appt = capture_at(appt, 30)

    # 30h out: under strict's 48h, over its 12h → half (flexible would give 4700).
    assert Professionals.client_cancellation_refund_cents(appt) == 2500
    assert {:ok, _} = Professionals.cancel_appointment(appt)
    assert_received {:stripe, :refund_payment, {_pi, opts}}
    assert opts[:amount_cents] == 2500
  end

  test "a booking with no stored rule follows the platform rule, not the profile's", ctx do
    ctx.professional |> payable_profile() |> set_policy("strict")
    appt = paid_appointment(ctx, NaiveDateTime.add(NaiveDateTime.utc_now(), 30 * 3600))

    assert is_nil(appt.cancel_full_refund_hours)
    # 30h out under 24h / 4h → everything but the fee.
    assert Professionals.client_cancellation_refund_cents(appt) == 4750
  end

  test "update_appointment/2 cannot change the stored rule", ctx do
    ctx.professional |> payable_profile() |> set_policy("strict")
    service = paid_service(ctx.professional)
    {:ok, appt, _url} = request_paid(ctx, service, expected_cancellation_policy: "strict")

    {:ok, updated} =
      Professionals.update_appointment(appt, %{
        notes: "x",
        cancel_full_refund_hours: 1,
        cancel_half_refund_hours: 0
      })

    assert updated.cancel_full_refund_hours == 48
    assert Repo.reload(appt).cancel_half_refund_hours == 12
  end

  test "a paid booking shown another rule is refused: nothing booked, nothing charged", ctx do
    ctx.professional |> payable_profile() |> set_policy("strict")
    service = paid_service(ctx.professional)

    assert {:error, :cancellation_policy_changed} =
             request_paid(ctx, service, expected_cancellation_policy: "standard")

    assert Repo.aggregate(Appointment, :count) == 0
    assert Repo.aggregate(Mehungry.Professionals.AppointmentPayment, :count) == 0
    refute_received {:stripe, :create_consultation_checkout, _}
  end

  test "a free or request-only booking is never refused for the rule", ctx do
    ctx.professional |> payable_profile() |> set_policy("strict")
    {:ok, intro} = Professionals.set_intro_offered(ctx.professional.id, true)

    assert {:ok, appt} = request_paid(ctx, intro, expected_cancellation_policy: "standard")
    assert appt.cancel_full_refund_hours == 48
  end

  test "an authorized hold is released in full and a nutritionist cancel refunds in full, under strict",
       ctx do
    ctx.professional |> payable_profile() |> set_policy("strict")
    service = paid_service(ctx.professional)

    {:ok, appt, _url} = request_paid(ctx, service, expected_cancellation_policy: "strict")
    {:ok, _} = Professionals.mark_payment_authorized("cs_test_123", "pi_test_1")
    assert Professionals.client_cancellation_refund_cents(appt) == 5000
    assert {:ok, _} = Professionals.cancel_appointment(appt)
    assert_received {:stripe, :cancel_payment_intent, "pi_test_1"}

    paid = paid_appointment(ctx, NaiveDateTime.add(NaiveDateTime.utc_now(), 3600))

    {1, _} =
      Repo.update_all(from(a in Appointment, where: a.id == ^paid.id),
        set: [cancel_full_refund_hours: 48, cancel_half_refund_hours: 12]
      )

    assert {:ok, _} = Professionals.cancel_appointment_by_professional(Repo.reload(paid))
    assert_received {:stripe, :refund_payment, {_pi, opts}}
    refute Keyword.has_key?(opts, :amount_cents)
  end

  test "the profile rule must be one of the three and defaults to standard", ctx do
    profile = payable_profile(ctx.professional)
    assert profile.cancellation_policy == "standard"

    assert {:error, changeset} =
             Professionals.update_professional_profile(profile, %{cancellation_policy: "none"})

    assert %{cancellation_policy: [_]} = errors_on(changeset)
  end
end

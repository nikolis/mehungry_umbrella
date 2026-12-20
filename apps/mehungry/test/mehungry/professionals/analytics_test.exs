defmodule Mehungry.Professionals.AnalyticsTest do
  @moduledoc """
  The Earnings & pipeline aggregates. Payments are created directly (no Stripe
  stub needed) so each test seeds a known revenue picture and asserts the SQL
  roll-ups. Net is always `amount - platform_fee - refunded` over
  `paid`/`partially_refunded`/`refunded` (a full refund leaves the nutritionist
  minus our fee, which is not returned since 2026-12-12). See docs/features/professionals/analytics.md.
  """
  use Mehungry.DataCase, async: false

  import Mehungry.AccountsFixtures

  alias Mehungry.Professionals

  setup do
    %{professional: user_fixture(), client: user_fixture(), client2: user_fixture()}
  end

  # A unique, monotonically increasing per-test slot offset so appointments never
  # collide on the `professional_appointments_active_slot_unique` partial index.
  defp next_slot do
    n = Process.get(:slot_counter, 0)
    Process.put(:slot_counter, n + 1)
    NaiveDateTime.add(NaiveDateTime.utc_now(), (n + 1) * 3600) |> NaiveDateTime.truncate(:second)
  end

  # Create an appointment + its payment row for the given professional/client.
  # `attrs` carries the payment fields plus an optional `:appt_status` /
  # `:scheduled_at` for the appointment side.
  defp make_payment(prof_id, client_id, attrs) do
    appt_status = Map.get(attrs, :appt_status, "accepted")

    sched =
      case Map.get(attrs, :scheduled_at) do
        nil -> next_slot()
        given -> NaiveDateTime.truncate(given, :second)
      end

    {:ok, appt} =
      Professionals.create_appointment(%{
        professional_id: prof_id,
        client_id: client_id,
        scheduled_at: sched,
        ends_at: NaiveDateTime.add(sched, 3600),
        title: "C",
        status: appt_status
      })

    payment_attrs =
      %{
        appointment_id: appt.id,
        professional_id: prof_id,
        client_id: client_id,
        currency: "eur"
      }
      |> Map.merge(
        Map.take(attrs, [
          :amount_cents,
          :platform_fee_cents,
          :refunded_amount_cents,
          :status,
          :authorized_at,
          :captured_at,
          :professional_service_id
        ])
      )

    {:ok, payment} = Professionals.create_appointment_payment(payment_attrs)
    {appt, payment}
  end

  test "net_earnings_cents nets fee + refunds, range-filtered",
       %{professional: p, client: c} do
    make_payment(p.id, c.id, %{
      amount_cents: 5000,
      platform_fee_cents: 250,
      status: "paid",
      captured_at: ~N[2026-01-10 10:00:00]
    })

    make_payment(p.id, c.id, %{
      amount_cents: 2000,
      platform_fee_cents: 100,
      refunded_amount_cents: 1000,
      status: "partially_refunded",
      captured_at: ~N[2026-01-20 10:00:00]
    })

    # Excluded: an uncaptured hold.
    make_payment(p.id, c.id, %{amount_cents: 9999, platform_fee_cents: 500, status: "authorized"})

    # A booking the nutritionist cancelled: the client got everything back, our
    # fee was not returned, so it costs the nutritionist the fee.

    make_payment(p.id, c.id, %{
      amount_cents: 2000,
      platform_fee_cents: 100,
      refunded_amount_cents: 2000,
      status: "refunded",
      captured_at: ~N[2026-01-15 10:00:00]
    })

    # 4750 (5000-250) + 900 (2000-100-1000) - 100 (fee on the cancelled one)
    assert Professionals.net_earnings_cents(p.id, :all) == 5550
    assert Professionals.professional_net_earnings_cents(p.id) == 5550

    assert Professionals.net_earnings_cents(
             p.id,
             {~N[2026-01-01 00:00:00], ~N[2026-01-31 23:59:59]}
           ) == 5550

    assert Professionals.net_earnings_cents(
             p.id,
             {~N[2026-02-01 00:00:00], ~N[2026-02-28 23:59:59]}
           ) == 0
  end

  test "in_flight_cents sums only authorized holds", %{professional: p, client: c} do
    make_payment(p.id, c.id, %{amount_cents: 6000, platform_fee_cents: 300, status: "authorized"})
    make_payment(p.id, c.id, %{amount_cents: 1000, platform_fee_cents: 50, status: "authorized"})
    make_payment(p.id, c.id, %{amount_cents: 5000, platform_fee_cents: 250, status: "paid"})

    assert Professionals.in_flight_cents(p.id) == 7000
  end

  test "count_pending_requests counts only requested appointments", %{professional: p, client: c} do
    base = NaiveDateTime.add(NaiveDateTime.utc_now(), 3600) |> NaiveDateTime.truncate(:second)

    for {status, i} <- Enum.with_index(["requested", "requested", "accepted", "declined"]) do
      sched = NaiveDateTime.add(base, i * 3600)

      {:ok, _} =
        Professionals.create_appointment(%{
          professional_id: p.id,
          client_id: c.id,
          scheduled_at: sched,
          ends_at: NaiveDateTime.add(sched, 1800),
          title: "R",
          status: status
        })
    end

    assert Professionals.count_pending_requests(p.id) == 2
  end

  test "revenue_by_outcome buckets captured / no-show / refunded / released",
       %{professional: p, client: c} do
    # Captured on a completed consult.
    make_payment(p.id, c.id, %{amount_cents: 5000, platform_fee_cents: 250, status: "paid"})
    # Captured but client didn't show → retained, not "captured".
    make_payment(p.id, c.id, %{
      amount_cents: 1000,
      platform_fee_cents: 50,
      status: "paid",
      appt_status: "no_show"
    })

    # Partial refund: 900 stays captured, 1000 counts as refunded.
    make_payment(p.id, c.id, %{
      amount_cents: 2000,
      platform_fee_cents: 100,
      refunded_amount_cents: 1000,
      status: "partially_refunded"
    })

    # Fully refunded.
    make_payment(p.id, c.id, %{
      amount_cents: 2000,
      platform_fee_cents: 100,
      refunded_amount_cents: 2000,
      status: "refunded"
    })

    # Authorized hold that was released (declined/expired) → €0 earned, leakage.
    make_payment(p.id, c.id, %{
      amount_cents: 8000,
      platform_fee_cents: 400,
      status: "canceled",
      authorized_at: ~N[2026-01-01 00:00:00],
      appt_status: "declined"
    })

    o = Professionals.revenue_by_outcome(p.id, :all)
    assert o.captured_cents == 4750 + 900
    assert o.no_show_cents == 950
    assert o.refunded_cents == 1000 + 2000
    assert o.released_cents == 8000
  end

  test "revenue_by_service groups by service, nil service folds to its own row",
       %{professional: p, client: c} do
    {:ok, s1} =
      Professionals.create_service(%{
        professional_id: p.id,
        kind: "session",
        name: "Single session",
        price_cents: 5000,
        currency: "eur",
        duration_minutes: 60
      })

    {:ok, s2} =
      Professionals.create_service(%{
        professional_id: p.id,
        kind: "package",
        name: "4-pack",
        price_cents: 18000,
        currency: "eur",
        duration_minutes: 60
      })

    make_payment(p.id, c.id, %{
      amount_cents: 5000,
      platform_fee_cents: 250,
      status: "paid",
      professional_service_id: s1.id
    })

    make_payment(p.id, c.id, %{
      amount_cents: 18000,
      platform_fee_cents: 900,
      status: "paid",
      professional_service_id: s2.id
    })

    # No service attached → grouped under a nil service id.
    make_payment(p.id, c.id, %{amount_cents: 1000, platform_fee_cents: 50, status: "paid"})

    rows = Professionals.revenue_by_service(p.id, :all)
    # Ordered by net desc: package (17100) > single (4750) > direct (950)
    assert [first | _] = rows
    assert first.name == "4-pack"
    assert first.net_cents == 17100

    by_name = Map.new(rows, &{&1.name, &1.net_cents})
    assert by_name["Single session"] == 4750
    assert Enum.any?(rows, &(is_nil(&1.service_id) and &1.net_cents == 950))
  end

  test "revenue_new_vs_returning splits by lifetime-first capture",
       %{professional: p, client: c, client2: c2} do
    # client c: first capture 4750 (new), then 2850 + 950 (returning)
    make_payment(p.id, c.id, %{
      amount_cents: 5000,
      platform_fee_cents: 250,
      status: "paid",
      captured_at: ~N[2026-01-01 10:00:00]
    })

    make_payment(p.id, c.id, %{
      amount_cents: 3000,
      platform_fee_cents: 150,
      status: "paid",
      captured_at: ~N[2026-01-02 10:00:00]
    })

    make_payment(p.id, c.id, %{
      amount_cents: 1000,
      platform_fee_cents: 50,
      status: "paid",
      captured_at: ~N[2026-01-03 10:00:00]
    })

    # client c2: first capture 3800 (new), then 900 (returning)
    make_payment(p.id, c2.id, %{
      amount_cents: 4000,
      platform_fee_cents: 200,
      status: "paid",
      captured_at: ~N[2026-01-01 11:00:00]
    })

    make_payment(p.id, c2.id, %{
      amount_cents: 2000,
      platform_fee_cents: 100,
      refunded_amount_cents: 1000,
      status: "partially_refunded",
      captured_at: ~N[2026-01-02 11:00:00]
    })

    result = Professionals.revenue_new_vs_returning(p.id, :all)
    assert result.new_cents == 4750 + 3800
    assert result.returning_cents == 2850 + 950 + 900
    # Buckets sum to the all-time net.
    assert result.new_cents + result.returning_cents ==
             Professionals.net_earnings_cents(p.id, :all)
  end

  test "a cancelled first booking does not make the client's first real session 'returning'",
       %{professional: p, client: c} do
    # Client cancelled 24h+ ahead: everything but the fee refunded → net 0.
    make_payment(p.id, c.id, %{
      amount_cents: 5000,
      platform_fee_cents: 300,
      refunded_amount_cents: 4700,
      status: "partially_refunded",
      appt_status: "cancelled",
      captured_at: ~N[2026-01-01 10:00:00]
    })

    # The nutritionist cancelled the next one: client refunded in full, −fee.
    make_payment(p.id, c.id, %{
      amount_cents: 5000,
      platform_fee_cents: 300,
      refunded_amount_cents: 5000,
      status: "refunded",
      appt_status: "cancelled",
      captured_at: ~N[2026-01-02 10:00:00]
    })

    make_payment(p.id, c.id, %{
      amount_cents: 5000,
      platform_fee_cents: 300,
      status: "paid",
      captured_at: ~N[2026-01-03 10:00:00]
    })

    result = Professionals.revenue_new_vs_returning(p.id, :all)
    assert result.new_cents == 4700
    assert result.returning_cents == 0
  end

  test "appointments_per_week counts accepted appointments by week", %{professional: p, client: c} do
    # Anchor mid-week (Monday noon) so all four land in one ISO-week bucket
    # regardless of when the test runs.
    monday = Date.beginning_of_week(Date.utc_today(), :monday)
    base = NaiveDateTime.new!(monday, ~T[12:00:00])

    for {status, i} <- Enum.with_index(["accepted", "accepted", "accepted", "requested"]) do
      sched = NaiveDateTime.add(base, i * 3600)

      {:ok, _} =
        Professionals.create_appointment(%{
          professional_id: p.id,
          client_id: c.id,
          scheduled_at: sched,
          ends_at: NaiveDateTime.add(sched, 1800),
          title: "A",
          status: status
        })
    end

    series = Professionals.appointments_per_week(p.id, 8)
    assert Enum.reduce(series, 0, &(&1.count + &2)) == 3
    assert %{count: 3} = List.last(series)
  end

  test "zero-data returns zeros and empty lists", %{professional: p} do
    assert Professionals.net_earnings_cents(p.id, :all) == 0
    assert Professionals.in_flight_cents(p.id) == 0
    assert Professionals.count_pending_requests(p.id) == 0
    assert Professionals.revenue_per_period(p.id, :all, :month) == []
    assert Professionals.appointments_per_week(p.id, 8) == []
    assert Professionals.revenue_by_service(p.id, :all) == []

    assert Professionals.revenue_by_outcome(p.id, :all) == %{
             captured_cents: 0,
             no_show_cents: 0,
             refunded_cents: 0,
             released_cents: 0
           }

    assert Professionals.revenue_new_vs_returning(p.id, :all) == %{
             new_cents: 0,
             returning_cents: 0
           }
  end

  # ── No-show (outside review C-1) ─────────────────────────────────────────────

  defp practice_paid(prof_id, client_id, amount, offset_hours) do
    at =
      NaiveDateTime.utc_now()
      |> NaiveDateTime.add(-offset_hours * 3600)
      |> NaiveDateTime.truncate(:second)

    {:ok, appt} =
      Professionals.create_appointment(%{
        professional_id: prof_id,
        client_id: client_id,
        scheduled_at: at,
        ends_at: NaiveDateTime.add(at, 1800),
        title: "C",
        status: "accepted"
      })

    {:ok, appt} =
      Professionals.PracticePayments.record(prof_id, appt.id, %{
        "amount" => amount,
        "method" => "cash"
      })

    appt
  end

  test "a practice payment on a no-show counts as no-show retained, not captured",
       %{professional: p, client: c} do
    _kept = practice_paid(p.id, c.id, "50", 2)
    missed = practice_paid(p.id, c.id, "20", 5)
    {:ok, _} = Professionals.mark_no_show(missed)

    o = Professionals.revenue_by_outcome(p.id, :all)
    assert o.captured_cents == 5000
    assert o.no_show_cents == 2000
  end

  test "marking a no-show does not change net earnings", %{professional: p, client: c} do
    at = NaiveDateTime.add(NaiveDateTime.utc_now(), -3 * 3600)

    {card_appt, _payment} =
      make_payment(p.id, c.id, %{
        amount_cents: 5000,
        platform_fee_cents: 250,
        status: "paid",
        scheduled_at: at
      })

    desk = practice_paid(p.id, c.id, "30", 6)
    before = Professionals.net_earnings_cents(p.id, :all)
    assert before == 4750 + 3000

    {:ok, _} = Professionals.mark_no_show(card_appt)
    {:ok, _} = Professionals.mark_no_show(desk)

    assert Professionals.net_earnings_cents(p.id, :all) == before
    assert Professionals.revenue_by_outcome(p.id, :all).no_show_cents == before
  end

  # ── Per-payment list (outside review C-2) ────────────────────────────────────

  describe "list_payments/3" do
    test "lists every earning row with gross, fee, refunded and net; sums to the total",
         %{professional: p, client: c} do
      make_payment(p.id, c.id, %{
        amount_cents: 5000,
        platform_fee_cents: 250,
        status: "paid",
        captured_at: ~N[2026-01-10 10:00:00]
      })

      make_payment(p.id, c.id, %{
        amount_cents: 2000,
        platform_fee_cents: 100,
        refunded_amount_cents: 1000,
        status: "partially_refunded",
        captured_at: ~N[2026-01-20 10:00:00]
      })

      make_payment(p.id, c.id, %{
        amount_cents: 2000,
        platform_fee_cents: 100,
        refunded_amount_cents: 2000,
        status: "refunded",
        captured_at: ~N[2026-01-15 10:00:00]
      })

      desk = practice_paid(p.id, c.id, "30", 2)

      # None of these earn anything, so none is listed.
      for status <- ~w(authorized canceled failed pending disputed) do
        make_payment(p.id, c.id, %{amount_cents: 9999, platform_fee_cents: 500, status: status})
      end

      free = practice_paid(p.id, c.id, "30", 9)
      {:ok, _} = Professionals.PracticePayments.record(p.id, free.id, %{"method" => "free"})

      rows = Professionals.list_payments(p.id, :all)
      assert length(rows) == 4

      # Newest first: the practice payment was recorded just now.
      assert [practice, partial, refunded, paid] = rows

      assert %{
               source: "practice",
               method: "cash",
               status: "paid",
               gross_cents: 3000,
               fee_cents: 0,
               refunded_cents: 0,
               net_cents: 3000,
               currency: "eur"
             } = practice

      assert practice.id == "practice-#{desk.id}"
      assert practice.session_at == desk.scheduled_at
      assert practice.client.id == c.id

      assert %{
               source: "online",
               method: "online",
               status: "partially_refunded",
               gross_cents: 2000,
               fee_cents: 100,
               refunded_cents: 1000,
               net_cents: 900
             } = partial

      assert %{status: "refunded", gross_cents: 2000, refunded_cents: 2000, net_cents: -100} =
               refunded

      assert %{status: "paid", gross_cents: 5000, fee_cents: 250, net_cents: 4750} = paid
      assert paid.ts == ~N[2026-01-10 10:00:00]
      assert %NaiveDateTime{} = paid.session_at

      assert Enum.reduce(rows, 0, &(&1.net_cents + &2)) ==
               Professionals.net_earnings_cents(p.id, :all)

      range = {~N[2026-01-12 00:00:00], ~N[2026-01-31 23:59:59]}
      in_range = Professionals.list_payments(p.id, range)
      assert Enum.map(in_range, & &1.status) == ["partially_refunded", "refunded"]

      assert Enum.reduce(in_range, 0, &(&1.net_cents + &2)) ==
               Professionals.net_earnings_cents(p.id, range)

      assert [^practice] = Professionals.list_payments(p.id, :all, limit: 1)
      assert [^partial, ^refunded] = Professionals.list_payments(p.id, :all, limit: 2, offset: 1)
    end

    test "never another professional's payments; service and external client carried",
         %{professional: p, client: c} do
      other = user_fixture()
      make_payment(other.id, c.id, %{amount_cents: 7000, platform_fee_cents: 350, status: "paid"})
      practice_paid(other.id, c.id, "40", 3)

      {:ok, service} =
        Professionals.create_service(%{
          professional_id: p.id,
          kind: "session",
          name: "Follow-up",
          price_cents: 5000,
          currency: "eur",
          duration_minutes: 60
        })

      make_payment(p.id, c.id, %{
        amount_cents: 5000,
        platform_fee_cents: 250,
        status: "paid",
        professional_service_id: service.id,
        captured_at: ~N[2026-01-10 10:00:00]
      })

      at = NaiveDateTime.utc_now() |> NaiveDateTime.add(-7200) |> NaiveDateTime.truncate(:second)

      {:ok, walk_in} =
        Professionals.create_appointment(%{
          professional_id: p.id,
          external_client_name: "Walk-in Person",
          scheduled_at: at,
          ends_at: NaiveDateTime.add(at, 1800),
          title: "C",
          status: "accepted"
        })

      {:ok, _} =
        Professionals.PracticePayments.record(p.id, walk_in.id, %{
          "amount" => "25",
          "method" => "card"
        })

      assert [external, online] = Professionals.list_payments(p.id, :all)
      assert external.client == nil
      assert external.external_client_name == "Walk-in Person"
      assert external.method == "card"
      assert online.service == %{name: "Follow-up", kind: "session"}
      assert online.external_client_name == nil
    end
  end

  describe "list_client_payments/2" do
    test "only that client's payments, across nutritionists, without fee or net",
         %{professional: p, client: c, client2: c2} do
      other = user_fixture()

      make_payment(p.id, c.id, %{
        amount_cents: 5000,
        platform_fee_cents: 250,
        status: "paid",
        captured_at: ~N[2026-01-10 10:00:00]
      })

      desk = practice_paid(other.id, c.id, "40", 3)
      make_payment(p.id, c2.id, %{amount_cents: 7000, platform_fee_cents: 350, status: "paid"})
      practice_paid(p.id, c2.id, "20", 4)

      # A walk-in with no account, paid at the same practice, belongs to nobody's history.
      at = NaiveDateTime.utc_now() |> NaiveDateTime.add(-7200) |> NaiveDateTime.truncate(:second)

      {:ok, walk_in} =
        Professionals.create_appointment(%{
          professional_id: p.id,
          external_client_name: "Walk-in Person",
          scheduled_at: at,
          ends_at: NaiveDateTime.add(at, 1800),
          title: "C",
          status: "accepted"
        })

      {:ok, _} =
        Professionals.PracticePayments.record(p.id, walk_in.id, %{
          "amount" => "25",
          "method" => "cash"
        })

      assert [practice, online] = Professionals.list_client_payments(c.id)
      assert practice.source == "practice"
      assert practice.professional_id == other.id
      assert practice.gross_cents == 4000
      assert practice.session_at == desk.scheduled_at
      assert online.source == "online"
      assert online.professional_id == p.id
      assert online.gross_cents == 5000

      for row <- [practice, online] do
        refute Map.has_key?(row, :fee_cents)
        refute Map.has_key?(row, :net_cents)
        refute Map.has_key?(row, :fee)
        refute Map.has_key?(row, :net)
      end

      assert [^practice] = Professionals.list_client_payments(c.id, limit: 1)
      assert [^online] = Professionals.list_client_payments(c.id, limit: 1, offset: 1)
      assert Professionals.list_client_payments(user_fixture().id) == []
    end
  end

  test "revenue_per_period buckets on the practice's clock", %{professional: p, client: c} do
    make_payment(p.id, c.id, %{
      amount_cents: 5000,
      platform_fee_cents: 250,
      status: "paid",
      captured_at: ~N[2026-11-30 22:30:00]
    })

    day = fn tz_args ->
      [%{period: period, net_cents: 4750}] =
        apply(Professionals, :revenue_per_period, [p.id, :all | tz_args])

      NaiveDateTime.to_date(period)
    end

    assert day.([:day]) == ~D[2026-11-30]
    assert day.([:day, "Europe/Athens"]) == ~D[2026-12-01]
    assert day.([:month, "Europe/Athens"]) == ~D[2026-12-01]
  end
end

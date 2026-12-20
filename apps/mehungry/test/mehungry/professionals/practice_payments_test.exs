defmodule Mehungry.Professionals.PracticePaymentsTest do
  @moduledoc "Worklist 6-F: payments taken at the practice, and Earnings counting them."
  use Mehungry.DataCase, async: false
  use Oban.Testing, repo: Mehungry.Repo

  import Mehungry.AccountsFixtures

  alias Mehungry.Professionals
  alias Mehungry.ObanWorkers.AppointmentMailerWorker
  alias Mehungry.Professionals.{Appointment, AppointmentPayment, PracticePayments}
  alias Mehungry.Repo

  setup do
    pro = user_fixture()

    {:ok, service} =
      Professionals.create_service(%{
        professional_id: pro.id,
        name: "Follow-up",
        duration_minutes: 45,
        price_cents: 5000
      })

    %{pro: pro, client: user_fixture(), service: service}
  end

  defp session(ctx, attrs) do
    at =
      Map.get(
        attrs,
        :at,
        NaiveDateTime.add(NaiveDateTime.utc_now(:second), -86_400 * Map.get(attrs, :days_ago, 1))
      )

    {:ok, appt} =
      Professionals.create_appointment(
        Map.merge(
          %{
            professional_id: ctx.pro.id,
            client_id: ctx.client.id,
            scheduled_at: at,
            ends_at: NaiveDateTime.add(at, 2700),
            title: "Session",
            status: "accepted",
            professional_service_id: ctx.service.id
          },
          Map.drop(attrs, [:at, :days_ago])
        )
      )

    appt
  end

  describe "amount_cents/1" do
    test "reads amounts as typed in Greek or English" do
      assert PracticePayments.amount_cents("50") == 5000
      assert PracticePayments.amount_cents("50,5") == 5050
      assert PracticePayments.amount_cents("50.50") == 5050
      assert PracticePayments.amount_cents("1.250,00") == 125_000
      assert PracticePayments.amount_cents("1.250") == 125_000
      assert PracticePayments.amount_cents("€ 40") == 4000
      assert PracticePayments.amount_cents("abc") == nil
      assert PracticePayments.amount_cents("") == nil
    end
  end

  describe "recording" do
    test "a payment is recorded on the session; no charge stores 0; it can be cleared", ctx do
      appt = session(ctx, %{})

      assert {:ok, paid} =
               PracticePayments.record(ctx.pro.id, appt.id, %{
                 "amount" => "45,00",
                 "method" => "cash"
               })

      assert paid.practice_amount_cents == 4500
      assert paid.practice_payment_method == "cash"
      assert paid.practice_paid_at

      assert {:ok, cleared} = PracticePayments.clear(ctx.pro.id, appt.id)
      refute cleared.practice_paid_at

      assert {:ok, free} = PracticePayments.record(ctx.pro.id, appt.id, %{"method" => "free"})
      assert free.practice_amount_cents == 0
    end

    test "an amount is needed, the method must be known, and only the owner may record", ctx do
      appt = session(ctx, %{})

      assert {:error, %Ecto.Changeset{}} =
               PracticePayments.record(ctx.pro.id, appt.id, %{"amount" => "", "method" => "cash"})

      assert {:error, %Ecto.Changeset{}} =
               PracticePayments.record(ctx.pro.id, appt.id, %{"amount" => "50", "method" => "iou"})

      assert {:error, :not_found} =
               PracticePayments.record(user_fixture().id, appt.id, %{
                 "amount" => "50",
                 "method" => "cash"
               })
    end

    test "a session paid online can't be recorded again", ctx do
      appt = session(ctx, %{})

      {:ok, _} =
        Professionals.create_appointment_payment(%{
          appointment_id: appt.id,
          professional_id: ctx.pro.id,
          client_id: ctx.client.id,
          amount_cents: 5000,
          platform_fee_cents: 250,
          currency: "eur",
          status: "paid",
          captured_at: NaiveDateTime.utc_now(:second)
        })

      assert {:error, :paid_online} =
               PracticePayments.record(ctx.pro.id, appt.id, %{
                 "amount" => "50",
                 "method" => "cash"
               })

      refute appt.id in Enum.map(PracticePayments.unpaid_sessions(ctx.pro.id), & &1.id)
    end
  end

  test "unpaid sessions: confirmed, already happened, nothing recorded", ctx do
    due = session(ctx, %{days_ago: 2})
    _future = session(ctx, %{at: NaiveDateTime.add(NaiveDateTime.utc_now(:second), 86_400)})
    _requested = session(ctx, %{days_ago: 3, status: "requested"})
    paid = session(ctx, %{days_ago: 4})

    {:ok, _} =
      PracticePayments.record(ctx.pro.id, paid.id, %{"amount" => "50", "method" => "card"})

    assert [%Appointment{id: id} = row] = PracticePayments.unpaid_sessions(ctx.pro.id)
    assert id == due.id
    # The service's price is what it should cost until an amount is recorded.
    assert PracticePayments.expected_cents(row) == 5000
  end

  describe "Earnings counts payments taken at the practice" do
    test "net, by period, by service and new vs returning", ctx do
      first = session(ctx, %{days_ago: 10})
      second = session(ctx, %{days_ago: 3})
      free = session(ctx, %{days_ago: 5})
      external = session(ctx, %{days_ago: 2, client_id: nil, external_client_name: "Walk-in"})

      {:ok, _} =
        PracticePayments.record(ctx.pro.id, first.id, %{"amount" => "50", "method" => "cash"})

      {:ok, _} =
        PracticePayments.record(ctx.pro.id, second.id, %{"amount" => "40", "method" => "card"})

      {:ok, _} = PracticePayments.record(ctx.pro.id, free.id, %{"method" => "free"})

      {:ok, _} =
        PracticePayments.record(ctx.pro.id, external.id, %{
          "amount" => "30",
          "method" => "transfer"
        })

      assert Professionals.net_earnings_cents(ctx.pro.id) == 12_000

      assert [%{name: "Follow-up", net_cents: 12_000}] =
               Professionals.revenue_by_service(ctx.pro.id)

      assert [%{net_cents: 12_000}] = Professionals.revenue_per_period(ctx.pro.id, :all, :month)

      # The account client's first payment and the walk-in are new; the second is returning.
      assert Professionals.revenue_new_vs_returning(ctx.pro.id) ==
               %{new_cents: 8000, returning_cents: 4000}

      assert Professionals.revenue_by_outcome(ctx.pro.id).captured_cents == 12_000

      # Outside the range: nothing.
      long_ago = {~N[2000-01-01 00:00:00], ~N[2000-12-31 00:00:00]}
      assert Professionals.net_earnings_cents(ctx.pro.id, long_ago) == 0
    end
  end

  describe "payment reminder (C-6)" do
    defp online_payment(ctx, appt, status) do
      {:ok, payment} =
        Professionals.create_appointment_payment(%{
          appointment_id: appt.id,
          professional_id: ctx.pro.id,
          client_id: ctx.client.id,
          amount_cents: 5000,
          platform_fee_cents: 250,
          currency: "eur",
          status: status
        })

      payment
    end

    defp stamp(appt), do: Repo.get!(Appointment, appt.id).payment_reminder_sent_at

    defp reminder_jobs,
      do:
        all_enqueued(worker: AppointmentMailerWorker)
        |> Enum.filter(&(&1.args["kind"] == "payment_reminder"))

    test "stamps the session and queues one email to the client", ctx do
      appt = session(ctx, %{})

      assert {:ok, %Appointment{payment_reminder_sent_at: %DateTime{}}} =
               PracticePayments.send_reminder(ctx.pro.id, appt.id)

      assert %DateTime{} = stamp(appt)

      assert_enqueued(
        worker: AppointmentMailerWorker,
        args: %{"kind" => "payment_reminder", "appointment_id" => appt.id}
      )

      assert [%{max_attempts: 5}] = reminder_jobs()

      # It is a message, not a payment: nothing about money changes.
      row = Repo.get!(Appointment, appt.id)

      assert {row.practice_paid_at, row.practice_amount_cents, row.practice_payment_method} ==
               {nil, nil, nil}

      assert Repo.aggregate(AppointmentPayment, :count) == 0
      assert appt.id in Enum.map(PracticePayments.unpaid_sessions(ctx.pro.id), & &1.id)
    end

    test "a second one waits 7 days", ctx do
      appt = session(ctx, %{})
      assert {:ok, _} = PracticePayments.send_reminder(ctx.pro.id, appt.id)

      assert {:error, {:too_soon, %DateTime{}}} =
               PracticePayments.send_reminder(ctx.pro.id, to_string(appt.id))

      assert length(reminder_jobs()) == 1

      old = DateTime.utc_now() |> DateTime.add(-8 * 86_400, :second) |> DateTime.truncate(:second)

      Repo.update_all(from(a in Appointment, where: a.id == ^appt.id),
        set: [payment_reminder_sent_at: old]
      )

      assert {:ok, _} = PracticePayments.send_reminder(ctx.pro.id, appt.id)
      assert length(reminder_jobs()) == 2
      assert DateTime.compare(stamp(appt), old) == :gt
    end

    test "reminder_state/2 tells the row what to show", ctx do
      appt = session(ctx, %{}) |> Repo.preload(:client)
      now = DateTime.utc_now()
      assert PracticePayments.reminder_state(appt, now) == :ready

      sent = DateTime.add(now, -6 * 86_400, :second)

      assert PracticePayments.reminder_state(%{appt | payment_reminder_sent_at: sent}, now) ==
               {:wait, sent}

      older = DateTime.add(now, -7 * 86_400, :second)

      assert PracticePayments.reminder_state(%{appt | payment_reminder_sent_at: older}, now) ==
               :ready
    end

    test "another nutritionist's session is not found, and is left alone", ctx do
      appt = session(ctx, %{})
      other = user_fixture()

      assert {:error, :not_found} = PracticePayments.send_reminder(other.id, appt.id)
      assert {:error, :not_found} = PracticePayments.send_reminder(ctx.pro.id, "nonsense")
      assert reminder_jobs() == []
      refute stamp(appt)
    end

    test "nothing for a paid, future, requested or no-show session", ctx do
      at_practice = session(ctx, %{days_ago: 2})

      {:ok, _} =
        PracticePayments.record(ctx.pro.id, at_practice.id, %{
          "amount" => "50",
          "method" => "cash"
        })

      online =
        for {status, days} <- [{"paid", 3}, {"authorized", 4}, {"partially_refunded", 5}] do
          appt = session(ctx, %{days_ago: days})
          online_payment(ctx, appt, status)
          appt
        end

      future = session(ctx, %{at: NaiveDateTime.add(NaiveDateTime.utc_now(:second), 86_400)})
      requested = session(ctx, %{days_ago: 6, status: "requested"})
      no_show = session(ctx, %{days_ago: 7, status: "no_show"})

      for appt <- [at_practice, future, requested, no_show | online] do
        assert {:error, :not_found} = PracticePayments.send_reminder(ctx.pro.id, appt.id)
        refute stamp(appt)
      end

      assert reminder_jobs() == []
    end

    test "a refunded or disputed card payment: still listed unpaid, no reminder", ctx do
      refunded = session(ctx, %{days_ago: 2})
      disputed = session(ctx, %{days_ago: 3})
      plain = session(ctx, %{days_ago: 4})
      online_payment(ctx, refunded, "refunded")
      online_payment(ctx, disputed, "disputed")

      ids = Enum.map(PracticePayments.unpaid_sessions(ctx.pro.id), & &1.id)
      assert ids == [refunded.id, disputed.id, plain.id]

      assert PracticePayments.refunded_or_disputed_ids(ids) ==
               MapSet.new([refunded.id, disputed.id])

      assert PracticePayments.refunded_or_disputed_ids([]) == MapSet.new()

      for appt <- [refunded, disputed] do
        assert {:error, :not_found} = PracticePayments.send_reminder(ctx.pro.id, appt.id)
        refute PracticePayments.remindable?(appt)
        refute stamp(appt)
      end

      assert PracticePayments.remindable?(plain)
      assert reminder_jobs() == []
    end

    test "a client who can't be emailed gets none, and no stamp", ctx do
      outside = session(ctx, %{client_id: nil, external_client_name: "Anna Walk-in"})

      {:ok, managed} =
        Mehungry.Accounts.create_managed_client(%{
          name: "Paper Client",
          managed_by_professional_id: ctx.pro.id
        })

      no_login = session(ctx, %{days_ago: 2, client_id: managed.id})

      {:ok, invited} =
        Mehungry.Accounts.create_managed_client(%{
          name: "Invited Client",
          email: "invited-#{System.unique_integer([:positive])}@example.com",
          managed_by_professional_id: ctx.pro.id
        })

      unclaimed = session(ctx, %{days_ago: 3, client_id: invited.id})

      fb = user_fixture()

      Repo.update_all(from(u in Mehungry.Accounts.User, where: u.id == ^fb.id),
        set: [email: "#{fb.id}@facebook.user"]
      )

      facebook = session(ctx, %{days_ago: 4, client_id: fb.id})

      for appt <- [outside, no_login, unclaimed, facebook] do
        assert {:error, :no_email} = PracticePayments.send_reminder(ctx.pro.id, appt.id)
        refute stamp(appt)
      end

      assert reminder_jobs() == []
    end
  end
end

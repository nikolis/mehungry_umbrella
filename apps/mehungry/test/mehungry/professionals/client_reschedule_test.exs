defmodule Mehungry.Professionals.ClientRescheduleTest do
  @moduledoc """
  Outside review C-5: a client moves their own upcoming appointment — the rules
  (24 hours before, at most twice, no online payment), the status it lands in,
  who is told, and the 48-hour answer window that restarts.
  """
  use Mehungry.DataCase, async: false
  use Oban.Testing, repo: Mehungry.Repo

  import Mehungry.AccountsFixtures

  alias Mehungry.{Notifications, Professionals, Subscriptions}
  alias Mehungry.ObanWorkers.{AppointmentCalendarSyncWorker, AppointmentMailerWorker}

  alias Mehungry.Professionals.{
    Appointment,
    ClientPackages,
    Holidays,
    PracticePayments,
    TutorClientAssignment
  }

  alias Mehungry.Repo

  setup do
    prev = Application.get_env(:mehungry, :stripe_payment_client)

    Application.put_env(
      :mehungry,
      :stripe_payment_client,
      Mehungry.Billing.StripePaymentClientStub
    )

    Application.put_env(:mehungry, :stripe_stub_pid, self())

    on_exit(fn ->
      if prev,
        do: Application.put_env(:mehungry, :stripe_payment_client, prev),
        else: Application.delete_env(:mehungry, :stripe_payment_client)
    end)

    pro = user_fixture()
    client = user_fixture()

    {:ok, profile} =
      Professionals.create_professional_profile(%{
        user_id: pro.id,
        specialization: "Dietitian",
        timezone: "Etc/UTC"
      })

    {:ok, _} =
      Professionals.replace_availabilities(
        pro.id,
        for(
          dow <- 0..6,
          do: %{day_of_week: dow, start_time: ~T[09:00:00], end_time: ~T[17:00:00]}
        )
      )

    [day, other_day] =
      Stream.iterate(Date.add(Date.utc_today(), 5), &Date.add(&1, 1))
      |> Stream.reject(&Holidays.closed?(&1, "Etc/UTC"))
      |> Enum.take(2)

    %{
      pro: pro,
      client: client,
      profile: profile,
      at: NaiveDateTime.new!(day, ~T[10:00:00]),
      new_at: NaiveDateTime.new!(other_day, ~T[11:00:00]),
      other_day: other_day
    }
  end

  defp appointment(ctx, attrs \\ %{}) do
    at = Map.get(attrs, :scheduled_at, ctx.at)

    {:ok, appt} =
      Professionals.create_appointment(
        Map.merge(
          %{
            professional_id: ctx.pro.id,
            client_id: ctx.client.id,
            scheduled_at: at,
            ends_at: NaiveDateTime.add(at, 3600),
            title: "Follow-up",
            status: "accepted"
          },
          attrs
        )
      )

    appt
  end

  defp move(ctx, appt, new_at \\ nil),
    do: Professionals.reschedule_appointment_by_client(appt, ctx.client.id, new_at || ctx.new_at)

  defp mailer_kinds do
    all_enqueued(worker: AppointmentMailerWorker) |> Enum.map(& &1.args["kind"]) |> Enum.sort()
  end

  describe "the move" do
    test "a confirmed appointment goes back to a request at the new time", ctx do
      appt =
        ctx
        |> appointment()
        |> Ecto.Changeset.change(reminder_sent_at: DateTime.utc_now(:second))
        |> Repo.update!()

      assert Professionals.client_reschedulable?(appt)
      assert Professionals.client_reschedules_left(appt) == 2

      assert {:ok, moved} = move(ctx, appt)
      assert moved.status == "requested"
      assert moved.scheduled_at == ctx.new_at
      assert moved.ends_at == NaiveDateTime.add(ctx.new_at, 3600)
      assert moved.client_reschedule_count == 1
      assert %NaiveDateTime{} = moved.client_rescheduled_at
      assert is_nil(moved.reminder_sent_at)
      assert Professionals.client_reschedules_left(moved) == 1
      # Preloaded for the serializers.
      assert is_nil(moved.payment)

      # The old time is free again.
      day = NaiveDateTime.to_date(ctx.at)
      assert ctx.at in Professionals.available_slots(ctx.pro.id, day, day)
    end

    test "a client who may book instantly stays confirmed and gets a fresh invite", ctx do
      {:ok, _} =
        Professionals.update_professional_profile(ctx.profile, %{instant_booking_returning: true})

      Repo.insert!(%TutorClientAssignment{professional_id: ctx.pro.id, client_id: ctx.client.id})
      appt = appointment(ctx)

      assert Professionals.client_move_stays_confirmed?(appt)
      assert {:ok, %{status: "accepted"}} = move(ctx, appt)
      assert mailer_kinds() == ["accepted", "rescheduled_by_client"]
    end

    test "a pending request stays pending, even for an instant-booking client", ctx do
      {:ok, _} =
        Professionals.update_professional_profile(ctx.profile, %{instant_booking_returning: true})

      Repo.insert!(%TutorClientAssignment{professional_id: ctx.pro.id, client_id: ctx.client.id})
      appt = appointment(ctx, %{status: "requested"})

      refute Professionals.client_move_stays_confirmed?(appt)
      assert {:ok, %{status: "requested", client_reschedule_count: 1}} = move(ctx, appt)
      assert mailer_kinds() == ["rescheduled_by_client"]
    end

    test "the nutritionist is told: notification, email job, open schedule", ctx do
      appt = appointment(ctx)
      Phoenix.PubSub.subscribe(Mehungry.PubSub, Professionals.bookings_topic(ctx.pro.id))

      assert {:ok, moved} = move(ctx, appt)

      assert [n] = Notifications.list(ctx.pro.id)
      assert n.type == "appointment_rescheduled"
      assert n.actor_id == ctx.client.id
      assert n.subject_id == moved.id
      assert n.data["role"] == "professional"
      assert n.data["scheduled_at"] == NaiveDateTime.to_iso8601(ctx.new_at) <> "Z"
      assert n.data["previous_scheduled_at"] == NaiveDateTime.to_iso8601(ctx.at) <> "Z"
      # Nothing for the client: they made the move.
      assert Notifications.list(ctx.client.id) == []

      assert [job] = all_enqueued(worker: AppointmentMailerWorker)
      assert job.args["kind"] == "rescheduled_by_client"
      assert job.args["previous_at"] == NaiveDateTime.to_iso8601(ctx.at)
      assert job.args["cta_url"] =~ "/nutritionist/appointments"
      assert job.max_attempts == 5

      pro_id = ctx.pro.id
      assert_received {:bookings_changed, ^pro_id}
    end

    test "a synced Google event is patched, never deleted; none without one", ctx do
      plain = appointment(ctx)
      assert {:ok, _} = move(ctx, plain)
      assert all_enqueued(worker: AppointmentCalendarSyncWorker) == []

      synced =
        ctx
        |> appointment(%{
          scheduled_at: NaiveDateTime.add(ctx.at, 2 * 3600),
          google_event_id: "evt_1"
        })

      assert {:ok, _} = move(ctx, synced, NaiveDateTime.add(ctx.new_at, 2 * 3600))

      assert [job] = all_enqueued(worker: AppointmentCalendarSyncWorker)
      assert job.args["action"] == "upsert"
      assert job.args["appointment_id"] == synced.id
    end
  end

  describe "when it is refused" do
    test "less than 24 hours before; exactly 24 hours is allowed", ctx do
      soon = NaiveDateTime.add(NaiveDateTime.utc_now(:second), 24 * 3600 - 60)
      late = appointment(ctx, %{scheduled_at: soon})

      assert Professionals.client_reschedule_check(late) == {:error, :too_late}
      assert move(ctx, late) == {:error, :too_late}

      edge = %Appointment{
        late
        | scheduled_at: NaiveDateTime.add(NaiveDateTime.utc_now(:second), 24 * 3600 + 2)
      }

      assert Professionals.client_reschedule_check(edge) == :ok

      past = %Appointment{late | scheduled_at: ~N[2020-01-01 10:00:00]}
      assert Professionals.client_reschedule_check(past) == {:error, :too_late}
    end

    test "a third move", ctx do
      appt = appointment(ctx, %{status: "requested"})
      assert {:ok, once} = move(ctx, appt)
      assert {:ok, twice} = move(ctx, once, NaiveDateTime.add(ctx.new_at, 3600))
      assert twice.client_reschedule_count == 2
      assert Professionals.client_reschedules_left(twice) == 0

      assert move(ctx, twice, NaiveDateTime.add(ctx.new_at, 2 * 3600)) ==
               {:error, :reschedule_limit_reached}

      # A stale copy can't get round the limit: the row is read again.
      assert move(ctx, appt, NaiveDateTime.add(ctx.new_at, 2 * 3600)) ==
               {:error, :reschedule_limit_reached}
    end

    test "an appointment with an online payment, whatever its state", ctx do
      for {status, i} <- Enum.with_index(~w(pending authorized paid)) do
        appt = appointment(ctx, %{scheduled_at: NaiveDateTime.add(ctx.at, i * 3600)})

        {:ok, payment} =
          Professionals.create_appointment_payment(%{
            appointment_id: appt.id,
            amount_cents: 5000,
            currency: "eur",
            platform_fee_cents: 250,
            status: status,
            stripe_payment_intent_id: "pi_#{appt.id}"
          })

        assert Professionals.client_reschedule_check(appt) == {:error, :card_payment}
        # …and with the payment preloaded (the hub's list), with no query.
        assert Professionals.client_reschedule_check(Repo.preload(appt, :payment)) ==
                 {:error, :card_payment}

        assert move(ctx, appt) == {:error, :card_payment}
        assert Repo.get!(Appointment, appt.id).scheduled_at == appt.scheduled_at
        assert Repo.reload!(payment).status == status
      end

      # No money moved.
      refute_received {:stripe, _, _}
      assert all_enqueued(worker: AppointmentMailerWorker) == []
    end

    test "a time that is not free", ctx do
      appt = appointment(ctx)

      # Taken by someone else.
      other = user_fixture()
      taken = NaiveDateTime.add(ctx.new_at, 3600)

      {:ok, _} =
        Professionals.create_appointment(%{
          professional_id: ctx.pro.id,
          client_id: other.id,
          scheduled_at: taken,
          ends_at: NaiveDateTime.add(taken, 3600),
          title: "Other",
          status: "accepted"
        })

      assert move(ctx, appt, taken) == {:error, :slot_unavailable}

      # Busy in the nutritionist's Google Calendar.
      busy = NaiveDateTime.add(ctx.new_at, 2 * 3600)

      {:ok, 1} =
        Professionals.replace_calendar_busy(ctx.pro.id, [
          %{
            starts_at: DateTime.from_naive!(busy, "Etc/UTC"),
            ends_at: DateTime.from_naive!(NaiveDateTime.add(busy, 3600), "Etc/UTC")
          }
        ])

      assert move(ctx, appt, busy) == {:error, :slot_unavailable}

      # Outside the opening hours.
      assert move(ctx, appt, NaiveDateTime.new!(ctx.other_day, ~T[20:00:00])) ==
               {:error, :slot_unavailable}

      # A day off.
      {:ok, _} =
        Professionals.create_blocked_date(ctx.pro.id, %{
          starts_on: ctx.other_day,
          ends_on: ctx.other_day
        })

      assert move(ctx, appt) == {:error, :slot_unavailable}

      assert Repo.get!(Appointment, appt.id).client_reschedule_count == 0
    end

    test "the same time is no move and uses none up", ctx do
      appt = appointment(ctx)
      assert move(ctx, appt, ctx.at) == {:error, :slot_unavailable}

      reloaded = Repo.get!(Appointment, appt.id)
      assert reloaded.client_reschedule_count == 0
      assert reloaded.status == "accepted"
    end

    test "someone else's appointment", ctx do
      appt = appointment(ctx)
      stranger = user_fixture()

      assert Professionals.reschedule_appointment_by_client(appt, stranger.id, ctx.new_at) ==
               {:error, :not_found}

      assert Repo.get!(Appointment, appt.id).scheduled_at == ctx.at
    end

    test "one that is over, cancelled, or has no platform client", ctx do
      for {status, i} <- Enum.with_index(~w(declined cancelled no_show)) do
        appt =
          appointment(ctx, %{status: status, scheduled_at: NaiveDateTime.add(ctx.at, i * 3600)})

        assert Professionals.client_reschedule_check(appt) == {:error, :not_reschedulable}
        assert move(ctx, appt) == {:error, :not_reschedulable}
      end

      external =
        appointment(ctx, %{
          client_id: nil,
          external_client_name: "Walk-in",
          scheduled_at: NaiveDateTime.add(ctx.at, 5 * 3600)
        })

      assert Professionals.client_reschedule_check(external) == {:error, :not_reschedulable}

      assert Professionals.reschedule_appointment_by_client(external, ctx.client.id, ctx.new_at) ==
               {:error, :not_found}
    end

    test "a nutritionist whose subscription lapsed", ctx do
      appt = appointment(ctx)

      {:ok, _} =
        Subscriptions.upsert_subscription(ctx.pro.id, %{tier: "free", status: "canceled"})

      assert move(ctx, appt) == {:error, :not_reschedulable}
    end
  end

  describe "the answer window" do
    defp age(appt, field, hours) do
      at = NaiveDateTime.add(NaiveDateTime.utc_now(:second), -hours * 3600)
      appt |> Ecto.Changeset.change([{field, at}]) |> Repo.update!()
    end

    test "restarts at the move: an old booking is not expired at once", ctx do
      appt = ctx |> appointment() |> age(:inserted_at, 200)
      assert {:ok, moved} = move(ctx, appt)
      assert moved.status == "requested"

      assert Professionals.expire_unanswered_requests() == []
      assert Repo.get!(Appointment, moved.id).status == "requested"

      age(moved, :client_rescheduled_at, 49)
      assert [%{id: id}] = Professionals.expire_unanswered_requests()
      assert id == moved.id
      assert Repo.get!(Appointment, moved.id).status == "declined"
    end

    test "a request that was never moved still expires on its booking time", ctx do
      appt = ctx |> appointment(%{status: "requested"}) |> age(:inserted_at, 49)

      assert [%{id: id}] = Professionals.expire_unanswered_requests()
      assert id == appt.id
    end
  end

  describe "afterwards" do
    test "the nutritionist accepts or declines the new time as any request", ctx do
      assert {:ok, moved} = move(ctx, appointment(ctx))

      assert {:ok, %{status: "accepted", scheduled_at: at}} =
               Professionals.accept_appointment(moved)

      assert at == ctx.new_at

      second = appointment(ctx, %{scheduled_at: NaiveDateTime.add(ctx.at, 3600)})
      assert {:ok, moved} = move(ctx, second, NaiveDateTime.add(ctx.new_at, 3600))
      assert {:ok, %{status: "declined"}} = Professionals.decline_appointment(moved)

      refute_received {:stripe, _, _}
    end

    test "a session counted against a package is not 'booked' until accepted again", ctx do
      Repo.insert!(%TutorClientAssignment{professional_id: ctx.pro.id, client_id: ctx.client.id})

      {:ok, package} =
        Professionals.create_service(%{
          professional_id: ctx.pro.id,
          kind: "package",
          name: "Three sessions",
          duration_minutes: 60,
          price_cents: 12_000,
          session_count: 3
        })

      bought = ~N[2025-01-10 10:00:00]

      purchase =
        appointment(ctx, %{scheduled_at: bought, professional_service_id: package.id})

      {:ok, _} =
        PracticePayments.record(ctx.pro.id, purchase.id, %{"amount" => "120", "method" => "cash"})

      session = appointment(ctx)
      assert {:ok, _} = ClientPackages.draw(ctx.pro.id, session.id)
      assert [%{used: 1, booked: 1, left: 1}] = ClientPackages.balances(ctx.pro.id, ctx.client.id)

      assert {:ok, moved} = move(ctx, Repo.get!(Appointment, session.id))
      assert moved.status == "requested"
      assert [%{used: 1, booked: 0, left: 2}] = ClientPackages.balances(ctx.pro.id, ctx.client.id)

      assert {:ok, _} = Professionals.accept_appointment(moved)
      assert [%{used: 1, booked: 1, left: 1}] = ClientPackages.balances(ctx.pro.id, ctx.client.id)
    end
  end
end

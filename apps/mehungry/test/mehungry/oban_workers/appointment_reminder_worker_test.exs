defmodule Mehungry.ObanWorkers.AppointmentReminderWorkerTest do
  @moduledoc """
  Both sides of a confirmed appointment are reminded once, about a day ahead:
  a notification and an email each. Not for appointments further out, already
  reminded, cancelled or still requested; moving an appointment re-arms it.
  """
  use Mehungry.DataCase, async: true
  use Oban.Testing, repo: Mehungry.Repo

  import Mehungry.AccountsFixtures
  import Swoosh.TestAssertions

  alias Mehungry.{Notifications, Professionals, Repo}
  alias Mehungry.ObanWorkers.AppointmentReminderWorker
  alias Mehungry.Professionals.Appointment

  setup do
    professional = user_fixture()
    client = user_fixture()
    client = Repo.update!(Ecto.Changeset.change(client, name: "Rena Client"))

    {:ok, _} =
      Professionals.create_professional_profile(%{
        user_id: professional.id,
        display_name: "Dr. Remind",
        specialization: "Clinical",
        city: "Athens",
        bio: "Experienced clinical dietitian helping clients eat well."
      })

    %{professional: professional, client: client}
  end

  defp in_hours(h),
    do: NaiveDateTime.utc_now() |> NaiveDateTime.truncate(:second) |> NaiveDateTime.add(h * 3600)

  defp appointment(ctx, hours, attrs \\ %{}) do
    Repo.insert!(
      struct(
        %Appointment{
          professional_id: ctx.professional.id,
          client_id: ctx.client.id,
          scheduled_at: in_hours(hours),
          ends_at: in_hours(hours + 1),
          title: "Follow-up",
          status: "accepted"
        },
        attrs
      )
    )
  end

  defp types(user), do: user.id |> Notifications.list() |> Enum.map(& &1.type)

  defp sent_to do
    Stream.repeatedly(fn ->
      receive do
        {:email, email} -> email
      after
        0 -> nil
      end
    end)
    |> Enum.take_while(& &1)
  end

  test "reminds both sides of a confirmed appointment within a day, once", ctx do
    appt = appointment(ctx, 20, %{meeting_url: "https://meet.example.com/r"})

    assert :ok = perform_job(AppointmentReminderWorker, %{})

    assert types(ctx.client) == ["appointment_reminder"]
    assert types(ctx.professional) == ["appointment_reminder"]

    [client_n] = Notifications.list(ctx.client.id)
    assert client_n.subject_id == appt.id
    assert client_n.data["other_name"] == "Dr. Remind"
    assert client_n.data["role"] == "client"
    # No timezone on the profile → the key is left out (the app uses the device zone).
    refute Map.has_key?(client_n.data, "timezone")

    [pro_n] = Notifications.list(ctx.professional.id)
    assert pro_n.data["other_name"] == "Rena Client"
    assert pro_n.data["role"] == "professional"

    emails = sent_to()
    assert length(emails) == 2

    by_to = Map.new(emails, fn e -> {e.to |> hd() |> elem(1), e} end)
    client_email = by_to[ctx.client.email]
    pro_email = by_to[ctx.professional.email]

    assert client_email.subject =~ "Dr. Remind"
    assert client_email.text_body =~ "https://meet.example.com/r"
    assert client_email.text_body =~ "/en/my-nutritionist"
    assert pro_email.subject =~ "Rena Client"
    assert pro_email.text_body =~ "/nutritionist/appointments"

    assert Repo.reload!(appt).reminder_sent_at

    # A second run sends nothing more.
    assert :ok = perform_job(AppointmentReminderWorker, %{})
    assert sent_to() == []
    assert types(ctx.client) == ["appointment_reminder"]
  end

  test "both sides' reminders carry the nutritionist's timezone", ctx do
    {:ok, _} =
      ctx.professional.id
      |> Professionals.get_professional_profile()
      |> Professionals.update_professional_profile(%{timezone: "Europe/Athens"})

    appointment(ctx, 20)
    assert :ok = perform_job(AppointmentReminderWorker, %{})
    _ = sent_to()

    for user <- [ctx.client, ctx.professional] do
      assert [n] = Notifications.list(user.id)
      assert n.data["timezone"] == "Europe/Athens"
    end
  end

  test "skips appointments further out, past, requested, cancelled or with an external client",
       ctx do
    appointment(ctx, 30)
    appointment(ctx, -2)
    appointment(ctx, 5, %{status: "requested"})
    appointment(ctx, 6, %{status: "cancelled"})
    appointment(ctx, 7, %{client_id: nil, external_client_name: "Walk-in"})

    assert :ok = perform_job(AppointmentReminderWorker, %{})

    refute_email_sent()
    assert types(ctx.client) == []
    assert types(ctx.professional) == []
  end

  test "a reminder is claimed by one run only", ctx do
    appt = appointment(ctx, 10)

    assert Professionals.claim_appointment_reminder(appt)
    refute Professionals.claim_appointment_reminder(appt)

    # Already claimed elsewhere → this run sends nothing.
    assert :ok = perform_job(AppointmentReminderWorker, %{})
    refute_email_sent()
  end

  test "moving an appointment re-arms its reminder for the new time", ctx do
    appt = appointment(ctx, 10)
    assert :ok = perform_job(AppointmentReminderWorker, %{})
    _ = sent_to()

    {:ok, moved} =
      Professionals.update_appointment(Repo.reload!(appt), %{
        scheduled_at: in_hours(12),
        ends_at: in_hours(13)
      })

    assert is_nil(moved.reminder_sent_at)
    # (The move itself sent the "rescheduled" notice — drop it.)
    Oban.drain_queue(queue: :mailers)
    _ = sent_to()

    assert :ok = perform_job(AppointmentReminderWorker, %{})
    assert length(sent_to()) == 2

    # Editing anything else does not re-arm it.
    {:ok, edited} = Professionals.update_appointment(Repo.reload!(moved), %{notes: "Bring diary"})
    assert edited.reminder_sent_at
  end

  test "a placeholder address gets the notification but no email", ctx do
    fb = user_fixture(%{email: "999@facebook.user"})
    appointment(ctx, 8, %{client_id: fb.id})

    assert :ok = perform_job(AppointmentReminderWorker, %{})

    assert types(fb) == ["appointment_reminder"]
    emails = sent_to()
    assert Enum.map(emails, fn e -> e.to |> hd() |> elem(1) end) == [ctx.professional.email]
  end

  test "is scheduled hourly" do
    crontab = Application.get_env(:mehungry, Oban)[:plugins] |> crontab()
    assert {"20 * * * *", AppointmentReminderWorker} in crontab
  end

  defp crontab(plugins) when is_list(plugins) do
    Enum.find_value(plugins, [], fn
      {Oban.Plugins.Cron, opts} -> opts[:crontab]
      _ -> nil
    end)
  end

  defp crontab(_), do: []
end

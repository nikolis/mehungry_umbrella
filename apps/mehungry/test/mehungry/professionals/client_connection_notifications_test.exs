defmodule Mehungry.Professionals.ClientConnectionNotificationsTest do
  @moduledoc """
  The other side must hear about what one side does, even with the app closed:
  an invitation, a message, and a moved appointment each leave a notification
  (inbox + phone) and queue an email. Triggered in the context, so every client
  (LiveView, REST, mobile) fires them.
  """
  use Mehungry.DataCase, async: true
  use Oban.Testing, repo: Mehungry.Repo

  import Mehungry.AccountsFixtures
  import Swoosh.TestAssertions

  alias Mehungry.{Notifications, Professionals, Repo}
  alias Mehungry.ObanWorkers.{AppointmentMailerWorker, ClientConnectionMailerWorker}
  alias Mehungry.Professionals.{Appointment, TutorClientAssignment}

  setup do
    professional = user_fixture()
    client = user_fixture()

    {:ok, _} =
      Professionals.create_professional_profile(%{
        user_id: professional.id,
        display_name: "Dr. Notify",
        specialization: "Clinical",
        city: "Athens",
        bio: "Experienced clinical dietitian helping clients eat well."
      })

    %{professional: professional, client: client}
  end

  defp connect(%{professional: professional, client: client}) do
    Repo.insert!(%TutorClientAssignment{professional_id: professional.id, client_id: client.id})
    :ok
  end

  defp types(user), do: user.id |> Notifications.list() |> Enum.map(& &1.type)

  describe "invitation" do
    test "notifies the client and emails them a link to answer", ctx do
      {:ok, inv} = Professionals.invite_client_by_id(ctx.professional.id, ctx.client.id, "Hello!")

      assert [n] = Notifications.list(ctx.client.id)
      assert n.type == "invitation"
      assert n.actor_id == ctx.professional.id
      assert n.data["invitation_id"] == inv.id
      assert n.data["professional_name"] == "Dr. Notify"

      assert_enqueued(
        worker: ClientConnectionMailerWorker,
        args: %{"kind" => "invitation", "invitation_id" => inv.id}
      )

      assert %{failure: 0} = Oban.drain_queue(queue: :mailers)

      assert_email_sent(fn email ->
        assert [{_, to}] = email.to
        assert to == ctx.client.email
        assert email.subject =~ "Dr. Notify"
        assert email.text_body =~ "Hello!"
        assert email.text_body =~ "/en/my-nutritionist"
      end)
    end

    test "inviting by email goes through the same path", ctx do
      {:ok, _inv} = Professionals.invite_client(ctx.professional.id, ctx.client.email)
      assert types(ctx.client) == ["invitation"]
    end

    test "a refused invite (already invited) notifies nobody twice", ctx do
      {:ok, _} = Professionals.invite_client_by_id(ctx.professional.id, ctx.client.id)

      assert {:error, :already_invited} =
               Professionals.invite_client_by_id(ctx.professional.id, ctx.client.id)

      assert types(ctx.client) == ["invitation"]
      assert [_one] = all_enqueued(worker: ClientConnectionMailerWorker)
    end

    test "no email once the invitation is no longer pending", ctx do
      {:ok, inv} = Professionals.invite_client_by_id(ctx.professional.id, ctx.client.id)
      {:ok, _} = Professionals.accept_invitation(inv.id, ctx.client.id)

      Oban.drain_queue(queue: :mailers)
      refute_email_sent()
    end

    test "a placeholder address (Facebook login) gets the notification but no email", ctx do
      fb = user_fixture(%{email: "12345@facebook.user"})
      {:ok, _} = Professionals.invite_client_by_id(ctx.professional.id, fb.id)

      assert types(fb) == ["invitation"]
      Oban.drain_queue(queue: :mailers)
      refute_email_sent()
    end
  end

  describe "message" do
    setup :connect

    test "notifies the recipient; a run of messages is one unread entry and one email", ctx do
      %{professional: pro, client: client} = ctx

      {:ok, first} = Professionals.send_message(pro.id, client.id, pro.id, "Welcome")
      {:ok, _second} = Professionals.send_message(pro.id, client.id, pro.id, "One more thing")

      assert [n] = Notifications.list(client.id)
      assert n.type == "message"
      assert n.actor_id == pro.id
      assert n.data == %{"professional_id" => pro.id, "client_id" => client.id}
      # The sender is never notified of their own message.
      assert Notifications.list(pro.id) == []

      assert [job] = all_enqueued(worker: ClientConnectionMailerWorker)
      assert job.args == %{"kind" => "message", "message_id" => first.id}
      # Held back, so someone reading the thread right now is not emailed.
      assert DateTime.compare(job.scheduled_at, DateTime.utc_now()) == :gt

      assert :ok = perform_job(ClientConnectionMailerWorker, job.args)

      assert_email_sent(fn email ->
        assert [{_, to}] = email.to
        assert to == client.email
        assert email.subject =~ "Dr. Notify"
        # The message text may hold health details — never in the email.
        refute email.text_body =~ "Welcome"
        assert email.text_body =~ "/en/my-nutritionist#messages"
      end)
    end

    test "a client's message reaches the nutritionist, linking to that client's file", ctx do
      %{professional: pro, client: client} = ctx

      {:ok, message} = Professionals.send_message(pro.id, client.id, client.id, "A question")

      assert types(pro) == ["message"]

      assert :ok =
               perform_job(ClientConnectionMailerWorker, %{
                 "kind" => "message",
                 "message_id" => message.id
               })

      assert_email_sent(fn email ->
        assert [{_, to}] = email.to
        assert to == pro.email
        assert email.text_body =~ "/nutritionist/clients/#{client.id}?tab=messages"
      end)
    end

    test "no email when the message was read before the delay ran out", ctx do
      %{professional: pro, client: client} = ctx

      {:ok, message} = Professionals.send_message(pro.id, client.id, pro.id, "Welcome")
      Professionals.mark_thread_read(pro.id, client.id, client.id)

      assert :ok =
               perform_job(ClientConnectionMailerWorker, %{
                 "kind" => "message",
                 "message_id" => message.id
               })

      refute_email_sent()
    end

    test "reading the thread marks its message notification read, for either side", ctx do
      %{professional: pro, client: client} = ctx

      {:ok, _} = Professionals.send_message(pro.id, client.id, pro.id, "Welcome")
      {:ok, _} = Professionals.send_message(pro.id, client.id, client.id, "Hi!")
      {:ok, _} = Notifications.create(client.id, "follow", actor_id: pro.id)

      assert Notifications.unread_count(client.id) == 2
      assert Notifications.unread_count(pro.id) == 1

      Professionals.mark_thread_read(pro.id, client.id, client.id)

      # Only the thread's message row — the follow stays unread.
      assert [%{type: "follow"}] =
               client.id |> Notifications.list() |> Enum.filter(&is_nil(&1.read_at))

      # The other side's notification is untouched until they read.
      assert Notifications.unread_count(pro.id) == 1
      Professionals.mark_thread_read(pro.id, client.id, pro.id)
      assert Notifications.unread_count(pro.id) == 0
    end

    test "after reading the thread (inbox unopened), the next message notifies again", ctx do
      %{professional: pro, client: client} = ctx

      {:ok, _} = Professionals.send_message(pro.id, client.id, pro.id, "Welcome")
      Professionals.mark_thread_read(pro.id, client.id, client.id)
      {:ok, _} = Professionals.send_message(pro.id, client.id, pro.id, "Next week?")

      assert types(client) == ["message", "message"]
      assert Notifications.unread_count(client.id) == 1
    end

    test "after the thread is read, the next message notifies and emails again", ctx do
      %{professional: pro, client: client} = ctx

      {:ok, _} = Professionals.send_message(pro.id, client.id, pro.id, "Welcome")
      Professionals.mark_thread_read(pro.id, client.id, client.id)
      Notifications.mark_all_read(client.id)

      {:ok, _} = Professionals.send_message(pro.id, client.id, pro.id, "Next week?")

      assert types(client) == ["message", "message"]
      assert [_, _] = all_enqueued(worker: ClientConnectionMailerWorker)
    end
  end

  describe "moved appointment" do
    setup :connect

    defp appointment(ctx, attrs \\ %{}) do
      Repo.insert!(
        struct(
          %Appointment{
            professional_id: ctx.professional.id,
            client_id: ctx.client.id,
            scheduled_at: ~N[2099-04-01 10:00:00],
            ends_at: ~N[2099-04-01 11:00:00],
            title: "Follow-up",
            status: "accepted"
          },
          attrs
        )
      )
    end

    test "moving a confirmed appointment notifies the client with a new invite", ctx do
      appt = appointment(ctx)

      {:ok, moved} =
        Professionals.update_appointment(appt, %{
          scheduled_at: ~N[2099-04-02 12:00:00],
          ends_at: ~N[2099-04-02 13:00:00]
        })

      assert [n] = Notifications.list(ctx.client.id)
      assert n.type == "appointment_rescheduled"
      assert n.subject_id == moved.id
      assert n.data["scheduled_at"] == "2099-04-02T12:00:00Z"
      assert n.data["role"] == "client"
      refute Map.has_key?(n.data, "timezone")

      assert_enqueued(
        worker: AppointmentMailerWorker,
        args: %{"kind" => "rescheduled", "appointment_id" => moved.id}
      )

      assert %{failure: 0} = Oban.drain_queue(queue: :mailers)

      assert_email_sent(fn email ->
        assert [{_, to}] = email.to
        assert to == ctx.client.email
        assert email.subject =~ "moved"
        assert email.text_body =~ "Dr. Notify"
        assert [%{filename: "appointment.ics"}] = email.attachments
      end)
    end

    test "editing anything but the time stays quiet", ctx do
      appt = appointment(ctx)
      {:ok, _} = Professionals.update_appointment(appt, %{title: "Renamed", notes: "Bring diary"})

      assert Notifications.list(ctx.client.id) == []
      refute_enqueued(worker: AppointmentMailerWorker)
    end

    test "a request that is still pending, or an external client, is not notified", ctx do
      pending = appointment(ctx, %{status: "requested"})

      {:ok, _} =
        Professionals.update_appointment(pending, %{scheduled_at: ~N[2099-04-03 10:00:00]})

      external =
        appointment(ctx, %{
          client_id: nil,
          external_client_name: "Walk-in",
          scheduled_at: ~N[2099-05-01 10:00:00],
          ends_at: ~N[2099-05-01 11:00:00]
        })

      {:ok, _} =
        Professionals.update_appointment(external, %{scheduled_at: ~N[2099-05-02 10:00:00]})

      assert Notifications.list(ctx.client.id) == []
      refute_enqueued(worker: AppointmentMailerWorker)
    end
  end

  test "a client with no login is not emailed about their appointment (5-D)", ctx do
    {:ok, %{user: managed}} = Professionals.create_managed_client(ctx.professional.id, "Liam")
    at = NaiveDateTime.utc_now() |> NaiveDateTime.add(86_400) |> NaiveDateTime.truncate(:second)

    appt =
      Repo.insert!(%Appointment{
        professional_id: ctx.professional.id,
        client_id: managed.id,
        scheduled_at: at,
        ends_at: NaiveDateTime.add(at, 3600),
        title: "Check-in",
        status: "accepted"
      })

    for kind <- ~w(accepted rescheduled cancelled_by_professional) do
      :ok = perform_job(AppointmentMailerWorker, %{"kind" => kind, "appointment_id" => appt.id})
    end

    assert_no_email_sent()
  end
end

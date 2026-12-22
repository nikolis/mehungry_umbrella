defmodule Mehungry.ObanWorkers.FollowUpRemindersWorkerTest do
  @moduledoc """
  Outside review D-7: the hourly sweep emails what the nutritionist turned on —
  visit-note reminders grouped per nutritionist, the client logging nudge in the
  client's language, the monthly quiet-clients list — once each, by email only.
  """
  use Mehungry.DataCase, async: true
  use Oban.Testing, repo: Mehungry.Repo

  import Mehungry.AccountsFixtures
  import Swoosh.TestAssertions

  alias Mehungry.{Accounts, Notifications, Professionals, Repo, Subscriptions}
  alias Mehungry.ObanWorkers.{FollowUpRemindersWorker, PushNotificationWorker}
  alias Mehungry.Professionals.{Appointment, TutorClientAssignment}

  @now "2026-12-15T10:00:00"
  @night "2026-12-15T22:00:00"

  setup do
    pro = user_fixture()
    client = Repo.update!(Ecto.Changeset.change(user_fixture(), name: "Rena Client"))
    {:ok, _} = Subscriptions.upsert_subscription(pro.id, %{tier: "pro", status: "active"})

    {:ok, profile} =
      Professionals.create_professional_profile(%{
        user_id: pro.id,
        display_name: "Dr. Follow",
        specialization: "Clinical"
      })

    Repo.insert!(%TutorClientAssignment{
      professional_id: pro.id,
      client_id: client.id,
      inserted_at: ~N[2026-01-01 09:00:00],
      updated_at: ~N[2026-01-01 09:00:00]
    })

    # The logging nudge goes only to a client who gave health-data consent.
    consent(client)

    %{pro: pro, client: client, profile: profile}
  end

  defp consent(user) do
    {:ok, _} =
      Professionals.grant_clinical_consent(user.id, Professionals.clinical_consent_version())
  end

  defp settings(ctx, attrs) do
    {:ok, _} =
      ctx.pro.id
      |> Professionals.get_professional_profile()
      |> Professionals.update_professional_profile(attrs)
  end

  defp greek(user) do
    {:ok, _} =
      user.id
      |> Accounts.get_user_profile_by_user_id()
      |> Accounts.update_user_profile(%{language_preference: "el"})
  end

  defp session(ctx, scheduled_at) do
    Repo.insert!(%Appointment{
      professional_id: ctx.pro.id,
      client_id: ctx.client.id,
      scheduled_at: scheduled_at,
      ends_at: NaiveDateTime.add(scheduled_at, 3600),
      title: "Follow-up",
      status: "accepted"
    })
  end

  defp run(now \\ @now), do: perform_job(FollowUpRemindersWorker, %{"now" => now})

  defp sent do
    Stream.repeatedly(fn ->
      receive do
        {:email, email} -> email
      after
        0 -> nil
      end
    end)
    |> Enum.take_while(& &1)
  end

  test "several sessions go out in one English email, once", ctx do
    settings(ctx, %{note_reminder_hours: 2})
    a = session(ctx, ~N[2026-12-15 06:00:00])
    b = session(ctx, ~N[2026-12-14 15:00:00])

    assert :ok = run()

    assert [email] = sent()
    assert email.to == [{"", ctx.pro.email}]
    assert email.subject == "Visit notes to write"
    assert email.text_body =~ "Rena Client · 15/12 06:00"
    assert email.text_body =~ "Rena Client · 14/12 15:00"

    assert email.text_body =~
             "/nutritionist/clients/#{ctx.client.id}?tab=record&log_visit=#{a.id}"

    assert email.text_body =~ "log_visit=#{b.id}"
    assert email.text_body =~ "You turned on this reminder in your practice settings."

    assert :ok = run()
    assert sent() == []

    # Email only: no notification row and no phone push.
    assert Notifications.list(ctx.pro.id) == []
    assert Notifications.list(ctx.client.id) == []
    refute_enqueued(worker: PushNotificationWorker)
  end

  test "the visit-note email follows the nutritionist's language", ctx do
    greek(ctx.pro)
    settings(ctx, %{note_reminder_hours: 2})
    session(ctx, ~N[2026-12-15 06:00:00])

    assert :ok = run()
    assert [email] = sent()
    assert email.subject == "Σημειώσεις επισκέψεων προς συμπλήρωση"
    assert email.html_body =~ "Καταχώριση επίσκεψης"
    assert email.text_body =~ "Ενεργοποιήσατε αυτή την υπενθύμιση"
  end

  test "the client nudge is in the client's language, once per quiet spell", ctx do
    greek(ctx.client)
    settings(ctx, %{logging_nudge_days: 7})

    assert :ok = run()
    assert [email] = sent()
    assert email.to == [{"", ctx.client.email}]
    assert email.subject == "Ένα σύντομο μήνυμα από τον/την Dr. Follow"
    assert email.text_body =~ "7 ημέρες"
    assert email.text_body =~ "/el/calendar"
    assert email.text_body =~ "ενημερώστε τον/την Dr. Follow"

    assert :ok = run("2026-12-16T10:00:00")
    assert sent() == []
    assert Notifications.list(ctx.client.id) == []
    refute_enqueued(worker: PushNotificationWorker)
  end

  test "the English nudge", ctx do
    settings(ctx, %{logging_nudge_days: 3})
    assert :ok = run()
    assert [email] = sent()
    assert email.subject == "A quick check-in from Dr. Follow"
    assert email.text_body =~ "for 3 days"
    assert email.text_body =~ "/en/calendar"
    assert email.text_body =~ "If you would rather not get these, tell Dr. Follow."
  end

  test "no nudge to a client without health-data consent, and no claim", ctx do
    {:ok, _} = Professionals.withdraw_clinical_consent(ctx.client.id)
    settings(ctx, %{logging_nudge_days: 7})

    assert :ok = run()
    assert sent() == []

    assert %{logging_nudge_sent_at: nil} =
             Repo.get_by!(TutorClientAssignment, client_id: ctx.client.id)

    # Consent given: the nudge goes out.
    consent(ctx.client)
    assert :ok = run()
    assert [%{subject: "A quick check-in from Dr. Follow"}] = sent()
  end

  test "consent withdrawn after a nudge: no further nudge", ctx do
    settings(ctx, %{logging_nudge_days: 7})
    assert :ok = run()
    assert [_] = sent()

    {:ok, _} = Professionals.withdraw_clinical_consent(ctx.client.id)

    # A later quiet spell (logged after the nudge, then quiet again).
    Repo.insert!(%Mehungry.History.DayNote{
      user_id: ctx.client.id,
      date: ~D[2026-12-16],
      body: "busy week",
      inserted_at: ~N[2026-12-16 10:00:00],
      updated_at: ~N[2026-12-16 10:00:00]
    })

    assert :ok = run("2026-12-30T10:00:00")
    assert sent() == []
  end

  test "nudge and digest wait for the nutritionist's daytime", ctx do
    settings(ctx, %{logging_nudge_days: 7, quiet_digest_enabled: true})

    assert :ok = run(@night)
    assert sent() == []

    assert :ok = run()
    emails = sent()
    assert length(emails) == 2
    subjects = Enum.map(emails, & &1.subject)
    assert "Clients with no visit in 30+ days" in subjects
  end

  test "the monthly digest lists quiet clients once a month", ctx do
    settings(ctx, %{quiet_digest_enabled: true})

    assert :ok = run()
    assert [email] = sent()
    assert email.to == [{"", ctx.pro.email}]
    assert email.text_body =~ "Rena Client · no visit yet"
    assert email.text_body =~ "/nutritionist"

    assert :ok = run("2026-12-20T10:00:00")
    assert sent() == []

    assert :ok = run("2027-01-01T10:00:00")
    assert [_] = sent()
  end

  test "nothing is sent while every setting is off", ctx do
    session(ctx, ~N[2026-12-15 06:00:00])
    assert :ok = run()
    assert sent() == []
  end
end

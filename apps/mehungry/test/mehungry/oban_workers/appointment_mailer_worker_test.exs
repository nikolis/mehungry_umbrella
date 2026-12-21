defmodule Mehungry.ObanWorkers.AppointmentMailerWorkerTest do
  @moduledoc """
  Outside review C-6: the "no payment on record" email a nutritionist sends a
  client. In the client's language, with the nutritionist's name and the
  session's date and nothing about money; not sent when the session was paid,
  refunded or disputed between the click and the job.
  """
  use Mehungry.DataCase, async: true
  use Oban.Testing, repo: Mehungry.Repo

  import Mehungry.AccountsFixtures
  import Swoosh.TestAssertions

  alias Mehungry.{Accounts, Professionals}
  alias Mehungry.ObanWorkers.AppointmentMailerWorker
  alias Mehungry.Professionals.PracticePayments

  setup do
    pro = user_fixture()
    client = user_fixture()

    {:ok, _} =
      Professionals.create_professional_profile(%{
        user_id: pro.id,
        display_name: "Dr. Remind",
        specialization: "Clinical",
        timezone: "Europe/Athens"
      })

    {:ok, service} =
      Professionals.create_service(%{
        professional_id: pro.id,
        name: "Follow-up",
        duration_minutes: 45,
        price_cents: 5000
      })

    # 14 June 2026, 10:00 UTC = 13:00 in Athens.
    at = ~N[2026-06-14 10:00:00]

    {:ok, appt} =
      Professionals.create_appointment(%{
        professional_id: pro.id,
        client_id: client.id,
        scheduled_at: at,
        ends_at: NaiveDateTime.add(at, 2700),
        title: "Follow-up",
        status: "accepted",
        professional_service_id: service.id
      })

    %{pro: pro, client: client, appt: appt}
  end

  defp run(appt),
    do:
      perform_job(AppointmentMailerWorker, %{
        "kind" => "payment_reminder",
        "appointment_id" => appt.id
      })

  defp greek(user) do
    {:ok, _} =
      user.id
      |> Accounts.get_user_profile_by_user_id()
      |> Accounts.update_user_profile(%{language_preference: "el"})
  end

  test "emails the client: who, when, and nothing about the amount", ctx do
    assert :ok = run(ctx.appt)

    assert_email_sent(fn email ->
      assert email.to == [{"", ctx.client.email}]
      assert email.subject == "A note from Dr. Remind about your session"
      assert email.text_body =~ "Dr. Remind has no payment on record for your session on"
      assert email.text_body =~ "Sunday 14 June 2026, 13:00"
      assert email.text_body =~ "/en/my-nutritionist"
      assert email.html_body =~ "Payment is arranged directly with them."

      for body <- [email.text_body, email.html_body] do
        refute body =~ "€"
        refute body =~ "50"
        refute body =~ "Follow-up"
      end
    end)
  end

  test "a Greek client gets it in Greek", ctx do
    greek(ctx.client)
    assert :ok = run(ctx.appt)

    assert_email_sent(fn email ->
      assert email.subject == "Ένα μήνυμα από τον/την Dr. Remind για τη συνεδρία σας"
      assert email.text_body =~ "δεν έχει καταχωρίσει πληρωμή"
      assert email.text_body =~ "Κυριακή 14 Ιουνίου 2026, 13:00"
      assert email.text_body =~ "/el/my-nutritionist"
    end)
  end

  test "paid between the click and the job: nothing is sent", ctx do
    {:ok, _} =
      PracticePayments.record(ctx.pro.id, ctx.appt.id, %{"amount" => "50", "method" => "cash"})

    assert :ok = run(ctx.appt)
    assert_no_email_sent()
  end

  test "card payment refunded before the job: nothing is sent", ctx do
    {:ok, _} =
      Professionals.create_appointment_payment(%{
        appointment_id: ctx.appt.id,
        professional_id: ctx.pro.id,
        client_id: ctx.client.id,
        amount_cents: 5000,
        platform_fee_cents: 250,
        currency: "eur",
        status: "refunded"
      })

    assert :ok = run(ctx.appt)
    assert_no_email_sent()
  end

  describe "the client moved the appointment (outside review C-5)" do
    defp run_moved(appt),
      do:
        perform_job(AppointmentMailerWorker, %{
          "kind" => "rescheduled_by_client",
          "appointment_id" => appt.id,
          "client_name" => "Maria P.",
          "previous_at" => "2026-06-10T08:00:00",
          "cta_url" => "https://example.test/nutritionist/appointments"
        })

    test "the nutritionist is told the old and new time; still confirmed", ctx do
      assert :ok = run_moved(ctx.appt)

      assert_email_sent(fn email ->
        assert email.to == [{"", ctx.pro.email}]
        assert email.subject == "Maria P. moved their appointment"
        assert email.text_body =~ "Was: Wednesday 10 June 2026, 11:00"
        assert email.text_body =~ "New time: Sunday 14 June 2026, 13:00"
        assert email.text_body =~ "It is confirmed, because you let returning clients book"
        assert email.text_body =~ "https://example.test/nutritionist/appointments"
        refute email.text_body =~ "needs your answer"
        assert email.attachments == []
      end)
    end

    test "back to a request: the new time needs an answer", ctx do
      {:ok, appt} =
        ctx.appt |> Ecto.Changeset.change(status: "requested") |> Mehungry.Repo.update()

      assert :ok = run_moved(appt)

      assert_email_sent(fn email ->
        assert email.text_body =~ "The new time needs your answer."
        assert email.text_body =~ "within 48 hours lapses"
        assert email.html_body =~ "needs your answer"
      end)
    end

    test "a Greek nutritionist gets it in Greek", ctx do
      greek(ctx.pro)

      {:ok, appt} =
        ctx.appt |> Ecto.Changeset.change(status: "requested") |> Mehungry.Repo.update()

      assert :ok = run_moved(appt)

      assert_email_sent(fn email ->
        assert email.to == [{"", ctx.pro.email}]
        assert email.subject == "Ο/Η Maria P. άλλαξε την ώρα του ραντεβού"
        assert email.text_body =~ "Ήταν: Τετάρτη 10 Ιουνίου 2026, 11:00"
        assert email.text_body =~ "Νέα ώρα: Κυριακή 14 Ιουνίου 2026, 13:00"
        assert email.text_body =~ "χρειάζεται την απάντησή σας"
      end)

      {:ok, appt} = appt |> Ecto.Changeset.change(status: "accepted") |> Mehungry.Repo.update()
      assert :ok = run_moved(appt)

      assert_email_sent(fn email ->
        assert email.text_body =~ "Είναι επιβεβαιωμένο"
      end)
    end
  end

  describe "accepted email and the cancellation rule (D-12)" do
    defp accepted(appt),
      do:
        perform_job(AppointmentMailerWorker, %{
          "kind" => "accepted",
          "appointment_id" => appt.id
        })

    defp card_payment(ctx, status) do
      {:ok, _} =
        Professionals.create_appointment_payment(%{
          appointment_id: ctx.appt.id,
          professional_id: ctx.pro.id,
          client_id: ctx.client.id,
          amount_cents: 5000,
          platform_fee_cents: 300,
          currency: "eur",
          status: status
        })
    end

    test "a session paid online carries the booking's rule", ctx do
      {1, _} =
        Mehungry.Repo.update_all(
          from(a in Mehungry.Professionals.Appointment, where: a.id == ^ctx.appt.id),
          set: [cancel_full_refund_hours: 12, cancel_half_refund_hours: 2]
        )

      card_payment(ctx, "paid")
      assert :ok = accepted(ctx.appt)

      assert_email_sent(fn email ->
        assert email.text_body =~ "if you cancel 12 hours or more before the session"
      end)
    end

    test "a Greek client reads it in Greek", ctx do
      greek(ctx.client)
      card_payment(ctx, "paid")
      assert :ok = accepted(ctx.appt)

      assert_email_sent(fn email ->
        assert email.text_body =~ "αν ακυρώσετε 24 ώρες ή περισσότερο"
      end)
    end

    test "an unpaid session says nothing about refunds", ctx do
      assert :ok = accepted(ctx.appt)

      assert_email_sent(fn email ->
        refute email.text_body =~ "Cancelling:"
        refute email.text_body =~ "booking fee"
        true
      end)
    end
  end
end

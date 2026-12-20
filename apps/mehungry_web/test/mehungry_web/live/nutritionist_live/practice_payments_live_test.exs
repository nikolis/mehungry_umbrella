defmodule MehungryWeb.NutritionistLive.PracticePaymentsLiveTest do
  @moduledoc """
  Worklist 6-F: Earnings lists sessions that took place unpaid and records what
  was paid at the practice; the session dialog records and clears it too.
  """
  use MehungryWeb.ConnCase
  use Oban.Testing, repo: Mehungry.Repo

  import Phoenix.LiveViewTest

  alias Mehungry.{Professionals, Repo, Subscriptions}
  alias Mehungry.Professionals.Appointment

  setup %{conn: conn} do
    pro = Mehungry.AccountsFixtures.user_fixture()
    {:ok, _} = Subscriptions.grant_nutritionist(pro.id)

    {:ok, _} =
      Professionals.create_professional_profile(%{
        user_id: pro.id,
        specialization: "Dietitian",
        timezone: "Etc/UTC"
      })

    {:ok, service} =
      Professionals.create_service(%{
        professional_id: pro.id,
        name: "Follow-up",
        duration_minutes: 45,
        price_cents: 5000
      })

    at = NaiveDateTime.add(NaiveDateTime.utc_now(:second), -2 * 86_400)

    {:ok, appt} =
      Professionals.create_appointment(%{
        professional_id: pro.id,
        external_client_name: "Anna Walk-in",
        scheduled_at: at,
        ends_at: NaiveDateTime.add(at, 2700),
        title: "Follow-up",
        status: "accepted",
        professional_service_id: service.id
      })

    %{conn: log_in_user(conn, pro), pro: pro, appt: appt, service: service}
  end

  test "Earnings lists the unpaid session at its service price and records it", ctx do
    {:ok, view, _html} = live(ctx.conn, "/nutritionist/analytics")

    assert has_element?(view, "#unpaid-#{ctx.appt.id}", "Anna Walk-in")
    assert has_element?(view, "#unpaid-form-#{ctx.appt.id} input[name=amount][value='50.00']")

    html =
      view
      |> form("#unpaid-form-#{ctx.appt.id}", %{"amount" => "50.00", "method" => "cash"})
      |> render_submit()

    assert html =~ "Paid €50.00 · cash"
    refute has_element?(view, "#unpaid-#{ctx.appt.id}")
    assert html =~ "€50.00"
    assert Professionals.net_earnings_cents(ctx.pro.id) == 5000
  end

  test "No charge takes it off the list without adding money", ctx do
    {:ok, view, _html} = live(ctx.conn, "/nutritionist/analytics")
    view |> element("#unpaid-#{ctx.appt.id} button", "No charge") |> render_click()

    refute has_element?(view, "#unpaid-#{ctx.appt.id}")
    assert Professionals.net_earnings_cents(ctx.pro.id) == 0
  end

  test "the session dialog records a payment and can mark it unpaid", ctx do
    {:ok, view, _html} = live(ctx.conn, "/nutritionist/appointments")
    render_click(view, "edit_appointment", %{"id" => to_string(ctx.appt.id)})

    assert has_element?(view, "#practice-payment-form input[name=amount][value='50.00']")

    view
    |> form("#practice-payment-form", %{"amount" => "45", "method" => "card"})
    |> render_submit()

    assert has_element?(view, "#practice-payment", "Paid €45.00 · card")
    assert Repo.get!(Appointment, ctx.appt.id).practice_amount_cents == 4500

    view |> element("#practice-payment-clear") |> render_click()
    assert has_element?(view, "#practice-payment-form")
    refute Repo.get!(Appointment, ctx.appt.id).practice_paid_at
  end

  test "in Greek the amount box and the euros read the Greek way", ctx do
    Gettext.put_locale(MehungryWeb.Gettext, "el")
    assert MehungryWeb.PracticePaymentLabels.amount_input(5000) == "50,00"
    assert MehungryWeb.NumFmt.euros(125_050) == "1.250,50 €"
    Gettext.put_locale(MehungryWeb.Gettext, "en")
    assert MehungryWeb.PracticePaymentLabels.amount_input(5000) == "50.00"
    _ = ctx
  end

  describe "reminder to the client (C-6)" do
    alias Mehungry.ObanWorkers.AppointmentMailerWorker

    # A past, confirmed, unpaid session of `pro` with a client who has a login.
    defp client_session(pro, service, days_ago \\ 3) do
      client = Mehungry.AccountsFixtures.user_fixture()
      at = NaiveDateTime.add(NaiveDateTime.utc_now(:second), -days_ago * 86_400)

      {:ok, appt} =
        Professionals.create_appointment(%{
          professional_id: pro.id,
          client_id: client.id,
          scheduled_at: at,
          ends_at: NaiveDateTime.add(at, 2700),
          title: "Follow-up",
          status: "accepted",
          professional_service_id: service && service.id
        })

      appt
    end

    defp reminder_jobs,
      do:
        all_enqueued(worker: AppointmentMailerWorker)
        |> Enum.filter(&(&1.args["kind"] == "payment_reminder"))

    test "Send reminder queues the email once and the row says so", ctx do
      appt = client_session(ctx.pro, ctx.service)
      {:ok, view, html} = live(ctx.conn, "/nutritionist/analytics")

      assert html =~ "You can email the client a reminder; nothing is sent automatically."
      assert has_element?(view, "#unpaid-reminder-#{appt.id} button", "Send reminder")
      refute has_element?(view, "#unpaid-reminder-#{appt.id}", "Reminder sent")

      html =
        view |> element("#unpaid-reminder-#{appt.id} button", "Send reminder") |> render_click()

      assert html =~ "Reminder sent."
      assert has_element?(view, "#unpaid-reminder-#{appt.id}", "Reminder sent")
      refute has_element?(view, "#unpaid-reminder-#{appt.id} button")
      # Still unpaid: the payment form stays.
      assert has_element?(view, "#unpaid-form-#{appt.id}")
      assert [%{args: %{"appointment_id" => id}}] = reminder_jobs()
      assert id == appt.id

      # The button is gone, but the event can still be pushed by hand.
      html = render_click(view, "send_reminder", %{"id" => to_string(appt.id)})
      assert html =~ "A reminder was sent on"
      assert length(reminder_jobs()) == 1
    end

    test "another nutritionist's session can't be reminded from here", ctx do
      other = Mehungry.AccountsFixtures.user_fixture()
      theirs = client_session(other, nil)

      {:ok, view, _html} = live(ctx.conn, "/nutritionist/analytics")
      html = render_click(view, "send_reminder", %{"id" => to_string(theirs.id)})

      assert html =~ "No reminder can be sent for this session."
      assert reminder_jobs() == []
      refute Repo.get!(Appointment, theirs.id).payment_reminder_sent_at
    end

    test "an outside client has no address: said so, no button", ctx do
      {:ok, view, _html} = live(ctx.conn, "/nutritionist/analytics")

      assert has_element?(
               view,
               "#unpaid-reminder-#{ctx.appt.id}",
               "No email address — no reminder can be sent."
             )

      refute has_element?(view, "#unpaid-reminder-#{ctx.appt.id} button")

      html = render_click(view, "send_reminder", %{"id" => to_string(ctx.appt.id)})
      assert html =~ "This client has no email address."
      assert reminder_jobs() == []
    end

    test "a session whose card payment was refunded offers no reminder", ctx do
      appt = client_session(ctx.pro, ctx.service)

      {:ok, _} =
        Professionals.create_appointment_payment(%{
          appointment_id: appt.id,
          professional_id: ctx.pro.id,
          client_id: appt.client_id,
          amount_cents: 5000,
          platform_fee_cents: 250,
          currency: "eur",
          status: "refunded"
        })

      {:ok, view, _html} = live(ctx.conn, "/nutritionist/analytics")

      assert has_element?(view, "#unpaid-#{appt.id}")
      refute has_element?(view, "#unpaid-reminder-#{appt.id}")

      html = render_click(view, "send_reminder", %{"id" => to_string(appt.id)})
      assert html =~ "No reminder can be sent for this session."
      assert reminder_jobs() == []
    end

    test "in Greek the button reads in Greek", ctx do
      appt = client_session(ctx.pro, ctx.service)

      {:ok, _} =
        ctx.pro.id
        |> Mehungry.Accounts.get_user_profile_by_user_id()
        |> Mehungry.Accounts.update_user_profile(%{language_preference: "el"})

      {:ok, view, _html} = live(ctx.conn, "/nutritionist/analytics")
      assert has_element?(view, "#unpaid-reminder-#{appt.id} button", "Αποστολή υπενθύμισης")
    end
  end
end
